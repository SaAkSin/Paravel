{ Requests to other servers.

    Answer := Http.WithToken(Token).Timeout(5).Retry(3, 200)
      .Post('https://api.example.com/orders', ['number', 5]);
    if Answer.Failed then ...
    Id := Answer.Json('order.id').AsInteger;

  Data has names and values in turn. It is sent as JSON, or after AsForm as a form. With Get
  it goes behind the question mark. An answer with an error is an answer as well: Throw makes
  an exception of it. Only a server that cannot be reached raises EHttpConnection.

  Tests need no other servers:

    Http.Fake('https://api.example.com/*', Pairs(['order', Pairs(['id', 7])]));

  After that, an address without a fake answer is an error.

  A long answer can be read while it comes:

    function TReport.Take(const Part: string): Boolean;   // False ends it

    Http.Receive(Take).Get('https://api.example.com/events'); }
unit Paravel.HttpClient;

{$mode delphi}{$H+}

interface

uses
  SysUtils, Paravel.Support;

type
  { There was no answer: no such server, no connection, a wrong certificate or no time left.
    Or it was longer than MaxSize. }
  EHttpConnection = class(EParavel);

  { From Throw }
  EHttpFailed = class(EParavel)
  private
    FStatus: Integer;
    FBody: string;
  public
    property Status: Integer read FStatus;
    property Body: string read FBody;
  end;

  IHttpResponse = interface
    function Status: Integer;
    { 2xx }
    function Successful: Boolean;
    { 4xx or 5xx }
    function Failed: Boolean;
    function ClientError: Boolean;
    function ServerError: Boolean;
    function Body: string;
    { A value of the JSON: Json('order.id'). NULL when there is none }
    function Json(const Path: string = ''): TData;
    { '' without it. Of several with one name it is the last. }
    function Header(const Name: string): string;
    { Raises EHttpFailed when it has failed, or returns the same answer. In a pool it can also be
      EHttpConnection. }
    function Throw: IHttpResponse;
  end;
  THttpResponses = array of IHttpResponse;

  { Gets an answer in the parts in which it comes, which can end in the middle of a letter }
  THttpReceiver = function(const Part: string): Boolean of object;

  IHttpRequest = interface
    { Goes before addresses without a server }
    function BaseUrl(const Url: string): IHttpRequest;
    function WithHeader(const Name, Value: string): IHttpRequest;
    { Names and values in turn }
    function WithHeaders(const Values: array of string): IHttpRequest;
    function WithToken(const Token: string; const Kind: string = 'Bearer'): IHttpRequest;
    function WithBasicAuth(const User, Password: string): IHttpRequest;
    function WithUserAgent(const Name: string): IHttpRequest;
    { Goes behind the question mark, also with Post }
    function WithQuery(const Values: array of TData): IHttpRequest;
    { A body as it is }
    function WithBody(const Body, ContentType: string): IHttpRequest;
    function Accept(const ContentType: string): IHttpRequest;
    function AcceptJson: IHttpRequest;
    function AsForm: IHttpRequest;
    { A file of a form. Content is what is in it. }
    function Attach(const Name, Content, FileName: string;
      const ContentType: string = 'application/octet-stream'): IHttpRequest;
    { In seconds, for everything together. 30 without it }
    function Timeout(Seconds: Double): IHttpRequest;
    { 10 without it }
    function ConnectTimeout(Seconds: Double): IHttpRequest;
    { Tries so many times, when there is no answer, or 429 or 5xx. Waits in between. }
    function Retry(Times: Integer; Milliseconds: Integer = 0): IHttpRequest;
    { The body goes there and not into Body. An answer with an error is in Body as always, and
      Retry ends with the first part. Timeout is then how long nothing may come. }
    function Receive(Receiver: THttpReceiver): IHttpRequest;
    function WithoutRedirecting: IHttpRequest;
    { The server needs a certificate of an authority in this file, in the format PEM. Those of
      the system do not count then. }
    function WithCertificates(const FileName: string): IHttpRequest;
    { Only for a server of your own while you develop }
    function WithoutVerifying: IHttpRequest;
    { A longer body is not read to its end and raises EHttpConnection. What Receive gets does
      not count. }
    function MaxSize(Bytes: Int64): IHttpRequest;
    function Get(const Url: string): IHttpResponse; overload;
    function Get(const Url: string; const Query: array of TData): IHttpResponse; overload;
    function Head(const Url: string): IHttpResponse;
    function Post(const Url: string): IHttpResponse; overload;
    function Post(const Url: string; const Data: array of TData): IHttpResponse; overload;
    { Data can be a list or a map }
    function Post(const Url: string; const Data: TData): IHttpResponse; overload;
    function Put(const Url: string; const Data: array of TData): IHttpResponse; overload;
    function Put(const Url: string; const Data: TData): IHttpResponse; overload;
    function Patch(const Url: string; const Data: array of TData): IHttpResponse; overload;
    function Patch(const Url: string; const Data: TData): IHttpResponse; overload;
    function Delete(const Url: string): IHttpResponse; overload;
    function Delete(const Url: string; const Data: array of TData): IHttpResponse; overload;
    { Any method, with the body of WithBody }
    function Send(const Method, Url: string): IHttpResponse;
  end;

  { Several requests at the same time:

      Answers := Http.Pool
        .Add('GET', 'https://example.com/one')
        .Add('POST', 'https://example.com/two', Http.WithToken(Token).WithBody(Text, 'text/plain'))
        .Send; }
  IHttpPool = interface
    { Request has everything besides the address. Without it, nothing is special. }
    function Add(const Method, Url: string; const Request: IHttpRequest = nil): IHttpPool;
    { Waits for all of them. The answers are in the order of Add. One that has not come is failed
      and has the status 0, and its Throw says why. A receiver runs in another thread. }
    function Send: THttpResponses;
  end;

  Http = class
  public
    class function Request: IHttpRequest; static;
    class function BaseUrl(const Url: string): IHttpRequest; static;
    class function WithHeader(const Name, Value: string): IHttpRequest; static;
    class function WithHeaders(const Values: array of string): IHttpRequest; static;
    class function WithToken(const Token: string; const Kind: string = 'Bearer'): IHttpRequest; static;
    class function WithBasicAuth(const User, Password: string): IHttpRequest; static;
    class function WithBody(const Body, ContentType: string): IHttpRequest; static;
    class function AcceptJson: IHttpRequest; static;
    class function AsForm: IHttpRequest; static;
    class function Timeout(Seconds: Double): IHttpRequest; static;
    class function Retry(Times: Integer; Milliseconds: Integer = 0): IHttpRequest; static;
    class function Receive(Receiver: THttpReceiver): IHttpRequest; static;
    class function WithCertificates(const FileName: string): IHttpRequest; static;
    class function MaxSize(Bytes: Int64): IHttpRequest; static;
    class function Get(const Url: string): IHttpResponse; overload; static;
    class function Get(const Url: string; const Query: array of TData): IHttpResponse; overload;
      static;
    class function Post(const Url: string): IHttpResponse; overload; static;
    class function Post(const Url: string; const Data: array of TData): IHttpResponse; overload;
      static;
    class function Put(const Url: string; const Data: array of TData): IHttpResponse; static;
    class function Patch(const Url: string; const Data: array of TData): IHttpResponse; static;
    class function Delete(const Url: string): IHttpResponse; static;
    class function Pool: IHttpPool; static;

    { For tests: every request gets an empty answer with 200. }
    class procedure Fake; overload; static;
    { Pattern can have * for any text. Several answers for one pattern come one after the
      other, and the last one stays. A map or list becomes JSON. }
    class procedure Fake(const Pattern: string; const Body: TData; Status: Integer = 200); overload;
      static;
    { The server cannot be reached. }
    class procedure FakeFailure(const Pattern: string); static;
    { What was sent since Fake: maps with method, url, headers and body }
    class function Recorded: TData; static;
    { Real requests again }
    class procedure StopFaking; static;
  end;

