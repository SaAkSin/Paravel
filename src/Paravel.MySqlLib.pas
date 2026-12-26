{ The parts of the client library of MySQL that Paravel.Database uses. The library is
  loaded when it is first needed, so that programs start without it. Homebrew
  has it: brew install mysql-client@8.4. On Windows, libmysql.dll of the server is found, or
  one next to the program. }
unit Paravel.MySqlLib;

{$mode delphi}{$H+}

interface

uses
  SysUtils;

const
  { The numbers have been the same since MySQL 8.0. }
  MYSQL_OPT_CONNECT_TIMEOUT = 0;
  MYSQL_SET_CHARSET_NAME = 7;
  MYSQL_OPT_LOCAL_INFILE = 8;
  MYSQL_OPT_PROTOCOL = 9;
  MYSQL_OPT_SSL_MODE = 35;
  MYSQL_OPT_GET_SERVER_PUBLIC_KEY = 36;

  MYSQL_PROTOCOL_TCP = 1;
  MYSQL_PROTOCOL_SOCKET = 2;

  SSL_MODE_DISABLED = 1;
  SSL_MODE_PREFERRED = 2;
  SSL_MODE_REQUIRED = 3;

  CLIENT_MULTI_RESULTS = 1 shl 17;

  { Errors after which there is no connection any more }
  ER_SERVER_SHUTDOWN = 1053;
  CR_SERVER_GONE_ERROR = 2006;
  CR_SERVER_LOST = 2013;
  CR_SERVER_LOST_EXTENDED = 2055;
  ER_CLIENT_INTERACTION_TIMEOUT = 4031;

  ER_QUERY_INTERRUPTED = 1317;

  NOT_NULL_FLAG = 1;
  PRI_KEY_FLAG = 2;
  UNSIGNED_FLAG = 32;
  AUTO_INCREMENT_FLAG = 512;

  { The character set of columns that hold bytes and not text }
  BinaryCharset = 63;

type
  { They are known only to the library. }
  PMySqlHandle = type Pointer;
  PMySqlResult = type Pointer;

  CULong = {$ifdef WINDOWS}LongWord{$else}PtrUInt{$endif};
  PCULong = ^CULong;

  PMySqlField = ^TMySqlField;
  TMySqlField = record
    Name, OrgName, Table, OrgTable, Db, Catalog, Def: PAnsiChar;
    Length, MaxLength: CULong;
    NameLength, OrgNameLength, TableLength, OrgTableLength, DbLength,
      CatalogLength, DefLength: LongWord;
    Flags, Decimals, Charset: LongWord;
    Kind: LongInt;
    Extension: Pointer;
  end;

var
  mysql_server_init: function(Count: LongInt; Args, Groups: PPAnsiChar): LongInt; cdecl;
  mysql_thread_init: function: ByteBool; cdecl;
  mysql_thread_end: procedure; cdecl;
  mysql_init: function(Handle: PMySqlHandle): PMySqlHandle; cdecl;
  mysql_options: function(Handle: PMySqlHandle; Option: LongInt; Value: Pointer): LongInt; cdecl;
  mysql_real_connect: function(Handle: PMySqlHandle; Host, User, Password, Database: PAnsiChar;
    Port: LongWord; Socket: PAnsiChar; Flags: CULong): PMySqlHandle; cdecl;
  mysql_close: procedure(Handle: PMySqlHandle); cdecl;
  mysql_errno: function(Handle: PMySqlHandle): LongWord; cdecl;
  mysql_error: function(Handle: PMySqlHandle): PAnsiChar; cdecl;
  mysql_get_server_info: function(Handle: PMySqlHandle): PAnsiChar; cdecl;
  mysql_thread_id: function(Handle: PMySqlHandle): CULong; cdecl;
  mysql_real_query: function(Handle: PMySqlHandle; Text: PAnsiChar; Size: CULong): LongInt; cdecl;
  mysql_field_count: function(Handle: PMySqlHandle): LongWord; cdecl;
  mysql_use_result: function(Handle: PMySqlHandle): PMySqlResult; cdecl;
  mysql_num_fields: function(Res: PMySqlResult): LongWord; cdecl;
  mysql_fetch_fields: function(Res: PMySqlResult): PMySqlField; cdecl;
  mysql_fetch_row: function(Res: PMySqlResult): PPAnsiChar; cdecl;
  mysql_fetch_lengths: function(Res: PMySqlResult): PCULong; cdecl;
  mysql_free_result: procedure(Res: PMySqlResult); cdecl;
  mysql_next_result: function(Handle: PMySqlHandle): LongInt; cdecl;
  mysql_affected_rows: function(Handle: PMySqlHandle): QWord; cdecl;
  mysql_insert_id: function(Handle: PMySqlHandle): QWord; cdecl;
  mysql_warning_count: function(Handle: PMySqlHandle): LongWord; cdecl;
  mysql_info: function(Handle: PMySqlHandle): PAnsiChar; cdecl;

{ Loads the library the first time, from any thread. Raises an exception without
  it. }
procedure LoadMySqlLibrary;

implementation

uses
  DynLibs, Paravel.Platform;

