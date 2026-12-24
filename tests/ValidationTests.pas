{ Tests of the rules for input, of forms with their rules, and of texts in several languages }
unit ValidationTests;

{$mode delphi}{$H+}

interface

procedure TestLanguages;
procedure TestValidation;

implementation

uses
  SysUtils, Testing, Paravel.Support, Paravel.Validation, Paravel.Lang, Paravel.View,
  Paravel.Http, Paravel.Routing, Paravel.Database, Paravel.Server, Paravel.Application,
  Paravel.Model;

type
  TOrderForm = class(TFormRequest)
  public
    function Authorize: Boolean; override;
    procedure Prepare; override;
    function Rules: TStringArray; override;
    function Messages: TStringArray; override;
    procedure Check(Errors: TErrorBag); override;
  end;

function TOrderForm.Authorize: Boolean;
begin
  Result := Request.Header('X-Key') <> 'bad';
end;

procedure TOrderForm.Prepare;
var
  Changed: TData;
begin
  Changed := Input.Copy;
  Changed['code'] := UpperCase(Input['code'].AsString);
  Input := Changed;
end;

function TOrderForm.Rules: TStringArray;
begin
  Result := ['code', 'required|uppercase', 'from', 'integer', 'until', 'integer'];
end;

function TOrderForm.Messages: TStringArray;
begin
  Result := ['code.required', 'No code.'];
end;

procedure TOrderForm.Check(Errors: TErrorBag);
begin
  if Input['from'].AsInteger > Input['until'].AsInteger then
    Errors.Add('until', 'It ends before it begins.');
end;

function StoreOrder(Request: TRequest): TResponse;
begin
  Result := Json(TOrderForm.Validate(Request), 201);
end;

function SayHello(Request: TRequest): TResponse;
begin
  Result := PlainText(Lang.Locale + ' ' + Trans('messages.hello', ['name', 'kim']));
end;

procedure TestLanguages;
var
  Scope: TScope;
  Data: TData;

  function Hello(const Header: string): string;
  var
    Reply: TServerReply;
  begin
    Reply := Application.Handle('GET', '/lang/hello', '', '', '', Header);
    Result := Reply.Body;
    Reply.Free;
  end;

begin
  Scope := TScope.Create;
  try
    SaveText(BasePath('lang/en/messages.json'), '{"hello":"Hello, :Name!",' +
      '"apples":"one apple|:count apples","some":"{0} none|[1,3] a few|[4,*] :count of them",' +
      '"only":"English","deep":{"er":"down"}}');
    SaveText(BasePath('lang/ko/messages.json'), '{"hello":":name 님, 안녕하세요",' +
      '"apples":"사과 :count개"}');
    SaveText(BasePath('lang/ko.json'), '{"Log in. Now.":"로그인"}');
    CheckEquals('Hello, Kim!', Trans('messages.hello', ['name', 'kim']), 'a value with a capital');
    CheckEquals('down', Trans('messages.deep.er'), 'a map in the file');
    CheckEquals('messages.nothing', Trans('messages.nothing'), 'a missing text is its key');
    CheckEquals('one apple', TransChoice('messages.apples', 1), 'one');
    CheckEquals('0 apples', TransChoice('messages.apples', 0), 'none');
    CheckEquals('none', TransChoice('messages.some', 0), 'an exact number');
    CheckEquals('a few', TransChoice('messages.some', 3), 'a range');
    CheckEquals('12 of them', TransChoice('messages.some', 12), 'without an end');
    CheckEquals('x:other y', Trans(':name:other :b', ['name', 'x', 'b', 'y']), 'values');
    Lang.SetLocale('ko_KR');
    CheckEquals('사과 1개', TransChoice('messages.apples', 1), 'one form is enough');
    CheckEquals('로그인', Trans('Log in. Now.'), 'a sentence as the key');
    CheckEquals('English', Trans('messages.only'), 'the other language');
    Data := TData.Map;
    Data['n'] := '<b>';
    CheckEquals('&lt;b&gt; 님, 안녕하세요', RenderText('{{ __(''messages.hello'', [''name'' => $n]) }}',
      Data), 'in a view');
    CheckEquals('&lt;b&gt; 님, 안녕하세요', RenderText('@lang(''messages.hello'', [''name'' => $n])',
      Data), 'a directive escapes as well');
    CheckEquals('ko_KR', RenderText('{{ app()->getLocale() }}', Data), 'the language in a view');
    Lang.SetLocale('');
    try
      Lang.SetLocale('../../etc');
      Check(False, 'a path is no language');
    except
      on E: EParavel do Inc(Checks);
    end;
    Route.Get('/lang/hello', SayHello).Middleware(['locale:en,ko']);
    CheckEquals('en Hello, Kim!', Hello(''), 'the first language');
    CheckEquals('ko kim 님, 안녕하세요', Hello('Accept-Language: fr, ko-KR;q=0.9, en;q=0.8'),
      'the one that the browser wants');
    CheckEquals('en', Lang.Locale, 'only for that request');
  finally
    Scope.Free;
  end;
