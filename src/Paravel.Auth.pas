{ Who is using the program, and what they may do.

  The program says which model its users have, before the server starts:

    initialization
      Auth.UseModel(TUser);

  The table needs the columns email and password, and remember_token for people who stay
  logged in. RememberToken in a migration makes it. Then a controller can say:

    if Auth.Attempt(['email', Input['email'], 'password', Input['password']]) then
      Exit(RedirectIntended('/'));

  There are these middleware:

    auth               only for people who have logged in. Others go to the route login.
    guest              only for people who have not
    auth.basic         asks for the email and the password with a window of the browser
    auth.session       ends the session when the password has been changed elsewhere
    password.confirm   asks for the password again, on the route password.confirm
    can:update,post    asks a gate or a policy about the model of the parameter post }
unit Paravel.Auth;

{$mode delphi}{$H+}

interface

uses
  SysUtils, Paravel.Support, Paravel.Model, Paravel.Http;

type
  { Where the users are. This one has them in the table of the model. A class for another place
    overrides both methods, as Paravel.MongoUsers does. }
  TUserSource = class
  public
    { The user with these values, or nil. The names in the map are those of the columns. }
    function Find(const Values: TData): TModel; virtual;
    { Changes one column of a user who is there, and nothing else }
    procedure Store(User: TModel; const Column: string; const Value: TData); virtual;
  end;

  Auth = class
  public
    { Without Source, the users are in the table of the model. Auth frees it. }
    class procedure UseModel(ModelClass: TModelClass; Source: TUserSource = nil); static;
    { nil without UseModel }
    class function UserClass: TModelClass; static;
    { Logs in when there is a user with these columns and this password. Names and values
      come in turn. Remember keeps the user logged in after the browser is closed. }
    class function Attempt(const Credentials: array of TData; Remember: Boolean = False): Boolean;
      static;
    { The same without logging in: the user, or nil }
    class function Validate(const Credentials: array of TData): TModel; static;
    class procedure Login(User: TModel; Remember: Boolean = False); static;
    { False when there is no such user }
    class function LoginById(const Id: TData; Remember: Boolean = False): Boolean; static;
    { Forgets everything in the session as well }
    class procedure Logout; static;
    { Ends the sessions of the user on other devices. It needs the password, and routes with
      the middleware auth.session. }
    class function LogoutOtherDevices(const Password: string): Boolean; static;
    { nil without a login }
    class function User: TModel; static;
    { NULL without a login }
    class function Id: TData; static;
    class function Check: Boolean; static;
    class function Guest: Boolean; static;
    { The user was not asked for the password, but came with the cookie of Remember. }
    class function ViaRemember: Boolean; static;
    { For the page of the route password.confirm. The middleware does not ask again for
      three hours, or for the seconds of AUTH_PASSWORD_TIMEOUT. }
    class function ConfirmPassword(const Password: string): Boolean; static;
    { The user with this value in a column, or nil }
    class function FindBy(const Column: string; const Value: TData): TModel; static;
    { Stores the hash of it. Cookies of Remember are worth nothing after it. }
    class procedure ChangePassword(User: TModel; const Password: string); static;
    { Only for this request: nothing is written into the session. }
    class procedure SetUser(User: TModel); static;
  end;

  { A gate or a policy raises it to say why: raise EDenied.Create('The post is closed.') }
  EDenied = class(EParavel);

  TGateAnswer = (gaNoAnswer, gaAllow, gaDeny);
  { Args are what Allows was given. User is only nil for gates that are for guests too. }
  TGate = function(User: TModel; const Args: array of TData): Boolean;
  TGateBefore = function(User: TModel; const Ability: string): TGateAnswer;

  { What may be done with the models of one class. Each published method is an ability:

      TPostPolicy = class(TPolicy)
      published
        function Update(User: TUser; Post: TPost): Boolean;
        function Add(User: TUser): Boolean;
      end;

      Gate.Policy(TPost, TPostPolicy);

    Gate.Allows('update', [Post]) calls Update. An ability without a model gets the class:
    Gate.Allows('add', TPost). A method called Create would hide the constructor, so create
    also finds a method called Add. }
  {$M+}
  TPolicy = class
  public
    constructor Create; virtual;
    { Asked before all methods. gaNoAnswer goes on with the method. }
    function Before(User: TModel; const Ability: string): TGateAnswer; virtual;
    { Whether the method also wants to be asked for people who have not logged in. User is
      nil then. }
    function ForGuests(const Ability: string): Boolean; virtual;
  end;
  {$M-}
  TPolicyClass = class of TPolicy;

  Gate = class
  public
    class procedure Define(const Ability: string; Answer: TGate; ForGuests: Boolean = False);
      static;
    class procedure Policy(ModelClass: TModelClass; PolicyClass: TPolicyClass); static;
    { Asked before all gates and policies }
    class procedure Before(Answer: TGateBefore); static;
    class function Has(const Ability: string): Boolean; static;
    { About who has logged in }
    class function Allows(const Ability: string; const Args: array of TData): Boolean; overload;
      static;
    class function Allows(const Ability: string): Boolean; overload; static;
    class function Allows(const Ability: string; ModelClass: TModelClass): Boolean; overload; static;
    class function Denies(const Ability: string; const Args: array of TData): Boolean; overload;
      static;
    class function Denies(const Ability: string): Boolean; overload; static;
    { About somebody else }
    class function AllowsFor(User: TModel; const Ability: string; const Args: array of TData): Boolean;
      static;
    { Whether one of them is allowed }
    class function Any(const Abilities: array of string; const Args: array of TData): Boolean; static;
    { Raises 403 when it is not allowed }
    class procedure Authorize(const Ability: string; const Args: array of TData); overload; static;
    class procedure Authorize(const Ability: string); overload; static;
    class procedure Authorize(const Ability: string; ModelClass: TModelClass); overload; static;
  end;

