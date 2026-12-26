{ Connections to SQLite, MySQL and PostgreSQL, tables and migrations. The query builder is
  in Paravel.Model. }
unit Paravel.Database;

{$mode delphi}{$H+}{$pointermath on}

interface

uses
  SysUtils, Classes, Paravel.Support;

type
  EDatabase = class(EParavel)
  private
    FSql: string;
    FUnique: Boolean;
  public
    { The statement that failed, without its values }
    property Sql: string read FSql;
    { A value exists already in a unique column }
    property IsDuplicate: Boolean read FUnique;
  end;

  { SQL that goes into a statement as it is. Never put input into it. }
  TRawSql = class(TDataObject)
  private
    FSql: string;
  public
    constructor Create(const ASql: string); reintroduce;
    function ToText: string; override;
    property Sql: string read FSql;
  end;

  { One connection, for one thread at a time }
  TConnection = class
  private
    FDatabase, FPrefix: string;
    FLevel: Integer;
  protected
    { DB_HOST, or DB_REPORTS_HOST for the connection reports }
    function Setting(const Name: string; const Default: string = ''): string;
    { Values are in the place of question marks. Rows may be nil. }
    procedure Run(const Sql: string; const Values: array of TData; Rows: PDataArray); virtual; abstract;
  public
    { All rows, each of them a map }
    function Select(const Sql: string; const Values: array of TData): TDataArray;
    { Returns how many rows have changed }
    function Execute(const Sql: string; const Values: array of TData): Int64;
    procedure BeginTransaction;
    procedure Commit;
    procedure Rollback;
    function LastId: Int64; virtual; abstract;
    { Execute for an insert. Returns the number that the database gave to the row. }
    function ExecuteInsert(const Sql: string; const Values: array of TData; const Table,
      Key: string): Int64; virtual;
    function ChangedRows: Int64; virtual; abstract;
    function HasTable(const Name: string): Boolean; virtual; abstract;
    function Columns(const Table: string): TStringArray; virtual; abstract;
    { sqlite, mysql or pgsql }
    function Driver: string; virtual; abstract;
    property Database: string read FDatabase;
    { How many transactions are inside of each other }
    property Level: Integer read FLevel;
  end;

  { Rolls back when it goes out of scope without Commit:
      Transaction := DB.Transaction;
      ...
      Transaction.Commit; }
  ITransaction = interface
    procedure Commit;
    procedure Rollback;
  end;

  TQueryEvent = procedure(const Sql: string; Milliseconds: Integer);

  { The connection of this thread. The settings come from .env: DB_CONNECTION,
    DB_DATABASE, DB_HOST, DB_PORT, DB_SOCKET, DB_USERNAME and DB_PASSWORD. A second
    connection has a name, and settings with that name in them: DB.Connection('reports') has
    DB_REPORTS_CONNECTION, DB_REPORTS_DATABASE and so on. }
  DB = class
  public
    class function Connection(const Name: string = ''): TConnection; static;
    { Closes the connections of this thread }
    class procedure Disconnect; static;
    class function Raw(const Sql: string): TRawSql; static;
    { Rows for SQL with question marks: DB.Select('... where id = ?', [5]) }
    class function Select(const Sql: string; const Values: array of TData): TDataArray; overload; static;
    class function Select(const Sql: string): TDataArray; overload; static;
    class function Statement(const Sql: string; const Values: array of TData): Int64; overload; static;
    class function Statement(const Sql: string): Int64; overload; static;
    class function Transaction(const Connection: string = ''): ITransaction; static;
    { Undoes what a request has left open }
    class procedure RollbackAll; static;
    { For tests: begins a transaction around all requests until ReleaseTransaction, which
      undoes everything. RollbackAll leaves it alone. }
    class procedure HoldTransaction; static;
    class procedure ReleaseTransaction; static;
  end;

  TBlueprint = class;

  TColumn = class
  private
    FAfter, FComment, FDefault, FKind, FName, FOnDelete, FReferences: string;
    FAutoIncrement, FChange, FIndex, FNullable, FPrimary, FUnique, FUnsigned: Boolean;
    FTable: TBlueprint;
    function Definition(Driver: string; Adding: Boolean): string;
    { The type of the column in PostgreSQL }
    function PgKind: string;
    function PgDefault: string;
  public
    function Nullable: TColumn;
    function Default(const Value: TData): TColumn;
    { The time of the insert }
    function UseCurrent: TColumn;
    function Unique: TColumn;
    function Index: TColumn;
    function Primary: TColumn;
    function Unsigned: TColumn;
    function Comment(const Text: string): TColumn;
    { MySQL only }
    function After(const Column: string): TColumn;
    { A foreign key. user_id leads to users by itself. }
    function Constrained(const Table: string = ''; const Column: string = 'id'): TColumn;
    function CascadeOnDelete: TColumn;
    function NullOnDelete: TColumn;
    function RestrictOnDelete: TColumn;
    { Gives a column that exists this type, and Nullable and Default as they are here.
      Its keys stay, and Unique, Index and Constrained make new ones. }
    function Change: TColumn;
    property Name: string read FName;
  end;

  { The columns of a table that is made or changed. It takes effect with the next
    use of Schema, or at the end of the migration. }
  TBlueprint = class
  private
    FColumns: TList;
    FCommands: TStringList;
    FCreating, FIfMissing: Boolean;
    FName: string;
    function IndexName(const Columns: array of string; const Kind: string): string;
    { SQLite cannot change a column, so the table is made again, with everything
      that is in it. Definition is empty to take only the foreign key away. }
    procedure ChangeLite(Connection: TConnection; const Column, Definition: string);
    procedure Build(Connection: TConnection);
  public
    constructor Create(const AName: string);
    destructor Destroy; override;
    function Add(const Kind, AName: string): TColumn;
    function Id(const AName: string = 'id'): TColumn;
    { A text with a limit: varchar }
    function Str(const AName: string; Length: Integer = 255): TColumn;
    function Text(const AName: string): TColumn;
    function LongText(const AName: string): TColumn;
    function Int(const AName: string): TColumn;
    function BigInt(const AName: string): TColumn;
    function SmallInt(const AName: string): TColumn;
    function TinyInt(const AName: string): TColumn;
    function Bool(const AName: string): TColumn;
    function Decimal(const AName: string; Digits: Integer = 8; Places: Integer = 2): TColumn;
    function Double(const AName: string): TColumn;
    function Date(const AName: string): TColumn;
    function Time(const AName: string): TColumn;
    function DateTime(const AName: string): TColumn;
    function Timestamp(const AName: string): TColumn;
    function Json(const AName: string): TColumn;
    function Binary(const AName: string): TColumn;
    { For keys that are no numbers. See Uuids in Paravel.Model. }
    function Uuid(const AName: string = 'id'): TColumn;
    { For the id of another table. Constrained makes it a foreign key. }
    function ForeignId(const AName: string): TColumn;
    { For the uuid of another table }
    function ForeignUuid(const AName: string): TColumn;
    { taggable_type and taggable_id, for MorphTo in a model }
    procedure Morphs(const AName: string);
    procedure UuidMorphs(const AName: string);
    { created_at and updated_at }
    procedure Timestamps;
    { deleted_at }
    procedure SoftDeletes;
    { For people who stay logged in. See Paravel.Auth. }
    procedure RememberToken;
    procedure Unique(const Columns: array of string);
    procedure Index(const Columns: array of string);
    procedure Primary(const Columns: array of string);
    { For tables that exist }
    procedure DropColumn(const AName: string);
    procedure RenameColumn(const OldName, NewName: string);
    procedure DropIndex(const Columns: array of string);
    procedure DropUnique(const Columns: array of string);
    { The column stays. }
    procedure DropForeign(const Column: string);
    property Name: string read FName;
  end;

  Schema = class
  public
    { The following tables are in this connection, until UseConnection(''). After a
      migration it is always the first one again. }
    class procedure UseConnection(const Name: string); static;
    class function CreateTable(const Name: string): TBlueprint; static;
    { Does nothing when the table exists }
    class function CreateTableIfMissing(const Name: string): TBlueprint; static;
    { Changes a table that exists }
    class function Table(const Name: string): TBlueprint; static;
    class procedure Drop(const Name: string); static;
    class procedure DropIfExists(const Name: string); static;
    class procedure Rename(const OldName, NewName: string); static;
    class function HasTable(const Name: string): Boolean; static;
    class function HasColumn(const Table, Column: string): Boolean; static;
    { Carries out what is described but not done yet }
    class procedure Flush; static;
    { Forgets it }
    class procedure Discard; static;
  end;

  TMigration = class
  public
    constructor Create; virtual;
    procedure Up; virtual; abstract;
    procedure Down; virtual;
  end;
  TMigrationClass = class of TMigration;

  TSeeder = class
  public
    constructor Create; virtual;
    procedure Run; virtual; abstract;
    { Runs another one }
    procedure Call(Seeder: TClass);
  end;
  TSeederClass = class of TSeeder;

  TMigrationState = record
    Name: string;
    { Zero when it has not run }
    Batch: Integer;
    { False when it has run but the program does not have it any more }
    Known: Boolean;
  end;
  TMigrationStates = array of TMigrationState;

  TNoteEvent = procedure(const Text: string);

{ Called in the initialization of the unit with the migration. The names decide
  the order, so they begin with the date. }
procedure RegisterMigration(const Name: string; MigrationClass: TMigrationClass);
{ db:seed runs the seeders in the order in which they were registered. }
procedure RegisterSeeder(SeederClass: TSeederClass);

{ Return how many migrations have run }
function RunMigrations(Note: TNoteEvent = nil): Integer;
{ The last ones that ran together. Steps counts single migrations instead. }
function RollbackMigrations(Note: TNoteEvent = nil; Steps: Integer = 0): Integer;
{ Drops all tables }
procedure DropAllTables;
function MigrationStates: TMigrationStates;
{ The migrations that have run in a SQLite database, for a program that is not the one
  of the project. The database is only read. Raises EDatabase when it cannot be. }
function MigrationsIn(const LiteFile: string): TStringArray;
procedure RunSeeders(Note: TNoteEvent = nil);

{ `name`, or `table`.`name` }
function QuoteName(const Name: string): string;

var
  { For the log. It is called in the thread of the query. }
  OnQuery: TQueryEvent = nil;

implementation

uses
  Types, DynLibs, StrUtils, Math, Contnrs, Paravel.Platform, Paravel.MySqlLib, Paravel.PgLib;

