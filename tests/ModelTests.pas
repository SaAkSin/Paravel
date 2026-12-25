{ Tests of relations, casts, observers, scopes, the parts of the query builder that go beyond
  the test called database, and of a second connection }
unit ModelTests;

{$mode delphi}{$H+}

interface

procedure TestRelations;
procedure TestModels;
procedure TestQueries;
procedure TestConnections;

implementation

uses
  SysUtils, Testing, Paravel.Support, Paravel.Database, Paravel.Model, Paravel.Crypto;

type
  TCountry = class;
  TCountry = class(TModel<TCountry>)
  private
    FId: Int64;
    FName: string;
  public
    class procedure Define(Model: TModelInfo); override;
  published
    property Id: Int64 read FId write FId;
    property Name: string read FName write FName;
  end;

  TWriter = class;
  TWriter = class(TModel<TWriter>)
  private
    FId, FCountryId: Int64;
    FName, FPassword, FSecret, FOptions: string;
  public
    class procedure Define(Model: TModelInfo); override;
  published
    property Id: Int64 read FId write FId;
    property CountryId: Int64 read FCountryId write FCountryId;
    property Name: string read FName write FName;
    property Password: string read FPassword write FPassword;
    property Secret: string read FSecret write FSecret;
    property Options: string read FOptions write FOptions;
  end;

  TArticle = class;
  TArticle = class(TModel<TArticle>)
  private
    FId, FWriterId, FVotes: Int64;
    FTitle: string;
    FApproved: Boolean;
  public
    class procedure Define(Model: TModelInfo); override;
  published
    property Id: Int64 read FId write FId;
    property WriterId: Int64 read FWriterId write FWriterId;
    property Votes: Int64 read FVotes write FVotes;
    property Title: string read FTitle write FTitle;
    property Approved: Boolean read FApproved write FApproved;
  end;

  TPhoto = class;
  TPhoto = class(TModel<TPhoto>)
  private
    FId, FPhotoableId: Int64;
    FPhotoableType, FPath: string;
  public
    class procedure Define(Model: TModelInfo); override;
  published
    property Id: Int64 read FId write FId;
    property PhotoableType: string read FPhotoableType write FPhotoableType;
    property PhotoableId: Int64 read FPhotoableId write FPhotoableId;
    property Path: string read FPath write FPath;
  end;

  TLabel = class;
  TLabel = class(TModel<TLabel>)
  private
    FId: Int64;
    FName: string;
  public
    class procedure Define(Model: TModelInfo); override;
  published
    property Id: Int64 read FId write FId;
    property Name: string read FName write FName;
  end;

  TTicket = class;
  TTicket = class(TModel<TTicket>)
  private
    FId, FName: string;
    FHidden: Boolean;
  public
    class procedure Define(Model: TModelInfo); override;
  published
    property Id: string read FId write FId;
    property Name: string read FName write FName;
    property Hidden: Boolean read FHidden write FHidden;
  end;

  TNote = class;
  TNote = class(TModel<TNote>)
  private
    FId: Int64;
    FText: string;
  public
    class procedure Define(Model: TModelInfo); override;
  published
    property Id: Int64 read FId write FId;
    property Text: string read FText write FText;
  end;

  TWriterObserver = class(TModelObserver)
  public
    procedure Creating(Model: TModel); override;
    procedure Created(Model: TModel); override;
    procedure Updated(Model: TModel); override;
    procedure Saved(Model: TModel); override;
    procedure Deleted(Model: TModel); override;
  end;

  TModelTables = class(TMigration)
  public
    procedure Up; override;
    procedure Down; override;
  end;

var
  Seen: string;

procedure OnlyVisible(Query: TQueryCore);
begin
  Query.Where('hidden', False);
end;

procedure Popular(Query: TQueryCore);
begin
  Query.Where('votes', '>=', 30);
end;

class procedure TCountry.Define(Model: TModelInfo);
begin
  Model.Fillable(['name']);
  Model.HasMany('writers', TWriter);
  Model.HasManyThrough('articles', TArticle, TWriter);
  Model.HasOneThrough('article', TArticle, TWriter);
end;

