{ Users in a collection of MongoDB, for Paravel.Auth:

    Auth.UseModel(TUser, TMongoUsers.Create('users'));

  The properties of TUser are the fields of a document, and its key is a string with the 24
  characters of _id. Auth reads and writes the collection. Everything else, such as adding a
  user, is done with Paravel.Mongo, for Save and the queries of a model need a table. }
unit Paravel.MongoUsers;

{$mode delphi}{$H+}

interface

uses
  Paravel.Support, Paravel.Model, Paravel.Auth;

type
  TMongoUsers = class(TUserSource)
  private
    FCollection: string;
  public
    { Without a name, the collection has the name of the table that the model would have. }
    constructor Create(const Collection: string = '');
    function Find(const Values: TData): TModel; override;
    procedure Store(User: TModel; const Column: string; const Value: TData); override;
    { For a document that was read already }
    class function FromDocument(const Document: TData): TModel; static;
  end;

implementation

uses
  Paravel.Mongo;

constructor TMongoUsers.Create(const Collection: string);
begin
  inherited Create;
  FCollection := Collection;
end;

class function TMongoUsers.FromDocument(const Document: TData): TModel;
var
  Row: TData;
  I: Integer;
begin
  Row := TData.Map;
  for I := 0 to Document.Count - 1 do
    if Document.KeyAt(I) = '_id' then
      Row[Auth.UserClass.Info.KeyName] := Document.At(I).AsString
    else
      Row[Document.KeyAt(I)] := Document.At(I);
  Result := Auth.UserClass.FromRow(Row);
end;

function TMongoUsers.Find(const Values: TData): TModel;
var
  Query: IMongoQuery;
  Document: TData;
  I: Integer;
begin
  if FCollection = '' then
    FCollection := Auth.UserClass.Info.TableName;
  Query := Mongo.Collection(FCollection);
  for I := 0 to Values.Count - 1 do
    if Values.KeyAt(I) = Auth.UserClass.Info.KeyName then
      Query := Query.Where('_id', Values.At(I))
    else
      Query := Query.Where(Values.KeyAt(I), Values.At(I));
  Document := Query.First;
  Result := nil;
  if not Document.IsNull then
    Result := FromDocument(Document);
end;

procedure TMongoUsers.Store(User: TModel; const Column: string; const Value: TData);
begin
  Mongo.Collection(FCollection).Where('_id', User.Key).Update([Column, Value]);
end;

end.
