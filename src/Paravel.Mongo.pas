{ MongoDB. A collection is a query, as Table is for the other databases:

    for Law in Mongo.Collection('laws').Where('status', 'approved').OrderBy('title').Cursor do
      WriteLn(Law['title'].AsString);

    Mongo.Collection('settings').Where('key', 'theme').UpdateOne(Pairs(['value', 'dark']));

  Documents are maps, and keep the order of their keys. Methods that take a map know the
  operators of MongoDB: Matching(Pairs(['tags', Pairs(['$size', 2])])). }
unit Paravel.Mongo;

{$mode delphi}{$H+}{$pointermath on}

interface

uses
  SysUtils, Paravel.Support, Paravel.Model, Paravel.MongoLib;

type
  EMongo = class(EParavel)
  private
    FCode: Integer;
    FDuplicate: Boolean;
  public
    { The number that the server gave to the error, or that of the driver }
    property Code: Integer read FCode;
    { A document with this value exists already in a unique index }
    property IsDuplicate: Boolean read FDuplicate;
  end;

  { A value of a type that only MongoDB has. It comes back into a document as it was. }
  TBsonValue = class(TDataObject)
  private
    FBsonType: Byte;
    FBytes: string;
  public
    constructor Create(BsonType: Byte; const Bytes: string); reintroduce;
    { ObjectId is 24 letters, Regex is /pattern/options, Binary is its bytes, and Decimal128
      is its number. }
    function ToText: string; override;
    { JSON has ToText, and binary data as Base64. }
    function ToData: TData; override;
    { The number of the type in BSON: 7 for an ObjectId }
    property BsonType: Byte read FBsonType;
    { As in BSON, without the name }
    property Bytes: string read FBytes;
  end;

  TMongoResult = record
    { How many documents fit, and how many of them are different now }
    Matched, Modified: Int64;
    { The _id of a document that Upsert has made, or NULL }
    UpsertedId: TData;
  end;

  { The documents that come one after the other. Only a few are in memory. }
  TMongoCursor = record
  private
    FCollection: string;
    FFilter, FOptions: TData;
    { FFilter is a pipeline. }
    FAggregate: Boolean;
  public type
    TEnumerator = class
    private
      FClient: PMongoClient;
      FCollection: PMongoCollection;
      FCursor: Pointer;
      FPool: PMongoPool;
      FCurrent: TData;
    public
      constructor Create(const Source: TMongoCursor);
      destructor Destroy; override;
      function MoveNext: Boolean;
      property Current: TData read FCurrent;
    end;
  public
    function GetEnumerator: TEnumerator;
    { All of them as a list }
    function Get: TData;
  end;

  { A text of 24 letters that is compared with _id becomes an ObjectId. }
  IMongoQuery = interface
    function Where(const Field: string; const Value: TData): IMongoQuery; overload;
    { = != <> < <= > >= like regexp, or an operator of MongoDB such as $size }
    function Where(const Field, Op: string; const Value: TData): IMongoQuery; overload;
    { As in SQL, everything since the last OrWhere belongs together. }
    function OrWhere(const Field: string; const Value: TData): IMongoQuery; overload;
    function OrWhere(const Field, Op: string; const Value: TData): IMongoQuery; overload;
    function WhereIn(const Field: string; const Values: array of TData): IMongoQuery; overload;
    function WhereIn(const Field: string; const Values: TData): IMongoQuery; overload;
    function WhereNotIn(const Field: string; const Values: array of TData): IMongoQuery; overload;
    function WhereNotIn(const Field: string; const Values: TData): IMongoQuery; overload;
    { Also when there is no such field }
    function WhereNull(const Field: string): IMongoQuery;
    function WhereNotNull(const Field: string): IMongoQuery;
    function WhereBetween(const Field: string; const Least, Most: TData): IMongoQuery;
    { A filter of MongoDB. Texts stay texts here, also for _id. }
    function Matching(const Filter: TData): IMongoQuery;
    function OrderBy(const Field: string; const Direction: string = 'asc'): IMongoQuery;
    function OrderByDesc(const Field: string): IMongoQuery;
    function Limit(Count: Integer): IMongoQuery;
    function Offset(Count: Integer): IMongoQuery;
    { Only these fields, and _id }
    function Select(const Fields: array of string): IMongoQuery;
    { More options of MongoDB: projection, hint, collation, maxTimeMS }
    function Options(const Values: TData): IMongoQuery;
    { All documents as a list }
    function Get: TData;
    function Cursor: TMongoCursor;
    { NULL without a document }
    function First: TData;
    { Without a document it becomes a 404 page. }
    function FirstOrFail: TData;
    function Find(const Id: TData): TData;
    function FindOrFail(const Id: TData): TData;
    { One field of the first document. Dots lead into it. }
    function Value(const Field: string): TData;
    { One field of all documents }
    function Pluck(const Field: string): TData;
    function Count: Int64;
    function Exists: Boolean;
    function DoesntExist: Boolean;
    { Page 0 is the one in the address: ?page=2 }
    function Paginate(PerPage: Integer = 15; Page: Integer = 0): TPaginator;
    { The conditions come before the steps of the pipeline. }
    function Aggregate(const Pipeline: array of TData): TMongoCursor;
    { Returns the _id. It is a new ObjectId when the document has none. }
    function Insert(const Document: TData): TData; overload;
    { Names and values in turn }
    function Insert(const Values: array of TData): TData; overload;
    { Returns the list of _id }
    function InsertMany(const Documents: array of TData): TData;
    { Changes are the new values, or operators such as $set, $unset and $inc. With Upsert, a
      document is made when none fits. }
    function UpdateOne(const Changes: TData; Upsert: Boolean = False): TMongoResult;
    function UpdateMany(const Changes: TData; Upsert: Boolean = False): TMongoResult;
    { Names and values in turn, for all documents. Returns how many are different now. }
    function Update(const Values: array of TData): Int64;
    { The document gets all of its fields from this one. Only _id stays. }
    function Replace(const Document: TData; Upsert: Boolean = False): TMongoResult;
    { Changes the first document, and returns how it is after it, or before. Nobody else can
      come in between. NULL without a document }
    function FindAndUpdate(const Changes: TData; After: Boolean = True;
      Upsert: Boolean = False): TData;
    function FindAndDelete: TData;
    function Increment(const Field: string): Int64; overload;
    function Increment(const Field: string; const Amount: TData): Int64; overload;
    { Returns how many are gone }
    function Delete: Int64;
    function DeleteOne: Int64;
    { CreateIndex(Pairs(['type', 1, 'created_at', -1]), Pairs(['unique', True])). Nothing
      happens when there is the same one. }
    procedure CreateIndex(const Keys: TData); overload;
    procedure CreateIndex(const Keys, IndexOptions: TData); overload;
    procedure DropIndex(const Name: string);
    { The list of what MongoDB knows about each one }
    function Indexes: TData;
    { Deletes the collection with its indexes }
    procedure Drop;
    { What the conditions are for MongoDB }
    function Filter: TData;
  end;

  { The settings come from .env: MONGODB_URI and MONGODB_DATABASE. Without them, and with
    DB_CONNECTION=mongodb, they are DB_HOST, DB_PORT, DB_DATABASE, DB_USERNAME, DB_PASSWORD,
    DB_AUTHENTICATION_DATABASE, DB_TLS and DB_TLS_CA_FILE. }
  Mongo = class
  public
    class function Collection(const Name: string): IMongoQuery; static;
    { Runs any command: Mongo.Command(Pairs(['ping', 1])) }
    class function Command(const Document: TData): TData; static;
    { The names }
    class function Collections: TData; static;
    class function HasCollection(const Name: string): Boolean; static;
    class function Database: string; static;
  end;

