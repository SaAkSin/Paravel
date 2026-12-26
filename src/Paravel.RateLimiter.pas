{ Counts how often something happens, and says when it is too often:

    if RateLimiter.TooMany('login:' + Email, 5) then
      Abort(429, Format('Wait %d seconds.', [RateLimiter.AvailableIn('login:' + Email)]));
    RateLimiter.Hit('login:' + Email, 60);

  The middleware throttle uses it for requests: throttle:60,1 lets 60 of them through in one
  minute from one address. A limit with a name can look at the request:

    function ApiLimits(Request: TRequest): TLimits;
    begin
      Result := [Limit.PerMinute(60).By(Request.Ip)];
      if Request.User <> nil then
        Result := [Limit.PerMinute(600).By(Request.User.Key.AsString)];
    end;

    RateLimiter.Define('api', ApiLimits);
    Route.Get('/posts', ListPosts).Middleware(['throttle:api']);

  The numbers are in the memory of the program, which is fast and enough for one server.
  Several servers have to share them in a store of Paravel.Cache. THROTTLE_STORE in .env names
  it. Without that name, the store of CACHE_STORE counts when others can see it, as with
  database. }
unit Paravel.RateLimiter;

{$mode delphi}{$H+}

interface

uses
  SysUtils, Paravel.Support, Paravel.Http;

type
  TLimit = record
    Most, Seconds: Integer;
    { Whose requests are counted together. '' for those of everybody }
    Key: string;
    function By(const AKey: string): TLimit;
  end;
  { An empty list is no limit at all. }
  TLimits = array of TLimit;
  TLimiter = function(Request: TRequest): TLimits;

  Limit = class
  public
    class function PerSecond(Most: Integer): TLimit; static;
    class function PerMinute(Most: Integer): TLimit; static;
    class function PerMinutes(Minutes, Most: Integer): TLimit; static;
    class function PerHour(Most: Integer): TLimit; static;
    class function PerDay(Most: Integer): TLimit; static;
  end;

  RateLimiter = class
  public
    { Counts one more, and returns how many there are. The first one starts the time. }
    class function Hit(const Key: string; Seconds: Integer = 60): Integer; static;
    class function Attempts(const Key: string): Integer; static;
    class function TooMany(const Key: string; Most: Integer): Boolean; static;
    class function Remaining(const Key: string; Most: Integer): Integer; static;
    { The seconds until the count begins again. 0 when nothing is counted }
    class function AvailableIn(const Key: string): Integer; static;
    { After a login that worked, for example }
    class procedure Clear(const Key: string); static;
    { For throttle:Name }
    class procedure Define(const Name: string; Limiter: TLimiter); static;
    { Raises EParavel without such a name }
    class function LimitsOf(const Name: string; Request: TRequest): TLimits; static;
    { Forgets all numbers in the memory, for tests }
    class procedure Reset; static;
  end;

  { Adds Amount to a number that ends after Seconds, and says how many of them are left. With
    zero it only looks. }
  TSharedCount = function(const Store, Key: string; Amount, Seconds: Integer;
    out Left: Integer): Integer;
  TSharedClear = procedure(const Store, Key: string);

var
  { Paravel.Cache sets them. }
  SharedCount: TSharedCount = nil;
  SharedClear: TSharedClear = nil;

implementation

uses
  Classes, Math;

type
  TVisits = class
    Count: Integer;
    { In milliseconds, as ClockTicks }
    Ends: Int64;
  end;

  TNamedLimiter = record
    Name: string;
    Limiter: TLimiter;
  end;

var
  Lock: TRTLCriticalSection;
  Visits: TStringList;
  LastSweep: Int64 = 0;
  Limiters: array of TNamedLimiter;

{ The cache store that counts, or '' for the memory of this program }
function StoreName: string;
begin
  Result := Env('THROTTLE_STORE');
  if Result = '' then
  begin
    Result := Env('CACHE_STORE');
    { Files would be shared as well, but only on this computer, and they are slow. }
    if (Result = 'file') or (Result = 'array') or not Assigned(SharedCount) then
      Result := '';
  end;
  if Result = 'memory' then
    Result := '';
  if (Result <> '') and not Assigned(SharedCount) then
    raise EParavel.Create('THROTTLE_STORE needs Paravel.Cache in the uses clause of the program.');
end;

{ Attackers can send any number of keys, so those that are over have to go. }
procedure Sweep(Time: Int64);
var
  I: Integer;
begin
  if Time < LastSweep + 10000 then Exit;
  LastSweep := Time;
  for I := Visits.Count - 1 downto 0 do
    if TVisits(Visits.Objects[I]).Ends <= Time then
      Visits.Delete(I);
end;

