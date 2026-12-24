{ A line of the list. Each one is a component of its own. }
unit Livewire.TodoItem;

interface

uses
  Paravel.Livewire, Models.Todo;

type
  TTodoItem = class(TLivewireComponent)
  private
    FTodo: TTodo;
    procedure Toggle;
    procedure Remove;
  protected
    procedure Define; override;
  published
    { The browser only has its key. The row is read again in every request. }
    property Todo: TTodo read FTodo write FTodo;
  end;

implementation

procedure TTodoItem.Define;
begin
  Action('toggle', Toggle);
  Action('remove', Remove);
end;

procedure TTodoItem.Toggle;
begin
  FTodo.Done := not FTodo.Done;
  FTodo.Save;
  Dispatch('todos-changed');
end;

procedure TTodoItem.Remove;
begin
  FTodo.Delete;
  Dispatch('todo-removed');
  Dispatch('todos-changed');
  SkipRender;
end;

initialization
  RegisterLivewire('todo-item', TTodoItem);
end.