end;

procedure TestValidation;
var
  Scope: TScope;
  Input: TData;

  { Which rule is wrong for the input, by its message }
  function Errors(const Rules: array of string; const Json: string): string;
  begin
    Input := ParseJson(Json);
    Result := '';
    try
      ValidateData(Input, Rules);
    except
      on E: EValidation do Result := E.Message;
    end;
  end;

  { Good and wrong values of a rule for one field, separated by spaces }
  procedure Rule(const Text, Good, Wrong: string);
  var
    Value: string;
  begin
    for Value in SplitText(Good, ' ') do
      if Value <> '' then
        CheckEquals('', Errors(['v', Text], '{"v":' + Value + '}'), Text + ' for ' + Value);
    for Value in SplitText(Wrong, ' ') do
      if Value <> '' then
        Check(Errors(['v', Text], '{"v":' + Value + '}') <> '', Text + ' has to refuse ' + Value);
  end;

  { The same with the whole input }
  procedure Whole(const Text, Good, Wrong: string);
  begin
    if Good <> '' then
      CheckEquals('', Errors(['v', Text], Good), Text + ' for ' + Good);
    if Wrong <> '' then
      Check(Errors(['v', Text], Wrong) <> '', Text + ' has to refuse ' + Wrong);
  end;

  function Order(const Body, Header: string): TServerReply;
  begin
    Result := Application.Handle('POST', '/api/orders', Body, 'application/json', '', Header);
  end;

var
  Reply: TServerReply;
