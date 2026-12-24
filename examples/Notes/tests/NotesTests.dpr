program NotesTests;

{$APPTYPE CONSOLE}

uses
  Paravel.Testing,
  Models.Note in '..\app\models\Models.Note.pas',
  M2026_01_01_000000_create_notes_table in '..\database\migrations\M2026_01_01_000000_create_notes_table.pas',
  Controllers.Note in '..\app\controllers\Controllers.Note.pas',
  Routes.Web in '..\routes\Routes.Web.pas',
  NoteTest in 'Unit\NoteTest.pas',
  NotesTest in 'Feature\NotesTest.pas';

begin
  RunTests;
end.