{ To the page that somebody wanted before the login, or to Default }
function RedirectIntended(const Default: string = '/'): TResponse;
{ To the login. The page of this request is remembered. As JSON it is 401. }
function AskForLogin(Request: TRequest): TResponse;

implementation

uses
  DateUtils, Classes, base64, Paravel.Crypto, Paravel.Session, Paravel.Routing, Paravel.View,
  Paravel.Validation;

const
  LoginName = 'login_id';
  HashName = 'login_hash';
  RememberName = 'login_remembered';
  IntendedName = 'url_intended';
  ConfirmedName = 'password_confirmed_at';
  RememberCookie = 'paravel_remember';
  { 400 days, the most that browsers accept }
  RememberMinutes = 60 * 24 * 400;

type
  TNamedGate = record
    Ability: string;
    Answer: TGate;
    ForGuests: Boolean;
  end;

  TNamedPolicy = record
    ModelClass: TModelClass;
    PolicyClass: TPolicyClass;
  end;

  TModelAbility = function(User, Subject: TModel): Boolean of object;
  TClassAbility = function(User: TModel): Boolean of object;

var
  UserModel: TModelClass = nil;
  Users: TUserSource = nil;
  Gates: array of TNamedGate;
  Policies: array of TNamedPolicy;
  Befores: array of TGateBefore;
  { It is compared with when there is no such user. }
  NobodyHash: string;

function NeedModel: TModelClass;
begin
  if UserModel = nil then
    raise EParavel.Create('Auth.UseModel has to name the model of the users.');
  Result := UserModel;
end;

function NeedRequest: TRequest;
begin
  Result := CurrentRequest;
  if Result = nil then
    raise EParavel.Create('Somebody can only log in during a request.');
end;

{ TUserSource }

function TUserSource.Find(const Values: TData): TModel;
var
  Core: TQueryCore;
  I: Integer;
begin
  Core := TQueryCore.Create(UserModel.Info.TableName, UserModel);
  try
    for I := 0 to Values.Count - 1 do
      Core.AddWhere('and', Values.KeyAt(I), '=', Values.At(I));
    Result := Core.First;
  finally
    Core.Free;
  end;
end;

{ It leaves updated_at as it is. }
procedure TUserSource.Store(User: TModel; const Column: string; const Value: TData);
begin
  Table(User.Info.TableName).Where(User.Info.KeyName, User.Key).Update([Column, Value]);
end;

function ReadUser(const Values: array of TData): TModel;
begin
  NeedModel;
  Result := Users.Find(Pairs(Values));
end;