class procedure TWriter.Define(Model: TModelInfo);
begin
  Model.Fillable(['name', 'password', 'secret', 'options', 'country_id']);
  Model.Hidden(['password']);
  Model.Casts(['password', 'hashed', 'secret', 'encrypted', 'options', 'json']);
  Model.BelongsTo('country', TCountry);
  Model.HasMany('articles', TArticle);
  Model.MorphOne('photo', TPhoto, 'photoable');
end;

class procedure TArticle.Define(Model: TModelInfo);
begin
  Model.Fillable(['title', 'votes', 'writer_id', 'approved']);
  Model.BelongsTo('writer', TWriter);
  Model.MorphMany('photos', TPhoto, 'photoable');
  Model.MorphToMany('labels', TLabel, 'labelable');
  Model.WithPivot('labels', ['sort']);
  Model.PivotTimestamps('labels');
end;

class procedure TPhoto.Define(Model: TModelInfo);
begin
  Model.Fillable(['path', 'photoable_type', 'photoable_id']);
  Model.MorphTo('photoable', [TWriter, TArticle]);
end;

class procedure TLabel.Define(Model: TModelInfo);
begin
  Model.Fillable(['name']);
  Model.MorphedByMany('articles', TArticle, 'labelable');
end;

class procedure TTicket.Define(Model: TModelInfo);
begin
  Model.Fillable(['name', 'hidden']);
  Model.Uuids;
  Model.GlobalScope('visible', OnlyVisible);
end;

class procedure TNote.Define(Model: TModelInfo);
begin
  Model.Fillable(['text']);
  Model.Connection('second');
end;

procedure TWriterObserver.Creating(Model: TModel);
begin
  if Model['name'].AsString = 'nobody' then
    raise EParavel.Create('The observer says no.');
  Seen := Seen + 'creating ';
end;

procedure TWriterObserver.Created(Model: TModel);
begin
  Seen := Seen + 'created ';
end;

procedure TWriterObserver.Updated(Model: TModel);
begin
  Seen := Seen + 'updated ';
end;

procedure TWriterObserver.Saved(Model: TModel);
begin
  Seen := Seen + 'saved ';
end;

procedure TWriterObserver.Deleted(Model: TModel);
begin
  Seen := Seen + 'deleted ';
end;

procedure TModelTables.Up;
begin
  with Schema.CreateTable('countries') do
  begin
    Id;
    Str('name').Unique;
    Timestamps;
  end;
  with Schema.CreateTable('writers') do
  begin
    Id;
    ForeignId('country_id').Nullable;
    Str('name');
    Str('password').Nullable;
    LongText('secret').Nullable;
    Json('options').Nullable;
    Timestamps;
  end;
  with Schema.CreateTable('articles') do
  begin
    Id;
    ForeignId('writer_id').Nullable;
    Str('title');
    BigInt('votes').Default(0);
    Bool('approved').Default(False);
    Timestamps;
  end;
  with Schema.CreateTable('photos') do
  begin
    Id;
    Morphs('photoable');
    Str('path');
    Timestamps;
  end;
  with Schema.CreateTable('labels') do
  begin
    Id;
    Str('name');
    Timestamps;
  end;
  with Schema.CreateTable('labelables') do
  begin
    ForeignId('label_id');
    Morphs('labelable');
    Int('sort').Default(0);
    Timestamps;
  end;
  with Schema.CreateTable('tickets') do
  begin
    Uuid;
    Str('name');
    Bool('hidden').Default(False);
    Timestamps;
  end;
end;

procedure TModelTables.Down;
var
  Name: string;
begin
  for Name in TStringArray.Create('tickets', 'labelables', 'labels', 'photos', 'articles',
    'writers', 'countries') do
    Schema.Drop(Name);
end;

procedure TestRelations;
var
  Scope: TScope;
  Korea, France: TCountry;
  Kim, Lee: TWriter;
  First, Second: TArticle;
  Red, Blue: TLabel;
  Text: string;
  Failed: Boolean;
