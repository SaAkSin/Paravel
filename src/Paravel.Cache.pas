{ Values that are kept for some time, so that they need not be calculated again.

    function CountOrders(const Key: string): TData;
    begin
      Result := TOrder.Count;
    end;

    Total := Cache.Remember('orders.count', 60, CountOrders).AsInteger;

  CACHE_STORE in .env says where they are:

    file       storage/cache. This is the default.
    memory     in the program. The fastest one, but other programs do not see it, and it is
               empty after each start.
    database   the table cache. Cache.CreateTables in a migration makes them.
               For several servers with one database.

  A value becomes JSON. Lists, maps, numbers and texts come back as they were, a date as a
  text, and a model as a map. }
unit Paravel.Cache;

{$mode delphi}{$H+}

interface

uses
  SysUtils, Paravel.Support;

type
  { Finds the value that is not in the cache }
  TCacheSource = function(const Key: string): TData;
  TCacheMethod = function(const Key: string): TData of object;

  { The place for the values. The texts are JSON, and Expires is a time in seconds since
    1970, or zero for always. What is over is never returned. }
  TCacheStore = class
  public
    function Read(const Key: string; out Text: string; out Expires: Int64): Boolean; virtual;
      abstract;
    procedure Write(const Key, Text: string; Expires: Int64); virtual; abstract;
    { Only when there is no such key. Nobody else can do it at the same time. }
    function Add(const Key, Text: string; Expires: Int64): Boolean; virtual; abstract;
    { Only when the value is still Old }
    function Swap(const Key, Old, Text: string; Expires: Int64): Boolean; virtual; abstract;
    function Delete(const Key: string): Boolean; virtual; abstract;
    { Only when the value is still Text }
    function DeleteIf(const Key, Text: string): Boolean; virtual; abstract;
    procedure Clear; virtual; abstract;
    { Takes away what is over }
    procedure Prune; virtual;
  end;

  { Something that only one can do at a time, on all servers with the same store. It is
    released at the end of the scope as well.

      Lock := Cache.Lock('import', 120);
      if Lock.Get then
        ... }
  ICacheLock = interface
    { False when somebody else has it }
    function Get: Boolean;
    { Waits for it. Raises ELockTimeout after so many seconds. }
    procedure Block(Seconds: Integer);
    { Whether it was still ours }
    function Release: Boolean;
    { Takes it away from whoever has it }
    procedure ForceRelease;
    { Goes on after the end of the scope, until its seconds are over. Release needs the owner:
      Cache.RestoreLock(Name, Owner). }
    function Keep: string;
  end;

  ELockTimeout = class(EParavel);

  { All times are in seconds. }
  Cache = class
  public
    class function Get(const Key: string): TData; overload; static;
    class function Get(const Key: string; const Default: TData): TData; overload; static;
    class function Has(const Key: string): Boolean; static;
    { Without Seconds, it stays until somebody forgets it. }
    class procedure Put(const Key: string; const Value: TData; Seconds: Int64 = 0); static;
    { Only when there is no such value yet. Returns whether it was written. }
    class function Add(const Key: string; const Value: TData; Seconds: Int64 = 0): Boolean; static;
    { The value, or what Source finds. NULL is not kept. }
    class function Remember(const Key: string; Seconds: Int64; Source: TCacheSource): TData;
      overload; static;
    class function Remember(const Key: string; Seconds: Int64; Source: TCacheMethod): TData;
      overload; static;
    class function RememberForever(const Key: string; Source: TCacheSource): TData; overload; static;
    class function RememberForever(const Key: string; Source: TCacheMethod): TData; overload; static;
    { The value, which is forgotten }
    class function Pull(const Key: string): TData; static;
    class function Forget(const Key: string): Boolean; static;
    { Forgets everything, also locks }
    class procedure Flush; static;
    { More time for a value, without reading or writing it. False when it is gone. }
    class function Touch(const Key: string; Seconds: Int64): Boolean; static;
    { Returns the new number. A key that does not exist begins with zero. }
    class function Increment(const Key: string; Amount: Int64 = 1): Int64; static;
    class function Decrement(const Key: string; Amount: Int64 = 1): Int64; static;
    { After Seconds, somebody else can have it, in case this program ended without Release. }
    class function Lock(const Name: string; Seconds: Int64): ICacheLock; static;
    class function RestoreLock(const Name, Owner: string): ICacheLock; static;
    { Uses another store until UseStore(''), for this thread }
    class procedure UseStore(const Name: string); static;
    class function Store: TCacheStore; static;
    class procedure CreateTables; static;
    class procedure DropTables; static;
    { Takes away what is over. The command cache:prune does it. }
    class procedure Prune; static;
  end;

