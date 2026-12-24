{ Runs tests of fpcunit, which comes with Free Pascal, and tells how it went: as a list
  for people, or line by line for an IDE that shows the tests while they run.

    <program>                          all tests
    <program> --filter=Note            those with this text in their name, * for any text
    <program> --test=<unit>/<class>/<method>   this one; it can be there many times
    <program> --list                   only the names
    <program> --stop-on-failure

  The program ends with 1 when a test has failed. Nothing in here is about the web, so
  that other programs can use it too. }
unit Paravel.TestRunner;

{$mode delphi}{$H+}
{ The stack leads from a check that fails to the line of the test, but only when each
  function on the way has a frame. Those of fpcunit itself have none. }
{$stackframes on}

interface

uses
  SysUtils, Classes, fpcunit;

type
  { The checks of DUnit, and the most used ones of fpcunit, where the text comes first.
    Unlike those of fpcunit, they know the line of the test. }
  TCheckCase = class(TTestCase)
  protected
    { Raises when the texts differ, or when they are the same without Wanted }
    class procedure Compare(const Expected, Actual, Msg: string; Same: Boolean;
      Wanted: Boolean = True);
  public
    class procedure Fail(const Msg: string; Address: Pointer = nil); reintroduce; overload;
    class procedure Fail(const Msg: string; const Args: array of const); reintroduce; overload;
    class procedure Check(Condition: Boolean; const Msg: string = ''); reintroduce;
    class procedure CheckTrue(Condition: Boolean; const Msg: string = ''); reintroduce;
    class procedure CheckFalse(Condition: Boolean; const Msg: string = ''); reintroduce;
    class procedure CheckEquals(const Expected, Actual: string; const Msg: string = '');
      reintroduce; overload;
    class procedure CheckEquals(const Expected, Actual: UnicodeString; const Msg: string = '');
      reintroduce; overload;
    class procedure CheckEquals(Expected, Actual: Integer; const Msg: string = '');
      reintroduce; overload;
    class procedure CheckEquals(Expected, Actual: Int64; const Msg: string = '');
      reintroduce; overload;
    class procedure CheckEquals(Expected, Actual: Boolean; const Msg: string = '');
      reintroduce; overload;
    class procedure CheckEquals(Expected, Actual: Extended; const Msg: string = '');
      reintroduce; overload;
    class procedure CheckEquals(Expected, Actual, Delta: Extended; const Msg: string = '');
      reintroduce; overload;
    class procedure CheckEquals(Expected, Actual: TClass; const Msg: string = '');
      reintroduce; overload;
    class procedure CheckNotEquals(const Expected, Actual: string; const Msg: string = '');
      reintroduce; overload;
    class procedure CheckNotEquals(Expected, Actual: Integer; const Msg: string = '');
      reintroduce; overload;
    class procedure CheckNotEquals(Expected, Actual: Int64; const Msg: string = '');
      reintroduce; overload;
    class procedure CheckNotEquals(Expected, Actual: Boolean; const Msg: string = '');
      reintroduce; overload;
    class procedure CheckNotEquals(Expected, Actual, Delta: Extended; const Msg: string = '');
      reintroduce; overload;
    class procedure CheckEqualsHex(Expected, Actual: LongWord; const Msg: string = '';
      Digits: Integer = 8);
    class procedure CheckNull(Item: TObject; const Msg: string = ''); reintroduce; overload;
    class procedure CheckNull(const Item: IInterface; const Msg: string = '');
      reintroduce; overload;
    class procedure CheckNotNull(Item: TObject; const Msg: string = ''); reintroduce; overload;
    class procedure CheckNotNull(const Item: IInterface; const Msg: string = '');
      reintroduce; overload;
    class procedure CheckSame(Expected, Actual: TObject; const Msg: string = '');
      reintroduce; overload;
    class procedure CheckSame(const Expected, Actual: IInterface; const Msg: string = '');
      reintroduce; overload;
    class procedure CheckIs(Item: TObject; AClass: TClass; const Msg: string = ''); reintroduce;
    class procedure CheckInherits(Expected, Actual: TClass; const Msg: string = '');
    { The method has to raise this exception. }
    class procedure CheckException(Method: TRunMethod; AClass: ExceptClass;
      const Msg: string = ''); reintroduce;

    class procedure AssertTrue(Condition: Boolean); reintroduce; overload;
    class procedure AssertTrue(const Msg: string; Condition: Boolean); reintroduce; overload;
    class procedure AssertFalse(Condition: Boolean); reintroduce; overload;
    class procedure AssertFalse(const Msg: string; Condition: Boolean); reintroduce; overload;
    class procedure AssertEquals(const Expected, Actual: string); reintroduce; overload;
    class procedure AssertEquals(const Msg, Expected, Actual: string); reintroduce; overload;
    class procedure AssertEquals(Expected, Actual: Int64); reintroduce; overload;
    class procedure AssertEquals(const Msg: string; Expected, Actual: Int64);
      reintroduce; overload;
    class procedure AssertEquals(Expected, Actual: Boolean); reintroduce; overload;
    class procedure AssertEquals(const Msg: string; Expected, Actual: Boolean);
      reintroduce; overload;
    class procedure AssertEquals(Expected, Actual, Delta: Double); reintroduce; overload;
    class procedure AssertEquals(const Msg: string; Expected, Actual, Delta: Double);
      reintroduce; overload;
  end;

  { A test that stands for a method of another class. The names say where its source is. }
  TPlacedTest = class(TTestCase)
  public
    function PlaceUnit: string; virtual; abstract;
    function PlaceClass: string; virtual; abstract;
  end;

