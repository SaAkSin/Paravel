{ What an API shows of a model:

    TPostResource = class(TResource)
    protected
      procedure Build; override;
    end;

    procedure TPostResource.Build;
    var
      Post: TPost;
    begin
      Post := TPost(Item);
      Add('id', Post.Id);
      Add('title', Post.Title);
      AddRelated('author', 'user', TUserResource);
    end;

    Result := TPostResource.One(Post);
    Result := TPostResource.Many(TPost.Paginate(20));

  TJsonApiResource makes documents of JSON:API in the same way. }
unit Paravel.Resource;

{$mode delphi}{$H+}

interface

uses
  SysUtils, Classes, Paravel.Support, Paravel.Model, Paravel.Http;

type
  TResource = class;
  TResourceClass = class of TResource;

  TResource = class
  private
    FItem: TModel;
    FMap: TData;
  protected
    { Calls Add for everything that is shown. Without it, that is what the model shows. }
    procedure Build; virtual;
    procedure Add(const Name: string; const Value: TData);
    { Value has been calculated in any case. An if is better when that takes long. }
    procedure AddWhen(Condition: Boolean; const Name: string; const Value: TData);
    { A relation, but only when it has been loaded, so that lists need no query for each
      model. The controller decides with WithRelated. }
    procedure AddRelated(const Name, Relation: string; ResourceClass: TResourceClass); overload;
    procedure AddRelated(const Name: string; ResourceClass: TResourceClass); overload;
    { posts_count, when WithCount has asked for it }
    procedure AddCount(const Relation: string);
    { All columns with these names }
    procedure AddColumns(const Names: array of string);
    { Beside the data, for one model and for lists }
    class function More: TData; virtual;
    { The key around the data. Without one ('') there is none, but pages need it. }
    class function Wrap: string; virtual;
    property Item: TModel read FItem;
  public
    constructor Create(AItem: TModel); virtual;
    class function DataOf(AItem: TModel): TData; virtual;
    class function ListOf(List: TModelList): TData; virtual;
    { With the status 201 for a model that Save has just inserted }
    class function One(AItem: TModel): TResponse; virtual;
    class function Many(List: TModelList): TResponse; overload; virtual;
    { With links and meta }
    class function Many(Page: TPaginator): TResponse; overload; virtual;
    class function Many(Page: TCursorPaginator): TResponse; overload; virtual;
  end;

  { A document of https://jsonapi.org. Build adds the attributes, and Relations names what
    can come with them:

      procedure TPostResource.Relations;
      begin
        AddRelation('author', 'user', TUserResource);
      end;

    /posts?include=author,comments.author loads these relations, and
    /posts?fields[posts]=title shows only this attribute. }
  TJsonApiResource = class(TResource)
  private
    FRelations: TStringList;
    function Identifier: TData;
    function Document(const Includes: TStringArray): TData;
    class procedure Render(List: TModelList; const Includes: TStringArray; Target: TData;
      Seen: TStrings; Others: TData);
    class function Respond(const Data, Others, Links, Meta: TData): TResponse;
    class function ManyOf(List: TModelList; const Links, Meta: TData): TResponse;
  protected
    { posts. Without it, the name of the table }
    function Kind: string; virtual;
    procedure Relations; virtual;
    { Name is that of the document, and Relation the one of the model }
    procedure AddRelation(const Name, Relation: string; ResourceClass: TResourceClass); overload;
    procedure AddRelation(const Name: string; ResourceClass: TResourceClass); overload;
    { The address of this model, or '' }
    function SelfUrl: string; virtual;
  public
    constructor Create(AItem: TModel); override;
    destructor Destroy; override;
    class function One(AItem: TModel): TResponse; override;
    class function Many(List: TModelList): TResponse; override;
    class function Many(Page: TPaginator): TResponse; override;
    class function Many(Page: TCursorPaginator): TResponse; override;
  end;
  TJsonApiResourceClass = class of TJsonApiResource;