{ Another place for the values, with a name for CACHE_STORE. The store lives as long as the
  program, and is used by all threads. }
procedure RegisterCacheStore(const Name: string; Store: TCacheStore);

implementation

uses
  {$ifdef UNIX}BaseUnix, Unix,{$endif} Classes, DateUtils, Math, Paravel.Crypto, Paravel.Database,
  Paravel.RateLimiter, Paravel.Application;

type
  TMemoryItem = class
    Text: string;
    Expires: Int64;
  end;

  TMemoryStore = class(TCacheStore)
  private
    FItems: TStringList;
    FLock: TRTLCriticalSection;
    { nil when it is over. The lock is held. }
    function Find(const Key: string): TMemoryItem;
    procedure Keep(const Key, Text: string; Expires: Int64);
    procedure Remove(const Key: string);
  public
    constructor Create;
    destructor Destroy; override;
    function Read(const Key: string; out Text: string; out Expires: Int64): Boolean; override;
    procedure Write(const Key, Text: string; Expires: Int64); override;
    function Add(const Key, Text: string; Expires: Int64): Boolean; override;
    function Swap(const Key, Old, Text: string; Expires: Int64): Boolean; override;
    function Delete(const Key: string): Boolean; override;
    function DeleteIf(const Key, Text: string): Boolean; override;
    procedure Clear; override;
    procedure Prune; override;
  end;

  TFileStore = class(TCacheStore)
  private
    { Only one thread of one program at a time gets past it. }
    function Enter: THandle;
    procedure Leave(Handle: THandle);
    procedure Keep(const Key, Text: string; Expires: Int64);
  public
    function Read(const Key: string; out Text: string; out Expires: Int64): Boolean; override;
    procedure Write(const Key, Text: string; Expires: Int64); override;
    function Add(const Key, Text: string; Expires: Int64): Boolean; override;
    function Swap(const Key, Old, Text: string; Expires: Int64): Boolean; override;
    function Delete(const Key: string): Boolean; override;
    function DeleteIf(const Key, Text: string): Boolean; override;
    procedure Clear; override;
    procedure Prune; override;
  end;

  TDatabaseStore = class(TCacheStore)
  public
    function Read(const Key: string; out Text: string; out Expires: Int64): Boolean; override;
    procedure Write(const Key, Text: string; Expires: Int64); override;
    function Add(const Key, Text: string; Expires: Int64): Boolean; override;
    function Swap(const Key, Old, Text: string; Expires: Int64): Boolean; override;
    function Delete(const Key: string): Boolean; override;
    function DeleteIf(const Key, Text: string): Boolean; override;
    procedure Clear; override;
    procedure Prune; override;
  end;

  TCacheLock = class(TInterfacedObject, ICacheLock)
  private
    FStore: TCacheStore;
    FKey, FOwner: string;
    FSeconds: Int64;
    FHeld: Boolean;
  public
    constructor Create(AStore: TCacheStore; const Name, Owner: string; Seconds: Int64);
    destructor Destroy; override;
    function Get: Boolean;
    procedure Block(Seconds: Integer);
    function Release: Boolean;
    procedure ForceRelease;
    function Keep: string;
  end;

var
  Stores: TStringList;

threadvar
  ChosenStore: TCacheStore;

function UnixNow: Int64;
begin
  Result := DateTimeToUnix(Now, False);
end;

function IsOver(Expires: Int64): Boolean;
begin
  Result := (Expires > 0) and (Expires <= UnixNow);
end;