procedure Store(User: TModel; const Column: string; const Value: TData);
begin
  User[Column] := Value;
  Users.Store(User, Column, Value);
end;

{ Changes with the password, and tells nothing about it }
function HashOf(User: TModel): string;
begin
  Result := ToHex(Sha256('session' + User['password'].AsString));
end;

{ The one who came with the cookie of an earlier login }
function RememberedUser(Request: TRequest): TModel;
var
  Text, Token: string;
  At: Integer;
begin
  Result := nil;
  Text := Request.Cookie(RememberCookie);
  At := Pos('|', Text);
  if At < 2 then Exit;
  Token := Copy(Text, At + 1, MaxInt);
  Result := ReadUser([UserModel.Info.KeyName, Copy(Text, 1, At - 1)]);
  if (Result <> nil) and not SameSecret(Result['remember_token'].AsString, Token) then
    Result := nil;
  if Result = nil then Exit;
  Request.Session.Regenerate;
  Request.Session[LoginName] := Result.Key;
  Request.Session[HashName] := HashOf(Result);
  Request.Session[RememberName] := True;
end;

function UserOfRequest(Request: TRequest): TModel;
var
  Key: TData;
begin
  Result := nil;
  if (UserModel = nil) or Request.Stateless then Exit;
  { A browser without cookies has not logged in, and needs no session for that. }
  if Request.HasSession or (Request.Cookie(Env('SESSION_COOKIE', 'paravel_session')) <> '') then
  begin
    Key := Request.Session[LoginName];
    if not Key.IsNull then
      Result := ReadUser([UserModel.Info.KeyName, Key]);
  end;
  if (Result = nil) and (Request.Cookie(RememberCookie) <> '') then
    Result := RememberedUser(Request);
end;

{ Auth }

class procedure Auth.UseModel(ModelClass: TModelClass; Source: TUserSource);
begin
  UserModel := ModelClass;
  Users.Free;
  Users := Source;
  if Users = nil then
    Users := TUserSource.Create;
end;

class function Auth.UserClass: TModelClass;
begin
  Result := UserModel;
end;

class function Auth.Validate(const Credentials: array of TData): TModel;
var
  Values: TData;
  Password, Name: string;
  I: Integer;
begin
  if Odd(Length(Credentials)) then
    raise EParavel.Create('The credentials are names and values in turn.');
  Values := TData.Map;
  Password := '';
  for I := 0 to Length(Credentials) div 2 - 1 do
  begin
    Name := Credentials[I * 2].AsString;
    if Name = 'password' then
      Password := Credentials[I * 2 + 1].AsString
    else
      Values[Name] := Credentials[I * 2 + 1];
  end;
  if Values.Count = 0 then
    raise EParavel.Create('The credentials need a column besides the password, such as email.');
  NeedModel;
  Result := Users.Find(Values);
  { Without a user it takes as long, so that nobody can find out who has an account. }
  if Result = nil then
  begin
    if NobodyHash = '' then
      NobodyHash := Hash.Make(RandomToken(16));
    Hash.Check(Password, NobodyHash);
    Exit;
  end;
  if (Password = '') or not Hash.Check(Password, Result['password'].AsString) then
    Exit(nil);
  if Hash.NeedsRehash(Result['password'].AsString) then
    Store(Result, 'password', Hash.Make(Password));
end;

class function Auth.Attempt(const Credentials: array of TData; Remember: Boolean): Boolean;
var
  Found: TModel;
begin
  Found := Validate(Credentials);
  Result := Found <> nil;
  if Result then
    Login(Found, Remember);
end;

class procedure Auth.Login(User: TModel; Remember: Boolean);
var
  Request: TRequest;
begin
  Request := NeedRequest;
  if (User = nil) or not User.Exists then
    raise EParavel.Create('Only a user who is in the database can log in.');
  { A number that somebody knew before the login must be worth nothing after it. }
  Request.Session.Regenerate;
  Request.Session[LoginName] := User.Key;
  Request.Session[HashName] := HashOf(User);
  Request.Session.Forget(RememberName);
  Request.Session.Forget(ConfirmedName);
  if Remember then
  begin
    if User['remember_token'].AsString = '' then
      Store(User, 'remember_token', RandomToken(30));
    Request.QueueCookie(RememberCookie, User.Key.AsString + '|' + User['remember_token'].AsString,
      RememberMinutes);
  end;
  Request.KnownUser := User;
