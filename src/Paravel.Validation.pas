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
{ The same without an exception: the messages go to Errors. }
function CheckData(const Input: TData; const Rules, Messages: array of string;
  Errors: TErrorBag): TData;

procedure RegisterRule(const Name: string; Rule: TRule);
{ The usual message of a rule in the language of the request: from lang/ko/validation.json, or
  the one that Paravel has }
function RuleMessage(const Name: string): string;

implementation

uses
  StrUtils, Math, DateUtils, Character, RegExpr, Paravel.Platform,
  {$ifdef WINDOWS}Paravel.TimeZones, {$endif}Paravel.Database, Paravel.Lang;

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
  Texts: array[0..132] of TText = (
    (Name: 'accepted'; English: 'The :attribute must be accepted.';
      Korean: ':attribute 항목에 동의해야 합니다.'),
    (Name: 'accepted_if'; English: 'The :attribute must be accepted when :other is :value.';
      Korean: ':other 항목이 :value이면 :attribute 항목에 동의해야 합니다.'),
    (Name: 'active_url'; English: 'The :attribute must be a valid URL.';
      Korean: ':attribute 항목은 있는 주소여야 합니다.'),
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
    (Name: 'array_keys'; English: 'The :attribute must only have these keys: :values.';
      Korean: ':attribute 항목에는 다음 키만 쓸 수 있습니다: :values'),
    (Name: 'ascii'; English: 'The :attribute must only contain single-byte characters.';
      Korean: ':attribute 항목에는 영문자와 숫자, 기호만 쓸 수 있습니다.'),
    (Name: 'before'; English: 'The :attribute must be a date before :0.';
      Korean: ':attribute 항목은 :0 이전의 날짜여야 합니다.'),
    (Name: 'before_or_equal'; English: 'The :attribute must be a date before or equal to :0.';
      Korean: ':attribute 항목은 :0이거나 그 이전의 날짜여야 합니다.'),
    (Name: 'between.array'; English: 'The :attribute must have between :0 and :1 items.';
      Korean: ':attribute 항목은 :0개에서 :1개 사이여야 합니다.'),
    (Name: 'between.file'; English: 'The :attribute must be between :0 and :1 kilobytes.';
      Korean: ':attribute 파일은 :0KB에서 :1KB 사이여야 합니다.'),
    (Name: 'between.numeric'; English: 'The :attribute must be between :0 and :1.';
      Korean: ':attribute 항목은 :0에서 :1 사이여야 합니다.'),
    (Name: 'between.string'; English: 'The :attribute must be between :0 and :1 characters.';
      Korean: ':attribute 항목은 :0자에서 :1자 사이여야 합니다.'),
    (Name: 'boolean'; English: 'The :attribute must be true or false.';
      Korean: ':attribute 항목은 참이나 거짓이어야 합니다.'),
    (Name: 'confirmed'; English: 'The :attribute confirmation does not match.';
      Korean: ':attribute 확인 값이 맞지 않습니다.'),
    (Name: 'contains'; English: 'The :attribute is missing a required value.';
      Korean: ':attribute 항목에 꼭 있어야 하는 값이 없습니다.'),
    (Name: 'current_password'; English: 'The password is incorrect.';
      Korean: '비밀번호가 맞지 않습니다.'),
    (Name: 'date'; English: 'The :attribute must be a valid date.';
      Korean: ':attribute 항목은 올바른 날짜여야 합니다.'),
    (Name: 'date_equals'; English: 'The :attribute must be a date equal to :date.';
      Korean: ':attribute 항목은 :date과 같은 날짜여야 합니다.'),
    (Name: 'date_format'; English: 'The :attribute must match the format :format.';
      Korean: ':attribute 항목은 :format 형식이어야 합니다.'),
    (Name: 'decimal'; English: 'The :attribute must have :decimal decimal places.';
      Korean: ':attribute 항목은 소수점 아래 :decimal자리여야 합니다.'),
    (Name: 'declined'; English: 'The :attribute must be declined.';
      Korean: ':attribute 항목은 거절해야 합니다.'),
    (Name: 'declined_if'; English: 'The :attribute must be declined when :other is :value.';
      Korean: ':other 항목이 :value이면 :attribute 항목은 거절해야 합니다.'),
    (Name: 'different'; English: 'The :attribute and :0 must be different.';
      Korean: ':attribute 항목은 :0 항목과 달라야 합니다.'),
    (Name: 'digits'; English: 'The :attribute must be :0 digits.';
      Korean: ':attribute 항목은 숫자 :0자리여야 합니다.'),
    (Name: 'digits_between'; English: 'The :attribute must be between :0 and :1 digits.';
      Korean: ':attribute 항목은 숫자 :0자리에서 :1자리 사이여야 합니다.'),
    (Name: 'dimensions'; English: 'The :attribute has invalid image dimensions.';
      Korean: ':attribute 이미지의 크기가 올바르지 않습니다.'),
    (Name: 'distinct'; English: 'The :attribute has a duplicate value.';
      Korean: ':attribute 항목에 같은 값이 있습니다.'),
    (Name: 'doesnt_contain';
      English: 'The :attribute must not contain any of the following: :values.';
      Korean: ':attribute 항목에는 다음 값이 있으면 안 됩니다: :values'),
    (Name: 'doesnt_end_with';
      English: 'The :attribute must not end with one of the following: :values.';
      Korean: ':attribute 항목은 다음 중 하나로 끝나면 안 됩니다: :values'),
    (Name: 'doesnt_start_with';
      English: 'The :attribute must not start with one of the following: :values.';
      Korean: ':attribute 항목은 다음 중 하나로 시작하면 안 됩니다: :values'),
    (Name: 'email'; English: 'The :attribute must be a valid email address.';
      Korean: ':attribute 항목은 올바른 이메일 주소여야 합니다.'),
    (Name: 'ends_with'; English: 'The :attribute must end with one of the following: :all.';
      Korean: ':attribute 항목은 다음 중 하나로 끝나야 합니다: :all'),
    (Name: 'exists'; English: 'The selected :attribute is invalid.';
      Korean: '선택한 :attribute 항목이 없습니다.'),
    (Name: 'extensions';
      English: 'The :attribute must have one of the following extensions: :values.';
      Korean: ':attribute 파일의 확장자는 다음 중 하나여야 합니다: :values'),
    (Name: 'file'; English: 'The :attribute must be a file.';
      Korean: ':attribute 항목은 파일이어야 합니다.'),
    (Name: 'filled'; English: 'The :attribute must have a value.';
      Korean: ':attribute 항목은 값이 있어야 합니다.'),
    (Name: 'gt'; English: 'The :attribute must be greater than :0.';
      Korean: ':attribute 항목은 :0보다 커야 합니다.'),
    (Name: 'gte'; English: 'The :attribute must be greater than or equal to :0.';
      Korean: ':attribute 항목은 :0 이상이어야 합니다.'),
    (Name: 'hex_color'; English: 'The :attribute must be a valid hexadecimal color.';
      Korean: ':attribute 항목은 올바른 16진수 색이어야 합니다.'),
    (Name: 'image'; English: 'The :attribute must be an image.';
      Korean: ':attribute 항목은 이미지여야 합니다.'),
    (Name: 'in'; English: 'The selected :attribute is invalid.';
      Korean: '선택한 :attribute 항목이 올바르지 않습니다.'),
    (Name: 'in_array'; English: 'The :attribute must exist in :other.';
      Korean: ':attribute 항목은 :other 항목에 있는 값이어야 합니다.'),
    (Name: 'in_array_keys';
      English: 'The :attribute must contain at least one of the following keys: :values.';
      Korean: ':attribute 항목에는 다음 키 중 하나가 있어야 합니다: :values'),
    (Name: 'inspected.active_content'; English: 'The :attribute has macros, scripts or other files in it.';
      Korean: ':attribute 파일에 매크로나 스크립트, 다른 파일이 들어 있습니다.'),
    (Name: 'inspected.bad_name'; English: 'The :attribute has files with names that are not allowed.';
      Korean: ':attribute 파일 안에 쓸 수 없는 이름의 파일이 있습니다.'),
    (Name: 'inspected.broken'; English: 'The :attribute is damaged.';
      Korean: ':attribute 파일이 손상되었습니다.'),
    (Name: 'inspected.empty'; English: 'The :attribute is empty.';
      Korean: ':attribute 파일이 비어 있습니다.'),
    (Name: 'inspected.encrypted'; English: 'The :attribute has a password.';
      Korean: ':attribute 파일에 암호가 걸려 있습니다.'),
    (Name: 'inspected.hidden_data'; English: 'The :attribute has another file hidden in it.';
      Korean: ':attribute 파일에 다른 파일이 숨어 있습니다.'),
    (Name: 'inspected.interrupted'; English: 'The upload of the :attribute was interrupted. Try again.';
      Korean: ':attribute 파일을 올리다가 끊겼습니다. 다시 올려 주세요.'),
    (Name: 'inspected.not_allowed'; English: 'The :attribute has a type that is not allowed.';
      Korean: ':attribute 파일은 받지 않는 형식입니다.'),
    (Name: 'inspected.not_stored'; English: 'The :attribute could not be stored. Try again later.';
      Korean: ':attribute 파일을 저장하지 못했습니다. 나중에 다시 올려 주세요.'),
    (Name: 'inspected.too_large'; English: 'The :attribute is too large.';
      Korean: ':attribute 파일이 너무 큽니다.'),
    (Name: 'inspected.unavailable'; English: 'The :attribute could not be checked. Try again later.';
      Korean: ':attribute 파일을 검사하지 못했습니다. 나중에 다시 올려 주세요.'),
    (Name: 'inspected.unreadable'; English: 'The :attribute cannot be read.';
      Korean: ':attribute 파일을 읽을 수 없습니다.'),
    (Name: 'inspected.unsupported'; English: 'The :attribute has a type that is not allowed.';
      Korean: ':attribute 파일은 받을 수 없는 형식입니다.'),
    (Name: 'integer'; English: 'The :attribute must be an integer.';
      Korean: ':attribute 항목은 정수여야 합니다.'),
    (Name: 'ip'; English: 'The :attribute must be a valid IP address.';
      Korean: ':attribute 항목은 올바른 IP 주소여야 합니다.'),
    (Name: 'ipv4'; English: 'The :attribute must be a valid IPv4 address.';
      Korean: ':attribute 항목은 올바른 IPv4 주소여야 합니다.'),
    (Name: 'ipv6'; English: 'The :attribute must be a valid IPv6 address.';
      Korean: ':attribute 항목은 올바른 IPv6 주소여야 합니다.'),
    (Name: 'json'; English: 'The :attribute must be a valid JSON string.';
      Korean: ':attribute 항목은 올바른 JSON이어야 합니다.'),
    (Name: 'list'; English: 'The :attribute must be a list.';
      Korean: ':attribute 항목은 순서 있는 목록이어야 합니다.'),
    (Name: 'lowercase'; English: 'The :attribute must be lowercase.';
      Korean: ':attribute 항목은 소문자여야 합니다.'),
    (Name: 'lt'; English: 'The :attribute must be less than :0.';
      Korean: ':attribute 항목은 :0보다 작아야 합니다.'),
    (Name: 'lte'; English: 'The :attribute must be less than or equal to :0.';
      Korean: ':attribute 항목은 :0 이하여야 합니다.'),
    (Name: 'mac_address'; English: 'The :attribute must be a valid MAC address.';
      Korean: ':attribute 항목은 올바른 MAC 주소여야 합니다.'),
    (Name: 'max.array'; English: 'The :attribute must not have more than :0 items.';
      Korean: ':attribute 항목은 :0개를 넘을 수 없습니다.'),
    (Name: 'max.file'; English: 'The :attribute must not be greater than :0 kilobytes.';
      Korean: ':attribute 파일은 :0KB를 넘을 수 없습니다.'),
    (Name: 'max.numeric'; English: 'The :attribute must not be greater than :0.';
      Korean: ':attribute 항목은 :0보다 클 수 없습니다.'),
    (Name: 'max.string'; English: 'The :attribute must not be greater than :0 characters.';
      Korean: ':attribute 항목은 :0자를 넘을 수 없습니다.'),
    (Name: 'max_digits'; English: 'The :attribute must not have more than :max digits.';
      Korean: ':attribute 항목은 숫자 :max자리를 넘을 수 없습니다.'),
    (Name: 'mimes'; English: 'The :attribute must be a file of type: :all.';
      Korean: ':attribute 파일은 다음 형식이어야 합니다: :all'),
    (Name: 'mimetypes'; English: 'The :attribute must be a file of type: :values.';
      Korean: ':attribute 파일은 다음 형식이어야 합니다: :values'),
    (Name: 'min.array'; English: 'The :attribute must have at least :0 items.';
      Korean: ':attribute 항목은 :0개 이상이어야 합니다.'),
    (Name: 'min.file'; English: 'The :attribute must be at least :0 kilobytes.';
      Korean: ':attribute 파일은 :0KB 이상이어야 합니다.'),
    (Name: 'min.numeric'; English: 'The :attribute must be at least :0.';
      Korean: ':attribute 항목은 :0 이상이어야 합니다.'),
    (Name: 'min.string'; English: 'The :attribute must be at least :0 characters.';
      Korean: ':attribute 항목은 :0자 이상이어야 합니다.'),
    (Name: 'min_digits'; English: 'The :attribute must have at least :min digits.';
      Korean: ':attribute 항목은 숫자 :min자리 이상이어야 합니다.'),
    (Name: 'missing'; English: 'The :attribute must be missing.';
      Korean: ':attribute 항목은 보낼 수 없습니다.'),
    (Name: 'missing_if'; English: 'The :attribute must be missing when :other is :value.';
      Korean: ':other 항목이 :value이면 :attribute 항목은 보낼 수 없습니다.'),
    (Name: 'missing_unless'; English: 'The :attribute must be missing unless :other is :rest.';
      Korean: ':other 항목이 :rest일 때만 :attribute 항목을 보낼 수 있습니다.'),
    (Name: 'missing_with'; English: 'The :attribute must be missing when :values is present.';
      Korean: ':values 항목이 있으면 :attribute 항목은 보낼 수 없습니다.'),
    (Name: 'missing_with_all'; English: 'The :attribute must be missing when :values are present.';
      Korean: ':values 항목이 모두 있으면 :attribute 항목은 보낼 수 없습니다.'),
    (Name: 'multiple_of'; English: 'The :attribute must be a multiple of :value.';
      Korean: ':attribute 항목은 :value의 배수여야 합니다.'),
    (Name: 'not_in'; English: 'The selected :attribute is invalid.';
      Korean: '선택한 :attribute 항목이 올바르지 않습니다.'),
    (Name: 'not_regex'; English: 'The :attribute format is invalid.';
      Korean: ':attribute 항목의 형식이 올바르지 않습니다.'),
    (Name: 'numeric'; English: 'The :attribute must be a number.';
      Korean: ':attribute 항목은 숫자여야 합니다.'),
    (Name: 'password.length'; English: 'The :attribute must be at least :min characters.';
      Korean: ':attribute 항목은 :min자 이상이어야 합니다.'),
    (Name: 'password.letters'; English: 'The :attribute must contain at least one letter.';
      Korean: ':attribute 항목에는 글자가 하나 이상 있어야 합니다.'),
    (Name: 'password.mixed';
      English: 'The :attribute must contain at least one uppercase and one lowercase letter.';
      Korean: ':attribute 항목에는 대문자와 소문자가 하나 이상 있어야 합니다.'),
    (Name: 'password.numbers'; English: 'The :attribute must contain at least one number.';
      Korean: ':attribute 항목에는 숫자가 하나 이상 있어야 합니다.'),
    (Name: 'password.symbols'; English: 'The :attribute must contain at least one symbol.';
      Korean: ':attribute 항목에는 기호가 하나 이상 있어야 합니다.'),
    (Name: 'present'; English: 'The :attribute must be present.';
      Korean: ':attribute 항목을 보내야 합니다.'),
    (Name: 'present_if'; English: 'The :attribute must be present when :other is :value.';
      Korean: ':other 항목이 :value이면 :attribute 항목을 보내야 합니다.'),
    (Name: 'present_unless'; English: 'The :attribute must be present unless :other is :rest.';
      Korean: ':other 항목이 :rest가 아니면 :attribute 항목을 보내야 합니다.'),
    (Name: 'present_with'; English: 'The :attribute must be present when :values is present.';
      Korean: ':values 항목이 있으면 :attribute 항목을 보내야 합니다.'),
    (Name: 'present_with_all'; English: 'The :attribute must be present when :values are present.';
      Korean: ':values 항목이 모두 있으면 :attribute 항목을 보내야 합니다.'),
    (Name: 'prohibited'; English: 'The :attribute is prohibited.';
      Korean: ':attribute 항목은 쓸 수 없습니다.'),
    (Name: 'prohibited_if'; English: 'The :attribute is prohibited when :other is :value.';
      Korean: ':other 항목이 :value이면 :attribute 항목은 쓸 수 없습니다.'),
    (Name: 'prohibited_if_accepted';
      English: 'The :attribute is prohibited when :other is accepted.';
      Korean: ':other 항목에 동의하면 :attribute 항목은 쓸 수 없습니다.'),
    (Name: 'prohibited_if_declined';
      English: 'The :attribute is prohibited when :other is declined.';
      Korean: ':other 항목을 거절하면 :attribute 항목은 쓸 수 없습니다.'),
    (Name: 'prohibited_unless'; English: 'The :attribute is prohibited unless :other is in :rest.';
      Korean: ':other 항목이 :rest일 때만 :attribute 항목을 쓸 수 있습니다.'),
    (Name: 'prohibits'; English: 'The :attribute prohibits :values from being present.';
      Korean: ':attribute 항목이 있으면 :values 항목은 쓸 수 없습니다.'),
    (Name: 'regex'; English: 'The :attribute format is invalid.';
      Korean: ':attribute 항목의 형식이 올바르지 않습니다.'),
    (Name: 'required'; English: 'The :attribute is required.';
      Korean: ':attribute 항목은 필수입니다.'),
    (Name: 'required_array_keys'; English: 'The :attribute must contain entries for: :values.';
      Korean: ':attribute 항목에는 다음 키가 있어야 합니다: :values'),
    (Name: 'required_if'; English: 'The :attribute is required when :0 is :1.';
      Korean: ':0 항목이 :1이면 :attribute 항목은 필수입니다.'),
    (Name: 'required_if_accepted'; English: 'The :attribute is required when :other is accepted.';
      Korean: ':other 항목에 동의하면 :attribute 항목은 필수입니다.'),
    (Name: 'required_if_declined'; English: 'The :attribute is required when :other is declined.';
      Korean: ':other 항목을 거절하면 :attribute 항목은 필수입니다.'),
    (Name: 'required_unless'; English: 'The :attribute is required unless :other is in :rest.';
      Korean: ':other 항목이 :rest가 아니면 :attribute 항목은 필수입니다.'),
    (Name: 'required_with'; English: 'The :attribute is required when :all is present.';
      Korean: ':all 항목이 있으면 :attribute 항목은 필수입니다.'),
    (Name: 'required_with_all'; English: 'The :attribute is required when :values are present.';
      Korean: ':values 항목이 모두 있으면 :attribute 항목은 필수입니다.'),
    (Name: 'required_without'; English: 'The :attribute is required when :all is not present.';
      Korean: ':all 항목이 없으면 :attribute 항목은 필수입니다.'),
    (Name: 'required_without_all';
      English: 'The :attribute is required when none of :values are present.';
      Korean: ':values 항목이 모두 없으면 :attribute 항목은 필수입니다.'),
    (Name: 'same'; English: 'The :attribute and :0 must match.';
      Korean: ':attribute 항목과 :0 항목이 같아야 합니다.'),
    (Name: 'size.array'; English: 'The :attribute must contain :0 items.';
      Korean: ':attribute 항목은 :0개여야 합니다.'),
    (Name: 'size.file'; English: 'The :attribute must be :0 kilobytes.';
      Korean: ':attribute 파일은 :0KB여야 합니다.'),
    (Name: 'size.numeric'; English: 'The :attribute must be :0.';
      Korean: ':attribute 항목은 :0이어야 합니다.'),
    (Name: 'size.string'; English: 'The :attribute must be :0 characters.';
      Korean: ':attribute 항목은 :0자여야 합니다.'),
    (Name: 'starts_with'; English: 'The :attribute must start with one of the following: :all.';
      Korean: ':attribute 항목은 다음 중 하나로 시작해야 합니다: :all'),
    (Name: 'string'; English: 'The :attribute must be a string.';
      Korean: ':attribute 항목은 문자열이어야 합니다.'),
    (Name: 'timezone'; English: 'The :attribute must be a valid timezone.';
      Korean: ':attribute 항목은 올바른 시간대여야 합니다.'),
    (Name: 'ulid'; English: 'The :attribute must be a valid ULID.';
      Korean: ':attribute 항목은 올바른 ULID여야 합니다.'),
    (Name: 'unique'; English: 'The :attribute has already been taken.';
      Korean: ':attribute 항목은 이미 쓰이고 있습니다.'),
    (Name: 'uppercase'; English: 'The :attribute must be uppercase.';
      Korean: ':attribute 항목은 대문자여야 합니다.'),
    (Name: 'url'; English: 'The :attribute must be a valid URL.';
      Korean: ':attribute 항목은 올바른 URL이어야 합니다.'),
    (Name: 'uuid'; English: 'The :attribute must be a valid UUID.';
      Korean: ':attribute 항목은 올바른 UUID여야 합니다.'),
    (Name: 'more'; English: ' (and :0 more errors)'; Korean: ' (오류 :0개 더 있음)'));