procedure TCacheStore.Prune;
begin
end;

{ TMemoryStore }

constructor TMemoryStore.Create;
begin
  inherited Create;
  FItems := TStringList.Create;
  FItems.CaseSensitive := True;
  FItems.UseLocale := False;
  FItems.Sorted := True;
  FItems.OwnsObjects := True;
  InitCriticalSection(FLock);
end;

destructor TMemoryStore.Destroy;
begin
  DoneCriticalSection(FLock);
  FItems.Free;
  inherited Destroy;
end;

function TMemoryStore.Find(const Key: string): TMemoryItem;
var
  I: Integer;
begin
  Result := nil;
  I := FItems.IndexOf(Key);
  if I < 0 then Exit;
  Result := TMemoryItem(FItems.Objects[I]);
  if IsOver(Result.Expires) then
  begin
    FItems.Delete(I);
    Result := nil;
  end;
end;

procedure TMemoryStore.Keep(const Key, Text: string; Expires: Int64);
var
  Item: TMemoryItem;
begin
  Item := Find(Key);
  if Item = nil then
  begin
    Item := TMemoryItem.Create;
    FItems.AddObject(Key, Item);
  end;
  Item.Text := Text;
  { The counter of the string belongs to this thread and the next one. }
  UniqueString(Item.Text);
  Item.Expires := Expires;
end;

procedure TMemoryStore.Remove(const Key: string);
begin
  FItems.Delete(FItems.IndexOf(Key));
end;

function TMemoryStore.Read(const Key: string; out Text: string; out Expires: Int64): Boolean;
var
  Item: TMemoryItem;
begin
  EnterCriticalSection(FLock);
  try
    Item := Find(Key);
    Result := Item <> nil;
    if Result then
    begin
      Text := Item.Text;
      Expires := Item.Expires;
    end;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

procedure TMemoryStore.Write(const Key, Text: string; Expires: Int64);
begin
  EnterCriticalSection(FLock);
  try
    Keep(Key, Text, Expires);
  finally
    LeaveCriticalSection(FLock);
  end;
end;

function TMemoryStore.Add(const Key, Text: string; Expires: Int64): Boolean;
begin
  EnterCriticalSection(FLock);
  try
    Result := Find(Key) = nil;
    if Result then
      Keep(Key, Text, Expires);
  finally
    LeaveCriticalSection(FLock);
  end;
end;

function TMemoryStore.Swap(const Key, Old, Text: string; Expires: Int64): Boolean;
var
  Item: TMemoryItem;
begin
  EnterCriticalSection(FLock);
  try
    Item := Find(Key);
    Result := (Item <> nil) and (Item.Text = Old);
    if Result then
      Keep(Key, Text, Expires);
  finally
    LeaveCriticalSection(FLock);
  end;
end;

function TMemoryStore.Delete(const Key: string): Boolean;
begin
  EnterCriticalSection(FLock);
  try
    Result := Find(Key) <> nil;
    if Result then
      Remove(Key);
  finally
    LeaveCriticalSection(FLock);
  end;
end;

function TMemoryStore.DeleteIf(const Key, Text: string): Boolean;
var
  Item: TMemoryItem;
begin
  EnterCriticalSection(FLock);
  try
    Item := Find(Key);
    Result := (Item <> nil) and (Item.Text = Text);
    if Result then
      Remove(Key);
  finally
    LeaveCriticalSection(FLock);
  end;
end;

procedure TMemoryStore.Clear;
begin
  EnterCriticalSection(FLock);
  try
    FItems.Clear;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

procedure TMemoryStore.Prune;
var
  I: Integer;
begin
  EnterCriticalSection(FLock);
  try
    for I := FItems.Count - 1 downto 0 do
      if IsOver(TMemoryItem(FItems.Objects[I]).Expires) then
        FItems.Delete(I);
  finally
    LeaveCriticalSection(FLock);
  end;
end;

{ TFileStore. A file has the time, the key and the value, each in a line of its own. }

function CacheDirectory: string;
begin
  Result := Env('CACHE_PATH');
  if Result = '' then
    Result := BasePath('storage/cache');
  Result := IncludeTrailingPathDelimiter(Result);
