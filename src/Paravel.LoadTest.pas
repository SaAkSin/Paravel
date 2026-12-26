{ The command load:test: more and more visitors use the program at once, and the report tells how
  many it can take, what a request needs, and what that costs on a server in a cloud.

  It starts the program a second time, on a port of its own, so that it can measure the processor
  time and the memory of the server alone. With --url it asks another server instead, and only
  knows how fast the answers are and how long. }
unit Paravel.LoadTest;

{$mode delphi}{$H+}

interface

uses
  SysUtils, Paravel.Support;

type
  TTimes = array of Double;

  { What was measured, for LoadCost }
  TLoadUsage = record
    { Processor seconds for one request }
    Cpu: Double;
    { Processor seconds in one second without any request }
    Idle: Double;
    { Bytes }
    Memory, Traffic: Double;
  end;

{ The command. Raises EParavel when it cannot begin }
procedure RunLoadTest(const Args: TStringArray);
{ The settings: those of the file, then those of the command line. Raises EParavel for unknown
  names and wrong numbers }
function LoadSettings(const Json: string; const Args: TStringArray): TData;
{ The time that Part of all answers do not go beyond: 0.95 for 95%. Sorts Times }
function Percentile(var Times: TTimes; Part: Double): Double;
{ Maps with name, price and requests: how many requests in a month each server takes. server is the
  cheapest one that is enough, or null. }
function LoadCost(const Usage: TLoadUsage; const Settings: TData): TData;

implementation

uses
  Classes, Math, StrUtils, Sockets, Paravel.Application, Paravel.Platform, Paravel.Process,
  Paravel.CurlLib, Paravel.Database;

const
  { On-demand prices in dollars without tax, from the price list of AWS of 2026-12-24 for Seoul.
    cpu is the number of processors and base how many of them can be busy all the time: beyond it, a
    server of the family T3 costs more. extra is a disk of 20 GB and the public address. }
  DefaultPrices = '{"note": "AWS EC2 in Seoul, on demand, December 2026", "currency": "$",' +
    '"extra": 5.47, "traffic": 0.126, "free": 100, "servers": [' +
    '{"name": "t3.nano", "cpu": 2, "base": 0.1, "memory": 0.5, "price": 4.75},' +
    '{"name": "t3.micro", "cpu": 2, "base": 0.2, "memory": 1, "price": 9.49},' +
    '{"name": "t3.small", "cpu": 2, "base": 0.4, "memory": 2, "price": 18.98},' +
    '{"name": "t3.medium", "cpu": 2, "base": 0.4, "memory": 4, "price": 37.96},' +
    '{"name": "t3.large", "cpu": 2, "base": 0.6, "memory": 8, "price": 75.92},' +
    '{"name": "t3.xlarge", "cpu": 4, "base": 1.6, "memory": 16, "price": 151.84},' +
    '{"name": "t3.2xlarge", "cpu": 8, "base": 3.2, "memory": 32, "price": 303.68}]}';
  { Names, defaults, and the least and greatest value }
  Numbers: array[0..8] of record
    Name: string;
    Default, Least, Greatest: Double;
  end = (
    (Name: 'users'; Default: 32; Least: 1; Greatest: 1000),
    (Name: 'seconds'; Default: 5; Least: 1; Greatest: 3600),
    (Name: 'pause'; Default: 0; Least: 0; Greatest: 3600),
    (Name: 'p95'; Default: 500; Least: 1; Greatest: 60000),
    (Name: 'errors'; Default: 1; Least: 0; Greatest: 100),
    (Name: 'month'; Default: 1000000; Least: 1; Greatest: 1e15),
    (Name: 'peak'; Default: 10; Least: 1; Greatest: 10000),
    (Name: 'slower'; Default: 1; Least: 0.01; Greatest: 100),
    { 0 for no limit }
    (Name: 'budget'; Default: 0; Least: 0; Greatest: 1e12));
  SecondsPerMonth = 730 * 3600;
  GB = 1024 * 1024 * 1024;
  { Memory for the system itself }
  SystemMemory = GB / 4;
  { How busy a server can be at the busiest time without long queues }
  BusyPart = 0.7;
  IdleTime = 3000;
  Placeholder = '{n}';

  CURLOPT_HTTPGET = 80;
  CURLOPT_COOKIEFILE = 10031;
  CURLOPT_COOKIELIST = 10135;
  CURLINFO_REDIRECT_URL = $10001F;
  CURLINFO_HEADER_SIZE = $20000B;
  CURLINFO_TOTAL_TIME = $300003;
  CURLINFO_SIZE_DOWNLOAD = $300008;

type
  TStep = record
    Method, Path, Body: string;
    { Whole lines }
    Headers: TStringArray;
  end;

  TAnswer = record
    { 0 when there was none }
    Status: Integer;
    Milliseconds, Bytes: Double;
    Location, Error: string;
  end;

  { One client with a connection and cookies of its own }
  TClient = class
  private
    FHandle: Pointer;
    FAddress: string;
  public
    constructor Create;
    destructor Destroy; override;
    { The next requests come from another browser. }
    procedure BeSomebodyElse;
    function Ask(const Step: TStep): TAnswer;
  end;

  { Goes through all steps again and again, until StageEnds }
  TVisitor = class(TThread)
  protected
    procedure Execute; override;
  public
    { For each step }
    Times: array of TTimes;
    Counts: array of Integer;
    Failed: Integer;
    Bytes: Double;
    LastError: string;
  end;

  { The server that this command has started. Its lines have to be read, or it would wait. }
  TOwnServer = class(TThread)
  private
    FProcess: IRunningProcess;
    FEnded: Boolean;
  protected
    procedure Execute; override;
  public
    Id: Integer;
    constructor Create(const Directory: string; Port: Integer);
    destructor Destroy; override;
    { Ends the server. All open requests to it end as well. }
    procedure Finish;
    property Ended: Boolean read FEnded;
  end;

  TStage = record
    Users, Count, Failed: Integer;
    { Requests in a second, and milliseconds }
    Rate, Average, P95: Double;
    { For one request: processor seconds and bytes }
    Cpu, Bytes: Double;
    Memory: Int64;
    StepTimes: TTimes;
    LastError: string;
  end;