end;

class function Auth.LoginById(const Id: TData; Remember: Boolean): Boolean;
var
  Found: TModel;
begin
  Found := ReadUser([NeedModel.Info.KeyName, Id]);
  Result := Found <> nil;
  if Result then
    Login(Found, Remember);
end;

class procedure Auth.Logout;
var
  Request: TRequest;
  Old: TModel;
begin
  Request := NeedRequest;
  Old := Request.User;
  { The cookie on every device is worth nothing after this. }
  if (Old <> nil) and (Old['remember_token'].AsString <> '') then
    Store(Old, 'remember_token', RandomToken(30));
  if Request.Cookie(RememberCookie) <> '' then
    Request.QueueCookie(RememberCookie, '', -RememberMinutes);
  Request.Session.Flush;
  Request.Session.Regenerate;
  Request.KnownUser := nil;
end;

class function Auth.LogoutOtherDevices(const Password: string): Boolean;
var
  Request: TRequest;
  Current: TModel;
begin
  Request := NeedRequest;
  Current := Request.User;
  Result := (Current <> nil) and Hash.Check(Password, Current['password'].AsString);
  if not Result then Exit;
  { The same password with another hash }
  Store(Current, 'password', Hash.Make(Password));
  Request.Session[HashName] := HashOf(Current);
  if Current['remember_token'].AsString <> '' then
  begin
    Store(Current, 'remember_token', RandomToken(30));
    if Request.Cookie(RememberCookie) <> '' then
      Request.QueueCookie(RememberCookie, Current.Key.AsString + '|' +
        Current['remember_token'].AsString, RememberMinutes);
  end;
end;

class function Auth.User: TModel;
begin
  Result := nil;
  if CurrentRequest <> nil then
    Result := CurrentRequest.User;
end;

class function Auth.Id: TData;
begin
  Result := TData.Null;
  if User <> nil then
    Result := User.Key;
end;

class function Auth.Check: Boolean;
begin
  Result := User <> nil;
end;

class function Auth.Guest: Boolean;
begin
  Result := User = nil;
end;

class function Auth.ViaRemember: Boolean;
begin
  Result := Check and not CurrentRequest.Stateless and
    CurrentRequest.Session[RememberName].AsBoolean;
end;

class function Auth.ConfirmPassword(const Password: string): Boolean;
begin
  Result := Check and Hash.Check(Password, User['password'].AsString);
  if Result then
    CurrentRequest.Session[ConfirmedName] := DateTimeToUnix(Now, False);
end;

class function Auth.FindBy(const Column: string; const Value: TData): TModel;
begin
  Result := ReadUser([Column, Value]);
end;

class procedure Auth.ChangePassword(User: TModel; const Password: string);
begin
  Store(User, 'password', Hash.Make(Password));
  if User.Info.IndexOf('remember_token') >= 0 then
    Store(User, 'remember_token', RandomToken(30));
end;

class procedure Auth.SetUser(User: TModel);
begin
  NeedRequest.KnownUser := User;
end;

{ Pages }

function RedirectIntended(const Default: string): TResponse;
var
  Target: string;
begin
  Target := NeedRequest.Session.Pull(IntendedName).AsString;
  if Target = '' then
    Target := Default;
  Result := Redirect(Target);
end;

procedure RememberPage(Request: TRequest);
begin
  { A form cannot be sent again. }
  if Request.IsMethod('GET') then
    Request.Session[IntendedName] := Request.FullUrl;
end;

function AskForLogin(Request: TRequest): TResponse;
begin
  if Request.WantsJson then
    raise EHttp.Create(401, 'Unauthenticated.');
  RememberPage(Request);
  if HasRoute('login') then
    Result := RedirectRoute('login')
  else
    Result := Redirect('/login');
end;

{ Middleware }

function OnlyUsers(Request: TRequest; const Next: TNext): TResponse;
begin
  if Request.User = nil then
    Exit(AskForLogin(Request));
  Result := Next.Call(Request);
end;