begin
  RegisterMigration('2026_01_01_000005_create_model_tables', TModelTables);
  RunMigrations;
  Scope := TScope.Create;
  try
    { For the encrypted column of a writer }
    SetEnv('APP_KEY', 'base64:' + ToBase64(RandomBytes(32)));
    Korea := TCountry.CreateFrom(['name', 'Korea']);
    France := TCountry.CreateFrom(['name', 'France']);
    Kim := TWriter.CreateFrom(['name', 'Kim', 'country_id', Korea.Id]);
    Lee := TWriter.CreateFrom(['name', 'Lee', 'country_id', Korea.Id]);
    First := TArticle.CreateFrom(['title', 'First', 'votes', 10, 'writer_id', Kim.Id]);
    Second := TArticle.CreateFrom(['title', 'Second', 'votes', 50, 'writer_id', Lee.Id,
      'approved', True]);

    { Through }
    CheckEquals(2, Korea.Related('articles').Count, 'through another table');
    CheckEquals(0, France.Related('articles').Count, 'nothing through it');
    CheckEquals(1, TCountry.WhereHas('articles').Count, 'WhereHas through');
    CheckEquals('First', Korea.Related('article')['title'].AsString, 'one through');
    CheckEquals(2, TCountry.Query.WithCount(['articles']).OrderBy('id').First['articles_count'].AsInteger,
      'count through');
    CheckEquals(1, TArticle.Info.IndexOf('writer_id'), 'columns');

    { Polymorphic }
    TPhoto.CreateFrom(['path', 'kim.png', 'photoable_type', 'writer', 'photoable_id', Kim.Id]);
    TPhoto.CreateFrom(['path', '1.png', 'photoable_type', 'article', 'photoable_id', First.Id]);
    TPhoto.CreateFrom(['path', '2.png', 'photoable_type', 'article', 'photoable_id', First.Id]);
    CheckEquals('kim.png', Kim.Related('photo')['path'].AsString, 'morph one');
    Check(Lee.Related('photo').IsNull, 'without a photo');
    CheckEquals(2, First.Related('photos').Count, 'morph many');
    CheckEquals(0, Second.Related('photos').Count, 'none of these');
    Text := '';
    with TPhoto.WithRelated(['photoable', 'photoable.country', 'photoable.writer']).OrderBy('id').Get do
      Text := ToJson(ToData);
    CheckHas('"name":"Kim"', Text, 'morph to a writer');
    CheckHas('"name":"Korea"', Text, 'and what only a writer has');
    CheckHas('"title":"First"', Text, 'morph to an article');
    CheckEquals(1, TArticle.WhereHas('photos').Count, 'WhereHas with a type');
    CheckEquals(1, TArticle.Query.WhereDoesntHave('photos').Count, 'the others');

    { Many to many, with columns in between }
    Red := TLabel.CreateFrom(['name', 'red']);
    Blue := TLabel.CreateFrom(['name', 'blue']);
    First.Attach('labels', Red.Id, ['sort', 5]);
    First.Attach('labels', [Blue.Id]);
    Second.Attach('labels', [Red.Id]);
    CheckEquals(2, First.Related('labels').Count, 'labels');
    CheckEquals(5, First.Related('labels').At(0)['pivot']['sort'].AsInteger, 'a column in between');
    Check(not First.Related('labels').At(0)['pivot']['created_at'].IsNull, 'times in between');
    First.UpdatePivot('labels', Red.Id, ['sort', 7]);
    CheckEquals(7, First.Related('labels').At(0)['pivot']['sort'].AsInteger, 'changed');
    CheckEquals(0, Second.Related('labels').At(0)['pivot']['sort'].AsInteger, 'and only this one');
    CheckEquals(2, Red.Related('articles').Count, 'from the other side');
    First.Sync('labels', [Blue.Id]);
    CheckEquals('blue', First.Related('labels').At(0)['name'].AsString, 'sync');
    CheckEquals(1, First.Related('labels').Count, 'sync takes away');
    First.Detach('labels', [Blue.Id]);
    CheckEquals(0, First.Related('labels').Count, 'detach');
    CheckEquals(1, Second.Related('labels').Count, 'of one model only');

    { Conditions for relations }
    CheckEquals('Lee', TWriter.Query.WhereHas('articles', TArticle.Where('votes', '>', 20))
      .Value('name').AsString, 'WhereHas with a query');
    CheckEquals('Kim', TWriter.Query.WhereDoesntHave('articles', TArticle.Where('votes', '>', 20))
      .Value('name').AsString, 'and the opposite');
    TArticle.CreateFrom(['title', 'Third', 'votes', 90, 'writer_id', Kim.Id]);
    with TWriter.Query.WithRelated('articles', TArticle.Where('votes', '>', 20)).OrderBy('id').Get do
    begin
      CheckEquals(1, DataAt(0)['articles'].Count, 'only some of them');
      CheckEquals('Third', DataAt(0)['articles'].At(0)['title'].AsString, 'the right one');
    end;
    Failed := False;
    try
      TPhoto.WhereHas('photoable').Count;
    except
      on E: EDatabase do Failed := True;
    end;
    Check(Failed, 'MorphTo has no single table');
  finally
    Scope.Free;
  end;
