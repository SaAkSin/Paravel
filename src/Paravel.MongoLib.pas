{ The parts of the C driver of MongoDB that Paravel.Mongo uses. The library is loaded when it
  is first needed, so that programs start without it. Homebrew has it: brew install
  mongo-c-driver. On Debian and Ubuntu it is libmongoc. Version 2 comes first, because only
  that one knows new servers. }
unit Paravel.MongoLib;

{$mode delphi}{$H+}

interface

const
  MONGOC_ERROR_API_VERSION_2 = 2;

  MONGOC_FIND_AND_MODIFY_REMOVE = 1;
  MONGOC_FIND_AND_MODIFY_UPSERT = 2;
  MONGOC_FIND_AND_MODIFY_RETURN_NEW = 4;

type
  { They are known only to the library. }
  PMongoUri = type Pointer;
  PMongoPool = type Pointer;
  PMongoClient = type Pointer;
  PMongoCollection = type Pointer;
  PMongoCursor = type Pointer;
  PMongoIndex = type Pointer;
  PMongoModifyOptions = type Pointer;
  { A bson_t }
  PBson = type Pointer;
  PPBson = ^PBson;

  TBsonError = record
    Domain, Code: LongWord;
    { The last byte belongs to the library. }
    Message: array[0..503] of AnsiChar;
  end;

  { A place for a bson_t that the library fills. It has to begin at a multiple of 128. }
  TBsonSpace = record
  private
    FSpace: array[0..255] of Byte;
  public
    function Handle: PBson;
  end;

  { update_one, update_many and replace_one }
  TMongoUpdate = function(Collection: PMongoCollection; Selector, Changes, Options, Reply: PBson;
    out Error: TBsonError): ByteBool; cdecl;
  { delete_one and delete_many }
  TMongoDelete = function(Collection: PMongoCollection; Selector, Options, Reply: PBson;
    out Error: TBsonError): ByteBool; cdecl;

var
  bson_new_from_data: function(Data: Pointer; Size: PtrUInt): PBson; cdecl;
  bson_get_data: function(Bson: PBson): PByte; cdecl;
  bson_destroy: procedure(Bson: PBson); cdecl;
  bson_decimal128_to_string: procedure(Value: Pointer; Text: PAnsiChar); cdecl;

  mongoc_uri_new_with_error: function(Text: PAnsiChar; out Error: TBsonError): PMongoUri; cdecl;
  mongoc_uri_get_database: function(Uri: PMongoUri): PAnsiChar; cdecl;
  mongoc_uri_destroy: procedure(Uri: PMongoUri); cdecl;
  mongoc_client_pool_new_with_error: function(Uri: PMongoUri; out Error: TBsonError): PMongoPool; cdecl;
  mongoc_client_pool_set_error_api: function(Pool: PMongoPool; Version: LongInt): ByteBool; cdecl;
  mongoc_client_pool_pop: function(Pool: PMongoPool): PMongoClient; cdecl;
  mongoc_client_pool_push: procedure(Pool: PMongoPool; Client: PMongoClient); cdecl;
  mongoc_client_command_simple: function(Client: PMongoClient; Database: PAnsiChar; Command: PBson;
    ReadPreferences: Pointer; Reply: PBson; out Error: TBsonError): ByteBool; cdecl;
  mongoc_client_get_collection: function(Client: PMongoClient;
    Database, Name: PAnsiChar): PMongoCollection; cdecl;
  mongoc_collection_destroy: procedure(Collection: PMongoCollection); cdecl;
  mongoc_collection_find_with_opts: function(Collection: PMongoCollection; Filter, Options: PBson;
    ReadPreferences: Pointer): PMongoCursor; cdecl;
  mongoc_collection_aggregate: function(Collection: PMongoCollection; Flags: LongInt;
    Pipeline, Options: PBson; ReadPreferences: Pointer): PMongoCursor; cdecl;
  mongoc_collection_count_documents: function(Collection: PMongoCollection; Filter, Options: PBson;
    ReadPreferences: Pointer; Reply: PBson; out Error: TBsonError): Int64; cdecl;
  mongoc_collection_insert_many: function(Collection: PMongoCollection; Documents: PPBson;
    Count: PtrUInt; Options, Reply: PBson; out Error: TBsonError): ByteBool; cdecl;
  mongoc_collection_update_one, mongoc_collection_update_many,
    mongoc_collection_replace_one: TMongoUpdate;
  mongoc_collection_delete_one, mongoc_collection_delete_many: TMongoDelete;
  mongoc_collection_find_and_modify_with_opts: function(Collection: PMongoCollection; Query: PBson;
    Options: PMongoModifyOptions; Reply: PBson; out Error: TBsonError): ByteBool; cdecl;
  mongoc_find_and_modify_opts_new: function: PMongoModifyOptions; cdecl;
  mongoc_find_and_modify_opts_destroy: procedure(Options: PMongoModifyOptions); cdecl;
  mongoc_find_and_modify_opts_set_update, mongoc_find_and_modify_opts_set_sort,
    mongoc_find_and_modify_opts_set_fields, mongoc_find_and_modify_opts_append:
    function(Options: PMongoModifyOptions; Value: PBson): ByteBool; cdecl;
  mongoc_find_and_modify_opts_set_flags: function(Options: PMongoModifyOptions;
    Flags: LongInt): ByteBool; cdecl;
  mongoc_index_model_new: function(Keys, Options: PBson): PMongoIndex; cdecl;
  mongoc_index_model_destroy: procedure(Index: PMongoIndex); cdecl;
  mongoc_collection_create_indexes_with_opts: function(Collection: PMongoCollection;
    Indexes: Pointer; Count: PtrUInt; Options, Reply: PBson; out Error: TBsonError): ByteBool; cdecl;
  mongoc_cursor_next: function(Cursor: PMongoCursor; out Document: PBson): ByteBool; cdecl;
  mongoc_cursor_error: function(Cursor: PMongoCursor; out Error: TBsonError): ByteBool; cdecl;
  mongoc_cursor_destroy: procedure(Cursor: PMongoCursor); cdecl;