type
  { A table has to be made again, which would delete rows of other tables. }
  EForeignKeys = class(EDatabase);

  TNamedConnection = class
    Name: string;
    Link: TConnection;
  end;

  TLiteConnection = class(TConnection)
  private
    FHandle: Pointer;
    procedure Fail(const Sql: string);
  protected
    procedure Run(const Sql: string; const Values: array of TData; Rows: PDataArray); override;
  public
    constructor Create(const Prefix: string);
    constructor CreateReader(const FileName: string);
    destructor Destroy; override;
    function LastId: Int64; override;
    function ChangedRows: Int64; override;
    function HasTable(const Name: string): Boolean; override;
    function Columns(const Table: string): TStringArray; override;
    function Driver: string; override;
  end;

  TMySqlLink = class(TConnection)
  private
    FHandle: PMySqlHandle;
    FChanged: Int64;
    FLastId: Int64;
    procedure Connect;
    procedure Fail(const Sql: string);
    function WithValues(const Sql: string; const Values: array of TData): string;
  protected
    procedure Run(const Sql: string; const Values: array of TData; Rows: PDataArray); override;
  public
    constructor Create(const Prefix: string);
    destructor Destroy; override;
    function LastId: Int64; override;
    function ChangedRows: Int64; override;
    function HasTable(const Name: string): Boolean; override;
    function Columns(const Table: string): TStringArray; override;
    function Driver: string; override;
  end;

  TPgConnection = class(TConnection)
  private
    FLink: PPgLink;
    FChanged: Int64;
    { Which tables have which key: 'users.id' }
    FKeys: TStringList;
    procedure Connect;
    procedure Fail(const Sql: string; Res: PPgResult);
    function Translated(const Sql: string; out Count: Integer): string;
    procedure ReadRows(Res: PPgResult; Rows: PDataArray);
  protected
    procedure Run(const Sql: string; const Values: array of TData; Rows: PDataArray); override;
  public
    constructor Create(const Prefix: string);
    destructor Destroy; override;
    function LastId: Int64; override;
    function ExecuteInsert(const Sql: string; const Values: array of TData; const Table,
      Key: string): Int64; override;
    function ChangedRows: Int64; override;
    function HasTable(const Name: string): Boolean; override;
    function Columns(const Table: string): TStringArray; override;
    function Driver: string; override;
  end;

  TTransaction = class(TInterfacedObject, ITransaction)
  private
    FConnection: TConnection;
    FLevel: Integer;
    FOver: Boolean;
  public
    constructor Create(AConnection: TConnection);
    destructor Destroy; override;
    procedure Commit;
    procedure Rollback;
  end;

threadvar
  { The transactions that belong to a test, and not to a request }
  HeldLevel: Integer;
  ThreadConnection: TConnection;
  { TNamedConnection, or nil }
  OtherConnections: TObjectList;
  SchemaConnection: string;
  ThreadBlueprint: TBlueprint;

var
  Migrations: TStringList;
  Seeders: TClassList;

function QuoteName(const Name: string): string;
var
  Part: string;
begin
  { Backticks also work in SQLite. There, a wrong name in double quotes would be
    a text and no error. }
  Result := '';
  for Part in SplitText(Name, '.') do
  begin
    if Result <> '' then
      Result := Result + '.';
    if Part = '*' then
      Result := Result + '*'
    else
      Result := Result + '`' + StringReplace(Part, '`', '``', [rfReplaceAll]) + '`';
  end;
end;

{ TRawSql }

constructor TRawSql.Create(const ASql: string);
begin
  inherited Create;
  FSql := ASql;
end;

function TRawSql.ToText: string;
begin
  Result := FSql;
end;

{ TConnection }

procedure Report(const Sql: string; Start: QWord);
begin
  if Assigned(OnQuery) then
    OnQuery(Sql, GetTickCount64 - Start);
end;

function TConnection.Setting(const Name, Default: string): string;
begin
  Result := Env(FPrefix + Name, Default);
end;

function TConnection.ExecuteInsert(const Sql: string; const Values: array of TData; const Table,
  Key: string): Int64;
begin
  Execute(Sql, Values);
  Result := LastId;
end;

function TConnection.Select(const Sql: string; const Values: array of TData): TDataArray;
var
  Start: QWord;
begin
  Start := GetTickCount64;
  Result := nil;
  Run(Sql, Values, @Result);
  Report(Sql, Start);
end;

function TConnection.Execute(const Sql: string; const Values: array of TData): Int64;
var
  Start: QWord;
begin
  Start := GetTickCount64;
  Run(Sql, Values, nil);
  Result := ChangedRows;
  Report(Sql, Start);
end;

procedure TConnection.BeginTransaction;
begin
  if FLevel > 0 then
    Run('savepoint paravel' + IntToStr(FLevel), [], nil)
  else if Driver = 'sqlite' then
    { Without "immediate", two requests that read first and then write would
      fail with "database is locked". }
    Run('begin immediate', [], nil)
  else
    Run('start transaction', [], nil);
  Inc(FLevel);
end;

procedure TConnection.Commit;
begin
  if FLevel = 0 then
    raise EDatabase.Create('There is no transaction to commit.');
  if FLevel = 1 then
    Run('commit', [], nil)
  else
    Run('release savepoint paravel' + IntToStr(FLevel - 1), [], nil);
  Dec(FLevel);
end;

procedure TConnection.Rollback;
begin
  if FLevel = 0 then Exit;
  Dec(FLevel);
  if FLevel = 0 then
    Run('rollback', [], nil)
  else
    Run('rollback to savepoint paravel' + IntToStr(FLevel), [], nil);
end;

{ SQLite }

const
  SQLITE_ROW = 100;
  SQLITE_DONE = 101;
  SQLITE_INTEGER = 1;
  SQLITE_FLOAT = 2;
  SQLITE_TEXT = 3;
  SQLITE_BLOB = 4;
  SQLITE_CONSTRAINT = 19;
  SQLITE_CONSTRAINT_UNIQUE = 2067;
  SQLITE_CONSTRAINT_PRIMARYKEY = 1555;
  { Read, write, create, and one thread at a time }
  OpenFlags = 2 or 4 or $8000;

var
  LiteLock: TRTLCriticalSection;
  LiteLibrary: TLibHandle = NilHandle;
  sqlite3_open_v2: function(Name: PAnsiChar; out Handle: Pointer; Flags: LongInt;
    Vfs: PAnsiChar): LongInt; cdecl;
  sqlite3_close_v2: function(Handle: Pointer): LongInt; cdecl;
  sqlite3_errmsg: function(Handle: Pointer): PAnsiChar; cdecl;
  sqlite3_extended_errcode: function(Handle: Pointer): LongInt; cdecl;
  sqlite3_busy_timeout: function(Handle: Pointer; Milliseconds: LongInt): LongInt; cdecl;
  sqlite3_prepare_v2: function(Handle: Pointer; Sql: PAnsiChar; Size: LongInt;
    out Statement: Pointer; out Tail: PAnsiChar): LongInt; cdecl;
  sqlite3_finalize: function(Statement: Pointer): LongInt; cdecl;
  sqlite3_step: function(Statement: Pointer): LongInt; cdecl;
  sqlite3_bind_parameter_count: function(Statement: Pointer): LongInt; cdecl;
  sqlite3_bind_null: function(Statement: Pointer; Index: LongInt): LongInt; cdecl;
  sqlite3_bind_int64: function(Statement: Pointer; Index: LongInt; Value: Int64): LongInt; cdecl;
  sqlite3_bind_double: function(Statement: Pointer; Index: LongInt; Value: Double): LongInt; cdecl;
  sqlite3_bind_text: function(Statement: Pointer; Index: LongInt; Value: PAnsiChar;
    Size: LongInt; Free: Pointer): LongInt; cdecl;
  sqlite3_bind_blob: function(Statement: Pointer; Index: LongInt; Value: PAnsiChar;
    Size: LongInt; Free: Pointer): LongInt; cdecl;
  sqlite3_column_count: function(Statement: Pointer): LongInt; cdecl;
  sqlite3_column_name: function(Statement: Pointer; Column: LongInt): PAnsiChar; cdecl;
  sqlite3_column_type: function(Statement: Pointer; Column: LongInt): LongInt; cdecl;
  sqlite3_column_int64: function(Statement: Pointer; Column: LongInt): Int64; cdecl;
  sqlite3_column_double: function(Statement: Pointer; Column: LongInt): Double; cdecl;
  sqlite3_column_blob: function(Statement: Pointer; Column: LongInt): PAnsiChar; cdecl;
  sqlite3_column_bytes: function(Statement: Pointer; Column: LongInt): LongInt; cdecl;
  sqlite3_last_insert_rowid: function(Handle: Pointer): Int64; cdecl;
  sqlite3_changes: function(Handle: Pointer): LongInt; cdecl;

procedure LoadLite;
const
  { macOS has it in every version, though not as a file that can be seen. Windows 10 and later
    have one of their own, which is used when no sqlite3.dll lies next to the program. }
  FileNames: array[0..{$ifdef WINDOWS}1{$else}0{$endif}] of string = (
    {$ifdef WINDOWS}'sqlite3.dll', 'winsqlite3.dll'
    {$else}{$ifdef DARWIN}'/usr/lib/libsqlite3.dylib'{$else}'libsqlite3.so.0'{$endif}{$endif});
var
  Loaded: TLibHandle;

  function Find(const Name: string): Pointer;
  begin
    Result := GetProcAddress(Loaded, Name);
    if Result = nil then
      raise EDatabase.CreateFmt('The SQLite library has no %s.', [Name]);
  end;

begin
  EnterCriticalSection(LiteLock);
  try
    if LiteLibrary <> NilHandle then Exit;
    Loaded := LoadFirstLibrary(FileNames);
    if Loaded = NilHandle then
      raise EDatabase.Create('The SQLite library cannot be loaded: ' + GetLoadErrorStr);
    @sqlite3_open_v2 := Find('sqlite3_open_v2');
    @sqlite3_close_v2 := Find('sqlite3_close_v2');
    @sqlite3_errmsg := Find('sqlite3_errmsg');
    @sqlite3_extended_errcode := Find('sqlite3_extended_errcode');
    @sqlite3_busy_timeout := Find('sqlite3_busy_timeout');
    @sqlite3_prepare_v2 := Find('sqlite3_prepare_v2');
    @sqlite3_finalize := Find('sqlite3_finalize');
    @sqlite3_step := Find('sqlite3_step');
    @sqlite3_bind_parameter_count := Find('sqlite3_bind_parameter_count');
    @sqlite3_bind_null := Find('sqlite3_bind_null');
    @sqlite3_bind_int64 := Find('sqlite3_bind_int64');
    @sqlite3_bind_double := Find('sqlite3_bind_double');
    @sqlite3_bind_text := Find('sqlite3_bind_text');
    @sqlite3_bind_blob := Find('sqlite3_bind_blob');
    @sqlite3_column_count := Find('sqlite3_column_count');
    @sqlite3_column_name := Find('sqlite3_column_name');
    @sqlite3_column_type := Find('sqlite3_column_type');
    @sqlite3_column_int64 := Find('sqlite3_column_int64');
    @sqlite3_column_double := Find('sqlite3_column_double');
    @sqlite3_column_blob := Find('sqlite3_column_blob');
    @sqlite3_column_bytes := Find('sqlite3_column_bytes');
    @sqlite3_last_insert_rowid := Find('sqlite3_last_insert_rowid');
    @sqlite3_changes := Find('sqlite3_changes');
    LiteLibrary := Loaded;
  finally
    LeaveCriticalSection(LiteLock);
  end;