end;

procedure TestModels;
var
  Scope: TScope;
  Writer: TWriter;
  Ticket, Other: TTicket;
  Row, Options: TData;
  Failed: Boolean;
begin
  Scope := TScope.Create;
  try
    ObserveModel(TWriter, TWriterObserver);
    { Casts }
    Writer := TWriter.CreateFrom(['name', 'Park', 'password', 'open sesame', 'secret', '비밀 번호',
      'options', Pairs(['theme', 'dark', 'size', 3, 'tags', ParseJson('["a","b"]')])]);
    CheckEquals('creating created saved ', Seen, 'the observer');
    Row := Table('writers').Where('id', Writer.Id).First.ToData;
    Check(Hash.IsHashed(Row['password'].AsString), 'a hash is stored');
    Check(Hash.Check('open sesame', Row['password'].AsString), 'the right one');
    Check(Pos('비밀', Row['secret'].AsString) = 0, 'nobody can read the secret');
    Writer := TWriter.Find(Writer.Id);
    CheckEquals('비밀 번호', Writer.Secret, 'but the program can');
    Check(not Writer.IsDirty, 'as it was read');
    CheckEquals('dark', Writer['options']['theme'].AsString, 'a map');
    Options := Writer['options'];
    Options['theme'] := 'light';
    Writer['options'] := Options;
    Seen := '';
    Writer.Save;
    CheckEquals('updated saved ', Seen, 'the observer again');
    CheckHas('"options":{', ToJson(TWriter.Find(Writer.Id)), 'JSON in JSON');
    CheckEquals('light', TWriter.Find(Writer.Id)['options']['theme'].AsString, 'the new value');
    Check(Hash.Check('open sesame', TWriter.Find(Writer.Id).Password), 'no hash of a hash');
    Failed := False;
    try
      TWriter.CreateFrom(['name', 'nobody']);
    except
      on E: EParavel do Failed := True;
    end;
    Check(Failed and not TWriter.Where('name', 'nobody').Exists, 'the observer can stop it');

    { JSON in conditions }
    CheckEquals(1, TWriter.Where('options->theme', 'light').Count, 'a part of the JSON');
    CheckEquals(1, TWriter.Where('options->size', '>', 2).Count, 'a number in it');
    CheckEquals(1, TWriter.Query.WhereJsonContains('options->tags', 'b').Count, 'in a list');
    CheckEquals(0, TWriter.Query.WhereJsonContains('options->tags', 'c').Count, 'not in it');
    CheckEquals(1, TWriter.Query.WhereJsonLength('options->tags', '=', 2).Count, 'the length');
    Failed := False;
    try
      TWriter.Where('options->a'' or 1=1 --', 1).Count;
    except
      on E: EDatabase do Failed := True;
    end;
    Check(Failed, 'no SQL in a path');

    Seen := '';
    Writer.Delete;
    CheckEquals('deleted ', Seen, 'the observer sees the end');

    { Keys that are no numbers, and a scope for all queries }
    Ticket := TTicket.CreateFrom(['name', 'one']);
    CheckEquals(36, Length(Ticket.Id), 'a UUID');
    CheckEquals('7', Ticket.Id[15], 'its version');
    CheckEquals('one', TTicket.Find(Ticket.Id).Name, 'found again');
    Other := TTicket.CreateFrom(['name', 'two', 'hidden', True]);
    CheckEquals(1, TTicket.Count, 'only visible ones');
    CheckEquals(1, TTicket.Where('name', 'one').OrWhere('name', 'two').Count, 'no way around it');
    CheckEquals(2, TTicket.Query.WithoutGlobalScopes.Count, 'all of them');
    CheckEquals(2, TTicket.Query.WithoutGlobalScopes(['visible']).Count, 'by name');
    Other.Name := 'three';
    Other.Save;
    Other.Refresh;
    CheckEquals('three', Other.Name, 'a model finds its row anyway');
    TTicket.Query.Update(['name', 'x']);
    Other.Refresh;
    CheckEquals('three', Other.Name, 'Update keeps to the scope');
  finally
    Scope.Free;
  end;
