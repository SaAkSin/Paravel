program Todos;

{$APPTYPE CONSOLE}

uses
  Paravel.Application,
  Models.Todo in 'app\models\Models.Todo.pas',
  M2026_01_01_000000_create_todos_table in 'database\migrations\M2026_01_01_000000_create_todos_table.pas',
  Livewire.TodoList in 'app\livewire\Livewire.TodoList.pas',
  Livewire.TodoItem in 'app\livewire\Livewire.TodoItem.pas',
  Livewire.TodoCount in 'app\livewire\Livewire.TodoCount.pas',
  Routes.Web in 'routes\Routes.Web.pas';

begin
  Application.Run;
end.