implementation

uses
  StrUtils, Math;

{ The numbers and addresses around a page, in the form of Laravel }

function TextOrNull(const Text: string): TData;
begin
  Result := TData.Null;
  if Text <> '' then
    Result := Text;
end;

function PathOfRequest: TData;
begin
  Result := TData.Null;
  if CurrentRequest <> nil then
    Result := CurrentRequest.Url;
end;

function LinksOf(Page: TPaginator): TData; overload;
begin
  Result := Pairs(['first', Page.Url(1), 'last', Page.Url(Page.LastPage), 'prev', TData.Null,
    'next', TData.Null]);
  if Page.Page > 1 then
    Result['prev'] := Page.Url(Page.Page - 1);
  if Page.Page < Page.LastPage then
    Result['next'] := Page.Url(Page.Page + 1);
end;

function MetaOf(Page: TPaginator): TData; overload;
var
  First: Int64;
begin
  Result := Pairs(['current_page', Page.Page, 'from', TData.Null, 'last_page', Page.LastPage,
    'path', PathOfRequest, 'per_page', Page.PerPage, 'to', TData.Null, 'total', Page.Total]);
  if Page.Items.Count = 0 then Exit;
  First := Int64(Page.Page - 1) * Page.PerPage + 1;
  Result['from'] := First;
  Result['to'] := First + Page.Items.Count - 1;
end;

function LinksOf(Page: TCursorPaginator): TData; overload;
begin
  Result := Pairs(['first', TData.Null, 'last', TData.Null, 'prev', TextOrNull(Page.PreviousUrl),
    'next', TextOrNull(Page.NextUrl)]);
end;

function MetaOf(Page: TCursorPaginator): TData; overload;
begin
  Result := Pairs(['path', PathOfRequest, 'per_page', Page.PerPage, 'next_cursor',
    TextOrNull(Page.NextCursor), 'prev_cursor', TextOrNull(Page.PreviousCursor)]);
end;

{ TResource }

constructor TResource.Create(AItem: TModel);
begin
  inherited Create;
  FItem := AItem;
  FMap := TData.Map;
end;

procedure TResource.Build;
var
  All: TData;
  I: Integer;
begin
  All := FItem.ToData;
  for I := 0 to All.Count - 1 do
    Add(All.KeyAt(I), All.At(I));
end;

procedure TResource.Add(const Name: string; const Value: TData);
begin
  FMap[Name] := Value;
end;

procedure TResource.AddWhen(Condition: Boolean; const Name: string; const Value: TData);
begin
  if Condition then
    Add(Name, Value);
end;

procedure TResource.AddRelated(const Name, Relation: string; ResourceClass: TResourceClass);
var
  Value: TData;
begin
  if not FItem.IsLoaded(Relation) then Exit;
  Value := FItem.Related(Relation);
  if Value.IsNull then
    Add(Name, Value)
  else if Value.AsObject is TModelList then
    Add(Name, ResourceClass.ListOf(TModelList(Value.AsObject)))
  else
    Add(Name, ResourceClass.DataOf(TModel(Value.AsObject)));
end;

procedure TResource.AddRelated(const Name: string; ResourceClass: TResourceClass);
begin
  AddRelated(Name, Name, ResourceClass);
end;

procedure TResource.AddCount(const Relation: string);
var
  Name: string;
begin
  Name := SnakeCase(Relation) + '_count';
  AddWhen(not FItem[Name].IsNull, Name, FItem[Name]);
end;

procedure TResource.AddColumns(const Names: array of string);
var
  Name: string;
begin
  for Name in Names do
    Add(Name, FItem[Name]);
end;

class function TResource.More: TData;
begin
  Result := TData.Map;
end;

class function TResource.Wrap: string;
begin
  Result := 'data';
end;

class function TResource.DataOf(AItem: TModel): TData;
var
  Resource: TResource;