{ Loads the library the first time, from any thread. Raises an exception without it. }
procedure LoadMongoLibrary;

implementation

uses
  SysUtils, DynLibs, Paravel.Platform;

const
  {$ifdef DARWIN}
  Places: array[0..3] of string = ('/opt/homebrew/opt/mongo-c-driver/lib/libmongoc2.2.dylib',
    '/usr/local/opt/mongo-c-driver/lib/libmongoc2.2.dylib',
    '/opt/homebrew/opt/mongo-c-driver@1/lib/libmongoc-1.0.0.dylib',
    '/usr/local/opt/mongo-c-driver@1/lib/libmongoc-1.0.0.dylib');
  {$else}{$ifdef WINDOWS}
  Places: array[0..1] of string = ('mongoc2.dll', 'mongoc-1.0.dll');
  BsonPlaces: array[0..1] of string = ('bson2.dll', 'bson-1.0.dll');
  {$else}
  Places: array[0..1] of string = ('libmongoc2.so.2', 'libmongoc-1.0.so.0');
  {$endif}{$endif}

var
  Lock: TRTLCriticalSection;
  Handle: TLibHandle = NilHandle;

procedure Load;
var
  Loaded, Bson: TLibHandle;
  Name: string;
  Start: procedure; cdecl;
  SetLogHandler: procedure(Handler, Data: Pointer); cdecl;

  function Find(const Name: string): Pointer;
  begin
    Result := GetProcAddress(Loaded, Name);
    if Result = nil then
      Result := GetProcAddress(Bson, Name);
    if Result = nil then
      raise Exception.CreateFmt('The MongoDB driver has no %s.', [Name]);
  end;