const
  { Begins a line for the IDE. What a test writes itself does not have it. }
  EventMark = #30;

{ Runs what RegisterTest has collected, as the command line says }
procedure RunTests;
{ unit/class/method }
function TestId(Test: TTest): string;
{ Text for a line of the IDE: tabs and line ends are written as \t and \n }
function EscapeEvent(const S: string): string;

implementation

uses
  {$ifdef UNIX}cwstring, {$endif}StrUtils, testregistry;

{$ifdef DARWIN}
function _dyld_get_image_header(Index: LongWord): Pointer; cdecl; external 'c';
{$endif}

type
  { fpcunit keeps it as an interface without counting. }
  TReporter = class(TObject, ITestListener)
  private
    FForIde, FStop: Boolean;
    FResult: TTestResult;
    FStart: QWord;
    FTests: TList;
    { What happened to the current test: pass, fail, error or skip }
    FOutcome, FClass, FMessage, FPlaces: string;
    { The one whose heading was written }
    FGroup: string;
    FDetails: TStringList;
    FPassed, FFailed, FSkipped: Integer;
    procedure Take(const Outcome: string; Failure: TTestFailure);
    procedure Event(const Parts: array of string);
  public
    constructor Create;
    destructor Destroy; override;
    function QueryInterface({$ifdef FPC_HAS_CONSTREF}constref{$else}const{$endif} IID: TGUID;
      out Obj): HResult; {$ifndef WINDOWS}cdecl{$else}stdcall{$endif};
    function _AddRef: LongInt; {$ifndef WINDOWS}cdecl{$else}stdcall{$endif};
    function _Release: LongInt; {$ifndef WINDOWS}cdecl{$else}stdcall{$endif};
    procedure AddFailure(ATest: TTest; AFailure: TTestFailure);
    procedure AddError(ATest: TTest; AError: TTestFailure);
    procedure StartTest(ATest: TTest);
    procedure EndTest(ATest: TTest);
    procedure StartTestSuite(ATestSuite: TTestSuite);
    procedure EndTestSuite(ATestSuite: TTestSuite);
  end;

const
  MaxPlaces = 24;

type
  TRaised = record
    Item: TObject;
    Count: Integer;
    Places: array[0..MaxPlaces - 1] of CodePointer;
  end;

var
  { The stacks of the last exceptions. fpcunit raises them again on their way, and then
    the stack is lost. }
  Raised: array[0..7] of TRaised;
  LastRaised: Integer = 0;
  OldRaise: TExceptProc;

procedure RememberStack(Error: TObject; Address: CodePointer; FrameCount: LongInt;
  Frames: PCodePointer);
var
  I: Integer;
