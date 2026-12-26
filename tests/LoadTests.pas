{ Tests of the command load:test. The whole command runs in tests/run.sh with the example Notes. }
unit LoadTests;

{$mode delphi}{$H+}

interface

procedure TestLoad;

implementation

uses
  SysUtils, Testing, Paravel.Support, Paravel.Platform, Paravel.LoadTest;

function ErrorOf(const Json: string; const Args: TStringArray): string;
begin
  Result := '';
  try
    LoadSettings(Json, Args);
  except
    on E: EParavel do Result := E.Message;
  end;
end;

function CommandError(const Args: TStringArray): string;
begin
  Result := '';
  try
    RunLoadTest(Args);
  except
    on E: EParavel do Result := E.Message;
  end;
end;

procedure TestSettings;
var
  Settings: TData;
begin
  Settings := LoadSettings('', nil);
  CheckEquals(32, Settings['users'].AsInteger, 'the users without a setting');
  Settings := LoadSettings('{"users": 4, "p95": 200, "prices": {"free": 5}}', ['--users=8']);
  CheckEquals(8, Settings['users'].AsInteger, 'the command line comes first');
  CheckEquals(200, Settings['p95'].AsInteger, 'the file');
  CheckEquals(5, Settings.Get('prices.free').AsInteger, 'a price of the file');
  CheckEquals('t3.nano', Settings.Get('prices.servers.0.name').AsString, 'the other prices stay');
  CheckHas('no setting "user"', ErrorOf('{"user": 4}', nil), 'an unknown setting');
  CheckHas('no option --user', ErrorOf('', ['--user=4']), 'an unknown option');
  CheckHas('no option --steps', ErrorOf('', ['--steps=/']), 'steps are only in the file');
  CheckHas('--users has to be a number from 1 to 1000', ErrorOf('', ['--users=0']), 'too few');
  CheckHas('--p95 has to be', ErrorOf('', ['--p95=fast']), 'no number');
  CheckHas('has to be a map', ErrorOf('[]', nil), 'a list');
  CheckHas('prices.servers', ErrorOf('{"prices": {"servers": []}}', nil), 'no servers');
  CheckHas('a.cpu', ErrorOf('{"prices": {"servers": [{"name": "a", "memory": 1, "price": 1}]}}', nil),
    'a server without processors');
end;

procedure TestPercentile;
var
  Times: TTimes;
  I: Integer;
begin
  Times := nil;
  Check(Percentile(Times, 0.95) = 0, 'no times');
  SetLength(Times, 100);
  for I := 0 to 99 do
    Times[I] := (I * 37) mod 100 + 1;
  Check(Percentile(Times, 0.95) = 95, '95 of 100');
  Check((Times[0] = 1) and (Times[99] = 100), 'they are sorted');
  Check(Percentile(Times, 1) = 100, 'all');
  SetLength(Times, 1);
  Check(Percentile(Times, 0.95) = 1, 'a single one');
end;

procedure TestCost;
var
  Usage: TLoadUsage;
  Settings, Cost: TData;
begin
  Settings := LoadSettings('{"month": 2628000, "peak": 10, "prices": {"extra": 1, "traffic": 2, ' +
    '"free": 1, "servers": [' +
    '{"name": "small", "cpu": 2, "base": 0.1, "memory": 0.5, "price": 4},' +
    '{"name": "middle", "cpu": 2, "base": 0.5, "memory": 1, "price": 8},' +
    '{"name": "large", "cpu": 4, "memory": 4, "price": 30}]}}', nil);
  { One request in a second, and ten at the busiest time }
  Usage.Cpu := 0.05;
  Usage.Idle := 0;
  Usage.Memory := 100 * 1024 * 1024;
  Usage.Traffic := 1024;
  Cost := LoadCost(Usage, Settings);
  CheckEquals('small', Cost['server'].AsString, 'the cheapest one');
  { min(0.1 / 0.05, 1.4 / 0.05 / 10) = 2 in a second }
  Check(Abs(Cost.Get('servers.0.requests').AsInteger - 5256000) <= 1, 'limited all the time');
  { min(0.5 / 0.05, 2.8) = 2.8 }
  Check(Abs(Cost.Get('servers.1.requests').AsInteger - 7358400) <= 1, 'limited at the busiest time');
  Check(Abs(Cost['trafficGB'].AsFloat - 2.50626) < 0.001, 'the traffic');
  Check(Abs(Cost['trafficPrice'].AsFloat - 3.01251) < 0.001, 'some of it is free');
  Check(Abs(Cost['total'].AsFloat - 8.01251) < 0.001, 'everything together');

  { A program that never rests }
  Usage.Idle := 0.3;
  Cost := LoadCost(Usage, Settings);
  CheckEquals('middle', Cost['server'].AsString, 'the time without requests costs too');
  CheckEquals(0, Cost.Get('servers.0.requests').AsInteger, 'the small one takes nothing');
  Usage.Idle := 0;
  Usage.Memory := 900 * 1024 * 1024;
  CheckEquals('large', LoadCost(Usage, Settings)['server'].AsString, 'much memory');
  Usage.Memory := 0;
  Usage.Cpu := 1;
  Cost := LoadCost(Usage, Settings);
  Check(Cost['server'].IsNull and Cost['total'].IsNull, 'none is enough');
  Usage.Cpu := 0.05;
  Settings['slower'] := 3;
  CheckEquals('large', LoadCost(Usage, Settings)['server'].AsString, 'a slower processor');
end;

procedure TestUsage;
var
  Before, After: Double;
  Memory: Int64;
  Start: QWord;
begin
  Check(ProgramUsage(GetProcessID, Before, Memory), 'this program');
  Check((Memory > 1024 * 1024) and (Memory < Int64(4) * 1024 * 1024 * 1024), 'its memory');
  Start := GetTickCount64;
  repeat until GetTickCount64 - Start >= 300;
  ProgramUsage(GetProcessID, After, Memory);
  { Another program may have had the processor for a part of it. }
  Check((After - Before > 0.05) and (After - Before < 1), Format('300 ms of work are %.3f s',
    [After - Before]));
  Check(not ProgramUsage(2000000000, Before, Memory), 'no such program');
end;

procedure TestRefused;
begin
  CheckHas('is another computer', CommandError(['--url=https://example.com']), 'another server');
  CheckHas('is another computer', CommandError(['--url=http://localhost@example.com']),
    'one that looks like this computer');
  CheckHas('is another computer', CommandError(['--url=http://localhost.example.com']),
    'another one that does');
  CheckHas('begins with https://', CommandError(['--url=example.com']), 'no address');
  SetEnv('APP_ENV', 'production');
  CheckHas('APP_ENV is production', CommandError(nil), 'in production');
  SetEnv('APP_ENV', 'testing');
end;

procedure TestLoad;
begin
  TestSettings;
  TestPercentile;
  TestCost;
  TestUsage;
  TestRefused;
end;

end.
