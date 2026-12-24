unit Models.Todo;

interface

uses
  Paravel.Model;

type
  TTodo = class;

  TTodo = class(TModel<TTodo>)
  private
    FId: Int64;
    FTitle: string;
    FDone: Boolean;
    FCreatedAt, FUpdatedAt: TDateTime;
  protected
    class procedure Define(Model: TModelInfo); override;
  published
    property Id: Int64 read FId write FId;
    property Title: string read FTitle write FTitle;
    property Done: Boolean read FDone write FDone;
    property CreatedAt: TDateTime read FCreatedAt write FCreatedAt;
    property UpdatedAt: TDateTime read FUpdatedAt write FUpdatedAt;
  end;

implementation

class procedure TTodo.Define(Model: TModelInfo);
begin
  Model.Fillable(['title']);
end;

end.
