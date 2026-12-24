unit Routes.Web;

interface

implementation

uses
  Paravel.Application, Paravel.Routing, Controllers.Note;

procedure WebRoutes;
begin
  Route.Get('/', TNoteController.Index).Name('notes.index');
  Route.Post('/notes', TNoteController.Store).Name('notes.store');
end;

initialization
  RegisterRoutes(WebRoutes);
end.
