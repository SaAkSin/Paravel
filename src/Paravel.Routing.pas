(* Which part of the program answers which address:

    Route.Get('/posts', TPostController.Index).Name('posts.index');
    Route.Get('/posts/{post}', TPostController.Show).Name('posts.show');

  Names in braces are parameters. Request.Param returns them. *)
unit Paravel.Routing;

{$mode delphi}{$H+}

interface

uses
  SysUtils, Classes, Paravel.Support, Paravel.Http, Paravel.Model;

type
  { A function, or a class function that is static }
  TRouteHandler = function(Request: TRequest): TResponse;

  TRoute = class;

  { What follows a middleware }
  TNext = record
  private
    FRoute: TRoute;
    FIndex: Integer;
  public
    { What stands after the colon: 'role:admin,editor' }
    Args: TStringArray;
    function Call(Request: TRequest): TResponse;
  end;

  { Runs before a handler, and may answer in its place:
      if not Request.Session.Has('user') then
        Exit(Redirect('/login'));
      Result := Next.Call(Request); }
  TMiddleware = function(Request: TRequest; const Next: TNext): TResponse;

  TSegmentKind = (skText, skParam, skOptional, skRest);
  TSegment = record
    Kind: TSegmentKind;
    Text: string;
    { post:slug in braces finds the post by its slug. }
    Column: string;
  end;

  TModelBinding = record
    Param, Column: string;
    ModelClass: TModelClass;
  end;
  TModelBindings = array of TModelBinding;

  TRoute = class
  private
    FMethods: TStringArray;
    FPath, FName, FNamePrefix, FView, FTarget: string;
    FStatus: Integer;
    FSegments: array of TSegment;
    FMiddleware: TStringArray;
    { Names and expressions in turn }
    FWheres: TStringArray;
    FBindings: TModelBindings;
    FScoped, FRawBody: Boolean;
    FHandler: TRouteHandler;
    FViewData: TDataArray;
    procedure ReadPath;
    function Allows(const Param, Value: string): Boolean;
    function Match(const Parts: TStringArray; out Params: TData): Boolean;
    function Run(Request: TRequest): TResponse;
    function FindBinding(const Param: string; out Binding: TModelBinding): Boolean;
    function HasBinding(const Param: string): Boolean;
  public
    { For RouteUrl, and for route() in views }
    function Name(const Value: string): TRoute;
    function Middleware(const Names: array of string): TRoute;
    { Takes away one that the group has added }
    function WithoutMiddleware(const Names: array of string): TRoute;
    { The parameter has to match this expression as a whole. }
    function Where(const Param, Expression: string): TRoute;
    function WhereNumber(const Param: string): TRoute;
    function WhereIn(const Param: string; const Values: array of string): TRoute;
    (* Request.Model(Param) is the model with the key from the address. The page is 404 when
      there is none:
        Route.Get('/posts/{post}', TPostController.Show).Bind('post', TPost); *)
    function Bind(const Param: string; ModelClass: TModelClass; const Column: string = ''): TRoute;
    { Each model has to belong to the one before it: in /users/1/posts/5, the post is
      looked for in the relation posts of the user. }
    function ScopeBindings: TRoute;
    { The handler reads Request.Body, and says itself what is wrong with JSON that is not valid. }
    function RawBody: TRoute;
    function HasMiddleware(const Name: string): Boolean;
    property Methods: TStringArray read FMethods;
    property Path: string read FPath;
    property RouteName: string read FName;
    property MiddlewareNames: TStringArray read FMiddleware;
  end;

  { The routes between Route.Group and Route.EndGroup share these. }
  TRouteGroup = class
  private
    FPrefix, FName: string;
    FMiddleware: TStringArray;
  public
    function Prefix(const Value: string): TRouteGroup;
    function Name(const Value: string): TRouteGroup;
    function Middleware(const Names: array of string): TRouteGroup;
  end;

  { The seven usual routes of a resource, one by one:
      Route.Resource('posts').Index(TPostController.Index).Show(TPostController.Show); }
  TResourceRoutes = class
  private
    FPath, FName, FParam: string;
    function Add(const Method, Path, Action: string; Handler: TRouteHandler): TResourceRoutes;
  public
    { GET /posts }
    function Index(Handler: TRouteHandler): TResourceRoutes;
    { GET /posts/create }
    function CreateForm(Handler: TRouteHandler): TResourceRoutes;
    { POST /posts }
    function Store(Handler: TRouteHandler): TResourceRoutes;
    { GET /posts/5. The parameter is called post. }
    function Show(Handler: TRouteHandler): TResourceRoutes;
    { GET /posts/5/edit }
    function Edit(Handler: TRouteHandler): TResourceRoutes;
    { PUT and PATCH /posts/5 }
    function Update(Handler: TRouteHandler): TResourceRoutes;
    { DELETE /posts/5 }
    function Delete(Handler: TRouteHandler): TResourceRoutes;
  end;

  Route = class
  public
    class function Get(const Path: string; Handler: TRouteHandler): TRoute; static;
    class function Post(const Path: string; Handler: TRouteHandler): TRoute; static;
    class function Put(const Path: string; Handler: TRouteHandler): TRoute; static;
    class function Patch(const Path: string; Handler: TRouteHandler): TRoute; static;
    class function Delete(const Path: string; Handler: TRouteHandler): TRoute; static;
    class function Any(const Path: string; Handler: TRouteHandler): TRoute; static;
    class function Match(const Methods: array of string; const Path: string;
      Handler: TRouteHandler): TRoute; static;
    { A view without a controller }
    class function View(const Path, ViewName: string): TRoute; overload; static;
    class function View(const Path, ViewName: string; const Data: array of TData): TRoute;
      overload; static;
    class function Redirect(const Path, Target: string; Status: Integer = 302): TRoute; static;
    class function Resource(const Name: string): TResourceRoutes; static;
    { Answers when no route does }
    class function Fallback(Handler: TRouteHandler): TRoute; static;
    class function Group: TRouteGroup; static;
    class procedure EndGroup; static;
    { Bind for all routes with this parameter }
    class procedure Model(const Param: string; ModelClass: TModelClass;
      const Column: string = ''); static;
    { Addresses that need no CSRF token, because another server calls them: 'stripe/*' }
    class procedure ExceptCsrf(const Patterns: array of string); static;
    { For all requests }
    class procedure Global(const Middleware: array of string); static;
  end;

