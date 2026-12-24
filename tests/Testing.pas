{ What the tests have in common }
unit Testing;

{$mode delphi}{$H+}

interface

uses
  SysUtils;

var
  Failures, Checks: Integer;
  CurrentTest: string;

procedure Check(Condition: Boolean; const What: string);
procedure CheckEquals(const Expected, Actual, What: string); overload;
procedure CheckEquals(Expected, Actual: Integer; const What: string); overload;
procedure CheckHas(const Part, Text, What: string);
procedure SaveText(const FileName, Text: string);
procedure Run(const Name: string; Test: TProcedure);

implementation

uses
  Classes;

procedure Check(Condition: Boolean; const What: string);
begin
  Inc(Checks);
  if Condition then Exit;
  Inc(Failures);
  WriteLn('FAILED ', CurrentTest, ': ', What);
end;

procedure CheckEquals(const Expected, Actual, What: string);
begin
  Check(Expected = Actual, Format('%s: expected "%s", got "%s"', [What, Expected, Actual]));
end;

procedure CheckEquals(Expected, Actual: Integer; const What: string);
begin
  CheckEquals(IntToStr(Expected), IntToStr(Actual), What);
end;

procedure CheckHas(const Part, Text, What: string);
begin
  Check(Pos(Part, Text) > 0, Format('%s: "%s" is not in "%s"', [What, Part, Text]));
end;

procedure SaveText(const FileName, Text: string);
var
  Stream: TFileStream;
begin
  ForceDirectories(ExtractFilePath(FileName));
  Stream := TFileStream.Create(FileName, fmCreate);
  try
    if Text <> '' then
      Stream.WriteBuffer(Text[1], Length(Text));
  finally
    Stream.Free;
  end;
end;

procedure Run(const Name: string; Test: TProcedure);
begin
  CurrentTest := Name;
  try
    Test;
  except
    on E: Exception do
      Check(False, E.ClassName + ': ' + E.Message);
  end;
end;

end.
