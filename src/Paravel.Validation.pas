{ Checks input with the rules of Laravel, such as 'required|string|max:255' }
unit Paravel.Validation;

{$mode delphi}{$H+}

interface

uses
  SysUtils, Classes, Paravel.Support;

type
  { The messages for each field. $errors in a view }
  TErrorBag = class(TDataObject)
  private
    FMessages: TData;
  public
    constructor Create; override;
    procedure Add(const Field, Text: string);
    { A map of lists, as Messages returns it }
    procedure AddAll(const Source: TData);
    function Any: Boolean;
    function Has(const Field: string): Boolean;
    { The first message of a field, or of all }
    function First(const Field: string = ''): string;
    function GetMember(const Name: string; out Value: TData): Boolean; override;
    function CallMember(const Name: string; const Args: array of TData;
      out Value: TData): Boolean; override;
    function ToData: TData; override;
    property Messages: TData read FMessages;
  end;

  { The request goes back to its form with the messages, or gets them as JSON. }
  EValidation = class(EParavel)
  private
    FErrors: TData;
  public
    constructor Create(const AErrors: TData); reintroduce;
    { Raise it for a rule that only the program knows:
        raise EValidation.CreateFor('email', 'The password is wrong.'); }
    constructor CreateFor(const Field, Text: string);
    { A map of lists }
    property Errors: TData read FErrors;
  end;

  { Value is never empty, and Args is what follows the colon. Returns the message,
    or '' when the value is right. }
  TRule = function(const Field: string; const Value: TData; const Args: TStringArray;
    const Input: TData): string;

{ Names of fields and rules in turn. Returns the fields that have rules, and
  raises EValidation when something is wrong. Messages can replace the usual
  ones: ['title.required', 'Every post needs a title.'] }
function ValidateData(const Input: TData; const Rules: array of string): TData; overload;
function ValidateData(const Input: TData; const Rules, Messages: array of string): TData; overload;

procedure RegisterRule(const Name: string; Rule: TRule);

implementation

uses
  StrUtils, Math, RegExpr, Paravel.Database;

type
  TRuleCall = record
    Name: string;
    Args: TStringArray;
    { All of Args, as it was written }
    Text: string;
  end;
  TRuleCalls = array of TRuleCall;

  TText = record
    Name, English, Korean: string;
  end;

