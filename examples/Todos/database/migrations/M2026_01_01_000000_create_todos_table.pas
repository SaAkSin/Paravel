unit M2026_01_01_000000_create_todos_table;

interface

implementation

uses
  Paravel.Database;

type
  TCreateTodosTable = class(TMigration)
  public
    procedure Up; override;
    procedure Down; override;
  end;

procedure TCreateTodosTable.Up;
begin
  with Schema.CreateTable('todos') do
  begin
    Id;
    Str('title');
    Bool('done').Default(False);
    Timestamps;
  end;
end;

procedure TCreateTodosTable.Down;
begin
  Schema.DropIfExists('todos');
end;

initialization
  RegisterMigration('2026_01_01_000000_create_todos_table', TCreateTodosTable);
end.
