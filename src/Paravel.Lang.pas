{ Texts in several languages. They are in the folder lang of the project:

    lang/ko/messages.json   Trans('messages.welcome', ['name', 'Kim'])
    lang/ko.json            Trans('Log in'), where the English text is the key

  In a view: __('messages.welcome', ['name' => $name]) }
unit Paravel.Lang;

{$mode delphi}{$H+}

interface

uses
  SysUtils, Classes, Paravel.Support;

type
  Lang = class
  public
    { The language of this request or job: APP_LOCALE, until SetLocale }
    class function Locale: string; static;
    class procedure SetLocale(const Name: string); static;
    { For texts that are missing in the other language: APP_FALLBACK_LOCALE }
    class function Fallback: string; static;
    class function Has(const Key: string): Boolean; static;
    { A text, or all texts below a key. NULL when there is none. }
    class function Find(const Key: string): TData; static;
    { :name in the text becomes the value, :Name begins with a capital letter, and :NAME has
      only those. Without a text, it is the key. }
    class function Get(const Key: string; const Values: TData): string; static;
    (* For a number, with :count in the text. The forms have | between them:
        'one apple|:count apples'
        '{0} no apples|[1,9] some|[10,*] many' *)
    class function Choice(const Key: string; Count: Int64; const Values: TData): string; static;
    { The next text comes from the files again. }
    class procedure Reload; static;
  end;

function Trans(const Key: string): string; overload;
{ Names and values in turn }
function Trans(const Key: string; const Values: array of TData): string; overload;
function TransChoice(const Key: string; Count: Int64): string; overload;
function TransChoice(const Key: string; Count: Int64; const Values: array of TData): string;
  overload;

implementation

uses
  StrUtils, Character, Paravel.View;

type
  TLangFile = class
    Texts: TData;
    Age: Int64;
  end;

  { What app() is in a view }
  TAppView = class(TDataObject)
  public
    function CallMember(const Name: string; const Args: array of TData;
      out Value: TData): Boolean; override;
  end;

threadvar
  ThreadLocale: ShortString;

var
  Lock: TRTLCriticalSection;
  Files: TStringList;

{ The name of a language often comes from an address, and becomes a part of a path. }
function IsLocale(const Name: string): Boolean;
var
  I: Integer;
begin
  Result := (Name <> '') and (Length(Name) <= 20);
  for I := 1 to Length(Name) do
    if not (Name[I] in ['a'..'z', 'A'..'Z', '0'..'9', '_', '-']) then
      Exit(False);
end;

class function Lang.Locale: string;
begin
  Result := ThreadLocale;
  if Result = '' then
    Result := Env('APP_LOCALE', 'en');
end;

class procedure Lang.SetLocale(const Name: string);
begin
  if (Name <> '') and not IsLocale(Name) then
    raise EParavel.CreateFmt('"%s" is not the name of a language.', [Name]);
  ThreadLocale := Name;
end;

class function Lang.Fallback: string;
begin
  Result := Env('APP_FALLBACK_LOCALE', 'en');
end;

class procedure Lang.Reload;
begin
  EnterCriticalSection(Lock);
  try
    Files.Clear;
  finally
    LeaveCriticalSection(Lock);
  end;
end;

{ The file is read once. While somebody works on the program, changes count at once. }
function TextsOf(const Name: string): TData;
var
  Index: Integer;
  Item: TLangFile;
  Path: string;
  Age: Int64;
begin
  Path := BasePath('lang/' + Name + '.json');
  Age := 0;
  if Env('APP_ENV', 'production') <> 'production' then
    Age := FileAge(Path);
  EnterCriticalSection(Lock);
  try
    Index := Files.IndexOf(Path);
    if (Index >= 0) and (TLangFile(Files.Objects[Index]).Age = Age) then
      Exit(TLangFile(Files.Objects[Index]).Texts);
    if Index >= 0 then
      Files.Delete(Index);
    Result := TData.Map;
    if FileExists(Path) then
      try
        Result := ParseJson(ReadFileText(Path));
      except
        on E: EParavel do
          raise EParavel.CreateFmt('lang/%s.json: %s', [Name, E.Message]);
      end;
    Item := TLangFile.Create;
    Item.Texts := Result;
    Item.Age := Age;
    Files.AddObject(Path, Item);
  finally
    LeaveCriticalSection(Lock);
  end;
end;

function FindIn(const Locale, Key: string): TData;
var
  Dot: Integer;
begin
  Result := TextsOf(Locale)[Key];
  Dot := Pos('.', Key);
  { A whole sentence can be a key as well. It is no file. }
  if Result.IsNull and IsLocale(Copy(Key, 1, Dot - 1)) then
    Result := TextsOf(Locale + '/' + Copy(Key, 1, Dot - 1)).Get(Copy(Key, Dot + 1, MaxInt));