var
  Custom: TStringList;

function RuleMessage(const Name: string): string;
var
  I: Integer;
  Text: TData;
begin
  Text := Lang.Find('validation.' + Name);
  if Text.Kind = dkString then
    Exit(Text.AsString);
  for I := 0 to High(Texts) do
    if Texts[I].Name = Name then
      if Copy(Lang.Locale, 1, 2) = 'ko' then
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
    Text := Text + StringReplace(RuleMessage('more'), ':0', IntToStr(More), []);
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

{ unique:table,column,except,column of except,column,value and exists:table,column,column,value }
function RowExists(const Value: TData; const Call: TRuleCall; const Field: string;
  Exclude: Boolean): Boolean;
var
  Sql, Column, Name, Connection: string;
  Values: TDataArray;
  I: Integer;
begin
  if Length(Call.Args) = 0 then
    raise EParavel.CreateFmt('The rule %s needs a table.', [Call.Name]);
  Column := Copy(Field, RPos('.', Field) + 1, MaxInt);
  if (Length(Call.Args) > 1) and (Call.Args[1] <> '') then
    Column := Call.Args[1];
  { reports.users is the table users of the connection reports. }
  Name := Trim(Call.Args[0]);
  Connection := Copy(Name, 1, Pos('.', Name) - 1);
  if (Connection <> '') and (Env('DB_' + UpperCase(Connection) + '_CONNECTION') <> '') then
    Delete(Name, 1, Length(Connection) + 1)
  else
    Connection := '';
  Sql := 'select 1 from ' + QuoteName(Name) + ' where ' + QuoteName(Trim(Column)) + ' = ?';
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
  { More conditions: exists:users,id,role,admin,deleted_at,NULL }
  I := IfThen(Exclude, 4, 2);
  while I < High(Call.Args) do
  begin
    Column := QuoteName(Trim(Call.Args[I]));
    Name := Trim(Call.Args[I + 1]);
    if SameText(Name, 'NULL') then
      Sql := Sql + ' and ' + Column + ' is null'
    else if SameText(Name, 'NOT_NULL') then
      Sql := Sql + ' and ' + Column + ' is not null'
    else
    begin
      Sql := Sql + ' and ' + Column + IfThen(StartsWith('!', Name), ' <> ?', ' = ?');
      SetLength(Values, Length(Values) + 1);
      Values[High(Values)] := Copy(Name, IfThen(StartsWith('!', Name), 2, 1), MaxInt);
    end;
    Inc(I, 2);
  end;
  Result := Length(DB.Connection(Connection).Select(Sql + ' limit 1', Values)) > 0;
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

