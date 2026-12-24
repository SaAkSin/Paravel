unit NoteTest;

interface

uses
  Paravel.Testing, Models.Note;

type
  TNoteTest = class(TTestCase)
  published
    procedure TestOnlyTheBodyCanBeFilled;
  end;

implementation

procedure TNoteTest.TestOnlyTheBodyCanBeFilled;
var
  Note: TNote;
begin
  Note := TNote.Create;
  Note.Fill(['id', 5, 'body', 'Milk']);
  CheckEquals('Milk', Note.Body);
  CheckEquals(0, Note.Id);
end;

initialization
  RegisterTest(TNoteTest);
end.