{ A new one }
function ObjectId: TData; overload;
{ Raises EMongo when Text is not 24 hexadecimal digits }
function ObjectId(const Text: string): TData; overload;
function IsObjectId(const Value: TData): Boolean;
function MongoRegex(const Pattern: string; const Options: string = ''): TData;
{ Text that a pattern finds as it is }
function QuoteRegex(const S: string): string;
function MongoBinary(const Bytes: string): TData;

{ Documents as MongoDB stores them }
function ToBson(const Document: TData): string;
function ParseBson(const Bytes: string): TData;

implementation

uses
  DateUtils, Math, Paravel.Platform, Paravel.Crypto;

const
  BSON_DOUBLE = 1;
  BSON_STRING = 2;
  BSON_DOCUMENT = 3;
  BSON_ARRAY = 4;
  BSON_BINARY = 5;
  BSON_UNDEFINED = 6;
  BSON_OBJECT_ID = 7;
  BSON_BOOLEAN = 8;
  BSON_DATE = 9;
  BSON_NULL = 10;
  BSON_REGEX = 11;
  BSON_POINTER = 12;
  BSON_CODE = 13;
  BSON_SYMBOL = 14;
  BSON_CODE_WITH_SCOPE = 15;
  BSON_INT32 = 16;
  BSON_TIMESTAMP = 17;
  BSON_INT64 = 18;
  BSON_DECIMAL = 19;
  BSON_MIN_KEY = 255;
  BSON_MAX_KEY = 127;

  MaxDepth = 100;

type
  { A document for the library }
  IBson = interface
    function Handle: PBson;
  end;

  TBson = class(TInterfacedObject, IBson)
  private
    FHandle: PBson;
  public
    constructor Create(const Document: TData);
    destructor Destroy; override;
    function Handle: PBson;
  end;

  TPool = record
    Uri: string;
    Handle: PMongoPool;
    { The one in the address }
    Database: string;
  end;

  { A connection for one operation }
  TLink = class
  private
    FPool: PMongoPool;
    FClient: PMongoClient;
    FCollection: PMongoCollection;
  public
    constructor Create(const Collection: string);
    destructor Destroy; override;
  end;

  TChangeKind = (ckOne, ckMany, ckReplace);

  TMongoQuery = class(TInterfacedObject, IMongoQuery)
  private
    FName: string;
    { Lists of conditions. One of them has to fit completely. }
    FAlternatives: array of TData;
    FSort, FOptions: TData;
    FLimit, FOffset: Integer;
    procedure Add(const Condition: TData; Alternative: Boolean = False);
    procedure AddWhere(const Field, Op: string; const Value: TData; Alternative: Boolean = False);
    { The options for finding documents }
    function FindOptions: TData;
    function Change(Kind: TChangeKind; const Changes: TData; Upsert: Boolean): TMongoResult;
    function Remove(One: Boolean): Int64;
    function FindAndModify(const Changes: TData; Flags: LongInt): TData;
  public
    constructor Create(const Name: string);
    function Where(const Field: string; const Value: TData): IMongoQuery; overload;
    function Where(const Field, Op: string; const Value: TData): IMongoQuery; overload;
    function OrWhere(const Field: string; const Value: TData): IMongoQuery; overload;
    function OrWhere(const Field, Op: string; const Value: TData): IMongoQuery; overload;
    function WhereIn(const Field: string; const Values: array of TData): IMongoQuery; overload;
    function WhereIn(const Field: string; const Values: TData): IMongoQuery; overload;
    function WhereNotIn(const Field: string; const Values: array of TData): IMongoQuery; overload;
    function WhereNotIn(const Field: string; const Values: TData): IMongoQuery; overload;
    function WhereNull(const Field: string): IMongoQuery;
    function WhereNotNull(const Field: string): IMongoQuery;
    function WhereBetween(const Field: string; const Least, Most: TData): IMongoQuery;
    function Matching(const Filter: TData): IMongoQuery;
    function OrderBy(const Field: string; const Direction: string = 'asc'): IMongoQuery;
    function OrderByDesc(const Field: string): IMongoQuery;
    function Limit(Count: Integer): IMongoQuery;
    function Offset(Count: Integer): IMongoQuery;
    function Select(const Fields: array of string): IMongoQuery;
    function Options(const Values: TData): IMongoQuery;
    function Get: TData;
    function Cursor: TMongoCursor;
    function First: TData;
    function FirstOrFail: TData;
    function Find(const Id: TData): TData;
    function FindOrFail(const Id: TData): TData;
    function Value(const Field: string): TData;
    function Pluck(const Field: string): TData;
    function Count: Int64;
    function Exists: Boolean;
    function DoesntExist: Boolean;
    function Paginate(PerPage: Integer = 15; Page: Integer = 0): TPaginator;
    function Aggregate(const Pipeline: array of TData): TMongoCursor;
    function Insert(const Document: TData): TData; overload;
    function Insert(const Values: array of TData): TData; overload;
    function InsertMany(const Documents: array of TData): TData;
    function UpdateOne(const Changes: TData; Upsert: Boolean = False): TMongoResult;
    function UpdateMany(const Changes: TData; Upsert: Boolean = False): TMongoResult;
    function Update(const Values: array of TData): Int64;
    function Replace(const Document: TData; Upsert: Boolean = False): TMongoResult;
    function FindAndUpdate(const Changes: TData; After: Boolean = True;
      Upsert: Boolean = False): TData;
    function FindAndDelete: TData;
    function Increment(const Field: string): Int64; overload;
    function Increment(const Field: string; const Amount: TData): Int64; overload;
    function Delete: Int64;
    function DeleteOne: Int64;
    procedure CreateIndex(const Keys: TData); overload;
    procedure CreateIndex(const Keys, IndexOptions: TData); overload;
    procedure DropIndex(const Name: string);
    function Indexes: TData;
    procedure Drop;
    function Filter: TData;
  end;

var
  Lock: TRTLCriticalSection;
  { They stay until the end of the program, because another thread may use them. }
  Pools: array of TPool;
  { Five bytes of this program, and a number that grows }
  IdSeed: string;
  IdCount: LongInt;

procedure Fail(const Message: string; Code: Integer); overload;
var
  E: EMongo;