const
  { :min and so on are the parts after the colon. }
  Texts: array[0..60] of TText = (
    (Name: 'accepted'; English: 'The :attribute must be accepted.';
      Korean: ':attribute 항목에 동의해야 합니다.'),
    (Name: 'after'; English: 'The :attribute must be a date after :0.';
      Korean: ':attribute 항목은 :0 이후의 날짜여야 합니다.'),
    (Name: 'after_or_equal'; English: 'The :attribute must be a date after or equal to :0.';
      Korean: ':attribute 항목은 :0이거나 그 이후의 날짜여야 합니다.'),
    (Name: 'alpha'; English: 'The :attribute must only contain letters.';
      Korean: ':attribute 항목에는 문자만 쓸 수 있습니다.'),
    (Name: 'alpha_dash';
      English: 'The :attribute must only contain letters, numbers, dashes and underscores.';
      Korean: ':attribute 항목에는 문자, 숫자, -, _만 쓸 수 있습니다.'),
    (Name: 'alpha_num'; English: 'The :attribute must only contain letters and numbers.';
      Korean: ':attribute 항목에는 문자와 숫자만 쓸 수 있습니다.'),
    (Name: 'array'; English: 'The :attribute must be an array.';
      Korean: ':attribute 항목은 배열이어야 합니다.'),
    (Name: 'before'; English: 'The :attribute must be a date before :0.';
      Korean: ':attribute 항목은 :0 이전의 날짜여야 합니다.'),
    (Name: 'before_or_equal'; English: 'The :attribute must be a date before or equal to :0.';
      Korean: ':attribute 항목은 :0이거나 그 이전의 날짜여야 합니다.'),
    (Name: 'between.numeric'; English: 'The :attribute must be between :0 and :1.';
      Korean: ':attribute 항목은 :0에서 :1 사이여야 합니다.'),
    (Name: 'between.string'; English: 'The :attribute must be between :0 and :1 characters.';
      Korean: ':attribute 항목은 :0자에서 :1자 사이여야 합니다.'),
    (Name: 'between.array'; English: 'The :attribute must have between :0 and :1 items.';
      Korean: ':attribute 항목은 :0개에서 :1개 사이여야 합니다.'),
    (Name: 'between.file'; English: 'The :attribute must be between :0 and :1 kilobytes.';
      Korean: ':attribute 파일은 :0KB에서 :1KB 사이여야 합니다.'),
    (Name: 'boolean'; English: 'The :attribute must be true or false.';
      Korean: ':attribute 항목은 참이나 거짓이어야 합니다.'),
    (Name: 'confirmed'; English: 'The :attribute confirmation does not match.';
      Korean: ':attribute 확인 값이 맞지 않습니다.'),
    (Name: 'date'; English: 'The :attribute must be a valid date.';
      Korean: ':attribute 항목은 올바른 날짜여야 합니다.'),
    (Name: 'different'; English: 'The :attribute and :0 must be different.';
      Korean: ':attribute 항목은 :0 항목과 달라야 합니다.'),
    (Name: 'digits'; English: 'The :attribute must be :0 digits.';
      Korean: ':attribute 항목은 숫자 :0자리여야 합니다.'),
    (Name: 'digits_between'; English: 'The :attribute must be between :0 and :1 digits.';
      Korean: ':attribute 항목은 숫자 :0자리에서 :1자리 사이여야 합니다.'),
    (Name: 'email'; English: 'The :attribute must be a valid email address.';
      Korean: ':attribute 항목은 올바른 이메일 주소여야 합니다.'),
    (Name: 'ends_with'; English: 'The :attribute must end with one of the following: :all.';
      Korean: ':attribute 항목은 다음 중 하나로 끝나야 합니다: :all'),
    (Name: 'exists'; English: 'The selected :attribute is invalid.';
      Korean: '선택한 :attribute 항목이 없습니다.'),
    (Name: 'file'; English: 'The :attribute must be a file.';
      Korean: ':attribute 항목은 파일이어야 합니다.'),
    (Name: 'gt'; English: 'The :attribute must be greater than :0.';
      Korean: ':attribute 항목은 :0보다 커야 합니다.'),
    (Name: 'gte'; English: 'The :attribute must be greater than or equal to :0.';
      Korean: ':attribute 항목은 :0 이상이어야 합니다.'),
    (Name: 'image'; English: 'The :attribute must be an image.';
      Korean: ':attribute 항목은 이미지여야 합니다.'),
    (Name: 'in'; English: 'The selected :attribute is invalid.';
      Korean: '선택한 :attribute 항목이 올바르지 않습니다.'),
    (Name: 'integer'; English: 'The :attribute must be an integer.';
      Korean: ':attribute 항목은 정수여야 합니다.'),
    (Name: 'ip'; English: 'The :attribute must be a valid IP address.';
      Korean: ':attribute 항목은 올바른 IP 주소여야 합니다.'),
    (Name: 'json'; English: 'The :attribute must be a valid JSON string.';
      Korean: ':attribute 항목은 올바른 JSON이어야 합니다.'),
    (Name: 'lt'; English: 'The :attribute must be less than :0.';
      Korean: ':attribute 항목은 :0보다 작아야 합니다.'),
    (Name: 'lte'; English: 'The :attribute must be less than or equal to :0.';
      Korean: ':attribute 항목은 :0 이하여야 합니다.'),
    (Name: 'max.numeric'; English: 'The :attribute must not be greater than :0.';
      Korean: ':attribute 항목은 :0보다 클 수 없습니다.'),
    (Name: 'max.string'; English: 'The :attribute must not be greater than :0 characters.';
      Korean: ':attribute 항목은 :0자를 넘을 수 없습니다.'),
    (Name: 'max.array'; English: 'The :attribute must not have more than :0 items.';
      Korean: ':attribute 항목은 :0개를 넘을 수 없습니다.'),
    (Name: 'max.file'; English: 'The :attribute must not be greater than :0 kilobytes.';
      Korean: ':attribute 파일은 :0KB를 넘을 수 없습니다.'),
    (Name: 'mimes'; English: 'The :attribute must be a file of type: :all.';
      Korean: ':attribute 파일은 다음 형식이어야 합니다: :all'),
    (Name: 'min.numeric'; English: 'The :attribute must be at least :0.';
      Korean: ':attribute 항목은 :0 이상이어야 합니다.'),
    (Name: 'min.string'; English: 'The :attribute must be at least :0 characters.';
      Korean: ':attribute 항목은 :0자 이상이어야 합니다.'),
    (Name: 'min.array'; English: 'The :attribute must have at least :0 items.';
      Korean: ':attribute 항목은 :0개 이상이어야 합니다.'),
    (Name: 'min.file'; English: 'The :attribute must be at least :0 kilobytes.';
      Korean: ':attribute 파일은 :0KB 이상이어야 합니다.'),
    (Name: 'not_in'; English: 'The selected :attribute is invalid.';
      Korean: '선택한 :attribute 항목이 올바르지 않습니다.'),
    (Name: 'not_regex'; English: 'The :attribute format is invalid.';
      Korean: ':attribute 항목의 형식이 올바르지 않습니다.'),
    (Name: 'numeric'; English: 'The :attribute must be a number.';
      Korean: ':attribute 항목은 숫자여야 합니다.'),
    (Name: 'prohibited'; English: 'The :attribute is prohibited.';
      Korean: ':attribute 항목은 쓸 수 없습니다.'),
    (Name: 'regex'; English: 'The :attribute format is invalid.';
      Korean: ':attribute 항목의 형식이 올바르지 않습니다.'),
    (Name: 'required'; English: 'The :attribute is required.';
      Korean: ':attribute 항목은 필수입니다.'),
    (Name: 'required_if'; English: 'The :attribute is required when :0 is :1.';
      Korean: ':0 항목이 :1이면 :attribute 항목은 필수입니다.'),
    (Name: 'required_with'; English: 'The :attribute is required when :all is present.';
      Korean: ':all 항목이 있으면 :attribute 항목은 필수입니다.'),
    (Name: 'required_without'; English: 'The :attribute is required when :all is not present.';
      Korean: ':all 항목이 없으면 :attribute 항목은 필수입니다.'),
    (Name: 'same'; English: 'The :attribute and :0 must match.';
      Korean: ':attribute 항목과 :0 항목이 같아야 합니다.'),
    (Name: 'size.numeric'; English: 'The :attribute must be :0.';
      Korean: ':attribute 항목은 :0이어야 합니다.'),
    (Name: 'size.string'; English: 'The :attribute must be :0 characters.';
      Korean: ':attribute 항목은 :0자여야 합니다.'),
    (Name: 'size.array'; English: 'The :attribute must contain :0 items.';
      Korean: ':attribute 항목은 :0개여야 합니다.'),
    (Name: 'size.file'; English: 'The :attribute must be :0 kilobytes.';
      Korean: ':attribute 파일은 :0KB여야 합니다.'),
    (Name: 'starts_with'; English: 'The :attribute must start with one of the following: :all.';
      Korean: ':attribute 항목은 다음 중 하나로 시작해야 합니다: :all'),
    (Name: 'string'; English: 'The :attribute must be a string.';
      Korean: ':attribute 항목은 문자열이어야 합니다.'),
    (Name: 'unique'; English: 'The :attribute has already been taken.';
      Korean: ':attribute 항목은 이미 쓰이고 있습니다.'),
    (Name: 'url'; English: 'The :attribute must be a valid URL.';
      Korean: ':attribute 항목은 올바른 URL이어야 합니다.'),
    (Name: 'uuid'; English: 'The :attribute must be a valid UUID.';
      Korean: ':attribute 항목은 올바른 UUID여야 합니다.'),
    (Name: 'more'; English: ' (and :0 more errors)'; Korean: ' (오류 :0개 더 있음)'));