{ Calls the middleware and the handler. Raises EHttp with 404 or 405 }
function Dispatch(Request: TRequest): TResponse;
{ Asks the middleware of the page at Path whether this request may pass, though it
  has another address. Returns nil when it may, or else the answer. throttle is
  left out, because it would count twice. }
function AskMiddleware(Request: TRequest; const Path: string): TResponse;
function RouteCount: Integer;
function RouteAt(Index: Integer): TRoute;
{ Raises EParavel when a route names a middleware that does not exist }
procedure CheckRoutes;
procedure ClearRoutes;

{ The program names its middleware before the server starts. There are:
    api             no session and no CSRF token, and errors as JSON
    throttle:60,1   60 requests in one minute from one address
    throttle:api    the limit that RateLimiter.Define has named api
    signed          only addresses from SignedUrl
  Paravel.Auth has those for people who log in. }
procedure RegisterMiddleware(const Name: string; Middleware: TMiddleware);

{ The address of a route with a name. The parameters are in the order of the path.
  A map with their names is possible as well. What is left goes behind the
  question mark. }
function RouteUrl(const Name: string; const Params: array of TData): string; overload;
function RouteUrl(const Name: string): string; overload;
{ Whether there is a route with this name }
function HasRoute(const Name: string): Boolean;
{ An address that nobody can change, for links in mails. After Minutes it is no longer good,
  and with zero always. The middleware signed checks it. It needs APP_KEY. }
function SignedUrl(const Name: string; const Params: array of TData; Minutes: Integer = 0): string;
{ Whether this request has such an address }
function HasValidSignature(Request: TRequest): Boolean;
function RedirectRoute(const Name: string; const Params: array of TData): TResponse; overload;
function RedirectRoute(const Name: string): TResponse; overload;

implementation

uses
  StrUtils, DateUtils, Math, RegExpr, Paravel.View, Paravel.Crypto,
  Paravel.RateLimiter;

type
  TNamedMiddleware = record
    Name: string;
    Middleware: TMiddleware;
  end;

var
  Routes: TList;
  Groups, Resources: TList;
  FallbackRoute: TRoute;
  GlobalMiddleware: TStringArray;
  Known: array of TNamedMiddleware;
  SharedBindings: TModelBindings;
  CsrfExceptions: TStringArray;

procedure AddTo(var List: TStringArray; const Names: array of string);
var
  I: Integer;
begin
  for I := 0 to High(Names) do
  begin
    SetLength(List, Length(List) + 1);
    List[High(List)] := Names[I];
  end;
end;

{ 'throttle:60,1' -> 'throttle' }
function PlainName(const Name: string): string;
begin
  Result := Name;
  if Pos(':', Name) > 0 then
    Result := Copy(Name, 1, Pos(':', Name) - 1);
end;

{ '/a/b/' -> 'a', 'b' }
function PathParts(const Path: string): TStringArray;
var
  Text: string;
begin
  Text := Path;
  while StartsWith('/', Text) do
    Delete(Text, 1, 1);
  while EndsWith('/', Text) do
    SetLength(Text, Length(Text) - 1);
  Result := nil;
  if Text <> '' then
    Result := SplitText(Text, '/');
end;

function JoinPath(const First, Second: string): string;
var
  A, B: TStringArray;
  I: Integer;
begin
  A := PathParts(First);
  B := PathParts(Second);
  Result := '';
  for I := 0 to High(A) do
    Result := Result + '/' + A[I];
  for I := 0 to High(B) do
    Result := Result + '/' + B[I];
  if Result = '' then
    Result := '/';
end;

{ TNext }

function TNext.Call(Request: TRequest): TResponse;
var
  Name: string;
  Next: TNext;
  I, Total: Integer;
begin
  Total := Length(GlobalMiddleware) + Length(FRoute.FMiddleware);
  while FIndex < Total do
  begin
    if FIndex < Length(GlobalMiddleware) then
      Name := GlobalMiddleware[FIndex]
    else
      Name := FRoute.FMiddleware[FIndex - Length(GlobalMiddleware)];
    Inc(FIndex);
    for I := 0 to High(Known) do
      if Known[I].Name = PlainName(Name) then
      begin
        Next.FRoute := FRoute;
        Next.FIndex := FIndex;
        Next.Args := nil;
        if Pos(':', Name) > 0 then
          Next.Args := SplitText(Copy(Name, Pos(':', Name) + 1, MaxInt), ',');
        Exit(Known[I].Middleware(Request, Next));
      end;
    if (PlainName(Name) <> 'api') and (PlainName(Name) <> 'web') then
      raise EParavel.CreateFmt('There is no middleware "%s". RegisterMiddleware can add it.', [Name]);
  end;
  Result := FRoute.Run(Request);
