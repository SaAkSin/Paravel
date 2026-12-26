{ Blade: the templates in resources/views, such as posts/index.blade.html. They
  have the syntax of Laravel, but there is no PHP. Expressions are read by this
  unit, and can use variables, members, arrays, operators and the functions that
  are registered here. }
unit Paravel.View;

{$mode delphi}{$H+}

interface

uses
  SysUtils, Classes, Paravel.Support;

type
  { The message has the name of the view and the line. }
  EView = class(EParavel)
  private
    FFileName: string;
    FLine: Integer;
  public
    property FileName: string read FFileName;
    property Line: Integer read FLine;
  end;

  TViewFunction = function(const Args: array of TData): TData;

  { For Paravel.Livewire. Place is different for every tag in every view. }
  TMountComponent = function(const Name: string; const Params: TData; const Place: string): string;
  { What is between @script and @endscript }
  TKeepScript = procedure(const Place, Html: string);

{ Data is a map with the variables. Dots in the name stand for directories. }
function RenderView(const Name: string; const Data: TData): string; overload;
{ With Marks, comments show where conditions and loops begin and end. Livewire
  needs them to compare the new HTML with what the browser has. }
function RenderView(const Name: string; const Data: TData; Marks: Boolean): string; overload;
{ Renders a text instead of a file }
function RenderText(const Source: string; const Data: TData): string; overload;
function RenderText(const Source: string; const Data: TData; Marks: Boolean): string; overload;
function ViewExists(const Name: string): Boolean;

(* {{ name(...) }} calls it. Names may have a class, as Str::limit. The program
  registers them before the server starts. *)
procedure RegisterViewFunction(const Name: string; Func: TViewFunction);
{ @name(...) writes the result as HTML. }
procedure RegisterDirective(const Name: string; Func: TViewFunction);
{ A variable for all views }
procedure ShareView(const Name: string; const Value: TData);
{ A variable for all views until the end of the request of this thread }
procedure ShareRequest(const Name: string; const Value: TData);
{ What ShareRequest was given, or NULL }
function RequestShare(const Name: string): TData;
procedure ClearRequestShare;

{ The address of a file in public, as asset() gives it: 'app.css' -> '/app.css'. It begins
  with ASSET_URL when .env has that. }
function AssetUrl(const Path: string): string;

{ One expression, as between the braces }
function Evaluate(const Expression: string; const Data: TData): TData;

var
  { nil without Paravel.Livewire in the program }
  MountComponent: TMountComponent = nil;
  KeepScript: TKeepScript = nil;
  { Whether an error is an answer of its own, such as 404, and not a mistake in the
    view }
  KeepError: function(E: Exception): Boolean = nil;

implementation

uses
  StrUtils, Math, Paravel.Platform;

type
  TTokenKind = (ptEnd, ptVariable, ptName, ptNumber, ptText, ptTemplate, ptSymbol);

  TExprKind = (ekValue, ekVariable, ekMember, ekSafeMember, ekIndex, ekCall, ekMethod,
    ekSafeMethod, ekList, ekPair, ekUnary, ekBinary, ekTernary, ekAssign, ekJoin);

  TExpr = class
    Kind: TExprKind;
    { The name or the operator }
    Name: string;
    Value: TData;
    Items: array of TExpr;
    destructor Destroy; override;
    procedure Add(Item: TExpr);
  end;
  TExprList = array of TExpr;

  { Reads expressions }
  TExprParser = class
  private
    FText: string;
    FAt: Integer;
    FTokenKind: TTokenKind;
    FToken: string;
    { Every expression, until the template owns them }
    FMade: TFPList;
    function Make(Kind: TExprKind; const Name: string = ''): TExpr;
    function MakeValue(const Value: TData): TExpr;
    procedure Next;
    procedure Fail(const Text: string);
    procedure Expect(const Symbol: string);
    function Accept(const Symbol: string): Boolean;
    function IsSymbol(const Symbol: string): Boolean;
    procedure ReadQuoted;
    function Interpolated(const S: string): TExpr;
    function ReadArguments(Owner: TExpr; const Close: string): TExpr;
    function ReadBinary(Level: Integer): TExpr;
    function ReadUnary: TExpr;
    function ReadPostfix: TExpr;
    function ReadPrimary: TExpr;
  public
    constructor Create(const AText: string);
    destructor Destroy; override;
    function ReadExpression: TExpr;
    function ReadStatement: TExpr;
    { Items separated by commas, up to the end }
    function ReadList: TExprList;
    procedure ReadEnd;
    { The caller owns what was read from now on. }
    procedure Release;
    property TokenKind: TTokenKind read FTokenKind;
    property Token: string read FToken;
  end;

  TNodeKind = (nkText, nkEcho, nkRaw, nkIf, nkSwitch, nkForeach, nkFor, nkWhile, nkBreak,
    nkContinue, nkCode, nkInclude, nkEach, nkExtends, nkSection, nkYield, nkParent, nkPush,
    nkStack, nkOnce, nkComponent, nkSlot, nkProps, nkClass, nkStyle, nkFlag, nkJson, nkJs,
    nkCsrf, nkMethod, nkError, nkSession, nkDirective, nkDump, nkLivewire, nkScript);

  TNode = class;

  { A condition or a value with the nodes that belong to it }
  TBranch = class
    Condition: TExpr;
    { @else, @default }
    IsElse: Boolean;
    Body: TList;
    constructor Create;
    destructor Destroy; override;
  end;

  TAttributeKind = (akText, akExpression, akFlag, akBag);
  TAttribute = class
    Kind: TAttributeKind;
    Name: string;
    Expr: TExpr;
    (* For values such as "a {{ $b }}" *)
    Parts: TList;
    destructor Destroy; override;
  end;

  TNode = class
    Kind: TNodeKind;
    Line: Integer;
    { The text, or the name of the directive }
    Text: string;
    Args: TExprList;
    Branches: TList;
    Attributes: TList;
    KeyName, ItemName: string;
    { A condition or a loop that may have comments around it }
    IsBlock: Boolean;
    destructor Destroy; override;
    function AddBranch(Condition: TExpr = nil): TBranch;
  end;

  ITemplate = interface
    function Nodes: TList;
    function Name: string;
  end;

  TTemplate = class(TInterfacedObject, ITemplate)
  private
    FNodes: TList;
    FName: string;
  public
    constructor Create(const AName, Source: string);
    destructor Destroy; override;
    function Nodes: TList;
    function Name: string;
  end;

  { Turns the source into nodes }
  TTemplateParser = class
  private
    FName, FSource: string;
    FAt, FTextFrom: Integer;
    { Lines are counted from the last place that was asked for. }
    FLine, FLineAt: Integer;
    FEndName: string;
    { For each @ in the source, whether it is between tags }
    FOutside: array of Boolean;
    procedure FindOutside;
    function LineAt(Place: Integer): Integer;
    procedure Fail(const Text: string; Place: Integer);
    procedure AddText(List: TList; Stop: Integer);
    function AddNode(List: TList; Kind: TNodeKind; Place: Integer): TNode;
    function Arguments(const Text: string; Place: Integer): TExprList;
    function Single(const Text: string; Place: Integer): TExpr;
    function ReadBrackets(out Text: string): Boolean;
    procedure SkipLineEnd;
    procedure ReadBody(List: TList; const Ends: array of string; Place: Integer);
    procedure ReadDirective(List: TList);
    procedure ReadIf(List: TList; const Name, Text: string; Place: Integer);
    procedure ReadSwitch(List: TList; const Text: string; Place: Integer);
    procedure ReadForeach(List: TList; const Name, Text: string; Place: Integer);
    procedure ReadFor(List: TList; const Text: string; Place: Integer);
    procedure ReadCode(List: TList; const Text: string; Place: Integer);
    procedure ReadComponent(List: TList);
    procedure ReadLivewire(List: TList);
    procedure ReadAttributes(Node: TNode; out Closed: Boolean);
  public
    constructor Create(const AName, Source: string);
    procedure Parse(List: TList);
  end;

  TLoop = class(TDataObject)
  public
    Index, Total, Depth: Integer;
    Parent: TLoop;
    function GetMember(const Name: string; out Value: TData): Boolean; override;
  end;

  { $attributes in a component }
  TAttributeBag = class(TDataObject)
  private
    FValues: TData;
    function Selected(const Names: TData; Keep: Boolean): TAttributeBag;
  public
    constructor Create(const Values: TData); reintroduce;
    function ToText: string; override;
    function TextIsHtml: Boolean; override;
    function ToData: TData; override;
    function GetMember(const Name: string; out Value: TData): Boolean; override;
    function CallMember(const Name: string; const Args: array of TData;
      out Value: TData): Boolean; override;
  end;

  { $slot }
  TSlot = class(TDataObject)
  private
    FHtml: string;
    FAttributes: TAttributeBag;
  public
    function ToText: string; override;
    function TextIsHtml: Boolean; override;
    function ToData: TData; override;
    function GetMember(const Name: string; out Value: TData): Boolean; override;
  end;

  TFlow = (flNormal, flBreak, flContinue);

  { One use of a view, with all the views that it includes }
  TRenderer = class
  private
    FOutput: string;
    FSize: Integer;
    FSections, FStacks: TData;
    FOnce: TStringList;
    FFlow: TFlow;
    FDepth: Integer;
    FLoop: TLoop;
    FTemplate: ITemplate;
    FMarks: Boolean;
    procedure Write(const S: string);
    { Between them, Write goes into a text of its own. }
    procedure BeginCapture(out Output: string; out Size: Integer);
    function EndCapture(const Output: string; Size: Integer): string;
    procedure RunNodes(List: TList; var Vars: TData);
    procedure RunNode(Node: TNode; var Vars: TData);
    procedure RunKind(Node: TNode; var Vars: TData);
    procedure RunLivewire(Node: TNode; var Vars: TData);
    procedure RunForeach(Node: TNode; var Vars: TData);
    procedure RunComponent(Node: TNode; var Vars: TData);
    procedure RunInclude(Node: TNode; var Vars: TData);
    procedure RunProps(Node: TNode; var Vars: TData);
    function AttributeValues(Node: TNode; var Vars: TData): TData;
    function Capture(List: TList; var Vars: TData): string;
    procedure SetSection(const Name, Content: string);
    procedure RunTemplate(const Template: ITemplate; var Vars: TData);
    function Finish: string;
  public
    constructor Create;
    destructor Destroy; override;
  end;

  TCachedTemplate = record
    Path: string;
    Age: TDateTime;
    Size: Int64;
    Template: ITemplate;
  end;

var
  Lock: TRTLCriticalSection;
  Cache: array of TCachedTemplate;
  Functions, Directives: TStringList;
  Shared: TData;
  { Nobody can write these into a page, because they are random. }
  ParentMark, StackMark: string;

threadvar
  RequestShared: TData;

const
  Extensions: array[0..1] of string = ('.blade.html', '.html');

{ TExpr }

destructor TExpr.Destroy;
var
  I: Integer;
begin
  for I := 0 to High(Items) do
    Items[I].Free;
  inherited Destroy;
end;

procedure TExpr.Add(Item: TExpr);
begin
  SetLength(Items, Length(Items) + 1);
  Items[High(Items)] := Item;
end;

{ TExprParser }

constructor TExprParser.Create(const AText: string);
begin
  inherited Create;
  FText := AText;
  FAt := 1;
  FMade := TFPList.Create;
  Next;
end;

destructor TExprParser.Destroy;
var
  I: Integer;
begin
  { After an error. Nothing is owned by another one here. }
  for I := 0 to FMade.Count - 1 do
  begin
    TExpr(FMade[I]).Items := nil;
    TExpr(FMade[I]).Free;
  end;
  FMade.Free;
  inherited Destroy;
end;

procedure TExprParser.Release;
begin
  FMade.Clear;
end;

function TExprParser.Make(Kind: TExprKind; const Name: string): TExpr;
begin
  Result := TExpr.Create;
  FMade.Add(Result);
  Result.Kind := Kind;
  Result.Name := Name;
end;

function TExprParser.MakeValue(const Value: TData): TExpr;
begin
  Result := Make(ekValue);
  Result.Value := Value;
end;

procedure TExprParser.Fail(const Text: string);
begin
  raise EParavel.Create(Text);
end;

procedure TExprParser.ReadQuoted;
var
  Quote: Char;
  Start: Integer;
begin
  Quote := FText[FAt];
  Inc(FAt);
  Start := FAt;
  while (FAt <= Length(FText)) and (FText[FAt] <> Quote) do
  begin
    if FText[FAt] = '\' then
      Inc(FAt);
    Inc(FAt);
  end;
  if FAt > Length(FText) then
    Fail('A text has no end quote.');
  FToken := Copy(FText, Start, FAt - Start);
  Inc(FAt);
  FTokenKind := ptText;
  if Quote = '"' then
    FTokenKind := ptTemplate;
end;