begin
  if AItem = nil then Exit(TData.Null);
  Resource := Create(AItem);
  try
    Resource.Build;
    Result := Resource.FMap;
  finally
    Resource.Free;
  end;
end;

class function TResource.ListOf(List: TModelList): TData;
var
  I: Integer;
begin
  Result := TData.List;
  for I := 0 to List.Count - 1 do
    Result.Add(DataOf(List.Models[I]));
end;

procedure AddAll(Target: TData; const Source: TData);
var
  I: Integer;
begin
  for I := 0 to Source.Count - 1 do
    Target[Source.KeyAt(I)] := Source.At(I);
end;

function Wrapped(ResourceClass: TResourceClass; const Data, Links, Meta: TData): TData;
var
  Name: string;
begin
  Name := ResourceClass.Wrap;
  { There has to be a place for the rest. }
  if (Name = '') and ((ResourceClass.More.Count > 0) or not Links.IsNull) then
    Name := 'data';
  if Name = '' then Exit(Data);
  Result := TData.Map;
  Result[Name] := Data;
  if not Links.IsNull then
  begin
    Result['links'] := Links;
    Result['meta'] := Meta;
  end;
  AddAll(Result, ResourceClass.More);
end;

class function TResource.One(AItem: TModel): TResponse;
begin
  if AItem = nil then
    raise EHttp.Create(404);
  Result := Json(Wrapped(Self, DataOf(AItem), TData.Null, TData.Null),
    IfThen(AItem.WasCreated, 201, 200));
end;

class function TResource.Many(List: TModelList): TResponse;
begin
  Result := Json(Wrapped(Self, ListOf(List), TData.Null, TData.Null));
end;

class function TResource.Many(Page: TPaginator): TResponse;
begin
  Result := Json(Wrapped(Self, ListOf(Page.Items), LinksOf(Page), MetaOf(Page)));
end;

class function TResource.Many(Page: TCursorPaginator): TResponse;
begin
  Result := Json(Wrapped(Self, ListOf(Page.Items), LinksOf(Page), MetaOf(Page)));
end;

{ TJsonApiResource }

constructor TJsonApiResource.Create(AItem: TModel);
begin
  inherited Create(AItem);
  { Name=Relation, with the class as its object }
  FRelations := TStringList.Create;
end;

destructor TJsonApiResource.Destroy;
begin
  FRelations.Free;
  inherited Destroy;
end;

function TJsonApiResource.Kind: string;
begin
  Result := FItem.Info.TableName;
end;

procedure TJsonApiResource.Relations;
begin
end;

procedure TJsonApiResource.AddRelation(const Name, Relation: string; ResourceClass: TResourceClass);
begin
  if not ResourceClass.InheritsFrom(TJsonApiResource) then
    raise EParavel.CreateFmt('%s has to be a TJsonApiResource, as %s is one.',
      [ResourceClass.ClassName, ClassName]);
  FRelations.AddObject(Name + '=' + Relation, TObject(ResourceClass));
end;

procedure TJsonApiResource.AddRelation(const Name: string; ResourceClass: TResourceClass);
begin
  AddRelation(Name, Name, ResourceClass);
end;

function TJsonApiResource.SelfUrl: string;
begin
  Result := '';
end;

function TJsonApiResource.Identifier: TData;
begin
  Result := Pairs(['type', Kind, 'id', FItem.Key.AsString]);
end;

{ The first names of paths, each one once: author,comments,comments.author }
function HeadsOf(const Includes: TStringArray): TStringArray;
var
  Path, Head: string;
begin
  Result := nil;
  for Path in Includes do
  begin
    Head := Copy(Path, 1, Pos('.', Path + '.') - 1);
    if (Head = '') or (IndexStr(Head, Result) >= 0) then Continue;
    SetLength(Result, Length(Result) + 1);
    Result[High(Result)] := Head;
  end;
end;

function RestOf(const Includes: TStringArray; const Head: string): TStringArray;
var
  Path: string;
