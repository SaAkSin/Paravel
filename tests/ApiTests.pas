{ Tests of files, tokens, resources and factories }
unit ApiTests;

{$mode delphi}{$H+}

interface

procedure TestStorage;
procedure TestTokens;
procedure TestFactories;
procedure TestResources;

implementation

uses
  SysUtils, StrUtils, DateUtils, Testing, Paravel.Support, Paravel.Server, Paravel.Database,
  Paravel.Model, Paravel.Http, Paravel.Routing, Paravel.Application, Paravel.HttpClient,
  Paravel.Storage, Paravel.Tokens, Paravel.Resource, Paravel.Factory, Paravel.Auth, Paravel.Lang;

type
  TShop = class;
  TShop = class(TModel<TShop>)
  private
    FId: Int64;
    FName, FEmail: string;
  public
    class procedure Define(Model: TModelInfo); override;
  published
    property Id: Int64 read FId write FId;
    property Name: string read FName write FName;
    property Email: string read FEmail write FEmail;
  end;

  TItem = class;
  TItem = class(TModel<TItem>)
  private
    FId, FShopId, FPrice: Int64;
    FName: string;
  public
    class procedure Define(Model: TModelInfo); override;
  published
    property Id: Int64 read FId write FId;
    property ShopId: Int64 read FShopId write FShopId;
    property Name: string read FName write FName;
    property Price: Int64 read FPrice write FPrice;
  end;

  TBadge = class;
  TBadge = class(TModel<TBadge>)
  private
    FId: Int64;
    FName: string;
  public
    class procedure Define(Model: TModelInfo); override;
  published
    property Id: Int64 read FId write FId;
    property Name: string read FName write FName;
  end;

  TShopFactory = class(TFactory<TShop>)
  protected
    function Definition: TData; override;
  end;

  TItemFactory = class(TFactory<TItem>)
  protected
    function Definition: TData; override;
    procedure Saved(Model: TModel); override;
  end;

  TBadgeFactory = class(TFactory<TBadge>)
  protected
    function Definition: TData; override;
  end;

  TShopResource = class(TResource)
  protected
    procedure Build; override;
  end;

  TItemResource = class(TResource)
  protected
    procedure Build; override;
    class function More: TData; override;
  end;

  TShopDocument = class(TJsonApiResource)
  protected
    procedure Build; override;
    procedure Relations; override;
    function SelfUrl: string; override;
  end;

  TItemDocument = class(TJsonApiResource)
  protected
    procedure Build; override;
    procedure Relations; override;
  end;

  TApiTables = class(TMigration)
  public
    procedure Up; override;
  end;

var
  SavedItems: Integer;

class procedure TShop.Define(Model: TModelInfo);
begin
  Model.Fillable(['name']);
  Model.HasMany('items', TItem);
  Model.BelongsToMany('badges', TBadge);
end;

class procedure TItem.Define(Model: TModelInfo);
begin
  Model.Fillable(['name', 'price', 'shop_id']);
  Model.BelongsTo('shop', TShop);
end;

class procedure TBadge.Define(Model: TModelInfo);
begin
  Model.Fillable(['name']);
end;

procedure TApiTables.Up;
begin
  with Schema.CreateTable('shops') do
  begin
    Id;
    Str('name');
    Str('email').Unique;
    Timestamps;
  end;
  with Schema.CreateTable('items') do
  begin
    Id;
    ForeignId('shop_id');
    Str('name');
    BigInt('price');
  end;
  with Schema.CreateTable('badges') do
  begin
    Id;
    Str('name');
  end;
  with Schema.CreateTable('badge_shop') do
  begin
    ForeignId('badge_id');
    ForeignId('shop_id');
  end;
  Tokens.CreateTable;
end;

function TShopFactory.Definition: TData;
begin
  Result := Pairs(['name', Fake.Company, 'email', Fake.Email]);
end;