var
  Steps: array of TStep;
  BaseUrl: string;
  Pause: Double;
  StageEnds, Stopped: Boolean;
  Counter: Int64;

{ Settings }

function PlainNumber(Value: Double): string;
begin
  Result := FloatToStrF(Value, ffGeneral, 15, 0, PlainFormat);
end;

function LoadSettings(const Json: string; const Args: TStringArray): TData;
var
  Given, Prices: TData;
  Name, Value: string;
  Number: Double;
  I: Integer;

  function IsKnown(const Name: string): Boolean;
  var
    I: Integer;
  begin
    Result := (Name = 'steps') or (Name = 'prices');
    for I := 0 to High(Numbers) do
      Result := Result or (Numbers[I].Name = Name);
  end;

  function NumberOf(const Value: TData; const Name: string; Least, Greatest: Double): Double;
  begin
    if not Value.IsNumeric or not TryStrToFloat(Value.AsString, Result, PlainFormat) or
      (Result < Least) or (Result > Greatest) then
      raise EParavel.CreateFmt('%s has to be a number from %s to %s.', [Name, PlainNumber(Least),
        PlainNumber(Greatest)]);
  end;

begin
  Given := TData.Map;
  if Json <> '' then
    Given := ParseJson(Json);
  if Given.Kind <> dkMap then
    raise EParavel.Create('The file for the load test has to be a map: {"steps": [...]}');
  for I := 0 to Given.Count - 1 do
    if not IsKnown(Given.KeyAt(I)) then
      raise EParavel.CreateFmt('The load test has no setting "%s".', [Given.KeyAt(I)]);
  for I := 0 to High(Args) do
  begin
    if not StartsWith('--', Args[I]) then Continue;
    Name := Copy(Args[I], 3, MaxInt);
    if Pos('=', Name) > 0 then
      Name := Copy(Name, 1, Pos('=', Name) - 1);
    { The two others are only for the file. }
    if (IndexStr(Name, ['file', 'url', 'json', 'json-lines', 'force']) < 0) and
      (not IsKnown(Name) or (Name = 'steps') or (Name = 'prices')) then
      raise EParavel.CreateFmt('The load test has no option --%s.', [Name]);
  end;
  Result := TData.Map;
  for I := 0 to High(Numbers) do
    with Numbers[I] do
    begin
      Number := Default;
      if Given.Has(Name) then
        Number := NumberOf(Given[Name], Name, Least, Greatest);
      Value := Option(Args, Name, '');
      if Value <> '' then
        Number := NumberOf(Value, '--' + Name, Least, Greatest);
      Result[Name] := Number;
    end;
  Result['steps'] := Given['steps'];
  Prices := ParseJson(DefaultPrices);
  if Given.Has('prices') then
  begin
    if Given['prices'].Kind <> dkMap then
      raise EParavel.Create('prices has to be a map.');
    { The note tells where the prices are from. }
    Prices['note'] := 'the prices of the file';
    for I := 0 to Given['prices'].Count - 1 do
    begin
      Name := Given['prices'].KeyAt(I);
      if not Prices.Has(Name) then
        raise EParavel.CreateFmt('prices has no setting "%s".', [Name]);
      Prices[Name] := Given['prices'].At(I);
    end;
  end;
  for Name in ['extra', 'traffic', 'free'] do
    Prices[Name] := NumberOf(Prices[Name], 'prices.' + Name, 0, 1e12);
  if (Prices['servers'].Kind <> dkList) or (Prices['servers'].Count = 0) then
    raise EParavel.Create('prices.servers has to be a list of servers.');
  for I := 0 to Prices['servers'].Count - 1 do
  begin
    Given := Prices['servers'].At(I);
    if (Given.Kind <> dkMap) or (Given['name'].AsString = '') then
      raise EParavel.Create('Each of prices.servers needs a name, cpu, memory and price.');
    for Name in ['cpu', 'memory', 'price'] do
      NumberOf(Given[Name], Given['name'].AsString + '.' + Name, 0, 1e12);
    if Given.Has('base') then
      NumberOf(Given['base'], Given['name'].AsString + '.base', 0, 1e12);
  end;
  Result['prices'] := Prices;
end;

function StepOf(const Data: TData): TStep;
const
  Methods: array[0..4] of string = ('get', 'post', 'put', 'patch', 'delete');