const
  FileName = {$ifdef WINDOWS}'libmysql.dll'{$else}
    {$ifdef DARWIN}'libmysqlclient.dylib'{$else}'libmysqlclient.so'{$endif}{$endif};

var
  Lock: TRTLCriticalSection;
  Handle: TLibHandle = NilHandle;

{ The variable PARAVEL_LIBMYSQL comes first, then the bundle of the program, then
  the places of Homebrew and of the installer of MySQL. 8.4 is preferred, since
  it can still sign in with mysql_native_password by itself. }
function FindLibrary: string;
{$ifdef DARWIN}
const
  Dirs: array[0..12] of string = (
    '/opt/homebrew/opt/mysql-client@8.4/lib/', '/opt/homebrew/opt/mysql@8.4/lib/',
    '/opt/homebrew/opt/mysql-client@8.0/lib/', '/opt/homebrew/opt/mysql@8.0/lib/',
    '/opt/homebrew/opt/mysql-client/lib/', '/opt/homebrew/opt/mysql/lib/',
    '/usr/local/opt/mysql-client@8.4/lib/', '/usr/local/opt/mysql@8.4/lib/',
    '/usr/local/opt/mysql-client@8.0/lib/', '/usr/local/opt/mysql@8.0/lib/',
    '/usr/local/opt/mysql-client/lib/', '/usr/local/opt/mysql/lib/',
    '/usr/local/mysql/lib/');
var
  I: Integer;
{$endif}
begin
  Result := EnvironmentValue('PARAVEL_LIBMYSQL');
  if Result <> '' then Exit;
  {$ifndef WINDOWS}
  Result := ExpandFileName(ExtractFilePath(ExpandFileName(ParamStr(0))) +
    '../Frameworks/' + FileName);
  if FileExists(Result) then Exit;
  {$endif}
{$ifdef DARWIN}
  for I := 0 to High(Dirs) do
  begin
    Result := Dirs[I] + FileName;
    if FileExists(Result) then Exit;
  end;
  Result := '';
{$else}
  { The system knows where it is. }
  Result := FileName;
{$endif}
end;

procedure Load;
var
  Path: string;
  Loaded: TLibHandle;

  function Find(const Name: string): Pointer;
  begin
    Result := GetProcAddress(Loaded, Name);
    if Result = nil then
      raise Exception.CreateFmt('%s has no %s.', [Path, Name]);
  end;

begin
  Path := FindLibrary;
  if Path = '' then
    raise Exception.Create('The MySQL client library was not found. ' +
      'Install it with: brew install mysql-client@8.4');
  Loaded := LoadFirstLibrary([Path]);
{$ifdef WINDOWS}
  if (Loaded = NilHandle) and (Path = FileName) then
  begin
    Path := EnvironmentValue('ProgramFiles') + '\MySQL\MySQL Server ';
    Loaded := LoadFirstLibrary([Path + '8.4\lib\' + FileName, Path + '8.0\lib\' + FileName]);
    Path := FileName;
  end;
  if Loaded = NilHandle then
    raise Exception.Create('The MySQL client library was not found. Put libmysql.dll of MySQL ' +
      'next to the program, or its place into PARAVEL_LIBMYSQL.');
{$endif}
{$ifdef LINUX}
  { Without the packages for developers, the file only has the name with its version:
    24 is 8.4, and 21 is 8.0. }
  if (Loaded = NilHandle) and (Path = FileName) then
    Loaded := LoadLibrary(FileName + '.24');
  if (Loaded = NilHandle) and (Path = FileName) then
    Loaded := LoadLibrary(FileName + '.21');
{$endif}
  if Loaded = NilHandle then
    raise Exception.Create('The MySQL client library cannot be loaded: ' + GetLoadErrorStr);
  @mysql_server_init := Find('mysql_server_init');
  @mysql_thread_init := Find('mysql_thread_init');
  @mysql_thread_end := Find('mysql_thread_end');
  @mysql_init := Find('mysql_init');
  @mysql_options := Find('mysql_options');
  @mysql_real_connect := Find('mysql_real_connect');
  @mysql_close := Find('mysql_close');
  @mysql_errno := Find('mysql_errno');
  @mysql_error := Find('mysql_error');
  @mysql_get_server_info := Find('mysql_get_server_info');
  @mysql_thread_id := Find('mysql_thread_id');
  @mysql_real_query := Find('mysql_real_query');
  @mysql_field_count := Find('mysql_field_count');
  @mysql_use_result := Find('mysql_use_result');
  @mysql_num_fields := Find('mysql_num_fields');
  @mysql_fetch_fields := Find('mysql_fetch_fields');
  @mysql_fetch_row := Find('mysql_fetch_row');
  @mysql_fetch_lengths := Find('mysql_fetch_lengths');
  @mysql_free_result := Find('mysql_free_result');
  @mysql_next_result := Find('mysql_next_result');
  @mysql_affected_rows := Find('mysql_affected_rows');
  @mysql_insert_id := Find('mysql_insert_id');
  @mysql_warning_count := Find('mysql_warning_count');
  @mysql_info := Find('mysql_info');
  if mysql_server_init(0, nil, nil) <> 0 then
    raise Exception.Create('The MySQL client library cannot be started.');
  Handle := Loaded;
end;

procedure LoadMySqlLibrary;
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