function TItemFactory.Definition: TData;
begin
  Result := Pairs(['name', Fake.Word, 'price', Fake.Number(1, 9), 'shop_id', TShopFactory.Create]);
end;

procedure TItemFactory.Saved(Model: TModel);
begin
  Inc(SavedItems);
end;

function TBadgeFactory.Definition: TData;
begin
  Result := Pairs(['name', 'badge ' + IntToStr(Index)]);
end;

procedure TShopResource.Build;
begin
  AddColumns(['id', 'name']);
  AddRelated('goods', 'items', TItemResource);
  AddCount('items');
end;

procedure TItemResource.Build;
begin
  Add('id', TItem(Item).Id);
  AddWhen(TItem(Item).Price > 5, 'expensive', True);
  AddRelated('shop', TShopResource);
end;

class function TItemResource.More: TData;
begin
  Result := Pairs(['version', 2]);
end;

procedure TShopDocument.Build;
begin
  AddColumns(['name', 'email']);
end;

procedure TShopDocument.Relations;
begin
  AddRelation('goods', 'items', TItemDocument);
end;

function TShopDocument.SelfUrl: string;
begin
  Result := '/api/shops/' + Item.Key.AsString;
end;

procedure TItemDocument.Build;
begin
  AddColumns(['name', 'price']);
end;

procedure TItemDocument.Relations;
begin
  AddRelation('shop', TShopDocument);
end;

{ Pages }

function WhoIsIt(Request: TRequest): TResponse;
begin
  Result := PlainText(Request.User.Key.AsString + ' ' + Tokens.Current.Name);
end;

function StoreFile(Request: TRequest): TResponse;
begin
  Result := PlainText(Request.UploadedFile('file').Store('up', 'public'));
end;

function ShowShop(Request: TRequest): TResponse;
begin
  Result := TShopResource.One(TShop.FindOrFail(Request.Param('shop')));
end;

function ListItems(Request: TRequest): TResponse;
begin
  Result := TItemResource.Many(TItem.WithRelated(['shop']).OrderBy('id').Paginate(2));
end;

function ItemDocuments(Request: TRequest): TResponse;
begin
  Result := TItemDocument.Many(TItem.OrderBy('id').CursorPaginate(3));
end;

function ShopDocument(Request: TRequest): TResponse;
begin
  Result := TShopDocument.One(TShop.FindOrFail(Request.Param('shop')));
end;

procedure ApiRoutes;
begin
  Route.Get('/api/me', WhoIsIt).Middleware(['api', 'auth.token']);
  Route.Get('/api/read', WhoIsIt).Middleware(['api', 'auth.token', 'abilities:read,list']);
  Route.Get('/api/any', WhoIsIt).Middleware(['api', 'auth.token', 'ability:write,read']);
  Route.Post('/api/files', StoreFile).Middleware(['api']);
  Route.Get('/api/shops/{shop}', ShowShop).Middleware(['api']);
  Route.Get('/api/items', ListItems).Middleware(['api']);
  Route.Get('/api/doc/items', ItemDocuments).Middleware(['api']);
  Route.Get('/api/doc/shops/{shop}', ShopDocument).Middleware(['api']);
end;

function Ask(const Method, Path: string; const Header: string = ''; const Body: string = '';
  const ContentType: string = ''): TServerReply;
begin
  Result := Application.Handle(Method, Path, Body, ContentType, '', Header);
end;

function BodyOf(const Path: string; const Header: string = ''): string;
var
  Reply: TServerReply;
begin
  Reply := Ask('GET', Path, Header);
  Result := Reply.Body;
  Reply.Free;
end;

function StatusOf(const Path: string; const Header: string = ''): Integer;
var
  Reply: TServerReply;
begin
  Reply := Ask('GET', Path, Header);
  Result := Reply.Status;
  Reply.Free;
end;

{ Files }