begin
  LastRaised := (LastRaised + 1) mod Length(Raised);
  with Raised[LastRaised] do
  begin
    Item := Error;
    Places[0] := Address;
    Count := 1;
    if FrameCount > 0 then
      for I := 0 to FrameCount - 1 do
      begin
        if Count = MaxPlaces then Break;
        Places[Count] := Frames[I];
        Inc(Count);
      end
    else
      Inc(Count, CaptureBackTrace(1, MaxPlaces - 1, @Places[1]));
  end;
  if Assigned(OldRaise) then
    OldRaise(Error, Address, FrameCount, Frames);
end;

function EscapeEvent(const S: string): string;
begin
  Result := StringReplace(S, '\', '\\', [rfReplaceAll]);
  Result := StringReplace(Result, #9, '\t', [rfReplaceAll]);
  Result := StringReplace(Result, #13, '\r', [rfReplaceAll]);
  Result := StringReplace(Result, #10, '\n', [rfReplaceAll]);
end;

function UnitOf(Test: TTest): string;
begin
  if Test is TPlacedTest then
    Result := TPlacedTest(Test).PlaceUnit
  else
    Result := string(Test.UnitName);
end;

function ClassOf(Test: TTest): string;
begin
  if Test is TPlacedTest then
    Result := TPlacedTest(Test).PlaceClass
  else
    Result := string(Test.ClassName);
end;

function TestId(Test: TTest): string;
begin
  Result := UnitOf(Test) + '/' + ClassOf(Test) + '/' + Test.TestName;
end;

{ TestGuestsCanRead -> guests can read }
function Sentence(const Name: string): string;
var
  I: Integer;
begin
  Result := Name;
  if StartsText('Test', Result) and (Length(Result) > 4) then
    Delete(Result, 1, 4);
  while (Result <> '') and (Result[1] = '_') do
    Delete(Result, 1, 1);
  for I := Length(Result) downto 2 do
    if (Result[I] in ['A'..'Z']) and ((Result[I - 1] in ['a'..'z', '0'..'9']) or
      (Result[I - 1] in ['A'..'Z']) and (I < Length(Result)) and (Result[I + 1] in ['a'..'z'])) then
      Insert(' ', Result, I);
  Result := StringReplace(Result, '_', ' ', [rfReplaceAll]);
  { A word in capitals stays, such as HTTP. }
  for I := 1 to Length(Result) do
    if (Result[I] in ['A'..'Z']) and ((I = Length(Result)) or not (Result[I + 1] in ['A'..'Z'])) and
      ((I = 1) or (Result[I - 1] = ' ')) then
      Result[I] := Chr(Ord(Result[I]) + 32);
end;

{ TCheckCase }

class procedure TCheckCase.Fail(const Msg: string; Address: Pointer);
begin
  if Address <> nil then
    raise EAssertionFailedError.Create(Msg) at Address
  else
    raise EAssertionFailedError.Create(Msg);
end;

class procedure TCheckCase.Fail(const Msg: string; const Args: array of const);
begin
  Fail(Format(Msg, Args));
end;

class procedure TCheckCase.Compare(const Expected, Actual, Msg: string; Same, Wanted: Boolean);
var
  Text: string;
begin
  Inc(AssertCount);
  if Same = Wanted then Exit;
  Text := Msg;
  if Text <> '' then
    Text := Text + ' ';
  { An IDE looks for these words. }
  if Wanted then
    Text := Text + 'expected: <' + Expected + '> but was: <' + Actual + '>'
  else
    Text := Text + 'expected something else than <' + Expected + '>';
  Fail(Text);
end;

class procedure TCheckCase.Check(Condition: Boolean; const Msg: string);
begin
  Inc(AssertCount);
  if not Condition then
    Fail(IfThen(Msg = '', 'The condition is not true.', Msg));
end;

class procedure TCheckCase.CheckTrue(Condition: Boolean; const Msg: string);
begin
  Compare('True', 'False', Msg, Condition);
end;

class procedure TCheckCase.CheckFalse(Condition: Boolean; const Msg: string);
begin
  Compare('False', 'True', Msg, not Condition);
end;

class procedure TCheckCase.CheckEquals(const Expected, Actual, Msg: string);
begin
  Compare(Expected, Actual, Msg, Expected = Actual);
end;

class procedure TCheckCase.CheckEquals(const Expected, Actual: UnicodeString; const Msg: string);
begin
  Compare(UTF8Encode(Expected), UTF8Encode(Actual), Msg, Expected = Actual);
end;

class procedure TCheckCase.CheckEquals(Expected, Actual: Integer; const Msg: string);
begin
  Compare(IntToStr(Expected), IntToStr(Actual), Msg, Expected = Actual);
end;

class procedure TCheckCase.CheckEquals(Expected, Actual: Int64; const Msg: string);
begin
  Compare(IntToStr(Expected), IntToStr(Actual), Msg, Expected = Actual);
end;

class procedure TCheckCase.CheckEquals(Expected, Actual: Boolean; const Msg: string);
begin
  Compare(BoolToStr(Expected, True), BoolToStr(Actual, True), Msg, Expected = Actual);
end;

class procedure TCheckCase.CheckEquals(Expected, Actual: Extended; const Msg: string);
begin
  Compare(FloatToStr(Expected), FloatToStr(Actual), Msg, Expected = Actual);
end;

class procedure TCheckCase.CheckEquals(Expected, Actual, Delta: Extended; const Msg: string);
begin
  Compare(FloatToStr(Expected), FloatToStr(Actual), Msg, Abs(Expected - Actual) <= Delta);
end;

function NameOf(AClass: TClass): string;
begin
  if AClass = nil then
    Result := 'nil'
  else
    Result := string(AClass.ClassName);
end;

class procedure TCheckCase.CheckEquals(Expected, Actual: TClass; const Msg: string);
begin
  Compare(NameOf(Expected), NameOf(Actual), Msg, Expected = Actual);
end;

class procedure TCheckCase.CheckNotEquals(const Expected, Actual, Msg: string);
begin
  Compare(Expected, Actual, Msg, Expected = Actual, False);
end;

class procedure TCheckCase.CheckNotEquals(Expected, Actual: Integer; const Msg: string);
begin
  Compare(IntToStr(Expected), IntToStr(Actual), Msg, Expected = Actual, False);
end;

class procedure TCheckCase.CheckNotEquals(Expected, Actual: Int64; const Msg: string);
begin
  Compare(IntToStr(Expected), IntToStr(Actual), Msg, Expected = Actual, False);
end;

class procedure TCheckCase.CheckNotEquals(Expected, Actual: Boolean; const Msg: string);
begin
  Compare(BoolToStr(Expected, True), BoolToStr(Actual, True), Msg, Expected = Actual, False);
end;

class procedure TCheckCase.CheckNotEquals(Expected, Actual, Delta: Extended; const Msg: string);
begin
  Compare(FloatToStr(Expected), FloatToStr(Actual), Msg, Abs(Expected - Actual) <= Delta, False);
end;

class procedure TCheckCase.CheckEqualsHex(Expected, Actual: LongWord; const Msg: string;
  Digits: Integer);
begin
  Compare(IntToHex(Expected, Digits), IntToHex(Actual, Digits), Msg, Expected = Actual);
end;

class procedure TCheckCase.CheckNull(Item: TObject; const Msg: string);
begin
  if Item <> nil then
    Compare('nil', NameOf(Item.ClassType), Msg, False);
end;

class procedure TCheckCase.CheckNull(const Item: IInterface; const Msg: string);
begin
  Compare('nil', 'an interface', Msg, Item = nil);
end;

class procedure TCheckCase.CheckNotNull(Item: TObject; const Msg: string);
begin
  Compare('nil', 'nil', Msg, Item = nil, False);
end;

class procedure TCheckCase.CheckNotNull(const Item: IInterface; const Msg: string);
begin
  Compare('nil', 'nil', Msg, Item = nil, False);
end;

function ObjectText(Item: TObject): string;
begin
  Result := 'nil';
  if Item <> nil then
    Result := NameOf(Item.ClassType) + ' at ' + HexStr(PtrUInt(Item), 12);
end;

class procedure TCheckCase.CheckSame(Expected, Actual: TObject; const Msg: string);
begin
  Compare(ObjectText(Expected), ObjectText(Actual), Msg, Expected = Actual);
end;

class procedure TCheckCase.CheckSame(const Expected, Actual: IInterface; const Msg: string);
begin
  Compare('the same interface', 'another one', Msg, Expected = Actual);
end;

class procedure TCheckCase.CheckIs(Item: TObject; AClass: TClass; const Msg: string);
begin
  if Item = nil then
    Compare(NameOf(AClass), 'nil', Msg, False)
  else
    Compare(NameOf(AClass), NameOf(Item.ClassType), Msg, Item.InheritsFrom(AClass));
end;

class procedure TCheckCase.CheckInherits(Expected, Actual: TClass; const Msg: string);
begin
  Compare(NameOf(Expected), NameOf(Actual), Msg, (Expected <> nil) and (Actual <> nil) and
    Actual.InheritsFrom(Expected));
end;

class procedure TCheckCase.CheckException(Method: TRunMethod; AClass: ExceptClass;
  const Msg: string);
var
  Found: string;
begin
  Found := 'no exception';
  try
    Method;
  except
    on E: Exception do
    begin
      if E.InheritsFrom(AClass) then
      begin
        Inc(AssertCount);
        Exit;
      end;
      Found := E.ClassName + ': ' + E.Message;
    end;
  end;
  Compare(NameOf(AClass), Found, Msg, False);
end;

class procedure TCheckCase.AssertTrue(Condition: Boolean);
begin
  CheckTrue(Condition);
end;

class procedure TCheckCase.AssertTrue(const Msg: string; Condition: Boolean);
begin
  CheckTrue(Condition, Msg);
end;

class procedure TCheckCase.AssertFalse(Condition: Boolean);
begin
  CheckFalse(Condition);
end;

class procedure TCheckCase.AssertFalse(const Msg: string; Condition: Boolean);
begin
  CheckFalse(Condition, Msg);
end;

class procedure TCheckCase.AssertEquals(const Expected, Actual: string);
begin
  CheckEquals(Expected, Actual);
end;

class procedure TCheckCase.AssertEquals(const Msg, Expected, Actual: string);
begin
  CheckEquals(Expected, Actual, Msg);
end;

class procedure TCheckCase.AssertEquals(Expected, Actual: Int64);
begin
  CheckEquals(Expected, Actual);
end;

class procedure TCheckCase.AssertEquals(const Msg: string; Expected, Actual: Int64);
begin
  CheckEquals(Expected, Actual, Msg);
end;

class procedure TCheckCase.AssertEquals(Expected, Actual: Boolean);
begin
  CheckEquals(Expected, Actual);
end;

class procedure TCheckCase.AssertEquals(const Msg: string; Expected, Actual: Boolean);
begin
  CheckEquals(Expected, Actual, Msg);
end;

class procedure TCheckCase.AssertEquals(Expected, Actual, Delta: Double);
begin
  AssertEquals('', Expected, Actual, Delta);
end;

class procedure TCheckCase.AssertEquals(const Msg: string; Expected, Actual, Delta: Double);
begin
  Compare(FloatToStr(Expected), FloatToStr(Actual), Msg, Abs(Expected - Actual) <= Delta);
end;

{ TReporter }

constructor TReporter.Create;
begin
  inherited Create;
  FDetails := TStringList.Create;
  FTests := TList.Create;
end;

destructor TReporter.Destroy;
begin
  FDetails.Free;
  FTests.Free;
  inherited Destroy;
end;

function TReporter.QueryInterface({$ifdef FPC_HAS_CONSTREF}constref{$else}const{$endif} IID: TGUID;
  out Obj): HResult;
begin
  if GetInterface(IID, Obj) then
    Result := S_OK
  else
    Result := E_NOINTERFACE;
end;

function TReporter._AddRef: LongInt;
begin
  Result := -1;
end;

function TReporter._Release: LongInt;
begin
  Result := -1;
end;

procedure TReporter.Event(const Parts: array of string);
var
  I: Integer;
  Line: string;
begin
  Line := EventMark;
  for I := 0 to High(Parts) do
    Line := Line + IfThen(I > 0, #9) + EscapeEvent(Parts[I]);
  WriteLn(Line);
  { The IDE shows it now, and not when the buffer is full. }
  Flush(Output);
end;

procedure TReporter.Take(const Outcome: string; Failure: TTestFailure);
var
  I, J: Integer;
  Known: Boolean;

  procedure Add(Address: CodePointer);
  begin
    FPlaces := FPlaces + IfThen(FPlaces <> '', ',') + HexStr(PtrUInt(Address), 16);
  end;

begin
  { An error in TearDown does not hide the one before it. }
  if FOutcome <> 'pass' then Exit;
  FOutcome := Outcome;
  FClass := Failure.ExceptionClassName;
  FMessage := Trim(Failure.ExceptionMessage);
  { What fpcunit writes when there is no text of the program }
  if StartsStr('"" ', FMessage) then
    Delete(FMessage, 1, 3);
  { fpcunit calls this while it handles the exception. }
  Known := False;
  for I := 0 to High(Raised) do
    if not Known and (Raised[I].Item <> nil) and (Raised[I].Item = ExceptObject) then
    begin
      Known := True;
      for J := 0 to Raised[I].Count - 1 do
        Add(Raised[I].Places[J]);
    end;
  if not Known then
    Add(ExceptAddr);
end;

procedure TReporter.AddFailure(ATest: TTest; AFailure: TTestFailure);
begin
  if AFailure.IsIgnoredTest then
    Take('skip', AFailure)
  else
    Take('fail', AFailure);
end;

procedure TReporter.AddError(ATest: TTest; AError: TTestFailure);
begin
  Take('error', AError);
end;

procedure TReporter.StartTest(ATest: TTest);
begin
  FOutcome := 'pass';
  FClass := '';
  FMessage := '';
  FPlaces := '';
  { The next exceptions can have the addresses of old ones. }
  FillChar(Raised, SizeOf(Raised), 0);
  if FForIde then
    Event(['start', TestId(ATest)]);
  FStart := GetTickCount64;
end;

procedure TReporter.EndTest(ATest: TTest);
var
  Time: QWord;
  Mark, Place: string;
  I: Integer;
begin
  Time := GetTickCount64 - FStart;
  if FOutcome = 'pass' then
    Inc(FPassed)
  else if FOutcome = 'skip' then
    Inc(FSkipped)
  else
    Inc(FFailed);
  if FForIde then
    Event([FOutcome, TestId(ATest), IntToStr(Time), FClass, FMessage, FPlaces])
  else
  begin
    if FGroup <> UnitOf(ATest) + '.' + ClassOf(ATest) then
    begin
      FGroup := UnitOf(ATest) + '.' + ClassOf(ATest);
      WriteLn;
      WriteLn('  ', FGroup);
    end;
    if FOutcome = 'pass' then
      Mark := '✓'
    else if FOutcome = 'skip' then
      Mark := '-'
    else
      Mark := '✗';
    WriteLn('  ', Mark, ' ', Sentence(ATest.TestName), IfThen(Time >= 10,
      Format('  %.2fs', [Time / 1000])), IfThen((FOutcome = 'skip') and (FMessage <> ''),
      '  ' + FMessage));
    if (FOutcome = 'fail') or (FOutcome = 'error') then
    begin
      FDetails.Add('  ✗ ' + FGroup + '.' + ATest.TestName);
      if FOutcome = 'error' then
        FMessage := FClass + ': ' + FMessage;
      FDetails.Add('    ' + StringReplace(FMessage, #10, #10'    ', [rfReplaceAll]));
      { The line of the source, when the program has them (-gl) }
      for I := 1 to WordCount(FPlaces, [',']) do
      begin
        Place := Trim(BackTraceStrFunc(CodePointer(PtrUInt(
          StrToQWord('$' + ExtractWord(I, FPlaces, [',']))))));
        if (Pos(' line ', Place) > 0) and
          (Pos(LowerCase(UnitOf(ATest)) + '.pas', LowerCase(Place)) > 0) then
        begin
          FDetails.Add('    ' + Trim(Copy(Place, Pos(' line ', Place), MaxInt)));
          Break;
        end;
      end;
      FDetails.Add('');
    end;
  end;
  if FStop and (FFailed > 0) then
    for I := 0 to FTests.Count - 1 do
      FResult.AddToSkipList(TTestCase(FTests[I]));
end;

procedure TReporter.StartTestSuite(ATestSuite: TTestSuite);
begin
end;

procedure TReporter.EndTestSuite(ATestSuite: TTestSuite);
begin
end;

{ All single tests below Test }
procedure Collect(Test: TTest; List: TList);
var
  I: Integer;
begin
  if Test is TTestCase then
    List.Add(Test)
  else
    for I := 0 to Test.GetChildTestCount - 1 do
      Collect(Test.GetChildTest(I), List);
end;

{ With * for any text }
function Matches(const Pattern, S: string): Boolean;
var
  Parts: TStringArray;
  I, At: Integer;
begin
  Parts := LowerCase(Pattern).Split(['*']);
  At := 1;
  for I := 0 to High(Parts) do
    if Parts[I] <> '' then
    begin
      At := PosEx(Parts[I], LowerCase(S), At);
      if At = 0 then Exit(False);
      Inc(At, Length(Parts[I]));
    end;
  Result := True;
end;

procedure RunTests;
var
  Reporter: TReporter;
  Names, Filters: TStringList;
  ListOnly, Wanted: Boolean;
  I, J, Count: Integer;
  Param, Id: string;
  Start: QWord;
begin
  SetTextCodePage(Output, CP_UTF8);
  Reporter := TReporter.Create;
  Reporter.FResult := TTestResult.Create;
  Names := TStringList.Create;
  Filters := TStringList.Create;
  try
    ListOnly := False;
    for I := 1 to ParamCount do
    begin
      Param := ParamStr(I);
      if StartsStr('--filter=', Param) then
        Filters.Add(Copy(Param, 10, MaxInt))
      else if StartsStr('--test=', Param) then
        Names.Add(Copy(Param, 8, MaxInt))
      else if Param = '--list' then
        ListOnly := True
      else if Param = '--stop-on-failure' then
        Reporter.FStop := True
      else if Param = '--ide' then
        Reporter.FForIde := True
      else
      begin
        WriteLn('Unknown option ', Param,
          '. There are --filter=<text>, --test=<name>, --list and --stop-on-failure.');
        ExitCode := 2;
        Exit;
      end;
    end;
    Names.Sorted := True;

    Collect(GetTestRegistry, Reporter.FTests);
    Count := 0;
    for I := 0 to Reporter.FTests.Count - 1 do
    begin
      Id := TestId(TTest(Reporter.FTests[I]));
      Wanted := (Names.Count = 0) and (Filters.Count = 0) or (Names.IndexOf(Id) >= 0);
      for J := 0 to Filters.Count - 1 do
        Wanted := Wanted or Matches(Filters[J], StringReplace(Id, '/', '.', [rfReplaceAll]));
      if Wanted then
      begin
        Inc(Count);
        if ListOnly then
          WriteLn(Id);
      end
      else
        Reporter.FResult.AddToSkipList(TTestCase(Reporter.FTests[I]));
    end;
    if ListOnly then Exit;

    if Reporter.FForIde then
      { The second one is where the program was loaded. Without it the addresses mean
        nothing on macOS. }
      Reporter.Event(['plan', IntToStr(Count), {$ifdef DARWIN}
        HexStr(PtrUInt(_dyld_get_image_header(0)), 16){$else}'0'{$endif}]);
    Reporter.FResult.AddListener(Reporter);
    OldRaise := RaiseProc;
    RaiseProc := RememberStack;
    Start := GetTickCount64;
    GetTestRegistry.Run(Reporter.FResult);
    if Reporter.FForIde then
      Reporter.Event(['done'])
    else
    begin
      WriteLn;
      for I := 0 to Reporter.FDetails.Count - 1 do
        WriteLn(Reporter.FDetails[I]);
      if Count = 0 then
        WriteLn('  No test was found.')
      else
        WriteLn('  Tests:    ', IfThen(Reporter.FFailed > 0, IntToStr(Reporter.FFailed) + ' failed, '),
          IfThen(Reporter.FSkipped > 0, IntToStr(Reporter.FSkipped) + ' skipped, '),
          Reporter.FPassed, ' passed');
      WriteLn(Format('  Duration: %.2fs', [(GetTickCount64 - Start) / 1000]));
    end;
    { A test that is missing would otherwise look like one that has passed. }
    if (Reporter.FFailed > 0) or (Count = 0) then
      ExitCode := 1;
    RaiseProc := OldRaise;
  finally
    Names.Free;
    Filters.Free;
    Reporter.FResult.Free;
    Reporter.Free;
  end;
end;

initialization
  { All text is UTF-8, as in the rest of Paravel. }
  SetMultiByteConversionCodePage(CP_UTF8);
end.
