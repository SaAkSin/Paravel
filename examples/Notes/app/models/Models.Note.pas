unit Models.Note;

interface

uses
  Paravel.Model;

type
  TNote = class;

  TNote = class(TModel<TNote>)
  private
    FId: Int64;
    FBody: string;
    FCreatedAt, FUpdatedAt: TDateTime;
  protected
    class procedure Define(Model: TModelInfo); override;
  published
    property Id: Int64 read FId write FId;
    property Body: string read FBody write FBody;
    property CreatedAt: TDateTime read FCreatedAt write FCreatedAt;
    property UpdatedAt: TDateTime read FUpdatedAt write FUpdatedAt;
  end;

implementation

class procedure TNote.Define(Model: TModelInfo);
begin
  Model.Fillable(['body']);
end;

end.