begin
  Scope := TScope.Create;
  try
    Rule('ascii', '"abc!"', '"한글"');
    Rule('lowercase', '"abc" "é"', '"aBc" "É"');
    Rule('uppercase', '"ABC1"', '"aBC"');
    Rule('hex_color', '"#fff" "#A0b1C2"', '"fff" "#ff" "#ggg"');
    Rule('mac_address', '"00:1A:2b:3c:4d:5e" "001a.2b3c.4d5e"', '"00:1A:2b" "00-1A:2b:3c:4d:5e"');
    Rule('ulid', '"01ARZ3NDEKTSV4RRFFQ69G5FAV"', '"01ARZ3NDEKTSV4RRFFQ69G5FA" "I1ARZ3NDEKTSV4RRFFQ69G5FAV"');
    Rule('ipv4', '"1.2.3.4"', '"::1" "1.2.3"');
    Rule('ipv6', '"::1"', '"1.2.3.4"');
    Rule('timezone', '"UTC" "Asia/Seoul"', '"Asia/Nowhere" "../passwd" "/etc/passwd"');
    Rule('min_digits:3', '"123" 1234', '"12" "abc"');
    Rule('max_digits:3', '"123" 1', '1234');
    Rule('multiple_of:0.1', '0.3 5', '0.35 "x"');
    Rule('decimal:2', '"1.25" "-0.10"', '"1.2" "1" "1e2" "x"');
    Rule('decimal:1,3', '"1.2" "1.234"', '"1" "1.2345"');
    Rule('declined', '"no" "0" false', '"yes" 1 true "x"');
    Rule('accepted', '"yes" 1 true', '"no" 0 false ""');
    Rule('date_format:Y-m-d', '"2026-02-28"', '"2026-02-30" "2026-2-28" "26-02-28" "2026-02-28x"');
    Rule('date_format:H:i', '"09:30"', '"9:30" "24:10" "09:61"');
    Rule('date_format:d/m/y,D', '"01/02/26"', '"2026-01-01"');
    Rule('date_equals:2026-01-02', '"2026-01-02"', '"2026-01-03"');
    Rule('doesnt_start_with:a,b', '"cab"', '"abc" "bcd"');
    Rule('doesnt_end_with:a,b', '"abc"', '"cba" "ab"');
    Rule('password:8,letters,mixed,numbers,symbols', '"Abcdef1!"',
      '"Abc1!" "abcdef1!" "Abcdefg!" "Abcdefg1"');
    Rule('list', '[1,2]', '{"a":1} 5');
    Rule('array:a,b', '{"a":1}', '{"a":1,"c":2}');
    Rule('required_array_keys:a,b', '{"a":1,"b":2,"c":3}', '{"a":1}');
    Rule('in_array_keys:a,b', '{"a":1,"c":3}', '{"c":1}');
    Rule('contains:1,x', '[1,"x",3]', '[1] "x"');
    Rule('doesnt_contain:1,x', '[2,3]', '[1,2] [5,"x"]');

    Whole('in_array:list.*', '{"v":2,"list":[1,2]}', '{"v":3,"list":[1,2]}');
    Whole('accepted_if:a,1', '{"v":"no","a":2}', '{"v":"no","a":1}');
    Whole('accepted_if:a,1', '{"v":"yes","a":1}', '{"a":1}');
    Whole('declined_if:a,1', '{"v":"no","a":1}', '{"v":"yes","a":1}');
    Whole('filled', '{}', '{"v":""}');
    Whole('present', '{"v":""}', '{}');
    Whole('present_if:a,1', '{"a":2}', '{"a":1}');
    Whole('present_unless:a,1', '{"a":1}', '{"a":2}');
    Whole('present_with:a', '{"b":1}', '{"a":1}');
    Whole('present_with_all:a,b', '{"a":1}', '{"a":1,"b":1}');
    Whole('missing', '{}', '{"v":""}');
    Whole('missing_if:a,1', '{"v":1,"a":2}', '{"v":1,"a":1}');
    Whole('missing_unless:a,1', '{"v":1,"a":1}', '{"v":1,"a":2}');
    Whole('missing_with:a', '{"v":1}', '{"v":1,"a":1}');
    Whole('missing_with_all:a,b', '{"v":1,"a":1}', '{"v":1,"a":1,"b":1}');
    Whole('prohibited_if:a,1', '{"v":1,"a":2}', '{"v":1,"a":1}');
    Whole('prohibited_if:a,1', '{"v":"","a":1}', '');
    Whole('prohibited_unless:a,1', '{"v":1,"a":1}', '{"v":1,"a":2}');
    Whole('prohibited_if_accepted:a', '{"v":1,"a":"no"}', '{"v":1,"a":"yes"}');
    Whole('prohibited_if_declined:a', '{"v":1,"a":"yes"}', '{"v":1,"a":"no"}');
    Whole('prohibits:a', '{"v":1}', '{"v":1,"a":1}');
    Whole('required_unless:a,1,2', '{"a":2}', '{"a":3}');
    Whole('required_unless:a,null', '{}', '{"a":3}');
    Whole('required_with_all:a,b', '{"a":1}', '{"a":1,"b":1}');
    Whole('required_without_all:a,b', '{"a":1}', '{}');
    Whole('required_if:a,true', '{"a":false}', '{"a":true}');
    Whole('required_if_accepted:a', '{"a":"off"}', '{"a":"on"}');
    Whole('required_if_declined:a', '{"a":"on"}', '{"a":"off"}');

    Check(not ValidateData(ParseJson('{"v":1,"a":1}'), ['v', 'exclude_if:a,1', 'a', 'integer']).Has('v'),
      'exclude_if');
    Check(ValidateData(ParseJson('{"v":1,"a":2}'), ['v', 'exclude_if:a,1']).Has('v'), 'not excluded');
    Check(not ValidateData(ParseJson('{"v":1}'), ['v', 'exclude_without:a|string']).Has('v'),
      'without a field');
    CheckEquals('', Errors(['i.*.id', 'distinct'], '{"i":[{"id":1},{"id":2}]}'), 'distinct');
    CheckHas('duplicate', Errors(['i.*.id', 'distinct'], '{"i":[{"id":1},{"id":1}]}'), 'doubles');
    CheckHas('duplicate', Errors(['i.*', 'distinct:ignore_case'], '{"i":["a","A"]}'), 'in any case');
    CheckEquals('', Errors(['i.*.b', 'required_with:i.*.a'], '{"i":[{"a":1,"b":1},{"c":1}]}'),
      'a field of the same item');
    CheckHas('required', Errors(['i.*.b', 'required_with:i.*.a'], '{"i":[{"a":1,"b":1},{"a":1}]}'),
      'which needs the other one');

    { Messages }
    CheckEquals('The end day is required when start day is present.',
      Errors(['end_day', 'required_with:start_day'], '{"start_day":1}'), 'the name of the other field');
    CheckEquals('The v must be between 1 and 3.', Errors(['v', 'integer|between:1,3'], '{"v":4}'),
      'an older message');
    CheckEquals('The v field is prohibited when a is 1.', StringReplace(
      Errors(['v', 'prohibited_if:a,1'], '{"v":1,"a":1}'), 'The v is', 'The v field is', []), 'if');
    Lang.SetLocale('ko');
    SaveText(BasePath('lang/ko/validation.json'), '{"required":":attribute을(를) 적어 주세요.",' +
      '"attributes":{"title":"제목"},"custom":{"title":{"max":"제목이 깁니다(:max)."}}}');
    CheckEquals('제목을(를) 적어 주세요.', Errors(['title', 'required'], '{}'), 'a message of the program');
    CheckEquals('제목이 깁니다(2).', Errors(['title', 'max:2'], '{"title":"abc"}'), 'for one field');
    CheckEquals('v 항목은 소문자여야 합니다.', Errors(['v', 'lowercase'], '{"v":"A"}'), 'in Korean');
    Lang.SetLocale('');
    DeleteFile(BasePath('lang/ko/validation.json'));

    { The database }
    DB.Statement('delete from `countries`');
    Table('countries').Core.Insert(Pairs(['name', 'Korea']));
    Rule('exists:countries,name', '"Korea" ["Korea"]', '"Japan" ["Korea","Japan"]');
    Rule('exists:countries,name,created_at,NULL', '"Korea"', '');
    Rule('exists:countries,name,created_at,NOT_NULL', '', '"Korea"');
    Rule('unique:countries,name', '"Japan"', '"Korea"');
    Rule('unique:countries,name,NULL,id,name,!Korea', '"Korea"', '');
    Rule('exists:second.notes,text', '"one"', '"two"');

    { A form with its rules }
    Route.Post('/api/orders', StoreOrder).Middleware(['api']);
    Reply := Order('{"code":"ab","from":1,"until":2,"more":3}', '');
    CheckEquals('{"code":"AB","from":1,"until":2}', Reply.Body, 'the input that was checked');
    Reply.Free;
    Reply := Order('{"from":3,"until":2}', '');
    CheckEquals(422, Reply.Status, 'wrong input');
    CheckHas('No code.', Reply.Body, 'its own message');
    CheckHas('It ends before', Reply.Body, 'and its own check');
    Reply.Free;
    Reply := Order('{"code":"ab"}', 'X-Key: bad');
    CheckEquals(403, Reply.Status, 'not allowed');
    Reply.Free;
  finally
    Scope.Free;
  end;
end;

end.
