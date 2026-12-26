{ Login with an account of another server, with OpenID Connect. .env says which one:
  OIDC_ISSUER, OIDC_CLIENT_ID, OIDC_CLIENT_SECRET and OIDC_REDIRECT_URI.

    function Login(Request: TRequest): TResponse;
    begin
      Result := Redirect(Oidc.Start(Request, '/home'));
    end;

    function Callback(Request: TRequest): TResponse;
    var
      Login: TOidcLogin;
    begin
      Login := Oidc.Finish(Request);
      Auth.Login(FindOrMake(Login.Claims['sub'].AsString));
      Result := Redirect(Login.ReturnTo);
    end;

  It uses the authorization code flow with PKCE, a state and a nonce. The signature of the ID
  token, who it is from and for, and its times are always checked. Access and refresh tokens are
  not read. Both functions raise EOidc. }
unit Paravel.Oidc;

{$mode delphi}{$H+}

interface

uses
  SysUtils, Paravel.Support, Paravel.Http;

type
  TOidcReason = (
    { Something is missing in .env, or wrong }
    orNotConfigured,
    { The other server does not answer, or not as it should. Later it may work. }
    orUnavailable,
    { The user did not want to, or the other server has said no }
    orCancelled,
    { The answer is not for this browser, or too late, or it is forged }
    orRejected);

  { The message is for the log. It has no token, code or secret in it. }
  EOidc = class(EParavel)
  private
    FReason: TOidcReason;
    FReturnTo: string;
  public
    property Reason: TOidcReason read FReason;
    { Where the user wanted to go, for another try. '/' when nobody knows }
    property ReturnTo: string read FReturnTo;
  end;

  TOidcLogin = record
    { What the ID token says. Its sub never changes, and so it is what names the user. The email
      address can change, and counts only with email_verified. }
    Claims: TData;
    { For LogoutUrl. Keep it in the session, or nowhere. }
    IdToken: string;
    ReturnTo: string;
  end;

  Oidc = class
  public
    { Whether everything is there. Without it, Start and Finish raise EOidc. }
    class function IsConfigured: Boolean; static;
    { The address of the login page of the other server. ReturnTo is a path of this site, and
      anything else becomes '/'. }
    class function Start(Request: TRequest; const ReturnTo: string = '/'): string; static;
    { For the address OIDC_REDIRECT_URI, to which the other server sends the browser back. One
      Start is good for one Finish. }
    class function Finish(Request: TRequest): TOidcLogin; static;
    { Where the user logs out of the other server too, or '' when it has no such page or does
      not answer. Call Auth.Logout before. }
    class function LogoutUrl(const IdToken: string = ''): string; static;
    { The claims of an ID token that came from somewhere else, or EOidc }
    class function Validate(const IdToken, Nonce: string): TData; static;
  end;

{ Whether Path is one of this site for every browser: '/a?b=1', and not '//evil.test' }
function IsLocalPath(const Path: string): Boolean;

implementation

uses
  DateUtils, StrUtils, Paravel.Cache, Paravel.Crypto, Paravel.HttpClient, Paravel.Jwt;

const
  FlowName = '_oidc_flow';
  { More than any of these answers needs }
  LargestAnswer = 1024 * 1024;

procedure Fail(Reason: TOidcReason; const Text: string);
var
  Error: EOidc;
begin
  Error := EOidc.Create('OpenID Connect: ' + Text);
  Error.FReason := Reason;
  Error.FReturnTo := '/';
  raise Error;
end;

function IsLocalPath(const Path: string): Boolean;
var
  Text: string;
  I, Round: Integer;