{ Whether the field was in the input at all. Has looks at one level only. }
function WasSent(const Input: TData; const Path: string): Boolean;
var
  Dot: Integer;
begin
  Dot := RPos('.', Path);
  if Dot = 0 then
    Result := Input.Has(Path)
  else
    Result := Input.Get(Copy(Path, 1, Dot - 1)).Has(Copy(Path, Dot + 1, MaxInt));
end;

{ Every word stands for a value that boxes and lists send. }
function MeansYes(const Value: TData): Boolean;
begin
  Result := (Value.Kind = dkBoolean) and Value.AsBoolean or
    (IndexStr(Value.AsString, ['1', 'true', 'on', 'yes']) >= 0);
end;

function MeansNo(const Value: TData): Boolean;
begin
  Result := (Value.Kind = dkBoolean) and not Value.AsBoolean or
    (IndexStr(Value.AsString, ['0', 'false', 'off', 'no']) >= 0);
end;

{ A value of the input, and one that stands in a rule }
function SameAsText(const Value: TData; const Text: string): Boolean;
begin
  if Value.Kind = dkBoolean then
    Result := IndexStr(Text, ['true', '1']) >= 0
  else if Value.IsNull then
    Result := SameText(Text, 'null')
  else
    Exit(Value.AsString = Text);
  if (Value.Kind = dkBoolean) and not Value.AsBoolean then
    Result := IndexStr(Text, ['false', '0']) >= 0;