procedure TestDisk(Disk: TDisk);

  procedure Refused(const Path: string);
  begin
    try
      Disk.Put(Path, 'x');
      Check(False, 'the path ' + Path);
    except
      on E: EStorage do Inc(Checks);
    end;
  end;

var
  What, Name, Text: string;
  I: Integer;
begin
  What := Disk.Name + ': ';
  { From the disk, and in several parts for a service }
  Name := BasePath('storage/large.bin');
  ForceDirectories(BasePath('storage'));
  SetLength(Text, 40 * 1024 * 1024 + 7);
  for I := 1 to Length(Text) do
    Text[I] := AnsiChar(I * 31 div 7 and $FF);
  WriteFileText(Name, Text);
  Name := Disk.PutFile('large', TUploadedFile.CreateFromFile('a.bin', '', Name));
  DeleteFile(BasePath('storage/large.bin'));
  CheckEquals(Length(Text), Disk.Size(Name), What + 'the size of a large file');
  Check(Disk.Get(Name) = Text, What + 'a large file');
  Disk.DeleteDirectory('large');
  Disk.Put('a/한글 file.txt', 'one'#0'two');
  Check(Disk.Exists('a/한글 file.txt') and Disk.Missing('a/none.txt'), What + 'there or not');
  CheckEquals('one'#0'two', Disk.Get('a/한글 file.txt'), What + 'the content');
  CheckEquals(7, Disk.Size('a/한글 file.txt'), What + 'the size');
  Check(Abs(SecondsBetween(Now, Disk.LastModified('a/한글 file.txt'))) < 5, What + 'the time');
  Disk.Put('a/b/c.txt', '');
  Disk.Append('a/b/c.txt', 'x');
  Disk.Append('a/b/c.txt', 'y');
  Disk.Prepend('a/b/c.txt', 'w');
  CheckEquals('wxy', Disk.Get('a/b/c.txt'), What + 'more text');
  Disk.Copy('a/b/c.txt', 'a/d.txt');
  Disk.Move('a/d.txt', 'e/d.txt');
  Check(Disk.Missing('a/d.txt') and (Disk.Get('e/d.txt') = 'wxy'), What + 'copied and moved');
  CheckEquals(1, Length(Disk.Files('a')), What + 'files of a folder');
  CheckEquals('a/b/c.txt', Disk.AllFiles('a')[0], What + 'and of those in it');
  CheckEquals('a/b', Disk.Directories('a')[0], What + 'folders');
  CheckEquals(2, Length(Disk.Directories), What + 'at the top');
  Check(Disk.Delete('e/d.txt') and Disk.Missing('e/d.txt'), What + 'deleted');
  Disk.DeleteDirectory('a');
  CheckEquals(0, Length(Disk.AllFiles), What + 'nothing is left');
  try
    Disk.Get('a/none.txt');
    Check(False, What + 'a missing file');
  except
    on E: EStorage do Inc(Checks);
  end;
  Refused('../x');
  Refused('/etc/x');
  Refused('a/../../x');
  Refused('a//x');
  Refused('a'#0'b');
  Refused('');
end;

procedure TestStorage;
var
  Scope: TScope;
  Disk: TDisk;
  Url, Path: string;
  Reply: TServerReply;
  Sent: TData;
begin
  Scope := TScope.Create;
  try
    SetEnv('DISK_EXTRA_DRIVER', 'local');
    SetEnv('DISK_EXTRA_ROOT', 'storage/extra');
    TestDisk(Storage.Disk('extra'));
    Check(DirectoryExists(BasePath('storage/extra')), 'its place');
    { With a real service, or a program that acts like one: TEST_S3=1 and the settings of
      AWS_. The bucket loses its files. }
    if GetEnvironmentVariable('TEST_S3') <> '' then
      TestDisk(Storage.Disk('s3'));

    { Addresses }
    CheckEquals('/storage/a%20b/c.jpg', Storage.Disk('public').Url('a b/c.jpg'), 'a public address');
    Disk := Storage.Disk;
    Disk.Put('secret/한글.txt', 'only for you');
    Url := Disk.TemporaryUrl('secret/한글.txt', 5);
    Url := Copy(Url, Pos('/storage-files', Url), MaxInt);
    { The server sends the file by itself. }
    Reply := Ask('GET', Url);
    CheckEquals(BasePath('storage/app/secret/한글.txt'), Reply.FileName, 'a temporary address');
    Reply.Free;
    CheckEquals(403, StatusOf(StringReplace(Url, 'secret', 'other', [])), 'and no other');
    CheckEquals(403, StatusOf(Copy(Url, 1, Pos('?', Url) - 1)), 'not without the signature');
    CheckEquals('attachment; filename="______.txt"; filename*=UTF-8''''%ED%95%9C%EA%B8%80.txt',
      Disk.Download('secret/한글.txt').Headers['Content-Disposition'], 'a name for the browser');

    { The example of the documentation of AWS }
    CheckHas('&X-Amz-Signature=aeeed9bbccd4d02ee5c0109b86d86835f995330da4c265957d157751f604d404',
      SignedS3Url('GET', 'https://examplebucket.s3.amazonaws.com/test.txt', 'us-east-1',
      'AKIAIOSFODNN7EXAMPLE', 'wJalrXUtnFEMI/K7MDENG/bPxRfiCYEXAMPLEKEY', '',
      EncodeDate(2013, 5, 24), 86400), 'a signed address of S3');

    { What is sent to a service }
    if GetEnvironmentVariable('TEST_S3') = '' then
    begin
      SetEnv('AWS_BUCKET', 'photos');
      SetEnv('AWS_DEFAULT_REGION', 'ap-northeast-2');
      SetEnv('AWS_ACCESS_KEY_ID', 'key');
      SetEnv('AWS_SECRET_ACCESS_KEY', 'secret');
      Http.Fake('*/broken*', '<Error><Code>AccessDenied</Code><Message>No.</Message></Error>', 403);
      Http.Fake('*', '');
      Storage.Disk('s3').Put('a/b c.png', 'x', True);
      Sent := Http.Recorded.At(0);
      CheckEquals('https://photos.s3.ap-northeast-2.amazonaws.com/a/b%20c.png', Sent['url'].AsString,
        'the address of a file');
      CheckHas('public-read', ToJson(Sent['headers']), 'for everybody');
      CheckHas('ap-northeast-2/s3/aws4_request', ToJson(Sent['headers']), 'signed');
      try
        Storage.Disk('s3').Get('broken');
        Check(False, 'an error of the service');
      except
        on E: EStorage do CheckHas('AccessDenied: No.', E.Message, 'its message');
      end;
      Http.StopFaking;
    end;

    { A fake disk, and an upload }
    Disk := Storage.Fake('public');
    Reply := Ask('POST', '/api/files', '', '--b'#13#10'Content-Disposition: form-data; name="file"; ' +
      'filename="x.txt"'#13#10#13#10'hello'#13#10'--b--'#13#10, 'multipart/form-data; boundary=b');
    Path := Reply.Body;
    Reply.Free;
    CheckHas('up/', Path, 'the new name');
    CheckEquals('hello', Disk.Get(Path), 'the upload is on the disk');
    Check(not FileExists(BasePath('storage/app/public/' + Path)), 'and not on the real one');
    CheckEquals(0, Length(Storage.Fake('public').AllFiles), 'a new fake is empty');
    Storage.StopFaking;
  finally
    Scope.Free;
  end;
end;

procedure TestFactories;
var
  Scope: TScope;
  Shop: TShop;
  Items: TModels<TItem>;
begin
  RegisterMigration('2026_01_01_000006_create_api_tables', TApiTables);
  RunMigrations;
  Scope := TScope.Create;
  try
    Shop := TShopFactory.Create.Make;
    Check((Shop.Name <> '') and not Shop.Exists and (TShop.Count = 0), 'not in the database');
    Shop := TShopFactory.Create.State(['name', 'Mine']).Has('items', TItemFactory.Create, 3)
      .Has('badges', TBadgeFactory.Create, 2).Save;
    CheckEquals('Mine', TShop.Find(Shop.Id).Name, 'a state');
    CheckEquals(3, Shop.Related('items').Count, 'with children');
    CheckEquals(1, TShop.Count, 'which make no other parent');
    CheckEquals('badge 1', Shop.Related('badges').At(1)['name'].AsString, 'and others in between');
    CheckEquals(3, SavedItems, 'told about each');
    TItemFactory.Create.Save;
    CheckEquals(2, TShop.Count, 'a factory as a value');
    Items := TItemFactory.Create.ForModel('shop', Shop)
      .Sequence([Pairs(['price', 1]), Pairs(['price', 2])]).SaveMany(3);
    CheckEquals('1 2 1', Format('%d %d %d', [TItem(Items.Models[0]).Price,
      TItem(Items.Models[1]).Price, TItem(Items.Models[2]).Price]), 'in turn');
    CheckEquals(6, Shop.Related('items').Count + Items.Count, 'for a model');
    CheckEquals(2, TShop.Count, 'and no more shops');
    Check(Fake.Email <> Fake.Email, 'never the same address');
    Lang.SetLocale('ko');
    Check(Fake.Name[1] >= #128, 'a Korean name');
    Lang.SetLocale('');
  finally
    Scope.Free;
  end;
end;

procedure TestTokens;
var
  Scope: TScope;
  Shop: TShop;
  Text, Old: string;
  OldClass: TModelClass;
begin
  Scope := TScope.Create;
  OldClass := Auth.UserClass;
  try
    Auth.UseModel(TShop);
    Shop := TShop.First;
    CheckEquals(401, StatusOf('/api/me'), 'without a token');
    CheckEquals(401, StatusOf('/api/me', 'Authorization: Bearer 1|x'), 'a wrong token');
    Text := Tokens.Make(Shop, 'phone', ['read']);
    Check(Pos(Copy(Text, Pos('|', Text) + 1, 10),
      ToJson(Table('personal_access_tokens').First)) = 0, 'only the hash is stored');
    CheckEquals(Shop.Key.AsString + ' phone', BodyOf('/api/me', 'Authorization: Bearer ' + Text),
      'the user of the token');
    CheckEquals(401, StatusOf('/api/me', 'Authorization: Bearer 9' + Text), 'another number');
    CheckEquals(403, StatusOf('/api/read', 'Authorization: Bearer ' + Text), 'not all abilities');
    CheckEquals(200, StatusOf('/api/any', 'Authorization: Bearer ' + Text), 'one of them');
    Old := Tokens.Make(Shop, 'all');
    CheckEquals(200, StatusOf('/api/read', 'Authorization: Bearer ' + Old), 'all abilities');
    CheckEquals(2, Length(Tokens.ListOf(Shop)), 'the list');
    Check(not Tokens.ListOf(Shop)[0].LastUsed.IsNull, 'the last time');
    Table('personal_access_tokens').Where('name', 'all')
      .Update(['expires_at', IncHour(Now, -30)]);
    CheckEquals(401, StatusOf('/api/me', 'Authorization: Bearer ' + Old), 'too late');
    Application.RunCommand('tokens:prune', []);
    CheckEquals(1, Length(Tokens.ListOf(Shop)), 'the old one is deleted');
    Check(not Tokens.Revoke(TShop.OrderByDesc('id').First, Tokens.ListOf(Shop)[0].Id),
      'nobody can revoke those of others');
    CheckEquals(1, Tokens.RevokeAll(Shop), 'revoked');
    CheckEquals(401, StatusOf('/api/me', 'Authorization: Bearer ' + Text), 'and worth nothing');
  finally
    Auth.UseModel(OldClass);
    Scope.Free;
  end;
end;

procedure TestResources;
var
  Scope: TScope;
  Shop: TShop;
  Data: TData;
  Path: string;
  Reply: TServerReply;
begin
  Scope := TScope.Create;
  try
    TItem.Query.Delete;
    Shop := TShopFactory.Create.State(['name', 'A']).Save;
    TItemFactory.Create.ForModel('shop', Shop).State(['name', 'x'])
      .Sequence([Pairs(['price', 9]), Pairs(['price', 2])]).SaveMany(5);
    Path := '/api/shops/' + Shop.Key.AsString;
    CheckEquals('{"data":{"id":' + Shop.Key.AsString + ',"name":"A"}}', BodyOf(Path),
      'what was not loaded is not there');
    CheckEquals(404, StatusOf('/api/shops/99999'), 'no such shop');
    CheckEquals(201, TShopResource.One(TShopFactory.Create.Save).Status, 'a new one');
    CheckHas('"items_count":5', TShopResource.Many(TShop.Query.WithCount(['items'])
      .Where('name', 'A').Get).Content, 'a count');
    Data := ParseJson(BodyOf('/api/items?page=2&x=1'));
    CheckEquals(2, Data['data'].Count, 'a page');
    CheckEquals('A', Data.Get('data.0.shop.name').AsString, 'a relation');
    CheckEquals(2, Data['version'].AsInteger, 'more beside it');
    CheckEquals('2 3 5 3 4', Format('%d %d %d %d %d', [Data.Get('meta.current_page').AsInteger,
      Data.Get('meta.last_page').AsInteger, Data.Get('meta.total').AsInteger,
      Data.Get('meta.from').AsInteger, Data.Get('meta.to').AsInteger]), 'the numbers');
    CheckHas('page=3', Data.Get('links.next').AsString, 'the next page');

    { JSON:API }
    Reply := Ask('GET', '/api/doc/items?include=shop,shop.goods&fields[items]=name');
    CheckEquals('application/vnd.api+json', Reply.Headers['Content-Type'], 'its type');
    Data := ParseJson(Reply.Body);
    Reply.Free;
    CheckEquals(3, Data['data'].Count, 'the documents');
    CheckEquals('items', Data.Get('data.0.type').AsString, 'the type');
    CheckEquals('{"name":"x"}', ToJson(Data.Get('data.0.attributes')), 'only one field');
    CheckEquals(Shop.Key.AsString, Data.Get('data.0.relationships.shop.data.id').AsString, 'who');
    { The shop and the two items that are not on this page }
    CheckEquals(3, Data['included'].Count, 'each one once');
    CheckEquals('/api/shops/' + Shop.Key.AsString, Data.Get('included.0.links.self').AsString,
      'an address');
    Path := Data.Get('links.next').AsString;
    CheckHas('cursor=', Path, 'the next ones');
    Data := ParseJson(BodyOf(Copy(Path, Pos('/api', Path), MaxInt)));
    CheckEquals(2, Data['data'].Count, 'the rest');
    Check(Data.Get('links.next').IsNull, 'nothing behind it');
    Path := Data.Get('links.prev').AsString;
    Data := ParseJson(BodyOf(Copy(Path, Pos('/api', Path), MaxInt)));
    CheckEquals(3, Data['data'].Count, 'and back');
    Check(Data.Get('links.prev').IsNull, 'to the first ones');
    Check(not ParseJson(BodyOf('/api/doc/shops/' + Shop.Key.AsString))['data'].Has('relationships'),
      'nothing that nobody wants');
    CheckEquals(400, StatusOf('/api/doc/items?include=secrets'), 'what is not allowed');
  finally
    Scope.Free;
  end;
end;

initialization
  RegisterRoutes(ApiRoutes);
end.
