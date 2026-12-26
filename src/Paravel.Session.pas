{ What the program remembers about a browser between two requests. The browser
  only has a random number in a cookie. SESSION_DRIVER in .env says where the values are:

    file       storage/sessions. This is the default.
    database   the table sessions, which TSession.CreateTable makes in a migration. Several
               servers with one database need it. }
unit Paravel.Session;

{$mode delphi}{$H+}

interface

uses
  SysUtils, Classes, Paravel.Support;

type
  TSession = class
  private
    FId: string;
    FData: TData;
    { Values for one more request: those of the last one, and those of this one }
    FOld, FNew: TStringList;
    FStale: string;
    function GetValue(const Name: string): TData;
    procedure SetValue(const Name: string; const Value: TData);
    procedure Load;
  public
    { Id comes from the cookie. A wrong or old one makes a new session. }
    constructor Create(const AId: string);
    { The table for SESSION_DRIVER=database }
    class procedure CreateTable; static;
    class procedure DropTable; static;
    { Ends the sessions of all browsers. Returns how many }
    class function DeleteAll: Integer; static;
    destructor Destroy; override;
    procedure Save;
    function Has(const Name: string): Boolean;
    procedure Forget(const Name: string);
    { Returns the value and forgets it }
    function Pull(const Name: string): TData;
    { Keeps the value until the end of the next request }
    procedure Flash(const Name: string; const Value: TData);
    { Keeps what was flashed for one more request }
    procedure Reflash;
    { Forgets what was flashed in this request, when it has been shown already }
    procedure DropFlash;
    { Forgets everything }
    procedure Flush;
    { Another number for the same values. Do it when somebody logs in, so that a
      number that was known before is worth nothing. }
    procedure Regenerate;
    { The secret that forms have to send back }
    function Token: string;
    property Id: string read FId;
    property Values[const Name: string]: TData read GetValue write SetValue; default;
  end;

{ In minutes: SESSION_LIFETIME in .env }
function SessionLifetime: Integer;

implementation

uses
  {$ifdef UNIX}BaseUnix,{$endif} DateUtils, Paravel.Platform, Paravel.Crypto, Paravel.Database, Paravel.Model;

const
  TokenName = '_token';

var
  Lock: TRTLCriticalSection;

function SessionLifetime: Integer;
begin
  Result := Env('SESSION_LIFETIME', 120);
  if Result < 1 then
    Result := 1;
end;

{ Tests have a directory of their own. }
function SessionDirectory: string;
begin
  Result := Env('SESSION_PATH');
  if Result = '' then
    Result := BasePath('storage/sessions');
  Result := IncludeTrailingPathDelimiter(Result);
end;

function SessionFile(const Id: string): string;
begin
  Result := SessionDirectory + Id + '.json';
end;

{ The number becomes the name of a file, so nothing else may be in it. }
function ValidId(const Id: string): Boolean;
var
  I: Integer;
begin
  Result := Length(Id) = 40;
  if Result then
    for I := 1 to Length(Id) do
      if not (Id[I] in ['0'..'9', 'a'..'f']) then
        Exit(False);
end;

function HasEnded(const Search: TSearchRec): Boolean;
begin
  Result := (Now - Search.TimeStamp) * MinsPerDay >= SessionLifetime;
end;

function IsOld(const FileName: string): Boolean;
var
  Search: TSearchRec;
begin
  Result := FindFirst(FileName, 0, Search) <> 0;
  if not Result then
    Result := HasEnded(Search);
  FindClose(Search);
end;

{ The two places }

function InDatabase: Boolean;
var
  Driver: string;
begin
  Driver := Env('SESSION_DRIVER', 'file');
  Result := Driver = 'database';
  if not Result and (Driver <> 'file') then
    raise EParavel.CreateFmt('There is no session driver "%s". It can be file or database.',
      [Driver]);
end;

{ Whoever can read the table should not be able to take over a session. }
function SessionKey(const Id: string): string;
begin
  Result := ToHex(Sha256(Id));
end;

{ The time before which a session has ended }
function OldestTime: Int64;
begin
  Result := DateTimeToUnix(Now, False) - SessionLifetime * 60;
end;

function ReadSession(const Id: string; out Text: string): Boolean;
var
  Rows: TDataArray;
begin
  Text := '';
  if InDatabase then
  begin
    Rows := DB.Select('select `payload` from `sessions` where `id` = ? and `last_activity` > ?',
      [SessionKey(Id), OldestTime]);
    Result := Rows <> nil;
    if Result then
      Text := Rows[0]['payload'].AsString;
    Exit;
  end;
  Result := not IsOld(SessionFile(Id));
  if Result then
    try
      Text := ReadFileText(SessionFile(Id));
    except
      { Deleted a moment ago }
      Result := False;
    end;
end;

procedure WriteSession(const Id, Text: string);
var
  Name, Temporary: string;
begin
  if InDatabase then
  begin
    Table('sessions').Upsert([Pairs(['id', SessionKey(Id), 'payload', Text, 'last_activity',
      DateTimeToUnix(Now, False)])], ['id']);
    Exit;
  end;
  Name := SessionFile(Id);
  ForceDirectories(ExtractFileDir(Name));
  { Two requests of a browser can end at the same time. Each of them writes a file
    of its own first, so that nobody reads half of one. }
  Temporary := Name + '.' + RandomToken(4);
  WriteFileText(Temporary, Text);
  {$ifdef UNIX}
  fpChmod(Temporary, &600);
  {$endif}
  if ClockStands then
    FileSetDate(Temporary, DateTimeToFileDate(Now));
  if not ReplaceFile(Temporary, Name) then
    DeleteFile(Temporary);