end;

{ Whether a rule such as required_if counts here. Base is required, and the rule can be
  required itself. For present and others it is enough that a field was sent, but required
  looks for a value in it. }
function Applies(const Call: TRuleCall; const Base: string; const Input: TData;
  NeedValue: Boolean): Boolean;
var
  Rest: string;
  I, Found: Integer;
begin
  if Call.Name = Base then Exit(True);
  Result := False;
  if not StartsWith(Base + '_', Call.Name) then Exit;
  Rest := Copy(Call.Name, Length(Base) + 2, MaxInt);
  if (Rest = 'if') or (Rest = 'unless') then
  begin
    for I := 1 to High(Needed(Call, 2)) do
      Result := Result or SameAsText(Input.Get(Trim(Call.Args[0])), Trim(Call.Args[I]));
    if Rest = 'unless' then
      Result := not Result;
    Exit;
  end;
  if Rest = 'if_accepted' then
    Exit(MeansYes(Input.Get(Needed(Call, 1)[0])));
  if Rest = 'if_declined' then
    Exit(MeansNo(Input.Get(Needed(Call, 1)[0])));
  Found := 0;
  for I := 0 to High(Call.Args) do
    if NeedValue and not IsEmpty(Input.Get(Trim(Call.Args[I]))) or
      not NeedValue and WasSent(Input, Trim(Call.Args[I])) then
      Inc(Found);
  if Rest = 'with' then
    Result := Found > 0
  else if Rest = 'with_all' then
    Result := Found = Length(Call.Args)
  else if Rest = 'without' then
    Result := Found < Length(Call.Args)
  else if Rest = 'without_all' then
    Result := Found = 0;