var
  Key, Method: string;
  I: Integer;

  procedure AddHeader(const Name, Value: string);
  begin
    if (Pos(#10, Name + Value) > 0) or (Pos(#13, Name + Value) > 0) then
      raise EParavel.CreateFmt('The header %s cannot have several lines.', [Name]);
    Result.Headers := Concat(Result.Headers, [Name + ': ' + Value]);
  end;

begin
  Result := Default(TStep);
  if Data.Kind <> dkMap then
    raise EParavel.Create('Each of steps has to be a map: {"get": "/"}');
  for I := 0 to Data.Count - 1 do
  begin
    Key := Data.KeyAt(I);
    if IndexStr(Key, Methods) >= 0 then
    begin
      if Result.Method <> '' then
        raise EParavel.Create('A step can only have one address.');
      Result.Method := UpperCase(Key);
      Result.Path := Data.At(I).AsString;
    end
    else if (Key <> 'form') and (Key <> 'json') and (Key <> 'headers') then
      raise EParavel.CreateFmt('A step has no setting "%s".', [Key]);
  end;
  if not StartsWith('/', Result.Path) then
    raise EParavel.Create('A step needs an address that begins with a slash: {"get": "/"}');
  Method := Result.Method;
  if (Data.Has('form') or Data.Has('json')) and (Method = 'GET') then
    raise EParavel.CreateFmt('GET %s cannot have form or json.', [Result.Path]);
  { It is what a browser says about the forms of the page itself. Without it, the program would
    want the token of the session. }
  AddHeader('Sec-Fetch-Site', 'same-origin');
  if Data.Has('form') then
  begin
    for I := 0 to Data['form'].Count - 1 do
      Result.Body := Result.Body + IfThen(I > 0, '&') + UrlEncode(Data['form'].KeyAt(I)) + '=' +
        UrlEncode(Data['form'].At(I).AsString);
    Result.Body := StringReplace(Result.Body, UrlEncode(Placeholder), Placeholder, [rfReplaceAll]);
    AddHeader('Content-Type', 'application/x-www-form-urlencoded');
  end
  else if Data.Has('json') then
  begin
    Result.Body := ToJson(Data['json'], False, False);
    AddHeader('Content-Type', 'application/json');
    AddHeader('Accept', 'application/json');
  end;
  if Data.Has('headers') then
    for I := 0 to Data['headers'].Count - 1 do
      AddHeader(Data['headers'].KeyAt(I), Data['headers'].At(I).AsString);
end;

{ Numbers }

procedure Sort(var Times: TTimes; First, Last: Integer);
var
  I, J: Integer;
  Middle, Swap: Double;
begin
  while First < Last do
  begin
    I := First;
    J := Last;
    Middle := Times[First + (Last - First) div 2];
    repeat
      while Times[I] < Middle do Inc(I);
      while Times[J] > Middle do Dec(J);
      if I <= J then
      begin
        Swap := Times[I];
        Times[I] := Times[J];
        Times[J] := Swap;
        Inc(I);
        Dec(J);
      end;
    until I > J;
    { The shorter part first, so that the calls do not get deep }
    if J - First < Last - I then
    begin
      Sort(Times, First, J);
      First := I;
    end
    else
    begin
      Sort(Times, I, Last);
      Last := J;
    end;
  end;
end;

function Percentile(var Times: TTimes; Part: Double): Double;
begin
  if Length(Times) = 0 then Exit(0);
  Sort(Times, 0, High(Times));
  Result := Times[EnsureRange(Ceil(Part * Length(Times)) - 1, 0, High(Times))];
end;

function LoadCost(const Usage: TLoadUsage; const Settings: TData): TData;
var
  Prices, Server, Row, Rows: TData;
  Cpu, Idle, Base, Peak, Month, Requests, Traffic, TrafficPrice, Price: Double;
  I: Integer;
begin
  Prices := Settings['prices'];
  Month := Settings['month'].AsFloat;
  Peak := Settings['peak'].AsFloat;
  { Nothing is free, but a short test can measure nothing. }
  Cpu := Max(Usage.Cpu * Settings['slower'].AsFloat, 1e-7);
  Idle := Usage.Idle * Settings['slower'].AsFloat;
  Traffic := Usage.Traffic * Month / GB;
  TrafficPrice := Max(0, Traffic - Prices['free'].AsFloat) * Prices['traffic'].AsFloat;
  Result := TData.Map;
  Rows := TData.List;
  Result['servers'] := Rows;
  Result['server'] := TData.Null;
  Result['trafficGB'] := Traffic;
  Result['trafficPrice'] := TrafficPrice;
  Result['total'] := TData.Null;
  for I := 0 to Prices['servers'].Count - 1 do
  begin
    Server := Prices['servers'].At(I);
    Base := Server['cpu'].AsFloat;
    if Server.Has('base') then
      Base := Server['base'].AsFloat;
    { All the time, and at the busiest time }
    Requests := Min((Base - Idle) / Cpu,
      (Server['cpu'].AsFloat * BusyPart - Idle) / Cpu / Peak) * SecondsPerMonth;
    if (Requests < 0) or (Usage.Memory + SystemMemory > Server['memory'].AsFloat * GB) then
      Requests := 0;
    Price := Server['price'].AsFloat + Prices['extra'].AsFloat;
    Row := TData.Map;
    Row['name'] := Server['name'];
    Row['price'] := Price;
    Row['requests'] := Trunc(Requests);
    Rows.Add(Row);
    if (Requests >= Month) and
      (Result['total'].IsNull or (Price + TrafficPrice < Result['total'].AsFloat)) then
    begin
      Result['server'] := Server['name'];
      Result['total'] := Price + TrafficPrice;
    end;
  end;
end;

{ TClient }

function Forget(Data: PAnsiChar; Size, Count: PtrUInt; Target: Pointer): PtrUInt; cdecl;
begin
  Result := Size * Count;
end;

constructor TClient.Create;
begin
  inherited Create;
  FHandle := curl_easy_init();
  if FHandle = nil then
    raise EParavel.Create('The curl library cannot begin a request.');
  curl_easy_setopt(FHandle, CURLOPT_NOSIGNAL, Int64(1));
  curl_easy_setopt(FHandle, CURLOPT_PROTOCOLS, Int64(CURLPROTO_HTTP or CURLPROTO_HTTPS));
  curl_easy_setopt(FHandle, CURLOPT_TIMEOUT_MS, Int64(30000));
  curl_easy_setopt(FHandle, CURLOPT_CONNECTTIMEOUT_MS, Int64(10000));
  curl_easy_setopt(FHandle, CURLOPT_WRITEFUNCTION, Pointer(@Forget));
  curl_easy_setopt(FHandle, CURLOPT_USERAGENT, PAnsiChar('Paravel load test'));
  { As browsers do. A proxy in front of the program may compress. }
  curl_easy_setopt(FHandle, CURLOPT_ACCEPT_ENCODING, PAnsiChar(''));
  { No file, but it begins to keep cookies. }
  curl_easy_setopt(FHandle, CURLOPT_COOKIEFILE, PAnsiChar(''));
  ChooseCertificates(FHandle);
  BeSomebodyElse;
end;

destructor TClient.Destroy;
begin
  if FHandle <> nil then
    curl_easy_cleanup(FHandle);
  inherited Destroy;
end;

procedure TClient.BeSomebodyElse;
var
  Number: Int64;
begin
  curl_easy_setopt(FHandle, CURLOPT_COOKIELIST, PAnsiChar('ALL'));
  Number := InterlockedIncrement64(Counter);
  FAddress := Format('X-Forwarded-For: 10.%d.%d.%d', [Number shr 16 and 255, Number shr 8 and 255,
    Number and 255]);
end;

function TClient.Ask(const Step: TStep): TAnswer;
var
  Number, Url, Body, Line: string;
  List: PCurlList;
  Code: Integer;
  { The library writes a long, which is shorter on Windows. }
  Status, HeadSize: Int64;
  Seconds, Size: Double;
  Location: PAnsiChar;

  function Filled(const Text: string): string;
  begin
    Result := Text;
    if Pos(Placeholder, Text) > 0 then
      Result := StringReplace(Text, Placeholder, Number, [rfReplaceAll]);
  end;

begin
  Result := Default(TAnswer);
  Number := IntToStr(InterlockedIncrement64(Counter));
  Url := BaseUrl + Filled(Step.Path);
  Body := Filled(Step.Body);
  curl_easy_setopt(FHandle, CURLOPT_URL, PAnsiChar(Url));
  if Step.Method = 'GET' then
  begin
    curl_easy_setopt(FHandle, CURLOPT_HTTPGET, Int64(1));
    curl_easy_setopt(FHandle, CURLOPT_CUSTOMREQUEST, Pointer(nil));
  end
  else
  begin
    curl_easy_setopt(FHandle, CURLOPT_POST, Int64(1));
    curl_easy_setopt(FHandle, CURLOPT_POSTFIELDSIZE_LARGE, Int64(Length(Body)));
    curl_easy_setopt(FHandle, CURLOPT_POSTFIELDS, PAnsiChar(Body));
    curl_easy_setopt(FHandle, CURLOPT_CUSTOMREQUEST, PAnsiChar(Step.Method));
  end;
  List := curl_slist_append(nil, PAnsiChar(FAddress));
  List := curl_slist_append(List, 'Expect:');
  for Line in Step.Headers do
    List := curl_slist_append(List, PAnsiChar(Filled(Line)));
  try
    curl_easy_setopt(FHandle, CURLOPT_HTTPHEADER, List);
    Code := curl_easy_perform(FHandle);
    Seconds := 0;
    curl_easy_getinfo(FHandle, CURLINFO_TOTAL_TIME, Pointer(@Seconds));
    Result.Milliseconds := Seconds * 1000;
    if Code <> 0 then
    begin
      Result.Error := string(curl_easy_strerror(Code));
      Exit;
    end;
    Status := 0;
    HeadSize := 0;
    Size := 0;
    Location := nil;
    curl_easy_getinfo(FHandle, CURLINFO_RESPONSE_CODE, Pointer(@Status));
    curl_easy_getinfo(FHandle, CURLINFO_HEADER_SIZE, Pointer(@HeadSize));
    curl_easy_getinfo(FHandle, CURLINFO_SIZE_DOWNLOAD, Pointer(@Size));
    curl_easy_getinfo(FHandle, CURLINFO_REDIRECT_URL, Pointer(@Location));
    Result.Status := Status;
    Result.Bytes := HeadSize + Size;
    if Location <> nil then
      Result.Location := string(Location);
    if Status >= 400 then
      Result.Error := 'status ' + IntToStr(Status);
  finally
    curl_easy_setopt(FHandle, CURLOPT_HTTPHEADER, Pointer(nil));
    curl_slist_free_all(List);
  end;
end;

{ TVisitor }

procedure TVisitor.Execute;
var
  Client: TClient;
  Answer: TAnswer;
  I: Integer;
  Until_: QWord;
begin
  SetLength(Times, Length(Steps));
  SetLength(Counts, Length(Steps));
  try
    Client := TClient.Create;
    try
      I := 0;
      while not StageEnds do
      begin
        Answer := Client.Ask(Steps[I]);
        if Answer.Error <> '' then
        begin
          Inc(Failed);
          LastError := Steps[I].Method + ' ' + Steps[I].Path + ': ' + Answer.Error;
          { Nobody answers. Trying at once again would only burn time. }
          if Answer.Status = 0 then
            Sleep(50);
        end;
        Bytes := Bytes + Answer.Bytes;
        if Counts[I] = Length(Times[I]) then
          SetLength(Times[I], Counts[I] * 2 + 256);
        Times[I][Counts[I]] := Answer.Milliseconds;
        Inc(Counts[I]);
        Until_ := GetTickCount64 + Round(Pause * 1000);
        while not StageEnds and (GetTickCount64 < Until_) do
          Sleep(Min(50, Until_ - GetTickCount64));
        Inc(I);
        if I = Length(Steps) then
        begin
          I := 0;
          Client.BeSomebodyElse;
        end;
      end;
    finally
      Client.Free;
    end;
  except
    on E: Exception do
    begin
      Inc(Failed);
      LastError := E.Message;
    end;
  end;
end;

{ TOwnServer }

{ A port that nobody uses at the moment }
function FreePort: Integer;
var
  Handle: LongInt;
  Address: TInetSockAddr;
  Size: TSockLen;
begin
  Handle := fpSocket(AF_INET, SOCK_STREAM, 0);
  Address := Default(TInetSockAddr);
  Address.sin_family := AF_INET;
  Address.sin_addr := StrToNetAddr('127.0.0.1');
  Size := SizeOf(Address);
  if (fpBind(Handle, @Address, Size) <> 0) or (fpGetSockName(Handle, @Address, @Size) <> 0) then
    raise EParavel.Create('There is no free port for the server of the test.');
  Result := NToHs(Address.sin_port);
  CloseSocket(Handle);
end;

function DatabaseFile: string;
begin
  Result := '';
  if LowerCase(Env('DB_CONNECTION', 'sqlite')) <> 'sqlite' then Exit;
  Result := Env('DB_DATABASE', 'database/database.sqlite');
  if (Result <> ':memory:') and not IsFullPath(Result) then
    Result := BasePath(Result);
end;

{ The server gets its own sessions, cache and SQLite database in Directory, and sends no mail. }
constructor TOwnServer.Create(const Directory: string; Port: Integer);
var
  Request: IProcessRequest;
  Line, Last: string;
begin
  inherited Create(True);
  Request := Process.Timeout(0)
    .WithEnv('APP_DEBUG', 'false')
    .WithEnv('MAIL_MAILER', 'log')
    .WithEnv('SESSION_PATH', Directory + 'sessions')
    .WithEnv('CACHE_PATH', Directory + 'cache')
    { Each visitor has an address of its own, as in the internet. Otherwise throttle would see
      only one. }
    .WithEnv('TRUSTED_PROXIES', '127.0.0.1');
  if (DatabaseFile <> '') and (DatabaseFile <> ':memory:') then
  begin
    if FileExists(DatabaseFile) then
    begin
      DB.Statement('vacuum into ' + QuotedStr(Directory + 'database.sqlite'));
      DB.Disconnect;
    end;
    Request := Request.WithEnv('DB_DATABASE', Directory + 'database.sqlite');
  end;
  FProcess := Request.Start([ProgramFile, 'serve', '--host=127.0.0.1', '--port=' + IntToStr(Port)]);
  Id := FProcess.Id;
  Last := '';
  repeat
    if not FProcess.ReadLine(Line, 30000) then
      raise EParavel.Create('The server for the test did not start. ' + Last);
    Last := Trim(Line);
  until StartsWith('Server running on', Line);
  Start;
end;

destructor TOwnServer.Destroy;
begin
  Finish;
  inherited Destroy;
end;

procedure TOwnServer.Finish;
begin
  Terminate;
  if not Suspended then
    WaitFor;
  if FProcess <> nil then
    FProcess.Stop(5);
  FProcess := nil;
end;

procedure TOwnServer.Execute;
var
  Line: string;
begin
  try
    while not Terminated do
      if not FProcess.ReadLine(Line, 100) and not FProcess.Running then
        Break;
  except
    { It is over then as well. }
  end;
  FEnded := not Terminated;
end;

{ The test }

procedure StopTest;
begin
  Stopped := True;
  StageEnds := True;
end;

procedure CheckStopped;
begin
  if Stopped then
    raise EParavel.Create('The load test was stopped.');
end;

procedure Usage(Server: TOwnServer; out Cpu: Double; out Memory: Int64);
begin
  Cpu := 0;
  Memory := 0;
  if (Server <> nil) and not ProgramUsage(Server.Id, Cpu, Memory) then
    raise EParavel.Create('The server for the test has ended. Its last error may be in storage/logs.');
end;

{ Returns the most memory that was seen. For Milliseconds, or until the test is stopped }
function Watch(Server: TOwnServer; Milliseconds: Integer): Int64;
var
  Start: QWord;
  Cpu: Double;
  Memory: Int64;
begin
  Result := 0;
  Start := GetTickCount64;
  repeat
    Sleep(EnsureRange(Milliseconds - Int64(GetTickCount64 - Start), 1, 100));
    { Ctrl+C reaches both programs. }
    if Stopped then Exit;
    if (Server <> nil) and Server.Ended then
      raise EParavel.Create('The server for the test has ended. Its last error may be in storage/logs.');
    Usage(Server, Cpu, Memory);
    Result := Max(Result, Memory);
  until Stopped or (GetTickCount64 - Start >= Milliseconds);
end;

function RunStage(Server: TOwnServer; Users: Integer; Seconds: Double): TStage;
var
  Visitors: array of TVisitor;
  Visitor: TVisitor;
  All, OfStep: TTimes;
  I, J, Count: Integer;
  Before, After, Sum, Passed: Double;
  Start: QWord;
  Memory: Int64;
begin
  Result := Default(TStage);
  Result.Users := Users;
  StageEnds := Stopped;
  Visitors := nil;
  SetLength(Visitors, Users);
  Usage(Server, Before, Memory);
  Start := GetTickCount64;
  try
    for I := 0 to High(Visitors) do
      Visitors[I] := TVisitor.Create(False);
    Result.Memory := Watch(Server, Round(Seconds * 1000));
    StageEnds := True;
    { Nobody waits for slow answers then. }
    if Stopped and (Server <> nil) then
      Server.Finish;
    for Visitor in Visitors do
      Visitor.WaitFor;
    Passed := Max(GetTickCount64 - Start, 1) / 1000;
    CheckStopped;
    Usage(Server, After, Memory);
    Result.Memory := Max(Result.Memory, Memory);
    All := nil;
    SetLength(Result.StepTimes, Length(Steps));
    for I := 0 to High(Steps) do
    begin
      OfStep := nil;
      for Visitor in Visitors do
        if I <= High(Visitor.Counts) then
        begin
          Count := Length(OfStep);
          SetLength(OfStep, Count + Visitor.Counts[I]);
          for J := 0 to Visitor.Counts[I] - 1 do
            OfStep[Count + J] := Visitor.Times[I][J];
        end;
      All := Concat(All, OfStep);
      Result.StepTimes[I] := Percentile(OfStep, 0.95);
    end;
    for Visitor in Visitors do
    begin
      Inc(Result.Failed, Visitor.Failed);
      Result.Bytes := Result.Bytes + Visitor.Bytes;
      if Visitor.LastError <> '' then
        Result.LastError := Visitor.LastError;
    end;
    Result.Count := Length(All);
    if Result.Count = 0 then
      raise EParavel.Create('No request was made. ' + Result.LastError);
    Sum := 0;
    for I := 0 to High(All) do
      Sum := Sum + All[I];
    Result.Average := Sum / Result.Count;
    Result.P95 := Percentile(All, 0.95);
    Result.Rate := Result.Count / Passed;
    Result.Cpu := (After - Before) / Result.Count;
    Result.Bytes := Result.Bytes / Result.Count;
  finally
    StageEnds := True;
    for Visitor in Visitors do
      { Free waits for its end. }
      Visitor.Free;
  end;
end;

{ Only what this command has made }
procedure DeleteDirectory(const Directory: string);
var
  Found: TSearchRec;
begin
  if FindFirst(Directory + '*', faAnyFile, Found) = 0 then
  begin
    repeat
      if (Found.Name = '.') or (Found.Name = '..') then Continue;
      if Found.Attr and faDirectory <> 0 then
        DeleteDirectory(IncludeTrailingPathDelimiter(Directory + Found.Name))
      else
        SysUtils.DeleteFile(Directory + Found.Name);
    until FindNext(Found) <> 0;
    SysUtils.FindClose(Found);
  end;
  RemoveDir(ExcludeTrailingPathDelimiter(Directory));
end;

function StepsWrite: Boolean;
var
  Step: TStep;
begin
  Result := False;
  for Step in Steps do
    Result := Result or (Step.Method <> 'GET');
end;

{ Load on a server that others use, or data that nobody can bring back }
procedure CheckAllowed(const Args: TStringArray; const Url: string);
var
  Host, Name: string;
begin
  if HasOption(Args, 'force') then Exit;
  if Url <> '' then
  begin
    Host := LowerCase(Copy(Url, Pos('://', Url) + 3, MaxInt));
    if Pos('/', Host) > 0 then
      Host := Copy(Host, 1, Pos('/', Host) - 1);
    { A name before the @ is not the server. }
    for Name in ['localhost', '127.0.0.1', '[::1]'] do
      if (Pos('@', Host) = 0) and ((Host = Name) or StartsWith(Name + ':', Host)) then Exit;
    raise EParavel.CreateFmt('%s is another computer. The test can slow it down for everybody, ' +
      'its data changes, and its traffic can cost money. Add --force to do it anyway.', [Host]);
  end;
  if Application.IsProduction then
    raise EParavel.Create('APP_ENV is production. The test takes the processor from the server ' +
      'that runs here. Add --force to do it anyway.');
  if StepsWrite and ((DatabaseFile = '') or (Env('MONGODB_URI') <> '')) then
    raise EParavel.Create('The steps write into the database of .env. Name another one in the ' +
      'environment, such as DB_DATABASE=load_test, and add --force.');
end;

{ The report }

function Number(Value: Double; Digits: Integer = 0): string;
var
  Settings: TFormatSettings;
begin
  Settings := PlainFormat;
  Settings.ThousandSeparator := ',';
  Result := FloatToStrF(Value, ffNumber, 18, Digits, Settings);
end;

function StepName(const Step: TStep): string;
begin
  Result := Step.Method + ' ' + Step.Path;
end;

function StageData(const Stage: TStage; Measured: Boolean): TData;
var
  Slow: TData;
  I: Integer;
begin
  Result := TData.Map;
  Result['users'] := Stage.Users;
  Result['requests'] := Stage.Count;
  Result['failed'] := Stage.Failed;
  Result['perSecond'] := Stage.Rate;
  Result['averageMs'] := Stage.Average;
  Result['p95Ms'] := Stage.P95;
  Result['bytesPerRequest'] := Stage.Bytes;
  if Measured then
  begin
    Result['cpuMsPerRequest'] := Stage.Cpu * 1000;
    Result['memoryMB'] := Stage.Memory / 1024 / 1024;
  end;
  if Stage.LastError <> '' then
    Result['error'] := Stage.LastError;
  Slow := TData.List;
  for I := 0 to High(Stage.StepTimes) do
    Slow.Add(Stage.StepTimes[I]);
  Result['stepsP95Ms'] := Slow;
end;

{ One line for each step of the test, for a program that shows it while it runs }
procedure SayEvent(const Name: string; const Data: TData);
var
  Line: TData;
  I: Integer;
begin
  Line := TData.Map;
  Line['event'] := Name;
  for I := 0 to Data.Count - 1 do
    Line[Data.KeyAt(I)] := Data.At(I);
  Say(ToJson(Line, False, False));
end;

{ 1, 2, 4 and so on, and Most as the last one }
function NextUsers(Users, Most: Integer): Integer;
begin
  Result := Min(Users * 2, Most);
end;

procedure DoLoadTest(const Args: TStringArray; Lines: Boolean);
var
  Settings, Report, Stages, Problems, Row, Cost, Prices: TData;
  Server: TOwnServer;
  Client: TClient;
  Answer: TAnswer;
  Stage, Good: TStage;
  Needs: TLoadUsage;
  Directory, FileName, Json, Url, Problem, Money: string;
  Before, After: Double;
  Memory: Int64;
  Start: QWord;
  Users, MostUsers, I, Width: Integer;
  Quiet: Boolean;
  Name: string;

  procedure StartServer;
  var
    Port: Integer;
  begin
    FreeAndNil(Server);
    DeleteDirectory(Directory);
    ForceDirectories(Directory);
    Port := FreePort;
    Server := TOwnServer.Create(Directory, Port);
    BaseUrl := 'http://127.0.0.1:' + IntToStr(Port);
  end;

  { What one stage has written would make the next one slower: longer lists, for example. So each
    stage begins with the same data. }
  procedure StartAgain;
  var
    Client: TClient;
    I: Integer;
  begin
    if (Server = nil) or (Stages.Count = 0) or not StepsWrite or (DatabaseFile = '') then Exit;
    StartServer;
    { The first requests read the views. }
    Client := TClient.Create;
    try
      for I := 0 to High(Steps) do
        Client.Ask(Steps[I]);
    finally
      Client.Free;
    end;
  end;

  procedure Tell(const Text: string = '');
  begin
    if not Quiet then
      Say(TrimRight(Text));
  end;

begin
  Quiet := Lines or HasOption(Args, 'json');
  FileName := Option(Args, 'file', '');
  Json := '';
  if FileName <> '' then
    Json := ReadFileText(FileName)
  else if FileExists(BasePath('tests/load.json')) then
    Json := ReadFileText(BasePath('tests/load.json'));
  Settings := LoadSettings(Json, Args);
  Steps := nil;
  if Settings['steps'].IsNull then
    Settings['steps'] := ParseJson('[{"get": "/"}]');
  if (Settings['steps'].Kind <> dkList) or (Settings['steps'].Count = 0) then
    raise EParavel.Create('steps has to be a list: [{"get": "/"}]');
  SetLength(Steps, Settings['steps'].Count);
  Width := 0;
  for I := 0 to High(Steps) do
  begin
    Steps[I] := StepOf(Settings['steps'].At(I));
    Width := Max(Width, Length(StepName(Steps[I])));
  end;
  Url := ExcludeTrailingPathDelimiter(Option(Args, 'url', ''));
  if (Url <> '') and not StartsWith('http://', LowerCase(Url)) and
    not StartsWith('https://', LowerCase(Url)) then
    raise EParavel.Create('--url needs an address that begins with https:// or http://.');
  CheckAllowed(Args, Url);
  LoadCurlLibrary;
  Pause := Settings['pause'].AsFloat;
  { The numbers of the placeholder are others in the next test, for columns that have to be unique. }
  Counter := Round((Now - EncodeDate(2026, 1, 1)) * MSecsPerDay);
  Prices := Settings['prices'];
  Stopped := False;
  IgnoreBrokenPipes;
  WhenStopped(StopTest);
  Report := TData.Map;
  Stages := TData.List;
  Problems := TData.List;
  Server := nil;
  Directory := '';
  try
    if Url = '' then
    begin
      { Next to the real files, so that the disk is the same }
      Directory := BasePath('storage/load-test-' + RandomToken(6)) + DirectorySeparator;
      StartServer;
      Tell('Load test of a server that was started for it');
    end
    else
    begin
      BaseUrl := Url;
      Tell('Load test of ' + Url);
    end;
    Report['url'] := Url;
    MostUsers := Round(Settings['users'].AsFloat);
    if Lines then
    begin
      Row := TData.Map;
      Row['url'] := Url;
      Row['steps'] := TData.List;
      for I := 0 to High(Steps) do
        Row['steps'].Add(StepName(Steps[I]));
      Row['users'] := TData.List;
      Users := 1;
      Row['users'].Add(Users);
      while Users < MostUsers do
      begin
        Users := NextUsers(Users, MostUsers);
        Row['users'].Add(Users);
      end;
      for Name in ['seconds', 'p95', 'errors', 'month', 'budget'] do
        Row[Name] := Settings[Name];
      Row['currency'] := Prices['currency'];
      SayEvent('start', Row);
    end;
    Tell;

    { Each step once. A test of pages with errors would be worth nothing. }
    Row := TData.List;
    Client := TClient.Create;
    try
      for I := 0 to High(Steps) do
      begin
        CheckStopped;
        Answer := Client.Ask(Steps[I]);
        if Answer.Error <> '' then
          raise EParavel.CreateFmt('%s does not work: %s', [StepName(Steps[I]), Answer.Error]);
        Tell(Format('  %-*s  %d  %s ms  %s KB%s', [Width, StepName(Steps[I]), Answer.Status,
          Number(Answer.Milliseconds, 1), Number(Answer.Bytes / 1024, 1),
          IfThen(Answer.Location <> '', '  leads to ' + StringReplace(Answer.Location, BaseUrl, '', []))]));
        Row.Add(StepName(Steps[I]));
      end;
    finally
      Client.Free;
    end;
    Report['steps'] := Row;
    Tell;

    Needs := Default(TLoadUsage);
    if Server <> nil then
    begin
      Start := GetTickCount64;
      Usage(Server, Before, Memory);
      Watch(Server, IdleTime);
      CheckStopped;
      Usage(Server, After, Memory);
      Needs.Idle := (After - Before) / (GetTickCount64 - Start) * 1000;
      Report['idleCpuPercent'] := Needs.Idle * 100;
      Tell(Format('  Without requests: %s%% of a processor, %s MB of memory', [
        Number(Needs.Idle * 100, 1), Number(Memory / 1024 / 1024)]));
      if Lines then
      begin
        Row := TData.Map;
        Row['cpuPercent'] := Needs.Idle * 100;
        Row['memoryMB'] := Memory / 1024 / 1024;
        SayEvent('idle', Row);
      end;
      Tell;
    end;

    Tell('  Users  Requests/s   Average       95%  Errors' +
      IfThen(Server <> nil, '  CPU/request   Memory'));
    Users := 1;
    Good := Default(TStage);
    repeat
      StartAgain;
      CheckStopped;
      Stage := RunStage(Server, Users, Settings['seconds'].AsFloat);
      Tell(Format('  %5d  %10s  %5s ms  %5s ms  %5s%%', [Users, Number(Stage.Rate, 0),
        Number(Stage.Average, 1), Number(Stage.P95, 1), Number(Stage.Failed / Stage.Count * 100, 1)]) +
        IfThen(Server <> nil, Format('  %8s ms  %4s MB', [Number(Stage.Cpu * 1000, 2),
        Number(Stage.Memory / 1024 / 1024)])));
      Row := StageData(Stage, Server <> nil);
      Stages.Add(Row);
      if Lines then
        SayEvent('stage', Row);
      Problem := '';
      if Stage.Failed / Stage.Count * 100 > Settings['errors'].AsFloat then
        Problem := Format('%s%% of the requests failed with %d users at once. The last one: %s',
          [Number(Stage.Failed / Stage.Count * 100, 1), Users, Stage.LastError +
          IfThen(EndsWith(' 429', Stage.LastError),
          '. The server limits the requests of one address or one user.')])
      else if Stage.P95 > Settings['p95'].AsFloat then
        Problem := Format('95%% of the answers take up to %s ms with %d users at once. The limit ' +
          'is %s ms.', [Number(Stage.P95, 1), Users, PlainNumber(Settings['p95'].AsFloat)]);
      if Problem <> '' then
        Problems.Add(Problem)
      else
        Good := Stage;
      if Users = MostUsers then Break;
      Users := NextUsers(Users, MostUsers);
    until Problem <> '';
    Tell;
    if Good.Users > 0 then
    begin
      Tell(Format('  It stays within the limits with %d users at once.', [Good.Users]));
      if Length(Steps) > 1 then
      begin
        Tell('  95% of the answers of each step take up to:');
        for I := 0 to High(Steps) do
          Tell(Format('    %-*s  %s ms', [Width, StepName(Steps[I]), Number(Good.StepTimes[I], 1)]));
      end;
      Tell;
    end;
    Report['stages'] := Stages;
    Report['users'] := Good.Users;

    if Good.Users > 0 then
    begin
      Needs.Cpu := Good.Cpu;
      Needs.Memory := Good.Memory;
      Needs.Traffic := Good.Bytes;
      Cost := LoadCost(Needs, Settings);
      Money := Prices['currency'].AsString;
      Tell(Format('Cost of %s requests in a month', [Number(Settings['month'].AsFloat)]));
      if Server <> nil then
      begin
        Tell(Format('  The busiest time has %s times as many as the average.',
          [PlainNumber(Settings['peak'].AsFloat)]));
        Tell;
        Tell('    Server               Price   Requests it takes in a month');
        for I := 0 to Cost['servers'].Count - 1 do
        begin
          Row := Cost['servers'].At(I);
          Tell(Format('  %s %-12s %13s   %28s', [IfThen(Cost['server'].Equals(Row['name']) and
            not Cost['server'].IsNull, '>', ' '), Row['name'].AsString,
            Money + Number(Row['price'].AsFloat, 2),
            IfThen(Row['requests'].AsInteger = 0, 'none', Number(Row['requests'].AsFloat))]));
        end;
        Tell;
        if Cost['server'].IsNull then
          Problems.Add('None of the servers is enough for so many requests.');
      end;
      Tell(Format('  Traffic  %s GB, %s%s', [Number(Cost['trafficGB'].AsFloat, 1), Money,
        Number(Cost['trafficPrice'].AsFloat, 2)]));
      if Server = nil then
      begin
        Cost.Remove('servers');
        Cost.Remove('server');
        Cost.Remove('total');
        Tell('  What the server itself needs can only be measured without --url.');
      end
      else if not Cost['total'].IsNull then
      begin
        Tell(Format('  Total    %s%s in a month with %s', [Money, Number(Cost['total'].AsFloat, 2),
          Cost['server'].AsString]));
        if (Settings['budget'].AsFloat > 0) and
          (Cost['total'].AsFloat > Settings['budget'].AsFloat) then
          Problems.Add(Format('It costs %s%s in a month. The budget is %s%s.', [Money,
            Number(Cost['total'].AsFloat, 2), Money, Number(Settings['budget'].AsFloat, 2)]));
      end;
      Tell('  Prices: ' + Prices['note'].AsString);
      if (Server <> nil) and (DatabaseFile = '') then
        Tell('  The database is another program. What it needs is not in these numbers.');
      Report['cost'] := Cost;
      Tell;
    end;
    Report['problems'] := Problems;
    Report['passed'] := Problems.Count = 0;
    if Lines then
      SayEvent('result', Report)
    else if Quiet then
      Say(ToJson(Report, True, False))
    else
      for I := 0 to Problems.Count - 1 do
        Tell('Too much: ' + Problems.At(I).AsString);
    if Problems.Count > 0 then
      ExitCode := 1
    else
      Tell('Passed');
  finally
    Server.Free;
    if Directory <> '' then
      DeleteDirectory(Directory);
  end;
end;

procedure RunLoadTest(const Args: TStringArray);
var
  Data: TData;
begin
  if not HasOption(Args, 'json-lines') then
  begin
    DoLoadTest(Args, False);
    Exit;
  end;
  try
    DoLoadTest(Args, True);
  except
    on E: Exception do
    begin
      Data := TData.Map;
      Data['message'] := E.Message;
      SayEvent('error', Data);
      ExitCode := 1;
    end;
  end;
end;

end.