end;

procedure DeleteSession(const Id: string);
begin
  if InDatabase then
    DB.Statement('delete from `sessions` where `id` = ?', [SessionKey(Id)])
  else
    DeleteFile(SessionFile(Id));
end;

{ Deletes the sessions that have ended }
procedure CleanUp;
var
  Search: TSearchRec;
  Dir: string;
begin
  if InDatabase then
  begin
    DB.Statement('delete from `sessions` where `last_activity` <= ?', [OldestTime]);
    Exit;
  end;
  Dir := SessionDirectory;
  if FindFirst(Dir + '*.json', 0, Search) = 0 then
    repeat
      if ValidId(ChangeFileExt(Search.Name, '')) and HasEnded(Search) then
        DeleteFile(Dir + Search.Name);
    until FindNext(Search) <> 0;
  FindClose(Search);
end;

constructor TSession.Create(const AId: string);
begin
  inherited Create;
  FOld := TStringList.Create;
  FNew := TStringList.Create;
  FData := TData.Map;
  FId := AId;
  if ValidId(FId) then
    Load
  else
    FId := '';
  if FId = '' then
    FId := RandomToken(20);
end;

destructor TSession.Destroy;
begin
  FOld.Free;
  FNew.Free;
  inherited Destroy;
end;

procedure TSession.Load;
var
  Saved: TData;
  Text: string;
  I: Integer;
begin
  { A browser cannot choose the number of a new session. }
  if not ReadSession(FId, Text) then
  begin
    FId := '';
    Exit;
  end;
  try
    Saved := ParseJson(Text);
  except
    on E: Exception do
    begin
      FId := '';
      Exit;
    end;
  end;
  if Saved['data'].Kind = dkMap then
    FData := Saved['data'];
  for I := 0 to Saved['flash'].Count - 1 do
    FOld.Add(Saved['flash'].At(I).AsString);
end;

procedure TSession.Save;
var
  Saved, Names: TData;
  I: Integer;
begin
  for I := 0 to FOld.Count - 1 do
    if FNew.IndexOf(FOld[I]) < 0 then
      FData.Remove(FOld[I]);
  Names := TData.List;
  for I := 0 to FNew.Count - 1 do
    Names.Add(FNew[I]);
  Saved := TData.Map;
  Saved['data'] := FData;
  Saved['flash'] := Names;
  WriteSession(FId, ToJson(Saved));
  if FStale <> '' then
    DeleteSession(FStale);
  FStale := '';
  if Random(50) = 0 then
    if TryEnterCriticalSection(Lock) <> 0 then
      try
        CleanUp;
      finally
        LeaveCriticalSection(Lock);
      end;
end;

class procedure TSession.CreateTable;
begin
  with Schema.CreateTable('sessions') do
  begin
    Str('id', 64).Primary;
    LongText('payload');
    BigInt('last_activity').Index;
  end;
end;

class procedure TSession.DropTable;
begin
  Schema.DropIfExists('sessions');
end;

class function TSession.DeleteAll: Integer;
var
  Search: TSearchRec;
begin
  if InDatabase then
    Exit(DB.Statement('delete from `sessions`', []));
  Result := 0;
  if FindFirst(SessionDirectory + '*.json', 0, Search) = 0 then
    repeat
      if DeleteFile(SessionDirectory + Search.Name) then
        Inc(Result);
    until FindNext(Search) <> 0;
  FindClose(Search);
end;

function TSession.GetValue(const Name: string): TData;
begin
  Result := FData.Get(Name);
end;

procedure TSession.SetValue(const Name: string; const Value: TData);
begin
  FData[Name] := Value;
  { A value that stays, though it was flashed before }
  if FOld.IndexOf(Name) >= 0 then
    FOld.Delete(FOld.IndexOf(Name));
end;

function TSession.Has(const Name: string): Boolean;
begin
  Result := not FData.Get(Name).IsNull;
end;

procedure TSession.Forget(const Name: string);
begin
  FData.Remove(Name);
end;

function TSession.Pull(const Name: string): TData;
begin
  Result := GetValue(Name);
  Forget(Name);
end;

procedure TSession.Flash(const Name: string; const Value: TData);
begin
  FData[Name] := Value;
  if FNew.IndexOf(Name) < 0 then
    FNew.Add(Name);
end;

procedure TSession.Reflash;
var
  I: Integer;
begin
  for I := 0 to FOld.Count - 1 do
    if FNew.IndexOf(FOld[I]) < 0 then
      FNew.Add(FOld[I]);
end;

procedure TSession.DropFlash;
var
  I: Integer;
begin
  for I := 0 to FNew.Count - 1 do
    FData.Remove(FNew[I]);
  FNew.Clear;
end;

procedure TSession.Flush;
begin
  FData := TData.Map;
  FOld.Clear;
  FNew.Clear;
end;

procedure TSession.Regenerate;
begin
  if FStale = '' then
    FStale := FId;
  FId := RandomToken(20);
  FData.Remove(TokenName);
end;

function TSession.Token: string;
begin
  Result := FData[TokenName].AsString;
  if Result = '' then
  begin
    Result := RandomToken(20);
    FData[TokenName] := Result;
  end;
end;

initialization
  InitCriticalSection(Lock);
  Randomize;
end.