end;

{ A date in exactly this form, with the letters of FormatDate }
function HasDateFormat(const S, Format: string): Boolean;
const
  Months = 'janfebmaraprmayjunjulaugsepoctnovdec';
var
  Year, Month, Day, Hour, Minute, Second, At, I: Integer;
  Afternoon: Boolean;
  Time: TDateTime;

  function Number(Most: Integer): Integer;
  begin
    Result := 0;
    while (Most > 0) and (At <= Length(S)) and (S[At] in ['0'..'9']) do
    begin
      Result := Result * 10 + Ord(S[At]) - Ord('0');
      Inc(At);
      Dec(Most);
    end;
  end;

  procedure Word;
  begin
    while (At <= Length(S)) and (S[At] in ['a'..'z', 'A'..'Z']) do
      Inc(At);
  end;

begin
  Year := 2000;
  Month := 1;
  Day := 1;
  Hour := 0;
  Minute := 0;
  Second := 0;
  Afternoon := False;
  At := 1;
  I := 1;
  while I <= Length(Format) do
  begin
    case Format[I] of
      'Y': Year := Number(4);
      'y': Year := 2000 + Number(2);
      'm', 'n': Month := Number(2);
      'd', 'j': Day := Number(2);
      'H', 'G', 'h', 'g': Hour := Number(2);
      'i': Minute := Number(2);
      's': Second := Number(2);
      'A', 'a':
        begin
          Afternoon := SameText(Copy(S, At, 2), 'pm');
          Inc(At, 2);
        end;
      'M', 'F':
        begin
          Month := (Pos(LowerCase(Copy(S, At, 3)), Months) + 2) div 3;
          Word;
        end;
      'D', 'l': Word;
      '\':
        begin
          Inc(I);
          Inc(At);
        end;
    else
      Inc(At);
    end;
    Inc(I);
  end;
  if Afternoon and (Hour < 12) then
    Inc(Hour, 12)
  else if not Afternoon and (Hour = 12) and (Pos('a', LowerCase(Format)) > 0) then
    Hour := 0;
  { What was read is written again, so nothing can be wrong or left over. }
  Result := TryEncodeDateTime(Year, Month, Day, Hour, Minute, Second, 0, Time) and
    (FormatDate(Format, Time) = S);
end;

function HasDimensions(const Value: TData; const Args: TStringArray): Boolean;
var
  Size: array[0..1] of TData;
  Name, Text: string;
  I, Slash: Integer;
  Number, Ratio: Double;
