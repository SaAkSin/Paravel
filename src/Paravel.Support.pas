{ What all parts of Paravel share: values of any type, the objects that
  live as long as a request, text helpers, JSON and the .env file. }
unit Paravel.Support;

{$mode delphi}{$H+}

interface

uses
  {$ifdef UNIX}cwstring, {$endif}SysUtils, Classes;

type
  EParavel = class(Exception);

  TDataKind = (dkNull, dkBoolean, dkInteger, dkFloat, dkDateTime, dkString,
    { A text that is already HTML, so that views do not escape it }
    dkHtml,
    dkList, dkMap, dkObject);

  TDataObject = class;
  IDataItems = interface;
  TData = record
  private
    FKind: TDataKind;
    FNumber: Int64;
    FFloat: Double;
    FText: string;
    FItems: IDataItems;
    FObject: TDataObject;
    function GetCount: Integer;
    function GetItem(const Key: string): TData;
    procedure SetItem(const Key: string; const Value: TData);
  public
    class operator Implicit(const Value: string): TData;
    class operator Implicit(Value: Int64): TData;
    class operator Implicit(Value: Boolean): TData;
    class operator Implicit(Value: Double): TData;
    class operator Implicit(Value: TDateTime): TData;
    class operator Implicit(Value: TDataObject): TData;
    class function Null: TData; static;
    class function Html(const Value: string): TData; static;
    { Empty ones, for Add and for Items }
    class function List: TData; static;
    class function Map: TData; static;
    function AsBoolean: Boolean;
    function AsDateTime: TDateTime;
    function AsFloat: Double;
    function AsInteger: Int64;
    function AsObject: TDataObject;
    { As it is written into a page. Lists and maps are JSON. }
    function AsString: string;
    function IsNull: Boolean;
    function IsNumber: Boolean;
    { A number, or a text that is one }
    function IsNumeric: Boolean;
    { Also true for the maps and lists that objects stand for }
    function IsIterable: Boolean;
    { For lists and maps. A list has the numbers from 0 as its keys. }
    function At(Index: Integer): TData;
    function KeyAt(Index: Integer): string;
    procedure Add(const Value: TData); overload;
    procedure Add(const Key: string; const Value: TData); overload;
    procedure Remove(const Key: string);
    function Has(const Key: string): Boolean;
    { Like Items, but follows dots into other maps: "user.name" }
    function Get(const Path: string): TData;
    { A list or map with the same values, which can be changed by itself }
    function Copy: TData;
    { Compares as the == of PHP: '5' equals 5. }
    function Equals(const Other: TData): Boolean;
    { Less than zero when it comes before Other }
    function CompareTo(const Other: TData): Integer;
    property Kind: TDataKind read FKind;
    property Count: Integer read GetCount;
    { NULL for a key that does not exist }
    property Items[const Key: string]: TData read GetItem write SetItem; default;
  end;
  TDataArray = array of TData;
  PDataArray = ^TDataArray;

  IDataItems = interface
    function Count: Integer;
    function KeyAt(Index: Integer): string;
    function ValueAt(Index: Integer): TData;
    function IndexOf(const Key: string): Integer;
    procedure Add(const Key: string; const Value: TData);
    procedure Replace(Index: Integer; const Value: TData);
    procedure Delete(Index: Integer);
  end;

  TScope = class;

  { An object that views and JSON can look into }
  {$M+}
  TDataObject = class
  private
    FScope: TScope;
    FScopeIndex: Integer;
  public
    { The current scope will free it. Without a scope the caller has to. }
    constructor Create; virtual;
    destructor Destroy; override;
    { $object->name in a view }
    function GetMember(const Name: string; out Value: TData): Boolean; virtual;
    { $object->name(...) in a view }
    function CallMember(const Name: string; const Args: array of TData;
      out Value: TData): Boolean; virtual;
    { What a loop goes through, and what becomes JSON }
    function ToData: TData; virtual;
    { True when a loop can go through it, without the work of ToData }
    function Iterable: Boolean; virtual;
    function DataCount: Integer; virtual;
    function DataAt(Index: Integer): TData; virtual;
    function ToText: string; virtual;
    { Whether ToText is HTML }
    function TextIsHtml: Boolean; virtual;
  end;
  {$M-}
  TDataObjectClass = class of TDataObject;

  { Owns the objects that are made between Create and Free in this thread. Each
    request has one, and so has each command, so nobody has to free a model. }
  TScope = class
  private
    FItems: TFPList;
    FOuter: TScope;
  public
    constructor Create;
    destructor Destroy; override;
    { Keeps an object after the end of this scope. The outer scope gets it. }
    procedure Release(Item: TDataObject);
    class function Current: TScope;
  end;

{ The clock. All units of Paravel ask this one, and a unit of the program does too when
  Paravel.Support comes after SysUtils in its uses clause. So a test can change the time. }
function Now: TDateTime;
function Date: TDateTime;
function Time: TDateTime;
{ Milliseconds, for the time between two moments. In the real clock they never go back. }
function ClockTicks: Int64;
{ For tests: it is this time from now on, and the clock stands still. }
procedure StopClock(At: TDateTime);
{ The real time again }
procedure StartClock;
function ClockStands: Boolean;

{ .env and the environment. The environment comes first. }
procedure LoadEnv(const FileName: string);
function Env(const Name: string; const Default: string = ''): string; overload;
function Env(const Name: string; Default: Boolean): Boolean; overload;
function Env(const Name: string; Default: Integer): Integer; overload;
{ For tests and for programs without a .env file }
procedure SetEnv(const Name, Value: string);

{ The directory with resources, public and storage }
function BasePath(const Name: string = ''): string;
procedure SetBasePath(const Dir: string);

function EscapeHtml(const S: string): string;
function UrlEncode(const S: string): string;
{ A plus becomes a space when Form }
function UrlDecode(const S: string; Form: Boolean = False): string;
{ < > & and ' become \u003c and so on, so that it is safe inside of a page. Without ForPage they
  stay, for a text that somebody reads as it is. }
function JsonText(const S: string; ForPage: Boolean = True): string;
function ToJson(const Value: TData; Pretty: Boolean = False; ForPage: Boolean = True): string;
{ Raises EParavel }
function ParseJson(const Text: string): TData;