var
  Custom: TStringList;

function MessageOf(const Name: string): string;
var
  I: Integer;
begin
  for I := 0 to High(Texts) do
    if Texts[I].Name = Name then
      if Copy(Env('APP_LOCALE', 'en'), 1, 2) = 'ko' then
        Exit(Texts[I].Korean)
      else
        Exit(Texts[I].English);
  Result := 'The :attribute is invalid.';
end;

{ TErrorBag }

constructor TErrorBag.Create;
begin
  inherited Create;
  FMessages := TData.Map;
end;

procedure TErrorBag.Add(const Field, Text: string);
var
  List: TData;
begin
  List := FMessages[Field].Copy;
  if List.Kind <> dkList then
    List := TData.List;
  List.Add(Text);
  FMessages[Field] := List;
end;

procedure TErrorBag.AddAll(const Source: TData);
var
  I, J: Integer;
begin
  if Source.Kind <> dkMap then Exit;
  for I := 0 to Source.Count - 1 do
    if Source.At(I).Kind = dkList then
      for J := 0 to Source.At(I).Count - 1 do
        Add(Source.KeyAt(I), Source.At(I).At(J).AsString)
    else
      Add(Source.KeyAt(I), Source.At(I).AsString);
end;

function TErrorBag.Any: Boolean;
begin
  Result := FMessages.Count > 0;
end;

function TErrorBag.Has(const Field: string): Boolean;
begin
  Result := First(Field) <> '';
end;

function TErrorBag.First(const Field: string): string;
var
  I: Integer;
begin
  Result := '';
  for I := 0 to FMessages.Count - 1 do
    if (Field = '') or MatchesPattern(Field, FMessages.KeyAt(I)) then
      Exit(FMessages.At(I).At(0).AsString);
end;

function TErrorBag.GetMember(const Name: string; out Value: TData): Boolean;
begin
  Result := False;
  Value := TData.Null;
end;

function TErrorBag.CallMember(const Name: string; const Args: array of TData;
  out Value: TData): Boolean;
var
  Field: string;
  I, J: Integer;
begin
  Result := True;
  Field := '';
  if Length(Args) > 0 then
    Field := Args[0].AsString;
  if Name = 'any' then
    Value := Any
  else if Name = 'isEmpty' then
    Value := not Any
  else if Name = 'isNotEmpty' then
    Value := Any
  else if Name = 'has' then
    Value := Has(Field)
  else if Name = 'first' then
    Value := First(Field)
  else if Name = 'messages' then
    Value := FMessages
  else if (Name = 'all') or (Name = 'get') or (Name = 'count') then
  begin
    Value := TData.List;
    for I := 0 to FMessages.Count - 1 do
      if (Name <> 'get') or MatchesPattern(Field, FMessages.KeyAt(I)) then
        for J := 0 to FMessages.At(I).Count - 1 do
          Value.Add(FMessages.At(I).At(J));
    if Name = 'count' then
      Value := Value.Count;
  end
  else
    Result := False;