end;

function CacheFile(const Key: string): string;
begin
  { A key can have any characters, and a name of a file cannot. }
  Result := CacheDirectory + Copy(ToHex(Sha256(Key)), 1, 40) + '.cache';
end;

function TFileStore.Enter: THandle;
var
  Name: string;
begin
  ForceDirectories(CacheDirectory);
  Name := CacheDirectory + 'lock';
  {$ifdef UNIX}
  Result := fpOpen(PChar(Name), O_RDWR or O_CREAT, &600);
  if Integer(Result) < 0 then
    raise EParavel.CreateFmt('%s cannot be written.', [Name]);
  { Each opening counts for itself, so threads wait for each other as well. }
  while (fpFlock(Result, LOCK_EX) <> 0) and (fpGetErrno = ESysEINTR) do ;
  {$else}
  repeat
    Result := FileCreate(Name, fmShareExclusive);
    if Result = THandle(-1) then
      Sleep(1);
  until Result <> THandle(-1);
  {$endif}
end;

procedure TFileStore.Leave(Handle: THandle);
begin
  FileClose(Handle);
end;

procedure TFileStore.Keep(const Key, Text: string; Expires: Int64);
var
  Name: string;
begin
  { Nobody may read half of a file. }
  Name := CacheFile(Key);
  WriteFileText(Name + '.new', IntToStr(Expires) + #10 + StringReplace(Key, #10, ' ', [rfReplaceAll]) +
    #10 + Text);
  {$ifndef UNIX}
  DeleteFile(Name);
  {$endif}
  RenameFile(Name + '.new', Name);
end;

function TFileStore.Read(const Key: string; out Text: string; out Expires: Int64): Boolean;
var
  At: Integer;
begin
  Result := False;
  if not FileExists(CacheFile(Key)) then Exit;
  try
    Text := ReadFileText(CacheFile(Key));
  except
    { It was deleted just now. }
    on E: Exception do Exit;
  end;
  At := Pos(#10, Text);
  if not TryStrToInt64(Copy(Text, 1, At - 1), Expires) or IsOver(Expires) then Exit;
  System.Delete(Text, 1, At);
  System.Delete(Text, 1, Pos(#10, Text));
  Result := True;
end;

procedure TFileStore.Write(const Key, Text: string; Expires: Int64);
var
  Handle: THandle;
begin
  Handle := Enter;
  try
    Keep(Key, Text, Expires);
  finally
    Leave(Handle);
  end;
end;

function TFileStore.Add(const Key, Text: string; Expires: Int64): Boolean;
var
  Handle: THandle;
  OldText: string;
  OldExpires: Int64;
begin
  Handle := Enter;
  try
    Result := not Read(Key, OldText, OldExpires);
    if Result then
      Keep(Key, Text, Expires);
  finally
    Leave(Handle);
  end;
end;

function TFileStore.Swap(const Key, Old, Text: string; Expires: Int64): Boolean;
var
  Handle: THandle;
  OldText: string;
  OldExpires: Int64;
begin
  Handle := Enter;
  try
    Result := Read(Key, OldText, OldExpires) and (OldText = Old);
    if Result then
      Keep(Key, Text, Expires);
  finally
    Leave(Handle);
  end;
end;

function TFileStore.Delete(const Key: string): Boolean;
begin
  Result := DeleteFile(CacheFile(Key));
end;

function TFileStore.DeleteIf(const Key, Text: string): Boolean;
var
  Handle: THandle;
  OldText: string;
  OldExpires: Int64;
begin
  Handle := Enter;
  try
    Result := Read(Key, OldText, OldExpires) and (OldText = Text) and Delete(Key);
  finally
    Leave(Handle);
  end;
end;

procedure TFileStore.Clear;
var
  Search: TSearchRec;
begin
  if FindFirst(CacheDirectory + '*.cache', 0, Search) = 0 then
    repeat
      DeleteFile(CacheDirectory + Search.Name);
    until FindNext(Search) <> 0;
  FindClose(Search);
end;

procedure TFileStore.Prune;
var
  Search: TSearchRec;
  Text: string;
  Expires: Int64;
  Handle: THandle;
begin
  Handle := Enter;
  try
    if FindFirst(CacheDirectory + '*.cache', 0, Search) = 0 then
      repeat
        Text := ReadFileText(CacheDirectory + Search.Name);
        if TryStrToInt64(Copy(Text, 1, Pos(#10, Text) - 1), Expires) and IsOver(Expires) then
          DeleteFile(CacheDirectory + Search.Name);
      until FindNext(Search) <> 0;
    FindClose(Search);
  finally
    Leave(Handle);
  end;
end;

{ TDatabaseStore. The tables are those of Laravel, but the values are JSON. }

const
  StillGood = '(`expiration` = 0 or `expiration` > ?)';

function TDatabaseStore.Read(const Key: string; out Text: string; out Expires: Int64): Boolean;
var
  Rows: TDataArray;
begin
  Rows := DB.Select('select `value`, `expiration` from `cache` where `key` = ? and ' + StillGood,
    [Key, UnixNow]);
  Result := Rows <> nil;
  if not Result then Exit;
  Text := Rows[0]['value'].AsString;
  Expires := Rows[0]['expiration'].AsInteger;
end;

procedure TDatabaseStore.Write(const Key, Text: string; Expires: Int64);
begin
  if DB.Statement('update `cache` set `value` = ?, `expiration` = ? where `key` = ?',
    [Text, Expires, Key]) > 0 then Exit;
  if Add(Key, Text, Expires) then Exit;
  { Somebody else was faster, or the row has these values already. }
  DB.Statement('update `cache` set `value` = ?, `expiration` = ? where `key` = ?',
    [Text, Expires, Key]);
end;

function TDatabaseStore.Add(const Key, Text: string; Expires: Int64): Boolean;
var
  Transaction: ITransaction;
begin
  Result := DB.Statement('update `cache` set `value` = ?, `expiration` = ? where `key` = ? and ' +
    'not ' + StillGood, [Text, Expires, Key, UnixNow]) > 0;
  if Result then Exit;
  if DB.Select('select 1 from `cache` where `key` = ?', [Key]) <> nil then Exit;
  try
    { An error must not spoil a transaction around it. }
    if DB.Connection.Level > 0 then
      Transaction := DB.Transaction;
    DB.Statement('insert into `cache` (`key`, `value`, `expiration`) values (?, ?, ?)',
      [Key, Text, Expires]);
    if Transaction <> nil then
      Transaction.Commit;
    Result := True;
  except
    on E: EDatabase do
      if not E.IsDuplicate then
        raise;
  end;
end;

function TDatabaseStore.Swap(const Key, Old, Text: string; Expires: Int64): Boolean;
begin
  Result := DB.Statement('update `cache` set `value` = ?, `expiration` = ? where `key` = ? and ' +
    '`value` = ? and ' + StillGood, [Text, Expires, Key, Old, UnixNow]) > 0;
end;

function TDatabaseStore.Delete(const Key: string): Boolean;
begin
  Result := DB.Statement('delete from `cache` where `key` = ?', [Key]) > 0;
end;

function TDatabaseStore.DeleteIf(const Key, Text: string): Boolean;
begin
  Result := DB.Statement('delete from `cache` where `key` = ? and `value` = ?', [Key, Text]) > 0;
end;

procedure TDatabaseStore.Clear;
begin
  DB.Statement('delete from `cache`');
end;

procedure TDatabaseStore.Prune;
begin
  DB.Statement('delete from `cache` where not ' + StillGood, [UnixNow]);
end;

{ TCacheLock }

constructor TCacheLock.Create(AStore: TCacheStore; const Name, Owner: string; Seconds: Int64);
begin
  inherited Create;
  FStore := AStore;
  FKey := 'lock:' + Name;
  FOwner := Owner;
  FSeconds := Seconds;
end;

destructor TCacheLock.Destroy;
begin
  if FHeld then
    try
      Release;
    except
      { It ends by itself. }
    end;
  inherited Destroy;
end;

function TCacheLock.Get: Boolean;
begin
  if FHeld then Exit(True);
  if FSeconds > 0 then
    Result := FStore.Add(FKey, ToJson(FOwner), UnixNow + FSeconds)
  else
    Result := FStore.Add(FKey, ToJson(FOwner), 0);
  FHeld := Result;
end;

procedure TCacheLock.Block(Seconds: Integer);
var
  Limit: QWord;
begin
  Limit := GetTickCount64 + QWord(Seconds) * 1000;
  while not Get do
  begin
    if GetTickCount64 >= Limit then
      raise ELockTimeout.CreateFmt('The lock %s is still taken after %d seconds.',
        [Copy(FKey, 6, MaxInt), Seconds]);
    Sleep(50);
  end;
end;

function TCacheLock.Release: Boolean;
begin
  FHeld := False;
  Result := FStore.DeleteIf(FKey, ToJson(FOwner));
end;

procedure TCacheLock.ForceRelease;
begin
  FHeld := False;
  FStore.Delete(FKey);
end;

function TCacheLock.Keep: string;
begin
  FHeld := False;
  Result := FOwner;
end;

{ Cache }

procedure RegisterCacheStore(const Name: string; Store: TCacheStore);
begin
  Stores.AddObject(Name, Store);
end;

function FindStore(const Name: string): TCacheStore;
var
  I: Integer;
begin
  I := Stores.IndexOf(Name);
  if I < 0 then
    raise EParavel.CreateFmt('There is no cache store "%s". There are: %s', [Name,
      StringReplace(Stores.CommaText, ',', ', ', [rfReplaceAll])]);
  Result := TCacheStore(Stores.Objects[I]);
end;

class function Cache.Store: TCacheStore;
begin
  Result := ChosenStore;
  if Result = nil then
    Result := FindStore(Env('CACHE_STORE', 'file'));
end;

class procedure Cache.UseStore(const Name: string);
begin
  ChosenStore := nil;
  if Name <> '' then
    ChosenStore := FindStore(Name);
end;

function EndOf(Seconds: Int64): Int64;
begin
  Result := 0;
  if Seconds <> 0 then
    Result := UnixNow + Seconds;
end;

class function Cache.Get(const Key: string; const Default: TData): TData;
var
  Text: string;
  Expires: Int64;
begin
  Result := Default;
  if Store.Read(Key, Text, Expires) then
    Result := ParseJson(Text);
end;

class function Cache.Get(const Key: string): TData;
begin
  Result := Get(Key, TData.Null);
end;

class function Cache.Has(const Key: string): Boolean;
begin
  Result := not Get(Key).IsNull;
end;

class procedure Cache.Put(const Key: string; const Value: TData; Seconds: Int64);
begin
  Store.Write(Key, ToJson(Value), EndOf(Seconds));
end;

class function Cache.Add(const Key: string; const Value: TData; Seconds: Int64): Boolean;
begin
  Result := Store.Add(Key, ToJson(Value), EndOf(Seconds));
end;

class function Cache.Remember(const Key: string; Seconds: Int64; Source: TCacheSource): TData;
begin
  Result := Get(Key);
  if not Result.IsNull then Exit;
  Result := Source(Key);
  if not Result.IsNull then
    Put(Key, Result, Seconds);
end;

class function Cache.Remember(const Key: string; Seconds: Int64; Source: TCacheMethod): TData;
begin
  Result := Get(Key);
  if not Result.IsNull then Exit;
  Result := Source(Key);
  if not Result.IsNull then
    Put(Key, Result, Seconds);
end;

class function Cache.RememberForever(const Key: string; Source: TCacheSource): TData;
begin
  Result := Remember(Key, 0, Source);
end;

class function Cache.RememberForever(const Key: string; Source: TCacheMethod): TData;
begin
  Result := Remember(Key, 0, Source);
end;

class function Cache.Pull(const Key: string): TData;
begin
  Result := Get(Key);
  Forget(Key);
end;

class function Cache.Forget(const Key: string): Boolean;
begin
  Result := Store.Delete(Key);
end;

class procedure Cache.Flush;
begin
  Store.Clear;
end;

class function Cache.Touch(const Key: string; Seconds: Int64): Boolean;
var
  Text: string;
  Expires: Int64;
begin
  repeat
    if not Store.Read(Key, Text, Expires) then Exit(False);
  until Store.Swap(Key, Text, Text, EndOf(Seconds)) or (Expires = EndOf(Seconds));
  Result := True;
end;

class function Cache.Increment(const Key: string; Amount: Int64): Int64;
var
  Text: string;
  Expires: Int64;
begin
  { Again when somebody else has changed it in the meantime }
  repeat
    if Store.Read(Key, Text, Expires) then
    begin
      Result := ParseJson(Text).AsInteger + Amount;
      if Amount = 0 then Exit;
      if Store.Swap(Key, Text, IntToStr(Result), Expires) then Exit;
    end
    else
    begin
      Result := Amount;
      if Store.Add(Key, IntToStr(Amount), 0) then Exit;
    end;
  until False;
end;

class function Cache.Decrement(const Key: string; Amount: Int64): Int64;
begin
  Result := Increment(Key, -Amount);
end;

class function Cache.Lock(const Name: string; Seconds: Int64): ICacheLock;
begin
  Result := TCacheLock.Create(Store, Name, RandomToken(16), Seconds);
end;

class function Cache.RestoreLock(const Name, Owner: string): ICacheLock;
begin
  Result := TCacheLock.Create(Store, Name, Owner, 0);
end;

{ For Paravel.RateLimiter }

{ MySQL takes a and A for the same key, and a key can be long. The hash is always exact. }
function ExactKey(const Key: string): string;
begin
  Result := 'throttle:' + ToHex(Sha256(Key));
end;

function CountShared(const Store, Name: string; Amount, Seconds: Integer; out Left: Integer): Integer;
var
  Place: TCacheStore;
  Text, Key: string;
  Expires: Int64;
  I: Integer;
begin
  Place := FindStore(Store);
  Key := ExactKey(Name);
  Result := 0;
  { Again when another server has counted in the meantime. In a transaction, the database may
    show the old number for ever, so there is an end to it. }
  for I := 1 to 100 do
    if Place.Read(Key, Text, Expires) then
    begin
      Result := StrToIntDef(Text, 0) + Amount;
      Left := Max(Expires - UnixNow, 1);
      if (Amount = 0) or Place.Swap(Key, Text, IntToStr(Result), Expires) then Exit;
    end
    else
    begin
      Result := Amount;
      Left := 0;
      if Amount = 0 then Exit;
      Left := Max(Seconds, 1);
      if Place.Add(Key, IntToStr(Amount), UnixNow + Left) then Exit;
    end;
end;

procedure ClearShared(const Store, Key: string);
begin
  FindStore(Store).Delete(ExactKey(Key));
end;

class procedure Cache.CreateTables;
begin
  with Schema.CreateTable('cache') do
  begin
    Str('key').Primary;
    LongText('value');
    BigInt('expiration').Index;
  end;
end;

class procedure Cache.DropTables;
begin
  Schema.DropIfExists('cache');
end;

class procedure Cache.Prune;
begin
  Store.Prune;
end;

procedure ClearCache(const Args: TStringArray);
begin
  Cache.Flush;
  Say('The cache is empty.');
end;

procedure PruneCache(const Args: TStringArray);
begin
  Cache.Prune;
  Say('What was over is gone.');
end;

initialization
  SharedCount := CountShared;
  SharedClear := ClearShared;
  RegisterCommand('cache:clear', 'Forget everything in the cache', ClearCache);
  RegisterCommand('cache:prune', 'Delete what is over in the cache', PruneCache);
  Stores := TStringList.Create;
  Stores.OwnsObjects := True;
  RegisterCacheStore('file', TFileStore.Create);
  RegisterCacheStore('memory', TMemoryStore.Create);
  RegisterCacheStore('array', TMemoryStore.Create);
  RegisterCacheStore('database', TDatabaseStore.Create);

{ Nothing is freed, because a thread may still use it. }
end.
