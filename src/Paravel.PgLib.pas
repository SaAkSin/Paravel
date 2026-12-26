{ The parts of the client library of PostgreSQL that Paravel.Database uses. The library is
  loaded when it is first needed, so that programs start without it. Homebrew has it:
  brew install libpq. On Debian and Ubuntu it is libpq5. On Windows, that of the server is
  found, or libpq.dll next to the program. }
unit Paravel.PgLib;

{$mode delphi}{$H+}

interface

const
  CONNECTION_OK = 0;

  PGRES_EMPTY_QUERY = 0;
  PGRES_COMMAND_OK = 1;
  PGRES_TUPLES_OK = 2;

  PG_DIAG_SQLSTATE = Ord('C');

type
  { They are known only to the library. }
  PPgLink = type Pointer;
  PPgResult = type Pointer;

var
  PQconnectdbParams: function(Names, Values: PPAnsiChar; Expand: LongInt): PPgLink; cdecl;
  PQfinish: procedure(Link: PPgLink); cdecl;
  PQstatus: function(Link: PPgLink): LongInt; cdecl;
  PQconsumeInput: function(Link: PPgLink): LongInt; cdecl;
  PQerrorMessage: function(Link: PPgLink): PAnsiChar; cdecl;
  PQexec: function(Link: PPgLink; Sql: PAnsiChar): PPgResult; cdecl;
  PQexecParams: function(Link: PPgLink; Sql: PAnsiChar; Count: LongInt; Types: Pointer;
    Values: PPAnsiChar; Sizes, Formats: Pointer; ResultFormat: LongInt): PPgResult; cdecl;
  PQresultStatus: function(Res: PPgResult): LongInt; cdecl;
  PQresultErrorMessage: function(Res: PPgResult): PAnsiChar; cdecl;
  PQresultErrorField: function(Res: PPgResult; Field: LongInt): PAnsiChar; cdecl;
  PQclear: procedure(Res: PPgResult); cdecl;
  PQntuples: function(Res: PPgResult): LongInt; cdecl;
  PQnfields: function(Res: PPgResult): LongInt; cdecl;
  PQfname: function(Res: PPgResult; Column: LongInt): PAnsiChar; cdecl;
  PQftype: function(Res: PPgResult; Column: LongInt): LongWord; cdecl;
  PQgetisnull: function(Res: PPgResult; Row, Column: LongInt): LongInt; cdecl;
  PQgetvalue: function(Res: PPgResult; Row, Column: LongInt): PAnsiChar; cdecl;
  PQgetlength: function(Res: PPgResult; Row, Column: LongInt): LongInt; cdecl;
  PQcmdTuples: function(Res: PPgResult): PAnsiChar; cdecl;

{ Loads the library the first time, from any thread. Raises an exception without it. }
procedure LoadPgLibrary;

implementation

uses
  SysUtils, DynLibs, Paravel.Platform;

const
  {$ifdef DARWIN}
  Places: array[0..7] of string = ('/opt/homebrew/opt/libpq/lib/libpq.5.dylib',
    '/opt/homebrew/opt/postgresql@18/lib/postgresql/libpq.5.dylib',
    '/opt/homebrew/opt/postgresql@17/lib/postgresql/libpq.5.dylib',
    '/opt/homebrew/opt/postgresql@17/lib/libpq.5.dylib',
    '/opt/homebrew/opt/postgresql@16/lib/postgresql/libpq.5.dylib',
    '/usr/local/opt/libpq/lib/libpq.5.dylib',
    '/usr/local/opt/postgresql@17/lib/libpq.5.dylib',
    '/Applications/Postgres.app/Contents/Versions/latest/lib/libpq.5.dylib');
  {$else}{$ifdef WINDOWS}
  Places: array[0..0] of string = ('libpq.dll');
  {$else}
  Places: array[0..1] of string = ('libpq.so.5', 'libpq.so');
  {$endif}{$endif}

var
  Lock: TRTLCriticalSection;
  Handle: TLibHandle = NilHandle;

procedure Load;
var
  Loaded: TLibHandle;
  Name: string;
  {$ifdef WINDOWS}
  Version: Integer;
  {$endif}

  function Find(const Name: string): Pointer;
  begin
    Result := GetProcAddress(Loaded, Name);
    if Result = nil then
      raise Exception.CreateFmt('The PostgreSQL client library has no %s.', [Name]);
  end;

begin
  Loaded := NilHandle;
  { The variable PARAVEL_LIBPQ comes first, then the bundle of the program. }
  Name := EnvironmentValue('PARAVEL_LIBPQ');
  if Name <> '' then
    Loaded := LoadFirstLibrary([Name])
  else
  begin
    {$ifndef WINDOWS}
    Name := ExpandFileName(ExtractFilePath(ExpandFileName(ParamStr(0))) +
      '../Frameworks/libpq.5.dylib');
    if FileExists(Name) then
      Loaded := LoadLibrary(Name);
    {$endif}
    if Loaded = NilHandle then
      Loaded := LoadFirstLibrary(Places);
    {$ifdef WINDOWS}
    for Version := 19 downto 13 do
      if Loaded = NilHandle then
        Loaded := LoadFirstLibrary([EnvironmentValue('ProgramFiles') + '\PostgreSQL\' +
          IntToStr(Version) + '\bin\libpq.dll']);
    {$endif}
  end;
  if Loaded = NilHandle then
    raise Exception.Create('The PostgreSQL client library was not found. ' + {$ifdef WINDOWS}
      'Put libpq.dll and the libraries beside it from PostgreSQL next to the program.'
      {$else}'Install it with: ' +
      {$ifdef DARWIN}'brew install libpq'{$else}'apt install libpq5'{$endif}{$endif});
  @PQconnectdbParams := Find('PQconnectdbParams');
  @PQfinish := Find('PQfinish');
  @PQstatus := Find('PQstatus');
  @PQconsumeInput := Find('PQconsumeInput');
  @PQerrorMessage := Find('PQerrorMessage');
  @PQexec := Find('PQexec');
  @PQexecParams := Find('PQexecParams');
  @PQresultStatus := Find('PQresultStatus');
  @PQresultErrorMessage := Find('PQresultErrorMessage');
  @PQresultErrorField := Find('PQresultErrorField');
  @PQclear := Find('PQclear');
  @PQntuples := Find('PQntuples');
  @PQnfields := Find('PQnfields');
  @PQfname := Find('PQfname');
  @PQftype := Find('PQftype');
  @PQgetisnull := Find('PQgetisnull');
  @PQgetvalue := Find('PQgetvalue');
  @PQgetlength := Find('PQgetlength');
  @PQcmdTuples := Find('PQcmdTuples');
  Handle := Loaded;
end;

procedure LoadPgLibrary;
begin
  EnterCriticalSection(Lock);
  try
    if Handle = NilHandle then
      Load;
  finally
    LeaveCriticalSection(Lock);
  end;
end;

initialization
  InitCriticalSection(Lock);

{ The section is not freed, because a thread may still use it. }
end.