function OnlyGuests(Request: TRequest; const Next: TNext): TResponse;
begin
  if Request.User = nil then
    Exit(Next.Call(Request));
  if HasRoute('dashboard') then
    Result := RedirectRoute('dashboard')
  else if HasRoute('home') then
    Result := RedirectRoute('home')
  else
    Result := Redirect('/');
end;

function BasicLogin(Request: TRequest; const Next: TNext): TResponse;
var
  Text: string;
  At: Integer;
  Found: TModel;
  Error: EHttp;
begin
  Found := Request.User;
  Text := Request.Header('Authorization');
  if (Found = nil) and StartsWith('basic ', LowerCase(Text)) then
  begin
    Text := FromBase64(Trim(Copy(Text, 7, MaxInt)));
    At := Pos(':', Text);
    if (At > 1) and IsUtf8(Text) then
      Found := Auth.Validate(['email', Copy(Text, 1, At - 1), 'password',
        Copy(Text, At + 1, MaxInt)]);
    if Found <> nil then
      Request.KnownUser := Found;
  end;
  if Found = nil then
  begin
    Error := EHttp.Create(401);
    Error.Headers['WWW-Authenticate'] := 'Basic realm="Login", charset="UTF-8"';
    raise Error;
  end;
  Result := Next.Call(Request);
end;

function SamePassword(Request: TRequest; const Next: TNext): TResponse;
begin
  if (Request.User <> nil) and not Request.Stateless and Request.Session.Has(HashName) and
    (Request.Session[HashName].AsString <> HashOf(Request.User)) then
  begin
    { Only here. The new cookies of the others stay good. }
    Request.Session.Flush;
    Request.Session.Regenerate;
    Request.KnownUser := nil;
    Exit(AskForLogin(Request));
  end;
  Result := Next.Call(Request);
end;

function Confirmed(Request: TRequest; const Next: TNext): TResponse;
begin
  if Request.User = nil then
    Exit(AskForLogin(Request));
  if DateTimeToUnix(Now, False) - Request.Session[ConfirmedName].AsInteger <
    Env('AUTH_PASSWORD_TIMEOUT', 10800) then
    Exit(Next.Call(Request));
  if Request.WantsJson then
    raise EHttp.Create(423, 'Password confirmation required.');
  RememberPage(Request);
  if HasRoute('password.confirm') then
    Result := RedirectRoute('password.confirm')
  else
    Result := Redirect('/confirm-password');
end;

{ Gates }

constructor TPolicy.Create;
begin
  inherited Create;
end;

function TPolicy.Before(User: TModel; const Ability: string): TGateAnswer;
begin
  Result := gaNoAnswer;
end;

function TPolicy.ForGuests(const Ability: string): Boolean;
begin
  Result := False;
end;

function FindPolicy(ModelClass: TClass; out Policy: TPolicyClass): Boolean;
var
  I: Integer;
begin
  Result := False;
  for I := 0 to High(Policies) do
    if ModelClass.InheritsFrom(Policies[I].ModelClass) then
    begin
      Policy := Policies[I].PolicyClass;
      Exit(True);
    end;
end;

{ Subject is nil when the question is about the class. }
function AskPolicy(PolicyClass: TPolicyClass; User, Subject: TModel; const Ability: string): Boolean;
var
  Policy: TPolicy;
  Method: TMethod;
begin
  Policy := PolicyClass.Create;
  try
    if (User = nil) and not Policy.ForGuests(Ability) then Exit(False);
    case Policy.Before(User, Ability) of
      gaAllow: Exit(True);
      gaDeny: Exit(False);
    end;
    Method.Code := PolicyClass.MethodAddress(StudlyCase(Ability));
    if (Method.Code = nil) and SameText(Ability, 'create') then
      Method.Code := PolicyClass.MethodAddress('Add');
    { What a policy does not know is forbidden. }
    if Method.Code = nil then Exit(False);
    Method.Data := Policy;
    if Subject = nil then
      Result := TClassAbility(Method)(User)
    else
      Result := TModelAbility(Method)(User, Subject);
  finally
    Policy.Free;
  end;
end;

{ ModelClass is for abilities without a model. }
function Ask(User: TModel; const Ability: string; const Args: array of TData;
  ModelClass: TModelClass): Boolean;
var
  I: Integer;
  Subject: TModel;
  PolicyClass: TPolicyClass;