end;

var
  { For CurrentCursor }
  CursorOfTest: string;
  LastStatement: string;

function GiveCursor: string;
begin
  Result := CursorOfTest;
end;

procedure KeepStatement(const Sql: string; Milliseconds: Integer);
begin
  LastStatement := Sql;
end;

procedure TestQueries;
var
  Scope: TScope;
  Rows: array of TData;
  I, Total, Pages: Integer;
  List: TModels<TArticle>;
  Article: TArticle;
  Page: TCursorPaginator;
  Before, Place: string;
  OldCursor: function: string;
  Transaction: ITransaction;
begin
  OldCursor := nil;
  Scope := TScope.Create;
  try
    TArticle.Query.Delete;
    { Many rows }
    SetLength(Rows, 1000);
    for I := 0 to High(Rows) do
      Rows[I] := Pairs(['title', 'Row ' + IntToStr(I), 'votes', I mod 7]);
    CheckEquals(1000, TArticle.Query.InsertMany(Rows), 'many rows');
    CheckEquals(1000, TArticle.Count, 'they are there');
    Check(not TArticle.First['created_at'].IsNull or (TArticle.Info.IndexOf('created_at') < 0),
      'with times');
    Total := 0;
    Pages := 0;
    for List in TArticle.Query.Chunks(300) do
    begin
      Inc(Pages);
      for Article in List do
        Inc(Total, 1);
    end;
    CheckEquals(1000, Total, 'chunks have all rows');
    CheckEquals(4, Pages, 'the number of chunks');
    Total := 0;
    { A condition stays, also when the body changes what it asks for. }
    for List in TArticle.Where('votes', 3).OrWhere('votes', 4).Chunks(50) do
    begin
      Inc(Total, List.Count);
      for Article in List do
      begin
        Article.Votes := 100;
        Article.Save;
      end;
    end;
    CheckEquals(286, Total, 'chunks of rows that change');

    { Upsert }
    TCountry.Query.Upsert([Pairs(['name', 'Korea']), Pairs(['name', 'Peru'])], ['name']);
    CheckEquals(3, TCountry.Count, 'one more country');
    CheckEquals(3, TCountry.Query.Count, 'no double');
    TCountry.Query.InsertOrIgnore([Pairs(['name', 'Peru']), Pairs(['name', 'Chile'])]);
    CheckEquals(4, TCountry.Count, 'insert or ignore');

    { Unions, exists, locks }
    CheckEquals(2, TCountry.Where('name', 'Peru').Union(TCountry.Where('name', 'Chile')).Get.Count,
      'union');
    CheckEquals('Peru', TCountry.Where('name', 'Peru').UnionAll(TCountry.Where('name', 'Chile'))
      .OrderByDesc('name').Limit(1).Get.Models[0]['name'].AsString, 'the order of a union');
    CheckEquals(2, TCountry.Where('name', 'Peru').Union(TCountry.Where('name', 'Chile')).Count,
      'the count of a union');
    CheckEquals(1, TCountry.Query.WhereExists(TWriter.Query.WhereColumn('writers.country_id', '=',
      'countries.id')).Count, 'exists');
    CheckEquals(3, TCountry.Query.WhereNotExists(TWriter.Query.WhereColumn('writers.country_id',
      '=', 'countries.id')).Count, 'not exists');
    Transaction := DB.Transaction;
    CheckEquals(4, TCountry.Query.LockForUpdate.Get.Count, 'a lock');
    CheckEquals(4, TCountry.Query.SharedLock.Get.Count, 'a shared lock');
    Transaction.Commit;
    Transaction := nil;

    { A cursor. Without a request, the address does not matter. }
    Page := TArticle.Query.OrderByDesc('votes').CursorPaginate(10);
    CheckEquals(10, Page.Items.Count, 'the first page');
    CheckEquals(100, Page.Items.Models[0]['votes'].AsInteger, 'in order');
    Check((Page.NextCursor <> '') and (Page.PreviousCursor = ''), 'there is more after it');
    CheckHas('"prev_page_url":null', ToJson(Page), 'as JSON');

    { All pages in turn, and back again. Many rows have the same votes. }
    @OldCursor := @CurrentCursor;
    CurrentCursor := GiveCursor;
    CursorOfTest := '';
    Before := '';
    Total := 0;
    Pages := 0;
    repeat
      Page := TArticle.Query.OrderByDesc('votes').OrderBy('id').CursorPaginate(300);
      Inc(Pages);
      for I := 0 to Page.Items.Count - 1 do
      begin
        Article := Page.Items.Models[I] as TArticle;
        Place := Format('%.4d %.8d', [1000 - Article.Votes, Article.Id]);
        Check(Place > Before, 'the next row');
        Before := Place;
        Inc(Total);
      end;
      if Page.NextCursor <> '' then
        CursorOfTest := Page.NextCursor;
    until (Page.NextCursor = '') or (Pages > 10);
    CheckEquals(TArticle.Count, Total, 'every row once');
    LastStatement := '';
    OnQuery := KeepStatement;
    while Page.PreviousCursor <> '' do
    begin
      CursorOfTest := Page.PreviousCursor;
      Page := TArticle.Query.OrderByDesc('votes').OrderBy('id').CursorPaginate(300);
      Dec(Pages);
      for I := Page.Items.Count - 1 downto 0 do
      begin
        Article := Page.Items.Models[I] as TArticle;
        Place := Format('%.4d %.8d', [1000 - Article.Votes, Article.Id]);
        Check(Place < Before, 'the row before');
        Before := Place;
      end;
      Check(Pages > 0, 'an end');
    end;
    OnQuery := nil;
    CheckEquals(1, Pages, 'back at the first page');
    { Without this condition, PostgreSQL reads the index from its start. }
    CheckHas('where (`votes` >= ? and ((', LastStatement, 'the statement of a cursor');
  finally
    OnQuery := nil;
    if Assigned(OldCursor) then
      @CurrentCursor := @OldCursor;
    Scope.Free;
  end;
end;

procedure TestConnections;
var
  Scope: TScope;
  Transaction: ITransaction;
begin
  Scope := TScope.Create;
  try
    SetEnv('DB_SECOND_CONNECTION', 'sqlite');
    SetEnv('DB_SECOND_DATABASE', BasePath('second.sqlite'));
    DeleteFile(BasePath('second.sqlite'));
    Schema.UseConnection('second');
    with Schema.CreateTable('notes') do
    begin
      Id;
      Str('text');
      Timestamps;
    end;
    Schema.UseConnection('');
    Check(not Schema.HasTable('notes'), 'not in the first one');
    TNote.CreateFrom(['text', 'one']);
    CheckEquals(1, TNote.Count, 'a model of the second connection');
    CheckEquals('one', Table('notes', 'second').First['text'].AsString, 'a table of it');
    Transaction := DB.Transaction('second');
    TNote.First.Delete;
    Transaction.Rollback;
    CheckEquals(1, TNote.Count, 'its own transaction');
    Transaction := DB.Transaction('second');
    TNote.First.Delete;
    DB.RollbackAll;
    Transaction := nil;
    CheckEquals(1, TNote.Count, 'at the end of a request');
  finally
    Scope.Free;
  end;
end;

end.