end;

{ TRoute }

procedure TRoute.ReadPath;
var
  Parts: TStringArray;
  I: Integer;
  Text: string;
begin
  Parts := PathParts(FPath);
  SetLength(FSegments, Length(Parts));
  for I := 0 to High(Parts) do
  begin
    Text := Parts[I];
    FSegments[I].Kind := skText;
    if (Text[1] = '{') and (Text[Length(Text)] = '}') then
    begin
      Text := Copy(Text, 2, Length(Text) - 2);
      FSegments[I].Kind := skParam;
      if EndsWith('?', Text) then
      begin
        FSegments[I].Kind := skOptional;
        SetLength(Text, Length(Text) - 1);
      end
      else if EndsWith('...', Text) then
      begin
        FSegments[I].Kind := skRest;
        SetLength(Text, Length(Text) - 3);
      end;
      if Pos(':', Text) > 1 then
      begin
        FSegments[I].Column := Copy(Text, Pos(':', Text) + 1, MaxInt);
        Text := Copy(Text, 1, Pos(':', Text) - 1);
      end;
    end;
    if (Text = '') or (Pos('{', Text) > 0) or (Pos('}', Text) > 0) then
      raise EParavel.CreateFmt('The route %s: a parameter has to fill all between two slashes.',
        [FPath]);
    if (I > 0) and (FSegments[I - 1].Kind = skRest) or
      (I > 0) and (FSegments[I - 1].Kind = skOptional) and (FSegments[I].Kind <> skOptional) then
      raise EParavel.CreateFmt('The route %s: nothing can follow a parameter that may be missing.',
        [FPath]);
    FSegments[I].Text := Text;
  end;
end;

function TRoute.Allows(const Param, Value: string): Boolean;
var
  Regex: TRegExpr;
  I: Integer;