begin
  for I := 0 to High(Befores) do
    case Befores[I](User, Ability) of
      gaAllow: Exit(True);
      gaDeny: Exit(False);
    end;
  Subject := nil;
  if (Length(Args) > 0) and (Args[0].Kind = dkObject) and (Args[0].AsObject is TModel) then
  begin
    Subject := TModel(Args[0].AsObject);
    ModelClass := TModelClass(Subject.ClassType);
  end;
  { In a view, a class has its name: 'post' or 'TPost'. }
  if (ModelClass = nil) and (Length(Args) > 0) and (Args[0].Kind = dkString) then
    for I := 0 to High(Policies) do
      if SameText(Policies[I].ModelClass.ClassName, Args[0].AsString) or
        SameText(Policies[I].ModelClass.ClassName, 'T' + StudlyCase(Args[0].AsString)) then
        ModelClass := Policies[I].ModelClass;
  if (ModelClass <> nil) and FindPolicy(ModelClass, PolicyClass) then
    Exit(AskPolicy(PolicyClass, User, Subject, Ability));
  for I := 0 to High(Gates) do
    if Gates[I].Ability = Ability then
      Exit(((User <> nil) or Gates[I].ForGuests) and Gates[I].Answer(User, Args));
  Result := False;
end;

function AskQuietly(User: TModel; const Ability: string; const Args: array of TData;
  ModelClass: TModelClass): Boolean;
begin
  try
    Result := Ask(User, Ability, Args, ModelClass);
  except
    on E: EDenied do Result := False;
  end;
end;

procedure Demand(const Ability: string; const Args: array of TData; ModelClass: TModelClass);
var
  Text: string;
begin
  Text := 'This action is unauthorized.';
  try
    if Ask(Auth.User, Ability, Args, ModelClass) then Exit;
  except
    on E: EDenied do
      if E.Message <> '' then
        Text := E.Message;
  end;
  raise EHttp.Create(403, Text);
end;

class procedure Gate.Define(const Ability: string; Answer: TGate; ForGuests: Boolean);
var
  I: Integer;
begin
  I := 0;
  while (I <= High(Gates)) and (Gates[I].Ability <> Ability) do
    Inc(I);
  if I > High(Gates) then
    SetLength(Gates, I + 1);
  Gates[I].Ability := Ability;
  Gates[I].Answer := Answer;
  Gates[I].ForGuests := ForGuests;
end;

class procedure Gate.Policy(ModelClass: TModelClass; PolicyClass: TPolicyClass);
begin
  SetLength(Policies, Length(Policies) + 1);
  Policies[High(Policies)].ModelClass := ModelClass;
  Policies[High(Policies)].PolicyClass := PolicyClass;
end;

class procedure Gate.Before(Answer: TGateBefore);
begin
  SetLength(Befores, Length(Befores) + 1);
  Befores[High(Befores)] := Answer;
end;

class function Gate.Has(const Ability: string): Boolean;
var
  I: Integer;
begin
  Result := False;
  for I := 0 to High(Gates) do
    Result := Result or (Gates[I].Ability = Ability);
end;

class function Gate.Allows(const Ability: string; const Args: array of TData): Boolean;
begin
  Result := AskQuietly(Auth.User, Ability, Args, nil);
end;

class function Gate.Allows(const Ability: string): Boolean;
begin
  Result := AskQuietly(Auth.User, Ability, [], nil);
end;

class function Gate.Allows(const Ability: string; ModelClass: TModelClass): Boolean;
begin
  Result := AskQuietly(Auth.User, Ability, [], ModelClass);
end;

class function Gate.Denies(const Ability: string; const Args: array of TData): Boolean;
begin
  Result := not Allows(Ability, Args);
end;

class function Gate.Denies(const Ability: string): Boolean;
begin
  Result := not Allows(Ability);
end;

class function Gate.AllowsFor(User: TModel; const Ability: string;
  const Args: array of TData): Boolean;
begin
  Result := AskQuietly(User, Ability, Args, nil);
end;

class function Gate.Any(const Abilities: array of string; const Args: array of TData): Boolean;
var
  I: Integer;
begin
  Result := False;
  for I := 0 to High(Abilities) do
    Result := Result or Allows(Abilities[I], Args);
end;