end;

function TErrorBag.ToData: TData;
begin
  Result := FMessages;
end;

{ EValidation }

constructor EValidation.Create(const AErrors: TData);
var
  I, More: Integer;
  Text: string;
begin
  FErrors := AErrors;
  Text := '';
  More := -1;
  for I := 0 to AErrors.Count - 1 do
  begin
    if Text = '' then
      Text := AErrors.At(I).At(0).AsString;
    Inc(More, AErrors.At(I).Count);
  end;
  if More > 0 then
    Text := Text + StringReplace(MessageOf('more'), ':0', IntToStr(More), []);
  inherited Create(Text);
end;

constructor EValidation.CreateFor(const Field, Text: string);
var
  Bag, List: TData;
begin
  Bag := TData.Map;
  List := TData.List;
  List.Add(Text);
  Bag[Field] := List;
  Create(Bag);
end;

{ Rules }

function ParseRules(const Text: string): TRuleCalls;
var
  Parts: TStringArray;
  I, Colon: Integer;
  Call: TRuleCall;
  Rest: string;
begin
  Result := nil;
  Parts := SplitText(Text, '|');
  I := 0;
  while I <= High(Parts) do
  begin
    Colon := Pos(':', Parts[I]);
    Call.Name := LowerCase(Trim(Parts[I]));
    Call.Args := nil;
    Call.Text := '';
    if Colon > 0 then
    begin
      Call.Name := LowerCase(Trim(Copy(Parts[I], 1, Colon - 1)));
      Rest := Copy(Parts[I], Colon + 1, MaxInt);
      { An expression may have | and commas in it. It has slashes around it, as in
        Laravel, so it ends with the second one. }
      if (Call.Name = 'regex') or (Call.Name = 'not_regex') then
      begin
        while (I < High(Parts)) and (Copy(Rest, 1, 1) = '/') and
          ((Length(Rest) < 2) or not (EndsWith('/', Rest) or EndsWith('/i', Rest))) do
        begin
          Inc(I);
          Rest := Rest + '|' + Parts[I];
        end;
        SetLength(Call.Args, 1);
        Call.Args[0] := Rest;
      end
      else
        Call.Args := SplitText(Rest, ',');
      Call.Text := Rest;
    end;
    if Call.Name <> '' then
    begin
      SetLength(Result, Length(Result) + 1);
      Result[High(Result)] := Call;
    end;
    Inc(I);
  end;
end;

function FindRule(const Calls: TRuleCalls; const Name: string): Boolean;
var
  I: Integer;
begin
  Result := False;
  for I := 0 to High(Calls) do
    if Calls[I].Name = Name then
      Exit(True);
end;

function IsFile(const Value: TData): Boolean;
var
  Size: TData;
begin
  Result := (Value.Kind = dkObject) and Value.AsObject.GetMember('size', Size);
end;

function IsEmpty(const Value: TData): Boolean;
begin
  case Value.Kind of
    dkNull: Result := True;
    dkString, dkHtml: Result := Trim(Value.AsString) = '';
    dkList, dkMap: Result := Value.Count = 0;
  else
    Result := False;
  end;
end;

{ Every character is in Allowed, or outside of ASCII when Others }
function OnlyHas(const S: string; const Allowed: TSysCharSet; Others: Boolean): Boolean;
var
  I: Integer;