function StartsWith(const Prefix, S: string): Boolean;
function EndsWith(const Suffix, S: string): Boolean;
{ 'BlogPost' -> 'blog_post' }
function SnakeCase(const S: string): string;
{ 'blog_post' or 'blog-post' -> 'BlogPost' }
function StudlyCase(const S: string): string;
{ 'category' -> 'categories' }
function Plural(const S: string): string;
{ 'categories' -> 'category' }
function Singular(const S: string): string;
function Slug(const S: string): string;
{ Characters and not bytes }
function CharCount(const S: string): Integer;
function CharCopy(const S: string; Index, Count: Integer): string;
{ Whether every byte belongs to a character }
function IsUtf8(const S: string): Boolean;
{ With * for any text }
function MatchesPattern(const Pattern, S: string): Boolean;
function SplitText(const S: string; Separator: Char): TStringArray;

{ From the generator of the system, in hexadecimal }
function RandomToken(Bytes: Integer): string;
{ Takes the same time for every S, so that an attacker learns nothing }
function SameSecret(const Secret, S: string): Boolean;

{ 2026-01-31 12:34:56 }
function DateTimeText(Value: TDateTime): string;
function TryParseDateTime(const S: string; out Value: TDateTime): Boolean;
{ The format letters of the date function of PHP: Y-m-d H:i }
function FormatDate(const Format: string; Value: TDateTime): string;
{ Sun, 06 Nov 1994 08:49:37 GMT }
function HttpDate(Value: TDateTime): string;
function TryParseHttpDate(const S: string; out Value: TDateTime): Boolean;

function ReadFileText(const FileName: string): string;
procedure WriteFileText(const FileName, Text: string);
{ In bytes. Raises EFOpenError without a file }
function FileLength(const FileName: string): Int64;

var
  { With a point, on every computer }
  PlainFormat: TFormatSettings;

implementation

uses
  DateUtils, StrUtils, Math, Paravel.Platform;

type
  TDataItems = class(TInterfacedObject, IDataItems)
  private
    FCount: Integer;
    { Only maps have keys. }
    FHasKeys: Boolean;
    FKeys: array of string;
    FValues: array of TData;
  public
    constructor Create(HasKeys: Boolean);
    function Count: Integer;
    function KeyAt(Index: Integer): string;
    function ValueAt(Index: Integer): TData;
    function IndexOf(const Key: string): Integer;
    procedure Add(const Key: string; const Value: TData);
    procedure Replace(Index: Integer; const Value: TData);
    procedure Delete(Index: Integer);
  end;

threadvar
  CurrentScope: TScope;

var
  ClockStopped: Boolean = False;
  StoppedAt: TDateTime;
  StoppedTicks: Int64;
  EnvValues: TStringList;
  BaseDir: string;

{ TDataItems }

constructor TDataItems.Create(HasKeys: Boolean);
begin
  inherited Create;
  FHasKeys := HasKeys;
end;

function TDataItems.Count: Integer;
begin
  Result := FCount;
end;

function TDataItems.KeyAt(Index: Integer): string;
begin
  if (Index < 0) or (Index >= FCount) then
    Result := ''
  else if FHasKeys then
    Result := FKeys[Index]
  else
    Result := IntToStr(Index);
end;

function TDataItems.ValueAt(Index: Integer): TData;
begin
  if (Index < 0) or (Index >= FCount) then
    Result := TData.Null
  else
    Result := FValues[Index];
end;

function TDataItems.IndexOf(const Key: string): Integer;
var
  I: Integer;
begin
  if not FHasKeys then
  begin
    if not TryStrToInt(Key, Result) or (Result < 0) or (Result >= FCount) then
      Result := -1;
    Exit;
  end;
  for I := 0 to FCount - 1 do
    if FKeys[I] = Key then
      Exit(I);
  Result := -1;
end;

procedure TDataItems.Add(const Key: string; const Value: TData);
begin
  if FCount = Length(FValues) then
  begin
    SetLength(FValues, FCount * 2 + 4);
    if FHasKeys then
      SetLength(FKeys, Length(FValues));
  end;
  FValues[FCount] := Value;
  if FHasKeys then
    FKeys[FCount] := Key;
  Inc(FCount);
end;

procedure TDataItems.Replace(Index: Integer; const Value: TData);
begin
  FValues[Index] := Value;
end;

procedure TDataItems.Delete(Index: Integer);
var
  I: Integer;
begin
  for I := Index to FCount - 2 do
  begin
    FValues[I] := FValues[I + 1];
    if FHasKeys then
      FKeys[I] := FKeys[I + 1];
  end;
  Dec(FCount);
  FValues[FCount] := TData.Null;
end;

{ TData }

class function TData.Null: TData;
begin
  Result.FKind := dkNull;
  Result.FNumber := 0;
  Result.FFloat := 0;
  Result.FText := '';
  Result.FItems := nil;
  Result.FObject := nil;
end;

class operator TData.Implicit(const Value: string): TData;
begin
  Result := TData.Null;
  Result.FKind := dkString;
  Result.FText := Value;
end;

class operator TData.Implicit(Value: Int64): TData;
begin
  Result := TData.Null;
  Result.FKind := dkInteger;
  Result.FNumber := Value;
end;

class operator TData.Implicit(Value: Boolean): TData;
begin
  Result := TData.Null;
  Result.FKind := dkBoolean;
  Result.FNumber := Ord(Value);
end;

class operator TData.Implicit(Value: Double): TData;
begin
  Result := TData.Null;
  Result.FKind := dkFloat;
  Result.FFloat := Value;
end;

class operator TData.Implicit(Value: TDateTime): TData;
begin
  Result := TData.Null;
  Result.FKind := dkDateTime;
  Result.FFloat := Value;
end;

class operator TData.Implicit(Value: TDataObject): TData;
begin
  Result := TData.Null;
  if Value = nil then Exit;
  Result.FKind := dkObject;
  Result.FObject := Value;
end;

class function TData.Html(const Value: string): TData;
begin
  Result := Value;
  Result.FKind := dkHtml;
end;

class function TData.List: TData;
begin
  Result := TData.Null;
  Result.FKind := dkList;
  Result.FItems := TDataItems.Create(False);
end;

class function TData.Map: TData;
begin
  Result := TData.Null;
  Result.FKind := dkMap;
  Result.FItems := TDataItems.Create(True);
end;

function TData.AsBoolean: Boolean;
begin
  case FKind of
    dkNull: Result := False;
    dkBoolean, dkInteger: Result := FNumber <> 0;
    dkFloat: Result := FFloat <> 0;
    dkString, dkHtml: Result := (FText <> '') and (FText <> '0');
    dkList, dkMap: Result := FItems.Count > 0;
  else
    Result := True;
  end;
