unit Controllers.Note;

interface

uses
  SysUtils, Paravel.Support, Paravel.Http, Paravel.Routing;

type
  TNoteController = class
  public
    class function Index(Request: TRequest): TResponse; static;
    class function Store(Request: TRequest): TResponse; static;
  end;

implementation

uses
  Models.Note;

class function TNoteController.Index(Request: TRequest): TResponse;
begin
  Result := View('notes.index', ['notes', TNote.Latest.Get]);
end;

class function TNoteController.Store(Request: TRequest): TResponse;
begin
  Request.Validate(['body', 'required|max:255']);
  TNote.CreateFrom(['body', Request.Input('body')]);
  Result := RedirectRoute('notes.index');
end;

end.
