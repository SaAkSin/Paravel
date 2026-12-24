{ The page: a form, a search and the list }
unit Livewire.TodoList;

interface

uses
  Paravel.Http, Paravel.Livewire;

type
  TTodoList = class(TLivewireComponent)
  private
    FTitle, FSearch: string;
    procedure Add;
    procedure Refresh;
  protected
    procedure Define; override;
    procedure Updated(const Name: string); override;
    function Render: TResponse; override;
  published
    { wire:model="title" and wire:model="search" write into them. }
    property Title: string read FTitle write FTitle;
    property Search: string read FSearch write FSearch;
  end;

implementation

uses
  Models.Todo;

procedure TTodoList.Define;
begin
  Action('add', Add);
  Listen('todo-removed', Refresh);
  Rules(['title', 'required|max:60']);
  Url('search', 'q');
end;

procedure TTodoList.Updated(const Name: string);
begin
  if Name = 'search' then
    ResetPage
  else
    ValidateOnly(Name);
end;

procedure TTodoList.Add;
begin
  TTodo.CreateFrom(Validate);
  Reset(['title', 'search']);
  ResetPage;
  Dispatch('todos-changed');
end;

procedure TTodoList.Refresh;
begin
  { The page renders again after every action. }
end;

function TTodoList.Render: TResponse;
begin
  Result := View('livewire.todo-list', ['todos',
    TTodo.Where('title', 'like', '%' + FSearch + '%').OrderByDesc('id').Paginate(5)]);
end;

initialization
  RegisterLivewire('todo-list', TTodoList);
end.
