unit NotesTest;

interface

uses
  Paravel.Testing;

type
  TNotesTest = class(TFeatureTestCase)
  protected
    procedure SetUp; override;
  published
    procedure TestTheListIsEmptyAtFirst;
    procedure TestANoteCanBeAdded;
    procedure TestANoteNeedsText;
  end;

implementation

procedure TNotesTest.SetUp;
begin
  inherited SetUp;
  RefreshDatabase;
end;

procedure TNotesTest.TestTheListIsEmptyAtFirst;
begin
  Get('/').AssertOk.AssertSee('Notes').AssertDontSeeHtml('<li>');
  AssertDatabaseCount('notes', 0);
end;

procedure TNotesTest.TestANoteCanBeAdded;
begin
  Post('/notes', ['body', 'Milk & bread']).AssertRedirect('/').AssertSessionHasNoErrors;
  Get('/').AssertOk.AssertSee('Milk & bread');
  AssertDatabaseHas('notes', ['body', 'Milk & bread']);
end;

procedure TNotesTest.TestANoteNeedsText;
begin
  Post('/notes', ['body', '']).AssertRedirect.AssertSessionHasErrors(['body']);
  AssertDatabaseCount('notes', 0);
end;

initialization
  RegisterTest(TNotesTest);
end.