end;

constructor TLiteConnection.Create(const Prefix: string);
begin
  inherited Create;
  FPrefix := Prefix;
  LoadLite;
  FDatabase := Setting('DATABASE', 'database/database.sqlite');
  if (FDatabase <> ':memory:') and not IsFullPath(FDatabase) then
    FDatabase := BasePath(FDatabase);
  if FDatabase <> ':memory:' then
    ForceDirectories(ExtractFileDir(FDatabase));
  if sqlite3_open_v2(PAnsiChar(FDatabase), FHandle, OpenFlags, nil) <> 0 then
    raise EDatabase.CreateFmt('%s cannot be opened: %s', [FDatabase, string(sqlite3_errmsg(FHandle))]);
  sqlite3_busy_timeout(FHandle, 5000);
  Run('pragma foreign_keys = on', [], nil);
  { Readers do not wait for the one who writes. }
  Run('pragma journal_mode = wal', [], nil);
  Run('pragma synchronous = normal', [], nil);
end;

constructor TLiteConnection.CreateReader(const FileName: string);
begin
  inherited Create;
  LoadLite;
  FDatabase := FileName;
  if sqlite3_open_v2(PAnsiChar(FDatabase), FHandle, 1 or $8000, nil) <> 0 then
    raise EDatabase.CreateFmt('%s cannot be opened: %s', [FDatabase, string(sqlite3_errmsg(FHandle))]);
  sqlite3_busy_timeout(FHandle, 500);
end;

destructor TLiteConnection.Destroy;
begin
  if FHandle <> nil then
    sqlite3_close_v2(FHandle);
  inherited Destroy;
end;

procedure TLiteConnection.Fail(const Sql: string);
var
  Error: EDatabase;
  Code: Integer;