end;

function TData.AsDateTime: TDateTime;
begin
  Result := 0;
  case FKind of
    dkDateTime: Result := FFloat;
    dkString: TryParseDateTime(FText, Result);
    { Seconds since 1970, as PHP counts }
    dkInteger: Result := UniversalTimeToLocal(UnixToDateTime(FNumber));
  end;
end;

{ The number at the start of a text, as PHP reads it }
function LeadingNumber(const S: string): Double;
var
  I: Integer;
  Text: string;
begin
  Text := Trim(S);
  I := 1;
  if (Text <> '') and (Text[1] in ['-', '+']) then
    Inc(I);
  while (I <= Length(Text)) and (Text[I] in ['0'..'9', '.']) do
    Inc(I);
  if not TryStrToFloat(System.Copy(Text, 1, I - 1), Result, PlainFormat) then
    Result := 0;
end;

function TData.AsFloat: Double;
begin
  case FKind of
    dkBoolean, dkInteger: Result := FNumber;
    dkFloat: Result := FFloat;
    dkDateTime: Result := DateTimeToUnix(LocalTimeToUniversal(FFloat));
    dkString, dkHtml:
      if not TryStrToFloat(Trim(FText), Result, PlainFormat) then
        Result := LeadingNumber(FText);
  else
    Result := 0;
  end;
end;

function TData.AsInteger: Int64;
var
  Number: Double;
begin
  case FKind of
    dkBoolean, dkInteger: Exit(FNumber);
    dkString, dkHtml:
      if TryStrToInt64(Trim(FText), Result) and (FText[1] <> '$') then Exit;
  end;
  Number := AsFloat;
  if IsNan(Number) or (Abs(Number) > 9.2e18) then
    Result := 0
  else
    Result := Trunc(Number);
end;

function TData.AsObject: TDataObject;
begin
  Result := FObject;
end;

function FloatText(Value: Double): string;
begin
  if IsNan(Value) then
    Result := 'NAN'
  else if IsInfinite(Value) then
    Result := 'INF'
  else
    Result := FloatToStrF(Value, ffGeneral, 15, 0, PlainFormat);
end;

function TData.AsString: string;
begin
  case FKind of
    dkBoolean:
      if FNumber <> 0 then
        Result := '1'
      else
        Result := '';
    dkInteger: Result := IntToStr(FNumber);
    dkFloat: Result := FloatText(FFloat);
    dkDateTime: Result := DateTimeText(FFloat);
    dkString, dkHtml: Result := FText;
    dkList, dkMap: Result := ToJson(Self);
    dkObject: Result := FObject.ToText;
  else
    Result := '';
  end;
end;

function TData.IsNull: Boolean;
begin
  Result := FKind = dkNull;
end;

function TData.IsNumber: Boolean;
begin
  Result := FKind in [dkInteger, dkFloat];
end;

function TData.IsNumeric: Boolean;
var
  Number: Double;
  I: Integer;
begin
  if FKind <> dkString then Exit(IsNumber);
  Result := FText <> '';
  { Words such as INF are no numbers here. }
  for I := 1 to Length(FText) do
    if not (FText[I] in ['0'..'9', '.', '-', '+', 'e', 'E']) then Exit(False);
  Result := Result and TryStrToFloat(FText, Number, PlainFormat);
end;

function TData.IsIterable: Boolean;
begin
  Result := (FKind in [dkList, dkMap]) or (FKind = dkObject) and FObject.Iterable;
end;

function TData.GetCount: Integer;
begin
  case FKind of
    dkList, dkMap: Result := FItems.Count;
    dkObject: Result := FObject.DataCount;
  else
    Result := 0;
  end;
end;

function TData.At(Index: Integer): TData;
begin
  case FKind of
    dkList, dkMap: Result := FItems.ValueAt(Index);
    dkObject: Result := FObject.DataAt(Index);
  else
    Result := TData.Null;
  end;
end;

function TData.KeyAt(Index: Integer): string;
begin
  if FKind in [dkList, dkMap] then
    Result := FItems.KeyAt(Index)
  else
    Result := IntToStr(Index);
end;

function TData.GetItem(const Key: string): TData;
var
  Index: Integer;
begin
  Result := TData.Null;
  case FKind of
    dkList, dkMap:
      begin
        Index := FItems.IndexOf(Key);
        if Index >= 0 then
          Result := FItems.ValueAt(Index);
      end;
    dkObject:
      if FObject.Iterable and TryStrToInt(Key, Index) then
        Result := FObject.DataAt(Index)
      else if not FObject.GetMember(Key, Result) then
        Result := TData.Null;
  end;
end;

procedure TData.SetItem(const Key: string; const Value: TData);
var
  Index: Integer;
begin
  if FKind = dkNull then
    Self := TData.Map;
  if not (FKind in [dkList, dkMap]) then
    raise EParavel.Create('Only a list or a map can have items.');
  Index := FItems.IndexOf(Key);
  if Index >= 0 then
    FItems.Replace(Index, Value)
  else
    Add(Key, Value);
end;

procedure TData.Add(const Value: TData);
begin
  if FKind = dkNull then
    Self := TData.List;
  if FKind = dkMap then
    FItems.Add(IntToStr(FItems.Count), Value)
  else if FKind = dkList then
    FItems.Add('', Value)
  else
    raise EParavel.Create('Only a list or a map can have items.');
end;

procedure TData.Add(const Key: string; const Value: TData);
var
  Old: IDataItems;
  I: Integer;
begin
  if FKind = dkNull then
    Self := TData.Map;
  if FKind = dkList then
  begin
    { It needs keys from now on. }
    Old := FItems;
    Self := TData.Map;
    for I := 0 to Old.Count - 1 do
      FItems.Add(IntToStr(I), Old.ValueAt(I));
  end;
  if FKind <> dkMap then
    raise EParavel.Create('Only a list or a map can have items.');
  FItems.Add(Key, Value);
end;

procedure TData.Remove(const Key: string);
var
  Index: Integer;
begin
  if not (FKind in [dkList, dkMap]) then Exit;
  Index := FItems.IndexOf(Key);
  if Index >= 0 then
    FItems.Delete(Index);
end;

function TData.Has(const Key: string): Boolean;
var
  Value: TData;
begin
  case FKind of
    dkList, dkMap: Result := FItems.IndexOf(Key) >= 0;
    dkObject: Result := FObject.GetMember(Key, Value);
  else
    Result := False;
  end;
end;

function TData.Get(const Path: string): TData;
var
  Part: string;