end;

class function Lang.Find(const Key: string): TData;
var
  Name: string;
begin
  Name := Locale;
  if not IsLocale(Name) then
    Name := Fallback;
  Result := FindIn(Name, Key);
  { ko for ko_KR }
  if Result.IsNull and (Pos('_', StringReplace(Name, '-', '_', [])) > 0) then
    Result := FindIn(Copy(Name, 1, Pos('_', StringReplace(Name, '-', '_', [])) - 1), Key);
  if Result.IsNull and (Fallback <> Name) and IsLocale(Fallback) then
    Result := FindIn(Fallback, Key);
end;

class function Lang.Has(const Key: string): Boolean;
begin
  Result := not Find(Key).IsNull;
end;

function Capital(const S: string): string;
begin
  Result := UTF8Encode(TCharacter.ToUpper(UTF8Decode(CharCopy(S, 1, 1)))) + CharCopy(S, 2, MaxInt);
end;

function Filled(const Text: string; const Values: TData): string;
var
  I, Start, Best: Integer;
  Name, Word, Value: string;
begin
  if (Values.Count = 0) or (Pos(':', Text) = 0) then Exit(Text);
  Result := '';
  I := 1;
  while I <= Length(Text) do
  begin
    Best := -1;
    if Text[I] = ':' then
      { :username is not :user and a name. }
      for Start := 0 to Values.Count - 1 do
        if SameText(Copy(Text, I + 1, Length(Values.KeyAt(Start))), Values.KeyAt(Start)) and
          (Values.KeyAt(Start) <> '') and
          ((Best < 0) or (Length(Values.KeyAt(Start)) > Length(Values.KeyAt(Best)))) then
          Best := Start;
    if Best < 0 then
    begin
      Result := Result + Text[I];
      Inc(I);
      Continue;
    end;
    Name := Values.KeyAt(Best);
    Word := Copy(Text, I + 1, Length(Name));
    Value := Values.At(Best).AsString;
    if (Word <> Name) and (Word = UpperCase(Name)) then
      Value := UTF8Encode(TCharacter.ToUpper(UTF8Decode(Value)))
    else if (Word <> Name) and (Word = Capital(Name)) then
      Value := Capital(Value);
    Result := Result + Value;
    Inc(I, Length(Name) + 1);
  end;
end;

class function Lang.Get(const Key: string; const Values: TData): string;
var
  Text: TData;
begin
  Text := Find(Key);
  if Text.Kind in [dkNull, dkList, dkMap] then
    Text := Key;
  Result := Filled(Text.AsString, Values);
end;

{ Which form a language takes for a number, from 0 }
function FormOf(const Locale: string; Count: Int64): Integer;
var
  Name: string;
  Ten, Hundred: Integer;
begin
  Name := LowerCase(Copy(Locale, 1, 2));
  Count := Abs(Count);
  Ten := Count mod 10;
  Hundred := Count mod 100;
  case AnsiIndexStr(Name, ['ko', 'ja', 'zh', 'th', 'vi', 'id', 'ms', 'tr', 'fr', 'ru', 'uk', 'be',
    'sr', 'hr', 'bs', 'cs', 'sk', 'pl', 'ar']) of
    0..7: Result := 0;
    8: Result := Ord(Count > 1);
    9..14:
      if (Ten = 1) and (Hundred <> 11) then
        Result := 0
      else if (Ten in [2..4]) and not (Hundred in [12..14]) then
        Result := 1
      else
        Result := 2;
    15, 16:
      if Count = 1 then
        Result := 0
      else if (Count >= 2) and (Count <= 4) then
        Result := 1
      else
        Result := 2;
    17:
      if Count = 1 then
        Result := 0
      else if (Ten in [2..4]) and not (Hundred in [12..14]) then
        Result := 1
      else
        Result := 2;
    18:
      if Count < 3 then
        Result := Count
      else if (Hundred >= 3) and (Hundred <= 10) then
        Result := 3
      else if Hundred >= 11 then
        Result := 4
      else
        Result := 5;
  else
    Result := Ord(Count <> 1);
  end;
end;

{ (0) or [1,9] before a form, with braces in the place of the first brackets }
function Fits(var Part: string; Count: Int64; out Exact: Boolean): Boolean;
var
  Text, Low, High: string;
  Stop: Integer;
