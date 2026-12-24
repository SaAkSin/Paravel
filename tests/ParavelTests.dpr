{ Tests of Paravel. See tests/run.sh. }
program ParavelTests;

uses
  {$ifdef UNIX}cthreads,{$endif} SysUtils, Classes, Paravel.Support, Paravel.Database,
  Paravel.Model, Paravel.View, Paravel.Server, Paravel.Http, Paravel.Routing, Paravel.Application;

var
  Failures, Checks: Integer;
  CurrentTest: string;
  WorkDir: string;

procedure Check(Condition: Boolean; const What: string);
begin
  Inc(Checks);
  if Condition then Exit;
  Inc(Failures);
  WriteLn('FAILED ', CurrentTest, ': ', What);
end;

procedure CheckEquals(const Expected, Actual, What: string); overload;
begin
  Check(Expected = Actual, Format('%s: expected "%s", got "%s"', [What, Expected, Actual]));
end;

procedure CheckEquals(Expected, Actual: Integer; const What: string); overload;
begin
  CheckEquals(IntToStr(Expected), IntToStr(Actual), What);
end;

procedure CheckHas(const Part, Text, What: string);
begin
  Check(Pos(Part, Text) > 0, Format('%s: "%s" is not in "%s"', [What, Part, Text]));
end;

procedure SaveText(const FileName, Text: string);
var
  Stream: TFileStream;
begin
  ForceDirectories(ExtractFilePath(FileName));
  Stream := TFileStream.Create(FileName, fmCreate);
  try
    if Text <> '' then
      Stream.WriteBuffer(Text[1], Length(Text));
  finally
    Stream.Free;
  end;
end;

{ Models }

type
  TUser = class;
  TPost = class;

  TUser = class(TModel<TUser>)
  private
    FId: Int64;
    FName: string;
  protected
    class procedure Define(Model: TModelInfo); override;
  published
    property Id: Int64 read FId write FId;
    property Name: string read FName write FName;
  end;

  TPost = class(TModel<TPost>)
  private
    FId, FUserId: Int64;
    FTitle: string;
    FVotes: Integer;
    FCreatedAt, FUpdatedAt, FDeletedAt: TDateTime;
  protected
    class procedure Define(Model: TModelInfo); override;
  published
    property Id: Int64 read FId write FId;
    property UserId: Int64 read FUserId write FUserId;
    property Title: string read FTitle write FTitle;
    property Votes: Integer read FVotes write FVotes;
    property CreatedAt: TDateTime read FCreatedAt write FCreatedAt;
    property UpdatedAt: TDateTime read FUpdatedAt write FUpdatedAt;
    property DeletedAt: TDateTime read FDeletedAt write FDeletedAt;
  end;

  TCreateTables = class(TMigration)
  public
    procedure Up; override;
    procedure Down; override;
  end;

  TChangeTables = class(TMigration)
  public
    procedure Up; override;
    procedure Down; override;
  end;

class procedure TUser.Define(Model: TModelInfo);
begin
  Model.Fillable(['name']);
  Model.HasMany('posts', TPost);
end;

class procedure TPost.Define(Model: TModelInfo);
begin
  Model.Fillable(['title', 'votes', 'user_id']);
  Model.Nullable(['user_id']);
  Model.BelongsTo('user', TUser);
  Model.SoftDeletes;
end;

procedure TCreateTables.Up;
begin
  with Schema.CreateTable('users') do
  begin
    Id;
    Str('name').Unique;
  end;
  with Schema.CreateTable('posts') do
  begin
    Id;
    ForeignId('user_id').Nullable.Constrained.CascadeOnDelete;
    Str('title');
    Int('votes').Default(0);
    Timestamps;
    SoftDeletes;
  end;
end;

procedure TCreateTables.Down;
begin
  Schema.DropIfExists('posts');
  Schema.DropIfExists('users');
end;

procedure TChangeTables.Up;
begin
  with Schema.Table('users') do
    Str('name', 40).Nullable.Default('a, (b)').Change;
  with Schema.Table('posts') do
  begin
    DropForeign('user_id');
    BigInt('votes').Default(7).Change;
    Index(['title', 'votes']);
    RenameColumn('title', 'headline');
  end;
  with Schema.Table('posts') do
  begin
    DropIndex(['headline', 'votes']);
    RenameColumn('headline', 'title');
  end;
end;

procedure TChangeTables.Down;
begin
  with Schema.Table('users') do
    Str('name').Change;
  with Schema.Table('posts') do
  begin
    ForeignId('user_id').Nullable.Constrained.CascadeOnDelete.Change;
    Int('votes').Default(0).Change;
  end;
end;

procedure TestDatabase;
var
  Scope: TScope;
  User: TUser;
  Post: TPost;
  I: Integer;
  Text: string;
  Transaction: ITransaction;