begin
  for I := 1 to Length(S) do
    if not (S[I] in Allowed) and not (Others and (S[I] >= #128)) then
      Exit(False);
  Result := S <> '';
end;

function IsInteger(const S: string): Boolean;
var
  Number: Int64;
begin
  { TryStrToInt64 would also take $FF and spaces. }
  Result := OnlyHas(S, ['0'..'9', '-', '+'], False) and TryStrToInt64(S, Number);
end;

function IsEmail(const S: string): Boolean;
var
  At, I: Integer;
  Name, Domain: string;
  Parts: TStringArray;
begin
  At := RPos('@', S);
  Name := Copy(S, 1, At - 1);
  Domain := Copy(S, At + 1, MaxInt);
  Result := (At > 1) and (Length(Name) <= 64) and (Length(Domain) <= 253) and
    OnlyHas(Name, ['a'..'z', 'A'..'Z', '0'..'9', '.', '!', '#'..'''', '*', '+', '-', '/', '=',
      '?', '^', '_', '`', '{'..'~'], True) and (Name[1] <> '.') and (Name[Length(Name)] <> '.') and
    (Pos('..', Name) = 0);
  if not Result then Exit;
  Parts := SplitText(Domain, '.');
  Result := Length(Parts) >= 2;
  for I := 0 to High(Parts) do
    if not OnlyHas(Parts[I], ['a'..'z', 'A'..'Z', '0'..'9', '-'], True) or
      (Parts[I][1] = '-') or (Parts[I][Length(Parts[I])] = '-') then
      Result := False;
end;

function IsUrl(const S: string): Boolean;
var
  Host: string;
  Stop: Integer;
begin
  { No javascript:, because such addresses often go into links. }
  if StartsWith('http://', LowerCase(S)) then
    Host := Copy(S, 8, MaxInt)
  else if StartsWith('https://', LowerCase(S)) then
    Host := Copy(S, 9, MaxInt)
  else
    Exit(False);
  for Stop := 1 to Length(S) do
    if S[Stop] <= ' ' then
      Exit(False);
  Stop := 1;
  while (Stop <= Length(Host)) and not (Host[Stop] in ['/', '?', '#']) do
    Inc(Stop);
  Host := Copy(Host, 1, Stop - 1);
  Result := OnlyHas(Host, ['a'..'z', 'A'..'Z', '0'..'9', '-', '.', ':', '[', ']', '@', '_', '%'],
    True) and (Host[1] <> '.') and (Host[1] <> ':');
end;

function IsIp(const S: string): Boolean;
var
  Parts: TStringArray;
  I, Empty: Integer;
begin
  if Pos(':', S) = 0 then
  begin
    Parts := SplitText(S, '.');
    Result := Length(Parts) = 4;
    for I := 0 to High(Parts) do
      Result := Result and OnlyHas(Parts[I], ['0'..'9'], False) and (Length(Parts[I]) <= 3) and
        (StrToInt(Parts[I]) <= 255) and ((Parts[I][1] <> '0') or (Parts[I] = '0'));
    Exit;
  end;
  Parts := SplitText(S, ':');
  Empty := 0;
  Result := Pos(':::', S) = 0;
  for I := 0 to High(Parts) do
    if Parts[I] = '' then
      Inc(Empty)
    else if not OnlyHas(Parts[I], ['0'..'9', 'a'..'f', 'A'..'F'], False) or
      (Length(Parts[I]) > 4) then
      Result := False;
  { One :: stands for any number of zeros. }
  I := Pos('::', S);
  if I = 0 then
    Result := Result and (Length(Parts) = 8) and (Empty = 0)
  else
    Result := Result and (PosEx('::', S, I + 1) = 0) and (Length(Parts) - Empty <= 7) and
      ((S[1] <> ':') or (I = 1)) and ((S[Length(S)] <> ':') or (I = Length(S) - 1));
end;

function MatchesRegex(const Expression, S: string): Boolean;
var
  Regex: TRegExpr;
  Text: string;
  AnyCase: Boolean;
begin
  Text := Expression;
  AnyCase := False;
  if StartsWith('/', Text) then
  begin
    AnyCase := EndsWith('/i', Text);
    Text := Copy(Text, 2, RPos('/', Text) - 2);
  end;
  Regex := TRegExpr.Create;
  try
    Regex.ModifierI := AnyCase;
    Regex.Expression := Text;
    Result := Regex.Exec(S);
  finally
    Regex.Free;
  end;
end;

{ Numbers, characters, items or kilobytes }
function SizeOfValue(const Value: TData; Numeric: Boolean; out Kind: string): Double;
var
  Size: TData;
begin
  if IsFile(Value) then
  begin
    Kind := 'file';
    Value.AsObject.GetMember('size', Size);
    Result := Size.AsFloat / 1024;
  end
  else if Value.Kind in [dkList, dkMap] then
  begin
    Kind := 'array';
    Result := Value.Count;
  end
  else if Value.Kind in [dkInteger, dkFloat] then
  begin
    Kind := 'numeric';
    Result := Value.AsFloat;
  end
  else if Numeric and Value.IsNumeric then
  begin
    Kind := 'numeric';
    Result := Value.AsFloat;
  end
  else
  begin
    Kind := 'string';
    Result := CharCount(Value.AsString);
  end;
end;

function FileExtension(const Value: TData): string;
var
  Extension: TData;
begin
  Result := '';
  if IsFile(Value) and Value.AsObject.GetMember('extension', Extension) then
    Result := LowerCase(Extension.AsString);
end;

{ A date, or another field with one, or today, tomorrow, yesterday and now }
function DateOf(const Text: string; const Input: TData; out Value: TDateTime): Boolean;
begin
  Result := True;
  if Text = 'now' then
    Value := Now
  else if Text = 'today' then
    Value := Date
  else if Text = 'tomorrow' then
    Value := Date + 1
  else if Text = 'yesterday' then
    Value := Date - 1
  else
    Result := TryParseDateTime(Text, Value) or
      TryParseDateTime(Input.Get(Text).AsString, Value);
end;

{ unique:table,column,except,column of except }
function RowExists(const Value: TData; const Call: TRuleCall; const Field: string;
  Exclude: Boolean): Boolean;
var
  Sql, Column: string;
  Values: TDataArray;
begin
  if Length(Call.Args) = 0 then
    raise EParavel.CreateFmt('The rule %s needs a table.', [Call.Name]);
  Column := Copy(Field, RPos('.', Field) + 1, MaxInt);
  if (Length(Call.Args) > 1) and (Call.Args[1] <> '') then
    Column := Call.Args[1];
  Sql := 'select 1 from ' + QuoteName(Trim(Call.Args[0])) + ' where ' + QuoteName(Trim(Column)) +
    ' = ?';
  SetLength(Values, 1);
  Values[0] := Value;
  if Exclude and (Length(Call.Args) > 2) and (Call.Args[2] <> '') and
    not SameText(Call.Args[2], 'NULL') then
  begin
    Column := 'id';
    if Length(Call.Args) > 3 then
      Column := Call.Args[3];
    Sql := Sql + ' and ' + QuoteName(Column) + ' <> ?';
    SetLength(Values, 2);
    Values[1] := Call.Args[2];
  end;
  Result := Length(DB.Select(Sql + ' limit 1', Values)) > 0;
end;

function Needed(const Call: TRuleCall; Count: Integer): TStringArray;
begin
  if Length(Call.Args) < Count then
    raise EParavel.CreateFmt('The rule %s needs more than "%s".', [Call.Name, Call.Text]);
  Result := Call.Args;
end;

function NumberOf(const Text: string): Double;
begin
  if not TryStrToFloat(Trim(Text), Result, PlainFormat) then
    raise EParavel.CreateFmt('A rule needs a number instead of "%s".', [Text]);
end;

{ Checks a value that is not empty. Suffix is for the message of rules with a
  size. }
function Passes(const Field: string; const Value: TData; const Call: TRuleCall;
  const Input: TData; Numeric: Boolean; out Suffix: string): Boolean;
const
  Digits = ['0'..'9'];
  Letters = ['a'..'z', 'A'..'Z'];
var
  S, Name, Text: string;
  Size, Other: Double;
  Time, Limit: TDateTime;
  I: Integer;
  Args: TStringArray;
  Simple: Boolean;
begin
  Result := True;
  Suffix := '';
  Name := Call.Name;
  { A list or a file is no text, even though it could become one. }
  Simple := not (Value.Kind in [dkList, dkMap, dkObject]);
  S := '';
  if Simple then
    S := Value.AsString;
  if Name = 'string' then
    Result := Value.Kind in [dkString, dkHtml]
  else if Name = 'integer' then
    Result := Simple and IsInteger(S)
  else if Name = 'numeric' then
    Result := Simple and Value.IsNumeric
  else if Name = 'boolean' then
    Result := (Value.Kind = dkBoolean) or Simple and ((S = '0') or (S = '1') or (S = 'true') or
      (S = 'false') or (S = 'on') or (S = 'off'))
  else if Name = 'accepted' then
    Result := Simple and ((S = '1') or (S = 'true') or (S = 'on') or (S = 'yes'))
  else if Name = 'array' then
    Result := Value.Kind in [dkList, dkMap]
  else if Name = 'email' then
    Result := Simple and IsEmail(S)
  else if Name = 'url' then
    Result := Simple and IsUrl(S)
  else if Name = 'ip' then
    Result := Simple and IsIp(S)
  else if Name = 'uuid' then
    Result := Simple and MatchesRegex(
      '/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i', S)
  else if Name = 'json' then
    try
      Result := Simple;
      if Simple then
        ParseJson(S);
    except
      on E: EParavel do Result := False;
    end
  else if Name = 'alpha' then
    Result := Simple and OnlyHas(S, Letters, True)
  else if Name = 'alpha_num' then
    Result := Simple and OnlyHas(S, Letters + Digits, True)
  else if Name = 'alpha_dash' then
    Result := Simple and OnlyHas(S, Letters + Digits + ['-', '_'], True)
  else if Name = 'digits' then
    Result := Simple and OnlyHas(S, Digits, False) and
      (Length(S) = NumberOf(Needed(Call, 1)[0]))
  else if Name = 'digits_between' then
  begin
    Args := Needed(Call, 2);
    Result := Simple and OnlyHas(S, Digits, False) and (Length(S) >= NumberOf(Args[0])) and
      (Length(S) <= NumberOf(Args[1]));
  end
  else if Name = 'date' then
    Result := Simple and TryParseDateTime(S, Time)
  else if (Name = 'after') or (Name = 'before') or (Name = 'after_or_equal') or
    (Name = 'before_or_equal') then
  begin
    Result := Simple and TryParseDateTime(S, Time) and
      DateOf(Needed(Call, 1)[0], Input, Limit);
    if Result then
      if Name = 'after' then
        Result := Time > Limit
      else if Name = 'before' then
        Result := Time < Limit
      else if Name = 'after_or_equal' then
        Result := Time >= Limit
      else
        Result := Time <= Limit;
  end
  else if (Name = 'min') or (Name = 'max') or (Name = 'size') or (Name = 'between') then
  begin
    Args := Needed(Call, 1);
    Size := SizeOfValue(Value, Numeric, Text);
    Suffix := '.' + Text;
    if Name = 'min' then
      Result := Size >= NumberOf(Args[0])
    else if Name = 'max' then
      Result := Size <= NumberOf(Args[0])
    else if Name = 'size' then
      Result := Size = NumberOf(Args[0])
    else
      Result := (Size >= NumberOf(Args[0])) and (Size <= NumberOf(Needed(Call, 2)[1]));
  end
  else if (Name = 'gt') or (Name = 'gte') or (Name = 'lt') or (Name = 'lte') then
  begin
    { A number, or another field }
    if not TryStrToFloat(Needed(Call, 1)[0], Other, PlainFormat) then
      Other := SizeOfValue(Input.Get(Call.Args[0]), Numeric, Text);
    Size := SizeOfValue(Value, Numeric, Text);
    if Name = 'gt' then
      Result := Size > Other
    else if Name = 'gte' then
      Result := Size >= Other
    else if Name = 'lt' then
      Result := Size < Other
    else
      Result := Size <= Other;
  end
  else if (Name = 'in') or (Name = 'not_in') then
  begin
    Result := False;
    for I := 0 to High(Call.Args) do
      Result := Result or Simple and (Trim(Call.Args[I]) = S);
    if Name = 'not_in' then
      Result := not Result;
  end
  else if Name = 'same' then
    Result := Input.Get(Needed(Call, 1)[0]).Equals(Value)
  else if Name = 'different' then
    Result := not Input.Get(Needed(Call, 1)[0]).Equals(Value)
  else if Name = 'confirmed' then
    Result := Simple and (Input.Get(Field + '_confirmation').AsString = S)
  else if (Name = 'regex') or (Name = 'not_regex') then
    Result := Simple and (MatchesRegex(Needed(Call, 1)[0], S) = (Name = 'regex'))
  else if (Name = 'starts_with') or (Name = 'ends_with') then
  begin
    Result := False;
    for I := 0 to High(Call.Args) do
      if Name = 'starts_with' then
        Result := Result or StartsWith(Call.Args[I], S)
      else
        Result := Result or EndsWith(Call.Args[I], S);
  end
  else if Name = 'unique' then
    Result := Simple and not RowExists(Value, Call, Field, True)
  else if Name = 'exists' then
    if Value.Kind = dkList then
    begin
      for I := 0 to Value.Count - 1 do
        Result := Result and RowExists(Value.At(I), Call, Field, False);
    end
    else
      Result := Simple and RowExists(Value, Call, Field, False)
  else if Name = 'file' then
    Result := IsFile(Value)
  else if Name = 'image' then
  begin
    { No svg, because it can have scripts in it }
    Text := FileExtension(Value);
    Result := (Text = 'jpg') or (Text = 'jpeg') or (Text = 'png') or (Text = 'gif') or
      (Text = 'webp') or (Text = 'bmp');
  end
  else if Name = 'mimes' then
  begin
    Text := FileExtension(Value);
    Result := False;
    for I := 0 to High(Call.Args) do
      Result := Result or (Text <> '') and (SameText(Trim(Call.Args[I]), Text) or
        (Text = 'jpg') and SameText(Trim(Call.Args[I]), 'jpeg'));
  end
  else
  begin
    I := Custom.IndexOf(Name);
    if I < 0 then
      raise EParavel.CreateFmt('There is no rule "%s". RegisterRule can add it.', [Name]);
    Text := TRule(Pointer(Custom.Objects[I]))(Field, Value, Call.Args, Input);
    Result := Text = '';
    { The message itself }
    Suffix := '=' + Text;
  end;
end;

{ Whether a rule asks for a value here }
function IsRequired(const Call: TRuleCall; const Input: TData): Boolean;
var
  I: Integer;
begin
  Result := (Call.Name = 'required') or (Call.Name = 'accepted');
  if Call.Name = 'required_if' then
  begin
    for I := 1 to High(Needed(Call, 2)) do
      Result := Result or (Input.Get(Call.Args[0]).AsString = Call.Args[I]);
  end
  else if (Call.Name = 'required_with') or (Call.Name = 'required_without') then
    for I := 0 to High(Call.Args) do
      Result := Result or (IsEmpty(Input.Get(Call.Args[I])) = (Call.Name = 'required_without'));
end;

procedure SetPath(var Target: TData; const Path: string; const Value: TData);
var
  Dot: Integer;
  Inner: TData;
begin
  Dot := Pos('.', Path);
  if Dot = 0 then
    if (Target.Kind = dkList) and not Target.Has(Path) then
      Target.Add(Value)
    else
      Target[Path] := Value
  else
  begin
    Inner := Target[Copy(Path, 1, Dot - 1)];
    if not (Inner.Kind in [dkList, dkMap]) then
      if Copy(Path, Dot + 1, 1) = '0' then
        Inner := TData.List
      else
        Inner := TData.Map;
    SetPath(Inner, Copy(Path, Dot + 1, MaxInt), Value);
    SetPath(Target, Copy(Path, 1, Dot - 1), Inner);
  end;
end;

{ 'items.*.name' becomes one name for each item. }
procedure Expand(const Field: string; const Input: TData; Names: TStrings);
var
  Star, I: Integer;
  Before: string;
  Items: TData;
begin
  Star := Pos('.*', Field);
  if Star = 0 then
  begin
    Names.Add(Field);
    Exit;
  end;
  Before := Copy(Field, 1, Star - 1);
  Items := Input.Get(Before);
  if Items.Kind in [dkList, dkMap] then
    for I := 0 to Items.Count - 1 do
      Expand(Before + '.' + Items.KeyAt(I) + Copy(Field, Star + 2, MaxInt), Input, Names);
end;

function ValidateData(const Input: TData; const Rules: array of string): TData;
begin
  Result := ValidateData(Input, Rules, []);
end;

function ValidateData(const Input: TData; const Rules, Messages: array of string): TData;
var
  Errors: TErrorBag;
  Names: TStringList;
  I, J: Integer;

  procedure AddError(const Field, Name: string; const Call: TRuleCall; const Suffix: string);
  var
    Text, Title: string;
    K: Integer;
  begin
    if Copy(Suffix, 1, 1) = '=' then
      Text := Copy(Suffix, 2, MaxInt)
    else
      Text := MessageOf(Call.Name + Suffix);
    Title := StringReplace(StringReplace(Field, '_', ' ', [rfReplaceAll]), '.', ' ',
      [rfReplaceAll]);
    K := 0;
    while K < High(Messages) do
    begin
      { 'title' alone names the field for all messages. }
      if Messages[K] = Name + '.' + Call.Name then
        Text := Messages[K + 1]
      else if Messages[K] = Name then
        Title := Messages[K + 1];
      Inc(K, 2);
    end;
    Text := StringReplace(Text, ':attribute', Title, [rfReplaceAll]);
    for K := 0 to High(Call.Args) do
      Text := StringReplace(Text, ':' + IntToStr(K), Trim(Call.Args[K]), [rfReplaceAll]);
    if Length(Call.Args) > 0 then
    begin
      Text := StringReplace(Text, ':' + Call.Name, Trim(Call.Args[0]), [rfReplaceAll]);
      Text := StringReplace(Text, ':all', StringReplace(Call.Text, ',', ', ', [rfReplaceAll]),
        [rfReplaceAll]);
    end;
    Errors.Add(Field, Text);
  end;

  procedure Check(const Field, Name, RuleText: string);
  var
    Calls: TRuleCalls;
    Value: TData;
    K: Integer;
    Suffix: string;
    Numeric: Boolean;
  begin
    Calls := ParseRules(RuleText);
    Value := Input.Get(Field);
    if IsEmpty(Value) then
    begin
      for K := 0 to High(Calls) do
        if IsRequired(Calls[K], Input) then
        begin
          { sometimes: only when the field was sent at all }
          if FindRule(Calls, 'sometimes') and not Input.Has(Field) then Exit;
          AddError(Field, Name, Calls[K], '');
          Exit;
        end;
      { A form sends empty texts for what was not filled in. They become NULL. }
      if Input.Has(Field) then
        if Value.Kind in [dkList, dkMap] then
          SetPath(Result, Field, Value)
        else
          SetPath(Result, Field, TData.Null);
      Exit;
    end;
    Numeric := FindRule(Calls, 'numeric') or FindRule(Calls, 'integer');
    for K := 0 to High(Calls) do
    begin
      if (Calls[K].Name = 'required') or (Calls[K].Name = 'nullable') or
        (Calls[K].Name = 'sometimes') or (Calls[K].Name = 'bail') or
        (Copy(Calls[K].Name, 1, 9) = 'required_') then
        Continue;
      if Calls[K].Name = 'prohibited' then
        Suffix := ''
      else if Passes(Field, Value, Calls[K], Input, Numeric, Suffix) then
        Continue;
      AddError(Field, Name, Calls[K], Suffix);
      { After a wrong type, more messages for the same value only confuse. }
      Exit;
    end;
    if FindRule(Calls, 'boolean') then
      Value := Value.AsBoolean or (Value.AsString = 'on') or (Value.AsString = 'true');
    if FindRule(Calls, 'boolean') and (Input.Get(Field).Kind = dkString) and
      ((Input.Get(Field).AsString = 'false') or (Input.Get(Field).AsString = 'off')) then
      Value := False;
    SetPath(Result, Field, Value);
  end;

begin
  if Odd(Length(Rules)) or Odd(Length(Messages)) then
    raise EParavel.Create('Validation needs names and rules in turn.');
  Result := TData.Map;
  Errors := TErrorBag.Create;
  Names := TStringList.Create;
  try
    I := 0;
    while I < High(Rules) do
    begin
      Names.Clear;
      Expand(Rules[I], Input, Names);
      for J := 0 to Names.Count - 1 do
        Check(Names[J], Rules[I], Rules[I + 1]);
      Inc(I, 2);
    end;
    if Errors.Any then
      raise EValidation.Create(Errors.Messages);
  finally
    Names.Free;
    { With a scope, that one frees it. }
    if TScope.Current = nil then
      Errors.Free;
  end;
end;

procedure RegisterRule(const Name: string; Rule: TRule);
begin
  Custom.AddObject(LowerCase(Name), TObject(Pointer(@Rule)));
end;

initialization
  Custom := TStringList.Create;

finalization
  Custom.Free;
end.
