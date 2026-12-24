unit M2026_01_01_000000_create_notes_table;

interface

uses
  Paravel.Database;

type
  TCreateNotesTable = class(TMigration)
  public
    procedure Up; override;
    procedure Down; override;
  end;

implementation

procedure TCreateNotesTable.Up;
begin
  with Schema.CreateTable('notes') do
  begin
    Id;
    Str('body');
    Timestamps;
  end;
end;

procedure TCreateNotesTable.Down;
begin
  Schema.DropIfExists('notes');
end;

initialization
  RegisterMigration('2026_01_01_000000_create_notes_table', TCreateNotesTable);
end.