begin
  if not IsFile(Value) or not Value.AsObject.GetMember('width', Size[0]) or
    not Value.AsObject.GetMember('height', Size[1]) or (Size[0].AsInteger = 0) or
    (Size[1].AsInteger = 0) then Exit(False);
  Result := True;
  for I := 0 to High(Args) do
  begin
    Name := Trim(Copy(Args[I], 1, Pos('=', Args[I]) - 1));
    Text := Trim(Copy(Args[I], Pos('=', Args[I]) + 1, MaxInt));
    if Name = 'ratio' then
    begin
      Slash := Pos('/', Text);
      if Slash > 0 then
        Ratio := NumberOf(Copy(Text, 1, Slash - 1)) / NumberOf(Copy(Text, Slash + 1, MaxInt))
      else
        Ratio := NumberOf(Text);
      { As far as whole pixels allow it }
      Number := Size[0].AsFloat / Size[1].AsFloat;
      Result := Result and (Abs(Ratio - Number) <= 1 / (Max(Size[0].AsFloat, Size[1].AsFloat) + 1));
      Continue;
    end;
    Number := Size[Ord(EndsWith('height', Name))].AsFloat;
    if (Name = 'width') or (Name = 'height') then
      Result := Result and (Number = NumberOf(Text))
    else if StartsWith('min_', Name) then
      Result := Result and (Number >= NumberOf(Text))
    else if StartsWith('max_', Name) then
      Result := Result and (Number <= NumberOf(Text))
    else
      raise EParavel.CreateFmt('The rule dimensions does not know "%s".', [Args[I]]);
  end;
end;

{ password:8,letters,mixed,numbers,symbols }
function PasswordProblem(const S: string; const Args: TStringArray): string;
var
  I: Integer;
  Arg: string;
  Small, Large, Number, Symbol: Boolean;