begin
  Loaded := NilHandle;
  { The variable PARAVEL_LIBMONGOC comes first, then a file next to the program. }
  Name := EnvironmentValue('PARAVEL_LIBMONGOC');
  if Name <> '' then
    Loaded := LoadFirstLibrary([Name])
  else
  begin
    {$if defined(LINUX)}
    Name := ExtractFilePath(ProgramFile) + 'libmongoc2.so.2';
    if FileExists(Name) then
      Loaded := LoadLibrary(Name);
    {$endif}
    if Loaded = NilHandle then
      Loaded := LoadFirstLibrary(Places);
  end;
  if Loaded = NilHandle then
    raise Exception.Create('The MongoDB driver was not found. ' + {$ifdef WINDOWS}
      'Put the DLLs of the MongoDB C driver next to the program.'
      {$else}'Install it with: ' +
      {$ifdef DARWIN}'brew install mongo-c-driver'{$else}'apt install libmongoc2-2 (or libmongoc-1.0-0)'{$endif}{$endif});
  { The functions for BSON are in a second library, which the first one has loaded. }
  Bson := Loaded;
  {$ifdef WINDOWS}
  Bson := LoadFirstLibrary(BsonPlaces);
  {$endif}
  @bson_new_from_data := Find('bson_new_from_data');
  @bson_get_data := Find('bson_get_data');
  @bson_destroy := Find('bson_destroy');
  @bson_decimal128_to_string := Find('bson_decimal128_to_string');
  @mongoc_uri_new_with_error := Find('mongoc_uri_new_with_error');
  @mongoc_uri_get_database := Find('mongoc_uri_get_database');
  @mongoc_uri_destroy := Find('mongoc_uri_destroy');
  @mongoc_client_pool_new_with_error := Find('mongoc_client_pool_new_with_error');
  @mongoc_client_pool_set_error_api := Find('mongoc_client_pool_set_error_api');
  @mongoc_client_pool_pop := Find('mongoc_client_pool_pop');
  @mongoc_client_pool_push := Find('mongoc_client_pool_push');
  @mongoc_client_command_simple := Find('mongoc_client_command_simple');
  @mongoc_client_get_collection := Find('mongoc_client_get_collection');
  @mongoc_collection_destroy := Find('mongoc_collection_destroy');
  @mongoc_collection_find_with_opts := Find('mongoc_collection_find_with_opts');
  @mongoc_collection_aggregate := Find('mongoc_collection_aggregate');
  @mongoc_collection_count_documents := Find('mongoc_collection_count_documents');
  @mongoc_collection_insert_many := Find('mongoc_collection_insert_many');
  @mongoc_collection_update_one := Find('mongoc_collection_update_one');
  @mongoc_collection_update_many := Find('mongoc_collection_update_many');
  @mongoc_collection_replace_one := Find('mongoc_collection_replace_one');
  @mongoc_collection_delete_one := Find('mongoc_collection_delete_one');
  @mongoc_collection_delete_many := Find('mongoc_collection_delete_many');
  @mongoc_collection_find_and_modify_with_opts := Find('mongoc_collection_find_and_modify_with_opts');
  @mongoc_find_and_modify_opts_new := Find('mongoc_find_and_modify_opts_new');
  @mongoc_find_and_modify_opts_destroy := Find('mongoc_find_and_modify_opts_destroy');
  @mongoc_find_and_modify_opts_set_update := Find('mongoc_find_and_modify_opts_set_update');
  @mongoc_find_and_modify_opts_set_sort := Find('mongoc_find_and_modify_opts_set_sort');
  @mongoc_find_and_modify_opts_set_fields := Find('mongoc_find_and_modify_opts_set_fields');
  @mongoc_find_and_modify_opts_append := Find('mongoc_find_and_modify_opts_append');
  @mongoc_find_and_modify_opts_set_flags := Find('mongoc_find_and_modify_opts_set_flags');
  @mongoc_index_model_new := Find('mongoc_index_model_new');
  @mongoc_index_model_destroy := Find('mongoc_index_model_destroy');
  @mongoc_collection_create_indexes_with_opts := Find('mongoc_collection_create_indexes_with_opts');
  @mongoc_cursor_next := Find('mongoc_cursor_next');
  @mongoc_cursor_error := Find('mongoc_cursor_error');
  @mongoc_cursor_destroy := Find('mongoc_cursor_destroy');
  { It would write to the output of the program, and errors become exceptions anyway. }
  @SetLogHandler := Find('mongoc_log_set_handler');
  SetLogHandler(nil, nil);
  @Start := Find('mongoc_init');
  Start();
  Handle := Loaded;
end;

procedure LoadMongoLibrary;
begin
  EnterCriticalSection(Lock);
  try
    if Handle = NilHandle then
      Load;
  finally
    LeaveCriticalSection(Lock);
  end;
end;

{ TBsonSpace }

function TBsonSpace.Handle: PBson;
begin
  Result := PBson((PtrUInt(@FSpace) + 127) and not PtrUInt(127));
end;

initialization
  InitCriticalSection(Lock);

{ The section is not freed, because a thread may still use it. }
end.