begin
  E := EMongo.Create(Message);
  E.FCode := Code;
  { The last two come from old servers. }
  E.FDuplicate := (Code = 11000) or (Code = 11001) or (Code = 12582);
  raise E;
end;

procedure Fail(const Error: TBsonError); overload;
begin
  Fail(string(PAnsiChar(@Error.Message)), Integer(Error.Code));
end;

{ BSON }

function Raw32(Value: LongInt): string;
begin
  Value := NtoLE(Value);
  SetLength(Result, SizeOf(Value));
  Move(Value, Result[1], SizeOf(Value));
end;

function Raw64(Value: Int64): string;
begin
  Value := NtoLE(Value);
  SetLength(Result, SizeOf(Value));
  Move(Value, Result[1], SizeOf(Value));
end;

{ A string that ends with a zero byte cannot have one inside. }
function ZeroText(const S: string): string;
begin
  if Pos(#0, S) > 0 then
    raise EMongo.Create('The name of a field and a pattern cannot have a zero byte.');
  Result := S + #0;
end;

function BsonText(const S: string): string;
begin
  if not IsUtf8(S) then
    raise EMongo.Create('A text for MongoDB has to be UTF-8. MongoBinary is for other bytes.');
  Result := Raw32(Length(S) + 1) + S + #0;
end;

function BsonDocument(const Value: TData; Depth: Integer): string;

  { The value without its name. BsonType is the byte in front of the name. }
  function Item(Value: TData; out BsonType: Byte): string;
  var
    Inner: TData;
    Number: Double;
  begin
    Result := '';
    if (Value.Kind = dkObject) and not (Value.AsObject is TBsonValue) then
    begin
      { A model or a list of them }
      Inner := Value.AsObject.ToData;
      if (Inner.Kind = dkObject) and (Inner.AsObject = Value.AsObject) then
        raise EMongo.CreateFmt('%s cannot become a document.', [Value.AsObject.ClassName]);
      Exit(Item(Inner, BsonType));
    end;
    case Value.Kind of
      dkNull: BsonType := BSON_NULL;
      dkBoolean:
        begin
          BsonType := BSON_BOOLEAN;
          Result := Chr(Ord(Value.AsBoolean));
        end;
      dkInteger:
        { The drivers of other languages choose the size in the same way. }
        if (Value.AsInteger >= Low(LongInt)) and (Value.AsInteger <= High(LongInt)) then
        begin
          BsonType := BSON_INT32;
          Result := Raw32(Value.AsInteger);
        end
        else
        begin
          BsonType := BSON_INT64;
          Result := Raw64(Value.AsInteger);
        end;
      dkFloat:
        begin
          BsonType := BSON_DOUBLE;
          Number := Value.AsFloat;
          Result := Raw64(PInt64(@Number)^);
        end;
      dkDateTime:
        begin
          BsonType := BSON_DATE;
          Result := Raw64(Round((LocalTimeToUniversal(Value.AsDateTime) - UnixDateDelta) *
            MSecsPerDay));
        end;
      dkObject:
        begin
          BsonType := TBsonValue(Value.AsObject).BsonType;
          Result := TBsonValue(Value.AsObject).Bytes;
        end;
      dkList:
        begin
          BsonType := BSON_ARRAY;
          Result := BsonDocument(Value, Depth + 1);
        end;
      dkMap:
        begin
          BsonType := BSON_DOCUMENT;
          Result := BsonDocument(Value, Depth + 1);
        end;
    else
      BsonType := BSON_STRING;
      Result := BsonText(Value.AsString);
    end;
  end;

var
  I, Size: Integer;
  BsonType: Byte;
  Part: string;

  procedure Append(const S: string);
  begin
    while Size + Length(S) > Length(Result) do
      SetLength(Result, Length(Result) * 2 + 64);
    if S <> '' then
      Move(S[1], Result[Size + 1], Length(S));
    Inc(Size, Length(S));
  end;

begin
  if Depth > MaxDepth then
    raise EMongo.Create('A document cannot have more than 100 levels.');
  Result := '';
  Size := 4;
  for I := 0 to Value.Count - 1 do
  begin
    Part := Item(Value.At(I), BsonType);
    Append(Chr(BsonType));
    Append(ZeroText(Value.KeyAt(I)));
    Append(Part);
  end;
  Append(#0);
  SetLength(Result, Size);
  Part := Raw32(Size);
  Move(Part[1], Result[1], 4);
end;

function ToBson(const Document: TData): string;
begin
  case Document.Kind of
    dkNull, dkList, dkMap: Result := BsonDocument(Document, 0);
    dkObject:
      if Document.AsObject is TBsonValue then
        raise EMongo.Create('Only a map can be a document.')
      else
        Result := BsonDocument(Document.AsObject.ToData, 0);
  else
    raise EMongo.Create('Only a map can be a document.');
  end;
end;

{ Reads what comes from the library or a caller, and never beyond Last. }
function ReadDocument(var Place: PByte; Last: PByte; List: Boolean; Depth: Integer): TData;
var
  BsonType: Byte;
  Key: string;
  Finish: PByte;

  procedure Need(Size: Int64);
  begin
    if (Size < 0) or (Size > Finish - Place) then
      raise EMongo.Create('This is not a valid BSON document.');
  end;

  function Next32: LongInt;
  begin
    Need(4);
    Move(Place^, Result, 4);
    Result := LEtoN(Result);
    Inc(Place, 4);
  end;

  function Next64: Int64;
  begin
    Need(8);
    Move(Place^, Result, 8);
    Result := LEtoN(Result);
    Inc(Place, 8);
  end;

  function NextBytes(Size: Int64): string;
  begin
    Need(Size);
    SetString(Result, PAnsiChar(Place), Size);
    Inc(Place, Size);
  end;

  function NextZeroText: string;
  var
    Start: PByte;
  begin
    Start := Place;
    while (Place < Finish) and (Place^ <> 0) do
      Inc(Place);
    Need(1);
    SetString(Result, PAnsiChar(Start), Place - Start);
    Inc(Place);
  end;

  function NextText: string;
  var
    Size: LongInt;
  begin
    Size := Next32;
    if Size < 1 then
      Need(-1);
    Result := NextBytes(Size);
    SetLength(Result, Size - 1);
  end;

  { With the four bytes of its size, which count bytes after Extra more }
  function NextSized(Extra: Integer): string;
  var
    Size: LongInt;
  begin
    Size := Next32;
    if Size < 0 then
      Need(-1);
    Dec(Place, 4);
    Result := NextBytes(Int64(Size) + Extra);
  end;

  function NextDate: TData;
  var
    Milliseconds: Int64;
  begin
    Milliseconds := Next64;
    { From the year 1 to 9999. Others stay as they are. }
    if (Milliseconds < -62135596800000 + MSecsPerDay) or
      (Milliseconds > 253402300799999 - MSecsPerDay) then
      Result := TBsonValue.Create(BSON_DATE, Raw64(Milliseconds))
    else
      Result := UniversalTimeToLocal(UnixDateDelta + Milliseconds / MSecsPerDay);
  end;

  function NextDouble: Double;
  var
    Bits: Int64;
  begin
    Bits := Next64;
    Move(Bits, Result, 8);
  end;

  function NextValue: TData;
  begin
    case BsonType of
      BSON_NULL, BSON_UNDEFINED: Result := TData.Null;
      BSON_DOUBLE: Result := NextDouble;
      BSON_STRING, BSON_SYMBOL: Result := NextText;
      BSON_DOCUMENT: Result := ReadDocument(Place, Finish, False, Depth + 1);
      BSON_ARRAY: Result := ReadDocument(Place, Finish, True, Depth + 1);
      BSON_BOOLEAN: Result := NextBytes(1) <> #0;
      BSON_DATE: Result := NextDate;
      BSON_INT32: Result := Int64(Next32);
      BSON_INT64: Result := Next64;
      BSON_OBJECT_ID: Result := TBsonValue.Create(BsonType, NextBytes(12));
      BSON_BINARY: Result := TBsonValue.Create(BsonType, NextSized(5));
      BSON_REGEX: Result := TBsonValue.Create(BsonType, NextZeroText + #0 + NextZeroText + #0);
      BSON_CODE: Result := TBsonValue.Create(BsonType, NextSized(4));
      BSON_POINTER: Result := TBsonValue.Create(BsonType, NextSized(16));
      BSON_CODE_WITH_SCOPE: Result := TBsonValue.Create(BsonType, NextSized(0));
      BSON_TIMESTAMP: Result := TBsonValue.Create(BsonType, NextBytes(8));
      BSON_DECIMAL: Result := TBsonValue.Create(BsonType, NextBytes(16));
      BSON_MIN_KEY, BSON_MAX_KEY: Result := TBsonValue.Create(BsonType, '');
    else
      raise EMongo.CreateFmt('BSON has no type %d.', [BsonType]);
    end;
  end;

var
  Size: LongInt;
  Start: PByte;
begin
  if Depth > MaxDepth * 2 then
    raise EMongo.Create('The document has too many levels.');
  Finish := Last;
  Start := Place;
  Size := Next32;
  if Size < 5 then
    Need(-1);
  Place := Start;
  Need(Size);
  Finish := Start + Size;
  Inc(Place, 4);
  if List then
    Result := TData.List
  else
    Result := TData.Map;
  repeat
    Need(1);
    BsonType := Place^;
    Inc(Place);
    if BsonType = 0 then Break;
    Key := NextZeroText;
    if List then
      Result.Add(NextValue)
    else
      Result.Add(Key, NextValue);
  until False;
  if Place <> Finish then
    raise EMongo.Create('This is not a valid BSON document.');
end;

function ParseBson(const Bytes: string): TData;
var
  Place: PByte;
begin
  Place := PByte(PAnsiChar(Bytes));
  Result := ReadDocument(Place, Place + Length(Bytes), False, 0);
end;

{ A document that belongs to the library }
function ReadBson(Handle: PBson): TData;
var
  Place: PByte;
  Size: LongInt;
begin
  Place := bson_get_data(Handle);
  Move(Place^, Size, 4);
  Result := ReadDocument(Place, Place + LEtoN(Size), False, 0);
end;

{ TBson }

constructor TBson.Create(const Document: TData);
var
  Bytes: string;
begin
  inherited Create;
  Bytes := ToBson(Document);
  FHandle := bson_new_from_data(PAnsiChar(Bytes), Length(Bytes));
  if FHandle = nil then
    raise EMongo.Create('The document is too large for MongoDB.');
end;

destructor TBson.Destroy;
begin
  if FHandle <> nil then
    bson_destroy(FHandle);
  inherited Destroy;
end;

function TBson.Handle: PBson;
begin
  Result := FHandle;
end;

{ TBsonValue }

constructor TBsonValue.Create(BsonType: Byte; const Bytes: string);
begin
  inherited Create;
  FBsonType := BsonType;
  FBytes := Bytes;
end;

function TBsonValue.ToText: string;
var
  Letter: Char;
  Middle: Integer;
  Number: array[0..63] of AnsiChar;
begin
  Result := '';
  case FBsonType of
    BSON_OBJECT_ID:
      for Letter in FBytes do
        Result := Result + LowerCase(IntToHex(Ord(Letter), 2));
    BSON_REGEX:
      begin
        Middle := Pos(#0, FBytes);
        Result := '/' + System.Copy(FBytes, 1, Middle - 1) + '/' +
          System.Copy(FBytes, Middle + 1, Length(FBytes) - Middle - 1);
      end;
    { After the size and the kind }
    BSON_BINARY: Result := System.Copy(FBytes, 6, MaxInt);
    BSON_DECIMAL:
      begin
        LoadMongoLibrary;
        Number[0] := #0;
        bson_decimal128_to_string(PAnsiChar(FBytes), Number);
        Result := string(PAnsiChar(@Number));
      end;
  end;
end;

function TBsonValue.ToData: TData;
begin
  if FBsonType = BSON_BINARY then
    Result := ToBase64(ToText)
  else
    Result := ToText;
end;

{ Values }

function ObjectId: TData;
var
  Bytes: string;
  Number: LongWord;
begin
  Number := LongWord(DateTimeToUnix(Now, False));
  Bytes := Chr(Number shr 24) + Chr(Number shr 16 and 255) + Chr(Number shr 8 and 255) +
    Chr(Number and 255) + IdSeed;
  Number := LongWord(InterlockedIncrement(IdCount));
  Bytes := Bytes + Chr(Number shr 16 and 255) + Chr(Number shr 8 and 255) + Chr(Number and 255);
  Result := TBsonValue.Create(BSON_OBJECT_ID, Bytes);
end;

function LooksLikeId(const S: string): Boolean;
var
  Letter: Char;
begin
  Result := Length(S) = 24;
  if Result then
    for Letter in S do
      if not (Letter in ['0'..'9', 'a'..'f', 'A'..'F']) then Exit(False);
end;

function ObjectId(const Text: string): TData;
var
  Bytes: string;
  I: Integer;
begin
  if not LooksLikeId(Text) then
    raise EMongo.CreateFmt('"%s" is not an ObjectId.', [Text]);
  SetLength(Bytes, 12);
  for I := 1 to 12 do
    Bytes[I] := Chr(StrToInt('$' + System.Copy(Text, I * 2 - 1, 2)));
  Result := TBsonValue.Create(BSON_OBJECT_ID, Bytes);
end;

function IsObjectId(const Value: TData): Boolean;
begin
  Result := (Value.Kind = dkObject) and (Value.AsObject is TBsonValue) and
    (TBsonValue(Value.AsObject).BsonType = BSON_OBJECT_ID);
end;

function MongoRegex(const Pattern, Options: string): TData;
begin
  Result := TBsonValue.Create(BSON_REGEX, ZeroText(Pattern) + ZeroText(Options));
end;

function QuoteRegex(const S: string): string;
var
  Letter: Char;
begin
  Result := '';
  for Letter in S do
  begin
    if Letter in ['\', '.', '+', '*', '?', '[', ']', '^', '$', '(', ')', '{', '}', '|', '#', '-',
      '/'] then
      Result := Result + '\';
    Result := Result + Letter;
  end;
end;

function MongoBinary(const Bytes: string): TData;
begin
  Result := TBsonValue.Create(BSON_BINARY, Raw32(Length(Bytes)) + #0 + Bytes);
end;

{ Connections }

function SettingsUri: string;
var
  User, Name: string;
begin
  Result := Env('MONGODB_URI');
  if Result <> '' then Exit;
  if Env('DB_CONNECTION') <> 'mongodb' then
    raise EMongo.Create('MONGODB_URI is not set. It can be mongodb://127.0.0.1:27017.');
  User := Env('DB_USERNAME');
  if User <> '' then
    User := UrlEncode(User) + ':' + UrlEncode(Env('DB_PASSWORD')) + '@';
  Result := 'mongodb://' + User + Env('DB_HOST', '127.0.0.1');
  { More than one server, and names with a port, stay as they are. }
  if (Pos(':', Env('DB_HOST')) = 0) and (Pos(',', Env('DB_HOST')) = 0) then
    Result := Result + ':' + Env('DB_PORT', '27017');
  Result := Result + '/?';
  if User <> '' then
    Result := Result + 'authSource=' + UrlEncode(Env('DB_AUTHENTICATION_DATABASE', 'admin')) + '&';
  Name := Env('DB_TLS_CA_FILE');
  if Env('DB_TLS', False) or (Name <> '') then
    Result := Result + 'tls=true&';
  if Name <> '' then
    Result := Result + 'tlsCAFile=' + UrlEncode(Name) + '&';
  SetLength(Result, Length(Result) - 1);
end;

{ The pool for the settings, which is made the first time }
function NeedPool: TPool;
var
  Text: string;
  Uri: PMongoUri;
  Error: TBsonError;
  Name: PAnsiChar;
  I: Integer;
begin
  LoadMongoLibrary;
  Text := SettingsUri;
  EnterCriticalSection(Lock);
  try
    for I := 0 to High(Pools) do
      if Pools[I].Uri = Text then
        Exit(Pools[I]);
    Result.Uri := Text;
    Uri := mongoc_uri_new_with_error(PAnsiChar(Text), Error);
    if Uri = nil then
      Fail(Error);
    try
      Name := mongoc_uri_get_database(Uri);
      Result.Database := string(Name);
      Result.Handle := mongoc_client_pool_new_with_error(Uri, Error);
      if Result.Handle = nil then
        Fail(Error);
    finally
      mongoc_uri_destroy(Uri);
    end;
    mongoc_client_pool_set_error_api(Result.Handle, MONGOC_ERROR_API_VERSION_2);
    SetLength(Pools, Length(Pools) + 1);
    Pools[High(Pools)] := Result;
  finally
    LeaveCriticalSection(Lock);
  end;
end;

function DatabaseOf(const Pool: TPool): string;
begin
  Result := Env('MONGODB_DATABASE');
  if Result = '' then
    Result := Pool.Database;
  if (Result = '') and (Env('DB_CONNECTION') = 'mongodb') then
    Result := Env('DB_DATABASE', 'laravel');
  if Result = '' then
    raise EMongo.Create('MONGODB_DATABASE is not set.');
end;

{ TLink }

constructor TLink.Create(const Collection: string);
var
  Pool: TPool;
  Database: string;
begin
  inherited Create;
  Pool := NeedPool;
  Database := DatabaseOf(Pool);
  FClient := mongoc_client_pool_pop(Pool.Handle);
  if FClient = nil then
    raise EMongo.Create('All connections to MongoDB are in use.');
  FPool := Pool.Handle;
  if Collection <> '' then
    FCollection := mongoc_client_get_collection(FClient, PAnsiChar(Database), PAnsiChar(Collection));
end;

destructor TLink.Destroy;
begin
  if FCollection <> nil then
    mongoc_collection_destroy(FCollection);
  if FClient <> nil then
    mongoc_client_pool_push(FPool, FClient);
  inherited Destroy;
end;

{ TMongoCursor }

constructor TMongoCursor.TEnumerator.Create(const Source: TMongoCursor);
var
  Link: TLink;
  First, Options: IBson;
begin
  inherited Create;
  Link := TLink.Create(Source.FCollection);
  try
    First := TBson.Create(Source.FFilter);
    Options := TBson.Create(Source.FOptions);
    if Source.FAggregate then
      FCursor := mongoc_collection_aggregate(Link.FCollection, 0, First.Handle, Options.Handle, nil)
    else
      FCursor := mongoc_collection_find_with_opts(Link.FCollection, First.Handle, Options.Handle, nil);
    { They are its own from here on. }
    FPool := Link.FPool;
    FClient := Link.FClient;
    FCollection := Link.FCollection;
    Link.FClient := nil;
    Link.FCollection := nil;
  finally
    Link.Free;
  end;
end;

destructor TMongoCursor.TEnumerator.Destroy;
begin
  if FCursor <> nil then
    mongoc_cursor_destroy(FCursor);
  if FCollection <> nil then
    mongoc_collection_destroy(FCollection);
  if FClient <> nil then
    mongoc_client_pool_push(FPool, FClient);
  inherited Destroy;
end;

function TMongoCursor.TEnumerator.MoveNext: Boolean;
var
  Document: PBson;
  Error: TBsonError;
begin
  Result := mongoc_cursor_next(FCursor, Document);
  if Result then
    FCurrent := ReadBson(Document)
  else if mongoc_cursor_error(FCursor, Error) then
    Fail(Error);
end;

function TMongoCursor.GetEnumerator: TEnumerator;
begin
  Result := TEnumerator.Create(Self);
end;

function TMongoCursor.Get: TData;
var
  Item: TData;
begin
  Result := TData.List;
  for Item in Self do
    Result.Add(Item);
end;

{ TMongoQuery }

constructor TMongoQuery.Create(const Name: string);
begin
  inherited Create;
  if Name = '' then
    raise EMongo.Create('A collection needs a name.');
  FName := Name;
  FOptions := TData.Map;
  FSort := TData.Map;
end;

procedure TMongoQuery.Add(const Condition: TData; Alternative: Boolean);
begin
  if Alternative or (FAlternatives = nil) then
  begin
    SetLength(FAlternatives, Length(FAlternatives) + 1);
    FAlternatives[High(FAlternatives)] := TData.List;
  end;
  FAlternatives[High(FAlternatives)].Add(Condition);
end;

function MakeId(const Value: TData): TData;
var
  I: Integer;
begin
  Result := Value;
  if (Value.Kind = dkString) and LooksLikeId(Value.AsString) then
    Result := ObjectId(Value.AsString)
  else if Value.Kind = dkList then
  begin
    Result := TData.List;
    for I := 0 to Value.Count - 1 do
      Result.Add(MakeId(Value.At(I)));
  end;
end;

{ The pattern for LIKE of SQL }
function LikePattern(const S: string): string;
var
  Letter: Char;
begin
  Result := '^';
  for Letter in S do
    case Letter of
      '%': Result := Result + '.*';
      '_': Result := Result + '.';
    else
      Result := Result + QuoteRegex(Letter);
    end;
  Result := Result + '$';
end;

procedure TMongoQuery.AddWhere(const Field, Op: string; const Value: TData; Alternative: Boolean);
const
  Names: array[0..6] of string = ('!=', '<>', '<', '<=', '>', '>=', 'regexp');
  Operators: array[0..6] of string = ('$ne', '$ne', '$lt', '$lte', '$gt', '$gte', '$regex');
var
  Fitting: TData;
  Name: string;
  I: Integer;
begin
  Fitting := Value;
  if (Field = '_id') or EndsWith('._id', Field) then
    Fitting := MakeId(Value);
  Name := LowerCase(Op);
  if Name = '=' then
  begin
    { A pattern or a map with operators would mean something else. }
    if (Fitting.Kind = dkMap) or (Fitting.Kind = dkObject) then
      Fitting := Pairs(['$eq', Fitting]);
    Add(Pairs([Field, Fitting]), Alternative);
    Exit;
  end;
  if Name = 'like' then
    Fitting := Pairs(['$regex', MongoRegex(LikePattern(Value.AsString), 'is')])
  else if StartsWith('$', Op) then
    Fitting := Pairs([Op, Fitting])
  else
  begin
    I := High(Names);
    while (I >= 0) and (Names[I] <> Name) do
      Dec(I);
    if I < 0 then
      raise EMongo.CreateFmt('"%s" is not an operator.', [Op]);
    Fitting := Pairs([Operators[I], Fitting]);
  end;
  Add(Pairs([Field, Fitting]), Alternative);
end;

function TMongoQuery.Filter: TData;
var
  I: Integer;
  List: TData;

  function Group(const Conditions: TData): TData;
  begin
    if Conditions.Count = 1 then
      Result := Conditions.At(0)
    else
      Result := Pairs(['$and', Conditions]);
  end;

begin
  if FAlternatives = nil then
    Exit(TData.Map);
  if Length(FAlternatives) = 1 then
    Exit(Group(FAlternatives[0]));
  List := TData.List;
  for I := 0 to High(FAlternatives) do
    List.Add(Group(FAlternatives[I]));
  Result := Pairs(['$or', List]);
end;

function TMongoQuery.FindOptions: TData;
begin
  Result := FOptions.Copy;
  if FSort.Count > 0 then
    Result['sort'] := FSort;
  if FLimit > 0 then
    Result['limit'] := FLimit;
  if FOffset > 0 then
    Result['skip'] := FOffset;
end;

function TMongoQuery.Where(const Field: string; const Value: TData): IMongoQuery;
begin
  AddWhere(Field, '=', Value);
  Result := Self;
end;

function TMongoQuery.Where(const Field, Op: string; const Value: TData): IMongoQuery;
begin
  AddWhere(Field, Op, Value);
  Result := Self;
end;

function TMongoQuery.OrWhere(const Field: string; const Value: TData): IMongoQuery;
begin
  AddWhere(Field, '=', Value, True);
  Result := Self;
end;

function TMongoQuery.OrWhere(const Field, Op: string; const Value: TData): IMongoQuery;
begin
  AddWhere(Field, Op, Value, True);
  Result := Self;
end;

function ListOf(const Values: array of TData): TData;
var
  I: Integer;
begin
  Result := TData.List;
  for I := 0 to High(Values) do
    Result.Add(Values[I]);
end;

function TMongoQuery.WhereIn(const Field: string; const Values: array of TData): IMongoQuery;
begin
  AddWhere(Field, '$in', ListOf(Values));
  Result := Self;
end;

function TMongoQuery.WhereIn(const Field: string; const Values: TData): IMongoQuery;
begin
  AddWhere(Field, '$in', Values);
  Result := Self;
end;

function TMongoQuery.WhereNotIn(const Field: string; const Values: array of TData): IMongoQuery;
begin
  AddWhere(Field, '$nin', ListOf(Values));
  Result := Self;
end;

function TMongoQuery.WhereNotIn(const Field: string; const Values: TData): IMongoQuery;
begin
  AddWhere(Field, '$nin', Values);
  Result := Self;
end;

function TMongoQuery.WhereNull(const Field: string): IMongoQuery;
begin
  AddWhere(Field, '=', TData.Null);
  Result := Self;
end;

function TMongoQuery.WhereNotNull(const Field: string): IMongoQuery;
begin
  AddWhere(Field, '!=', TData.Null);
  Result := Self;
end;

function TMongoQuery.WhereBetween(const Field: string; const Least, Most: TData): IMongoQuery;
begin
  AddWhere(Field, '>=', Least);
  AddWhere(Field, '<=', Most);
  Result := Self;
end;

function TMongoQuery.Matching(const Filter: TData): IMongoQuery;
begin
  Add(Filter);
  Result := Self;
end;

function TMongoQuery.OrderBy(const Field, Direction: string): IMongoQuery;
begin
  if SameText(Direction, 'asc') then
    FSort[Field] := 1
  else if SameText(Direction, 'desc') then
    FSort[Field] := -1
  else
    raise EMongo.CreateFmt('"%s" is not a direction.', [Direction]);
  Result := Self;
end;

function TMongoQuery.OrderByDesc(const Field: string): IMongoQuery;
begin
  Result := OrderBy(Field, 'desc');
end;

function TMongoQuery.Limit(Count: Integer): IMongoQuery;
begin
  FLimit := Count;
  Result := Self;
end;

function TMongoQuery.Offset(Count: Integer): IMongoQuery;
begin
  FOffset := Count;
  Result := Self;
end;

function TMongoQuery.Select(const Fields: array of string): IMongoQuery;
var
  Field: string;
  Projection: TData;
begin
  Projection := TData.Map;
  for Field in Fields do
    Projection[Field] := 1;
  FOptions['projection'] := Projection;
  Result := Self;
end;

function TMongoQuery.Options(const Values: TData): IMongoQuery;
var
  I: Integer;
begin
  for I := 0 to Values.Count - 1 do
    FOptions[Values.KeyAt(I)] := Values.At(I);
  Result := Self;
end;

function TMongoQuery.Cursor: TMongoCursor;
begin
  Result.FCollection := FName;
  Result.FFilter := Filter;
  Result.FOptions := FindOptions;
  Result.FAggregate := False;
end;

function TMongoQuery.Get: TData;
begin
  Result := Cursor.Get;
end;

function TMongoQuery.First: TData;
var
  Source: TMongoCursor;
  Item: TData;
begin
  Result := TData.Null;
  Source := Cursor;
  Source.FOptions['limit'] := 1;
  for Item in Source do
    Result := Item;
end;

function TMongoQuery.FirstOrFail: TData;
begin
  Result := First;
  if Result.IsNull then
    raise EModelNotFound.CreateFmt('There is no such document in %s.', [FName]);
end;

function TMongoQuery.Find(const Id: TData): TData;
begin
  Result := Where('_id', Id).First;
end;

function TMongoQuery.FindOrFail(const Id: TData): TData;
begin
  Result := Where('_id', Id).FirstOrFail;
end;

function TMongoQuery.Value(const Field: string): TData;
begin
  Result := Select([Field]).First.Get(Field);
end;

function TMongoQuery.Pluck(const Field: string): TData;
var
  Item: TData;
begin
  Select([Field]);
  Result := TData.List;
  for Item in Cursor do
    Result.Add(Item.Get(Field));
end;

function TMongoQuery.Count: Int64;
var
  Link: TLink;
  Selector, More: IBson;
  Values: TData;
  Error: TBsonError;
begin
  { Everything else would change the number. }
  Values := FOptions.Copy;
  Values.Remove('projection');
  Link := TLink.Create(FName);
  try
    Selector := TBson.Create(Filter);
    More := TBson.Create(Values);
    Result := mongoc_collection_count_documents(Link.FCollection, Selector.Handle, More.Handle, nil,
      nil, Error);
    if Result < 0 then
      Fail(Error);
  finally
    Link.Free;
  end;
end;

function TMongoQuery.Exists: Boolean;
begin
  Result := not Select(['_id']).First.IsNull;
end;

function TMongoQuery.DoesntExist: Boolean;
begin
  Result := not Exists;
end;

function TMongoQuery.Paginate(PerPage, Page: Integer): TPaginator;
begin
  if (Page < 1) and Assigned(CurrentPage) then
    Page := CurrentPage;
  Page := Max(1, Page);
  PerPage := Max(1, PerPage);
  FLimit := PerPage;
  FOffset := (Page - 1) * PerPage;
  Result := TPaginator.CreateFor(Get, Count, PerPage, Page);
end;

function TMongoQuery.Aggregate(const Pipeline: array of TData): TMongoCursor;
var
  I: Integer;
begin
  Result.FCollection := FName;
  Result.FFilter := TData.List;
  if FAlternatives <> nil then
    Result.FFilter.Add(Pairs(['$match', Filter]));
  for I := 0 to High(Pipeline) do
    Result.FFilter.Add(Pipeline[I]);
  Result.FOptions := FOptions;
  Result.FAggregate := True;
end;

function TMongoQuery.InsertMany(const Documents: array of TData): TData;
var
  Link: TLink;
  Items: array of IBson;
  Handles: array of PBson;
  Document, Given: TData;
  Space: TBsonSpace;
  Error: TBsonError;
  Done: Boolean;
  I, J: Integer;
begin
  Result := TData.List;
  if Length(Documents) = 0 then Exit;
  Link := TLink.Create(FName);
  try
    SetLength(Items, Length(Documents));
    SetLength(Handles, Length(Documents));
    for I := 0 to High(Documents) do
    begin
      Document := Documents[I];
      if (Document.Kind = dkObject) and not (Document.AsObject is TBsonValue) then
        Document := Document.AsObject.ToData;
      if not Document.Has('_id') then
      begin
        { It comes first, as the server would put it. }
        Given := Document;
        Document := Pairs(['_id', ObjectId]);
        for J := 0 to Given.Count - 1 do
          Document.Add(Given.KeyAt(J), Given.At(J));
      end;
      Result.Add(Document['_id']);
      Items[I] := TBson.Create(Document);
      Handles[I] := Items[I].Handle;
    end;
    Done := mongoc_collection_insert_many(Link.FCollection, @Handles[0], Length(Handles), nil,
      Space.Handle, Error);
    bson_destroy(Space.Handle);
    if not Done then
      Fail(Error);
  finally
    Link.Free;
  end;
end;

function TMongoQuery.Insert(const Document: TData): TData;
begin
  Result := InsertMany([Document]).At(0);
end;

function TMongoQuery.Insert(const Values: array of TData): TData;
begin
  Result := Insert(Pairs(Values));
end;

{ New values become a $set. A pipeline and operators stay as they are. }
function Operators(const Changes: TData): TData;
begin
  if (Changes.Kind = dkList) or StartsWith('$', Changes.KeyAt(0)) then
    Result := Changes
  else
    Result := Pairs(['$set', Changes]);
end;

function TMongoQuery.Change(Kind: TChangeKind; const Changes: TData; Upsert: Boolean): TMongoResult;
var
  Link: TLink;
  Selector, Update, More: IBson;
  Values: TData;
  Write: TMongoUpdate;
  Space: TBsonSpace;
  Error: TBsonError;
  Done: Boolean;
begin
  if (Changes.Count = 0) and (Kind <> ckReplace) then
    raise EMongo.Create('There are no changes.');
  Values := FOptions.Copy;
  if Upsert then
    Values['upsert'] := True;
  Link := TLink.Create(FName);
  try
    Selector := TBson.Create(Filter);
    if Kind = ckReplace then
      Update := TBson.Create(Changes)
    else
      Update := TBson.Create(Operators(Changes));
    More := TBson.Create(Values);
    case Kind of
      ckOne: Write := mongoc_collection_update_one;
      ckMany: Write := mongoc_collection_update_many;
    else
      Write := mongoc_collection_replace_one;
    end;
    Done := Write(Link.FCollection, Selector.Handle, Update.Handle, More.Handle, Space.Handle, Error);
    try
      if not Done then
        Fail(Error);
      Values := ReadBson(Space.Handle);
    finally
      bson_destroy(Space.Handle);
    end;
  finally
    Link.Free;
  end;
  Result.Matched := Values['matchedCount'].AsInteger;
  Result.Modified := Values['modifiedCount'].AsInteger;
  Result.UpsertedId := Values['upsertedId'];
end;

function TMongoQuery.UpdateOne(const Changes: TData; Upsert: Boolean): TMongoResult;
begin
  Result := Change(ckOne, Changes, Upsert);
end;

function TMongoQuery.UpdateMany(const Changes: TData; Upsert: Boolean): TMongoResult;
begin
  Result := Change(ckMany, Changes, Upsert);
end;

function TMongoQuery.Update(const Values: array of TData): Int64;
begin
  Result := UpdateMany(Pairs(Values)).Modified;
end;

function TMongoQuery.Replace(const Document: TData; Upsert: Boolean): TMongoResult;
begin
  Result := Change(ckReplace, Document, Upsert);
end;

function TMongoQuery.Increment(const Field: string): Int64;
begin
  Result := Increment(Field, 1);
end;

function TMongoQuery.Increment(const Field: string; const Amount: TData): Int64;
begin
  Result := UpdateMany(Pairs(['$inc', Pairs([Field, Amount])])).Modified;
end;

function TMongoQuery.FindAndModify(const Changes: TData; Flags: LongInt): TData;
var
  Link: TLink;
  Selector, Update, Sort, Fields, More: IBson;
  Values: TData;
  Modify: PMongoModifyOptions;
  Space: TBsonSpace;
  Error: TBsonError;
  Done: Boolean;
begin
  Values := FOptions.Copy;
  Link := TLink.Create(FName);
  try
    Selector := TBson.Create(Filter);
    Sort := TBson.Create(FSort);
    Modify := mongoc_find_and_modify_opts_new();
    try
      mongoc_find_and_modify_opts_set_flags(Modify, Flags);
      mongoc_find_and_modify_opts_set_sort(Modify, Sort.Handle);
      if Flags and MONGOC_FIND_AND_MODIFY_REMOVE = 0 then
      begin
        Update := TBson.Create(Operators(Changes));
        mongoc_find_and_modify_opts_set_update(Modify, Update.Handle);
      end;
      if Values.Has('projection') then
      begin
        Fields := TBson.Create(Values['projection']);
        mongoc_find_and_modify_opts_set_fields(Modify, Fields.Handle);
        Values.Remove('projection');
      end;
      if Values.Count > 0 then
      begin
        More := TBson.Create(Values);
        mongoc_find_and_modify_opts_append(Modify, More.Handle);
      end;
      Done := mongoc_collection_find_and_modify_with_opts(Link.FCollection, Selector.Handle, Modify,
        Space.Handle, Error);
      try
        if not Done then
          Fail(Error);
        Result := ReadBson(Space.Handle)['value'];
      finally
        bson_destroy(Space.Handle);
      end;
    finally
      mongoc_find_and_modify_opts_destroy(Modify);
    end;
  finally
    Link.Free;
  end;
end;

function TMongoQuery.FindAndUpdate(const Changes: TData; After, Upsert: Boolean): TData;
var
  Flags: LongInt;
begin
  if Changes.Count = 0 then
    raise EMongo.Create('There are no changes.');
  Flags := 0;
  if After then
    Flags := MONGOC_FIND_AND_MODIFY_RETURN_NEW;
  if Upsert then
    Flags := Flags or MONGOC_FIND_AND_MODIFY_UPSERT;
  Result := FindAndModify(Changes, Flags);
end;

function TMongoQuery.FindAndDelete: TData;
begin
  Result := FindAndModify(TData.Null, MONGOC_FIND_AND_MODIFY_REMOVE);
end;

function TMongoQuery.Remove(One: Boolean): Int64;
var
  Link: TLink;
  Selector, More: IBson;
  Write: TMongoDelete;
  Space: TBsonSpace;
  Error: TBsonError;
  Done: Boolean;
begin
  Link := TLink.Create(FName);
  try
    Selector := TBson.Create(Filter);
    More := TBson.Create(FOptions);
    if One then
      Write := mongoc_collection_delete_one
    else
      Write := mongoc_collection_delete_many;
    Done := Write(Link.FCollection, Selector.Handle, More.Handle, Space.Handle, Error);
    try
      if not Done then
        Fail(Error);
      Result := ReadBson(Space.Handle)['deletedCount'].AsInteger;
    finally
      bson_destroy(Space.Handle);
    end;
  finally
    Link.Free;
  end;
end;

function TMongoQuery.Delete: Int64;
begin
  Result := Remove(False);
end;

function TMongoQuery.DeleteOne: Int64;
begin
  Result := Remove(True);
end;

procedure TMongoQuery.CreateIndex(const Keys: TData);
begin
  CreateIndex(Keys, TData.Map);
end;

procedure TMongoQuery.CreateIndex(const Keys, IndexOptions: TData);
var
  Link: TLink;
  Columns, More: IBson;
  Index: PMongoIndex;
  Error: TBsonError;
begin
  Link := TLink.Create(FName);
  try
    Columns := TBson.Create(Keys);
    More := TBson.Create(IndexOptions);
    Index := mongoc_index_model_new(Columns.Handle, More.Handle);
    try
      if not mongoc_collection_create_indexes_with_opts(Link.FCollection, @Index, 1, nil, nil,
        Error) then
        Fail(Error);
    finally
      mongoc_index_model_destroy(Index);
    end;
  finally
    Link.Free;
  end;
end;

procedure TMongoQuery.DropIndex(const Name: string);
begin
  Mongo.Command(Pairs(['dropIndexes', FName, 'index', Name]));
end;

function TMongoQuery.Indexes: TData;
begin
  Result := TData.List;
  if Mongo.HasCollection(FName) then
    { A collection has at most 64, so the first answer has all of them. }
    Result := Mongo.Command(Pairs(['listIndexes', FName, 'cursor', Pairs(['batchSize', 100])]))
      .Get('cursor.firstBatch');
end;

procedure TMongoQuery.Drop;
begin
  if Mongo.HasCollection(FName) then
    Mongo.Command(Pairs(['drop', FName]));
end;

{ Mongo }

class function Mongo.Collection(const Name: string): IMongoQuery;
begin
  Result := TMongoQuery.Create(Name);
end;

class function Mongo.Command(const Document: TData): TData;
var
  Link: TLink;
  Command: IBson;
  Space: TBsonSpace;
  Error: TBsonError;
  Done: Boolean;
begin
  Link := TLink.Create('');
  try
    Command := TBson.Create(Document);
    Done := mongoc_client_command_simple(Link.FClient, PAnsiChar(Database), Command.Handle, nil,
      Space.Handle, Error);
    try
      if not Done then
        Fail(Error);
      Result := ReadBson(Space.Handle);
    finally
      bson_destroy(Space.Handle);
    end;
  finally
    Link.Free;
  end;
end;

function CollectionNames(const Filter: TData): TData;
var
  Found, Batch: TData;
  I: Integer;
begin
  Result := TData.List;
  Found := Mongo.Command(Pairs(['listCollections', 1, 'filter', Filter, 'nameOnly', True,
    'cursor', Pairs(['batchSize', 10000])]))['cursor'];
  if Found['id'].AsInteger <> 0 then
    raise EMongo.Create('The database has too many collections.');
  Batch := Found['firstBatch'];
  for I := 0 to Batch.Count - 1 do
    Result.Add(Batch.At(I)['name']);
end;

class function Mongo.Collections: TData;
begin
  Result := CollectionNames(TData.Map);
end;

class function Mongo.HasCollection(const Name: string): Boolean;
begin
  Result := CollectionNames(Pairs(['name', Name])).Count > 0;
end;

class function Mongo.Database: string;
begin
  Result := DatabaseOf(NeedPool);
end;

initialization
  InitCriticalSection(Lock);
  SetLength(IdSeed, 5);
  Paravel.Platform.RandomBytes(IdSeed[1], 5);
  Paravel.Platform.RandomBytes(IdCount, SizeOf(IdCount));

{ The section is not freed, because a thread may still use it. }
end.