implementation

uses
  Classes, Math, Paravel.Crypto, Paravel.CurlLib;

type
  THttpResponse = class(TInterfacedObject, IHttpResponse)
  private
    FStatus: Integer;
    FBody, FHeaders, FUrl: string;
    { Why there is no answer }
    FProblem: string;
  public
    function Status: Integer;
    function Successful: Boolean;
    function Failed: Boolean;
    function ClientError: Boolean;
    function ServerError: Boolean;
    function Body: string;
    function Json(const Path: string): TData;
    function Header(const Name: string): string;
    function Throw: IHttpResponse;
  end;

  TPart = record
    Name, Content, FileName, ContentType: string;
  end;

  THttpRequest = class(TInterfacedObject, IHttpRequest)
  private
    FBase, FBody, FBodyType, FCertificates: string;
    { 0 without a limit }
    FMaxSize: Int64;
    { Names and values in turn }
    FHeaders: TStringArray;
    FQuery: TData;
    FParts: array of TPart;
    FForm, FHasBody, FFollow, FVerify: Boolean;
    FTimeout, FConnectTimeout: Double;
    FTimes, FPause: Integer;
    FReceiver: THttpReceiver;
    { Whether the receiver has got something }
    FReceived: Boolean;
    procedure SetData(const Data: TData);
    procedure MakeParts(const Data: TData);
    function FullUrl(const Url: string): string;
    function HasHeader(const Name: string): Boolean;
    function Perform(const Method, Url: string): IHttpResponse;
    function SendData(const Method, Url: string; const Data: TData): IHttpResponse;
  public
    constructor Create;
    function BaseUrl(const Url: string): IHttpRequest;
    function WithHeader(const Name, Value: string): IHttpRequest;
    function WithHeaders(const Values: array of string): IHttpRequest;
    function WithToken(const Token, Kind: string): IHttpRequest;
    function WithBasicAuth(const User, Password: string): IHttpRequest;
    function WithUserAgent(const Name: string): IHttpRequest;
    function WithQuery(const Values: array of TData): IHttpRequest;
    function WithBody(const Body, ContentType: string): IHttpRequest;
    function Accept(const ContentType: string): IHttpRequest;
    function AcceptJson: IHttpRequest;
    function AsForm: IHttpRequest;
    function Attach(const Name, Content, FileName, ContentType: string): IHttpRequest;
    function Timeout(Seconds: Double): IHttpRequest;
    function ConnectTimeout(Seconds: Double): IHttpRequest;
    function Retry(Times, Milliseconds: Integer): IHttpRequest;
    function Receive(Receiver: THttpReceiver): IHttpRequest;
    function WithoutRedirecting: IHttpRequest;
    function WithCertificates(const FileName: string): IHttpRequest;
    function WithoutVerifying: IHttpRequest;
    function MaxSize(Bytes: Int64): IHttpRequest;
    function Get(const Url: string): IHttpResponse; overload;
    function Get(const Url: string; const Query: array of TData): IHttpResponse; overload;
    function Head(const Url: string): IHttpResponse;
    function Post(const Url: string): IHttpResponse; overload;
    function Post(const Url: string; const Data: array of TData): IHttpResponse; overload;
    function Post(const Url: string; const Data: TData): IHttpResponse; overload;
    function Put(const Url: string; const Data: array of TData): IHttpResponse; overload;
    function Put(const Url: string; const Data: TData): IHttpResponse; overload;
    function Patch(const Url: string; const Data: array of TData): IHttpResponse; overload;
    function Patch(const Url: string; const Data: TData): IHttpResponse; overload;
    function Delete(const Url: string): IHttpResponse; overload;
    function Delete(const Url: string; const Data: array of TData): IHttpResponse; overload;
    function Send(const Method, Url: string): IHttpResponse;
  end;

  { What the library needs while an answer comes in parts }
  TReceiving = record
    Handle: Pointer;
    Request: THttpRequest;
    Answer: THttpResponse;
    { The receiver does not want more }
    Ended: Boolean;
    { The body is longer than MaxSize }
    TooLong: Boolean;
    Error: TObject;
  end;
  PReceiving = ^TReceiving;

  TFakeAnswer = record
    Pattern, Body, ContentType: string;
    Status: Integer;
    Unreachable: Boolean;
  end;