begin
  Result := False;
  if Length(Path) > 2000 then Exit;
  Text := Path;
  { Some browsers and proxies read %2F as a slash. }
  for Round := 1 to 3 do
  begin
    if (Copy(Text, 1, 1) <> '/') or (Copy(Text, 2, 1) = '/') then Exit;
    for I := 1 to Length(Text) do
      if Text[I] in [#0..#31, #127, '\'] then Exit;
    Text := UrlDecode(Text);
  end;
  Result := True;
end;

{ Settings }

function Setting(const Name: string; const Default: string = ''): string;
begin
  Result := Trim(Env('OIDC_' + Name, Default));
end;

function Seconds(const Name: string; Default, Least: Integer): Integer;
begin
  Result := Env('OIDC_' + Name, Default);
  if Result < Least then
    Result := Least;
end;

{ What the ID token may be signed with. Paravel.Jwt knows only signatures with public keys. }
function Algorithms: TStringArray;
var
  Name: string;
begin
  Result := nil;
  for Name in SplitText(Setting('ALLOWED_ALGS', 'RS256'), ',') do
    if Trim(Name) <> '' then
    begin
      SetLength(Result, Length(Result) + 1);
      Result[High(Result)] := Trim(Name);
    end;
end;

{ Whether there is a server in the address }
function HasServer(const Url, Scheme: string): Boolean;
begin
  Result := StartsWith(Scheme + '://', Url) and
    (Length(Url) > Length(Scheme) + 3) and
    not (Url[Length(Scheme) + 4] in ['/', '?', '#', ':', '@']);
end;

procedure NeedSettings;
begin
  if not Oidc.IsConfigured then
    Fail(orNotConfigured, 'OIDC_ISSUER, OIDC_CLIENT_ID, OIDC_CLIENT_SECRET or OIDC_REDIRECT_URI ' +
      'is missing or wrong.');
end;

{ The other server }

function OpenRequest: IHttpRequest;
var
  Time: Integer;
begin
  Time := Seconds('HTTP_TIMEOUT', 5, 1);
  Result := Http.Timeout(Time).ConnectTimeout(Time).WithoutRedirecting.MaxSize(LargestAnswer);
  if Setting('CA_FILE') <> '' then
    Result.WithCertificates(Setting('CA_FILE'));
end;

function GetMap(const Url, Name: string): TData;
var
  Answer: IHttpResponse;
begin
  Answer := nil;
  try
    Answer := OpenRequest.AcceptJson.Get(Url);
  except
    on E: EHttpConnection do
      Fail(orUnavailable, Format('There is no answer for the %s. %s', [Name, E.Message]));
  end;
  if not Answer.Successful then
    Fail(orUnavailable, Format('The status of the %s is %d.', [Name, Answer.Status]));
  Result := Answer.Json;
  if Result.Kind <> dkMap then
    Fail(orUnavailable, Format('The %s cannot be read.', [Name]));
end;

function TextOf(const Map: TData; const Name: string): string;
begin
  Result := '';
  if Map[Name].Kind = dkString then
    Result := Map[Name].AsString;
end;

function CacheName(const Name: string): string;
begin
  Result := 'oidc:' + Name + ':' + ToHex(Sha256(Setting('ISSUER')));
end;

function Cached(const Name: string; out Value: TData): Boolean;
begin
  Value := TData.Null;
  if Seconds('METADATA_CACHE', 600, 0) > 0 then
    Value := Cache.Get(CacheName(Name));
  Result := Value.Kind = dkMap;
end;

procedure Keep(const Name: string; const Value: TData);
var
  Time: Integer;
begin
  Time := Seconds('METADATA_CACHE', 600, 0);
  if Time > 0 then
    Cache.Put(CacheName(Name), Value, Time);
end;

{ The addresses of the other server }
function Discovery: TData;
var
  Name, Issuer: string;
begin
  NeedSettings;
  if Cached('discovery', Result) then Exit;
  Issuer := Setting('ISSUER');
  Name := Issuer;
  while EndsWith('/', Name) do
    SetLength(Name, Length(Name) - 1);
  Result := GetMap(Name + '/.well-known/openid-configuration', 'discovery document');
  if TextOf(Result, 'issuer') <> Issuer then
    Fail(orUnavailable, 'The discovery document is from another issuer than OIDC_ISSUER.');
  for Name in ['authorization_endpoint', 'token_endpoint', 'jwks_uri'] do
    if not HasServer(TextOf(Result, Name), 'https') then
      Fail(orUnavailable, Format('The discovery document has no %s with https.', [Name]));
  Keep('discovery', Result);
end;

function KeySet(Fresh: Boolean): TData;
begin
  if not Fresh and Cached('jwks', Result) then Exit;
  Result := GetMap(TextOf(Discovery, 'jwks_uri'), 'list of keys');
  if Result['keys'].Kind <> dkList then
    Fail(orUnavailable, 'There is no key in the list of keys.');
  Keep('jwks', Result);
end;

{ Url with names and values in turn }
function WithParameters(const Url: string; const Values: array of string): string;
var
  I: Integer;
begin
  Result := Url;
  I := 0;
  while I < High(Values) do
  begin
    if Pos('?', Result) = 0 then
      Result := Result + '?'
    else
      Result := Result + '&';
    Result := Result + UrlEncode(Values[I]) + '=' + UrlEncode(Values[I + 1]);
    Inc(I, 2);
  end;
end;

{ The ID token for a code }
function Exchange(const Code, Verifier: string): string;
var
  Server, Methods, Form: TData;
  Request: IHttpRequest;
  Answer: IHttpResponse;

  function Knows(const Method: string): Boolean;
  var
    I: Integer;
  begin
    { Without a list, the standard says that it is this one. }
    if Methods.Kind <> dkList then
      Exit(Method = 'client_secret_basic');
    for I := 0 to Methods.Count - 1 do
      if (Methods.At(I).Kind = dkString) and (Methods.At(I).AsString = Method) then
        Exit(True);
    Result := False;
  end;

begin
  Server := Discovery;
  Methods := Server['token_endpoint_auth_methods_supported'];
  Form := TData.Map;
  Form['grant_type'] := 'authorization_code';
  Form['code'] := Code;
  Form['redirect_uri'] := Setting('REDIRECT_URI');
  Form['code_verifier'] := Verifier;
  Request := OpenRequest.AcceptJson.AsForm;
  if Knows('client_secret_basic') then
    { RFC 6749 wants both encoded before they become a header. }
    Request.WithBasicAuth(UrlEncode(Setting('CLIENT_ID')), UrlEncode(Env('OIDC_CLIENT_SECRET')))
  else if Knows('client_secret_post') then
  begin
    Form['client_id'] := Setting('CLIENT_ID');
    Form['client_secret'] := Env('OIDC_CLIENT_SECRET');
  end
  else
    Fail(orUnavailable, 'The server wants to know this program in a way that is not known here.');
  Answer := nil;
  try
    Answer := Request.Post(TextOf(Server, 'token_endpoint'), Form);
  except
    on E: EHttpConnection do
      Fail(orUnavailable, 'There is no answer for the code. ' + E.Message);
  end;
  if Answer.ServerError then
    Fail(orUnavailable, Format('The status for the code is %d.', [Answer.Status]));
  { Only the name of the error. The rest could have secrets in it. }
  if not Answer.Successful then
    Fail(orRejected, Format('The code was refused with status %d: %s', [Answer.Status,
      Copy(TextOf(Answer.Json, 'error'), 1, 64)]));
  Result := TextOf(Answer.Json, 'id_token');
  if Result = '' then
    Fail(orRejected, 'There is no ID token for the code.');
end;

{ Oidc }

class function Oidc.IsConfigured: Boolean;
var
  Issuer, Target: string;
begin
  Issuer := Setting('ISSUER');
  Target := Setting('REDIRECT_URI');
  Result := HasServer(Issuer, 'https') and (Pos('?', Issuer) = 0) and (Pos('#', Issuer) = 0) and
    (Setting('CLIENT_ID') <> '') and (Setting('CLIENT_SECRET') <> '') and
    (HasServer(Target, 'https') or HasServer(Target, 'http')) and (Length(Algorithms) > 0);
end;

class function Oidc.Start(Request: TRequest; const ReturnTo: string): string;
var
  State, Nonce, Verifier: string;
  Flow: TData;
begin
  State := ToBase64Url(RandomBytes(32));
  Nonce := ToBase64Url(RandomBytes(32));
  Verifier := ToBase64Url(RandomBytes(48));
  Result := WithParameters(TextOf(Discovery, 'authorization_endpoint'), [
    'response_type', 'code',
    'client_id', Setting('CLIENT_ID'),
    'redirect_uri', Setting('REDIRECT_URI'),
    'scope', Setting('SCOPES', 'openid profile email'),
    'state', State,
    'nonce', Nonce,
    'code_challenge', ToBase64Url(Sha256(Verifier)),
    'code_challenge_method', 'S256']);
  Flow := TData.Map;
  Flow['state'] := State;
  Flow['nonce'] := Nonce;
  Flow['verifier'] := Verifier;
  Flow['return'] := IfThen(IsLocalPath(ReturnTo), ReturnTo, '/');
  Flow['started_at'] := DateTimeToUnix(Now, False);
  Request.Session[FlowName] := Flow;
end;

class function Oidc.Finish(Request: TRequest): TOidcLogin;
var
  Flow, Answer: TData;
begin
  { Whatever happens, it cannot be used again. }
  Flow := Request.Session.Pull(FlowName);
  Answer := Request.Query;
  Result.ReturnTo := TextOf(Flow, 'return');
  if not IsLocalPath(Result.ReturnTo) then
    Result.ReturnTo := '/';
  try
    NeedSettings;
    if TextOf(Answer, 'error') <> '' then
      Fail(orCancelled, 'The server has answered ' + Copy(TextOf(Answer, 'error'), 1, 64) + '.');
    if (TextOf(Flow, 'state') = '') or (TextOf(Flow, 'verifier') = '') then
      Fail(orRejected, 'This browser has not started a login.');
    if DateTimeToUnix(Now, False) - Flow['started_at'].AsInteger > Seconds('FLOW_TTL', 600, 1) then
      Fail(orRejected, 'The login has taken too long.');
    if not SameSecret(TextOf(Flow, 'state'), TextOf(Answer, 'state')) then
      Fail(orRejected, 'The state is another one.');
    { RFC 9207 }
    if Answer.Has('iss') and (TextOf(Answer, 'iss') <> Setting('ISSUER')) then
      Fail(orRejected, 'The answer is from another issuer.');
    if TextOf(Answer, 'code') = '' then
      Fail(orRejected, 'There is no code in the answer.');
    Result.IdToken := Exchange(TextOf(Answer, 'code'), TextOf(Flow, 'verifier'));
    Result.Claims := Validate(Result.IdToken, TextOf(Flow, 'nonce'));
  except
    on E: EOidc do
    begin
      E.FReturnTo := Result.ReturnTo;
      raise;
    end;
  end;
end;

class function Oidc.LogoutUrl(const IdToken: string): string;
var
  Target: string;
begin
  try
    Result := TextOf(Discovery, 'end_session_endpoint');
  except
    on EOidc do Exit('');
  end;
  if not HasServer(Result, 'https') then Exit('');
  if IdToken <> '' then
    Result := WithParameters(Result, ['id_token_hint', IdToken]);
  Target := Setting('POST_LOGOUT_REDIRECT_URI');
  if Target <> '' then
    Result := WithParameters(Result, ['post_logout_redirect_uri', Target]);
end;

class function Oidc.Validate(const IdToken, Nonce: string): TData;
var
  Name, Client: string;
  Keys, Audience: TData;
  I: Integer;
  Found: Boolean;
begin
  NeedSettings;
  Result := TData.Null;
  try
    Name := TextOf(Jwt.Header(IdToken), 'kid');
    if Name = '' then
      Fail(orRejected, 'The ID token does not say which key it has.');
    Keys := KeySet(False);
    { The server may have a new key since then. }
    if not Jwt.HasKey(Keys, Name) then
      Keys := KeySet(True);
    Result := Jwt.Decode(IdToken, Keys, Algorithms, Seconds('CLOCK_SKEW', 30, 0));
  except
    on E: EJwt do
      Fail(orRejected, E.Message);
  end;
  if TextOf(Result, 'iss') <> Setting('ISSUER') then
    Fail(orRejected, 'The ID token is from another issuer.');
  Client := Setting('CLIENT_ID');
  Audience := Result['aud'];
  if Audience.Kind = dkList then
  begin
    Found := False;
    for I := 0 to Audience.Count - 1 do
      Found := Found or (Audience.At(I).Kind = dkString) and (Audience.At(I).AsString = Client);
    if (Audience.Count > 1) and (TextOf(Result, 'azp') <> Client) then
      Found := False;
  end
  else
    Found := TextOf(Result, 'aud') = Client;
  if not Found then
    Fail(orRejected, 'The ID token is for another program.');
  if Result['exp'].Kind <> dkInteger then
    Fail(orRejected, 'The ID token does not say how long it is valid.');
  if (Nonce = '') or not SameSecret(Nonce, TextOf(Result, 'nonce')) then
    Fail(orRejected, 'The ID token is for another login.');
  if (TextOf(Result, 'sub') = '') or (Length(TextOf(Result, 'sub')) > 255) then
    Fail(orRejected, 'The ID token does not say who the user is.');
end;

end.