begin
  Result := Self;
  for Part in SplitText(Path, '.') do
    Result := Result[Part];
end;

function TData.Copy: TData;
var
  I: Integer;
begin
  if FKind = dkList then
    Result := TData.List
  else if FKind = dkMap then
    Result := TData.Map
  else
    Exit(Self);
  for I := 0 to FItems.Count - 1 do
    Result.FItems.Add(FItems.KeyAt(I), FItems.ValueAt(I));
end;

function TData.Equals(const Other: TData): Boolean;
begin
  if (FKind = dkBoolean) or (Other.FKind = dkBoolean) then
    Exit(AsBoolean = Other.AsBoolean);
  if (FKind = dkNull) or (Other.FKind = dkNull) then
    Exit(((FKind = dkNull) or not AsBoolean and (AsString <> '0')) and
      ((Other.FKind = dkNull) or not Other.AsBoolean and (Other.AsString <> '0')));
  if (FKind = dkObject) and (Other.FKind = dkObject) then
    Exit(FObject = Other.FObject);
  Result := CompareTo(Other) = 0;
end;

function TData.CompareTo(const Other: TData): Integer;
begin
  if (FKind = dkInteger) and (Other.FKind = dkInteger) then
    Result := CompareValue(FNumber, Other.FNumber)
  else if (FKind = dkDateTime) and (Other.FKind in [dkDateTime, dkString]) or
    (FKind = dkString) and (Other.FKind = dkDateTime) then
    Result := CompareDateTime(AsDateTime, Other.AsDateTime)
  else if (IsNumeric or (FKind in [dkNull, dkBoolean])) and
    (Other.IsNumeric or (Other.FKind in [dkNull, dkBoolean])) then
    Result := CompareValue(AsFloat, Other.AsFloat)
  else
    Result := CompareStr(AsString, Other.AsString);
end;

{ TDataObject }

constructor TDataObject.Create;
begin
  inherited Create;
  FScope := CurrentScope;
  if FScope <> nil then
    FScopeIndex := FScope.FItems.Add(Self);
end;

destructor TDataObject.Destroy;
begin
  if FScope <> nil then
    FScope.FItems[FScopeIndex] := nil;
  inherited Destroy;
end;

function TDataObject.GetMember(const Name: string; out Value: TData): Boolean;
begin
  Value := TData.Null;
  Result := False;
end;

function TDataObject.CallMember(const Name: string; const Args: array of TData;
  out Value: TData): Boolean;
begin
  { $loop->first() is the same as $loop->first. }
  Value := TData.Null;
  Result := (Length(Args) = 0) and GetMember(Name, Value);
end;

function TDataObject.ToData: TData;
begin
  Result := TData.Map;
end;

function TDataObject.Iterable: Boolean;
begin
  Result := False;
end;

function TDataObject.DataCount: Integer;
begin
  Result := 0;
end;

function TDataObject.DataAt(Index: Integer): TData;
begin
  Result := TData.Null;
end;

function TDataObject.ToText: string;
begin
  Result := ToJson(ToData);
end;

function TDataObject.TextIsHtml: Boolean;
begin
  Result := False;
end;

{ TScope }

constructor TScope.Create;
begin
  inherited Create;
  FItems := TFPList.Create;
  FOuter := CurrentScope;
  CurrentScope := Self;
end;

destructor TScope.Destroy;
var
  I: Integer;
  Item: TDataObject;
begin
  { A destructor may free others, which leave a nil. }
  for I := FItems.Count - 1 downto 0 do
  begin
    Item := TDataObject(FItems[I]);
    Item.Free;
  end;
  CurrentScope := FOuter;
  FItems.Free;
  inherited Destroy;
end;

procedure TScope.Release(Item: TDataObject);
begin
  if (Item = nil) or (Item.FScope <> Self) then Exit;
  FItems[Item.FScopeIndex] := nil;
  Item.FScope := FOuter;
  if FOuter <> nil then
    Item.FScopeIndex := FOuter.FItems.Add(Item);
end;

class function TScope.Current: TScope;
begin
  Result := CurrentScope;
end;

{ Environment }

procedure SetEnv(const Name, Value: string);
var
  Index: Integer;
begin
  Index := EnvValues.IndexOfName(Name);
  if Index >= 0 then
    EnvValues[Index] := Name + '=' + Value
  else
    EnvValues.Add(Name + '=' + Value);
end;

procedure LoadEnv(const FileName: string);
var
  Lines: TStringList;
  Line, Name, Value: string;
  I, At: Integer;