var
  Lock: TRTLCriticalSection;
  Faking: Boolean = False;
  Fakes: array of TFakeAnswer;
  { As JSON, because several threads may write }
  Sent: TStringArray;

function MapOf(const Values: array of TData): TData;
var
  I: Integer;
begin
  if Odd(Length(Values)) then
    raise EParavel.Create('Data has names and values in turn, but the last value is missing.');
  Result := TData.Map;
  for I := 0 to Length(Values) div 2 - 1 do
    Result[Values[I * 2].AsString] := Values[I * 2 + 1];
end;

{ a=1&b%5B0%5D=2 }
procedure AddFields(var Text: string; const Name: string; const Value: TData);
var
  I: Integer;
  Key: string;
begin
  if Value.Kind in [dkList, dkMap] then
  begin
    for I := 0 to Value.Count - 1 do
    begin
      Key := Value.KeyAt(I);
      if Name <> '' then
        Key := Name + '[' + Key + ']';
      AddFields(Text, Key, Value.At(I));
    end;
    Exit;
  end;
  if Text <> '' then
    Text := Text + '&';
  Text := Text + UrlEncode(Name) + '=';
  if Value.Kind = dkBoolean then
    Text := Text + IntToStr(Ord(Value.AsBoolean))
  else
    Text := Text + UrlEncode(Value.AsString);
end;

{ THttpResponse }

function THttpResponse.Status: Integer;
begin
  Result := FStatus;
end;

function THttpResponse.Successful: Boolean;
begin
  Result := (FStatus >= 200) and (FStatus < 300);
end;

function THttpResponse.Failed: Boolean;
begin
  Result := (FStatus >= 400) or (FStatus = 0);
end;

function THttpResponse.ClientError: Boolean;
begin
  Result := (FStatus >= 400) and (FStatus < 500);
end;

function THttpResponse.ServerError: Boolean;
begin
  Result := FStatus >= 500;
end;

function THttpResponse.Body: string;
begin
  Result := FBody;
end;

function THttpResponse.Json(const Path: string): TData;
begin
  try
    Result := ParseJson(FBody);
  except
    { It can be a page with an error. }
    on E: EParavel do Exit(TData.Null);
  end;
  if Path <> '' then
    Result := Result.Get(Path);
end;

function THttpResponse.Header(const Name: string): string;
var
  Line: string;