function CountHere(const Key: string; Amount, Seconds: Integer; out Left: Integer): Integer;
var
  I: Integer;
  Item: TVisits;
  Time: Int64;
begin
  Result := 0;
  Left := 0;
  Time := ClockTicks;
  EnterCriticalSection(Lock);
  try
    Sweep(Time);
    if Visits.Find(Key, I) then
      Item := TVisits(Visits.Objects[I])
    else
    begin
      if Amount = 0 then Exit;
      Item := TVisits.Create;
      { A test can go back to a time before the start of the computer. }
      Item.Ends := Low(Int64);
      Visits.AddObject(Key, Item);
    end;
    if Item.Ends <= Time then
    begin
      if Amount = 0 then Exit;
      Item.Count := 0;
      Item.Ends := Time + Int64(Max(Seconds, 1)) * 1000;
    end;
    Inc(Item.Count, Amount);
    Result := Item.Count;
    Left := (Item.Ends - Time + 999) div 1000;
  finally
    LeaveCriticalSection(Lock);
  end;
end;

function CountUp(const Key: string; Amount, Seconds: Integer; out Left: Integer): Integer;
var
  Store: string;
begin
  Store := StoreName;
  if Store = '' then
    Result := CountHere(Key, Amount, Seconds, Left)
  else
    Result := SharedCount(Store, 'throttle:' + Key, Amount, Seconds, Left);
end;

{ TLimit }

function TLimit.By(const AKey: string): TLimit;
begin
  Result := Self;
  Result.Key := AKey;
end;

function NewLimit(Most, Seconds: Integer): TLimit;
begin
  Result.Most := Most;
  Result.Seconds := Seconds;
  Result.Key := '';
end;

class function Limit.PerSecond(Most: Integer): TLimit;
begin
  Result := NewLimit(Most, 1);
end;

class function Limit.PerMinute(Most: Integer): TLimit;
begin
  Result := NewLimit(Most, 60);
end;

class function Limit.PerMinutes(Minutes, Most: Integer): TLimit;
begin
  Result := NewLimit(Most, Minutes * 60);
end;

class function Limit.PerHour(Most: Integer): TLimit;
begin
  Result := NewLimit(Most, 3600);
end;

class function Limit.PerDay(Most: Integer): TLimit;
begin
  Result := NewLimit(Most, 24 * 3600);
end;

{ RateLimiter }

class function RateLimiter.Hit(const Key: string; Seconds: Integer): Integer;
var
  Left: Integer;
begin
  Result := CountUp(Key, 1, Seconds, Left);
end;

class function RateLimiter.Attempts(const Key: string): Integer;
var
  Left: Integer;
begin
  Result := CountUp(Key, 0, 0, Left);
end;

class function RateLimiter.TooMany(const Key: string; Most: Integer): Boolean;
begin
  Result := Attempts(Key) >= Most;
end;

class function RateLimiter.Remaining(const Key: string; Most: Integer): Integer;
begin
  Result := Max(Most - Attempts(Key), 0);
end;

class function RateLimiter.AvailableIn(const Key: string): Integer;
begin
  CountUp(Key, 0, 0, Result);
end;

class procedure RateLimiter.Clear(const Key: string);
var
  Store: string;
  I: Integer;
begin
  Store := StoreName;
  if Store <> '' then
  begin
    SharedClear(Store, 'throttle:' + Key);
    Exit;
  end;
  EnterCriticalSection(Lock);
  try
    if Visits.Find(Key, I) then
      Visits.Delete(I);
  finally
    LeaveCriticalSection(Lock);
  end;
end;

class procedure RateLimiter.Define(const Name: string; Limiter: TLimiter);
begin
  SetLength(Limiters, Length(Limiters) + 1);
  Limiters[High(Limiters)].Name := Name;
  Limiters[High(Limiters)].Limiter := Limiter;
end;

class function RateLimiter.LimitsOf(const Name: string; Request: TRequest): TLimits;
var
  I: Integer;
begin
  { The last one counts, so that a program can replace one of a library. }
  for I := High(Limiters) downto 0 do
    if Limiters[I].Name = Name then
      Exit(Limiters[I].Limiter(Request));
  raise EParavel.CreateFmt('There is no limit "%s". RateLimiter.Define makes one.', [Name]);
end;

class procedure RateLimiter.Reset;
begin
  EnterCriticalSection(Lock);
  try
    Visits.Clear;
  finally
    LeaveCriticalSection(Lock);
  end;
end;

initialization
  InitCriticalSection(Lock);
  Visits := TStringList.Create;
  Visits.CaseSensitive := True;
  Visits.UseLocale := False;
  Visits.OwnsObjects := True;
  Visits.Sorted := True;

{ Nothing is freed, because a thread may still use it. }
end.