begin
  Result := False;
  Exact := False;
  Text := TrimLeft(Part);
  if (Text = '') or not (Text[1] in ['{', '[']) then Exit;
  Stop := Pos(IfThen(Text[1] = '{', '}', ']'), Text);
  if Stop = 0 then Exit;
  Low := Copy(Text, 2, Stop - 2);
  High := Low;
  if Pos(',', Low) > 0 then
  begin
    High := Trim(Copy(Low, Pos(',', Low) + 1, MaxInt));
    Low := Trim(Copy(Low, 1, Pos(',', Low) - 1));
  end;
  if ((Low <> '*') and (StrToInt64Def(Low, -1) < 0)) or
    ((High <> '*') and (StrToInt64Def(High, -1) < 0)) then Exit;
  Exact := True;
  Part := TrimLeft(Copy(Text, Stop + 1, MaxInt));
  Result := ((Low = '*') or (Count >= StrToInt64(Low))) and
    ((High = '*') or (Count <= StrToInt64(High)));
end;

class function Lang.Choice(const Key: string; Count: Int64; const Values: TData): string;
var
  Text, All: TData;
  Parts, Forms: TStringArray;
  I: Integer;
  Exact: Boolean;
begin
  Text := Find(Key);
  if Text.Kind in [dkNull, dkList, dkMap] then
    Text := Key;
  All := TData.Map;
  All['count'] := Count;
  for I := 0 to Values.Count - 1 do
    All[Values.KeyAt(I)] := Values.At(I);
  Parts := SplitText(Text.AsString, '|');
  Forms := nil;
  for I := 0 to High(Parts) do
  begin
    if Fits(Parts[I], Count, Exact) then
      Exit(Filled(Parts[I], All));
    if not Exact then
    begin
      SetLength(Forms, Length(Forms) + 1);
      Forms[High(Forms)] := Parts[I];
    end;
  end;
  if Forms = nil then
    Exit(Filled(Parts[High(Parts)], All));
  I := FormOf(Locale, Count);
  if I > High(Forms) then
    I := High(Forms);
  Result := Filled(Forms[I], All);
end;

function PairsOf(const Values: array of TData): TData;
var
  I: Integer;
begin
  Result := TData.Map;
  for I := 0 to Length(Values) div 2 - 1 do
    Result[Values[I * 2].AsString] := Values[I * 2 + 1];
end;

function Trans(const Key: string): string;
begin
  Result := Lang.Get(Key, TData.Null);
end;

function Trans(const Key: string; const Values: array of TData): string;
begin
  Result := Lang.Get(Key, PairsOf(Values));
end;

function TransChoice(const Key: string; Count: Int64): string;
begin
  Result := Lang.Choice(Key, Count, TData.Null);
end;

function TransChoice(const Key: string; Count: Int64; const Values: array of TData): string;
begin
  Result := Lang.Choice(Key, Count, PairsOf(Values));
end;

{ For views }

function FnTrans(const Args: array of TData): TData;
var
  Values: TData;
begin
  if Length(Args) = 0 then Exit('');
  Values := TData.Null;
  if Length(Args) > 1 then
    Values := Args[1];
  { A list of texts, for a loop }
  if (Length(Args) = 1) and Lang.Find(Args[0].AsString).IsIterable then
    Result := Lang.Find(Args[0].AsString)
  else
    Result := Lang.Get(Args[0].AsString, Values);
end;

function FnChoice(const Args: array of TData): TData;
var
  Values: TData;
begin
  if Length(Args) < 2 then
    raise EParavel.Create('trans_choice needs a key and a number.');
  Values := TData.Null;
  if Length(Args) > 2 then
    Values := Args[2];
  Result := Lang.Choice(Args[0].AsString, Args[1].AsInteger, Values);
end;

function FnApp(const Args: array of TData): TData;
begin
  Result := TAppView.Create;
end;

{ @lang and @choice. The values may come from a visitor. }
function DirTrans(const Args: array of TData): TData;
begin
  Result := EscapeHtml(FnTrans(Args).AsString);
end;

function DirChoice(const Args: array of TData): TData;
begin
  Result := EscapeHtml(FnChoice(Args).AsString);
end;

function TAppView.CallMember(const Name: string; const Args: array of TData;
  out Value: TData): Boolean;
begin
  Result := True;
  if (Name = 'getLocale') or (Name = 'currentLocale') then
    Value := Lang.Locale
  else if (Name = 'isLocale') and (Length(Args) = 1) then
    Value := SameText(Lang.Locale, Args[0].AsString)
  else if Name = 'environment' then
    Value := Env('APP_ENV', 'production')
  else
    Result := False;
end;

initialization
  InitCriticalSection(Lock);
  Files := TStringList.Create(True);
  Files.CaseSensitive := True;
  RegisterViewFunction('__', FnTrans);
  RegisterViewFunction('trans', FnTrans);
  RegisterViewFunction('trans_choice', FnChoice);
  RegisterViewFunction('app', FnApp);
  RegisterDirective('lang', DirTrans);
  RegisterDirective('choice', DirChoice);
end.