begin
  if not FileExists(FileName) then Exit;
  Lines := TStringList.Create;
  try
    Lines.Text := ReadFileText(FileName);
    for I := 0 to Lines.Count - 1 do
    begin
      Line := Trim(Lines[I]);
      if (Line = '') or (Line[1] = '#') then Continue;
      if StartsWith('export ', Line) then
        Delete(Line, 1, 7);
      At := Pos('=', Line);
      if At = 0 then Continue;
      Name := Trim(Copy(Line, 1, At - 1));
      Value := Trim(Copy(Line, At + 1, MaxInt));
      if (Value <> '') and (Value[1] in ['"', '''']) then
      begin
        At := PosEx(Value[1], Value, 2);
        if At > 0 then
          Value := Copy(Value, 2, At - 2);
      end
      else
      begin
        At := Pos(' #', Value);
        if At > 0 then
          Value := TrimRight(Copy(Value, 1, At - 1));
      end;
      SetEnv(Name, Value);
    end;
  finally
    Lines.Free;
  end;
end;

function Now: TDateTime;
begin
  if ClockStopped then
    Result := StoppedAt
  else
    Result := SysUtils.Now;
end;

function Date: TDateTime;
begin
  Result := Int(Now);
end;

function Time: TDateTime;
begin
  Result := Frac(Now);
end;

function ClockTicks: Int64;
begin
  if ClockStopped then
    Result := StoppedTicks
  else
    Result := GetTickCount64;
end;

procedure StopClock(At: TDateTime);
begin
  StoppedTicks := ClockTicks + Round((At - Now) * MSecsPerDay);
  StoppedAt := At;
  ClockStopped := True;
end;

procedure StartClock;
begin
  ClockStopped := False;
end;

function ClockStands: Boolean;
begin
  Result := ClockStopped;
end;

function Env(const Name, Default: string): string;
var
  Index: Integer;
begin
  Result := EnvironmentValue(Name);
  if Result <> '' then Exit;
  Index := EnvValues.IndexOfName(Name);
  if Index < 0 then Exit(Default);
  Result := EnvValues.ValueFromIndex[Index];
  if SameText(Result, 'null') then
    Result := '';
end;

function Env(const Name: string; Default: Boolean): Boolean;
var
  Text: string;
begin
  Text := LowerCase(Env(Name, ''));
  if Text = '' then
    Result := Default
  else
    Result := (Text = 'true') or (Text = '1') or (Text = 'on') or (Text = 'yes');
end;

function Env(const Name: string; Default: Integer): Integer;
begin
  Result := StrToIntDef(Env(Name, ''), Default);
end;

function BasePath(const Name: string): string;
begin
  if BaseDir = '' then
    BaseDir := IncludeTrailingPathDelimiter(GetCurrentDir);
  Result := BaseDir + Name;
end;

procedure SetBasePath(const Dir: string);
begin
  BaseDir := IncludeTrailingPathDelimiter(ExpandFileName(Dir));
end;

{ Text }

function EscapeHtml(const S: string): string;
var
  I, From: Integer;
  Part: string;
begin
  Result := '';
  From := 1;
  for I := 1 to Length(S) do
  begin
    case S[I] of
      '&': Part := '&amp;';
      '<': Part := '&lt;';
      '>': Part := '&gt;';
      '"': Part := '&quot;';
      '''': Part := '&#039;';
    else
      Continue;
    end;
    Result := Result + Copy(S, From, I - From) + Part;
    From := I + 1;
  end;
  if From = 1 then
    Result := S
  else
    Result := Result + Copy(S, From, MaxInt);
end;

function UrlEncode(const S: string): string;
var
  I: Integer;
begin
  Result := '';
  for I := 1 to Length(S) do
    if S[I] in ['A'..'Z', 'a'..'z', '0'..'9', '-', '_', '.', '~'] then
      Result := Result + S[I]
    else
      Result := Result + '%' + IntToHex(Ord(S[I]), 2);
end;

function UrlDecode(const S: string; Form: Boolean): string;
var
  I, Count, Code: Integer;
begin
  SetLength(Result, Length(S));
  Count := 0;
  I := 1;
  while I <= Length(S) do
  begin
    Inc(Count);
    Result[Count] := S[I];
    if (S[I] = '+') and Form then
      Result[Count] := ' '
    else if (S[I] = '%') and (I + 2 <= Length(S)) and (S[I + 1] in ['0'..'9', 'a'..'f', 'A'..'F']) and
      (S[I + 2] in ['0'..'9', 'a'..'f', 'A'..'F']) then
    begin
      Code := StrToInt('$' + S[I + 1] + S[I + 2]);
      Result[Count] := Chr(Code);
      Inc(I, 2);
    end;
    Inc(I);
  end;
  SetLength(Result, Count);
end;

function JsonText(const S: string; ForPage: Boolean): string;
var
  I, From: Integer;
  Part: string;
begin
  Result := '"';
  From := 1;
  for I := 1 to Length(S) do
  begin
    case S[I] of
      '"': Part := '\"';
      '\': Part := '\\';
      #8: Part := '\b';
      #9: Part := '\t';
      #10: Part := '\n';
      #12: Part := '\f';
      #13: Part := '\r';
      #0..#7, #11, #14..#31, #127:
        Part := '\u' + LowerCase(IntToHex(Ord(S[I]), 4));
      '<', '>', '&', '''':
        if not ForPage then
          Continue
        else
          Part := '\u' + LowerCase(IntToHex(Ord(S[I]), 4));
    else
      Continue;
    end;
    Result := Result + Copy(S, From, I - From) + Part;
    From := I + 1;
  end;
  Result := Result + Copy(S, From, MaxInt) + '"';
end;

{ With the distance to Greenwich, so that JavaScript reads the right time }
function JsonDate(Value: TDateTime): string;
var
  Offset: Integer;
  Sign: Char;
begin
  Offset := Round((Value - LocalTimeToUniversal(Value)) * MinsPerDay);
  Sign := '+';
  if Offset < 0 then
    Sign := '-';
  Offset := Abs(Offset);
  Result := '"' + SysUtils.FormatDateTime('yyyy"-"mm"-"dd"T"hh":"nn":"ss', Value, PlainFormat) +
    Format('%s%.2d:%.2d"', [Sign, Offset div 60, Offset mod 60]);
end;

function ToJson(const Value: TData; Pretty, ForPage: Boolean): string;

  function Write(const Value: TData; const Indent: string; Depth: Integer): string;
  var
    I: Integer;
    Inner, Break, Space: string;
    Items: TData;
  begin
    if Depth > 100 then
      raise EParavel.Create('The values for JSON contain themselves.');
    Inner := '';
    Break := '';
    Space := '';
    if Pretty then
    begin
      Inner := Indent + '    ';
      Break := #10;
      Space := ' ';
    end;
    case Value.Kind of
      dkNull: Result := 'null';
      dkBoolean:
        if Value.AsBoolean then
          Result := 'true'
        else
          Result := 'false';
      dkInteger: Result := Value.AsString;
      dkFloat:
        if IsNan(Value.AsFloat) or IsInfinite(Value.AsFloat) then
          Result := 'null'
        else
          Result := Value.AsString;
      dkDateTime: Result := JsonDate(Value.AsDateTime);
      dkObject:
        begin
          Items := Value.AsObject.ToData;
          if (Items.Kind = dkObject) and (Items.AsObject = Value.AsObject) then
            raise EParavel.CreateFmt('%s cannot become JSON.', [Value.AsObject.ClassName]);
          Result := Write(Items, Indent, Depth + 1);
        end;
      dkList:
        begin
          Result := '';
          for I := 0 to Value.Count - 1 do
          begin
            if I > 0 then
              Result := Result + ',';
            Result := Result + Break + Inner + Write(Value.At(I), Inner, Depth + 1);
          end;
          if Result <> '' then
            Result := Result + Break + Indent;
          Result := '[' + Result + ']';
        end;
      dkMap:
        begin
          Result := '';
          for I := 0 to Value.Count - 1 do
          begin
            if I > 0 then
              Result := Result + ',';
            Result := Result + Break + Inner + JsonText(Value.KeyAt(I), ForPage) + ':' + Space +
              Write(Value.At(I), Inner, Depth + 1);
          end;
          if Result <> '' then
            Result := Result + Break + Indent;
          Result := '{' + Result + '}';
        end;
    else
      Result := JsonText(Value.AsString, ForPage);
    end;
  end;

begin
  Result := Write(Value, '', 0);
end;

function Utf8Char(Code: LongWord): string;
begin
  if Code < $80 then
    Result := Chr(Code)
  else if Code < $800 then
    Result := Chr($C0 or Code shr 6) + Chr($80 or Code and $3F)
  else if Code < $10000 then
    Result := Chr($E0 or Code shr 12) + Chr($80 or Code shr 6 and $3F) + Chr($80 or Code and $3F)
  else
    Result := Chr($F0 or Code shr 18) + Chr($80 or Code shr 12 and $3F) +
      Chr($80 or Code shr 6 and $3F) + Chr($80 or Code and $3F);
end;

function ParseJson(const Text: string): TData;
var
  At: Integer;

  procedure Fail;
  begin
    raise EParavel.CreateFmt('The JSON is not valid at character %d.', [At]);
  end;

  procedure SkipSpace;
  begin
    while (At <= Length(Text)) and (Text[At] in [' ', #9, #10, #13]) do
      Inc(At);
  end;

  function Peek: Char;
  begin
    SkipSpace;
    if At > Length(Text) then
      Fail;
    Result := Text[At];
  end;

  function HexCode: LongWord;
  var
    I: Integer;
  begin
    if At + 4 > Length(Text) then
      Fail;
    for I := At + 1 to At + 4 do
      if not (Text[I] in ['0'..'9', 'a'..'f', 'A'..'F']) then
        Fail;
    Result := StrToInt('$' + Copy(Text, At + 1, 4));
    Inc(At, 4);
  end;

  function ReadText: string;
  var
    From: Integer;
    Code, Low: LongWord;
  begin
    Result := '';
    Inc(At);
    From := At;
    while True do
    begin
      if (At > Length(Text)) or (Text[At] < ' ') then
        Fail;
      if Text[At] = '"' then
        Break;
      if Text[At] <> '\' then
      begin
        Inc(At);
        Continue;
      end;
      Result := Result + Copy(Text, From, At - From);
      Inc(At);
      if At > Length(Text) then
        Fail;
      case Text[At] of
        '"', '\', '/': Result := Result + Text[At];
        'b': Result := Result + #8;
        'f': Result := Result + #12;
        'n': Result := Result + #10;
        'r': Result := Result + #13;
        't': Result := Result + #9;
        'u':
          begin
            Code := HexCode;
            if (Code >= $D800) and (Code < $DC00) then
            begin
              { The first half of a pair }
              if Copy(Text, At + 1, 2) <> '\u' then
                Fail;
              Inc(At, 2);
              Low := HexCode;
              if (Low < $DC00) or (Low > $DFFF) then
                Fail;
              Code := $10000 + (Code - $D800) shl 10 + (Low - $DC00);
            end
            else if (Code >= $DC00) and (Code < $E000) then
              Fail;
            Result := Result + Utf8Char(Code);
          end;
      else
        Fail;
      end;
      Inc(At);
      From := At;
    end;
    Result := Result + Copy(Text, From, At - From);
    Inc(At);
  end;

  function ReadValue(Depth: Integer): TData;
  var
    From: Integer;
    Number: Double;
    Whole: Int64;
    Word, Key: string;
  begin
    if Depth > 64 then
      Fail;
    case Peek of
      '"': Result := ReadText;
      '[':
        begin
          Result := TData.List;
          Inc(At);
          if Peek = ']' then
          begin
            Inc(At);
            Exit;
          end;
          while True do
          begin
            Result.Add(ReadValue(Depth + 1));
            Word := Peek;
            Inc(At);
            if Word = ']' then Exit;
            if Word <> ',' then
              Fail;
          end;
        end;
      '{':
        begin
          Result := TData.Map;
          Inc(At);
          if Peek = '}' then
          begin
            Inc(At);
            Exit;
          end;
          while True do
          begin
            if Peek <> '"' then
              Fail;
            Key := ReadText;
            if Peek <> ':' then
              Fail;
            Inc(At);
            Result[Key] := ReadValue(Depth + 1);
            Word := Peek;
            Inc(At);
            if Word = '}' then Exit;
            if Word <> ',' then
              Fail;
          end;
        end;
    else
      begin
        From := At;
        while (At <= Length(Text)) and (Text[At] in ['a'..'z', 'A'..'Z', '0'..'9', '.', '+', '-']) do
          Inc(At);
        Word := Copy(Text, From, At - From);
        if Word = 'true' then
          Result := True
        else if Word = 'false' then
          Result := False
        else if Word = 'null' then
          Result := TData.Null
        else if (Word <> '') and (Word[1] in ['0'..'9', '-']) and TryStrToInt64(Word, Whole) then
          Result := Whole
        else if (Word <> '') and (Word[1] in ['0'..'9', '-']) and
          TryStrToFloat(Word, Number, PlainFormat) then
          Result := Number
        else
          Fail;
      end;
    end;
  end;

begin
  At := 1;
  Result := ReadValue(0);
  SkipSpace;
  if At <= Length(Text) then
    Fail;
end;

function StartsWith(const Prefix, S: string): Boolean;
begin
  Result := Copy(S, 1, Length(Prefix)) = Prefix;
end;

function EndsWith(const Suffix, S: string): Boolean;
begin
  Result := (Length(S) >= Length(Suffix)) and
    (Copy(S, Length(S) - Length(Suffix) + 1, MaxInt) = Suffix);
end;

function SnakeCase(const S: string): string;
var
  I: Integer;
begin
  Result := '';
  for I := 1 to Length(S) do
  begin
    { UserID becomes user_id, and HTMLPage becomes html_page. }
    if (S[I] in ['A'..'Z']) and (I > 1) and (S[I - 1] <> '_') and
      (not (S[I - 1] in ['A'..'Z']) or (I < Length(S)) and (S[I + 1] in ['a'..'z'])) then
      Result := Result + '_';
    if S[I] in ['-', ' '] then
      Result := Result + '_'
    else
      Result := Result + LowerCase(S[I]);
  end;
end;

function StudlyCase(const S: string): string;
var
  I: Integer;
  Upper: Boolean;
begin
  Result := '';
  Upper := True;
  for I := 1 to Length(S) do
    if S[I] in ['_', '-', ' ', '.'] then
      Upper := True
    else
    begin
      if Upper then
        Result := Result + UpCase(S[I])
      else
        Result := Result + S[I];
      Upper := False;
    end;
end;

function Plural(const S: string): string;
const
  Special: array[0..7, 0..1] of string = (('person', 'people'), ('child', 'children'),
    ('man', 'men'), ('mouse', 'mice'), ('news', 'news'), ('series', 'series'),
    ('equipment', 'equipment'), ('information', 'information'));
var
  I: Integer;
  Low: string;
begin
  Low := LowerCase(S);
  if Low = '' then Exit('');
  for I := 0 to High(Special) do
    if (Low = Special[I, 0]) or EndsWith('_' + Special[I, 0], Low) then
      Exit(Copy(S, 1, Length(S) - Length(Special[I, 0]) + 1) + Copy(Special[I, 1], 2, MaxInt));
  if EndsWith('y', Low) and (Length(Low) > 1) and
    not (Low[Length(Low) - 1] in ['a', 'e', 'i', 'o', 'u']) then
    Result := Copy(S, 1, Length(S) - 1) + 'ies'
  else if EndsWith('s', Low) or EndsWith('x', Low) or EndsWith('z', Low) or
    EndsWith('ch', Low) or EndsWith('sh', Low) then
    Result := S + 'es'
  else
    Result := S + 's';
end;

function Singular(const S: string): string;
var
  Low: string;
begin
  Low := LowerCase(S);
  Result := S;
  { Whatever becomes the same plural again is right. }
  if EndsWith('ies', Low) and (Plural(Copy(S, 1, Length(S) - 3) + 'y') = S) then
    Result := Copy(S, 1, Length(S) - 3) + 'y'
  else if EndsWith('es', Low) and (Plural(Copy(S, 1, Length(S) - 2)) = S) then
    Result := Copy(S, 1, Length(S) - 2)
  else if EndsWith('people', Low) then
    Result := Copy(S, 1, Length(S) - 5) + 'erson'
  else if EndsWith('children', Low) then
    Result := Copy(S, 1, Length(S) - 3)
  else if Plural(S) = S then
    Result := S
  else if EndsWith('s', Low) and not EndsWith('ss', Low) then
    Result := Copy(S, 1, Length(S) - 1);
end;

function Slug(const S: string): string;
var
  I: Integer;
begin
  Result := '';
  for I := 1 to Length(S) do
    { Letters of other alphabets stay. }
    if S[I] in ['A'..'Z', 'a'..'z', '0'..'9', #128..#255] then
      Result := Result + LowerCase(S[I])
    else if (Result <> '') and (Result[Length(Result)] <> '-') then
      Result := Result + '-';
  if EndsWith('-', Result) then
    SetLength(Result, Length(Result) - 1);
end;

function CharCount(const S: string): Integer;
var
  I: Integer;
begin
  Result := 0;
  for I := 1 to Length(S) do
    if Ord(S[I]) and $C0 <> $80 then
      Inc(Result);
end;

function CharCopy(const S: string; Index, Count: Integer): string;
var
  I, Number, Start: Integer;
begin
  Number := 0;
  Start := 0;
  for I := 1 to Length(S) do
    if Ord(S[I]) and $C0 <> $80 then
    begin
      Inc(Number);
      if Number = Index then
        Start := I
      else if (Start > 0) and (Number - Index >= Count) then
        Exit(Copy(S, Start, I - Start));
    end;
  if (Start = 0) or (Count <= 0) then
    Result := ''
  else
    Result := Copy(S, Start, MaxInt);
end;

function IsUtf8(const S: string): Boolean;
var
  I, More: Integer;
  Code, Least: LongWord;
begin
  Result := False;
  I := 1;
  while I <= Length(S) do
  begin
    Code := Ord(S[I]);
    Inc(I);
    if Code < $80 then Continue;
    if Code and $E0 = $C0 then
    begin
      More := 1;
      Least := $80;
      Code := Code and $1F;
    end
    else if Code and $F0 = $E0 then
    begin
      More := 2;
      Least := $800;
      Code := Code and $0F;
    end
    else if Code and $F8 = $F0 then
    begin
      More := 3;
      Least := $10000;
      Code := Code and $07;
    end
    else
      Exit;
    while More > 0 do
    begin
      if (I > Length(S)) or (Ord(S[I]) and $C0 <> $80) then Exit;
      Code := Code shl 6 or Ord(S[I]) and $3F;
      Inc(I);
      Dec(More);
    end;
    if (Code < Least) or (Code > $10FFFF) or (Code >= $D800) and (Code < $E000) then Exit;
  end;
  Result := True;
end;

function MatchesPattern(const Pattern, S: string): Boolean;
var
  P, I, Star, Mark: Integer;
begin
  P := 1;
  I := 1;
  Star := 0;
  Mark := 0;
  while I <= Length(S) do
    if (P <= Length(Pattern)) and (Pattern[P] = '*') then
    begin
      Star := P;
      Mark := I;
      Inc(P);
    end
    else if (P <= Length(Pattern)) and (Pattern[P] = S[I]) then
    begin
      Inc(P);
      Inc(I);
    end
    else if Star > 0 then
    begin
      Inc(Mark);
      I := Mark;
      P := Star + 1;
    end
    else
      Exit(False);
  while (P <= Length(Pattern)) and (Pattern[P] = '*') do
    Inc(P);
  Result := P > Length(Pattern);
end;

function SplitText(const S: string; Separator: Char): TStringArray;
var
  I, From, Count: Integer;
begin
  Result := nil;
  if S = '' then Exit;
  Count := 0;
  From := 1;
  for I := 1 to Length(S) + 1 do
    if (I > Length(S)) or (S[I] = Separator) then
    begin
      SetLength(Result, Count + 1);
      Result[Count] := Copy(S, From, I - From);
      Inc(Count);
      From := I + 1;
    end;
end;

function RandomToken(Bytes: Integer): string;
var
  Data: array of Byte;
  I: Integer;
begin
  SetLength(Data, Bytes);
  if Bytes > 0 then
    RandomBytes(Data[0], Bytes);
  Result := '';
  for I := 0 to Bytes - 1 do
    Result := Result + LowerCase(IntToHex(Data[I], 2));
end;

function SameSecret(const Secret, S: string): Boolean;
var
  I, Difference: Integer;
begin
  if (Secret = '') or (Length(Secret) <> Length(S)) then Exit(False);
  Difference := 0;
  for I := 1 to Length(Secret) do
    Difference := Difference or (Ord(Secret[I]) xor Ord(S[I]));
  Result := Difference = 0;
end;

{ Dates }

function DateTimeText(Value: TDateTime): string;
begin
  Result := SysUtils.FormatDateTime('yyyy"-"mm"-"dd hh":"nn":"ss', Value, PlainFormat);
end;

function TryParseDateTime(const S: string; out Value: TDateTime): Boolean;
var
  Numbers: array[0..5] of Integer;
  I, Count, Digits, Milli: Integer;
  Text: string;
  Day, Time: TDateTime;
begin
  { 2026-01-31, with 12:34 or 12:34:56 after a space or a T. What follows the
    seconds is ignored. }
  Result := False;
  Value := 0;
  Text := Trim(S);
  FillChar(Numbers, SizeOf(Numbers), 0);
  Count := 0;
  Digits := 0;
  for I := 1 to Length(Text) + 1 do
    if (I <= Length(Text)) and (Text[I] in ['0'..'9']) then
    begin
      Inc(Digits);
      if Digits > 4 then Exit;
      Numbers[Count] := Numbers[Count] * 10 + Ord(Text[I]) - Ord('0');
    end
    else
    begin
      if (Digits = 0) or (Count = 0) and (Digits <> 4) or (Count > 0) and (Digits > 2) then Exit;
      Digits := 0;
      Inc(Count);
      if (Count = 6) or (I > Length(Text)) then Break;
      case Count of
        1, 2: if not (Text[I] in ['-', '/']) then Exit;
        3: if not (Text[I] in [' ', 'T']) then Exit;
      else
        if Text[I] <> ':' then Exit;
      end;
    end;
  if (Count < 3) or (Count = 4) then Exit;
  Milli := 0;
  Result := TryEncodeDate(Numbers[0], Numbers[1], Numbers[2], Day) and
    TryEncodeTime(Numbers[3], Numbers[4], Numbers[5], Milli, Time);
  if Result then
    Value := ComposeDateTime(Day, Time);
end;

function FormatDate(const Format: string; Value: TDateTime): string;
const
  Days: array[1..7] of string = ('Sunday', 'Monday', 'Tuesday', 'Wednesday', 'Thursday',
    'Friday', 'Saturday');
  Months: array[1..12] of string = ('January', 'February', 'March', 'April', 'May', 'June',
    'July', 'August', 'September', 'October', 'November', 'December');
var
  I, Hour12: Integer;
  Year, Month, Day, Hour, Minute, Second, Milli: Word;

  function Two(Number: Integer): string;
  begin
    Result := SysUtils.Format('%.2d', [Number]);
  end;

begin
  DecodeDateTime(Value, Year, Month, Day, Hour, Minute, Second, Milli);
  Hour12 := (Hour + 11) mod 12 + 1;
  Result := '';
  I := 1;
  while I <= Length(Format) do
  begin
    case Format[I] of
      'Y': Result := Result + SysUtils.Format('%.4d', [Year]);
      'y': Result := Result + Two(Year mod 100);
      'm': Result := Result + Two(Month);
      'n': Result := Result + IntToStr(Month);
      'M': Result := Result + Copy(Months[Month], 1, 3);
      'F': Result := Result + Months[Month];
      'd': Result := Result + Two(Day);
      'j': Result := Result + IntToStr(Day);
      'D': Result := Result + Copy(Days[DayOfWeek(Value)], 1, 3);
      'l': Result := Result + Days[DayOfWeek(Value)];
      'N': Result := Result + IntToStr(DayOfTheWeek(Value));
      'w': Result := Result + IntToStr(DayOfWeek(Value) - 1);
      'H': Result := Result + Two(Hour);
      'G': Result := Result + IntToStr(Hour);
      'h': Result := Result + Two(Hour12);
      'g': Result := Result + IntToStr(Hour12);
      'i': Result := Result + Two(Minute);
      's': Result := Result + Two(Second);
      'v': Result := Result + SysUtils.Format('%.3d', [Milli]);
      'A': if Hour < 12 then Result := Result + 'AM' else Result := Result + 'PM';
      'a': if Hour < 12 then Result := Result + 'am' else Result := Result + 'pm';
      'U': Result := Result + IntToStr(DateTimeToUnix(LocalTimeToUniversal(Value)));
      '\':
        if I < Length(Format) then
        begin
          Inc(I);
          Result := Result + Format[I];
        end;
    else
      Result := Result + Format[I];
    end;
    Inc(I);
  end;
end;

function HttpDate(Value: TDateTime): string;
begin
  Result := FormatDate('D, d M Y H:i:s', LocalTimeToUniversal(Value)) + ' GMT';
end;

function TryParseHttpDate(const S: string; out Value: TDateTime): Boolean;
var
  Parts: TStringArray;
  Month: Integer;
  Day: TDateTime;
begin
  Value := 0;
  Parts := SplitText(S, ' ');
  Result := False;
  if (Length(Parts) <> 6) or (Length(Parts[2]) <> 3) then Exit;
  Month := (Pos(Parts[2], 'JanFebMarAprMayJunJulAugSepOctNovDec') + 2) div 3;
  Result := (Month > 0) and TryParseDateTime(Format('%s-%.2d-%s %s', [Parts[3], Month, Parts[1],
    Parts[4]]), Day);
  if Result then
    Value := UniversalTimeToLocal(Day);
end;

{ Files }

function ReadFileText(const FileName: string): string;
var
  Stream: TStream;
begin
  Stream := OpenToRead(FileName);
  try
    SetLength(Result, Stream.Size);
    if Result <> '' then
      Stream.ReadBuffer(Result[1], Length(Result));
  finally
    Stream.Free;
  end;
end;

function FileLength(const FileName: string): Int64;
var
  Stream: TStream;
begin
  Stream := OpenToRead(FileName);
  try
    Result := Stream.Size;
  finally
    Stream.Free;
  end;
end;

procedure WriteFileText(const FileName, Text: string);
var
  Stream: TFileStream;
begin
  Stream := TFileStream.Create(FileName, fmCreate);
  try
    if Text <> '' then
      Stream.WriteBuffer(Text[1], Length(Text));
  finally
    Stream.Free;
  end;
end;

initialization
  { All strings are UTF-8, also when the system has no language set. }
  SetMultiByteConversionCodePage(CP_UTF8);
  SetMultiByteRTLFileSystemCodePage(CP_UTF8);
  PlainFormat := DefaultFormatSettings;
  PlainFormat.DecimalSeparator := '.';
  PlainFormat.ThousandSeparator := ',';
  PlainFormat.DateSeparator := '-';
  PlainFormat.TimeSeparator := ':';
  EnvValues := TStringList.Create;

finalization
  EnvValues.Free;
end.
