{ The time when the program shows nothing but a page that says so, for example while the
  database changes:

    bin/Shop down --retry=60 --secret=let-me-in
    bin/Shop up

  Whoever opens /let-me-in gets a cookie and sees the program as always. The page is
  resources/views/errors/503.blade.html, when there is one. Files in public are still sent.
  The workers of the queue wait, and tasks of the schedule are left out, unless they say
  EvenInMaintenanceMode.

  It is a file in storage, so each server has to be told. }
unit Paravel.Maintenance;

{$mode delphi}{$H+}

interface

uses
  SysUtils, Paravel.Support, Paravel.Http;

type
  Maintenance = class
  public
    class function IsDown: Boolean; static;
    { Options has retry and refresh in seconds, status, secret, and except: a list of
      patterns such as api/*. All of them may be missing. }
    class procedure Down(const Options: TData); static;
    { False when it was up already }
    class function Up: Boolean; static;
    { The options, or NULL while the program is up }
    class function State: TData; static;
    { Whether this request goes on. When it does not, Answer is either nil, and the page with
      Status is due, or leads to the start page with the cookie for the secret. }
    class function LetsIn(Request: TRequest; const Options: TData; out Answer: TResponse): Boolean;
      static;
  end;

implementation

uses
  DateUtils, Paravel.Platform, Paravel.Crypto;

const
  CookieName = 'paravel_maintenance';
  CookieHours = 12;

function DownFile: string;
begin
  Result := BasePath('storage/down.json');
end;

class function Maintenance.IsDown: Boolean;
begin
  Result := FileExists(DownFile);
end;

class procedure Maintenance.Down(const Options: TData);
var
  Temporary: string;
begin
  ForceDirectories(ExtractFileDir(DownFile));
  { No request should read half of it. }
  Temporary := DownFile + '.' + RandomToken(4);
  WriteFileText(Temporary, ToJson(Options));
  if not ReplaceFile(Temporary, DownFile) then
  begin
    DeleteFile(Temporary);
    raise EParavel.Create('The file ' + DownFile + ' cannot be written.');
  end;
end;

class function Maintenance.Up: Boolean;
begin
  Result := IsDown;
  if Result and not DeleteFile(DownFile) then
    raise EParavel.Create('The file ' + DownFile + ' cannot be deleted.');
end;

class function Maintenance.State: TData;
begin
  Result := TData.Null;
  if not IsDown then Exit;
  try
    Result := ParseJson(ReadFileText(DownFile));
  except
    { Gone since then, or written by hand. An empty file is enough to be down. }
    if not IsDown then Exit;
  end;
  if Result.Kind <> dkMap then
    Result := TData.Map;
end;

{ The cookie has the time when it ends, and a signature. The secret itself stays here. }
function Signature(const Ends, Secret: string): string;
begin
  Result := ToHex(HmacSha256('maintenance ' + Ends, Secret));
end;

function HasPass(Request: TRequest; const Secret: string): Boolean;
var
  Cookie, Ends: string;
  Dot: Integer;
begin
  Cookie := Request.Cookie(CookieName);
  Dot := Pos('.', Cookie);
  Ends := Copy(Cookie, 1, Dot - 1);
  Result := (Dot > 1) and SameSecret(Signature(Ends, Secret), Copy(Cookie, Dot + 1, MaxInt)) and
    (StrToInt64Def(Ends, 0) > DateTimeToUnix(Now, False));
end;

class function Maintenance.LetsIn(Request: TRequest; const Options: TData;
  out Answer: TResponse): Boolean;
var
  I: Integer;
  Secret, Ends: string;
begin
  Answer := nil;
  for I := 0 to Options['except'].Count - 1 do
    if Request.Matches(Options['except'].At(I).AsString) then
      Exit(True);
  Secret := Options['secret'].AsString;
  if Secret = '' then Exit(False);
  if HasPass(Request, Secret) then Exit(True);
  Result := False;
  if not SameSecret('/' + Secret, UrlDecode(Request.Path)) then Exit;
  Ends := IntToStr(DateTimeToUnix(Now, False) + CookieHours * 3600);
  Answer := Redirect('/');
  Answer.WithCookie(CookieName, Ends + '.' + Signature(Ends, Secret), CookieHours * 60);
end;

end.