begin
  Result := True;
  I := 0;
  while I < High(FWheres) do
  begin
    if FWheres[I] = Param then
    begin
      { One for each request, because they remember where they are. }
      Regex := TRegExpr.Create;
      try
        Regex.Expression := '^(?:' + FWheres[I + 1] + ')$';
        Result := Result and Regex.Exec(Value) and (Pos(#10, Value) = 0);
      finally
        Regex.Free;
      end;
    end;
    Inc(I, 2);
  end;
end;

function TRoute.Match(const Parts: TStringArray; out Params: TData): Boolean;
var
  I, J: Integer;
  Value: string;
begin
  Params := TData.Map;
  Result := False;
  if (Length(Parts) > Length(FSegments)) and
    ((Length(FSegments) = 0) or (FSegments[High(FSegments)].Kind <> skRest)) then Exit;
  for I := 0 to High(FSegments) do
  begin
    if I > High(Parts) then
      if FSegments[I].Kind = skOptional then
        Continue
      else
        Exit;
    if FSegments[I].Kind = skText then
    begin
      if UrlDecode(Parts[I]) <> FSegments[I].Text then Exit;
      Continue;
    end;
    Value := UrlDecode(Parts[I]);
    if FSegments[I].Kind = skRest then
      for J := I + 1 to High(Parts) do
        Value := Value + '/' + UrlDecode(Parts[J]);
    if (Value = '') or not Allows(FSegments[I].Text, Value) then Exit;
    Params[FSegments[I].Text] := Value;
  end;
  Result := True;
end;

function TRoute.Run(Request: TRequest): TResponse;
var
  I: Integer;
begin
  { A model that does not exist ends the request before the handler. }
  for I := 0 to High(FSegments) do
    if (FSegments[I].Kind <> skText) and (Request.Param(FSegments[I].Text) <> '') and
      HasBinding(FSegments[I].Text) then
      Request.Model(FSegments[I].Text);
  if FView <> '' then
    Result := Paravel.Http.View(FView, FViewData)
  else if FTarget <> '' then
    Result := Paravel.Http.Redirect(FTarget, FStatus)
  else
    Result := FHandler(Request);
  if Result = nil then
    raise EParavel.CreateFmt('The handler of %s returned nothing.', [FPath]);
end;

function TRoute.Name(const Value: string): TRoute;
var
  I: Integer;
begin
  FName := FNamePrefix + Value;
  for I := 0 to Routes.Count - 1 do
    if (Routes[I] <> Self) and (TRoute(Routes[I]).FName = FName) then
      raise EParavel.CreateFmt('Two routes have the name "%s".', [FName]);
  Result := Self;
end;

function TRoute.Middleware(const Names: array of string): TRoute;
begin
  AddTo(FMiddleware, Names);
  Result := Self;
end;

function TRoute.WithoutMiddleware(const Names: array of string): TRoute;
var
  Old: TStringArray;
  I, J: Integer;
  Keep: Boolean;
begin
  Old := FMiddleware;
  FMiddleware := nil;
  for I := 0 to High(Old) do
  begin
    Keep := True;
    for J := 0 to High(Names) do
      if PlainName(Old[I]) = PlainName(Names[J]) then
        Keep := False;
    if Keep then
      AddTo(FMiddleware, [Old[I]]);
  end;
  Result := Self;
end;

function TRoute.Where(const Param, Expression: string): TRoute;
var
  I: Integer;
  Found: Boolean;
begin
  Found := False;
  for I := 0 to High(FSegments) do
    if (FSegments[I].Kind <> skText) and (FSegments[I].Text = Param) then
      Found := True;
  if not Found then
    raise EParavel.CreateFmt('The route %s has no parameter "%s".', [FPath, Param]);
  AddTo(FWheres, [Param, Expression]);
  Result := Self;
end;

function TRoute.WhereNumber(const Param: string): TRoute;
begin
  Result := Where(Param, '[0-9]+');
end;

function TRoute.WhereIn(const Param: string; const Values: array of string): TRoute;
var
  Text: string;
  I: Integer;
begin
  Text := '';
  for I := 0 to High(Values) do
  begin
    if I > 0 then
      Text := Text + '|';
    Text := Text + QuoteRegExprMetaChars(Values[I]);
  end;
  Result := Where(Param, Text);
end;

procedure AddBinding(var List: TModelBindings; const Param: string; ModelClass: TModelClass;
  const Column: string);
begin
  SetLength(List, Length(List) + 1);
  List[High(List)].Param := Param;
  List[High(List)].ModelClass := ModelClass;
  List[High(List)].Column := Column;
end;

function TRoute.Bind(const Param: string; ModelClass: TModelClass; const Column: string): TRoute;
var
  I: Integer;
  Found: Boolean;
begin
  Found := False;
  for I := 0 to High(FSegments) do
    Found := Found or (FSegments[I].Kind <> skText) and (FSegments[I].Text = Param);
  if not Found then
    raise EParavel.CreateFmt('The route %s has no parameter "%s".', [FPath, Param]);
  AddBinding(FBindings, Param, ModelClass, Column);
  Result := Self;
end;

function TRoute.ScopeBindings: TRoute;
begin
  FScoped := True;
  Result := Self;
end;

function TRoute.FindBinding(const Param: string; out Binding: TModelBinding): Boolean;
var
  I: Integer;
begin
  Result := False;
  for I := 0 to High(SharedBindings) do
    if SharedBindings[I].Param = Param then
    begin
      Binding := SharedBindings[I];
      Result := True;
    end;
  for I := 0 to High(FBindings) do
    if FBindings[I].Param = Param then
    begin
      Binding := FBindings[I];
      Result := True;
    end;
  if not Result then Exit;
  for I := 0 to High(FSegments) do
    if (FSegments[I].Text = Param) and (FSegments[I].Column <> '') then
      Binding.Column := FSegments[I].Column;
  if Binding.Column = '' then
    Binding.Column := Binding.ModelClass.Info.KeyName;
end;

function TRoute.HasBinding(const Param: string): Boolean;
var
  Binding: TModelBinding;
begin
  Result := FindBinding(Param, Binding);
end;

{ For Request.Model }
function ModelOfRoute(Request: TRequest; const Name: string): TModel;
var
  Owner: TRoute;
  Binding: TModelBinding;
  Core: TQueryCore;
  Before: string;
  I: Integer;
begin
  Result := nil;
  Owner := TRoute(Request.Route);
  if (Owner = nil) or not Owner.FindBinding(Name, Binding) then Exit;
  Before := '';
  for I := 0 to High(Owner.FSegments) do
  begin
    if Owner.FSegments[I].Kind = skText then Continue;
    if Owner.FSegments[I].Text = Name then Break;
    if Owner.HasBinding(Owner.FSegments[I].Text) then
      Before := Owner.FSegments[I].Text;
  end;
  Core := TQueryCore.Create(Binding.ModelClass.Info.TableName, Binding.ModelClass);
  try
    if Owner.FScoped and (Before <> '') then
      Request.Model(Before).LimitToRelated(Core, Plural(Name));
    Core.AddWhere('and', Binding.ModelClass.Info.TableName + '.' + Binding.Column, '=',
      Request.Param(Name));
    Result := Core.First;
    if Result = nil then
      Core.MissingModel;
  finally
    Core.Free;
  end;
end;

function TRoute.RawBody: TRoute;
begin
  FRawBody := True;
  Result := Self;
end;

function TRoute.HasMiddleware(const Name: string): Boolean;
var
  I: Integer;
begin
  Result := False;
  for I := 0 to High(FMiddleware) do
    if PlainName(FMiddleware[I]) = Name then
      Exit(True);
end;

{ TRouteGroup }

function TRouteGroup.Prefix(const Value: string): TRouteGroup;
begin
  FPrefix := JoinPath(FPrefix, Value);
  Result := Self;
end;

function TRouteGroup.Name(const Value: string): TRouteGroup;
begin
  FName := FName + Value;
  Result := Self;
end;

function TRouteGroup.Middleware(const Names: array of string): TRouteGroup;
begin
  AddTo(FMiddleware, Names);
  Result := Self;
end;

{ Route }

function AddRoute(const Methods: array of string; const Path: string; Handler: TRouteHandler): TRoute;
var
  Group: TRouteGroup;
  I: Integer;
begin
  Result := TRoute.Create;
  Routes.Add(Result);
  for I := 0 to High(Methods) do
    AddTo(Result.FMethods, [UpperCase(Methods[I])]);
  Result.FHandler := Handler;
  Result.FPath := JoinPath('', Path);
  if Groups.Count > 0 then
  begin
    { A group has taken over what the groups around it say. }
    Group := TRouteGroup(Groups[Groups.Count - 1]);
    Result.FPath := JoinPath(Group.FPrefix, Path);
    Result.FNamePrefix := Group.FName;
    AddTo(Result.FMiddleware, Group.FMiddleware);
  end;
  Result.ReadPath;
end;

class function Route.Get(const Path: string; Handler: TRouteHandler): TRoute;
begin
  Result := AddRoute(['GET'], Path, Handler);
end;

class function Route.Post(const Path: string; Handler: TRouteHandler): TRoute;
begin
  Result := AddRoute(['POST'], Path, Handler);
end;

class function Route.Put(const Path: string; Handler: TRouteHandler): TRoute;
begin
  Result := AddRoute(['PUT'], Path, Handler);
end;

class function Route.Patch(const Path: string; Handler: TRouteHandler): TRoute;
begin
  Result := AddRoute(['PATCH'], Path, Handler);
end;

class function Route.Delete(const Path: string; Handler: TRouteHandler): TRoute;
begin
  Result := AddRoute(['DELETE'], Path, Handler);
end;

class function Route.Any(const Path: string; Handler: TRouteHandler): TRoute;
begin
  Result := AddRoute(['GET', 'POST', 'PUT', 'PATCH', 'DELETE'], Path, Handler);
end;

class function Route.Match(const Methods: array of string; const Path: string;
  Handler: TRouteHandler): TRoute;
begin
  Result := AddRoute(Methods, Path, Handler);
end;

class function Route.View(const Path, ViewName: string): TRoute;
begin
  Result := AddRoute(['GET'], Path, nil);
  Result.FView := ViewName;
end;

class function Route.View(const Path, ViewName: string; const Data: array of TData): TRoute;
var
  I: Integer;
begin
  Result := View(Path, ViewName);
  SetLength(Result.FViewData, Length(Data));
  for I := 0 to High(Data) do
    Result.FViewData[I] := Data[I];
end;

class function Route.Redirect(const Path, Target: string; Status: Integer): TRoute;
begin
  Result := Any(Path, nil);
  Result.FTarget := Target;
  Result.FStatus := Status;
end;

class function Route.Resource(const Name: string): TResourceRoutes;
var
  Parts: TStringArray;
  I: Integer;
begin
  Result := TResourceRoutes.Create;
  Resources.Add(Result);
  { 'posts.comments' is /posts/ with a post, and /comments. }
  Parts := SplitText(Name, '.');
  Result.FName := Name;
  for I := 0 to High(Parts) do
  begin
    Result.FParam := Singular(StringReplace(Parts[I], '-', '_', [rfReplaceAll]));
    Result.FPath := Result.FPath + '/' + Parts[I];
    if I < High(Parts) then
      Result.FPath := Result.FPath + '/{' + Result.FParam + '}';
  end;
end;

class function Route.Fallback(Handler: TRouteHandler): TRoute;
begin
  Result := AddRoute(['GET'], '/{fallback...}', Handler);
  Routes.Remove(Result);
  FallbackRoute.Free;
  FallbackRoute := Result;
end;

class function Route.Group: TRouteGroup;
var
  Outer: TRouteGroup;
begin
  Result := TRouteGroup.Create;
  if Groups.Count > 0 then
  begin
    Outer := TRouteGroup(Groups[Groups.Count - 1]);
    Result.FPrefix := Outer.FPrefix;
    Result.FName := Outer.FName;
    AddTo(Result.FMiddleware, Outer.FMiddleware);
  end;
  Groups.Add(Result);
end;

class procedure Route.EndGroup;
begin
  if Groups.Count = 0 then
    raise EParavel.Create('Route.EndGroup has no Route.Group.');
  TObject(Groups[Groups.Count - 1]).Free;
  Groups.Delete(Groups.Count - 1);
end;

class procedure Route.Model(const Param: string; ModelClass: TModelClass; const Column: string);
begin
  AddBinding(SharedBindings, Param, ModelClass, Column);
end;

class procedure Route.ExceptCsrf(const Patterns: array of string);
begin
  AddTo(CsrfExceptions, Patterns);
end;

class procedure Route.Global(const Middleware: array of string);
begin
  AddTo(GlobalMiddleware, Middleware);
end;

{ TResourceRoutes }

function TResourceRoutes.Add(const Method, Path, Action: string;
  Handler: TRouteHandler): TResourceRoutes;
var
  Made: TRoute;
  I, At: Integer;
begin
  if Method = 'PUT' then
    Made := AddRoute(['PUT', 'PATCH'], FPath + Path, Handler)
  else
    Made := AddRoute([Method], FPath + Path, Handler);
  Made.Name(FName + '.' + Action);
  { /posts/create has to come before /posts/ with any post, in whatever order they
    are written. }
  if Action = 'create' then
  begin
    At := -1;
    for I := Routes.Count - 2 downto 0 do
      if (TRoute(Routes[I]).FName = Made.FNamePrefix + FName + '.show') then
        At := I;
    if At >= 0 then
      Routes.Move(Routes.Count - 1, At);
  end;
  Result := Self;
end;

function TResourceRoutes.Index(Handler: TRouteHandler): TResourceRoutes;
begin
  Result := Add('GET', '', 'index', Handler);
end;

function TResourceRoutes.CreateForm(Handler: TRouteHandler): TResourceRoutes;
begin
  Result := Add('GET', '/create', 'create', Handler);
end;

function TResourceRoutes.Store(Handler: TRouteHandler): TResourceRoutes;
begin
  Result := Add('POST', '', 'store', Handler);
end;

function TResourceRoutes.Show(Handler: TRouteHandler): TResourceRoutes;
begin
  Result := Add('GET', '/{' + FParam + '}', 'show', Handler);
end;

function TResourceRoutes.Edit(Handler: TRouteHandler): TResourceRoutes;
begin
  Result := Add('GET', '/{' + FParam + '}/edit', 'edit', Handler);
end;

function TResourceRoutes.Update(Handler: TRouteHandler): TResourceRoutes;
begin
  Result := Add('PUT', '/{' + FParam + '}', 'update', Handler);
end;

function TResourceRoutes.Delete(Handler: TRouteHandler): TResourceRoutes;
begin
  Result := Add('DELETE', '/{' + FParam + '}', 'destroy', Handler);
end;

{ Requests }

{ A browser says with Sec-Fetch-Site whether a page of this site has sent the request, and no
  page can change that. Older browsers do not say it, and others do so only with HTTPS. For
  these there is the token of the session, which a form of another site cannot know. }
procedure CheckToken(Request: TRequest);
var
  Token, From: string;
  I: Integer;
begin
  if Request.IsMethod('GET') or Request.IsMethod('HEAD') or Request.IsMethod('OPTIONS') then Exit;
  for I := 0 to High(CsrfExceptions) do
    if Request.Matches(CsrfExceptions[I]) then Exit;
  From := LowerCase(Request.Header('Sec-Fetch-Site'));
  if (From = 'same-origin') or (From = 'same-site') and Env('CSRF_ALLOW_SAME_SITE', False) then Exit;
  if Env('CSRF_ORIGIN_ONLY', False) then
    raise EHttp.Create(403, 'The request comes from another site.');
  Token := Request.Input('_token').AsString;
  if Token = '' then
    Token := Request.Header('X-CSRF-TOKEN');
  if (Token = '') or not SameSecret(Request.Session.Token, Token) then
    raise EHttp.Create(419);
end;

function Dispatch(Request: TRequest): TResponse;
var
  Parts: TStringArray;
  I, J: Integer;
  Candidate, Found: TRoute;
  Params: TData;
  Allowed, Method: string;
  Error: EHttp;
  Next: TNext;
begin
  Parts := PathParts(Request.Path);
  Method := Request.Method;
  if Method = 'HEAD' then
    Method := 'GET';
  Found := nil;
  Allowed := '';
  for I := 0 to Routes.Count - 1 do
  begin
    Candidate := TRoute(Routes[I]);
    if not Candidate.Match(Parts, Params) then Continue;
    for J := 0 to High(Candidate.FMethods) do
    begin
      if Candidate.FMethods[J] = Method then
        Found := Candidate;
      if Pos(Candidate.FMethods[J] + ',', Allowed + ',') = 0 then
        Allowed := Allowed + IfThen(Allowed <> '', ', ') + Candidate.FMethods[J];
      if Candidate.FMethods[J] = 'GET' then
        Allowed := Allowed + ', HEAD';
    end;
    { For the way that errors are written }
    if Candidate.HasMiddleware('api') then
      Request.Stateless := True;
    if Found <> nil then Break;
  end;
  if Found = nil then
  begin
    if Allowed <> '' then
    begin
      if Method = 'OPTIONS' then
        Exit(NoContent.WithHeader('Allow', Allowed));
      Error := EHttp.Create(405, Format('%s is not possible for this address, only %s.', [
        Request.Method, Allowed]));
      Error.Headers['Allow'] := Allowed;
      raise Error;
    end;
    if (FallbackRoute = nil) or (Method <> 'GET') then
      raise EHttp.Create(404);
    Found := FallbackRoute;
    Params := TData.Map;
  end;
  Request.Stateless := Found.HasMiddleware('api');
  Request.Params := Params;
  Request.Route := Found;
  if (Request.BodyError <> '') and not Found.FRawBody then
    raise EHttp.Create(400, Request.BodyError);
  if not Request.Stateless then
    CheckToken(Request);
  Next.FRoute := Found;
  Next.FIndex := 0;
  Next.Args := nil;
  Result := Next.Call(Request);
end;

threadvar
  Passed: Boolean;

function PassOn(Request: TRequest): TResponse;
begin
  Passed := True;
  Result := NoContent;
end;

function AskMiddleware(Request: TRequest; const Path: string): TResponse;
var
  I, J: Integer;
  Candidate, Found, Probe: TRoute;
  Params, Given, OldParams: TData;
  OldRoute: TObject;
  Parts: TStringArray;
  Next: TNext;
begin
  Parts := PathParts(Path);
  Found := nil;
  Params := TData.Map;
  for I := 0 to Routes.Count - 1 do
  begin
    Candidate := TRoute(Routes[I]);
    if (Found <> nil) or not Candidate.Match(Parts, Given) then Continue;
    for J := 0 to High(Candidate.FMethods) do
      if Candidate.FMethods[J] = 'GET' then
        Found := Candidate;
    if Found <> nil then
      Params := Given;
  end;
  if Found = nil then
    Found := FallbackRoute;
  if Found = nil then
    raise EHttp.Create(404);
  OldParams := Request.Params;
  OldRoute := Request.Route;
  Probe := TRoute.Create;
  try
    Probe.FPath := Found.FPath;
    Probe.FName := Found.FName;
    Probe.FHandler := PassOn;
    Probe.FSegments := Found.FSegments;
    Probe.FBindings := Found.FBindings;
    Probe.FScoped := Found.FScoped;
    for I := 0 to High(Found.FMiddleware) do
      if PlainName(Found.FMiddleware[I]) <> 'throttle' then
        AddTo(Probe.FMiddleware, [Found.FMiddleware[I]]);
    Request.Params := Params;
    Request.Route := Probe;
    Next.FRoute := Probe;
    { Those for all routes have run already. }
    Next.FIndex := Length(GlobalMiddleware);
    Next.Args := nil;
    Passed := False;
    Result := Next.Call(Request);
    if Passed then
      Result := nil;
  finally
    Request.Params := OldParams;
    Request.Route := OldRoute;
    Probe.Free;
  end;
end;

function RouteCount: Integer;
begin
  Result := Routes.Count;
end;

function RouteAt(Index: Integer): TRoute;
begin
  Result := TRoute(Routes[Index]);
end;

procedure CheckRoutes;

  procedure Check(const Names: TStringArray; const Path: string);
  var
    I, J: Integer;
    Found: Boolean;
  begin
    for I := 0 to High(Names) do
    begin
      Found := (Names[I] = 'api') or (Names[I] = 'web');
      for J := 0 to High(Known) do
        Found := Found or (Known[J].Name = PlainName(Names[I]));
      if not Found then
        raise EParavel.CreateFmt('%s: there is no middleware "%s". RegisterMiddleware can add it.',
          [Path, Names[I]]);
    end;
  end;

var
  I: Integer;
begin
  if Groups.Count > 0 then
    raise EParavel.Create('Route.Group has no Route.EndGroup.');
  Check(GlobalMiddleware, 'Route.Global');
  for I := 0 to Routes.Count - 1 do
    Check(TRoute(Routes[I]).FMiddleware, TRoute(Routes[I]).FPath);
end;

procedure ClearRoutes;
var
  I: Integer;
begin
  for I := 0 to Routes.Count - 1 do
    TObject(Routes[I]).Free;
  Routes.Clear;
  for I := 0 to Groups.Count - 1 do
    TObject(Groups[I]).Free;
  Groups.Clear;
  for I := 0 to Resources.Count - 1 do
    TObject(Resources[I]).Free;
  Resources.Clear;
  FreeAndNil(FallbackRoute);
  GlobalMiddleware := nil;
  SharedBindings := nil;
  CsrfExceptions := nil;
end;

procedure RegisterMiddleware(const Name: string; Middleware: TMiddleware);
var
  I: Integer;
begin
  for I := 0 to High(Known) do
    if Known[I].Name = Name then
    begin
      Known[I].Middleware := Middleware;
      Exit;
    end;
  SetLength(Known, Length(Known) + 1);
  Known[High(Known)].Name := Name;
  Known[High(Known)].Middleware := Middleware;
end;

{ Addresses }

{ A model stands for its key, or for the column that the route names. }
function KeyText(const Value: TData; const Column: string = ''): string;
begin
  if (Value.Kind = dkObject) and (Value.AsObject is TModel) and (Column <> '') then
    Result := TModel(Value.AsObject)[Column].AsString
  else if (Value.Kind = dkObject) and (Value.AsObject is TModel) then
    Result := TModel(Value.AsObject).Key.AsString
  else
    Result := Value.AsString;
end;

function RouteUrl(const Name: string; const Params: array of TData): string;
var
  Found: TRoute;
  I, Next: Integer;
  Named, Value: TData;
  Query, Text, Key: string;
  Used: TStringList;
begin
  Found := nil;
  for I := 0 to Routes.Count - 1 do
    if TRoute(Routes[I]).FName = Name then
      Found := TRoute(Routes[I]);
  if Found = nil then
    raise EParavel.CreateFmt('There is no route with the name "%s".', [Name]);
  Named := TData.Null;
  if (Length(Params) = 1) and (Params[0].Kind = dkMap) then
    Named := Params[0]
  else if (Length(Params) = 1) and (Params[0].Kind = dkList) then
  begin
    { route('x', [1, 2]) in a view }
    SetLength(Text, 0);
    Named := TData.Map;
    Next := 0;
    for I := 0 to High(Found.FSegments) do
      if (Found.FSegments[I].Kind <> skText) and (Next < Params[0].Count) then
      begin
        Named[Found.FSegments[I].Text] := Params[0].At(Next);
        Inc(Next);
      end;
  end;
  Result := '';
  Query := '';
  Next := 0;
  Used := TStringList.Create;
  try
    for I := 0 to High(Found.FSegments) do
    begin
      Key := Found.FSegments[I].Text;
      if Found.FSegments[I].Kind = skText then
      begin
        Result := Result + '/' + UrlEncode(Key);
        Continue;
      end;
      Value := TData.Null;
      if Named.Kind = dkMap then
        Value := Named[Key]
      else if Next <= High(Params) then
        Value := Params[Next];
      Inc(Next);
      Used.Add(Key);
      Text := KeyText(Value, Found.FSegments[I].Column);
      if Text = '' then
        if Found.FSegments[I].Kind = skOptional then
          Break
        else
          raise EParavel.CreateFmt('The route %s needs a value for "%s".', [Name, Key]);
      if Found.FSegments[I].Kind = skRest then
        Result := Result + '/' + StringReplace(UrlEncode(Text), '%2F', '/', [rfReplaceAll])
      else
        Result := Result + '/' + UrlEncode(Text);
    end;
    if Named.Kind = dkMap then
      for I := 0 to Named.Count - 1 do
        if Used.IndexOf(Named.KeyAt(I)) < 0 then
          Query := Query + IfThen(Query = '', '?', '&') + UrlEncode(Named.KeyAt(I)) + '=' +
            UrlEncode(KeyText(Named.At(I)));
    if (Named.Kind <> dkMap) and (Next < Length(Params)) then
      raise EParavel.CreateFmt('The route %s has only %d parameters.', [Name, Next]);
  finally
    Used.Free;
  end;
  if Result = '' then
    Result := '/';
  Result := FullAddress(Result) + Query;
end;

function RouteUrl(const Name: string): string;
begin
  Result := RouteUrl(Name, []);
end;

function HasRoute(const Name: string): Boolean;
var
  I: Integer;
begin
  Result := False;
  for I := 0 to Routes.Count - 1 do
    Result := Result or (TRoute(Routes[I]).FName = Name);
end;

{ Only of what follows the name of the server. A proxy in front of the program often calls it
  by another name, or without https. }
function SignatureOf(const Address: string): string;
var
  At: Integer;
begin
  At := Pos('://', Address);
  if At > 0 then
    At := PosEx('/', Address, At + 3);
  Result := ToHex(HmacSha256(Copy(Address, Max(At, 1), MaxInt), AppKey));
end;

function SignedUrl(const Name: string; const Params: array of TData; Minutes: Integer): string;
begin
  Result := RouteUrl(Name, Params);
  if Minutes > 0 then
    Result := Result + IfThen(Pos('?', Result) > 0, '&', '?') + 'expires=' +
      IntToStr(DateTimeToUnix(Now, False) + Int64(Minutes) * 60);
  Result := Result + IfThen(Pos('?', Result) > 0, '&', '?') + 'signature=' + SignatureOf(Result);
end;

function HasValidSignature(Request: TRequest): Boolean;
var
  Address: string;
  At: Integer;
begin
  Address := Request.FullUrl;
  { It is always the last one. What somebody adds behind it is a part of it then. }
  At := RPos('signature=', Address);
  Result := (At > 1) and (Address[At - 1] in ['?', '&']) and
    SameSecret(SignatureOf(Copy(Address, 1, At - 2)), Copy(Address, At + 10, MaxInt)) and
    (Request.Query['expires'].IsNull or
    (Request.Query['expires'].AsInteger > DateTimeToUnix(Now, False)));
end;

function Signed(Request: TRequest; const Next: TNext): TResponse;
begin
  if not HasValidSignature(Request) then
    raise EHttp.Create(403, 'The link is not valid, or no longer.');
  Result := Next.Call(Request);
end;

function RedirectRoute(const Name: string; const Params: array of TData): TResponse;
begin
  Result := Redirect(RouteUrl(Name, Params));
end;

function RedirectRoute(const Name: string): TResponse;
begin
  Result := Redirect(RouteUrl(Name, []));
end;

{ For views }

function FnRoute(const Args: array of TData): TData;
begin
  if Length(Args) = 0 then
    raise EParavel.Create('route() needs a name.');
  if Length(Args) = 1 then
    Result := RouteUrl(Args[0].AsString, [])
  else
    Result := RouteUrl(Args[0].AsString, Args[1]);
end;

{ route_is('posts.*') for the current item of a menu }
function FnRouteIs(const Args: array of TData): TData;
var
  I: Integer;
begin
  Result := False;
  if (CurrentRequest <> nil) and (CurrentRequest.Route <> nil) then
    for I := 0 to High(Args) do
      if MatchesPattern(Args[I].AsString, TRoute(CurrentRequest.Route).FName) then
        Result := True;
end;

{ throttle }

{ throttle:60,1 or throttle:name }
function Throttle(Request: TRequest; const Next: TNext): TResponse;
var
  Limits: TLimits;
  Most, I, Left, Count, Remaining: Integer;
  Minutes: Double;
  Key: string;
  Error: EHttp;
begin
  Key := '';
  if (Length(Next.Args) > 0) and not TryStrToInt(Next.Args[0], Most) then
  begin
    Key := Next.Args[0] + ' ';
    Limits := RateLimiter.LimitsOf(Next.Args[0], Request);
  end
  else
  begin
    if Length(Next.Args) = 0 then
      Most := 60;
    Minutes := 1;
    if Length(Next.Args) > 1 then
      Minutes := StrToFloatDef(Next.Args[1], Minutes, PlainFormat);
    Limits := [Limit.PerMinute(Most).By(Request.Ip + ' ' + TRoute(Request.Route).Path)];
    Limits[0].Seconds := Max(Round(Minutes * 60), 1);
  end;
  Most := 0;
  Left := MaxInt;
  for I := 0 to High(Limits) do
  begin
    { Two limits can have the same key and other times. }
    Count := RateLimiter.Hit(Key + IntToStr(I) + ' ' + Limits[I].Key, Limits[I].Seconds);
    Remaining := Limits[I].Most - Count;
    if Remaining < 0 then
    begin
      Error := EHttp.Create(429);
      Error.Headers['Retry-After'] := IntToStr(Max(RateLimiter.AvailableIn(Key + IntToStr(I) +
        ' ' + Limits[I].Key), 1));
      raise Error;
    end;
    { The browser hears about the one that ends first. }
    if Remaining < Left then
    begin
      Left := Remaining;
      Most := Limits[I].Most;
    end;
  end;
  Result := Next.Call(Request);
  if Length(Limits) = 0 then Exit;
  Result.WithHeader('X-RateLimit-Limit', IntToStr(Most));
  Result.WithHeader('X-RateLimit-Remaining', IntToStr(Left));
end;

initialization
  Routes := TList.Create;
  Groups := TList.Create;
  Resources := TList.Create;
  RegisterMiddleware('throttle', Throttle);
  RegisterMiddleware('signed', Signed);
  FindModel := ModelOfRoute;
  RegisterViewFunction('route', FnRoute);
  RegisterViewFunction('route_is', FnRouteIs);

finalization
  ClearRoutes;
  Routes.Free;
  Groups.Free;
  Resources.Free;
end.