begin
  Result := nil;
  for Path in Includes do
    if StartsWith(Head + '.', Path) then
    begin
      SetLength(Result, Length(Result) + 1);
      Result[High(Result)] := Copy(Path, Length(Head) + 2, MaxInt);
    end;
end;

function IncludesOfRequest: TStringArray;
begin
  Result := nil;
  if CurrentRequest = nil then Exit;
  Result := SplitText(CurrentRequest.Query['include'].AsString, ',');
  { It decides how many queries there are. }
  if (Length(Result) > 20) or (Length(CurrentRequest.Query['include'].AsString) > 500) then
    raise EHttp.Create(400, 'There is too much to include.');
end;

{ One model. The relations in Includes have been loaded. }
function TJsonApiResource.Document(const Includes: TStringArray): TData;
var
  Fields: TStringArray;
  Wanted, Shown, Links, Value, One: TData;
  Name: string;
  I, J, Index: Integer;
  Inner: TJsonApiResource;
begin
  Build;
  Wanted := TData.Null;
  if CurrentRequest <> nil then
    Wanted := CurrentRequest.Query['fields'][Kind];
  if not Wanted.IsNull then
  begin
    Fields := SplitText(Wanted.AsString, ',');
    Shown := TData.Map;
    for I := 0 to FMap.Count - 1 do
      if IndexStr(FMap.KeyAt(I), Fields) >= 0 then
        Shown[FMap.KeyAt(I)] := FMap.At(I);
    FMap := Shown;
  end;
  Result := Identifier;
  { The key has its own place. }
  FMap.Remove('id');
  if FMap.Count > 0 then
    Result['attributes'] := FMap;
  Links := TData.Map;
  for Name in HeadsOf(Includes) do
  begin
    Index := FRelations.IndexOfName(Name);
    Value := FItem.Related(FRelations.ValueFromIndex[Index]);
    One := TData.Null;
    if not Value.IsNull and (Value.AsObject is TModelList) then
    begin
      One := TData.List;
      for J := 0 to Value.Count - 1 do
      begin
        Inner := TJsonApiResourceClass(FRelations.Objects[Index]).Create(
          TModel(Value.At(J).AsObject));
        One.Add(Inner.Identifier);
        Inner.Free;
      end;
    end
    else if not Value.IsNull then
    begin
      Inner := TJsonApiResourceClass(FRelations.Objects[Index]).Create(TModel(Value.AsObject));
      One := Inner.Identifier;
      Inner.Free;
    end;
    Links[Name] := Pairs(['data', One]);
  end;
  if Links.Count > 0 then
    Result['relationships'] := Links;
  if SelfUrl <> '' then
    Result['links'] := Pairs(['self', SelfUrl]);
end;

{ Adds the documents of List to Target, and what belongs to them to Others. Each relation is
  loaded for the whole list at once. }
class procedure TJsonApiResource.Render(List: TModelList; const Includes: TStringArray;
  Target: TData; Seen: TStrings; Others: TData);
var
  Resource: TJsonApiResource;
  Name, Relation, Mark: string;
  Next, Fresh: TModelList;
  NextClass: TJsonApiResourceClass;
  Value: TData;
  I, J, Index: Integer;
