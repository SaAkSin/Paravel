unit Routes.Web;

interface

implementation

uses
  Paravel.Application, Paravel.Routing, Paravel.Livewire;

procedure WebRoutes;
begin
  Route.Livewire('/', 'todo-list').Name('todos.index');
end;

initialization
  RegisterRoutes(WebRoutes);
end.