begin
  Code := sqlite3_extended_errcode(FHandle);
  Error := EDatabase.Create(string(sqlite3_errmsg(FHandle)) + #10 + 'SQL: ' + Sql);
  Error.FSql := Sql;
  Error.FUnique := (Code = SQLITE_CONSTRAINT_UNIQUE) or (Code = SQLITE_CONSTRAINT_PRIMARYKEY);
  raise Error;
end;

procedure TLiteConnection.Run(const Sql: string; const Values: array of TData; Rows: PDataArray);
var
  Statement: Pointer;
  Tail: PAnsiChar;
  I, Code, Count: Integer;
  Names: array of string;
  Texts: array of string;
  Row, Value: TData;
  Text: string;
begin
  if sqlite3_prepare_v2(FHandle, PAnsiChar(Sql), Length(Sql) + 1, Statement, Tail) <> 0 then
    Fail(Sql);
  try
    if sqlite3_bind_parameter_count(Statement) <> Length(Values) then
      raise EDatabase.CreateFmt('The statement has %d question marks, but %d values.'#10'SQL: %s',
        [sqlite3_bind_parameter_count(Statement), Length(Values), Sql]);
    { SQLite reads the texts while it runs. }
    SetLength(Texts, Length(Values));
    for I := 0 to High(Values) do
    begin
      case Values[I].Kind of
        dkNull: Code := sqlite3_bind_null(Statement, I + 1);
        dkBoolean: Code := sqlite3_bind_int64(Statement, I + 1, Ord(Values[I].AsBoolean));
        dkInteger: Code := sqlite3_bind_int64(Statement, I + 1, Values[I].AsInteger);
        dkFloat: Code := sqlite3_bind_double(Statement, I + 1, Values[I].AsFloat);
      else
        Texts[I] := Values[I].AsString;
        { What is no text is stored as bytes. }
        if (Values[I].Kind = dkString) and (Pos(#0, Texts[I]) > 0) then
          Code := sqlite3_bind_blob(Statement, I + 1, PAnsiChar(Texts[I]), Length(Texts[I]), nil)
        else
          Code := sqlite3_bind_text(Statement, I + 1, PAnsiChar(Texts[I]), Length(Texts[I]), nil);
      end;
      if Code <> 0 then
        Fail(Sql);
    end;
    SetLength(Names, sqlite3_column_count(Statement));
    for I := 0 to High(Names) do
      Names[I] := sqlite3_column_name(Statement, I);
    Count := 0;
    repeat
      Code := sqlite3_step(Statement);
      if (Code <> SQLITE_ROW) or (Rows = nil) then Continue;
      Row := TData.Map;
      for I := 0 to High(Names) do
      begin
        case sqlite3_column_type(Statement, I) of
          SQLITE_INTEGER: Value := sqlite3_column_int64(Statement, I);
          SQLITE_FLOAT: Value := sqlite3_column_double(Statement, I);
          SQLITE_TEXT, SQLITE_BLOB:
            begin
              Tail := sqlite3_column_blob(Statement, I);
              SetString(Text, Tail, sqlite3_column_bytes(Statement, I));
              Value := Text;
            end;
        else
          Value := TData.Null;
        end;
        Row[Names[I]] := Value;
      end;
      if Count = Length(Rows^) then
        SetLength(Rows^, Count * 2 + 8);
      Rows^[Count] := Row;
      Inc(Count);
    until Code <> SQLITE_ROW;
    if Rows <> nil then
      SetLength(Rows^, Count);
    if Code <> SQLITE_DONE then
      Fail(Sql);
  finally
    sqlite3_finalize(Statement);
  end;
end;

function TLiteConnection.LastId: Int64;
begin
  Result := sqlite3_last_insert_rowid(FHandle);
end;

function TLiteConnection.ChangedRows: Int64;
begin
  Result := sqlite3_changes(FHandle);
end;

function TLiteConnection.HasTable(const Name: string): Boolean;
begin
  Result := Select('select 1 from sqlite_master where type = ''table'' and name = ?', [Name]) <> nil;
end;

function TLiteConnection.Columns(const Table: string): TStringArray;
var
  Rows: TDataArray;
  I: Integer;
begin
  Result := nil;
  Rows := Select('select name from pragma_table_info(?)', [Table]);
  SetLength(Result, Length(Rows));
  for I := 0 to High(Rows) do
    Result[I] := Rows[I]['name'].AsString;
end;

function TLiteConnection.Driver: string;
begin
  Result := 'sqlite';
end;

{ MySQL }

const
  ER_DUP_ENTRY = 1062;

constructor TMySqlLink.Create(const Prefix: string);
begin
  inherited Create;
  FPrefix := Prefix;
  FDatabase := Setting('DATABASE', 'laravel');
  LoadMySqlLibrary;
  { The library may calculate in ways that raise exceptions in Pascal. }
  SetExceptionMask([exInvalidOp, exDenormalized, exZeroDivide, exOverflow, exUnderflow,
    exPrecision]);
  mysql_thread_init;
  Connect;
end;

destructor TMySqlLink.Destroy;
begin
  if FHandle <> nil then
    mysql_close(FHandle);
  if Assigned(mysql_thread_end) then
    mysql_thread_end;
  inherited Destroy;
end;

procedure TMySqlLink.Connect;
var
  Number: LongInt;
  Flag: Byte;
  Host, User, Password, SocketFile, Text: string;
  Socket: PAnsiChar;
begin
  if FHandle <> nil then
    mysql_close(FHandle);
  FLevel := 0;
  FHandle := mysql_init(nil);
  Number := 10;
  mysql_options(FHandle, MYSQL_OPT_CONNECT_TIMEOUT, @Number);
  mysql_options(FHandle, MYSQL_SET_CHARSET_NAME, PAnsiChar('utf8mb4'));
  Number := 0;
  mysql_options(FHandle, MYSQL_OPT_LOCAL_INFILE, @Number);
  Flag := 1;
  mysql_options(FHandle, MYSQL_OPT_GET_SERVER_PUBLIC_KEY, @Flag);
  Host := Setting('HOST', '127.0.0.1');
  User := Setting('USERNAME', 'root');
  Password := Setting('PASSWORD');
  SocketFile := Setting('SOCKET');
  Socket := nil;
  Number := MYSQL_PROTOCOL_TCP;
  if SocketFile <> '' then
  begin
    Socket := PAnsiChar(SocketFile);
    Host := 'localhost';
    Number := MYSQL_PROTOCOL_SOCKET;
  end;
  mysql_options(FHandle, MYSQL_OPT_PROTOCOL, @Number);
  if mysql_real_connect(FHandle, PAnsiChar(Host), PAnsiChar(User), PAnsiChar(Password),
    PAnsiChar(FDatabase), StrToIntDef(Setting('PORT'), 3306), Socket, CLIENT_MULTI_RESULTS) = nil then
  begin
    Text := string(mysql_error(FHandle));
    mysql_close(FHandle);
    FHandle := nil;
    raise EDatabase.Create('There is no connection to MySQL: ' + Text);
  end;
  { WithValues relies on the backslash, so NO_BACKSLASH_ESCAPES must be off. }
  Text := 'set session sql_mode = ''ONLY_FULL_GROUP_BY,STRICT_TRANS_TABLES,NO_ZERO_IN_DATE,' +
    'NO_ZERO_DATE,ERROR_FOR_DIVISION_BY_ZERO,NO_ENGINE_SUBSTITUTION''';
  if mysql_real_query(FHandle, PAnsiChar(Text), Length(Text)) <> 0 then
    Fail(Text);
end;

procedure TMySqlLink.Fail(const Sql: string);
var
  Error: EDatabase;
begin
  Error := EDatabase.Create(string(mysql_error(FHandle)) + #10 + 'SQL: ' + Sql);
  Error.FSql := Sql;
  Error.FUnique := mysql_errno(FHandle) = ER_DUP_ENTRY;
  raise Error;
end;

{ Puts the values in the place of the question marks. Those in texts, names and
  comments stay. The connection is always utf8mb4, in which no character can hide
  a quote. }
function TMySqlLink.WithValues(const Sql: string; const Values: array of TData): string;
const
  HexDigits: array[0..15] of Char = '0123456789abcdef';
var
  I, From, Index: Integer;
  Quote: Char;

  function Written(const Value: TData): string;
  var
    J: Integer;
    Text: string;
  begin
    case Value.Kind of
      dkNull: Result := 'null';
      dkBoolean: Result := IntToStr(Ord(Value.AsBoolean));
      dkInteger, dkFloat: Result := Value.AsString;
    else
      Text := Value.AsString;
      if not IsUtf8(Text) then
      begin
        SetLength(Result, Length(Text) * 2);
        for J := 1 to Length(Text) do
        begin
          Result[J * 2 - 1] := HexDigits[Ord(Text[J]) shr 4];
          Result[J * 2] := HexDigits[Ord(Text[J]) and 15];
        end;
        Exit('x''' + Result + '''');
      end;
      Result := StringReplace(Text, '\', '\\', [rfReplaceAll]);
      Result := StringReplace(Result, '''', '''''', [rfReplaceAll]);
      Result := '''' + StringReplace(Result, #0, '\0', [rfReplaceAll]) + '''';
    end;
  end;

begin
  Result := '';
  Index := 0;
  From := 1;
  Quote := #0;
  I := 1;
  while I <= Length(Sql) do
  begin
    if Quote <> #0 then
    begin
      if (Sql[I] = '\') and (Quote <> '`') then
        Inc(I)
      else if Sql[I] = Quote then
        Quote := #0;
    end
    else if Sql[I] in ['''', '"', '`'] then
      Quote := Sql[I]
    else if Sql[I] = '?' then
    begin
      if Index <= High(Values) then
        Result := Result + Copy(Sql, From, I - From) + Written(Values[Index]);
      From := I + 1;
      Inc(Index);
    end;
    Inc(I);
  end;
  if Index <> Length(Values) then
    raise EDatabase.CreateFmt('The statement has %d question marks, but %d values.'#10'SQL: %s',
      [Index, Length(Values), Sql]);
  Result := Result + Copy(Sql, From, MaxInt);
end;

procedure TMySqlLink.Run(const Sql: string; const Values: array of TData; Rows: PDataArray);
const
  { Integers of all sizes and YEAR }
  IntegerKinds = [1, 2, 3, 8, 9, 13];
  FloatKinds = [4, 5];
var
  Text, Cell: string;
  Res: PMySqlResult;
  Fields: PMySqlField;
  Line: PPAnsiChar;
  Sizes: PCULong;
  I, Count, Code: Integer;
  Row, Value: TData;
  Whole: Int64;
begin
  if FHandle = nil then
    Connect;
  Text := WithValues(Sql, Values);
  if mysql_real_query(FHandle, PAnsiChar(Text), Length(Text)) <> 0 then
  begin
    Code := mysql_errno(FHandle);
    { The server closes connections that nobody has used for a long time. It has
      not seen the statement then. }
    if (FLevel > 0) or (Code <> CR_SERVER_GONE_ERROR) and (Code <> ER_CLIENT_INTERACTION_TIMEOUT) then
      Fail(Sql);
    Connect;
    if mysql_real_query(FHandle, PAnsiChar(Text), Length(Text)) <> 0 then
      Fail(Sql);
  end;
  Res := mysql_use_result(FHandle);
  if Res = nil then
  begin
    if mysql_field_count(FHandle) > 0 then
      Fail(Sql);
    FChanged := mysql_affected_rows(FHandle);
    FLastId := mysql_insert_id(FHandle);
  end
  else
    try
      FChanged := 0;
      Fields := mysql_fetch_fields(Res);
      Count := 0;
      repeat
        Line := mysql_fetch_row(Res);
        if Line = nil then Break;
        if Rows = nil then Continue;
        Sizes := mysql_fetch_lengths(Res);
        Row := TData.Map;
        for I := 0 to Integer(mysql_num_fields(Res)) - 1 do
        begin
          if Line[I] = nil then
            Value := TData.Null
          else
          begin
            SetString(Cell, Line[I], Sizes[I]);
            Value := Cell;
            if (Fields[I].Kind in IntegerKinds) and TryStrToInt64(Cell, Whole) then
              Value := Whole
            else if Fields[I].Kind in FloatKinds then
              Value := Value.AsFloat;
          end;
          Row[string(Fields[I].Name)] := Value;
        end;
        if Count = Length(Rows^) then
          SetLength(Rows^, Count * 2 + 8);
        Rows^[Count] := Row;
        Inc(Count);
      until False;
      if Rows <> nil then
        SetLength(Rows^, Count);
      if mysql_errno(FHandle) <> 0 then
        Fail(Sql);
    finally
      mysql_free_result(Res);
    end;
  { A procedure has more results. They have to be read before the next query. }
  while mysql_next_result(FHandle) = 0 do
  begin
    Res := mysql_use_result(FHandle);
    if Res <> nil then
      mysql_free_result(Res);
  end;
end;

function TMySqlLink.LastId: Int64;
begin
  Result := FLastId;
end;

function TMySqlLink.ChangedRows: Int64;
begin
  Result := FChanged;
end;

function TMySqlLink.HasTable(const Name: string): Boolean;
begin
  Result := Select('select 1 as found from information_schema.tables ' +
    'where table_schema = database() and table_name = ?', [Name]) <> nil;
end;

function TMySqlLink.Columns(const Table: string): TStringArray;
var
  Rows: TDataArray;
  I: Integer;
begin
  Result := nil;
  Rows := Select('select column_name as name from information_schema.columns ' +
    'where table_schema = database() and table_name = ? order by ordinal_position', [Table]);
  SetLength(Result, Length(Rows));
  for I := 0 to High(Rows) do
    Result[I] := Rows[I]['name'].AsString;
end;

function TMySqlLink.Driver: string;
begin
  Result := 'mysql';
end;

{ PostgreSQL }

const
  { The kinds of columns, as the server numbers them }
  PG_BOOL = 16;
  PG_BYTEA = 17;
  PG_INT8 = 20;
  PG_INT2 = 21;
  PG_INT4 = 23;
  PG_FLOAT4 = 700;
  PG_FLOAT8 = 701;

constructor TPgConnection.Create(const Prefix: string);
begin
  inherited Create;
  FPrefix := Prefix;
  FKeys := TStringList.Create;
  FDatabase := Setting('DATABASE', 'laravel');
  LoadPgLibrary;
  { The library may calculate in ways that raise exceptions in Pascal. }
  SetExceptionMask([exInvalidOp, exDenormalized, exZeroDivide, exOverflow, exUnderflow,
    exPrecision]);
  Connect;
end;

destructor TPgConnection.Destroy;
begin
  if FLink <> nil then
    PQfinish(FLink);
  FKeys.Free;
  inherited Destroy;
end;

procedure TPgConnection.Connect;
var
  Texts: array[0..15] of string;
  Names, Values: array[0..8] of PAnsiChar;
  Count: Integer;
  Text: string;

  procedure Add(const Name, Value: string);
  begin
    if Value = '' then Exit;
    Texts[Count * 2] := Name;
    Texts[Count * 2 + 1] := Value;
    Names[Count] := PAnsiChar(Texts[Count * 2]);
    Values[Count] := PAnsiChar(Texts[Count * 2 + 1]);
    Inc(Count);
  end;

begin
  if FLink <> nil then
    PQfinish(FLink);
  FLevel := 0;
  Count := 0;
  { The directory of a socket can be here as well. }
  Add('host', Setting('SOCKET', Setting('HOST', '127.0.0.1')));
  Add('port', Setting('PORT', '5432'));
  Add('dbname', FDatabase);
  Add('user', Setting('USERNAME', 'postgres'));
  Add('password', Setting('PASSWORD'));
  Add('sslmode', Setting('SSLMODE', 'prefer'));
  Add('connect_timeout', '10');
  Add('client_encoding', 'UTF8');
  Names[Count] := nil;
  Values[Count] := nil;
  FLink := PQconnectdbParams(@Names, @Values, 0);
  if PQstatus(FLink) <> CONNECTION_OK then
  begin
    Text := Trim(string(PQerrorMessage(FLink)));
    PQfinish(FLink);
    FLink := nil;
    raise EDatabase.Create('There is no connection to PostgreSQL: ' + Text);
  end;
  { TryParseDateTime reads dates in this form. }
  Text := 'set datestyle = iso; set client_min_messages = warning';
  if Setting('SCHEMA') <> '' then
    Text := Text + '; set search_path = "' + StringReplace(Setting('SCHEMA'), '"', '""',
      [rfReplaceAll]) + '"';
  PQclear(PQexec(FLink, PAnsiChar(Text)));
end;

procedure TPgConnection.Fail(const Sql: string; Res: PPgResult);
var
  Error: EDatabase;
  Text: string;
begin
  Text := Trim(string(PQresultErrorMessage(Res)));
  if Text = '' then
    Text := Trim(string(PQerrorMessage(FLink)));
  Error := EDatabase.Create(Text + #10 + 'SQL: ' + Sql);
  Error.FSql := Sql;
  Error.FUnique := string(PQresultErrorField(Res, PG_DIAG_SQLSTATE)) = '23505';
  raise Error;
end;

{ $1 in the place of the first question mark and so on, and names in double quotes in the
  place of backticks. Two question marks are one, for operators of JSON. }
function TPgConnection.Translated(const Sql: string; out Count: Integer): string;
var
  I: Integer;
  Quote: Char;
begin
  Result := '';
  Count := 0;
  Quote := #0;
  I := 1;
  while I <= Length(Sql) do
  begin
    if Quote = '`' then
    begin
      if Sql[I] = '`' then
      begin
        Quote := #0;
        Result := Result + '"';
      end
      else if Sql[I] = '"' then
        Result := Result + '""'
      else
        Result := Result + Sql[I];
    end
    else if Quote <> #0 then
    begin
      if Sql[I] = Quote then
        Quote := #0;
      Result := Result + Sql[I];
    end
    else if Sql[I] = '`' then
    begin
      Quote := '`';
      Result := Result + '"';
    end
    else if Sql[I] in ['''', '"'] then
    begin
      Quote := Sql[I];
      Result := Result + Sql[I];
    end
    else if (Sql[I] = '?') and (Copy(Sql, I + 1, 1) = '?') then
    begin
      Inc(I);
      Result := Result + '?';
    end
    else if Sql[I] = '?' then
    begin
      Inc(Count);
      Result := Result + '$' + IntToStr(Count);
    end
    else
      Result := Result + Sql[I];
    Inc(I);
  end;
end;

{ \x00ff, as the server writes and reads bytes }
function PgBytes(const Bytes: string): string;
var
  I: Integer;
begin
  Result := '\x';
  for I := 1 to Length(Bytes) do
    Result := Result + LowerCase(HexStr(Ord(Bytes[I]), 2));
end;

function FromPgBytes(const Text: string): string;
var
  I: Integer;
begin
  SetLength(Result, (Length(Text) - 2) div 2);
  for I := 1 to Length(Result) do
    Result[I] := Chr(StrToInt('$' + Copy(Text, I * 2 + 1, 2)));
end;

procedure TPgConnection.ReadRows(Res: PPgResult; Rows: PDataArray);
var
  I, J: Integer;
  Row, Value: TData;
  Text: string;
begin
  SetLength(Rows^, PQntuples(Res));
  for I := 0 to High(Rows^) do
  begin
    Row := TData.Map;
    for J := 0 to PQnfields(Res) - 1 do
    begin
      Value := TData.Null;
      if PQgetisnull(Res, I, J) = 0 then
      begin
        SetString(Text, PQgetvalue(Res, I, J), PQgetlength(Res, I, J));
        case PQftype(Res, J) of
          PG_BOOL: Value := Text = 't';
          PG_BYTEA: Value := FromPgBytes(Text);
          PG_INT2, PG_INT4, PG_INT8: Value := StrToInt64(Text);
          PG_FLOAT4, PG_FLOAT8:
            begin
              Value := Text;
              if Value.IsNumeric then
                Value := Value.AsFloat;
            end;
        else
          Value := Text;
        end;
      end;
      Row[string(PQfname(Res, J))] := Value;
    end;
    Rows^[I] := Row;
  end;
end;

procedure TPgConnection.Run(const Sql: string; const Values: array of TData; Rows: PDataArray);
var
  Text: string;
  Texts: array of string;
  Items: array of PAnsiChar;
  I, Count: Integer;
  Res: PPgResult;
begin
  { The server may have closed a connection that nobody has used for a long time. Reading
    shows it, before anything is sent. }
  if (FLink = nil) or (FLevel = 0) and ((PQconsumeInput(FLink) = 0) or
    (PQstatus(FLink) <> CONNECTION_OK)) then
    Connect;
  Text := Translated(Sql, Count);
  if Count <> Length(Values) then
    raise EDatabase.CreateFmt('The statement has %d question marks, but %d values.'#10'SQL: %s',
      [Count, Length(Values), Sql]);
  if Count = 0 then
    Res := PQexec(FLink, PAnsiChar(Text))
  else
  begin
    { The server knows what kind of value it needs, so all of them can go as texts. }
    SetLength(Texts, Count);
    SetLength(Items, Count);
    for I := 0 to High(Values) do
    begin
      Items[I] := nil;
      if Values[I].IsNull then Continue;
      if Values[I].Kind = dkBoolean then
        Texts[I] := IntToStr(Ord(Values[I].AsBoolean))
      else
        Texts[I] := Values[I].AsString;
      if (Pos(#0, Texts[I]) > 0) or not IsUtf8(Texts[I]) then
        Texts[I] := PgBytes(Texts[I]);
      Items[I] := PAnsiChar(Texts[I]);
    end;
    Res := PQexecParams(FLink, PAnsiChar(Text), Count, nil, @Items[0], nil, nil, 0);
  end;
  try
    if not (PQresultStatus(Res) in [PGRES_EMPTY_QUERY, PGRES_COMMAND_OK, PGRES_TUPLES_OK]) then
      Fail(Sql, Res);
    FChanged := StrToInt64Def(string(PQcmdTuples(Res)), 0);
    if Rows <> nil then
      ReadRows(Res, Rows);
  finally
    PQclear(Res);
  end;
end;

{ Of the last insert into a table that counts its rows }
function TPgConnection.LastId: Int64;
begin
  Result := Select('select lastval() as id', [])[0]['id'].AsInteger;
end;

function TPgConnection.ExecuteInsert(const Sql: string; const Values: array of TData; const Table,
  Key: string): Int64;
var
  Name, Column: string;
  Index: Integer;
  Rows: TDataArray;
begin
  Name := Table + '.' + Key;
  Index := FKeys.IndexOfName(Name);
  if Index < 0 then
  begin
    { An error for a table without such a column would spoil the transaction. }
    Index := FKeys.Add(Name + '=no');
    for Column in Columns(Table) do
      if Column = Key then
        FKeys.ValueFromIndex[Index] := 'yes';
  end;
  Result := 0;
  if FKeys.ValueFromIndex[Index] = 'yes' then
  begin
    Rows := Select(Sql + ' returning ' + QuoteName(Key), Values);
    if (Rows <> nil) and Rows[0].At(0).IsNumeric then
      Result := Rows[0].At(0).AsInteger;
  end
  else
    Execute(Sql, Values);
end;

function TPgConnection.ChangedRows: Int64;
begin
  Result := FChanged;
end;

function TPgConnection.HasTable(const Name: string): Boolean;
begin
  Result := Select('select 1 as found from information_schema.tables ' +
    'where table_schema = current_schema() and table_name = ?', [Name]) <> nil;
end;

function TPgConnection.Columns(const Table: string): TStringArray;
var
  Rows: TDataArray;
  I: Integer;
begin
  Result := nil;
  Rows := Select('select column_name as name from information_schema.columns ' +
    'where table_schema = current_schema() and table_name = ? order by ordinal_position', [Table]);
  SetLength(Result, Length(Rows));
  for I := 0 to High(Rows) do
    Result[I] := Rows[I]['name'].AsString;
end;

function TPgConnection.Driver: string;
begin
  Result := 'pgsql';
end;

{ TTransaction }

constructor TTransaction.Create(AConnection: TConnection);
begin
  inherited Create;
  FConnection := AConnection;
  FConnection.BeginTransaction;
  FLevel := FConnection.Level;
end;

destructor TTransaction.Destroy;
begin
  { FLevel is zero when beginning has failed. }
  if FLevel > 0 then
    try
      Rollback;
    except
      { The connection is lost, and the transaction with it. }
    end;
  inherited Destroy;
end;

procedure TTransaction.Commit;
begin
  if FOver then
    raise EDatabase.Create('The transaction is over.');
  FConnection.Commit;
  FOver := True;
end;

procedure TTransaction.Rollback;
begin
  if FOver then Exit;
  FOver := True;
  while FConnection.Level >= FLevel do
    FConnection.Rollback;
end;

{ DB }

{ Prefix is DB_, or DB_REPORTS_ for the connection reports }
function OpenConnection(const Prefix: string): TConnection;
var
  Name: string;
begin
  Name := LowerCase(Env(Prefix + 'CONNECTION', IfThen(Prefix = 'DB_', 'sqlite')));
  if Name = 'sqlite' then
    Result := TLiteConnection.Create(Prefix)
  else if (Name = 'mysql') or (Name = 'mariadb') then
    Result := TMySqlLink.Create(Prefix)
  else if (Name = 'pgsql') or (Name = 'postgres') or (Name = 'postgresql') then
    Result := TPgConnection.Create(Prefix)
  else if Name = 'mongodb' then
    raise EDatabase.CreateFmt('%sCONNECTION is mongodb, which has no tables and no SQL. ' +
      'Mongo.Collection of Paravel.Mongo is for it.', [Prefix])
  else
    raise EDatabase.CreateFmt('%sCONNECTION is "%s". It can be sqlite, mysql or pgsql.',
      [Prefix, Name]);
end;

class function DB.Connection(const Name: string): TConnection;
var
  Item: TNamedConnection;
  I: Integer;
begin
  if Name = '' then
  begin
    if ThreadConnection = nil then
      ThreadConnection := OpenConnection('DB_');
    Exit(ThreadConnection);
  end;
  if OtherConnections = nil then
    OtherConnections := TObjectList.Create(True);
  for I := 0 to OtherConnections.Count - 1 do
    if TNamedConnection(OtherConnections[I]).Name = Name then
      Exit(TNamedConnection(OtherConnections[I]).Link);
  Result := OpenConnection('DB_' + UpperCase(Name) + '_');
  Item := TNamedConnection.Create;
  Item.Name := Name;
  Item.Link := Result;
  OtherConnections.Add(Item);
end;

class procedure DB.Disconnect;
var
  I: Integer;
begin
  HeldLevel := 0;
  FreeAndNil(ThreadConnection);
  if OtherConnections <> nil then
    for I := 0 to OtherConnections.Count - 1 do
      TNamedConnection(OtherConnections[I]).Link.Free;
  FreeAndNil(OtherConnections);
end;

class function DB.Raw(const Sql: string): TRawSql;
begin
  Result := TRawSql.Create(Sql);
end;

class function DB.Select(const Sql: string; const Values: array of TData): TDataArray;
begin
  Result := Connection.Select(Sql, Values);
end;

class function DB.Select(const Sql: string): TDataArray;
begin
  Result := Connection.Select(Sql, []);
end;

class function DB.Statement(const Sql: string; const Values: array of TData): Int64;
begin
  Result := Connection.Execute(Sql, Values);
end;

class function DB.Statement(const Sql: string): Int64;
begin
  Result := Connection.Execute(Sql, []);
end;

class function DB.Transaction(const Connection: string): ITransaction;
begin
  Result := TTransaction.Create(DB.Connection(Connection));
end;

class procedure DB.RollbackAll;
var
  I: Integer;
begin
  if OtherConnections <> nil then
    for I := OtherConnections.Count - 1 downto 0 do
      with TNamedConnection(OtherConnections[I]) do
        try
          while Link.Level > 0 do
            Link.Rollback;
        except
          { Without a clean end, the connection is not used again. }
          Link.Free;
          OtherConnections.Delete(I);
        end;
  if (ThreadConnection = nil) or (ThreadConnection.Level <= HeldLevel) then Exit;
  try
    while ThreadConnection.Level > HeldLevel do
      ThreadConnection.Rollback;
  except
    { Without a clean end, the connection is not used again. }
    Disconnect;
  end;
end;

class procedure DB.HoldTransaction;
begin
  Connection.BeginTransaction;
  HeldLevel := Connection.Level;
end;

class procedure DB.ReleaseTransaction;
begin
  HeldLevel := 0;
  RollbackAll;
end;

{ TColumn }

function TColumn.Nullable: TColumn;
begin
  FNullable := True;
  Result := Self;
end;

function TColumn.Default(const Value: TData): TColumn;
begin
  case Value.Kind of
    dkNull: FDefault := 'null';
    dkBoolean: FDefault := IntToStr(Ord(Value.AsBoolean));
    dkInteger, dkFloat: FDefault := Value.AsString;
    dkObject: FDefault := '(' + Value.AsString + ')';
  else
    FDefault := QuotedStr(Value.AsString);
  end;
  Result := Self;
end;

function TColumn.UseCurrent: TColumn;
begin
  FDefault := 'current_timestamp';
  Result := Self;
end;

function TColumn.Unique: TColumn;
begin
  FUnique := True;
  Result := Self;
end;

function TColumn.Index: TColumn;
begin
  FIndex := True;
  Result := Self;
end;

function TColumn.Primary: TColumn;
begin
  FPrimary := True;
  Result := Self;
end;

function TColumn.Unsigned: TColumn;
begin
  FUnsigned := True;
  Result := Self;
end;

function TColumn.Comment(const Text: string): TColumn;
begin
  FComment := Text;
  Result := Self;
end;

function TColumn.After(const Column: string): TColumn;
begin
  FAfter := Column;
  Result := Self;
end;

function TColumn.Constrained(const Table, Column: string): TColumn;
var
  Name: string;
begin
  Name := Table;
  if Name = '' then
  begin
    Name := FName;
    if EndsWith('_id', Name) then
      SetLength(Name, Length(Name) - 3);
    Name := Plural(Name);
  end;
  FReferences := QuoteName(Name) + ' (' + QuoteName(Column) + ')';
  Result := Self;
end;

function TColumn.CascadeOnDelete: TColumn;
begin
  FOnDelete := 'cascade';
  Result := Self;
end;

function TColumn.NullOnDelete: TColumn;
begin
  FOnDelete := 'set null';
  Result := Self;
end;

function TColumn.RestrictOnDelete: TColumn;
begin
  FOnDelete := 'restrict';
  Result := Self;
end;

function TColumn.Change: TColumn;
begin
  FChange := True;
  Result := Self;
end;

function TColumn.PgKind: string;
begin
  if FAutoIncrement then
    Result := 'bigserial'
  else if FKind = 'tinyint(1)' then
    Result := 'boolean'
  else if FKind = 'tinyint' then
    Result := 'smallint'
  else if FKind = 'datetime' then
    Result := 'timestamp(0)'
  else if FKind = 'time' then
    Result := 'time(0)'
  else if FKind = 'longtext' then
    Result := 'text'
  else if FKind = 'double' then
    Result := 'double precision'
  else if FKind = 'blob' then
    Result := 'bytea'
  else if FKind = 'json' then
    Result := 'jsonb'
  else
    Result := FKind;
end;

function TColumn.PgDefault: string;
begin
  Result := FDefault;
  if FKind = 'tinyint(1)' then
    if FDefault = '1' then
      Result := 'true'
    else if FDefault = '0' then
      Result := 'false';
end;

function TColumn.Definition(Driver: string; Adding: Boolean): string;
begin
  if Driver = 'pgsql' then
  begin
    Result := QuoteName(FName) + ' ' + PgKind + IfThen(FNullable, ' null', ' not null');
    if FDefault <> '' then
      Result := Result + ' default ' + PgDefault;
    if FPrimary then
      Result := Result + ' primary key';
    if FReferences <> '' then
      Result := Result + ' references ' + FReferences;
    if (FReferences <> '') and (FOnDelete <> '') then
      Result := Result + ' on delete ' + FOnDelete;
    Exit;
  end;
  Result := QuoteName(FName) + ' ';
  if FAutoIncrement and (Driver = 'sqlite') then
    Exit(Result + 'integer primary key autoincrement not null');
  if (FKind = 'json') and (Driver = 'sqlite') then
    Result := Result + 'text'
  else if FKind = 'uuid' then
    Result := Result + 'char(36)'
  else
    Result := Result + FKind;
  if FUnsigned and (Driver = 'mysql') then
    Result := Result + ' unsigned';
  if FNullable then
    Result := Result + ' null'
  else
    Result := Result + ' not null';
  if (FDefault <> '') and (Driver = 'mysql') then
    Result := Result + ' default ' + StringReplace(FDefault, '\', '\\', [rfReplaceAll])
  else if FDefault <> '' then
    Result := Result + ' default ' + FDefault;
  if FAutoIncrement then
    Result := Result + ' auto_increment';
  if FPrimary then
    Result := Result + ' primary key';
  if Driver = 'mysql' then
  begin
    if FComment <> '' then
      Result := Result + ' comment ''' + StringReplace(StringReplace(FComment, '\', '\\',
        [rfReplaceAll]), '''', '''''', [rfReplaceAll]) + '''';
    if Adding and (FAfter <> '') then
      Result := Result + ' after ' + QuoteName(FAfter);
  end
  else if FReferences <> '' then
  begin
    { MySQL ignores it here, so Build writes it there. }
    Result := Result + ' references ' + FReferences;
    if FOnDelete <> '' then
      Result := Result + ' on delete ' + FOnDelete;
  end;
end;

{ TBlueprint }

constructor TBlueprint.Create(const AName: string);
begin
  inherited Create;
  FName := AName;
  FColumns := TObjectList.Create(True);
  FCommands := TStringList.Create;
end;

destructor TBlueprint.Destroy;
begin
  FCommands.Free;
  FColumns.Free;
  inherited Destroy;
end;

function TBlueprint.Add(const Kind, AName: string): TColumn;
begin
  Result := TColumn.Create;
  Result.FTable := Self;
  Result.FKind := Kind;
  Result.FName := AName;
  FColumns.Add(Result);
end;

function TBlueprint.Id(const AName: string): TColumn;
begin
  Result := Add('bigint', AName).Unsigned.Primary;
  Result.FAutoIncrement := True;
end;

function TBlueprint.Str(const AName: string; Length: Integer): TColumn;
begin
  Result := Add('varchar(' + IntToStr(Length) + ')', AName);
end;

function TBlueprint.Text(const AName: string): TColumn;
begin
  Result := Add('text', AName);
end;

function TBlueprint.LongText(const AName: string): TColumn;
begin
  Result := Add('longtext', AName);
end;

function TBlueprint.Int(const AName: string): TColumn;
begin
  Result := Add('int', AName);
end;

function TBlueprint.BigInt(const AName: string): TColumn;
begin
  Result := Add('bigint', AName);
end;

function TBlueprint.SmallInt(const AName: string): TColumn;
begin
  Result := Add('smallint', AName);
end;

function TBlueprint.TinyInt(const AName: string): TColumn;
begin
  Result := Add('tinyint', AName);
end;

function TBlueprint.Bool(const AName: string): TColumn;
begin
  Result := Add('tinyint(1)', AName);
end;

function TBlueprint.Decimal(const AName: string; Digits, Places: Integer): TColumn;
begin
  Result := Add(Format('decimal(%d, %d)', [Digits, Places]), AName);
end;

function TBlueprint.Double(const AName: string): TColumn;
begin
  Result := Add('double', AName);
end;

function TBlueprint.Date(const AName: string): TColumn;
begin
  Result := Add('date', AName);
end;

function TBlueprint.Time(const AName: string): TColumn;
begin
  Result := Add('time', AName);
end;

function TBlueprint.DateTime(const AName: string): TColumn;
begin
  Result := Add('datetime', AName);
end;

function TBlueprint.Timestamp(const AName: string): TColumn;
begin
  { TIMESTAMP of MySQL ends in 2038 and depends on the time zone. }
  Result := Add('datetime', AName);
end;

function TBlueprint.Json(const AName: string): TColumn;
begin
  Result := Add('json', AName);
end;

function TBlueprint.Binary(const AName: string): TColumn;
begin
  Result := Add('blob', AName);
end;

function TBlueprint.Uuid(const AName: string): TColumn;
begin
  Result := Add('uuid', AName);
  if AName = 'id' then
    Result.Primary;
end;

function TBlueprint.ForeignUuid(const AName: string): TColumn;
begin
  Result := Add('uuid', AName);
end;

procedure TBlueprint.Morphs(const AName: string);
begin
  Str(AName + '_type');
  Add('bigint', AName + '_id').Unsigned;
  Index([AName + '_type', AName + '_id']);
end;

procedure TBlueprint.UuidMorphs(const AName: string);
begin
  Str(AName + '_type');
  Uuid(AName + '_id');
  Index([AName + '_type', AName + '_id']);
end;

function TBlueprint.ForeignId(const AName: string): TColumn;
begin
  Result := Add('bigint', AName).Unsigned;
end;

procedure TBlueprint.Timestamps;
begin
  Timestamp('created_at').Nullable;
  Timestamp('updated_at').Nullable;
end;

procedure TBlueprint.RememberToken;
begin
  Str('remember_token', 100).Nullable;
end;

procedure TBlueprint.SoftDeletes;
begin
  Timestamp('deleted_at').Nullable;
end;

function TBlueprint.IndexName(const Columns: array of string; const Kind: string): string;
var
  I: Integer;
begin
  Result := FName;
  for I := 0 to High(Columns) do
    Result := Result + '_' + Columns[I];
  Result := QuoteName(StringReplace(LowerCase(Result + '_' + Kind), '.', '_', [rfReplaceAll]));
end;

function NameList(const Columns: array of string): string;
var
  I: Integer;
begin
  Result := '';
  for I := 0 to High(Columns) do
  begin
    if I > 0 then
      Result := Result + ', ';
    Result := Result + QuoteName(Columns[I]);
  end;
end;

procedure TBlueprint.Unique(const Columns: array of string);
begin
  FCommands.Add('create unique index ' + IndexName(Columns, 'unique') + ' on ' +
    QuoteName(FName) + ' (' + NameList(Columns) + ')');
end;

procedure TBlueprint.Index(const Columns: array of string);
begin
  FCommands.Add('create index ' + IndexName(Columns, 'index') + ' on ' + QuoteName(FName) +
    ' (' + NameList(Columns) + ')');
end;

procedure TBlueprint.Primary(const Columns: array of string);
begin
  { It has to be a part of the table in SQLite. }
  FCommands.Values['primary'] := '(' + NameList(Columns) + ')';
end;

procedure TBlueprint.DropColumn(const AName: string);
begin
  FCommands.Add('alter table ' + QuoteName(FName) + ' drop column ' + QuoteName(AName));
end;

procedure TBlueprint.RenameColumn(const OldName, NewName: string);
begin
  FCommands.Add('alter table ' + QuoteName(FName) + ' rename column ' + QuoteName(OldName) +
    ' to ' + QuoteName(NewName));
end;

const
  DropsIndex = 'drop index of ';
  DropsUnique = 'drop unique index of ';
  DropsForeign = 'drop foreign key ';

function JoinText(const Columns: array of string): string;
var
  I: Integer;
begin
  Result := '';
  for I := 0 to High(Columns) do
  begin
    if I > 0 then
      Result := Result + ',';
    Result := Result + Columns[I];
  end;
end;

{ An index keeps its name when its table or a column gets another one, so it is found
  by its columns. }
function IndexOf(Connection: TConnection; const Table, Columns: string; Unique: Boolean): string;
var
  Rows, Parts: TDataArray;
  I, J: Integer;
  Names: string;
begin
  if Connection.Driver = 'mysql' then
  begin
    Rows := Connection.Select('select index_name as name, group_concat(column_name order by ' +
      'seq_in_index) as columns_of from information_schema.statistics where table_schema = ' +
      'database() and table_name = ? and non_unique = ? group by index_name', [Table, Ord(not Unique)]);
    for I := 0 to High(Rows) do
      if SameText(Rows[I]['columns_of'].AsString, Columns) then
        Exit(Rows[I]['name'].AsString);
  end
  else if Connection.Driver = 'pgsql' then
  begin
    Rows := Connection.Select('select i.relname as name, string_agg(a.attname, '','' order by ' +
      'k.place) as columns_of from pg_index x join pg_class i on i.oid = x.indexrelid ' +
      'join pg_class t on t.oid = x.indrelid ' +
      'cross join lateral unnest(x.indkey) with ordinality as k(number, place) ' +
      'join pg_attribute a on a.attrelid = t.oid and a.attnum = k.number ' +
      'where t.relname = ? and t.relnamespace = current_schema()::regnamespace ' +
      'and x.indisunique = ? and not x.indisprimary group by i.relname', [Table, Unique]);
    for I := 0 to High(Rows) do
      if SameText(Rows[I]['columns_of'].AsString, Columns) then
        Exit(Rows[I]['name'].AsString);
  end
  else
  begin
    Rows := Connection.Select('select name from pragma_index_list(?) where "unique" = ?',
      [Table, Ord(Unique)]);
    for I := 0 to High(Rows) do
    begin
      Parts := Connection.Select('select name from pragma_index_info(?) order by seqno',
        [Rows[I]['name']]);
      Names := '';
      for J := 0 to High(Parts) do
        Names := Names + ',' + Parts[J]['name'].AsString;
      if SameText(Names, ',' + Columns) then
        Exit(Rows[I]['name'].AsString);
    end;
  end;
  raise EDatabase.CreateFmt('The table %s has no such index of %s.', [Table, Columns]);
end;

{ The same for a foreign key in MySQL and PostgreSQL }
function ForeignOf(Connection: TConnection; const Table, Column: string): string;
var
  Rows: TDataArray;
begin
  if Connection.Driver = 'pgsql' then
    Rows := Connection.Select('select k.constraint_name as name from information_schema.' +
      'key_column_usage k join information_schema.table_constraints c on c.constraint_name = ' +
      'k.constraint_name and c.table_schema = k.table_schema and c.table_name = k.table_name ' +
      'where k.table_schema = current_schema() and k.table_name = ? and k.column_name = ? ' +
      'and c.constraint_type = ''FOREIGN KEY''', [Table, Column])
  else
    Rows := Connection.Select('select constraint_name as name from information_schema.' +
      'key_column_usage where table_schema = database() and table_name = ? and column_name = ? ' +
      'and referenced_table_name is not null', [Table, Column]);
  if Rows = nil then
    raise EDatabase.CreateFmt('The column %s has no foreign key.', [Column]);
  Result := Rows[0]['name'].AsString;
end;

procedure TBlueprint.DropIndex(const Columns: array of string);
begin
  FCommands.Add(DropsIndex + JoinText(Columns));
end;

procedure TBlueprint.DropUnique(const Columns: array of string);
begin
  FCommands.Add(DropsUnique + JoinText(Columns));
end;

procedure TBlueprint.DropForeign(const Column: string);
begin
  FCommands.Add(DropsForeign + Column);
end;

{ The columns and keys in "create table a (b, c)", with the places of each }
procedure SplitTable(const Sql: string; out Starts, Stops: TIntegerDynArray);
var
  I, Depth: Integer;
  Quote: Char;

  procedure Close(Stop: Integer);
  begin
    SetLength(Stops, Length(Starts));
    Stops[High(Stops)] := Stop;
  end;

  procedure Open(Start: Integer);
  begin
    while (Start < Length(Sql)) and (Sql[Start] in [' ', #9, #10, #13]) do
      Inc(Start);
    SetLength(Starts, Length(Starts) + 1);
    Starts[High(Starts)] := Start;
  end;

begin
  Starts := nil;
  Stops := nil;
  Depth := 0;
  Quote := #0;
  for I := 1 to Length(Sql) do
    if Quote <> #0 then
    begin
      if Sql[I] = Quote then
        Quote := #0;
    end
    else
      case Sql[I] of
        '''', '"', '`': Quote := Sql[I];
        '(':
          begin
            Inc(Depth);
            if Depth = 1 then
              Open(I + 1);
          end;
        ')':
          begin
            Dec(Depth);
            if Depth = 0 then
            begin
              Close(I);
              Exit;
            end;
          end;
        ',':
          if Depth = 1 then
          begin
            Close(I);
            Open(I + 1);
          end;
      end;
end;

procedure TBlueprint.ChangeLite(Connection: TConnection; const Column, Definition: string);
const
  Temporary = 'paravel_changed_table';
var
  Starts, Stops: TIntegerDynArray;
  Rows: TDataArray;
  Sql, Part, Names, Name: string;
  I, At: Integer;
begin
  { Dropping the old table deletes its rows, and those that depend on them. }
  if Connection.Select('pragma foreign_keys', [])[0]['foreign_keys'].AsInteger <> 0 then
    raise EForeignKeys.CreateFmt('Only a migration can change the columns of %s.', [FName]);
  Rows := Connection.Select('select sql from sqlite_master where type = ''table'' and ' +
    'name = ? collate nocase', [FName]);
  if Rows = nil then
    raise EDatabase.CreateFmt('There is no table %s.', [FName]);
  Sql := Rows[0]['sql'].AsString;
  SplitTable(Sql, Starts, Stops);
  for I := 0 to High(Starts) do
  begin
    Part := Copy(Sql, Starts[I], Stops[I] - Starts[I]);
    if not StartsText(QuoteName(Column) + ' ', Part) and not StartsText(Column + ' ', Part) and
      not StartsText('"' + Column + '" ', Part) then Continue;
    At := Pos(' references ', LowerCase(Part));
    if Definition = '' then
    begin
      if At = 0 then
        raise EDatabase.CreateFmt('The column %s has no foreign key.', [Column]);
      SetLength(Part, At - 1);
    end
    else if (At > 0) and (Pos(' references ', Definition) = 0) then
      Part := Definition + Copy(Part, At, MaxInt)
    else
      Part := Definition;
    Sql := 'create table ' + QuoteName(Temporary) + ' (' + Copy(Sql, Starts[0], Starts[I] -
      Starts[0]) + Part + Copy(Sql, Stops[I], MaxInt);
    Rows := Connection.Select('select sql from sqlite_master where type in (''index'', ''trigger'') ' +
      'and sql is not null and tbl_name = ? collate nocase', [FName]);
    Names := '';
    for Name in Connection.Columns(FName) do
    begin
      if Names <> '' then
        Names := Names + ', ';
      Names := Names + QuoteName(Name);
    end;
    Connection.Execute(Sql, []);
    Connection.Execute('insert into ' + QuoteName(Temporary) + ' (' + Names + ') select ' + Names +
      ' from ' + QuoteName(FName), []);
    Connection.Execute('drop table ' + QuoteName(FName), []);
    Connection.Execute('alter table ' + QuoteName(Temporary) + ' rename to ' + QuoteName(FName), []);
    for At := 0 to High(Rows) do
      Connection.Execute(Rows[At]['sql'].AsString, []);
    Exit;
  end;
  raise EDatabase.CreateFmt('The table %s has no column %s.', [FName, Column]);
end;

{ PostgreSQL changes the parts of a column one by one. }
procedure ChangePg(Connection: TConnection; const Table: string; Column: TColumn);
var
  Start: string;
begin
  Start := 'alter table ' + QuoteName(Table) + ' alter column ' + QuoteName(Column.Name) + ' ';
  { The old default may not fit the new type. }
  Connection.Execute(Start + 'drop default', []);
  Connection.Execute(Start + 'type ' + Column.PgKind + ' using ' + QuoteName(Column.Name) + '::' +
    Column.PgKind, []);
  Connection.Execute(Start + IfThen(Column.FNullable, 'drop not null', 'set not null'), []);
  if Column.FDefault <> '' then
    Connection.Execute(Start + 'set default ' + Column.PgDefault, []);
end;

procedure TBlueprint.Build(Connection: TConnection);
var
  I: Integer;
  Column: TColumn;
  Body, Key, Foreign, Command, Driver: string;
begin
  Driver := Connection.Driver;
  if FCreating and FIfMissing and Connection.HasTable(FName) then Exit;
  Body := '';
  { A new key may have the name of the old one. }
  I := 0;
  while I < FCommands.Count do
    if StartsWith(DropsForeign, FCommands[I]) then
    begin
      Key := Copy(FCommands[I], Length(DropsForeign) + 1, MaxInt);
      if Driver = 'mysql' then
        Connection.Execute('alter table ' + QuoteName(FName) + ' ' + DropsForeign +
          QuoteName(ForeignOf(Connection, FName, Key)), [])
      else if Driver = 'pgsql' then
        Connection.Execute('alter table ' + QuoteName(FName) + ' drop constraint ' +
          QuoteName(ForeignOf(Connection, FName, Key)), [])
      else
        ChangeLite(Connection, Key, '');
      FCommands.Delete(I);
    end
    else
      Inc(I);
  for I := 0 to FColumns.Count - 1 do
  begin
    Column := TColumn(FColumns[I]);
    Foreign := '';
    if (Column.FReferences <> '') and ((Driver = 'mysql') or (Driver = 'pgsql') and
      Column.FChange) then
    begin
      Foreign := 'constraint ' + IndexName([Column.FName], 'foreign') + ' foreign key (' +
        QuoteName(Column.FName) + ') references ' + Column.FReferences;
      if Column.FOnDelete <> '' then
        Foreign := Foreign + ' on delete ' + Column.FOnDelete;
    end;
    if FCreating then
    begin
      if Body <> '' then
        Body := Body + ', ';
      Body := Body + Column.Definition(Driver, False);
      if Foreign <> '' then
        Body := Body + ', ' + Foreign;
    end
    else
    begin
      if not Column.FChange then
        Connection.Execute('alter table ' + QuoteName(FName) + ' add column ' +
          Column.Definition(Driver, True), [])
      else if Driver = 'mysql' then
        Connection.Execute('alter table ' + QuoteName(FName) + ' modify column ' +
          Column.Definition(Driver, True), [])
      else if Driver = 'pgsql' then
        ChangePg(Connection, FName, Column)
      else
        ChangeLite(Connection, Column.FName, Column.Definition(Driver, False));
      if Foreign <> '' then
        Connection.Execute('alter table ' + QuoteName(FName) + ' add ' + Foreign, []);
    end;
    if Column.FUnique then
      Unique([Column.FName]);
    if Column.FIndex then
      Index([Column.FName]);
    if (Column.FComment <> '') and (Driver = 'pgsql') then
      FCommands.Add('comment on column ' + QuoteName(FName + '.' + Column.FName) + ' is ' +
        QuotedStr(Column.FComment));
  end;
  Key := FCommands.Values['primary'];
  if FCommands.IndexOfName('primary') >= 0 then
    FCommands.Delete(FCommands.IndexOfName('primary'));
  if FCreating then
  begin
    if Key <> '' then
      Body := Body + ', primary key ' + Key;
    Command := 'create table ' + QuoteName(FName) + ' (' + Body + ')';
    if Driver = 'mysql' then
      Command := Command + ' default character set utf8mb4 collate utf8mb4_unicode_ci';
    Connection.Execute(Command, []);
  end
  else if Key <> '' then
    Connection.Execute('alter table ' + QuoteName(FName) + ' add primary key ' + Key, []);
  for I := 0 to FCommands.Count - 1 do
  begin
    Command := FCommands[I];
    if StartsWith(DropsIndex, Command) then
      Command := 'drop index ' + QuoteName(IndexOf(Connection, FName,
        Copy(Command, Length(DropsIndex) + 1, MaxInt), False))
    else if StartsWith(DropsUnique, Command) then
      Command := 'drop index ' + QuoteName(IndexOf(Connection, FName,
        Copy(Command, Length(DropsUnique) + 1, MaxInt), True));
    if (Driver = 'mysql') and StartsWith('drop index', Command) then
      Command := Command + ' on ' + QuoteName(FName);
    Connection.Execute(Command, []);
  end;
end;

{ Schema }

class procedure Schema.Flush;
var
  Table: TBlueprint;
begin
  Table := ThreadBlueprint;
  if Table = nil then Exit;
  ThreadBlueprint := nil;
  try
    Table.Build(DB.Connection(SchemaConnection));
  finally
    Table.Free;
  end;
end;

class procedure Schema.UseConnection(const Name: string);
begin
  Flush;
  SchemaConnection := Name;
end;

class procedure Schema.Discard;
begin
  SchemaConnection := '';
  FreeAndNil(ThreadBlueprint);
end;

class function Schema.CreateTable(const Name: string): TBlueprint;
begin
  Flush;
  Result := TBlueprint.Create(Name);
  Result.FCreating := True;
  ThreadBlueprint := Result;
end;

class function Schema.CreateTableIfMissing(const Name: string): TBlueprint;
begin
  Result := CreateTable(Name);
  Result.FIfMissing := True;
end;

class function Schema.Table(const Name: string): TBlueprint;
begin
  Flush;
  Result := TBlueprint.Create(Name);
  ThreadBlueprint := Result;
end;

class procedure Schema.Drop(const Name: string);
begin
  Flush;
  DB.Connection(SchemaConnection).Execute('drop table ' + QuoteName(Name), []);
end;

class procedure Schema.DropIfExists(const Name: string);
begin
  Flush;
  DB.Connection(SchemaConnection).Execute('drop table if exists ' + QuoteName(Name), []);
end;

class procedure Schema.Rename(const OldName, NewName: string);
begin
  Flush;
  DB.Connection(SchemaConnection).Execute('alter table ' + QuoteName(OldName) + ' rename to ' +
    QuoteName(NewName), []);
end;

class function Schema.HasTable(const Name: string): Boolean;
begin
  Flush;
  Result := DB.Connection(SchemaConnection).HasTable(Name);
end;

class function Schema.HasColumn(const Table, Column: string): Boolean;
var
  Name: string;
begin
  Flush;
  for Name in DB.Connection(SchemaConnection).Columns(Table) do
    if SameText(Name, Column) then
      Exit(True);
  Result := False;
end;

{ Migrations }

constructor TMigration.Create;
begin
  inherited Create;
end;

procedure TMigration.Down;
begin
end;

constructor TSeeder.Create;
begin
  inherited Create;
end;

procedure TSeeder.Call(Seeder: TClass);
var
  Item: TSeeder;
begin
  Item := TSeederClass(Seeder).Create;
  try
    Item.Run;
  finally
    Item.Free;
  end;
end;

procedure RegisterMigration(const Name: string; MigrationClass: TMigrationClass);
begin
  if Migrations.IndexOf(Name) >= 0 then
    raise EDatabase.CreateFmt('There are two migrations with the name %s.', [Name]);
  Migrations.AddObject(Name, TObject(Pointer(MigrationClass)));
end;

procedure RegisterSeeder(SeederClass: TSeederClass);
begin
  Seeders.Add(SeederClass);
end;

procedure PrepareMigrations;
var
  Table: TBlueprint;
begin
  Table := Schema.CreateTableIfMissing('migrations');
  Table.Id;
  Table.Str('migration');
  Table.Int('batch');
  Schema.Flush;
end;

procedure RunOnce(const Name: string; MigrationClass: TMigrationClass; Up: Boolean;
  Batch: Integer);
var
  Migration: TMigration;
  Transaction: ITransaction;
begin
  { MySQL ends a transaction with every change of a table. }
  if DB.Connection.Driver <> 'mysql' then
    Transaction := DB.Transaction;
  Migration := MigrationClass.Create;
  try
    try
      if Up then
        Migration.Up
      else
        Migration.Down;
      Schema.UseConnection('');
    except
      Schema.Discard;
      raise;
    end;
  finally
    Migration.Free;
  end;
  if Up then
    DB.Statement('insert into migrations (migration, batch) values (?, ?)', [Name, Batch])
  else
    DB.Statement('delete from migrations where migration = ?', [Name]);
  if Transaction <> nil then
    Transaction.Commit;
end;

procedure RunMigration(const Name: string; MigrationClass: TMigrationClass; Up: Boolean;
  Batch: Integer);
begin
  try
    RunOnce(Name, MigrationClass, Up, Batch);
  except
    { It has been rolled back. The keys cannot be turned off during a transaction, so
      it starts again without them. }
    on E: EForeignKeys do
    begin
      if DB.Connection.FLevel > 0 then
        raise;
      DB.Statement('pragma foreign_keys = off');
      try
        RunOnce(Name, MigrationClass, Up, Batch);
      finally
        DB.Statement('pragma foreign_keys = on');
      end;
    end;
  end;
end;

function RunMigrations(Note: TNoteEvent): Integer;
var
  Batch, I: Integer;
  Start: QWord;
begin
  Result := 0;
  PrepareMigrations;
  Batch := DB.Select('select coalesce(max(batch), 0) as last from migrations')[0]['last'].AsInteger + 1;
  for I := 0 to Migrations.Count - 1 do
  begin
    if DB.Select('select 1 as found from migrations where migration = ?', [Migrations[I]]) <> nil then
      Continue;
    Start := GetTickCount64;
    RunMigration(Migrations[I], TMigrationClass(Pointer(Migrations.Objects[I])), True, Batch);
    if Assigned(Note) then
      Note(Format('%s %dms DONE', [Migrations[I], GetTickCount64 - Start]));
    Inc(Result);
  end;
end;

function RollbackMigrations(Note: TNoteEvent; Steps: Integer): Integer;
var
  Rows: TDataArray;
  I, Index: Integer;
  Name: string;
begin
  Result := 0;
  if not Schema.HasTable('migrations') then Exit;
  if Steps > 0 then
    Rows := DB.Select('select migration from migrations order by batch desc, migration desc limit ' +
      IntToStr(Steps))
  else
    Rows := DB.Select('select migration from migrations where batch = ' +
      '(select last from (select max(batch) as last from migrations) as m) order by migration desc');
  for I := 0 to High(Rows) do
  begin
    Name := Rows[I]['migration'].AsString;
    Index := Migrations.IndexOf(Name);
    if Index < 0 then
      raise EDatabase.CreateFmt('The program has no migration %s any more.', [Name]);
    RunMigration(Name, TMigrationClass(Pointer(Migrations.Objects[Index])), False, 0);
    if Assigned(Note) then
      Note(Name + ' ROLLED BACK');
    Inc(Result);
  end;
end;

procedure DropAllTables;
var
  Rows: TDataArray;
  I: Integer;
begin
  if DB.Connection.Driver = 'sqlite' then
  begin
    DB.Statement('pragma foreign_keys = off');
    Rows := DB.Select('select name from sqlite_master where type = ''table'' ' +
      'and name not like ''sqlite_%''');
  end
  else if DB.Connection.Driver = 'pgsql' then
  begin
    Rows := DB.Select('select tablename as name from pg_tables where schemaname = current_schema()');
    for I := 0 to High(Rows) do
      DB.Statement('drop table ' + QuoteName(Rows[I]['name'].AsString) + ' cascade');
    Exit;
  end
  else
  begin
    DB.Statement('set foreign_key_checks = 0');
    Rows := DB.Select('select table_name as name from information_schema.tables ' +
      'where table_schema = database() and table_type = ''BASE TABLE''');
  end;
  try
    for I := 0 to High(Rows) do
      Schema.Drop(Rows[I]['name'].AsString);
  finally
    if DB.Connection.Driver = 'sqlite' then
      DB.Statement('pragma foreign_keys = on')
    else
      DB.Statement('set foreign_key_checks = 1');
  end;
end;

function MigrationStates: TMigrationStates;
var
  Rows: TDataArray;
  I, J, Count: Integer;
  Found: Boolean;
begin
  Result := nil;
  Rows := nil;
  if Schema.HasTable('migrations') then
    Rows := DB.Select('select migration, batch from migrations order by migration');
  SetLength(Result, Migrations.Count + Length(Rows));
  for I := 0 to Migrations.Count - 1 do
  begin
    Result[I].Name := Migrations[I];
    Result[I].Known := True;
    Result[I].Batch := 0;
  end;
  Count := Migrations.Count;
  for I := 0 to High(Rows) do
  begin
    Found := False;
    for J := 0 to Migrations.Count - 1 do
      if Migrations[J] = Rows[I]['migration'].AsString then
      begin
        Result[J].Batch := Rows[I]['batch'].AsInteger;
        Found := True;
      end;
    if Found then Continue;
    Result[Count].Name := Rows[I]['migration'].AsString;
    Result[Count].Batch := Rows[I]['batch'].AsInteger;
    Result[Count].Known := False;
    Inc(Count);
  end;
  SetLength(Result, Count);
end;

function MigrationsIn(const LiteFile: string): TStringArray;
var
  Connection: TLiteConnection;
  Rows: TDataArray;
  I: Integer;
begin
  Result := nil;
  Connection := TLiteConnection.CreateReader(LiteFile);
  try
    if not Connection.HasTable('migrations') then Exit;
    Rows := Connection.Select('select migration from migrations order by migration', []);
    SetLength(Result, Length(Rows));
    for I := 0 to High(Rows) do
      Result[I] := Rows[I]['migration'].AsString;
  finally
    Connection.Free;
  end;
end;

procedure RunSeeders(Note: TNoteEvent);
var
  I: Integer;
  Seeder: TSeeder;
begin
  for I := 0 to Seeders.Count - 1 do
  begin
    Seeder := TSeederClass(Seeders[I]).Create;
    try
      Seeder.Run;
    finally
      Seeder.Free;
    end;
    if Assigned(Note) then
      Note(Copy(Seeders[I].ClassName, 2, MaxInt) + ' DONE');
  end;
end;

initialization
  InitCriticalSection(LiteLock);
  Migrations := TStringList.Create;
  Migrations.Sorted := True;
  Seeders := TClassList.Create;

finalization
  DB.Disconnect;
  Schema.Discard;
  Seeders.Free;
  Migrations.Free;
end.
