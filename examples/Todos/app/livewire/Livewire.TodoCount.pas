{ How much is done. It counts again when another component says so. }
unit Livewire.TodoCount;

interface

uses
  Paravel.Http, Paravel.Livewire;

type
  TTodoCount = class(TLivewireComponent)
  private
    procedure Refresh;
  protected
    procedure Define; override;
    function Render: TResponse; override;
    function Placeholder: string; override;
  end;

implementation

uses
  Models.Todo;

procedure TTodoCount.Define;
begin
  Listen('todos-changed', Refresh);
end;

procedure TTodoCount.Refresh;
begin
end;

function TTodoCount.Placeholder: string;
begin
  Result := '<p class="count">Counting…</p>';
end;

function TTodoCount.Render: TResponse;
begin
  Result := View('livewire.todo-count', ['done', TTodo.Where('done', True).Count,
    'total', TTodo.Query.Count]);
end;

initialization
  RegisterLivewire('todo-count', TTodoCount);
end.