begin
  Result := '';
  for Line in SplitText(FHeaders, #10) do
    if StartsWith(LowerCase(Name) + ':', LowerCase(Line)) then
      Result := Trim(Copy(Line, Length(Name) + 2, MaxInt));
end;

function THttpResponse.Throw: IHttpResponse;
var
  Error: EHttpFailed;
begin
  Result := Self;
  if not Failed then Exit;
  if FStatus = 0 then
    raise EHttpConnection.Create(FProblem);
  Error := EHttpFailed.CreateFmt('%s answered with %d: %s', [FUrl, FStatus, CharCopy(FBody, 1, 200)]);
  Error.FStatus := FStatus;
  Error.FBody := FBody;
  raise Error;
end;

{ THttpRequest }

constructor THttpRequest.Create;
begin
  inherited Create;
  FQuery := TData.Map;
  FFollow := True;
  FVerify := True;
  FTimeout := 30;
  FConnectTimeout := 10;
  FTimes := 1;
end;

function THttpRequest.HasHeader(const Name: string): Boolean;
var
  I: Integer;
begin
  Result := False;
  for I := 0 to Length(FHeaders) div 2 - 1 do
    Result := Result or SameText(FHeaders[I * 2], Name);
end;

function THttpRequest.BaseUrl(const Url: string): IHttpRequest;
begin
  FBase := Url;
  Result := Self;
end;

function THttpRequest.WithHeader(const Name, Value: string): IHttpRequest;
var
  I, At: Integer;
begin
  { A line break would begin another header. }
  if (Pos(#10, Name + Value) > 0) or (Pos(#13, Name + Value) > 0) then
    raise EParavel.CreateFmt('The header %s cannot have several lines.', [Name]);
  At := Length(FHeaders);
  for I := 0 to Length(FHeaders) div 2 - 1 do
    if SameText(FHeaders[I * 2], Name) then
      At := I * 2;
  if At = Length(FHeaders) then
    SetLength(FHeaders, At + 2);
  FHeaders[At] := Name;
  FHeaders[At + 1] := Value;
  Result := Self;
end;

function THttpRequest.WithHeaders(const Values: array of string): IHttpRequest;
var
  I: Integer;
begin
  for I := 0 to Length(Values) div 2 - 1 do
    WithHeader(Values[I * 2], Values[I * 2 + 1]);
  Result := Self;
end;

function THttpRequest.WithToken(const Token, Kind: string): IHttpRequest;
begin
  Result := WithHeader('Authorization', Trim(Kind + ' ' + Token));
end;

function THttpRequest.WithBasicAuth(const User, Password: string): IHttpRequest;
begin
  Result := WithHeader('Authorization', 'Basic ' + ToBase64(User + ':' + Password));
end;

function THttpRequest.WithUserAgent(const Name: string): IHttpRequest;
begin
  Result := WithHeader('User-Agent', Name);
end;

function THttpRequest.WithQuery(const Values: array of TData): IHttpRequest;
var
  Map: TData;
  I: Integer;
begin
  Map := MapOf(Values);
  for I := 0 to Map.Count - 1 do
    FQuery[Map.KeyAt(I)] := Map.At(I);
  Result := Self;
end;

function THttpRequest.WithBody(const Body, ContentType: string): IHttpRequest;
begin
  FBody := Body;
  FBodyType := ContentType;
  FHasBody := True;
  Result := Self;
end;

function THttpRequest.Accept(const ContentType: string): IHttpRequest;
begin
  Result := WithHeader('Accept', ContentType);
end;

function THttpRequest.AcceptJson: IHttpRequest;
begin
  Result := Accept('application/json');
end;

function THttpRequest.AsForm: IHttpRequest;
begin
  FForm := True;
  Result := Self;
end;

function THttpRequest.Attach(const Name, Content, FileName, ContentType: string): IHttpRequest;
begin
  SetLength(FParts, Length(FParts) + 1);
  FParts[High(FParts)].Name := Name;
  FParts[High(FParts)].Content := Content;
  FParts[High(FParts)].FileName := FileName;
  FParts[High(FParts)].ContentType := ContentType;
  Result := Self;
end;

function THttpRequest.Timeout(Seconds: Double): IHttpRequest;
begin
  FTimeout := Seconds;
  Result := Self;
end;

function THttpRequest.ConnectTimeout(Seconds: Double): IHttpRequest;
begin
  FConnectTimeout := Seconds;
  Result := Self;
end;

function THttpRequest.Retry(Times, Milliseconds: Integer): IHttpRequest;
begin
  FTimes := Max(Times, 1);
  FPause := Milliseconds;
  Result := Self;
end;

function THttpRequest.Receive(Receiver: THttpReceiver): IHttpRequest;
begin
  FReceiver := Receiver;
  Result := Self;
end;

function THttpRequest.WithoutRedirecting: IHttpRequest;
begin
  FFollow := False;
  Result := Self;
end;

function THttpRequest.WithCertificates(const FileName: string): IHttpRequest;
begin
  FCertificates := FileName;
  Result := Self;
end;

function THttpRequest.WithoutVerifying: IHttpRequest;
begin
  FVerify := False;
  Result := Self;
end;

function THttpRequest.MaxSize(Bytes: Int64): IHttpRequest;
begin
  FMaxSize := Bytes;
  Result := Self;
end;

function THttpRequest.FullUrl(const Url: string): string;
var
  Query: string;
begin
  Result := Url;
  if (Pos('://', Url) = 0) and (FBase <> '') then
  begin
    Result := FBase;
    if (Url <> '') and not EndsWith('/', Result) and not StartsWith('/', Url) then
      Result := Result + '/';
    if EndsWith('/', Result) and StartsWith('/', Url) then
      SetLength(Result, Length(Result) - 1);
    Result := Result + Url;
  end;
  Query := '';
  AddFields(Query, '', FQuery);
  if Query = '' then Exit;
  if Pos('?', Result) > 0 then
    Result := Result + '&' + Query
  else
    Result := Result + '?' + Query;
end;

function QuotedName(const Name: string): string;
begin
  Result := StringReplace(Name, '"', '%22', [rfReplaceAll]);
  Result := StringReplace(Result, #13, '%0D', [rfReplaceAll]);
  Result := '"' + StringReplace(Result, #10, '%0A', [rfReplaceAll]) + '"';
end;

procedure THttpRequest.MakeParts(const Data: TData);
var
  Border, Fields, Field: string;
  I: Integer;
begin
  Border := '----Paravel' + RandomToken(16);
  FBody := '';
  Fields := '';
  AddFields(Fields, '', Data);
  if Fields <> '' then
    for Field in SplitText(Fields, '&') do
      FBody := FBody + '--' + Border + #13#10'Content-Disposition: form-data; name=' +
        QuotedName(UrlDecode(Copy(Field, 1, Pos('=', Field) - 1))) + #13#10#13#10 +
        UrlDecode(Copy(Field, Pos('=', Field) + 1, MaxInt)) + #13#10;
  for I := 0 to High(FParts) do
    FBody := FBody + '--' + Border + #13#10'Content-Disposition: form-data; name=' +
      QuotedName(FParts[I].Name) + '; filename=' + QuotedName(FParts[I].FileName) +
      #13#10'Content-Type: ' + FParts[I].ContentType + #13#10#13#10 + FParts[I].Content + #13#10;
  FBody := FBody + '--' + Border + '--'#13#10;
  FBodyType := 'multipart/form-data; boundary=' + Border;
end;

procedure THttpRequest.SetData(const Data: TData);
begin
  FHasBody := True;
  if FParts <> nil then
    MakeParts(Data)
  else if FForm then
  begin
    FBody := '';
    AddFields(FBody, '', Data);
    FBodyType := 'application/x-www-form-urlencoded';
  end
  else
  begin
    FBody := ToJson(Data);
    FBodyType := 'application/json';
  end;
end;

{ Returns False when nothing is faked }
function FakeAnswer(const Method, Url, Body: string; const Headers: TStringArray;
  out Answer: TFakeAnswer): Boolean;
var
  I, Last: Integer;
  Data, Map: TData;
begin
  EnterCriticalSection(Lock);
  try
    if not Faking then Exit(False);
    Result := True;
    Map := TData.Map;
    for I := 0 to Length(Headers) div 2 - 1 do
      Map[Headers[I * 2]] := Headers[I * 2 + 1];
    Data := TData.Map;
    Data['method'] := Method;
    Data['url'] := Url;
    Data['headers'] := Map;
    Data['body'] := Body;
    SetLength(Sent, Length(Sent) + 1);
    Sent[High(Sent)] := ToJson(Data);
    for I := 0 to High(Fakes) do
    begin
      if not MatchesPattern(Fakes[I].Pattern, Url) then Continue;
      Answer := Fakes[I];
      { The last one for a pattern stays. }
      Last := High(Fakes);
      while Fakes[Last].Pattern <> Answer.Pattern do
        Dec(Last);
      if Last > I then
        System.Delete(Fakes, I, 1);
      Exit;
    end;
    raise EParavel.CreateFmt('Http.Fake has no answer for %s %s.', [Method, Url]);
  finally
    LeaveCriticalSection(Lock);
  end;
end;

{ Called by the library. An exception must not go through its code, so it waits in Error. }
function CurlReceive(Data: PAnsiChar; Size, Count: PtrUInt; Target: Pointer): PtrUInt; cdecl;
var
  Status: Int64;
  Part: string;
begin
  with PReceiving(Target)^ do
  begin
    Status := 0;
    if Assigned(Request.FReceiver) then
      curl_easy_getinfo(Handle, CURLINFO_RESPONSE_CODE, Pointer(@Status));
    if (Status < 200) or (Status > 299) then
    begin
      TooLong := (Request.FMaxSize > 0) and
        (Length(Answer.FBody) + Int64(Size * Count) > Request.FMaxSize);
      if TooLong then Exit(0);
      Exit(CurlAppend(Data, Size, Count, @Answer.FBody));
    end;
    Result := Size * Count;
    if Result = 0 then Exit;
    try
      SetString(Part, Data, Result);
      Request.FReceived := True;
      Ended := not Request.FReceiver(Part);
    except
      Ended := True;
      Error := TObject(AcquireExceptionObject);
    end;
    { Any other number than that of the bytes ends the request. }
    if Ended then
      Result := 0;
  end;
end;

function THttpRequest.Perform(const Method, Url: string): IHttpResponse;
var
  Handle: Pointer;
  List: PCurlList;
  Answer: THttpResponse;
  Fake: TFakeAnswer;
  Receiving: TReceiving;
  Headers, Line: string;
  Problem: array[0..255] of AnsiChar;
  I, Code: Integer;
  Status: Int64;

  procedure Number(Option: LongInt; Value: Int64);
  begin
    curl_easy_setopt(Handle, Option, Value);
  end;

  procedure Text(Option: LongInt; const Value: string);
  begin
    curl_easy_setopt(Handle, Option, PAnsiChar(Value));
  end;

  procedure RaiseTooLong;
  begin
    raise EHttpConnection.CreateFmt('The answer of %s is longer than %d bytes.', [Url, FMaxSize]);
  end;

begin
  Answer := THttpResponse.Create;
  Result := Answer;
  Answer.FUrl := Url;
  if FakeAnswer(Method, Url, FBody, FHeaders, Fake) then
  begin
    if Fake.Unreachable then
      raise EHttpConnection.CreateFmt('%s cannot be reached: it is a fake failure.', [Url]);
    Answer.FStatus := Fake.Status;
    Answer.FBody := Fake.Body;
    Answer.FHeaders := 'Content-Type: ' + Fake.ContentType;
    if not Assigned(FReceiver) or not Answer.Successful then
    begin
      if (FMaxSize > 0) and (Length(Fake.Body) > FMaxSize) then
        RaiseTooLong;
      Exit;
    end;
    { Small parts, so that a test finds a receiver that expects whole lines }
    I := 1;
    while (I <= Length(Fake.Body)) and FReceiver(Copy(Fake.Body, I, 50)) do
      Inc(I, 50);
    Answer.FBody := '';
    Exit;
  end;
  LoadCurlLibrary;
  Handle := curl_easy_init();
  if Handle = nil then
    raise EHttpConnection.Create('The curl library cannot begin a request.');
  List := nil;
  Headers := '';
  Problem[0] := #0;
  Receiving := Default(TReceiving);
  Receiving.Handle := Handle;
  Receiving.Request := Self;
  Receiving.Answer := Answer;
  try
    Text(CURLOPT_URL, Url);
    { An address from outside must not read files. }
    Number(CURLOPT_PROTOCOLS, CURLPROTO_HTTP or CURLPROTO_HTTPS);
    Number(CURLOPT_REDIR_PROTOCOLS, CURLPROTO_HTTP or CURLPROTO_HTTPS);
    { Its signals would hit any thread. }
    Number(CURLOPT_NOSIGNAL, 1);
    if Assigned(FReceiver) then
    begin
      { Less than one byte in a second, for so many seconds }
      Number(CURLOPT_LOW_SPEED_LIMIT, 1);
      Number(CURLOPT_LOW_SPEED_TIME, Max(Ceil(FTimeout), 1));
    end
    else
      Number(CURLOPT_TIMEOUT_MS, Round(FTimeout * 1000));
    Number(CURLOPT_CONNECTTIMEOUT_MS, Round(FConnectTimeout * 1000));
    Number(CURLOPT_FOLLOWLOCATION, Ord(FFollow));
    Number(CURLOPT_MAXREDIRS, 5);
    if not FVerify then
    begin
      Number(CURLOPT_SSL_VERIFYPEER, 0);
      Number(CURLOPT_SSL_VERIFYHOST, 0);
    end;
    if FCertificates <> '' then
    begin
      Text(CURLOPT_CAINFO, FCertificates);
      { Otherwise the directory of the system counts as well. }
      curl_easy_setopt(Handle, CURLOPT_CAPATH, Pointer(nil));
    end
    else
      ChooseCertificates(Handle);
    { All kinds of compression that the library knows }
    Text(CURLOPT_ACCEPT_ENCODING, '');
    Text(CURLOPT_USERAGENT, 'Paravel');
    curl_easy_setopt(Handle, CURLOPT_ERRORBUFFER, Pointer(@Problem));
    if Method = 'HEAD' then
      Number(CURLOPT_NOBODY, 1)
    else if FHasBody or (Method = 'POST') then
    begin
      Number(CURLOPT_POST, 1);
      Number(CURLOPT_POSTFIELDSIZE_LARGE, Length(FBody));
      { The library reads it from here while it sends. }
      Text(CURLOPT_POSTFIELDS, FBody);
      if not HasHeader('Content-Type') then
        List := curl_slist_append(List, PAnsiChar('Content-Type: ' + FBodyType));
      { Otherwise it asks before each long body, and waits a second for an answer. }
      List := curl_slist_append(List, 'Expect:');
    end;
    if (Method <> 'GET') and (Method <> 'HEAD') and (Method <> 'POST') or
      (Method = 'GET') and FHasBody then
      Text(CURLOPT_CUSTOMREQUEST, Method);
    for I := 0 to Length(FHeaders) div 2 - 1 do
    begin
      Line := FHeaders[I * 2] + ': ' + FHeaders[I * 2 + 1];
      { This is how the library writes a header without a value. }
      if FHeaders[I * 2 + 1] = '' then
        Line := FHeaders[I * 2] + ';';
      List := curl_slist_append(List, PAnsiChar(Line));
    end;
    curl_easy_setopt(Handle, CURLOPT_HTTPHEADER, List);
    curl_easy_setopt(Handle, CURLOPT_WRITEFUNCTION, Pointer(@CurlReceive));
    curl_easy_setopt(Handle, CURLOPT_WRITEDATA, Pointer(@Receiving));
    curl_easy_setopt(Handle, CURLOPT_HEADERFUNCTION, Pointer(@CurlAppend));
    curl_easy_setopt(Handle, CURLOPT_HEADERDATA, Pointer(@Headers));
    Code := curl_easy_perform(Handle);
    if Receiving.Error <> nil then
      raise Receiving.Error;
    if Receiving.TooLong then
      RaiseTooLong;
    if (Code <> 0) and not Receiving.Ended then
    begin
      Line := string(PAnsiChar(@Problem));
      if Line = '' then
        Line := string(curl_easy_strerror(Code));
      raise EHttpConnection.CreateFmt('%s cannot be reached: %s', [Url, Line]);
    end;
    Status := 0;
    curl_easy_getinfo(Handle, CURLINFO_RESPONSE_CODE, Pointer(@Status));
    Answer.FStatus := Status;
    { Each redirect has headers too. Only the last ones count. }
    Headers := StringReplace(TrimRight(Headers), #13, '', [rfReplaceAll]);
    I := Pos(#10#10, Headers);
    while I > 0 do
    begin
      System.Delete(Headers, 1, I + 1);
      I := Pos(#10#10, Headers);
    end;
    Answer.FHeaders := Headers;
  finally
    curl_easy_cleanup(Handle);
    if List <> nil then
      curl_slist_free_all(List);
  end;
end;

function THttpRequest.Send(const Method, Url: string): IHttpResponse;
var
  Try_: Integer;
  Address: string;
begin
  Address := FullUrl(Url);
  if not StartsWith('http://', LowerCase(Address)) and not StartsWith('https://',
    LowerCase(Address)) then
    raise EParavel.CreateFmt('"%s" is no address: it has to begin with https:// or http://.',
      [Address]);
  if (FParts <> nil) and not FHasBody then
    SetData(TData.Map);
  for Try_ := 1 to FTimes do
  begin
    try
      Result := Perform(UpperCase(Method), Address);
      if (Result.Status < 500) and (Result.Status <> 429) then Exit;
    except
      on E: EHttpConnection do
        if (Try_ = FTimes) or FReceived then
          raise;
    end;
    if (Try_ < FTimes) and (FPause > 0) and not Faking then
      Sleep(FPause);
  end;
end;

function THttpRequest.SendData(const Method, Url: string; const Data: TData): IHttpResponse;
begin
  SetData(Data);
  Result := Send(Method, Url);
end;

function THttpRequest.Get(const Url: string): IHttpResponse;
begin
  Result := Send('GET', Url);
end;

function THttpRequest.Get(const Url: string; const Query: array of TData): IHttpResponse;
begin
  Result := WithQuery(Query).Send('GET', Url);
end;

function THttpRequest.Head(const Url: string): IHttpResponse;
begin
  Result := Send('HEAD', Url);
end;

function THttpRequest.Post(const Url: string): IHttpResponse;
begin
  Result := Send('POST', Url);
end;

function THttpRequest.Post(const Url: string; const Data: array of TData): IHttpResponse;
begin
  Result := SendData('POST', Url, MapOf(Data));
end;

function THttpRequest.Post(const Url: string; const Data: TData): IHttpResponse;
begin
  Result := SendData('POST', Url, Data);
end;

function THttpRequest.Put(const Url: string; const Data: array of TData): IHttpResponse;
begin
  Result := SendData('PUT', Url, MapOf(Data));
end;

function THttpRequest.Put(const Url: string; const Data: TData): IHttpResponse;
begin
  Result := SendData('PUT', Url, Data);
end;

function THttpRequest.Patch(const Url: string; const Data: array of TData): IHttpResponse;
begin
  Result := SendData('PATCH', Url, MapOf(Data));
end;

function THttpRequest.Patch(const Url: string; const Data: TData): IHttpResponse;
begin
  Result := SendData('PATCH', Url, Data);
end;

function THttpRequest.Delete(const Url: string): IHttpResponse;
begin
  Result := Send('DELETE', Url);
end;

function THttpRequest.Delete(const Url: string; const Data: array of TData): IHttpResponse;
begin
  Result := SendData('DELETE', Url, MapOf(Data));
end;

{ THttpPool }

type
  { One request of a pool }
  TPoolJob = class
  private
    FRequest: IHttpRequest;
    FMethod, FUrl: string;
    FAnswer: IHttpResponse;
    { What is wrong with the request itself }
    FError: TObject;
  public
    destructor Destroy; override;
    procedure Run;
  end;

  THttpPool = class(TInterfacedObject, IHttpPool)
  private
    FJobs: array of TPoolJob;
    procedure RunTogether;
  public
    destructor Destroy; override;
    function Add(const Method, Url: string; const Request: IHttpRequest): IHttpPool;
    function Send: THttpResponses;
  end;

destructor TPoolJob.Destroy;
begin
  FError.Free;
  inherited Destroy;
end;

procedure TPoolJob.Run;
var
  Missing: THttpResponse;
begin
  try
    FAnswer := FRequest.Send(FMethod, FUrl);
  except
    on E: EHttpConnection do
    begin
      Missing := THttpResponse.Create;
      Missing.FProblem := E.Message;
      FAnswer := Missing;
    end;
    on E: Exception do
      FError := TObject(AcquireExceptionObject);
  end;
end;

function RunJob(Job: Pointer): PtrInt;
begin
  TPoolJob(Job).Run;
  Result := 0;
end;

destructor THttpPool.Destroy;
var
  Job: TPoolJob;
begin
  for Job in FJobs do
    Job.Free;
  inherited Destroy;
end;

function THttpPool.Add(const Method, Url: string; const Request: IHttpRequest): IHttpPool;
var
  Job: TPoolJob;
begin
  Job := TPoolJob.Create;
  Job.FMethod := Method;
  Job.FUrl := Url;
  Job.FRequest := Request;
  if Request = nil then
    Job.FRequest := Http.Request;
  SetLength(FJobs, Length(FJobs) + 1);
  FJobs[High(FJobs)] := Job;
  Result := Self;
end;

procedure THttpPool.RunTogether;
var
  { TThread would let the main thread wait in steps of a tenth of a second. }
  Threads: array of TThreadID;
  I: Integer;
begin
  Threads := nil;
  SetLength(Threads, Length(FJobs));
  for I := 0 to High(FJobs) do
  begin
    Threads[I] := BeginThread(RunJob, FJobs[I]);
    { When the system has no more threads }
    if Threads[I] = TThreadID(0) then
      FJobs[I].Run;
  end;
  for I := 0 to High(Threads) do
    if Threads[I] <> TThreadID(0) then
    begin
      WaitForThreadTerminate(Threads[I], 0);
      CloseThread(Threads[I]);
    end;
end;

function THttpPool.Send: THttpResponses;
var
  Error: TObject;
  I: Integer;
begin
  Result := nil;
  { A test has to know which answer goes where. }
  if Faking then
    for I := 0 to High(FJobs) do
      FJobs[I].Run
  else
    RunTogether;
  SetLength(Result, Length(FJobs));
  for I := 0 to High(FJobs) do
  begin
    Error := FJobs[I].FError;
    FJobs[I].FError := nil;
    if Error <> nil then
      raise Error;
    Result[I] := FJobs[I].FAnswer;
  end;
end;

{ Http }

class function Http.Pool: IHttpPool;
begin
  Result := THttpPool.Create;
end;

class function Http.Request: IHttpRequest;
begin
  Result := THttpRequest.Create;
end;

class function Http.BaseUrl(const Url: string): IHttpRequest;
begin
  Result := Request.BaseUrl(Url);
end;

class function Http.WithHeader(const Name, Value: string): IHttpRequest;
begin
  Result := Request.WithHeader(Name, Value);
end;

class function Http.WithHeaders(const Values: array of string): IHttpRequest;
begin
  Result := Request.WithHeaders(Values);
end;

class function Http.WithToken(const Token, Kind: string): IHttpRequest;
begin
  Result := Request.WithToken(Token, Kind);
end;

class function Http.WithBasicAuth(const User, Password: string): IHttpRequest;
begin
  Result := Request.WithBasicAuth(User, Password);
end;

class function Http.WithBody(const Body, ContentType: string): IHttpRequest;
begin
  Result := Request.WithBody(Body, ContentType);
end;

class function Http.AcceptJson: IHttpRequest;
begin
  Result := Request.AcceptJson;
end;

class function Http.AsForm: IHttpRequest;
begin
  Result := Request.AsForm;
end;

class function Http.Timeout(Seconds: Double): IHttpRequest;
begin
  Result := Request.Timeout(Seconds);
end;

class function Http.Retry(Times, Milliseconds: Integer): IHttpRequest;
begin
  Result := Request.Retry(Times, Milliseconds);
end;

class function Http.WithCertificates(const FileName: string): IHttpRequest;
begin
  Result := Request.WithCertificates(FileName);
end;

class function Http.MaxSize(Bytes: Int64): IHttpRequest;
begin
  Result := Request.MaxSize(Bytes);
end;

class function Http.Receive(Receiver: THttpReceiver): IHttpRequest;
begin
  Result := Request.Receive(Receiver);
end;

class function Http.Get(const Url: string): IHttpResponse;
begin
  Result := Request.Get(Url);
end;

class function Http.Get(const Url: string; const Query: array of TData): IHttpResponse;
begin
  Result := Request.Get(Url, Query);
end;

class function Http.Post(const Url: string): IHttpResponse;
begin
  Result := Request.Post(Url);
end;

class function Http.Post(const Url: string; const Data: array of TData): IHttpResponse;
begin
  Result := Request.Post(Url, Data);
end;

class function Http.Put(const Url: string; const Data: array of TData): IHttpResponse;
begin
  Result := Request.Put(Url, Data);
end;

class function Http.Patch(const Url: string; const Data: array of TData): IHttpResponse;
begin
  Result := Request.Patch(Url, Data);
end;

class function Http.Delete(const Url: string): IHttpResponse;
begin
  Result := Request.Delete(Url);
end;

procedure AddFake(const Pattern, Body, ContentType: string; Status: Integer; Unreachable: Boolean);
begin
  EnterCriticalSection(Lock);
  try
    Faking := True;
    SetLength(Fakes, Length(Fakes) + 1);
    Fakes[High(Fakes)].Pattern := Pattern;
    Fakes[High(Fakes)].Body := Body;
    Fakes[High(Fakes)].ContentType := ContentType;
    Fakes[High(Fakes)].Status := Status;
    Fakes[High(Fakes)].Unreachable := Unreachable;
  finally
    LeaveCriticalSection(Lock);
  end;
end;

class procedure Http.Fake;
begin
  AddFake('*', '', 'text/plain', 200, False);
end;

class procedure Http.Fake(const Pattern: string; const Body: TData; Status: Integer);
begin
  if Body.Kind in [dkList, dkMap] then
    AddFake(Pattern, ToJson(Body), 'application/json', Status, False)
  else
    AddFake(Pattern, Body.AsString, 'text/plain', Status, False);
end;

class procedure Http.FakeFailure(const Pattern: string);
begin
  AddFake(Pattern, '', '', 0, True);
end;

class function Http.Recorded: TData;
var
  I: Integer;
begin
  Result := TData.List;
  EnterCriticalSection(Lock);
  try
    for I := 0 to High(Sent) do
      Result.Add(ParseJson(Sent[I]));
  finally
    LeaveCriticalSection(Lock);
  end;
end;

class procedure Http.StopFaking;
begin
  EnterCriticalSection(Lock);
  try
    Faking := False;
    Fakes := nil;
    Sent := nil;
  finally
    LeaveCriticalSection(Lock);
  end;
end;

initialization
  InitCriticalSection(Lock);
end.