begin
  if List.Count = 0 then Exit;
  Resource := Create(List.Models[0]);
  try
    Resource.Relations;
    for Name in HeadsOf(Includes) do
    begin
      Index := Resource.FRelations.IndexOfName(Name);
      if Index < 0 then
        raise EHttp.Create(400, Format('%s cannot include "%s".', [Resource.Kind, Name]));
      Relation := Resource.FRelations.ValueFromIndex[Index];
      if List.Models[0].Info.FindRelation(Relation) <> nil then
        List.LoadRelated([Relation]);
    end;
  finally
    Resource.Free;
  end;
  for I := 0 to List.Count - 1 do
  begin
    Resource := Create(List.Models[I]);
    try
      Resource.Relations;
      Target.Add(Resource.Document(Includes));
    finally
      Resource.Free;
    end;
  end;
  Resource := Create(List.Models[0]);
  try
    Resource.Relations;
    for Name in HeadsOf(Includes) do
    begin
      Index := Resource.FRelations.IndexOfName(Name);
      Relation := Resource.FRelations.ValueFromIndex[Index];
      NextClass := TJsonApiResourceClass(Resource.FRelations.Objects[Index]);
      Next := TModelList.Create;
      for I := 0 to List.Count - 1 do
      begin
        Value := List.Models[I].Related(Relation);
        if Value.IsNull then Continue;
        if Value.AsObject is TModelList then
          for J := 0 to Value.Count - 1 do
            Next.Add(TModel(Value.At(J).AsObject))
        else
          Next.Add(TModel(Value.AsObject));
      end;
      { Each model is there once, however many lead to it. }
      Fresh := TModelList.Create;
      for I := 0 to Next.Count - 1 do
      begin
        Mark := Next.Models[I].Info.TableName + ' ' + Next.Models[I].Key.AsString;
        if Seen.IndexOf(Mark) >= 0 then Continue;
        Seen.Add(Mark);
        Fresh.Add(Next.Models[I]);
      end;
      NextClass.Render(Fresh, RestOf(Includes, Name), Others, Seen, Others);
    end;
  finally
    Resource.Free;
  end;
end;

class function TJsonApiResource.Respond(const Data, Others, Links, Meta: TData): TResponse;
var
  All: TData;
begin
  All := TData.Map;
  All['data'] := Data;
  if Others.Count > 0 then
    All['included'] := Others;
  if not Links.IsNull then
    All['links'] := Links;
  if not Meta.IsNull then
    All['meta'] := Meta;
  AddAll(All, More);
  Result := Json(All).WithType('application/vnd.api+json');
end;

class function TJsonApiResource.ManyOf(List: TModelList; const Links, Meta: TData): TResponse;
var
  Data, Others: TData;
  Seen: TStringList;
  I: Integer;
begin
  Data := TData.List;
  Others := TData.List;
  Seen := TStringList.Create;
  try
    Seen.Sorted := True;
    Seen.CaseSensitive := True;
    { What is the main thing already does not come a second time. }
    for I := 0 to List.Count - 1 do
      Seen.Add(List.Models[I].Info.TableName + ' ' + List.Models[I].Key.AsString);
    Render(List, IncludesOfRequest, Data, Seen, Others);
  finally
    Seen.Free;
  end;
  Result := Respond(Data, Others, Links, Meta);
end;

class function TJsonApiResource.One(AItem: TModel): TResponse;
var
  List: TModelList;
  Data, Others: TData;
  Seen: TStringList;
begin
  if AItem = nil then
    raise EHttp.Create(404);
  List := TModelList.Create;
  List.Add(AItem);
  Data := TData.List;
  Others := TData.List;
  Seen := TStringList.Create;
  try
    Seen.Sorted := True;
    Seen.CaseSensitive := True;
    Seen.Add(AItem.Info.TableName + ' ' + AItem.Key.AsString);
    Render(List, IncludesOfRequest, Data, Seen, Others);
  finally
    Seen.Free;
  end;
  Result := Respond(Data.At(0), Others, TData.Null, TData.Null);
  if AItem.WasCreated then
    Result.Status := 201;
end;

class function TJsonApiResource.Many(List: TModelList): TResponse;
begin
  Result := ManyOf(List, TData.Null, TData.Null);
end;

class function TJsonApiResource.Many(Page: TPaginator): TResponse;
begin
  Result := ManyOf(Page.Items, LinksOf(Page), MetaOf(Page));
end;

class function TJsonApiResource.Many(Page: TCursorPaginator): TResponse;
begin
  Result := ManyOf(Page.Items, LinksOf(Page), MetaOf(Page));
end;

end.