procedure TExprParser.Next;
const
  Symbols: array[0..29] of string = ('===', '!==', '?->', '...', '==', '!=', '<>', '<=', '>=',
    '&&', '||', '??', '?:', '->', '=>', '::', '++', '--', '+=', '-=', '.=', '*=', '(', ')', '[',
    ']', ',', ';', '?', ':');
  NameChars = ['a'..'z', 'A'..'Z', '0'..'9', '_', #128..#255];
var
  Start, I: Integer;
begin
  while (FAt <= Length(FText)) and (FText[FAt] <= ' ') do
    Inc(FAt);
  FToken := '';
  FTokenKind := ptEnd;
  if FAt > Length(FText) then Exit;
  Start := FAt;
  case FText[FAt] of
    '$':
      begin
        Inc(FAt);
        while (FAt <= Length(FText)) and (FText[FAt] in NameChars) do
          Inc(FAt);
        FTokenKind := ptVariable;
        FToken := Copy(FText, Start + 1, FAt - Start - 1);
        if FToken = '' then
          Fail('A $ needs the name of a variable.');
        Exit;
      end;
    'a'..'z', 'A'..'Z', '_', '\':
      begin
        while (FAt <= Length(FText)) and (FText[FAt] in NameChars + ['\']) do
          Inc(FAt);
        FTokenKind := ptName;
        FToken := Copy(FText, Start, FAt - Start);
        Exit;
      end;
    '0'..'9':
      begin
        while (FAt <= Length(FText)) and ((FText[FAt] in ['0'..'9', '_']) or (FText[FAt] = '.') and
          (FAt < Length(FText)) and (FText[FAt + 1] in ['0'..'9'])) do
          Inc(FAt);
        FTokenKind := ptNumber;
        FToken := StringReplace(Copy(FText, Start, FAt - Start), '_', '', [rfReplaceAll]);
        Exit;
      end;
    '''', '"':
      begin
        ReadQuoted;
        Exit;
      end;
  end;
  FTokenKind := ptSymbol;
  for I := 0 to High(Symbols) do
    if Copy(FText, FAt, Length(Symbols[I])) = Symbols[I] then
    begin
      FToken := Symbols[I];
      Inc(FAt, Length(FToken));
      Exit;
    end;
  if not (FText[FAt] in ['+', '-', '*', '/', '%', '.', '<', '>', '!', '=', '{', '}']) then
    Fail(Format('"%s" is not a part of an expression.', [CharCopy(Copy(FText, FAt, 8), 1, 1)]));
  FToken := FText[FAt];
  Inc(FAt);
end;

function TExprParser.IsSymbol(const Symbol: string): Boolean;
begin
  Result := (FTokenKind = ptSymbol) and (FToken = Symbol);
end;

function TExprParser.Accept(const Symbol: string): Boolean;
begin
  Result := IsSymbol(Symbol);
  if Result then
    Next;
end;

procedure TExprParser.Expect(const Symbol: string);
begin
  if Accept(Symbol) then Exit;
  if FTokenKind = ptEnd then
    Fail(Format('"%s" is missing at the end.', [Symbol]))
  else
    Fail(Format('"%s" is missing before "%s".', [Symbol, FToken]));
end;

procedure TExprParser.ReadEnd;
begin
  if FTokenKind <> ptEnd then
    Fail(Format('"%s" was not expected here.', [FToken]));
end;

function TExprParser.ReadExpression: TExpr;
var
  Condition: TExpr;
begin
  Result := ReadBinary(0);
  if Accept('?:') then
  begin
    { $a ?: $b is $a when that is not empty. }
    Condition := Result;
    Result := Make(ekBinary, '?:');
    Result.Add(Condition);
    Result.Add(ReadBinary(0));
  end
  else if Accept('?') then
  begin
    Condition := Result;
    Result := Make(ekTernary);
    Result.Add(Condition);
    Result.Add(ReadExpression);
    Expect(':');
    Result.Add(ReadExpression);
  end;
end;

function TExprParser.ReadStatement: TExpr;
const
  Changes: array[0..4] of string = ('+=', '-=', '.=', '*=', '=');
var
  Target, Value: TExpr;
  I: Integer;
begin
  Result := ReadExpression;
  Target := Result;
  if IsSymbol('++') or IsSymbol('--') then
  begin
    Result := Make(ekAssign, FToken[1]);
    Next;
    Result.Add(Target);
    Result.Add(MakeValue(1));
  end
  else
    for I := 0 to High(Changes) do
      if IsSymbol(Changes[I]) then
      begin
        Next;
        Value := ReadExpression;
        Result := Make(ekAssign, Copy(Changes[I], 1, Length(Changes[I]) - 1));
        Result.Add(Target);
        Result.Add(Value);
        Break;
      end;
  if (Result.Kind = ekAssign) and not (Target.Kind in [ekVariable, ekIndex]) then
    Fail('Only a variable can get a value.');
end;

function TExprParser.ReadList: TExprList;
var
  Item, Pair: TExpr;
begin
  Result := nil;
  while FTokenKind <> ptEnd do
  begin
    Item := ReadExpression;
    if Accept('=>') then
    begin
      Pair := Make(ekPair);
      Pair.Add(Item);
      Pair.Add(ReadExpression);
      Item := Pair;
    end;
    SetLength(Result, Length(Result) + 1);
    Result[High(Result)] := Item;
    if not Accept(',') then
      Break;
  end;
  ReadEnd;
end;

const
  LastLevel = 7;

function LevelOf(const Op: string; Name: Boolean): Integer;
begin
  Result := -1;
  if Op = '??' then
    Result := 0
  else if (Op = '||') or Name and SameText(Op, 'or') then
    Result := 1
  else if (Op = '&&') or Name and SameText(Op, 'and') then
    Result := 2
  else if (Op = '==') or (Op = '!=') or (Op = '===') or (Op = '!==') or (Op = '<>') then
    Result := 3
  else if (Op = '<') or (Op = '>') or (Op = '<=') or (Op = '>=') then
    Result := 4
  else if Op = '.' then
    Result := 5
  else if (Op = '+') or (Op = '-') then
    Result := 6
  else if (Op = '*') or (Op = '/') or (Op = '%') then
    Result := 7;
end;

function TExprParser.ReadBinary(Level: Integer): TExpr;
var
  Left: TExpr;
  Op: string;
begin
  if Level > LastLevel then
    Exit(ReadUnary);
  Result := ReadBinary(Level + 1);
  while (FTokenKind in [ptSymbol, ptName]) and (LevelOf(FToken, FTokenKind = ptName) = Level) do
  begin
    Op := FToken;
    if SameText(Op, 'or') then
      Op := '||'
    else if SameText(Op, 'and') then
      Op := '&&';
    Next;
    Left := Result;
    Result := Make(ekBinary, Op);
    Result.Add(Left);
    if Level = 0 then
      { $a ?? $b ?? 'c' goes on to the right. }
      Result.Add(ReadBinary(0))
    else
      Result.Add(ReadBinary(Level + 1));
  end;
end;

function TExprParser.ReadUnary: TExpr;
var
  Op: string;
begin
  if IsSymbol('!') or IsSymbol('-') or IsSymbol('+') then
  begin
    Op := FToken;
    Next;
    Result := Make(ekUnary, Op);
    Result.Add(ReadUnary);
  end
  else
    Result := ReadPostfix;
end;

function TExprParser.ReadArguments(Owner: TExpr; const Close: string): TExpr;
var
  Item, Pair: TExpr;
begin
  Result := Owner;
  while not IsSymbol(Close) do
  begin
    Item := ReadExpression;
    if Accept('=>') then
    begin
      Pair := Make(ekPair);
      Pair.Add(Item);
      Pair.Add(ReadExpression);
      Item := Pair;
    end;
    Owner.Add(Item);
    if not Accept(',') then
      Break;
  end;
  Expect(Close);
end;

function TExprParser.ReadPostfix: TExpr;
var
  Target, Item: TExpr;
  Safe: Boolean;
  Name: string;
begin
  Result := ReadPrimary;
  while True do
  begin
    Target := Result;
    if IsSymbol('->') or IsSymbol('?->') then
    begin
      Safe := FToken = '?->';
      Next;
      if FTokenKind <> ptName then
        Fail('A name is missing after "->".');
      Name := FToken;
      Next;
      if Accept('(') then
      begin
        Result := Make(ekMethod, Name);
        if Safe then
          Result.Kind := ekSafeMethod;
        Result.Add(Target);
        ReadArguments(Result, ')');
      end
      else
      begin
        Result := Make(ekMember, Name);
        if Safe then
          Result.Kind := ekSafeMember;
        Result.Add(Target);
      end;
    end
    else if Accept('[') then
    begin
      Result := Make(ekIndex);
      Result.Add(Target);
      { $list[] = ... has nothing here. }
      if IsSymbol(']') then
        Item := nil
      else
        Item := ReadExpression;
      if Item <> nil then
        Result.Add(Item);
      Expect(']');
    end
    else
      Exit;
  end;
end;

(* A text in double quotes, with $name, $name->member, $name[key] and {$...} *)
function TExprParser.Interpolated(const S: string): TExpr;
var
  I, Start, Depth: Integer;
  Text, Part: string;

  procedure AddPart(const Source: string);
  var
    Inner: TExprParser;
    Item: TExpr;
  begin
    if Text <> '' then
      Result.Add(MakeValue(Text));
    Text := '';
    Inner := TExprParser.Create(Source);
    try
      Item := Inner.ReadExpression;
      Inner.ReadEnd;
      FMade.AddList(Inner.FMade);
      Inner.Release;
      Result.Add(Item);
    finally
      Inner.Free;
    end;
  end;

begin
  Result := Make(ekJoin);
  Text := '';
  I := 1;
  while I <= Length(S) do
  begin
    if (S[I] = '\') and (I < Length(S)) then
    begin
      Inc(I);
      case S[I] of
        'n': Text := Text + #10;
        't': Text := Text + #9;
        'r': Text := Text + #13;
        '"', '\', '$': Text := Text + S[I];
      else
        Text := Text + '\' + S[I];
      end;
      Inc(I);
    end
    else if (S[I] = '{') and (I < Length(S)) and (S[I + 1] = '$') then
    begin
      Start := I + 1;
      Depth := 0;
      repeat
        if S[I] = '{' then
          Inc(Depth)
        else if S[I] = '}' then
          Dec(Depth);
        Inc(I);
      until (Depth = 0) or (I > Length(S));
      if Depth > 0 then
        Fail('A "{$" in a text has no end.');
      AddPart(Copy(S, Start, I - Start - 1));
    end
    else if (S[I] = '$') and (I < Length(S)) and (S[I + 1] in ['a'..'z', 'A'..'Z', '_']) then
    begin
      Start := I;
      Inc(I);
      while (I <= Length(S)) and (S[I] in ['a'..'z', 'A'..'Z', '0'..'9', '_']) do
        Inc(I);
      Part := Copy(S, Start, I - Start);
      if (Copy(S, I, 2) = '->') and (I + 2 <= Length(S)) and
        (S[I + 2] in ['a'..'z', 'A'..'Z', '_']) then
      begin
        Start := I;
        Inc(I, 2);
        while (I <= Length(S)) and (S[I] in ['a'..'z', 'A'..'Z', '0'..'9', '_']) do
          Inc(I);
        Part := Part + Copy(S, Start, I - Start);
      end
      else if (I <= Length(S)) and (S[I] = '[') and (PosEx(']', S, I) > 0) then
      begin
        Start := I + 1;
        I := PosEx(']', S, I) + 1;
        Depth := I - Start - 1;
        { Keys have no quotes here. }
        if Copy(S, Start, 1) = '$' then
          Part := Part + '[' + Copy(S, Start, Depth) + ']'
        else
          Part := Part + '[''' + Copy(S, Start, Depth) + ''']';
      end;
      AddPart(Part);
    end
    else
    begin
      Text := Text + S[I];
      Inc(I);
    end;
  end;
  if (Text <> '') or (Length(Result.Items) = 0) then
    Result.Add(MakeValue(Text));
end;

function TExprParser.ReadPrimary: TExpr;
var
  Name: string;
  Number: Double;
  Whole: Int64;
begin
  Result := nil;
  case FTokenKind of
    ptVariable:
      begin
        Result := Make(ekVariable, FToken);
        Next;
      end;
    ptNumber:
      begin
        if TryStrToInt64(FToken, Whole) then
          Result := MakeValue(Whole)
        else if TryStrToFloat(FToken, Number, PlainFormat) then
          Result := MakeValue(Number)
        else
          Fail(Format('"%s" is not a number.', [FToken]));
        Next;
      end;
    ptText:
      begin
        Result := MakeValue(StringReplace(StringReplace(StringReplace(FToken, '\\', #0,
          [rfReplaceAll]), '\''', '''', [rfReplaceAll]), #0, '\', [rfReplaceAll]));
        Next;
      end;
    ptTemplate:
      begin
        Result := Interpolated(FToken);
        Next;
      end;
    ptName:
      begin
        Name := FToken;
        Next;
        if Accept('::') then
        begin
          if FTokenKind <> ptName then
            Fail('A name is missing after "::".');
          Name := Name + '::' + FToken;
          Next;
        end;
        if Accept('(') then
          Result := ReadArguments(Make(ekCall, Name), ')')
        else if SameText(Name, 'true') then
          Result := MakeValue(True)
        else if SameText(Name, 'false') then
          Result := MakeValue(False)
        else if SameText(Name, 'null') then
          Result := MakeValue(TData.Null)
        else
          Fail(Format('"%s" is not known. Variables begin with $.', [Name]));
        if (Result.Kind = ekCall) and SameText(Name, 'array') then
          Result.Kind := ekList;
      end;
    ptSymbol:
      if Accept('(') then
      begin
        Result := ReadExpression;
        Expect(')');
      end
      else if Accept('[') then
        Result := ReadArguments(Make(ekList), ']')
      else
        Fail(Format('"%s" was not expected here.', [FToken]));
  else
    Fail('The expression is not complete.');
  end;
end;

{ A value for a script, which can also be a part of an attribute such as x-data="list(...)":
  it has no double quotes. JavaScript reads lists and maps with JSON.parse. }
function ToScript(const Value: TData): string;
var
  Text: string;
begin
  Text := ToJson(Value);
  if (Text = '[]') or (Text = '{}') or not (Text[1] in ['"', '[', '{']) then
    Exit(Text);
  if Text[1] = '"' then
    Exit('''' + StringReplace(Copy(Text, 2, Length(Text) - 2), '\"', '\u0022', [rfReplaceAll]) +
      '''');
  Text := StringReplace(Text, '\', '\\', [rfReplaceAll]);
  Result := 'JSON.parse(''' + StringReplace(Text, '"', '\u0022', [rfReplaceAll]) + ''')';
end;

{ Evaluation }

function Eval(Expr: TExpr; var Vars: TData; Quiet: Boolean = False): TData; forward;

function KindName(const Value: TData): string;
begin
  case Value.Kind of
    dkNull: Result := 'null';
    dkBoolean: Result := 'a boolean';
    dkInteger, dkFloat: Result := 'a number';
    dkList, dkMap: Result := 'an array';
    dkObject: Result := Value.AsObject.ClassName;
    dkDateTime: Result := 'a date';
  else
    Result := 'a text';
  end;
end;

function FindVariable(const Name: string; const Vars: TData; Quiet: Boolean): TData;
begin
  Result := Vars[Name];
  if not Result.IsNull or Vars.Has(Name) then Exit;
  Result := RequestShared[Name];
  if not Result.IsNull or RequestShared.Has(Name) then Exit;
  if Shared.Has(Name) then
    Exit(Shared[Name]);
  if not Quiet then
    raise EParavel.CreateFmt('The variable $%s does not exist.', [Name]);
end;

function MemberOf(const Target: TData; const Name: string; Quiet: Boolean): TData;
begin
  case Target.Kind of
    dkMap:
      if Target.Has(Name) then
        Exit(Target[Name]);
    dkObject:
      if Target.AsObject.GetMember(Name, Result) then Exit;
  end;
  Result := TData.Null;
  if not Quiet then
    raise EParavel.CreateFmt('There is no "%s" in %s.', [Name, KindName(Target)]);
end;

{ Methods of dates, such as $post->created_at->format('Y-m-d') }
function CallDate(Value: TDateTime; const Name: string; const Args: array of TData;
  out Answer: TData): Boolean;
var
  Seconds: Int64;
  Past: Boolean;

  procedure Say(Amount: Int64; const Word: string);
  var
    Text: string;
  begin
    Text := IntToStr(Amount) + ' ' + Word;
    if Amount <> 1 then
      Text := Text + 's';
    if Past then
      Answer := Text + ' ago'
    else
      Answer := Text + ' from now';
  end;

begin
  Result := True;
  if (Name = 'format') and (Length(Args) = 1) then
    Answer := FormatDate(Args[0].AsString, Value)
  else if Name = 'toDateString' then
    Answer := FormatDate('Y-m-d', Value)
  else if Name = 'toDateTimeString' then
    Answer := DateTimeText(Value)
  else if Name = 'diffForHumans' then
  begin
    Seconds := Round((Now - Value) * SecsPerDay);
    Past := Seconds >= 0;
    Seconds := Abs(Seconds);
    if Seconds < 60 then
      Say(Seconds, 'second')
    else if Seconds < 3600 then
      Say(Seconds div 60, 'minute')
    else if Seconds < 86400 then
      Say(Seconds div 3600, 'hour')
    else if Seconds < 7 * 86400 then
      Say(Seconds div 86400, 'day')
    else if Seconds < 30 * 86400 then
      Say(Seconds div (7 * 86400), 'week')
    else if Seconds < 365 * 86400 then
      Say(Seconds div (30 * 86400), 'month')
    else
      Say(Seconds div (365 * 86400), 'year');
  end
  else
    Result := False;
end;

function CallMethod(const Target: TData; const Name: string; const Args: array of TData): TData;
begin
  case Target.Kind of
    dkObject:
      if Target.AsObject.CallMember(Name, Args, Result) then Exit;
    dkDateTime:
      if CallDate(Target.AsDateTime, Name, Args, Result) then Exit;
    dkList, dkMap:
      begin
        if Name = 'count' then
          Exit(Target.Count)
        else if Name = 'isEmpty' then
          Exit(Target.Count = 0)
        else if Name = 'isNotEmpty' then
          Exit(Target.Count > 0)
        else if Name = 'first' then
          Exit(Target.At(0))
        else if Name = 'last' then
          Exit(Target.At(Target.Count - 1));
      end;
  end;
  raise EParavel.CreateFmt('There is no %s() in %s.', [Name, KindName(Target)]);
end;

function EvalList(Expr: TExpr; var Vars: TData; From: Integer; Quiet: Boolean): TData;
var
  I: Integer;
begin
  Result := TData.List;
  for I := From to High(Expr.Items) do
    if Expr.Items[I].Kind = ekPair then
    begin
      if (Result.Kind = dkList) and (Result.Count = 0) then
        Result := TData.Map;
      if Result.Kind = dkList then
        { It turns into a map. }
        Result.Add(Eval(Expr.Items[I].Items[0], Vars, Quiet).AsString,
          Eval(Expr.Items[I].Items[1], Vars, Quiet))
      else
        Result[Eval(Expr.Items[I].Items[0], Vars, Quiet).AsString] :=
          Eval(Expr.Items[I].Items[1], Vars, Quiet);
    end
    else
      Result.Add(Eval(Expr.Items[I], Vars, Quiet));
end;

function IsWhole(const Value: TData): Boolean;
var
  Number: Int64;
begin
  Result := (Value.Kind in [dkInteger, dkBoolean, dkNull]) or (Value.Kind = dkString) and
    TryStrToInt64(Value.AsString, Number);
end;

function Calculate(const Op: string; const Left, Right: TData): TData;
var
  Whole: Boolean;
  A, B: Double;
begin
  if Op = '.' then
    Exit(Left.AsString + Right.AsString);
  Whole := IsWhole(Left) and IsWhole(Right);
  A := Left.AsFloat;
  B := Right.AsFloat;
  if Op = '%' then
  begin
    if Right.AsInteger = 0 then
      raise EParavel.Create('Nothing can be divided by zero.');
    Exit(Left.AsInteger mod Right.AsInteger);
  end;
  if Op = '/' then
  begin
    if B = 0 then
      raise EParavel.Create('Nothing can be divided by zero.');
    if Whole and (Left.AsInteger mod Right.AsInteger = 0) then
      Exit(Left.AsInteger div Right.AsInteger);
    Exit(A / B);
  end;
  { Large results become floating point numbers, as in PHP. }
  if Whole and (Abs(A) < 1e9) and (Abs(B) < 1e9) then
    case Op[1] of
      '+': Exit(Left.AsInteger + Right.AsInteger);
      '-': Exit(Left.AsInteger - Right.AsInteger);
    else
      Exit(Left.AsInteger * Right.AsInteger);
    end;
  case Op[1] of
    '+': Result := A + B;
    '-': Result := A - B;
  else
    Result := A * B;
  end;
  if Whole and (Abs(Result.AsFloat) < 9e15) then
    Result := Result.AsInteger;
end;

function EvalBinary(Expr: TExpr; var Vars: TData; Quiet: Boolean): TData;
var
  Left, Right: TData;
  Op: string;
  Order: Integer;
begin
  Op := Expr.Name;
  Left := Eval(Expr.Items[0], Vars, Quiet or (Op = '??'));
  if Op = '??' then
    if Left.IsNull then
      Exit(Eval(Expr.Items[1], Vars, Quiet))
    else
      Exit(Left);
  if Op = '?:' then
    if Left.AsBoolean then
      Exit(Left)
    else
      Exit(Eval(Expr.Items[1], Vars, Quiet));
  if Op = '&&' then
    Exit(Left.AsBoolean and Eval(Expr.Items[1], Vars, Quiet).AsBoolean);
  if Op = '||' then
    Exit(Left.AsBoolean or Eval(Expr.Items[1], Vars, Quiet).AsBoolean);
  Right := Eval(Expr.Items[1], Vars, Quiet);
  if (Op = '==') then
    Exit(Left.Equals(Right));
  if (Op = '!=') or (Op = '<>') then
    Exit(not Left.Equals(Right));
  if Op = '===' then
    Exit((Left.Kind = Right.Kind) and Left.Equals(Right));
  if Op = '!==' then
    Exit((Left.Kind <> Right.Kind) or not Left.Equals(Right));
  if LevelOf(Op, False) = 4 then
  begin
    Order := Left.CompareTo(Right);
    if Op = '<' then
      Exit(Order < 0)
    else if Op = '>' then
      Exit(Order > 0)
    else if Op = '<=' then
      Exit(Order <= 0)
    else
      Exit(Order >= 0);
  end;
  Result := Calculate(Op, Left, Right);
end;

procedure Assign(Target: TExpr; const Value: TData; var Vars: TData);
var
  Holder: TData;
begin
  if Target.Kind = ekVariable then
  begin
    Vars[Target.Name] := Value;
    Exit;
  end;
  if Target.Kind <> ekIndex then
    raise EParavel.Create('Only a variable can get a value.');
  { Arrays are values: a change must not reach the data of the program. }
  Holder := Eval(Target.Items[0], Vars, True).Copy;
  if Length(Target.Items) = 1 then
    Holder.Add(Value)
  else
  begin
    if (Holder.Kind = dkList) and (Holder.IsNull or
      not Holder.Has(Eval(Target.Items[1], Vars).AsString)) then
      Holder.Add(Eval(Target.Items[1], Vars).AsString, Value)
    else
      Holder[Eval(Target.Items[1], Vars).AsString] := Value;
  end;
  Assign(Target.Items[0], Holder, Vars);
end;

function EvalCall(Expr: TExpr; var Vars: TData; Quiet: Boolean): TData;
var
  I, Index: Integer;
  Args: TDataArray;
  Name: string;
begin
  Name := LowerCase(Expr.Name);
  if Name = 'isset' then
  begin
    Result := Length(Expr.Items) > 0;
    for I := 0 to High(Expr.Items) do
      if Eval(Expr.Items[I], Vars, True).IsNull then
        Result := False;
    Exit;
  end;
  if (Name = 'empty') and (Length(Expr.Items) = 1) then
  begin
    Result := Eval(Expr.Items[0], Vars, True);
    if Result.IsIterable then
      Exit((Result.Kind <> dkObject) and (Result.Count = 0));
    Exit(not Result.AsBoolean);
  end;
  SetLength(Args, Length(Expr.Items));
  for I := 0 to High(Args) do
    Args[I] := Eval(Expr.Items[I], Vars, Quiet);
  Index := Functions.IndexOf(Name);
  if Index < 0 then
    raise EParavel.CreateFmt('There is no function %s(). RegisterViewFunction can add it.', [Expr.Name]);
  Result := TViewFunction(Pointer(Functions.Objects[Index]))(Args);
end;

function Eval(Expr: TExpr; var Vars: TData; Quiet: Boolean): TData;
var
  I: Integer;
  Args: TDataArray;
  Key: TData;
begin
  case Expr.Kind of
    ekValue: Result := Expr.Value;
    ekVariable: Result := FindVariable(Expr.Name, Vars, Quiet);
    ekMember, ekSafeMember:
      begin
        Result := Eval(Expr.Items[0], Vars, Quiet);
        if not Result.IsNull or (Expr.Kind = ekMember) then
          Result := MemberOf(Result, Expr.Name, Quiet);
      end;
    ekMethod, ekSafeMethod:
      begin
        Result := Eval(Expr.Items[0], Vars, Quiet);
        if Result.IsNull and (Quiet or (Expr.Kind = ekSafeMethod)) then Exit;
        SetLength(Args, High(Expr.Items));
        for I := 0 to High(Args) do
          Args[I] := Eval(Expr.Items[I + 1], Vars, Quiet);
        Result := CallMethod(Result, Expr.Name, Args);
      end;
    ekIndex:
      begin
        if Length(Expr.Items) < 2 then
          raise EParavel.Create('[] can only stand before an equals sign.');
        Result := Eval(Expr.Items[0], Vars, Quiet);
        Key := Eval(Expr.Items[1], Vars, Quiet);
        if Result.Kind = dkString then
          Exit(CharCopy(Result.AsString, Key.AsInteger + 1, 1));
        if not Quiet and (Result.Kind in [dkList, dkMap]) and not Result.Has(Key.AsString) then
          raise EParavel.CreateFmt('The array has no key "%s".', [Key.AsString]);
        Result := Result[Key.AsString];
      end;
    ekCall: Result := EvalCall(Expr, Vars, Quiet);
    ekList: Result := EvalList(Expr, Vars, 0, Quiet);
    ekPair: raise EParavel.Create('"=>" can only stand in an array.');
    ekUnary:
      begin
        Result := Eval(Expr.Items[0], Vars, Quiet);
        if Expr.Name = '!' then
          Result := not Result.AsBoolean
        else if Expr.Name = '-' then
          Result := Calculate('-', 0, Result);
      end;
    ekBinary: Result := EvalBinary(Expr, Vars, Quiet);
    ekTernary:
      if Eval(Expr.Items[0], Vars, Quiet).AsBoolean then
        Result := Eval(Expr.Items[1], Vars, Quiet)
      else
        Result := Eval(Expr.Items[2], Vars, Quiet);
    ekAssign:
      begin
        Result := Eval(Expr.Items[1], Vars, Quiet);
        if Expr.Name <> '' then
          Result := Calculate(Expr.Name, Eval(Expr.Items[0], Vars, Quiet), Result);
        Assign(Expr.Items[0], Result, Vars);
      end;
  else
    begin
      Result := '';
      for I := 0 to High(Expr.Items) do
        Result := Result.AsString + Eval(Expr.Items[I], Vars, Quiet).AsString;
    end;
  end;
end;

function Evaluate(const Expression: string; const Data: TData): TData;
var
  Parser: TExprParser;
  Expr: TExpr;
  Vars: TData;
begin
  Parser := TExprParser.Create(Expression);
  try
    Expr := Parser.ReadExpression;
    Parser.ReadEnd;
    Parser.Release;
  finally
    Parser.Free;
  end;
  try
    Vars := Data.Copy;
    Result := Eval(Expr, Vars);
  finally
    Expr.Free;
  end;
end;

{ Nodes }

procedure FreeList(List: TList);
var
  I: Integer;
begin
  if List = nil then Exit;
  for I := 0 to List.Count - 1 do
    TObject(List[I]).Free;
  List.Free;
end;

constructor TBranch.Create;
begin
  inherited Create;
  Body := TList.Create;
end;

destructor TBranch.Destroy;
begin
  Condition.Free;
  FreeList(Body);
  inherited Destroy;
end;

destructor TAttribute.Destroy;
begin
  Expr.Free;
  FreeList(Parts);
  inherited Destroy;
end;

destructor TNode.Destroy;
var
  I: Integer;
begin
  for I := 0 to High(Args) do
    Args[I].Free;
  FreeList(Branches);
  FreeList(Attributes);
  inherited Destroy;
end;

function TNode.AddBranch(Condition: TExpr): TBranch;
begin
  if Branches = nil then
    Branches := TList.Create;
  Result := TBranch.Create;
  Result.Condition := Condition;
  Result.IsElse := Condition = nil;
  Branches.Add(Result);
end;

{ TTemplate }

constructor TTemplate.Create(const AName, Source: string);
var
  Parser: TTemplateParser;
begin
  inherited Create;
  FName := AName;
  FNodes := TList.Create;
  Parser := TTemplateParser.Create(AName, Source);
  try
    Parser.Parse(FNodes);
  finally
    Parser.Free;
  end;
end;

destructor TTemplate.Destroy;
begin
  FreeList(FNodes);
  inherited Destroy;
end;

function TTemplate.Nodes: TList;
begin
  Result := FNodes;
end;

function TTemplate.Name: string;
begin
  Result := FName;
end;

{ TTemplateParser }

constructor TTemplateParser.Create(const AName, Source: string);
begin
  inherited Create;
  FName := AName;
  FSource := Source;
  FAt := 1;
  FTextFrom := 1;
  FLine := 1;
  FLineAt := 1;
end;

function TTemplateParser.LineAt(Place: Integer): Integer;
begin
  if Place < FLineAt then
  begin
    FLine := 1;
    FLineAt := 1;
  end;
  while (FLineAt < Place) and (FLineAt <= Length(FSource)) do
  begin
    if FSource[FLineAt] = #10 then
      Inc(FLine);
    Inc(FLineAt);
  end;
  Result := FLine;
end;

function ViewError(const Name, Text: string; Line: Integer): EView;
begin
  Result := EView.CreateFmt('%s (view: %s, line %d)', [Text, Name, Line]);
  Result.FFileName := Name;
  Result.FLine := Line;
end;

procedure TTemplateParser.Fail(const Text: string; Place: Integer);
begin
  raise ViewError(FName, Text, LineAt(Place));
end;

procedure TTemplateParser.AddText(List: TList; Stop: Integer);
begin
  if Stop > FTextFrom then
    AddNode(List, nkText, FTextFrom).Text := Copy(FSource, FTextFrom, Stop - FTextFrom);
  FTextFrom := Stop;
end;

function TTemplateParser.AddNode(List: TList; Kind: TNodeKind; Place: Integer): TNode;
begin
  Result := TNode.Create;
  Result.Kind := Kind;
  Result.Line := LineAt(Place);
  List.Add(Result);
  if Kind in [nkIf, nkSwitch, nkForeach, nkFor, nkWhile, nkError] then
  begin
    if FOutside = nil then
      FindOutside;
    Result.IsBlock := FOutside[Place];
  end;
end;

{ A comment can be between tags, but not in a tag, in a script or in a text that
  the browser shows as it is. }
procedure TTemplateParser.FindOutside;
var
  At, Start: Integer;
  InTag: Boolean;
  Quote: Char;
  Name, Raw: string;

  procedure SkipTo(const Mark: string);
  begin
    At := PosEx(Mark, FSource, At);
    if At = 0 then
      At := Length(FSource) + 1
    else
      Inc(At, Length(Mark));
  end;

  { The brackets of a directive may have a > or quotes in them. }
  procedure SkipBrackets;
  var
    Depth, Stop: Integer;
    Inner: Char;
  begin
    Stop := At;
    while (Stop <= Length(FSource)) and (FSource[Stop] in [' ', #9]) do
      Inc(Stop);
    if Copy(FSource, Stop, 1) <> '(' then Exit;
    Depth := 0;
    Inner := #0;
    while Stop <= Length(FSource) do
    begin
      if Inner <> #0 then
      begin
        if FSource[Stop] = '\' then
          Inc(Stop)
        else if FSource[Stop] = Inner then
          Inner := #0;
      end
      else
        case FSource[Stop] of
          '''', '"': Inner := FSource[Stop];
          '(': Inc(Depth);
          ')': Dec(Depth);
        end;
      Inc(Stop);
      if (Depth = 0) and (Inner = #0) then Break;
    end;
    At := Stop;
  end;

begin
  SetLength(FOutside, Length(FSource) + 2);
  At := 1;
  InTag := False;
  Quote := #0;
  Name := '';
  Raw := '';
  while At <= Length(FSource) do
  begin
    if Copy(FSource, At, 4) = '{{--' then
      SkipTo('--}}')
    else if Copy(FSource, At, 2) = '{{' then
      SkipTo('}}')
    else if Copy(FSource, At, 3) = '{!!' then
      SkipTo('!!}')
    else if (FSource[At] = '@') and (At < Length(FSource)) and
      (FSource[At + 1] in ['a'..'z', 'A'..'Z']) then
    begin
      FOutside[At] := not InTag and (Raw = '');
      Inc(At);
      while (At <= Length(FSource)) and (FSource[At] in ['a'..'z', 'A'..'Z']) do
        Inc(At);
      SkipBrackets;
    end
    else if InTag then
    begin
      if Quote <> #0 then
      begin
        if FSource[At] = Quote then
          Quote := #0;
      end
      else if FSource[At] in ['''', '"'] then
        Quote := FSource[At]
      else if FSource[At] = '>' then
      begin
        InTag := False;
        if (FSource[At - 1] <> '/') and ((Name = 'script') or (Name = 'style') or
          (Name = 'textarea') or (Name = 'title')) then
          Raw := '</' + Name;
      end;
      Inc(At);
    end
    else if Raw <> '' then
    begin
      if SameText(Copy(FSource, At, Length(Raw)), Raw) then
        Raw := ''
      else
        Inc(At);
    end
    else if Copy(FSource, At, 4) = '<!--' then
      Raw := '-->'
    else if (FSource[At] = '<') and (At < Length(FSource)) and
      (FSource[At + 1] in ['a'..'z', 'A'..'Z', '/']) then
    begin
      Inc(At);
      Start := At;
      while (At <= Length(FSource)) and (FSource[At] in ['a'..'z', 'A'..'Z', '0'..'9', '/']) do
        Inc(At);
      Name := LowerCase(Copy(FSource, Start, At - Start));
      InTag := True;
    end
    else
      Inc(At);
  end;
end;

function TTemplateParser.Arguments(const Text: string; Place: Integer): TExprList;
var
  Parser: TExprParser;
begin
  Result := nil;
  Parser := nil;
  try
    try
      Parser := TExprParser.Create(Text);
      Result := Parser.ReadList;
      Parser.Release;
    except
      on E: EParavel do Fail(E.Message, Place);
    end;
  finally
    Parser.Free;
  end;
end;

function TTemplateParser.Single(const Text: string; Place: Integer): TExpr;
var
  Parser: TExprParser;
begin
  Result := nil;
  Parser := nil;
  try
    try
      Parser := TExprParser.Create(Text);
      Result := Parser.ReadExpression;
      Parser.ReadEnd;
      Parser.Release;
    except
      on E: EParavel do Fail(E.Message, Place);
    end;
  finally
    Parser.Free;
  end;
end;

{ Reads "(...)" after a directive. Text is what is inside. }
function TTemplateParser.ReadBrackets(out Text: string): Boolean;
var
  I, Depth: Integer;
  Quote: Char;
begin
  Text := '';
  I := FAt;
  while (I <= Length(FSource)) and (FSource[I] in [' ', #9]) do
    Inc(I);
  Result := (I <= Length(FSource)) and (FSource[I] = '(');
  if not Result then Exit;
  Depth := 0;
  Quote := #0;
  FAt := I;
  while I <= Length(FSource) do
  begin
    if Quote <> #0 then
    begin
      if FSource[I] = '\' then
        Inc(I)
      else if FSource[I] = Quote then
        Quote := #0;
    end
    else
      case FSource[I] of
        '''', '"': Quote := FSource[I];
        '(': Inc(Depth);
        ')':
          begin
            Dec(Depth);
            if Depth = 0 then
            begin
              Text := Copy(FSource, FAt + 1, I - FAt - 1);
              FAt := I + 1;
              Exit;
            end;
          end;
      end;
    Inc(I);
  end;
  Fail('A bracket has no end.', FAt);
end;

{ A line with nothing but a directive should not leave an empty line. }
procedure TTemplateParser.SkipLineEnd;
begin
  if Copy(FSource, FAt, 2) = #13#10 then
    Inc(FAt, 2)
  else if Copy(FSource, FAt, 1) = #10 then
    Inc(FAt);
  FTextFrom := FAt;
end;

procedure TTemplateParser.Parse(List: TList);
begin
  ReadBody(List, [], 1);
end;

{ Reads up to one of the directives in Ends. Their name is in FEndName then. }
procedure TTemplateParser.ReadBody(List: TList; const Ends: array of string; Place: Integer);
var
  Stop, I: Integer;
  Node: TNode;
  Name: string;

  function Find(const Mark: string; From: Integer): Integer;
  begin
    Result := PosEx(Mark, FSource, From);
    if Result = 0 then
      Fail(Format('"%s" is missing.', [Mark]), FAt);
  end;

  (* The end of {{ ... }}, but not one inside of a text *)
  function FindEnd(const Mark: string; From: Integer): Integer;
  var
    Quote: Char;
  begin
    Quote := #0;
    Result := From;
    while Result <= Length(FSource) do
    begin
      if Quote <> #0 then
      begin
        if FSource[Result] = '\' then
          Inc(Result)
        else if FSource[Result] = Quote then
          Quote := #0;
      end
      else if FSource[Result] in ['''', '"'] then
        Quote := FSource[Result]
      else if Copy(FSource, Result, Length(Mark)) = Mark then
        Exit;
      Inc(Result);
    end;
    Fail(Format('"%s" is missing.', [Mark]), FAt);
  end;

begin
  while FAt <= Length(FSource) do
  begin
    if not (FSource[FAt] in ['{', '@', '<']) then
    begin
      Inc(FAt);
      Continue;
    end;
    if Copy(FSource, FAt, 4) = '{{--' then
    begin
      AddText(List, FAt);
      FAt := Find('--}}', FAt + 4) + 4;
      FTextFrom := FAt;
    end
    else if Copy(FSource, FAt, 2) = '{{' then
    begin
      AddText(List, FAt);
      Stop := FindEnd('}}', FAt + 2);
      Node := AddNode(List, nkEcho, FAt);
      SetLength(Node.Args, 1);
      Node.Args[0] := nil;
      Node.Args[0] := Single(Copy(FSource, FAt + 2, Stop - FAt - 2), FAt);
      FAt := Stop + 2;
      FTextFrom := FAt;
    end
    else if Copy(FSource, FAt, 3) = '{!!' then
    begin
      AddText(List, FAt);
      Stop := FindEnd('!!}', FAt + 3);
      Node := AddNode(List, nkRaw, FAt);
      SetLength(Node.Args, 1);
      Node.Args[0] := nil;
      Node.Args[0] := Single(Copy(FSource, FAt + 3, Stop - FAt - 3), FAt);
      FAt := Stop + 3;
      FTextFrom := FAt;
    end
    else if FSource[FAt] = '@' then
    begin
      if (Copy(FSource, FAt + 1, 2) = '{{') or (Copy(FSource, FAt + 1, 3) = '{!!') then
      begin
        { For JavaScript: the braces stay, and the @ goes. }
        AddText(List, FAt);
        Inc(FAt);
        FTextFrom := FAt;
        if FSource[FAt + 1] = '{' then
          FAt := Find('}}', FAt) + 2
        else
          FAt := Find('!!}', FAt) + 3;
        Continue;
      end;
      if Copy(FSource, FAt + 1, 1) = '@' then
      begin
        AddText(List, FAt);
        Inc(FAt);
        FTextFrom := FAt;
        Inc(FAt);
        while (FAt <= Length(FSource)) and (FSource[FAt] in ['a'..'z', 'A'..'Z']) do
          Inc(FAt);
        Continue;
      end;
      { An address such as name@example.com has a letter before it. }
      if (FAt > 1) and (FSource[FAt - 1] in ['a'..'z', 'A'..'Z', '0'..'9', '_']) then
      begin
        Inc(FAt);
        Continue;
      end;
      Stop := FAt + 1;
      while (Stop <= Length(FSource)) and (FSource[Stop] in ['a'..'z', 'A'..'Z']) do
        Inc(Stop);
      Name := LowerCase(Copy(FSource, FAt + 1, Stop - FAt - 1));
      for I := 0 to High(Ends) do
        if Name = Ends[I] then
        begin
          AddText(List, FAt);
          FAt := Stop;
          FEndName := Name;
          Exit;
        end;
      ReadDirective(List);
    end
    else if (Copy(FSource, FAt, 3) = '<x-') then
      ReadComponent(List)
    else if Copy(FSource, FAt, 10) = '<livewire:' then
      ReadLivewire(List)
    else if Copy(FSource, FAt, 4) = '</x-' then
    begin
      AddText(List, FAt);
      Stop := Find('>', FAt);
      Name := Trim(Copy(FSource, FAt + 2, Stop - FAt - 2));
      if Copy(Name, 1, 6) = 'x-slot' then
        Name := 'x-slot';
      for I := 0 to High(Ends) do
        if Name = Ends[I] then
        begin
          FAt := Stop + 1;
          FTextFrom := FAt;
          FEndName := Name;
          Exit;
        end;
      Fail(Format('</%s> has no beginning.', [Name]), FAt);
    end
    else
      Inc(FAt);
  end;
  AddText(List, FAt);
  if Length(Ends) > 0 then
    if Copy(Ends[High(Ends)], 1, 2) = 'x-' then
      Fail(Format('</%s> is missing.', [Ends[High(Ends)]]), Place)
    else
      Fail(Format('@%s is missing.', [Ends[High(Ends)]]), Place);
end;

procedure TTemplateParser.ReadIf(List: TList; const Name, Text: string; Place: Integer);
var
  Node: TNode;
  Condition, Last, Other: string;
  Branch: TBranch;

  { The condition of a directive as an expression }
  function ConditionOf(const Name, Text: string): TExpr;
  begin
    if ((Name = 'auth') or (Name = 'guest') or (Copy(Name, 1, 3) = 'can')) and
      (Functions.IndexOf('auth_check') < 0) then
      Fail(Format('@%s needs the unit Paravel.Auth in the program.', [Name]), Place);
    if (Trim(Text) = '') and (Name <> 'production') and (Name <> 'auth') and (Name <> 'guest') then
      Fail(Format('@%s needs a condition.', [Name]), Place);
    if Name = 'unless' then
      Result := Single('!(' + Text + ')', Place)
    else if Name = 'isset' then
      Result := Single('isset(' + Text + ')', Place)
    else if Name = 'empty' then
      Result := Single('empty(' + Text + ')', Place)
    else if Name = 'env' then
      Result := Single('in_array(env("APP_ENV"), (array_wrap(' + Text + ')))', Place)
    else if Name = 'production' then
      Result := Single('env("APP_ENV") == "production"', Place)
    else if Name = 'auth' then
      Result := Single('auth_check(' + Text + ')', Place)
    else if Name = 'guest' then
      Result := Single('!auth_check(' + Text + ')', Place)
    else if Name = 'can' then
      Result := Single('gate_allows(' + Text + ')', Place)
    else if Name = 'cannot' then
      Result := Single('!gate_allows(' + Text + ')', Place)
    else if Name = 'canany' then
      Result := Single('gate_any(' + Text + ')', Place)
    else
      Result := Single(Text, Place);
  end;

begin
  Node := AddNode(List, nkIf, Place);
  Node.Text := Name;
  Last := 'end' + LowerCase(Name);
  if (Name = 'hassection') or (Name = 'sectionmissing') then
    Last := 'endif';
  Branch := Node.AddBranch(ConditionOf(LowerCase(Name), Text));
  SkipLineEnd;
  while True do
  begin
    if Branch.IsElse then
      ReadBody(Branch.Body, [Last], Place)
    else
      ReadBody(Branch.Body, ['elseif', 'elseauth', 'elseguest', 'elsecan', 'elsecannot',
        'elsecanany', 'else', Last], Place);
    if FEndName = Last then Break;
    if FEndName = 'elseif' then
    begin
      ReadBrackets(Condition);
      Branch := Node.AddBranch(Single(Condition, FAt));
    end
    else if FEndName <> 'else' then
    begin
      Other := Copy(FEndName, 5, MaxInt);
      ReadBrackets(Condition);
      Branch := Node.AddBranch(ConditionOf(Other, Condition));
    end
    else
      Branch := Node.AddBranch;
    SkipLineEnd;
  end;
  SkipLineEnd;
end;

procedure TTemplateParser.ReadSwitch(List: TList; const Text: string; Place: Integer);
var
  Node: TNode;
  Before: TList;
  Branch: TBranch;
  Value: string;
begin
  Node := AddNode(List, nkSwitch, Place);
  SetLength(Node.Args, 1);
  Node.Args[0] := nil;
  Node.Args[0] := Single(Text, Place);
  FTextFrom := FAt;
  { What is between @switch and the first @case is lost, as in PHP. }
  Before := TList.Create;
  try
    ReadBody(Before, ['case', 'default', 'endswitch'], Place);
  finally
    FreeList(Before);
  end;
  while FEndName <> 'endswitch' do
  begin
    if FEndName = 'case' then
    begin
      ReadBrackets(Value);
      Branch := Node.AddBranch(Single(Value, FAt));
    end
    else
      Branch := Node.AddBranch;
    SkipLineEnd;
    ReadBody(Branch.Body, ['case', 'default', 'endswitch'], Place);
  end;
  SkipLineEnd;
end;

procedure TTemplateParser.ReadForeach(List: TList; const Name, Text: string; Place: Integer);
var
  Node: TNode;
  Parser: TExprParser;
  Branch: TBranch;
begin
  Node := AddNode(List, nkForeach, Place);
  Parser := nil;
  try
    try
      Parser := TExprParser.Create(Text);
      SetLength(Node.Args, 1);
      Node.Args[0] := nil;
      Node.Args[0] := Parser.ReadExpression;
      if (Parser.TokenKind <> ptName) or not SameText(Parser.Token, 'as') then
      begin
        Node.Args := nil;
        Parser.Fail(Format('@%s needs "as": $posts as $post.', [Name]));
      end;
      Parser.Next;
      if Parser.TokenKind = ptVariable then
        Node.ItemName := Parser.Token;
      Parser.Next;
      if Parser.Accept('=>') then
      begin
        Node.KeyName := Node.ItemName;
        Node.ItemName := '';
        if Parser.TokenKind = ptVariable then
          Node.ItemName := Parser.Token;
        Parser.Next;
      end;
      if (Node.ItemName = '') or (Parser.TokenKind <> ptEnd) then
      begin
        Node.Args := nil;
        Parser.Fail(Format('@%s needs a variable after "as".', [Name]));
      end;
      Parser.Release;
    except
      on E: EParavel do
      begin
        Node.Args := nil;
        Fail(E.Message, Place);
      end;
    end;
  finally
    Parser.Free;
  end;
  SkipLineEnd;
  Branch := Node.AddBranch;
  if Name = 'forelse' then
  begin
    { @empty with a condition is another directive. }
    ReadBody(Branch.Body, ['empty', 'endforelse'], Place);
    if FEndName = 'empty' then
    begin
      SkipLineEnd;
      ReadBody(Node.AddBranch.Body, ['endforelse'], Place);
    end;
  end
  else
    ReadBody(Branch.Body, ['endforeach'], Place);
  SkipLineEnd;
end;

procedure TTemplateParser.ReadFor(List: TList; const Text: string; Place: Integer);
var
  Node: TNode;
  Parser: TExprParser;
begin
  Node := AddNode(List, nkFor, Place);
  Parser := nil;
  try
    try
      Parser := TExprParser.Create(Text);
      SetLength(Node.Args, 3);
      try
        Node.Args[0] := Parser.ReadStatement;
        Parser.Expect(';');
        Node.Args[1] := Parser.ReadExpression;
        Parser.Expect(';');
        Node.Args[2] := Parser.ReadStatement;
        Parser.ReadEnd;
      except
        Node.Args := nil;
        raise;
      end;
      Parser.Release;
    except
      on E: EParavel do Fail(E.Message, Place);
    end;
  finally
    Parser.Free;
  end;
  SkipLineEnd;
  ReadBody(Node.AddBranch.Body, ['endfor'], Place);
  SkipLineEnd;
end;

{ Statements between @php and @endphp. There is no PHP, but values can be
  calculated for later. }
procedure TTemplateParser.ReadCode(List: TList; const Text: string; Place: Integer);
var
  Node: TNode;
  Parser: TExprParser;
  Items: TExprList;
begin
  Node := AddNode(List, nkCode, Place);
  Parser := nil;
  Items := nil;
  try
    try
      Parser := TExprParser.Create(Text);
      while Parser.TokenKind <> ptEnd do
      begin
        if Parser.Accept(';') then Continue;
        SetLength(Items, Length(Items) + 1);
        Items[High(Items)] := Parser.ReadStatement;
        if Parser.TokenKind <> ptEnd then
          Parser.Expect(';');
      end;
      Parser.Release;
    except
      on E: EParavel do Fail(E.Message + ' @php can only calculate values here, because there is no PHP.',
        Place);
    end;
  finally
    Parser.Free;
  end;
  Node.Args := Items;
end;

procedure TTemplateParser.ReadDirective(List: TList);
const
  { They need parts of Laravel that are not here yet. As plain text they would
    show what they should hide. }
  Missing: array[0..3] of string = ('inject', 'vite', 'fonts', 'use');
var
  Start, Place, Stop, I: Integer;
  Written, Name, Text: string;
  HasText: Boolean;
  Node: TNode;

  function Add(Kind: TNodeKind; Needed: Boolean): TNode;
  begin
    if Needed and not HasText then
      Fail(Format('@%s needs brackets.', [Written]), Place);
    Result := AddNode(List, Kind, Place);
    Result.Text := Name;
    Result.Args := Arguments(Text, Place);
    if Needed and (Length(Result.Args) = 0) then
      Fail(Format('@%s needs a value in its brackets.', [Written]), Place);
    FTextFrom := FAt;
  end;

begin
  Place := FAt;
  Start := FAt + 1;
  Stop := Start;
  while (Stop <= Length(FSource)) and (FSource[Stop] in ['a'..'z', 'A'..'Z']) do
    Inc(Stop);
  Written := Copy(FSource, Start, Stop - Start);
  Name := LowerCase(Written);
  if Name = '' then
  begin
    Inc(FAt);
    Exit;
  end;
  if Name = 'verbatim' then
  begin
    AddText(List, Place);
    FAt := Stop;
    SkipLineEnd;
    Stop := PosEx('@endverbatim', FSource, FAt);
    if Stop = 0 then
      Fail('@endverbatim is missing.', Place);
    AddText(List, Stop);
    FAt := Stop + Length('@endverbatim');
    SkipLineEnd;
    Exit;
  end;
  AddText(List, Place);
  FAt := Stop;
  HasText := ReadBrackets(Text);
  if Directives.IndexOf(Name) >= 0 then
    Add(nkDirective, False)
  else if (Name = 'if') or (Name = 'unless') or (Name = 'isset') or (Name = 'env') or
    (Name = 'production') or (Name = 'empty') and HasText or (Name = 'auth') or (Name = 'guest') or
    (Name = 'can') or (Name = 'cannot') or (Name = 'canany') then
    ReadIf(List, Name, Text, Place)
  else if (Name = 'hassection') or (Name = 'sectionmissing') then
    ReadIf(List, Name, Text, Place)
  else if Name = 'switch' then
    ReadSwitch(List, Text, Place)
  else if (Name = 'foreach') or (Name = 'forelse') then
    ReadForeach(List, Name, Text, Place)
  else if Name = 'for' then
    ReadFor(List, Text, Place)
  else if Name = 'while' then
  begin
    Node := Add(nkWhile, True);
    SkipLineEnd;
    ReadBody(Node.AddBranch.Body, ['endwhile'], Place);
    SkipLineEnd;
  end
  else if Name = 'break' then
  begin
    Add(nkBreak, False);
    SkipLineEnd;
  end
  else if Name = 'continue' then
  begin
    Add(nkContinue, False);
    SkipLineEnd;
  end
  else if Name = 'php' then
  begin
    if HasText then
      ReadCode(List, Text, Place)
    else
    begin
      Stop := PosEx('@endphp', FSource, FAt);
      if Stop = 0 then
        Fail('@endphp is missing.', Place);
      ReadCode(List, Copy(FSource, FAt, Stop - FAt), Place);
      FAt := Stop + Length('@endphp');
    end;
    SkipLineEnd;
  end
  else if (Name = 'include') or (Name = 'includeif') or (Name = 'includewhen') or
    (Name = 'includeunless') or (Name = 'includefirst') then
  begin
    Add(nkInclude, True);
    SkipLineEnd;
  end
  else if Name = 'each' then
    Add(nkEach, True)
  else if Name = 'extends' then
  begin
    Add(nkExtends, True);
    SkipLineEnd;
  end
  else if Name = 'section' then
  begin
    Node := Add(nkSection, True);
    if Length(Node.Args) = 1 then
    begin
      SkipLineEnd;
      ReadBody(Node.AddBranch.Body, ['show', 'stop', 'append', 'overwrite', 'endsection'], Place);
      { How it ends decides what happens to it. }
      Node.Text := FEndName;
    end;
    SkipLineEnd;
  end
  else if Name = 'yield' then
    Add(nkYield, True)
  else if Name = 'parent' then
    Add(nkParent, False)
  else if (Name = 'push') or (Name = 'prepend') or (Name = 'pushonce') then
  begin
    Node := Add(nkPush, True);
    SkipLineEnd;
    ReadBody(Node.AddBranch.Body, ['end' + Name], Place);
    SkipLineEnd;
  end
  else if Name = 'stack' then
    Add(nkStack, True)
  else if Name = 'once' then
  begin
    Node := Add(nkOnce, False);
    Node.Text := FName + ':' + IntToStr(Place);
    SkipLineEnd;
    ReadBody(Node.AddBranch.Body, ['endonce'], Place);
    SkipLineEnd;
  end
  else if Name = 'props' then
  begin
    Add(nkProps, True);
    SkipLineEnd;
  end
  else if Name = 'class' then
    Add(nkClass, True)
  else if Name = 'style' then
    Add(nkStyle, True)
  else if (Name = 'checked') or (Name = 'selected') or (Name = 'disabled') or
    (Name = 'readonly') or (Name = 'required') then
    Add(nkFlag, True)
  else if Name = 'json' then
    Add(nkJson, True)
  else if Name = 'js' then
    Add(nkJs, True)
  else if Name = 'csrf' then
    Add(nkCsrf, False)
  else if Name = 'method' then
    Add(nkMethod, True)
  else if Name = 'error' then
  begin
    Node := Add(nkError, True);
    SkipLineEnd;
    ReadBody(Node.AddBranch.Body, ['else', 'enderror'], Place);
    if FEndName = 'else' then
    begin
      SkipLineEnd;
      ReadBody(Node.AddBranch.Body, ['enderror'], Place);
    end;
    SkipLineEnd;
  end
  else if Name = 'session' then
  begin
    Node := Add(nkSession, True);
    SkipLineEnd;
    ReadBody(Node.AddBranch.Body, ['endsession'], Place);
    SkipLineEnd;
  end
  else if Name = 'lang' then
  begin
    Node := AddNode(List, nkEcho, Place);
    SetLength(Node.Args, 1);
    Node.Args[0] := nil;
    Node.Args[0] := Single('__(' + Text + ')', Place);
    FTextFrom := FAt;
  end
  else if Name = 'dump' then
    Add(nkDump, True)
  else if Name = 'livewire' then
    Add(nkLivewire, True).Text := FName + ':' + IntToStr(Place)
  else if Name = 'script' then
  begin
    Node := Add(nkScript, False);
    Node.Text := FName + ':' + IntToStr(Place);
    SkipLineEnd;
    ReadBody(Node.AddBranch.Body, ['endscript'], Place);
    SkipLineEnd;
  end
  else
  begin
    for I := 0 to High(Missing) do
      if Name = Missing[I] then
        Fail(Format('@%s is not supported yet.', [Written]), Place);
    if (Copy(Name, 1, 3) = 'end') and (Name <> 'end') or (Name = 'else') or (Name = 'elseif') then
      Fail(Format('@%s has no beginning.', [Written]), Place);
    { CSS has @media and others. }
    FAt := Stop;
    FTextFrom := Place;
  end;
end;

{ From after the name of a tag to after its ">" }
procedure TTemplateParser.ReadAttributes(Node: TNode; out Closed: Boolean);
var
  Place, Start, Stop: Integer;
  Item: TAttribute;
  Name, Value: string;
  Inner: TTemplateParser;
  Quote: Char;
begin
  Closed := False;
  Place := FAt;
  Node.Attributes := TList.Create;
  while True do
  begin
    while (FAt <= Length(FSource)) and (FSource[FAt] <= ' ') do
      Inc(FAt);
    if FAt > Length(FSource) then
      Fail(Format('The tag of <%s> has no end.', [Node.Text]), Place);
    if FSource[FAt] = '>' then
    begin
      Inc(FAt);
      Exit;
    end;
    if Copy(FSource, FAt, 2) = '/>' then
    begin
      Inc(FAt, 2);
      Closed := True;
      Exit;
    end;
    Item := TAttribute.Create;
    Node.Attributes.Add(Item);
    if Copy(FSource, FAt, 2) = '{{' then
    begin
      (* {{ $attributes }} gives them to another component. *)
      Stop := PosEx('}}', FSource, FAt);
      if Stop = 0 then
        Fail('"}}" is missing.', FAt);
      Item.Kind := akBag;
      Item.Expr := Single(Copy(FSource, FAt + 2, Stop - FAt - 2), FAt);
      FAt := Stop + 2;
      Continue;
    end;
    Start := FAt;
    while (FAt <= Length(FSource)) and not (FSource[FAt] in [#0..' ', '=', '>', '"', '''']) and
      (Copy(FSource, FAt, 2) <> '/>') do
      Inc(FAt);
    if FAt = Start then
      Fail(Format('The tag of <%s> is not valid.', [Node.Text]), FAt);
    Name := Copy(FSource, Start, FAt - Start);
    if (FAt <= Length(FSource)) and (FSource[FAt] = '=') then
    begin
      Inc(FAt);
      if (FAt > Length(FSource)) or not (FSource[FAt] in ['"', '''']) then
        Fail(Format('The value of %s needs quotes.', [Name]), Start);
      Quote := FSource[FAt];
      Stop := PosEx(Quote, FSource, FAt + 1);
      if Stop = 0 then
        Fail(Format('The value of %s has no end.', [Name]), Start);
      Value := Copy(FSource, FAt + 1, Stop - FAt - 1);
      FAt := Stop + 1;
      if Copy(Name, 1, 2) = '::' then
      begin
        { For JavaScript, which has :name as well }
        Item.Kind := akText;
        Delete(Name, 1, 1);
      end
      else if Name[1] = ':' then
      begin
        Item.Kind := akExpression;
        Delete(Name, 1, 1);
        Item.Expr := Single(Value, Start);
      end
      else
        Item.Kind := akText;
      if Item.Kind = akText then
      begin
        Item.Parts := TList.Create;
        Inner := TTemplateParser.Create(FName, Value);
        try
          Inner.Parse(Item.Parts);
        finally
          Inner.Free;
        end;
      end;
    end
    else if Copy(Name, 1, 2) = ':$' then
    begin
      { :$name is short for :name="$name". }
      Item.Kind := akExpression;
      Item.Expr := Single(Copy(Name, 2, MaxInt), Start);
      Delete(Name, 1, 2);
    end
    else
      Item.Kind := akFlag;
    Item.Name := Name;
  end;
end;

procedure TTemplateParser.ReadComponent(List: TList);
var
  Place, Start: Integer;
  Node: TNode;
  Closed: Boolean;
begin
  AddText(List, FAt);
  Place := FAt;
  Inc(FAt);
  Start := FAt;
  while (FAt <= Length(FSource)) and (FSource[FAt] in ['a'..'z', 'A'..'Z', '0'..'9', '-', '_',
    '.', ':']) do
    Inc(FAt);
  Node := AddNode(List, nkComponent, Place);
  Node.Text := Copy(FSource, Start, FAt - Start);
  if Copy(Node.Text, 1, 6) = 'x-slot' then
  begin
    Node.Kind := nkSlot;
    { <x-slot:title>, or <x-slot name="title"> }
    Node.ItemName := Copy(Node.Text, 8, MaxInt);
    Node.Text := 'x-slot';
  end;
  ReadAttributes(Node, Closed);
  FTextFrom := FAt;
  if not Closed then
    ReadBody(Node.AddBranch.Body, [Node.Text], Place);
end;

{ <livewire:note-list :user="$user" wire:key="a" /> }
procedure TTemplateParser.ReadLivewire(List: TList);
var
  Place, Start, Stop: Integer;
  Node: TNode;
  Closed: Boolean;
begin
  AddText(List, FAt);
  Place := FAt;
  Inc(FAt, Length('<livewire:'));
  Start := FAt;
  while (FAt <= Length(FSource)) and (FSource[FAt] in ['a'..'z', 'A'..'Z', '0'..'9', '-', '_',
    '.']) do
    Inc(FAt);
  Node := AddNode(List, nkLivewire, Place);
  Node.ItemName := Copy(FSource, Start, FAt - Start);
  { For errors in the tag }
  Node.Text := 'livewire:' + Node.ItemName;
  ReadAttributes(Node, Closed);
  Node.Text := FName + ':' + IntToStr(Place);
  if not Closed then
  begin
    Stop := PosEx('</livewire:' + Node.ItemName + '>', FSource, FAt);
    if Stop = 0 then
      Fail(Format('</livewire:%s> is missing.', [Node.ItemName]), Place);
    if Trim(Copy(FSource, FAt, Stop - FAt)) <> '' then
      Fail(Format('<livewire:%s> cannot have anything in it yet.', [Node.ItemName]), Place);
    FAt := PosEx('>', FSource, Stop) + 1;
  end;
  FTextFrom := FAt;
end;

{ TLoop }

function TLoop.GetMember(const Name: string; out Value: TData): Boolean;
begin
  Result := True;
  if Name = 'index' then
    Value := Index
  else if Name = 'iteration' then
    Value := Index + 1
  else if Name = 'remaining' then
    Value := Total - Index - 1
  else if Name = 'count' then
    Value := Total
  else if Name = 'first' then
    Value := Index = 0
  else if Name = 'last' then
    Value := Index = Total - 1
  else if Name = 'even' then
    Value := Odd(Index)
  else if Name = 'odd' then
    Value := not Odd(Index)
  else if Name = 'depth' then
    Value := Depth
  else if Name = 'parent' then
    Value := Parent
  else
    Result := inherited GetMember(Name, Value);
end;

{ ['a', 'b' => $condition] becomes 'a b'. }
function ConditionalText(const Items: TData; const Separator: string): string;
var
  I: Integer;
  Text: string;
begin
  Result := '';
  if not (Items.Kind in [dkList, dkMap]) then
    Exit(Items.AsString);
  for I := 0 to Items.Count - 1 do
  begin
    Text := Items.KeyAt(I);
    { Without a condition, the key is a number. }
    if StrToIntDef(Text, -1) >= 0 then
      Text := Items.At(I).AsString
    else if not Items.At(I).AsBoolean then
      Continue;
    if Text = '' then Continue;
    if Result <> '' then
      Result := Result + Separator;
    Result := Result + Text;
  end;
end;

{ TAttributeBag }

constructor TAttributeBag.Create(const Values: TData);
begin
  inherited Create;
  FValues := Values;
end;

function TAttributeBag.ToText: string;
var
  I: Integer;
  Value: TData;
begin
  Result := '';
  for I := 0 to FValues.Count - 1 do
  begin
    Value := FValues.At(I);
    if Value.IsNull or (Value.Kind = dkBoolean) and not Value.AsBoolean then Continue;
    if Result <> '' then
      Result := Result + ' ';
    if Value.Kind = dkBoolean then
      Result := Result + FValues.KeyAt(I) + '="' + FValues.KeyAt(I) + '"'
    else
      Result := Result + FValues.KeyAt(I) + '="' + EscapeHtml(Value.AsString) + '"';
  end;
end;

function TAttributeBag.TextIsHtml: Boolean;
begin
  Result := True;
end;

function TAttributeBag.ToData: TData;
begin
  Result := FValues;
end;

function TAttributeBag.GetMember(const Name: string; out Value: TData): Boolean;
begin
  Result := FValues.Has(Name);
  Value := FValues[Name];
end;

function TAttributeBag.Selected(const Names: TData; Keep: Boolean): TAttributeBag;
var
  Values, Wanted: TData;
  I, J: Integer;
  Found: Boolean;
begin
  Wanted := Names;
  if Names.Kind = dkString then
  begin
    Wanted := TData.List;
    Wanted.Add(Names);
  end;
  Values := TData.Map;
  for I := 0 to FValues.Count - 1 do
  begin
    Found := False;
    for J := 0 to Wanted.Count - 1 do
      Found := Found or MatchesPattern(Wanted.At(J).AsString, FValues.KeyAt(I));
    if Found = Keep then
      Values.Add(FValues.KeyAt(I), FValues.At(I));
  end;
  Result := TAttributeBag.Create(Values);
end;

function TAttributeBag.CallMember(const Name: string; const Args: array of TData;
  out Value: TData): Boolean;
var
  Merged, First: TData;
  I: Integer;
  Key, Text: string;
begin
  Result := True;
  First := TData.Null;
  if Length(Args) > 0 then
    First := Args[0];
  if (Name = 'merge') or (Name = 'class') or (Name = 'style') then
  begin
    if Name <> 'merge' then
    begin
      Merged := TData.Map;
      if Name = 'class' then
        Merged[Name] := ConditionalText(First, ' ')
      else
        Merged[Name] := ConditionalText(First, '; ');
      First := Merged;
    end;
    Merged := First.Copy;
    if Merged.Kind <> dkMap then
      Merged := TData.Map;
    for I := 0 to FValues.Count - 1 do
    begin
      Key := FValues.KeyAt(I);
      Text := Merged[Key].AsString;
      { Classes and styles add up. For others, the tag wins over the default. }
      if (Key = 'class') and (Text <> '') then
        Merged[Key] := Text + ' ' + FValues.At(I).AsString
      else if (Key = 'style') and (Text <> '') then
        Merged[Key] := Text + '; ' + FValues.At(I).AsString
      else
        Merged[Key] := FValues.At(I);
    end;
    Value := TAttributeBag.Create(Merged);
  end
  else if Name = 'get' then
  begin
    Value := FValues[First.AsString];
    if Value.IsNull and (Length(Args) > 1) then
      Value := Args[1];
  end
  else if Name = 'has' then
    Value := FValues.Has(First.AsString)
  else if Name = 'only' then
    Value := Selected(First, True)
  else if Name = 'except' then
    Value := Selected(First, False)
  else if Name = 'whereStartsWith' then
    Value := Selected(First.AsString + '*', True)
  else if Name = 'whereDoesntStartWith' then
    Value := Selected(First.AsString + '*', False)
  else if Name = 'isEmpty' then
    Value := FValues.Count = 0
  else
    Result := inherited CallMember(Name, Args, Value);
end;

{ TSlot }

function TSlot.ToText: string;
begin
  Result := FHtml;
end;

function TSlot.TextIsHtml: Boolean;
begin
  Result := True;
end;

function TSlot.ToData: TData;
begin
  Result := FHtml;
end;

function TSlot.GetMember(const Name: string; out Value: TData): Boolean;
begin
  Result := True;
  if Name = 'isEmpty' then
    Value := Trim(FHtml) = ''
  else if Name = 'isNotEmpty' then
    Value := Trim(FHtml) <> ''
  else if Name = 'attributes' then
    Value := FAttributes
  else
    Result := inherited GetMember(Name, Value);
end;

{ Files }

function ViewsPath: string;
begin
  Result := BasePath('resources/views/');
end;

{ '' when there is none }
function FindView(const Name: string): string;
var
  Path: string;
  I: Integer;
begin
  Result := '';
  { A name may come from input. }
  if (Name = '') or (Pos('..', Name) > 0) or (Name[1] in ['/', '.']) or (Pos(#0, Name) > 0) then Exit;
  Path := StringReplace(Name, '.', '/', [rfReplaceAll]);
  if not IsPlainPath(Path) then Exit;
  Path := ViewsPath + Path;
  for I := 0 to High(Extensions) do
    if FileExists(Path + Extensions[I]) then
      Exit(Path + Extensions[I]);
end;

function ViewExists(const Name: string): Boolean;
begin
  Result := FindView(Name) <> '';
end;

function LoadTemplate(const Name: string): ITemplate;
var
  Path: string;
  Search: TSearchRec;
  Age: TDateTime;
  Size: Int64;
  I, Index: Integer;
begin
  Path := FindView(Name);
  if (Path = '') or (FindFirst(Path, 0, Search) <> 0) then
    raise EParavel.CreateFmt('There is no view "%s" in resources/views.', [Name]);
  Age := Search.TimeStamp;
  Size := Search.Size;
  FindClose(Search);
  EnterCriticalSection(Lock);
  try
    Index := -1;
    for I := 0 to High(Cache) do
      if Cache[I].Path = Path then
        Index := I;
    if (Index >= 0) and (Cache[Index].Age = Age) and (Cache[Index].Size = Size) then
      Exit(Cache[Index].Template);
  finally
    LeaveCriticalSection(Lock);
  end;
  Result := TTemplate.Create(Name, ReadFileText(Path));
  { Times have whole seconds. A file that was just written may change again within
    the same one. }
  if (SysUtils.Now - Age) * SecsPerDay < 2 then
    Age := -1;
  EnterCriticalSection(Lock);
  try
    Index := -1;
    for I := 0 to High(Cache) do
      if Cache[I].Path = Path then
        Index := I;
    if Index < 0 then
    begin
      Index := Length(Cache);
      SetLength(Cache, Index + 1);
    end;
    { Another thread may still use the old one, and frees it then. }
    Cache[Index].Path := Path;
    Cache[Index].Age := Age;
    Cache[Index].Size := Size;
    Cache[Index].Template := Result;
  finally
    LeaveCriticalSection(Lock);
  end;
end;

{ TRenderer }

constructor TRenderer.Create;
begin
  inherited Create;
  FSections := TData.Map;
  FStacks := TData.Map;
  FOnce := TStringList.Create;
end;

destructor TRenderer.Destroy;
begin
  FOnce.Free;
  inherited Destroy;
end;

procedure TRenderer.Write(const S: string);
begin
  if S = '' then Exit;
  if FSize + Length(S) > Length(FOutput) then
    SetLength(FOutput, (FSize + Length(S)) * 2);
  Move(S[1], FOutput[FSize + 1], Length(S));
  Inc(FSize, Length(S));
end;

procedure TRenderer.BeginCapture(out Output: string; out Size: Integer);
begin
  Output := FOutput;
  Size := FSize;
  FOutput := '';
  FSize := 0;
end;

function TRenderer.EndCapture(const Output: string; Size: Integer): string;
begin
  Result := Copy(FOutput, 1, FSize);
  FOutput := Output;
  FSize := Size;
end;

function TRenderer.Capture(List: TList; var Vars: TData): string;
var
  Output: string;
  Size: Integer;
begin
  BeginCapture(Output, Size);
  try
    RunNodes(List, Vars);
  finally
    Result := EndCapture(Output, Size);
  end;
end;

function EchoText(const Value: TData): string;
begin
  if (Value.Kind = dkHtml) or (Value.Kind = dkObject) and Value.AsObject.TextIsHtml then
    Result := Value.AsString
  else
    Result := EscapeHtml(Value.AsString);
end;

procedure TRenderer.RunNodes(List: TList; var Vars: TData);
var
  I: Integer;
  Node: TNode;
begin
  for I := 0 to List.Count - 1 do
  begin
    if FFlow <> flNormal then Exit;
    Node := TNode(List[I]);
    if Node.Kind = nkText then
      Write(Node.Text)
    else
      try
        RunNode(Node, Vars);
      except
        { The place is not known where the error comes from. The innermost view is
          the right one. }
        on E: EView do raise;
        on E: EParavel do
          if Assigned(KeepError) and KeepError(E) then
            raise
          else
            raise ViewError(FTemplate.Name, E.Message, Node.Line);
      end;
  end;
end;

procedure TRenderer.RunForeach(Node: TNode; var Vars: TData);
var
  Items, OldLoop: TData;
  I, Count: Integer;
  Loop: TLoop;
begin
  Items := Eval(Node.Args[0], Vars);
  if not Items.IsIterable and not Items.IsNull then
    raise EParavel.CreateFmt('A loop cannot go through %s.', [KindName(Items)]);
  Count := Items.Count;
  if Count = 0 then
  begin
    if Node.Branches.Count > 1 then
      RunNodes(TBranch(Node.Branches[1]).Body, Vars);
    Exit;
  end;
  OldLoop := Vars['loop'];
  Loop := TLoop.Create;
  Loop.Total := Count;
  Loop.Parent := FLoop;
  Loop.Depth := 1;
  if FLoop <> nil then
    Loop.Depth := FLoop.Depth + 1;
  FLoop := Loop;
  try
    for I := 0 to Count - 1 do
    begin
      Loop.Index := I;
      Vars['loop'] := Loop;
      if Node.KeyName <> '' then
        Vars[Node.KeyName] := Items.KeyAt(I);
      Vars[Node.ItemName] := Items.At(I);
      RunNodes(TBranch(Node.Branches[0]).Body, Vars);
      if FFlow = flBreak then
      begin
        FFlow := flNormal;
        Break;
      end;
      FFlow := flNormal;
    end;
  finally
    FLoop := Loop.Parent;
    if OldLoop.IsNull then
      Vars.Remove('loop')
    else
      Vars['loop'] := OldLoop;
    Loop.Free;
  end;
end;

procedure MergeInto(var Vars: TData; const Values: TData);
var
  I: Integer;
begin
  if Values.Kind = dkMap then
    for I := 0 to Values.Count - 1 do
      Vars[Values.KeyAt(I)] := Values.At(I);
end;

procedure TRenderer.RunInclude(Node: TNode; var Vars: TData);
var
  First, Name, Inner: TData;
  At, I: Integer;
  Outer: TLoop;
begin
  At := 0;
  First := Eval(Node.Args[0], Vars);
  if (Node.Text = 'includewhen') or (Node.Text = 'includeunless') then
  begin
    if First.AsBoolean <> (Node.Text = 'includewhen') then Exit;
    if Length(Node.Args) < 2 then
      raise EParavel.Create('The name of the view is missing.');
    At := 1;
    First := Eval(Node.Args[1], Vars);
  end;
  Name := First;
  if Node.Text = 'includefirst' then
  begin
    Name := TData.Null;
    for I := 0 to First.Count - 1 do
      if Name.IsNull and ViewExists(First.At(I).AsString) then
        Name := First.At(I);
    if Name.IsNull then
      raise EParavel.Create('None of the views exists.');
  end;
  if (Node.Text = 'includeif') and not ViewExists(Name.AsString) then Exit;
  { What the other view changes stays there. }
  Inner := Vars.Copy;
  if High(Node.Args) > At then
    MergeInto(Inner, Eval(Node.Args[At + 1], Vars));
  Outer := FLoop;
  RunTemplate(LoadTemplate(Name.AsString), Inner);
  FLoop := Outer;
end;

function TRenderer.AttributeValues(Node: TNode; var Vars: TData): TData;
var
  I, J: Integer;
  Item: TAttribute;
  Value, Bag: TData;
  Text: string;
begin
  Result := TData.Map;
  if Node.Attributes = nil then Exit;
  for I := 0 to Node.Attributes.Count - 1 do
  begin
    Item := TAttribute(Node.Attributes[I]);
    case Item.Kind of
      akFlag: Result[Item.Name] := True;
      akExpression: Result[Item.Name] := Eval(Item.Expr, Vars);
      akBag:
        begin
          Value := Eval(Item.Expr, Vars);
          if (Value.Kind = dkObject) and (Value.AsObject is TAttributeBag) then
          begin
            Bag := TAttributeBag(Value.AsObject).FValues;
            for J := 0 to Bag.Count - 1 do
              Result[Bag.KeyAt(J)] := Bag.At(J);
          end;
        end;
    else
      begin
        { It is escaped when the component writes it, and not twice. }
        Text := '';
        for J := 0 to Item.Parts.Count - 1 do
          if TNode(Item.Parts[J]).Kind = nkText then
            Text := Text + TNode(Item.Parts[J]).Text
          else if TNode(Item.Parts[J]).Kind in [nkEcho, nkRaw] then
            Text := Text + Eval(TNode(Item.Parts[J]).Args[0], Vars).AsString
          else
            raise EParavel.CreateFmt('The value of %s can only have {{ }} in it.', [Item.Name]);
        Result[Item.Name] := Text;
      end;
    end;
  end;
end;

{ message-type is $messageType in the component. }
function CamelCase(const S: string): string;
begin
  Result := StudlyCase(S);
  if Result <> '' then
    Result[1] := LowerCase(Result[1]);
end;

procedure TRenderer.RunComponent(Node: TNode; var Vars: TData);
var
  Name, Html: string;
  Values, Inner, Rest: TData;
  Body: TList;
  I: Integer;
  Child: TNode;
  Slot: TSlot;
  Outer: TLoop;
  Output: string;
  Size: Integer;
begin
  Name := Copy(Node.Text, 3, MaxInt);
  Values := AttributeValues(Node, Vars);
  if Name = 'dynamic-component' then
  begin
    Name := Values['component'].AsString;
    Values.Remove('component');
  end;
  Inner := TData.Map;
  Html := '';
  if Node.Branches <> nil then
  begin
    { The slots see the variables of the page and not those of the component. }
    Body := TBranch(Node.Branches[0]).Body;
    BeginCapture(Output, Size);
    try
      for I := 0 to Body.Count - 1 do
      begin
        Child := TNode(Body[I]);
        if Child.Kind <> nkSlot then
        begin
          if Child.Kind = nkText then
            Write(Child.Text)
          else if FFlow = flNormal then
            RunNode(Child, Vars);
          Continue;
        end;
        Slot := TSlot.Create;
        Rest := AttributeValues(Child, Vars);
        if Child.ItemName = '' then
        begin
          Child.ItemName := Rest['name'].AsString;
          Rest.Remove('name');
        end;
        Slot.FAttributes := TAttributeBag.Create(Rest);
        if Child.Branches <> nil then
          Slot.FHtml := Trim(Capture(TBranch(Child.Branches[0]).Body, Vars));
        Inner[CamelCase(Child.ItemName)] := Slot;
      end;
    finally
      Html := EndCapture(Output, Size);
    end;
  end;
  Slot := TSlot.Create;
  Slot.FHtml := Trim(Html);
  Slot.FAttributes := TAttributeBag.Create(TData.Map);
  Inner['slot'] := Slot;
  for I := 0 to Values.Count - 1 do
    Inner[CamelCase(Values.KeyAt(I))] := Values.At(I);
  Inner['attributes'] := TAttributeBag.Create(Values);
  Name := 'components.' + Name;
  if not ViewExists(Name) and ViewExists(Name + '.index') then
    Name := Name + '.index';
  Outer := FLoop;
  FLoop := nil;
  RunTemplate(LoadTemplate(Name), Inner);
  FLoop := Outer;
end;

{ @props(['type' => 'info', 'message']): these are variables, and all the others
  stay in $attributes. }
procedure TRenderer.RunProps(Node: TNode; var Vars: TData);
var
  Names, Values, Rest, Default: TData;
  I, J: Integer;
  Name, Found: string;
  Bag: TData;
begin
  Names := Eval(Node.Args[0], Vars);
  Bag := Vars['attributes'];
  Values := TData.Map;
  if (Bag.Kind = dkObject) and (Bag.AsObject is TAttributeBag) then
    Values := TAttributeBag(Bag.AsObject).FValues;
  Rest := Values.Copy;
  for I := 0 to Names.Count - 1 do
  begin
    Name := Names.KeyAt(I);
    Default := Names.At(I);
    if StrToIntDef(Name, -1) >= 0 then
    begin
      Name := Default.AsString;
      Default := TData.Null;
    end;
    Found := '';
    for J := 0 to Values.Count - 1 do
      if CamelCase(Values.KeyAt(J)) = CamelCase(Name) then
        Found := Values.KeyAt(J);
    if Found <> '' then
    begin
      Vars[Name] := Values[Found];
      Rest.Remove(Found);
    end
    { A slot can take the place of a property. }
    else if not Vars.Has(Name) then
      Vars[Name] := Default;
  end;
  for I := 0 to Rest.Count - 1 do
    Vars.Remove(CamelCase(Rest.KeyAt(I)));
  Vars['attributes'] := TAttributeBag.Create(Rest);
end;

procedure TRenderer.SetSection(const Name, Content: string);
begin
  { The page runs before its layout. What is there already wins, and @parent in it
    stands for what the layout has. }
  if FSections.Has(Name) then
    FSections[Name] := StringReplace(FSections[Name].AsString, ParentMark, Content, [rfReplaceAll])
  else
    FSections[Name] := Content;
end;

{ @livewire('note-list', ['user' => $user], key($id)), or the tag }
procedure TRenderer.RunLivewire(Node: TNode; var Vars: TData);
var
  Name: string;
  Params, Given: TData;
begin
  if not Assigned(MountComponent) then
    raise EParavel.Create('Livewire needs Paravel.Livewire in the uses clause of the program.');
  Name := Node.ItemName;
  if Name <> '' then
    Params := AttributeValues(Node, Vars)
  else
  begin
    Name := Eval(Node.Args[0], Vars).AsString;
    Params := TData.Map;
    if High(Node.Args) > 0 then
    begin
      Given := Eval(Node.Args[1], Vars);
      if Given.Kind = dkMap then
        Params := Given.Copy;
    end;
    if High(Node.Args) > 1 then
      Params['wire:key'] := Eval(Node.Args[2], Vars);
  end;
  Write(MountComponent(Name, Params, Node.Text));
end;

procedure TRenderer.RunNode(Node: TNode; var Vars: TData);
begin
  if not FMarks or not Node.IsBlock then
  begin
    RunKind(Node, Vars);
    Exit;
  end;
  Write('<!--[if BLOCK]><![endif]-->');
  RunKind(Node, Vars);
  Write('<!--[if ENDBLOCK]><![endif]-->');
end;

procedure TRenderer.RunKind(Node: TNode; var Vars: TData);
var
  I, Count: Integer;
  Value, Items, Old: TData;
  Branch: TBranch;
  Name, Text: string;
  Args: TDataArray;
  Found: Boolean;
begin
  case Node.Kind of
    nkText: Write(Node.Text);
    nkEcho: Write(EchoText(Eval(Node.Args[0], Vars)));
    nkRaw: Write(Eval(Node.Args[0], Vars).AsString);
    nkIf:
      for I := 0 to Node.Branches.Count - 1 do
      begin
        Branch := TBranch(Node.Branches[I]);
        if Branch.IsElse then
          Found := True
        else
        begin
          Value := Eval(Branch.Condition, Vars);
          Found := Value.AsBoolean;
          if (I = 0) and (Node.Text = 'hassection') then
            Found := Trim(FSections[Value.AsString].AsString) <> ''
          else if (I = 0) and (Node.Text = 'sectionmissing') then
            Found := Trim(FSections[Value.AsString].AsString) = '';
        end;
        if Found then
        begin
          RunNodes(Branch.Body, Vars);
          Exit;
        end;
      end;
    nkSwitch:
      begin
        Value := Eval(Node.Args[0], Vars);
        Count := -1;
        for I := 0 to Node.Branches.Count - 1 do
          if (Count < 0) and not TBranch(Node.Branches[I]).IsElse and
            Value.Equals(Eval(TBranch(Node.Branches[I]).Condition, Vars)) then
            Count := I;
        if Count < 0 then
          for I := 0 to Node.Branches.Count - 1 do
            if TBranch(Node.Branches[I]).IsElse then
              Count := I;
        if Count < 0 then Exit;
        { Without @break, the next case runs as well. }
        for I := Count to Node.Branches.Count - 1 do
        begin
          RunNodes(TBranch(Node.Branches[I]).Body, Vars);
          if FFlow <> flNormal then Break;
        end;
        if FFlow = flBreak then
          FFlow := flNormal;
      end;
    nkForeach: RunForeach(Node, Vars);
    nkFor, nkWhile:
      begin
        I := 0;
        if Node.Kind = nkFor then
        begin
          Eval(Node.Args[0], Vars);
          I := 1;
        end;
        while Eval(Node.Args[I], Vars).AsBoolean do
        begin
          RunNodes(TBranch(Node.Branches[0]).Body, Vars);
          if FFlow = flBreak then
          begin
            FFlow := flNormal;
            Break;
          end;
          FFlow := flNormal;
          if Node.Kind = nkFor then
            Eval(Node.Args[2], Vars);
        end;
      end;
    nkBreak, nkContinue:
      if (Length(Node.Args) = 0) or Eval(Node.Args[0], Vars).AsBoolean then
        if Node.Kind = nkBreak then
          FFlow := flBreak
        else
          FFlow := flContinue;
    nkCode:
      for I := 0 to High(Node.Args) do
        Eval(Node.Args[I], Vars);
    nkInclude: RunInclude(Node, Vars);
    nkEach:
      begin
        if Length(Node.Args) < 3 then
          raise EParavel.Create('@each needs a view, a list and the name of a variable.');
        Name := Eval(Node.Args[0], Vars).AsString;
        Items := Eval(Node.Args[1], Vars);
        Text := Eval(Node.Args[2], Vars).AsString;
        for I := 0 to Items.Count - 1 do
        begin
          Value := TData.Map;
          Value['key'] := Items.KeyAt(I);
          Value[Text] := Items.At(I);
          RunTemplate(LoadTemplate(Name), Value);
        end;
        if (Items.Count = 0) and (Length(Node.Args) > 3) then
        begin
          Value := TData.Map;
          RunTemplate(LoadTemplate(Eval(Node.Args[3], Vars).AsString), Value);
        end;
      end;
    { RunTemplate does it at the end. }
    nkExtends: ;
    nkSection:
      begin
        Name := Eval(Node.Args[0], Vars).AsString;
        if Length(Node.Args) > 1 then
        begin
          SetSection(Name, EchoText(Eval(Node.Args[1], Vars)));
          Exit;
        end;
        Text := Capture(TBranch(Node.Branches[0]).Body, Vars);
        if Node.Text = 'overwrite' then
          FSections[Name] := Text
        else if Node.Text = 'append' then
          FSections[Name] := FSections[Name].AsString + Text
        else
          SetSection(Name, Text);
        if Node.Text = 'show' then
          Write(StringReplace(FSections[Name].AsString, ParentMark, '', [rfReplaceAll]));
      end;
    nkYield:
      begin
        Name := Eval(Node.Args[0], Vars).AsString;
        if FSections.Has(Name) then
          Write(StringReplace(FSections[Name].AsString, ParentMark, '', [rfReplaceAll]))
        else if Length(Node.Args) > 1 then
          Write(EchoText(Eval(Node.Args[1], Vars)));
      end;
    nkParent: Write(ParentMark);
    nkPush:
      begin
        Name := Eval(Node.Args[0], Vars).AsString;
        if Node.Text = 'pushonce' then
        begin
          Text := FTemplate.Name + ':' + IntToStr(Node.Line);
          if Length(Node.Args) > 1 then
            Text := Eval(Node.Args[1], Vars).AsString;
          if FOnce.IndexOf(Text) >= 0 then Exit;
          FOnce.Add(Text);
        end;
        Text := Capture(TBranch(Node.Branches[0]).Body, Vars);
        if Node.Text = 'prepend' then
          FStacks[Name] := Text + FStacks[Name].AsString
        else
          FStacks[Name] := FStacks[Name].AsString + Text;
      end;
    { Finish puts it in, so that a component further down can still push. }
    nkStack: Write(StackMark + Eval(Node.Args[0], Vars).AsString + #0);
    nkOnce:
      begin
        if FOnce.IndexOf(Node.Text) >= 0 then Exit;
        FOnce.Add(Node.Text);
        RunNodes(TBranch(Node.Branches[0]).Body, Vars);
      end;
    nkComponent: RunComponent(Node, Vars);
    nkSlot: raise EParavel.Create('<x-slot> has to be right inside of a component.');
    nkProps: RunProps(Node, Vars);
    nkClass: Write('class="' + EscapeHtml(ConditionalText(Eval(Node.Args[0], Vars), ' ')) + '"');
    nkStyle: Write('style="' + EscapeHtml(ConditionalText(Eval(Node.Args[0], Vars), '; ')) + '"');
    nkFlag:
      if Eval(Node.Args[0], Vars).AsBoolean then
        Write(Node.Text);
    nkJson: Write(ToJson(Eval(Node.Args[0], Vars)));
    nkJs: Write(ToScript(Eval(Node.Args[0], Vars)));
    nkCsrf:
      begin
        Name := '';
        I := Functions.IndexOf('csrf_token');
        if I >= 0 then
          Name := TViewFunction(Pointer(Functions.Objects[I]))([]).AsString;
        Write('<input type="hidden" name="_token" value="' + EscapeHtml(Name) +
          '" autocomplete="off">');
      end;
    nkMethod:
      Write('<input type="hidden" name="_method" value="' +
        EscapeHtml(UpperCase(Eval(Node.Args[0], Vars).AsString)) + '">');
    nkError:
      begin
        Value := FindVariable('errors', Vars, True);
        Items := Eval(Node.Args[0], Vars);
        Found := False;
        if Value.Kind = dkObject then
          Found := CallMethod(Value, 'has', [Items]).AsBoolean;
        if not Found then
        begin
          if Node.Branches.Count > 1 then
            RunNodes(TBranch(Node.Branches[1]).Body, Vars);
          Exit;
        end;
        Old := Vars['message'];
        Vars['message'] := CallMethod(Value, 'first', [Items]);
        RunNodes(TBranch(Node.Branches[0]).Body, Vars);
        Vars['message'] := Old;
      end;
    nkSession:
      begin
        I := Functions.IndexOf('session');
        if I < 0 then Exit;
        Items := Eval(Node.Args[0], Vars);
        Value := TViewFunction(Pointer(Functions.Objects[I]))([Items]);
        if Value.IsNull then Exit;
        Old := Vars['value'];
        Vars['value'] := Value;
        RunNodes(TBranch(Node.Branches[0]).Body, Vars);
        Vars['value'] := Old;
      end;
    nkDirective:
      begin
        SetLength(Args, Length(Node.Args));
        for I := 0 to High(Args) do
          Args[I] := Eval(Node.Args[I], Vars);
        Write(TViewFunction(Pointer(Directives.Objects[Directives.IndexOf(Node.Text)]))(Args).AsString);
      end;
    nkLivewire: RunLivewire(Node, Vars);
    nkScript:
      begin
        if not Assigned(KeepScript) then
          raise EParavel.Create('@script only works in the view of a Livewire component.');
        KeepScript(Node.Text, Capture(TBranch(Node.Branches[0]).Body, Vars));
      end;
    nkDump:
      Write('<pre>' + EscapeHtml(ToJson(Eval(Node.Args[0], Vars), True)) + '</pre>');
  end;
end;

procedure TRenderer.RunTemplate(const Template: ITemplate; var Vars: TData);
var
  Outer: ITemplate;
  I: Integer;
  Node, Parent: TNode;
  Output, Html, Name: string;
  Size: Integer;
begin
  if FDepth > 100 then
    raise EParavel.CreateFmt('The view "%s" includes itself.', [Template.Name]);
  Outer := FTemplate;
  FTemplate := Template;
  Inc(FDepth);
  try
    Parent := nil;
    for I := 0 to Template.Nodes.Count - 1 do
    begin
      Node := TNode(Template.Nodes[I]);
      if Node.Kind = nkExtends then
        Parent := Node;
    end;
    if Parent = nil then
    begin
      RunNodes(Template.Nodes, Vars);
      Exit;
    end;
    { The sections first. What is between them is mostly empty lines. }
    BeginCapture(Output, Size);
    try
      RunNodes(Template.Nodes, Vars);
    finally
      Html := EndCapture(Output, Size);
    end;
    Write(TrimLeft(Html));
    try
      Name := Eval(Parent.Args[0], Vars).AsString;
      RunTemplate(LoadTemplate(Name), Vars);
    except
      on E: EView do raise;
      on E: EParavel do raise ViewError(Template.Name, E.Message, Parent.Line);
    end;
  finally
    Dec(FDepth);
    FTemplate := Outer;
  end;
end;

function TRenderer.Finish: string;
var
  At, Stop: Integer;
  Name: string;
begin
  Result := Copy(FOutput, 1, FSize);
  repeat
    At := Pos(StackMark, Result);
    if At = 0 then Exit;
    Stop := PosEx(#0, Result, At + Length(StackMark));
    Name := Copy(Result, At + Length(StackMark), Stop - At - Length(StackMark));
    Result := Copy(Result, 1, At - 1) + FStacks[Name].AsString + Copy(Result, Stop + 1, MaxInt);
  until False;
end;

function Render(const Template: ITemplate; const Data: TData; Marks: Boolean = False): string;
var
  Renderer: TRenderer;
  Vars: TData;
  Scope: TScope;
begin
  { Loops, slots and attributes are only needed until the end. Relations that a
    view loads belong to models that live longer, so with an outer scope there is
    no new one. }
  Scope := nil;
  if TScope.Current = nil then
    Scope := TScope.Create;
  Renderer := TRenderer.Create;
  Renderer.FMarks := Marks;
  try
    Vars := Data.Copy;
    if Vars.Kind <> dkMap then
      Vars := TData.Map;
    Renderer.RunTemplate(Template, Vars);
    Result := Renderer.Finish;
  finally
    Renderer.Free;
    Scope.Free;
  end;
end;

function RenderView(const Name: string; const Data: TData): string;
begin
  Result := Render(LoadTemplate(Name), Data);
end;

function RenderView(const Name: string; const Data: TData; Marks: Boolean): string;
begin
  Result := Render(LoadTemplate(Name), Data, Marks);
end;

function RenderText(const Source: string; const Data: TData): string;
begin
  Result := Render(TTemplate.Create('text', Source), Data);
end;

function RenderText(const Source: string; const Data: TData; Marks: Boolean): string;
begin
  Result := Render(TTemplate.Create('text', Source), Data, Marks);
end;

procedure Register(List: TStringList; const Name: string; Func: TViewFunction);
var
  Index: Integer;
begin
  Index := List.IndexOf(LowerCase(Name));
  if Index >= 0 then
    List.Objects[Index] := TObject(Pointer(@Func))
  else
    List.AddObject(LowerCase(Name), TObject(Pointer(@Func)));
end;

procedure RegisterViewFunction(const Name: string; Func: TViewFunction);
begin
  Register(Functions, Name, Func);
end;

procedure RegisterDirective(const Name: string; Func: TViewFunction);
begin
  Register(Directives, Name, Func);
end;

procedure ShareView(const Name: string; const Value: TData);
begin
  Shared[Name] := Value;
end;

procedure ShareRequest(const Name: string; const Value: TData);
begin
  RequestShared[Name] := Value;
end;

function RequestShare(const Name: string): TData;
begin
  Result := RequestShared[Name];
end;

procedure ClearRequestShare;
begin
  RequestShared := TData.Null;
end;

{ Functions }

function Arg(const Args: array of TData; Index: Integer; const Default: TData): TData;
begin
  if Index <= High(Args) then
    Result := Args[Index]
  else
    Result := Default;
end;

function Need(const Args: array of TData; Index: Integer): TData;
begin
  if Index > High(Args) then
    raise EParavel.CreateFmt('The function needs %d values.', [Index + 1]);
  Result := Args[Index];
end;

function FnCount(const Args: array of TData): TData;
begin
  if not Need(Args, 0).IsIterable then
    raise EParavel.CreateFmt('count() cannot count %s.', [KindName(Args[0])]);
  Result := Args[0].Count;
end;

function FnLength(const Args: array of TData): TData;
begin
  Result := CharCount(Need(Args, 0).AsString);
end;

{ Also for Korean and other letters }
function FnUpper(const Args: array of TData): TData;
begin
  Result := UTF8Encode(WideUpperCase(UTF8Decode(Need(Args, 0).AsString)));
end;

function FnLower(const Args: array of TData): TData;
begin
  Result := UTF8Encode(WideLowerCase(UTF8Decode(Need(Args, 0).AsString)));
end;

function FnUcfirst(const Args: array of TData): TData;
var
  S: string;
begin
  S := Need(Args, 0).AsString;
  if S <> '' then
    S[1] := UpCase(S[1]);
  Result := S;
end;

function FnTitle(const Args: array of TData): TData;
var
  S: string;
  I: Integer;
begin
  S := Need(Args, 0).AsString;
  for I := 1 to Length(S) do
    if (I = 1) or (S[I - 1] in [' ', '-', #9, #10]) then
      S[I] := UpCase(S[I]);
  Result := S;
end;

function FnTrim(const Args: array of TData): TData;
begin
  Result := Trim(Need(Args, 0).AsString);
end;

function FnReplace(const Args: array of TData): TData;
begin
  if Need(Args, 0).AsString = '' then
    Exit(Need(Args, 2).AsString);
  Result := StringReplace(Need(Args, 2).AsString, Args[0].AsString, Args[1].AsString, [rfReplaceAll]);
end;

function FnSubstr(const Args: array of TData): TData;
var
  S: string;
  From, Count, Size: Integer;
begin
  S := Need(Args, 0).AsString;
  Size := CharCount(S);
  From := EnsureRange(Need(Args, 1).AsInteger, -Size, Size);
  if From < 0 then
    Inc(From, Size);
  Count := Size;
  if High(Args) > 1 then
    Count := EnsureRange(Args[2].AsInteger, -Size, Size);
  if Count < 0 then
    Count := Size - From + Count;
  Result := CharCopy(S, From + 1, Count);
end;

function FnNumberFormat(const Args: array of TData): TData;
var
  Format: TFormatSettings;
  Text, Point, Comma: string;
begin
  Format := PlainFormat;
  Text := FloatToStrF(Need(Args, 0).AsFloat, ffNumber, 18,
    EnsureRange(Arg(Args, 1, 0).AsInteger, 0, 15), Format);
  Point := Arg(Args, 2, '.').AsString;
  Comma := Arg(Args, 3, ',').AsString;
  Text := StringReplace(Text, ',', #1, [rfReplaceAll]);
  Text := StringReplace(Text, '.', Point, []);
  Result := StringReplace(Text, #1, Comma, [rfReplaceAll]);
end;

function FnDate(const Args: array of TData): TData;
var
  Moment: TDateTime;
begin
  Moment := Now;
  if High(Args) > 0 then
    Moment := Args[1].AsDateTime;
  Result := FormatDate(Need(Args, 0).AsString, Moment);
end;

function FnNow(const Args: array of TData): TData;
begin
  Result := Now;
end;

function FnRound(const Args: array of TData): TData;
var
  Places: Integer;
  Factor, Number: Double;
begin
  Places := EnsureRange(Arg(Args, 1, 0).AsInteger, -15, 15);
  Factor := Power(10, Places);
  Number := Need(Args, 0).AsFloat * Factor;
  { Half goes away from zero, not to the even number. }
  if Number < 0 then
    Number := -Int(-Number + 0.5)
  else
    Number := Int(Number + 0.5);
  Result := Number / Factor;
end;

function FnFloor(const Args: array of TData): TData;
begin
  Result := Int64(Floor64(Need(Args, 0).AsFloat));
end;

function FnCeil(const Args: array of TData): TData;
begin
  Result := Int64(Ceil64(Need(Args, 0).AsFloat));
end;

function FnAbs(const Args: array of TData): TData;
begin
  Result := Need(Args, 0);
  if Result.AsFloat < 0 then
    Result := Calculate('-', 0, Result);
end;

function Extreme(const Args: array of TData; Sign: Integer): TData;
var
  Items: TData;
  I: Integer;
begin
  Items := Need(Args, 0);
  if High(Args) > 0 then
  begin
    Items := TData.List;
    for I := 0 to High(Args) do
      Items.Add(Args[I]);
  end;
  Result := Items.At(0);
  for I := 1 to Items.Count - 1 do
    if Items.At(I).CompareTo(Result) * Sign > 0 then
      Result := Items.At(I);
end;

function FnMin(const Args: array of TData): TData;
begin
  Result := Extreme(Args, -1);
end;

function FnMax(const Args: array of TData): TData;
begin
  Result := Extreme(Args, 1);
end;

function FnImplode(const Args: array of TData): TData;
var
  I: Integer;
  Text: string;
begin
  Text := '';
  for I := 0 to Need(Args, 1).Count - 1 do
  begin
    if I > 0 then
      Text := Text + Args[0].AsString;
    Text := Text + Args[1].At(I).AsString;
  end;
  Result := Text;
end;

function FnExplode(const Args: array of TData): TData;
var
  Text, Mark: string;
  At: Integer;
begin
  Mark := Need(Args, 0).AsString;
  Text := Need(Args, 1).AsString;
  if Mark = '' then
    raise EParavel.Create('explode() needs a separator.');
  Result := TData.List;
  repeat
    At := Pos(Mark, Text);
    if At = 0 then Break;
    Result.Add(Copy(Text, 1, At - 1));
    Delete(Text, 1, At + Length(Mark) - 1);
  until False;
  Result.Add(Text);
end;

function FnInArray(const Args: array of TData): TData;
var
  I: Integer;
begin
  Result := False;
  for I := 0 to Need(Args, 1).Count - 1 do
    if Args[1].At(I).Equals(Args[0]) then
      Result := True;
end;

function FnArrayWrap(const Args: array of TData): TData;
begin
  Result := Need(Args, 0);
  if Result.IsIterable then Exit;
  Result := TData.List;
  Result.Add(Args[0]);
end;

function FnArrayKeys(const Args: array of TData): TData;
var
  I: Integer;
begin
  Result := TData.List;
  for I := 0 to Need(Args, 0).Count - 1 do
    Result.Add(Args[0].KeyAt(I));
end;

function FnArrayValues(const Args: array of TData): TData;
var
  I: Integer;
begin
  Result := TData.List;
  for I := 0 to Need(Args, 0).Count - 1 do
    Result.Add(Args[0].At(I));
end;

function FnRange(const Args: array of TData): TData;
var
  I, Stop: Int64;
begin
  Result := TData.List;
  I := Need(Args, 0).AsInteger;
  Stop := Need(Args, 1).AsInteger;
  if Abs(Stop - I) > 100000 then
    raise EParavel.Create('range() has too many numbers.');
  while I <> Stop do
  begin
    Result.Add(I);
    Inc(I, Sign(Stop - I));
  end;
  Result.Add(I);
end;

function FnJson(const Args: array of TData): TData;
begin
  Result := TData.Html(ToJson(Need(Args, 0)));
end;

function FnJs(const Args: array of TData): TData;
begin
  Result := TData.Html(ToScript(Need(Args, 0)));
end;

function FnNl2br(const Args: array of TData): TData;
begin
  (* The text is escaped here, so that {!! nl2br($text) !!} is safe. e() marks what
    is escaped already. *)
  Result := Need(Args, 0);
  Result := TData.Html(StringReplace(EchoText(Result), #10, '<br>'#10, [rfReplaceAll]));
end;

function FnE(const Args: array of TData): TData;
begin
  Result := TData.Html(EchoText(Need(Args, 0)));
end;

function FnIsNull(const Args: array of TData): TData;
begin
  Result := Need(Args, 0).IsNull;
end;

function FnRepeat(const Args: array of TData): TData;
begin
  if Need(Args, 1).AsInteger * Length(Args[0].AsString) > 10000000 then
    raise EParavel.Create('str_repeat() would make too long a text.');
  Result := DupeString(Args[0].AsString, Args[1].AsInteger);
end;

function FnLimit(const Args: array of TData): TData;
var
  Text: string;
  Count: Integer;
begin
  Text := Need(Args, 0).AsString;
  Count := Arg(Args, 1, 100).AsInteger;
  if CharCount(Text) <= Count then
    Result := Text
  else
    Result := TrimRight(CharCopy(Text, 1, Count)) + Arg(Args, 2, '...').AsString;
end;

function FnSlug(const Args: array of TData): TData;
begin
  Result := Slug(Need(Args, 0).AsString);
end;

function FnPlural(const Args: array of TData): TData;
begin
  Result := Need(Args, 0).AsString;
  if Arg(Args, 1, 2).AsInteger <> 1 then
    Result := Plural(Result.AsString);
end;

function FnContains(const Args: array of TData): TData;
begin
  Result := Pos(Need(Args, 1).AsString, Args[0].AsString) > 0;
end;

function FnEnv(const Args: array of TData): TData;
begin
  Result := Env(Need(Args, 0).AsString, Arg(Args, 1, '').AsString);
end;

{ There are no other languages yet. Views that are ready for them work already. }
{ asset() is here, so that views without a server can be tried as well. }
function AssetUrl(const Path: string): string;
begin
  Result := Path;
  if (Pos('://', Path) > 0) or StartsWith('//', Path) then Exit;
  if not StartsWith('/', Path) then
    Result := '/' + Path;
  Result := ExcludeTrailingPathDelimiter(Env('ASSET_URL')) + Result;
end;

function FnAsset(const Args: array of TData): TData;
begin
  Result := AssetUrl(Need(Args, 0).AsString);
end;

initialization
  InitCriticalSection(Lock);
  Functions := TStringList.Create;
  Functions.Sorted := True;
  Directives := TStringList.Create;
  Directives.Sorted := True;
  ParentMark := #0'parent' + RandomToken(8);
  StackMark := #0'stack' + RandomToken(8);
  RegisterViewFunction('count', FnCount);
  RegisterViewFunction('strlen', FnLength);
  RegisterViewFunction('mb_strlen', FnLength);
  RegisterViewFunction('strtoupper', FnUpper);
  RegisterViewFunction('mb_strtoupper', FnUpper);
  RegisterViewFunction('Str::upper', FnUpper);
  RegisterViewFunction('strtolower', FnLower);
  RegisterViewFunction('mb_strtolower', FnLower);
  RegisterViewFunction('Str::lower', FnLower);
  RegisterViewFunction('ucfirst', FnUcfirst);
  RegisterViewFunction('Str::ucfirst', FnUcfirst);
  RegisterViewFunction('ucwords', FnTitle);
  RegisterViewFunction('Str::title', FnTitle);
  RegisterViewFunction('trim', FnTrim);
  RegisterViewFunction('str_replace', FnReplace);
  RegisterViewFunction('substr', FnSubstr);
  RegisterViewFunction('mb_substr', FnSubstr);
  RegisterViewFunction('Str::substr', FnSubstr);
  RegisterViewFunction('number_format', FnNumberFormat);
  RegisterViewFunction('date', FnDate);
  RegisterViewFunction('now', FnNow);
  RegisterViewFunction('round', FnRound);
  RegisterViewFunction('floor', FnFloor);
  RegisterViewFunction('ceil', FnCeil);
  RegisterViewFunction('abs', FnAbs);
  RegisterViewFunction('min', FnMin);
  RegisterViewFunction('max', FnMax);
  RegisterViewFunction('implode', FnImplode);
  RegisterViewFunction('join', FnImplode);
  RegisterViewFunction('explode', FnExplode);
  RegisterViewFunction('in_array', FnInArray);
  RegisterViewFunction('array_wrap', FnArrayWrap);
  RegisterViewFunction('array_keys', FnArrayKeys);
  RegisterViewFunction('array_values', FnArrayValues);
  RegisterViewFunction('range', FnRange);
  RegisterViewFunction('json_encode', FnJson);
  RegisterViewFunction('Js::from', FnJs);
  RegisterViewFunction('nl2br', FnNl2br);
  RegisterViewFunction('e', FnE);
  RegisterViewFunction('htmlspecialchars', FnE);
  RegisterViewFunction('is_null', FnIsNull);
  RegisterViewFunction('str_repeat', FnRepeat);
  RegisterViewFunction('Str::limit', FnLimit);
  RegisterViewFunction('Str::slug', FnSlug);
  RegisterViewFunction('Str::plural', FnPlural);
  RegisterViewFunction('str_contains', FnContains);
  RegisterViewFunction('Str::contains', FnContains);
  RegisterViewFunction('env', FnEnv);
  RegisterViewFunction('asset', FnAsset);

finalization
  Cache := nil;
  Directives.Free;
  Functions.Free;
end.