class procedure Gate.Authorize(const Ability: string; const Args: array of TData);
begin
  Demand(Ability, Args, nil);
end;

class procedure Gate.Authorize(const Ability: string);
begin
  Demand(Ability, [], nil);
end;

class procedure Gate.Authorize(const Ability: string; ModelClass: TModelClass);
begin
  Demand(Ability, [], ModelClass);
end;

{ can:update,post }
function MayDo(Request: TRequest; const Next: TNext): TResponse;
var
  Args: array of TData;
  I: Integer;
begin
  if Length(Next.Args) = 0 then
    raise EParavel.Create('The middleware can needs an ability: can:update,post');
  { Somebody who has not logged in may be allowed to after that. }
  SetLength(Args, High(Next.Args));
  for I := 1 to High(Next.Args) do
    if Request.Params.Has(Next.Args[I]) then
      Args[I - 1] := Request.Model(Next.Args[I])
    else
      Args[I - 1] := Next.Args[I];
  if (Request.User = nil) and not Gate.Allows(Next.Args[0], Args) then
    Exit(AskForLogin(Request));
  Gate.Authorize(Next.Args[0], Args);
  Result := Next.Call(Request);
end;

{ For views }

type
  { auth()->user() }
  TAuthView = class(TDataObject)
  public
    function CallMember(const Name: string; const Args: array of TData;
      out Value: TData): Boolean; override;
  end;

function TAuthView.CallMember(const Name: string; const Args: array of TData;
  out Value: TData): Boolean;
begin
  Result := Length(Args) = 0;
  if not Result then Exit;
  if Name = 'user' then
  begin
    Value := TData.Null;
    if Auth.User <> nil then
      Value := Auth.User;
  end
  else if Name = 'check' then
    Value := Auth.Check
  else if Name = 'guest' then
    Value := Auth.Guest
  else if Name = 'id' then
    Value := Auth.Id
  else
    Result := inherited CallMember(Name, Args, Value);
end;

function FnAuth(const Args: array of TData): TData;
begin
  Result := TAuthView.Create;
end;

function FnAuthCheck(const Args: array of TData): TData;
begin
  Result := Auth.Check;
end;

{ The first of Args is the ability. Others can be a list, as in @can('move', [$post, $list]). }
function Rest(const Args: array of TData): TDataArray;
var
  I: Integer;
begin
  Result := nil;
  if (Length(Args) = 2) and (Args[1].Kind = dkList) then
  begin
    SetLength(Result, Args[1].Count);
    for I := 0 to High(Result) do
      Result[I] := Args[1].At(I);
    Exit;
  end;
  if Length(Args) < 2 then Exit;
  SetLength(Result, High(Args));
  for I := 1 to High(Args) do
    Result[I - 1] := Args[I];
end;

function FnGateAllows(const Args: array of TData): TData;
begin
  Result := Gate.Allows(Args[0].AsString, Rest(Args));
end;

function FnGateAny(const Args: array of TData): TData;
var
  I: Integer;
  Found: Boolean;
begin
  Found := False;
  for I := 0 to Args[0].Count - 1 do
    Found := Found or Gate.Allows(Args[0].At(I).AsString, Rest(Args));
  Result := Found;
end;

{ The rule current_password }
function CurrentPassword(const Field: string; const Value: TData; const Args: TStringArray;
  const Input: TData): string;
begin
  Result := '';
  if not Auth.Check or not Hash.Check(Value.AsString, Auth.User['password'].AsString) then
    Result := RuleMessage('current_password');
end;

initialization
  RegisterRule('current_password', CurrentPassword);
  FindUser := UserOfRequest;
  RegisterMiddleware('auth', OnlyUsers);
  RegisterMiddleware('guest', OnlyGuests);
  RegisterMiddleware('auth.basic', BasicLogin);
  RegisterMiddleware('auth.session', SamePassword);
  RegisterMiddleware('password.confirm', Confirmed);
  RegisterMiddleware('can', MayDo);
  RegisterViewFunction('auth', FnAuth);
  RegisterViewFunction('auth_check', FnAuthCheck);
  RegisterViewFunction('gate_allows', FnGateAllows);
  RegisterViewFunction('gate_any', FnGateAny);

finalization
  Users.Free;
end.