begin
  Scope := TScope.Create;
  try
    CheckEquals(1, RunMigrations, 'migrations');
    CheckEquals(0, RunMigrations, 'they run once');
    User := TUser.CreateFrom(['name', 'Kim''s \ 글?']);
    CheckEquals('Kim''s \ 글?', TUser.Find(User.Id).Name, 'a text as it was');
    for I := 1 to 5 do
      TPost.CreateFrom(['title', 'Post ' + IntToStr(I), 'votes', I * 10, 'user_id', User.Id]);
    CheckEquals(3, TPost.Where('votes', '>', 20).Count, 'where');
    CheckEquals('Post 5', TPost.OrderByDesc('votes').First.Title, 'order');
    CheckEquals(2, TPost.Query.WhereGroup.Where('votes', 10).OrWhere('votes', 20).EndGroup.Count,
      'a group of conditions');
    CheckEquals('150', TPost.Query.Sum('votes').AsString, 'sum');
    CheckEquals(5, TPost.WhereHas('user', 'name', 'like', 'Kim%').Count, 'by a relation');
    Text := ToJson(TUser.WithRelated(['posts']).First);
    CheckHas('"posts":[{', Text, 'related rows');
    { A value never becomes a part of the statement. }
    CheckEquals(0, TPost.Where('title', ''' or 1=1 --').Count, 'injection');
    Post := TPost.Where('title', 'Post 1').FirstOrFail;
    Post.Delete;
    CheckEquals(4, TPost.Count, 'deleted');
    CheckEquals(5, TPost.WithTrashed.Count, 'but still there');
    Post.Restore;
    Transaction := DB.Transaction;
    TPost.Query.Delete;
    Transaction.Rollback;
    CheckEquals(5, TPost.Count, 'after the rollback');
    CheckHas('"total":5', ToJson(TPost.Paginate(2)), 'pages');
    try
      TPost.FindOrFail(99);
      Check(False, 'a missing row');
    except
      on E: EParavel do Inc(Checks);
    end;
    TUser.Find(User.Id).Delete;
    CheckEquals(0, TPost.WithTrashed.Count, 'the foreign key deletes them');
    CheckEquals(1, RollbackMigrations, 'rollback');
    Check(not Schema.HasTable('posts'), 'without the tables');
    RunMigrations;
  finally
    Scope.Free;
  end;
end;

{ Columns that change keep the rows, also those of other tables. }
procedure TestChanges;
var
  Scope: TScope;
  User: TUser;

  function SqlOf(const Table: string): string;
  begin
    Result := DB.Select('select sql from sqlite_master where name = ?', [Table])[0]['sql'].AsString;
  end;

begin
  Scope := TScope.Create;
  try
    User := TUser.CreateFrom(['name', 'Kim']);
    TPost.CreateFrom(['title', 'One', 'user_id', User.Id]);
    RegisterMigration('2026_01_02_000000_change_tables', TChangeTables);
    CheckEquals(1, RunMigrations, 'one more migration');
    CheckEquals(1, TPost.Count, 'the row of the other table');
    CheckHas('`name` varchar(40) null default ''a, (b)''', SqlOf('users'), 'the new column');
    Check(Pos('references', SqlOf('posts')) = 0, 'no foreign key');
    CheckHas('`votes` bigint not null default 7, `created_at`', SqlOf('posts'), 'at its place');
    CheckEquals(1, DB.Select('pragma foreign_keys')[0]['foreign_keys'].AsInteger, 'keys are on again');
    CheckEquals('users_name_unique', DB.Select('select name from sqlite_master where type = ''index'' ' +
      'and tbl_name = ''users''')[0]['name'].AsString, 'the index of the table');
    CheckEquals(1, RollbackMigrations, 'back');
    CheckHas('references `users` (`id`) on delete cascade', SqlOf('posts'), 'the foreign key again');
    TUser.Find(User.Id).Delete;
    CheckEquals(0, TPost.WithTrashed.Count, 'which works');
    try
      with Schema.Table('users') do
        Int('name').Change;
      Schema.Flush;
      Check(False, 'a change outside of a migration');
    except
      on E: EDatabase do Inc(Checks);
    end;
  finally
    Scope.Free;
  end;
end;

{ Views }

procedure TestViews;
var
  Scope: TScope;
  Data, List: TData;

  procedure Fails(const Text, Part: string);
  begin
    try
      RenderText(Text, Data);
      Check(False, 'no error in ' + Text);
    except
      on E: EParavel do
        CheckHas(Part, E.Message, 'the error in ' + Text);
    end;
  end;

begin
  Scope := TScope.Create;
  try
    List := TData.List;
    List.Add('a');
    List.Add('<b>');
    Data := TData.Map;
    Data['items'] := List;
    Data['n'] := 3;
    Data['none'] := TData.Null;
    CheckEquals('&lt;b&gt; <b>', RenderText('{{ $items[1] }} {!! $items[1] !!}', Data), 'escaping');
    CheckEquals('7 yes', RenderText('{{ $n * 2 + 1 }} {{ $n > 2 && !$none ? ''yes'' : ''no'' }}', Data),
      'expressions');
    CheckEquals('x', RenderText('{{ $missing ?? ''x'' }}', Data), 'a default');
    CheckEquals('0a 1&lt;b&gt; ', RenderText('@foreach ($items as $i => $item){{ $i }}{{ $item }} @endforeach',
      Data), 'foreach');
    CheckEquals('none', RenderText('@forelse ([] as $x) a @empty none @endforelse', Data).Trim, 'forelse');
    CheckEquals('three', RenderText('@if ($n == 2) two @elseif ($n == 3) three @else more @endif',
      Data).Trim, 'if');
    CheckEquals('A{{ $n }}', RenderText('{{-- gone --}}A@{{ $n }}', Data), 'comments and verbatim');
    SaveText(BasePath('resources/views/layouts/app.blade.html'),
      '<title>@yield(''title'', ''Paravel'')</title>@yield(''content'')');
    SaveText(BasePath('resources/views/home.blade.html'),
      '@extends(''layouts.app'')'#10'@section(''content'')'#10'<p>{{ $n }}</p>'#10'@endsection'#10);
    CheckHas('<title>Paravel</title>', RenderView('home', Data), 'the layout');
    CheckHas('<p>3</p>', RenderView('home', Data), 'its section');
    Fails('@if ($n) a', 'endif');
    Fails('{{ $nope }}', 'nope');
    Fails('{{ $n + }}', 'not complete');
    Fails('@include(''../../secret'')', 'no view');
  finally
    Scope.Free;
  end;
end;

{ Requests }

function ShowPost(Request: TRequest): TResponse;
begin
  Result := PlainText('post ' + Request.Param('post'));
end;

function StorePost(Request: TRequest): TResponse;
var
  Data: TData;
begin
  Request.Validate(['title', 'required|max:5']);
  Data := TData.Map;
  Data['title'] := Request.Input('title');
  Result := Json(Data, 201);
end;

function Guard(Request: TRequest; const Next: TNext): TResponse;
begin
  if Request.Header('X-Key') <> 'k' then
    Exit(PlainText('no', 403));
  Result := Next.Call(Request);
end;

procedure Routes;
begin
  Route.View('/', 'home').Name('home');
  Route.Get('/posts/{post}', ShowPost).Name('posts.show').WhereNumber('post');
  Route.Post('/form', StorePost);
  Route.Group.Prefix('api').Middleware(['api']);
  Route.Post('/posts', StorePost);
  Route.Get('/secret/{post}', ShowPost).Middleware(['guard']);
  Route.EndGroup;
end;

procedure TestRequests;
var
  Scope: TScope;

  function Status(const Method, Target: string; const Body: string = '';
    const Kind: string = 'application/x-www-form-urlencoded'): Integer;
  var
    Reply: TServerReply;
  begin
    Reply := Paravel.Application.Application.Handle(Method, Target, Body, Kind);
    try
      Result := Reply.Status;
    finally
      Reply.Free;
    end;
  end;

  function Answer(const Method, Target: string; const Body: string = '';
    const Kind: string = 'application/x-www-form-urlencoded'): string;
  var
    Reply: TServerReply;
  begin
    Reply := Paravel.Application.Application.Handle(Method, Target, Body, Kind);
    try
      Result := Reply.Body;
    finally
      Reply.Free;
    end;
  end;

begin
  RegisterMiddleware('guard', Guard);
  RegisterRoutes(Routes);
  CheckEquals('post 5', Answer('GET', '/posts/5'), 'a parameter');
  CheckEquals(404, Status('GET', '/posts/x'), 'that has to be a number');
  CheckEquals(404, Status('GET', '/nowhere'), 'nowhere');
  CheckEquals(405, Status('DELETE', '/posts/5'), 'another method');
  CheckEquals(419, Status('POST', '/form', 'title=a'), 'a form without its token');
  CheckEquals('{"title":"글"}', Answer('POST', '/api/posts', '{"title":"글"}', 'application/json'),
    'JSON');
  CheckEquals(201, Status('POST', '/api/posts', 'title=abc'), 'the status');
  CheckEquals(422, Status('POST', '/api/posts', 'title=abcdef'), 'too long');
  CheckHas('"title":[', Answer('POST', '/api/posts', ''), 'the errors');
  CheckEquals(403, Status('GET', '/api/secret/1'), 'middleware');
  Scope := TScope.Create;
  try
    CheckEquals('/posts/7', RouteUrl('posts.show', [7]).Replace('http://localhost', ''),
      'the address of a route');
  finally
    Scope.Free;
  end;
end;

procedure Run(const Name: string; Test: TProcedure);
begin
  CurrentTest := Name;
  try
    Test;
  except
    on E: Exception do
      Check(False, E.ClassName + ': ' + E.Message);
  end;
end;

begin
  WorkDir := IncludeTrailingPathDelimiter(ExpandFileName(ParamStr(1)));
  ForceDirectories(WorkDir + 'site');
  SetBasePath(WorkDir + 'site');
  SetEnv('APP_ENV', 'testing');
  SetEnv('DB_DATABASE', WorkDir + 'site/test.sqlite');
  RegisterMigration('2026_01_01_000000_create_tables', TCreateTables);
  Run('database', TestDatabase);
  Run('changes', TestChanges);
  Run('views', TestViews);
  Run('requests', TestRequests);
  WriteLn(Checks, ' checks, ', Failures, ' failed');
  if Failures > 0 then
    Halt(1);
end.