begin
  Small := False;
  Large := False;
  Number := False;
  Symbol := False;
  for I := 1 to Length(S) do
    case S[I] of
      'a'..'z': Small := True;
      'A'..'Z': Large := True;
      '0'..'9': Number := True;
      #128..#255: ;
    else
      Symbol := True;
    end;
  Result := '';
  if CharCount(S) < StrToIntDef(Trim(Args[0]), 8) then
    Exit('length');
  for Arg in Args do
    case IndexStr(Trim(Arg), ['letters', 'mixed', 'numbers', 'symbols']) of
      0: if not (Small or Large) and OnlyHas(S, [#0..#127], False) then Exit('letters');
      1: if not (Small and Large) then Exit('mixed');
      2: if not Number then Exit('numbers');
      3: if not Symbol then Exit('symbols');
    end;
end;

function HostExists(const Url: string): Boolean;
var
  Host: string;
  Stop: Integer;
begin
  Host := Copy(Url, Pos('://', Url) + 3, MaxInt);
  Stop := 1;
  while (Stop <= Length(Host)) and not (Host[Stop] in ['/', '?', '#']) do
    Inc(Stop);
  Host := Copy(Host, 1, Stop - 1);
  Host := Copy(Host, RPos('@', Host) + 1, MaxInt);
  if Pos(':', Host) > 0 then
    Host := Copy(Host, 1, Pos(':', Host) - 1);
  Result := HostHasAddress(Host);
end;

{ Another value of the same list. Name has a star in the place of a number. }
function IsDouble(const Field, Name: string; const Value, Input: TData;
  const Args: TStringArray): Boolean;
var
  Names: TStringList;
  Other: string;
begin
  Result := False;
  Names := TStringList.Create;
  try
    Expand(Name, Input, Names);
    for Other in Names do
      if Other <> Field then
        if IndexStr('ignore_case', Args) >= 0 then
          Result := Result or SameText(Input.Get(Other).AsString, Value.AsString)
        else if IndexStr('strict', Args) >= 0 then
          Result := Result or (Input.Get(Other).Kind = Value.Kind) and Input.Get(Other).Equals(Value)
        else
          Result := Result or Input.Get(Other).Equals(Value);
  finally
    Names.Free;
  end;
end;

function HasValue(const List: TData; const Text: string): Boolean;
var
  I: Integer;
begin
  Result := False;
  for I := 0 to List.Count - 1 do
    Result := Result or SameAsText(List.At(I), Text);
end;

{ Checks a value that is not empty. Suffix is for the message of rules with a
  size. }
function Passes(const Field, Pattern: string; const Value: TData; const Call: TRuleCall;
  const Input: TData; Numeric: Boolean; out Suffix: string): Boolean;
const
  Digits = ['0'..'9'];
  Letters = ['a'..'z', 'A'..'Z'];
var
  S, Name, Text: string;
  Size, Other: Double;
  Time, Limit: TDateTime;
  I, Count: Integer;
  Args: TStringArray;
  Simple: Boolean;
  Found: TData;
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
    Result := Simple and MeansYes(Value)
  else if Name = 'declined' then
    Result := Simple and MeansNo(Value)
  else if Name = 'array' then
  begin
    Result := Value.Kind in [dkList, dkMap];
    if Result and (Call.Args <> nil) then
      for I := 0 to Value.Count - 1 do
        if IndexStr(Value.KeyAt(I), Call.Args) < 0 then
        begin
          Suffix := '_keys';
          Result := False;
        end;
  end
  else if Name = 'list' then
    Result := Value.Kind = dkList
  else if (Name = 'required_array_keys') or (Name = 'in_array_keys') then
  begin
    Count := 0;
    for I := 0 to High(Call.Args) do
      if (Value.Kind in [dkList, dkMap]) and Value.Has(Trim(Call.Args[I])) then
        Inc(Count);
    if Name = 'in_array_keys' then
      Result := Count > 0
    else
      Result := Count = Length(Call.Args);
  end
  else if (Name = 'contains') or (Name = 'doesnt_contain') then
  begin
    Result := Value.Kind in [dkList, dkMap];
    for I := 0 to High(Call.Args) do
      Result := Result and (HasValue(Value, Trim(Call.Args[I])) = (Name = 'contains'));
  end
  else if Name = 'in_array' then
  begin
    { colors.* or colors }
    Text := Needed(Call, 1)[0];
    if EndsWith('.*', Text) then
      SetLength(Text, Length(Text) - 2);
    Result := Simple and HasValue(Input.Get(Text), S);
  end
  else if Name = 'distinct' then
    Result := not IsDouble(Field, Pattern, Value, Input, Call.Args)
  else if Name = 'prohibits' then
  begin
    for I := 0 to High(Call.Args) do
      Result := Result and IsEmpty(Input.Get(Trim(Call.Args[I])));
  end
  else if Name = 'ascii' then
    Result := Simple and OnlyHas(S, [#0..#127], False)
  else if Name = 'lowercase' then
    Result := Simple and (UTF8Encode(TCharacter.ToLower(UTF8Decode(S))) = S)
  else if Name = 'uppercase' then
    Result := Simple and (UTF8Encode(TCharacter.ToUpper(UTF8Decode(S))) = S)
  else if Name = 'hex_color' then
    Result := Simple and MatchesRegex('/^#([0-9a-f]{3}|[0-9a-f]{4}|[0-9a-f]{6}|[0-9a-f]{8})$/i', S)
  else if Name = 'mac_address' then
    Result := Simple and MatchesRegex('/^([0-9a-f]{2}:){5}[0-9a-f]{2}$|^([0-9a-f]{2}-){5}' +
      '[0-9a-f]{2}$|^([0-9a-f]{4}\.){2}[0-9a-f]{4}$/i', S)
  else if Name = 'ulid' then
    Result := Simple and MatchesRegex('/^[0-7][0-9a-hjkmnp-tv-z]{25}$/i', S)
  else if Name = 'ipv4' then
    Result := Simple and (Pos(':', S) = 0) and IsIp(S)
  else if Name = 'ipv6' then
    Result := Simple and (Pos(':', S) > 0) and IsIp(S)
  else if Name = 'active_url' then
    Result := Simple and IsUrl(S) and HostExists(S)
  else if Name = 'timezone' then
    { The names of the computer, such as Asia/Seoul }
    Result := Simple and OnlyHas(S, Letters + Digits + ['/', '_', '-', '+'], False) and
      {$ifdef WINDOWS}
      IsTimeZone(S)
      {$else}
      ((S = 'UTC') or (Pos('//', S) = 0) and FileExists('/usr/share/zoneinfo/' + S))
      {$endif}
  else if (Name = 'min_digits') or (Name = 'max_digits') then
    Result := Simple and OnlyHas(S, Digits, False) and
      ((Name = 'min_digits') and (Length(S) >= NumberOf(Needed(Call, 1)[0])) or
      (Name = 'max_digits') and (Length(S) <= NumberOf(Needed(Call, 1)[0])))
  else if Name = 'multiple_of' then
  begin
    Other := NumberOf(Needed(Call, 1)[0]);
    Result := Simple and Value.IsNumeric and (Other <> 0) and
      (Abs(Value.AsFloat / Other - Round(Value.AsFloat / Other)) < 1E-9);
  end
  else if Name = 'decimal' then
  begin
    Count := 0;
    if Pos('.', S) > 0 then
      Count := Length(S) - Pos('.', S);
    Args := Needed(Call, 1);
    Result := Simple and Value.IsNumeric and OnlyHas(S, Digits + ['.', '-', '+'], False) and
      (Count >= NumberOf(Args[0])) and (Count <= NumberOf(Args[High(Args)]));
  end
  else if Name = 'password' then
  begin
    Text := 'length';
    if Simple then
      Text := PasswordProblem(S, Needed(Call, 1));
    Result := Text = '';
    Suffix := '.' + Text;
  end
  else if Name = 'date_format' then
  begin
    Result := False;
    for I := 0 to High(Needed(Call, 1)) do
      Result := Result or Simple and HasDateFormat(S, Call.Args[I]);
  end
  else if Name = 'date_equals' then
    Result := Simple and TryParseDateTime(S, Time) and DateOf(Needed(Call, 1)[0], Input, Limit) and
      SameDate(Time, Limit)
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
  else if (Name = 'doesnt_start_with') or (Name = 'doesnt_end_with') then
  begin
    for I := 0 to High(Call.Args) do
      if Name = 'doesnt_start_with' then
        Result := Result and not StartsWith(Call.Args[I], S)
      else
        Result := Result and not EndsWith(Call.Args[I], S);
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
  else if Name = 'dimensions' then
    Result := HasDimensions(Value, Call.Args)
  else if Name = 'mimetypes' then
  begin
    Result := False;
    if IsFile(Value) and Value.AsObject.GetMember('mime', Found) and (Found.AsString <> '') then
      for I := 0 to High(Call.Args) do
        Result := Result or MatchesPattern(Trim(Call.Args[I]), Found.AsString);
  end
  else if Name = 'extensions' then
  begin
    { The name that the visitor gave to the file. Use it together with mimes. }
    Result := False;
    if IsFile(Value) and Value.AsObject.GetMember('name', Found) then
      for I := 0 to High(Call.Args) do
        Result := Result or SameText(ExtractFileExt(Found.AsString), '.' + Trim(Call.Args[I]));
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

function ValidateData(const Input: TData; const Rules: array of string): TData;
begin
  Result := ValidateData(Input, Rules, []);
end;

function ValidateData(const Input: TData; const Rules, Messages: array of string): TData;
var
  Errors: TErrorBag;
begin
  Errors := TErrorBag.Create;
  try
    Result := CheckData(Input, Rules, Messages, Errors);
    if Errors.Any then
      raise EValidation.Create(Errors.Messages);
  finally
    { With a scope, that one frees it. }
    if TScope.Current = nil then
      Errors.Free;
  end;
end;

{ Rules that Check has already looked at when there is a value }
function IsAboutPresence(const Name: string): Boolean;
var
  Base: string;
begin
  Result := IndexStr(Name, ['nullable', 'sometimes', 'bail', 'filled']) >= 0;
  if (Name <> 'required_array_keys') and (Name <> 'prohibits') then
    for Base in TStringArray.Create('required', 'present', 'missing', 'exclude', 'prohibited') do
      Result := Result or (Name = Base) or StartsWith(Base + '_', Name);
end;

{ items.2.price for items.*.price, when Field is one of the third item }
function OfSameItem(const Name, Pattern, Field: string): string;
var
  Names, Patterns, Fields: TStringArray;
  I: Integer;
begin
  Result := Name;
  if Pos('*', Name) = 0 then Exit;
  Names := SplitText(Name, '.');
  Patterns := SplitText(Pattern, '.');
  Fields := SplitText(Field, '.');
  Result := '';
  for I := 0 to High(Names) do
  begin
    if (Names[I] = '*') and (I <= High(Patterns)) and (Patterns[I] = '*') then
      Names[I] := Fields[I];
    Result := Result + IfThen(I > 0, '.') + Names[I];
  end;
end;

function CheckData(const Input: TData; const Rules, Messages: array of string;
  Errors: TErrorBag): TData;
var
  Names: TStringList;
  I, J: Integer;

  { What a message calls a field }
  function TitleOf(const Field: string): string;
  var
    K: Integer;
    Text: TData;
  begin
    Result := StringReplace(StringReplace(Field, '_', ' ', [rfReplaceAll]), '.', ' ',
      [rfReplaceAll]);
    Text := Lang.Find('validation.attributes.' + Field);
    if Text.Kind = dkString then
      Result := Text.AsString;
    { 'title' alone names the field for all messages. }
    K := 0;
    while K < High(Messages) do
    begin
      if Messages[K] = Field then
        Result := Messages[K + 1];
      Inc(K, 2);
    end;
  end;

  function Joined(const Items: TStringArray; First: Integer; Fields: Boolean): string;
  var
    K: Integer;
  begin
    Result := '';
    for K := First to High(Items) do
      Result := Result + IfThen(K > First, ', ') + IfThen(Fields, TitleOf(Trim(Items[K])),
        Trim(Items[K]));
  end;

  procedure AddError(const Field, Name: string; const Call: TRuleCall; const Suffix: string);
  var
    Text, First: string;
    K: Integer;
    OfFields: Boolean;
    Own: TData;

    procedure Put(const Word, Value: string);
    begin
      Text := StringReplace(Text, Word, Value, [rfReplaceAll]);
    end;

  begin
    if Copy(Suffix, 1, 1) = '=' then
      Text := Copy(Suffix, 2, MaxInt)
    else
      Text := RuleMessage(Call.Name + Suffix);
    Own := Lang.Find('validation.custom.' + Name + '.' + Call.Name);
    if Own.Kind = dkString then
      Text := Own.AsString;
    K := 0;
    while K < High(Messages) do
    begin
      if Messages[K] = Name + '.' + Call.Name then
        Text := Messages[K + 1];
      Inc(K, 2);
    end;
    if Name <> Field then
      Own := TitleOf(Name)
    else
      Own := TitleOf(Field);
    { Nobody has given a name to items.*.price. }
    if Pos('*', Own.AsString) > 0 then
      Own := TitleOf(Field);
    Put(':attribute', Own.AsString);
    if Length(Call.Args) > 0 then
    begin
      { with, without and prohibits have the names of other fields. }
      OfFields := (Pos('_with', Call.Name) > 0) and (Pos('_with_', Call.Name + '_') +
        Pos('_without_', Call.Name + '_') > 0) and (Pos('start', Call.Name) = 0) and
        (Pos('end', Call.Name) = 0) or (Call.Name = 'prohibits');
      First := Trim(Call.Args[0]);
      Put(':other', TitleOf(First));
      Put(':values', Joined(Call.Args, 0, OfFields));
      Put(':rest', Joined(Call.Args, 1, False));
      if Length(Call.Args) > 1 then
      begin
        Put(':max', Trim(Call.Args[1]));
        if EndsWith('_if', Call.Name) then
          Put(':value', Joined(Call.Args, 1, False));
        Put(':decimal', First + '-' + Trim(Call.Args[1]));
      end;
      for First in TStringArray.Create(':min', ':max', ':size', ':digits', ':value', ':date',
        ':format', ':decimal', ':' + Call.Name) do
        Put(First, Trim(Call.Args[0]));
      for K := 0 to High(Call.Args) do
        Put(':' + IntToStr(K), Trim(Call.Args[K]));
      Put(':all', Joined(Call.Args, 0, OfFields));
    end;
    Errors.Add(Field, Text);
  end;

  procedure Check(const Field, Name, RuleText: string);
  var
    Calls: TRuleCalls;
    Value: TData;
    K, L: Integer;
    Suffix: string;
    Numeric, Sent: Boolean;
  begin
    Calls := ParseRules(RuleText);
    for K := 0 to High(Calls) do
      for L := 0 to High(Calls[K].Args) do
        if Pos('regex', Calls[K].Name) = 0 then
          Calls[K].Args[L] := OfSameItem(Calls[K].Args[L], Name, Field);
    Value := Input.Get(Field);
    Sent := WasSent(Input, Field);
    if FindRule(Calls, 'sometimes') and not Sent then Exit;
    { What was not wanted here is neither checked nor returned. }
    for K := 0 to High(Calls) do
      if Applies(Calls[K], 'exclude', Input, False) then Exit;
    for K := 0 to High(Calls) do
      if Sent and Applies(Calls[K], 'missing', Input, False) or
        not Sent and Applies(Calls[K], 'present', Input, False) then
      begin
        AddError(Field, Name, Calls[K], '');
        Exit;
      end;
    if IsEmpty(Value) then
    begin
      for K := 0 to High(Calls) do
        if Applies(Calls[K], 'required', Input, True) or Applies(Calls[K], 'accepted', Input, True) or
          Applies(Calls[K], 'declined', Input, True) or (Calls[K].Name = 'filled') and Sent then
        begin
          AddError(Field, Name, Calls[K], '');
          Exit;
        end;
      { A form sends empty texts for what was not filled in. They become NULL. }
      if Sent then
        if Value.Kind in [dkList, dkMap] then
          SetPath(Result, Field, Value)
        else
          SetPath(Result, Field, TData.Null);
      Exit;
    end;
    Numeric := FindRule(Calls, 'numeric') or FindRule(Calls, 'integer') or
      FindRule(Calls, 'decimal');
    for K := 0 to High(Calls) do
    begin
      Suffix := '';
      if Applies(Calls[K], 'prohibited', Input, True) then
        { It has a value, so this is wrong. }
      else if (Calls[K].Name = 'accepted_if') or (Calls[K].Name = 'declined_if') then
      begin
        if not Applies(Calls[K], Copy(Calls[K].Name, 1, 8), Input, True) or
          (Calls[K].Name = 'accepted_if') and MeansYes(Value) or
          (Calls[K].Name = 'declined_if') and MeansNo(Value) then Continue;
      end
      else if IsAboutPresence(Calls[K].Name) or
        Passes(Field, Name, Value, Calls[K], Input, Numeric, Suffix) then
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
  finally
    Names.Free;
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
