{ Tests of Paravel.Crypto, Paravel.Auth, Paravel.Cors and what Paravel.Routing has for them }
unit AuthTests;

{$mode delphi}{$H+}

interface

procedure TestCrypto;
procedure TestAuth;

implementation

uses
  Classes, SysUtils, Testing, Paravel.Support, Paravel.Crypto, Paravel.Database, Paravel.Model,
  Paravel.Server, Paravel.Http, Paravel.Routing, Paravel.Auth, Paravel.View,
  Paravel.Application, Paravel.Testing;

type
  TMember = class;
  TPaper = class;

  TMember = class(TModel<TMember>)
  private
    FId: Int64;
    FEmail, FPassword, FRememberToken: string;
    FAdmin: Boolean;
  protected
    class procedure Define(Model: TModelInfo); override;
  published
    property Id: Int64 read FId write FId;
    property Email: string read FEmail write FEmail;
    property Password: string read FPassword write FPassword;
    property RememberToken: string read FRememberToken write FRememberToken;
    property Admin: Boolean read FAdmin write FAdmin;
  end;

  TPaper = class(TModel<TPaper>)
  private
    FId, FMemberId: Int64;
    FSlug: string;
  protected
    class procedure Define(Model: TModelInfo); override;
  published
    property Id: Int64 read FId write FId;
    property MemberId: Int64 read FMemberId write FMemberId;
    property Slug: string read FSlug write FSlug;
  end;

  TPaperPolicy = class(TPolicy)
  public
    function ForGuests(const Ability: string): Boolean; override;
  published
    function View(User: TMember; Paper: TPaper): Boolean;
    function Update(User: TMember; Paper: TPaper): Boolean;
    function Add(User: TMember): Boolean;
  end;

  TCreateMembers = class(TMigration)
  public
    procedure Up; override;
    procedure Down; override;
  end;

  { A browser for these tests. Open calls Run while the browser is there. }
  TBrowser = class(TFeatureTestCase)
  private
    FRun: TProcedure;
  protected
    procedure RunTest; override;
  public
    procedure Open(Run: TProcedure);
  end;

class procedure TMember.Define(Model: TModelInfo);
begin
  Model.Fillable(['email', 'password']);
  Model.Hidden(['password', 'remember_token']);
  Model.HasMany('papers', TPaper);
end;

class procedure TPaper.Define(Model: TModelInfo);
begin
  Model.Fillable(['member_id', 'slug']);
end;

function TPaperPolicy.ForGuests(const Ability: string): Boolean;
begin
  Result := Ability = 'view';
end;

function TPaperPolicy.View(User: TMember; Paper: TPaper): Boolean;
begin
  Result := (Paper.Slug = 'open') or (User <> nil);
end;

function TPaperPolicy.Update(User: TMember; Paper: TPaper): Boolean;
begin
  if Paper.Slug = 'closed' then
    raise EDenied.Create('The paper is closed.');
  Result := Paper.MemberId = User.Id;
end;

function TPaperPolicy.Add(User: TMember): Boolean;
begin
  Result := User.Email = 'kim@example.com';
end;

procedure TBrowser.RunTest;
begin
  FRun;
end;

procedure TBrowser.Open(Run: TProcedure);
begin
  FRun := Run;
  RunBare;
end;

procedure TCreateMembers.Up;
begin
  with Schema.CreateTable('members') do
  begin
    Id;
    Str('email').Unique;
    Str('password');
    RememberToken;
    Bool('admin').Default(False);
  end;
  with Schema.CreateTable('papers') do
  begin
    Id;
    ForeignId('member_id').Constrained;
    Str('slug');
  end;
end;

procedure TCreateMembers.Down;
begin
  Schema.DropIfExists('papers');
  Schema.DropIfExists('members');
end;

function LoginPage(Request: TRequest): TResponse;
begin
  Result := PlainText('the login');
end;

function LogIn(Request: TRequest): TResponse;
begin
  if Auth.Attempt(['email', Request['email'], 'password', Request['password']],
    Request.Bool('remember')) then
    Exit(RedirectIntended('/auth/home'));
  Result := PlainText('wrong', 422);
end;

function LogOut(Request: TRequest): TResponse;
begin
  Auth.Logout;
  Result := Redirect('/auth/open');
end;

function Who(Request: TRequest): TResponse;
var
  Text: string;
begin
  Text := 'nobody';
  if Auth.Check then
    Text := TMember(Auth.User).Email;
  if Auth.ViaRemember then
    Text := Text + ' remembered';
  Result := PlainText(Text);
end;

function LogoutOthers(Request: TRequest): TResponse;
begin
  Result := PlainText(BoolToStr(Auth.LogoutOtherDevices(Request['password'].AsString), 'yes', 'no'));
end;

function Confirm(Request: TRequest): TResponse;
begin
  if not Auth.ConfirmPassword(Request['password'].AsString) then
    Exit(PlainText('wrong', 422));
  Result := RedirectIntended;
end;

function ShowPaper(Request: TRequest): TResponse;
begin
  Result := PlainText(TPaper(Request.Model('paper')).Slug);
end;

function PaperViews(Request: TRequest): TResponse;
begin
  Result := HtmlText(RenderText('@auth in {{ auth()->user()->email }} @elseguest out @endauth' +
    ' @guest guest @endguest' +
    ' @can(''update'', $paper) may @elsecan(''view'', $paper) sees @else none @endcan' +
    ' @cannot(''update'', $paper) not @endcannot' +
    ' @can(''create'', ''paper'') adds @endcan' +
    ' @canany([''update'', ''view''], $paper) any @endcanany',
    Pairs(['paper', Request.Model('paper')])));
end;

function CanSeeStats(User: TModel; const Args: array of TData): Boolean;
begin
  Result := (Length(Args) = 1) and (Args[0].AsInteger = 7);
end;

function AdminsMayAll(User: TModel; const Ability: string): TGateAnswer;
begin
  Result := gaNoAnswer;
  if (User is TMember) and TMember(User).Admin then
    Result := gaAllow;
end;

procedure AuthRoutes;
begin
  Route.Get('/login', LoginPage).Name('login');
  Route.Post('/login', LogIn);
  Route.Post('/logout', LogOut);
  Route.Get('/auth/who', Who);
  Route.Get('/auth/home', Who).Middleware(['auth']);
  Route.Get('/auth/device', Who).Middleware(['auth', 'auth.session']);
  Route.Get('/auth/guests', Who).Middleware(['guest']);
  Route.Get('/auth/basic', Who).Middleware(['auth.basic']);
  Route.Post('/auth/others', LogoutOthers).Middleware(['auth']);
  Route.Get('/auth/secret', Who).Middleware(['password.confirm']);
  Route.Post('/auth/confirm', Confirm).Middleware(['auth']);
  Route.Get('/papers/{paper}', ShowPaper).Name('papers.show').Bind('paper', TPaper);
  Route.Get('/papers/{paper:slug}/read', ShowPaper).Name('papers.read').Bind('paper', TPaper)
    .Middleware(['can:view,paper']);
  Route.Get('/papers/{paper}/edit', ShowPaper).Bind('paper', TPaper).Middleware(['can:update,paper']);
  Route.Get('/papers/{paper}/view', PaperViews).Bind('paper', TPaper);
  Route.Get('/members/{member}/papers/{paper}', ShowPaper).Bind('member', TMember)
    .Bind('paper', TPaper).ScopeBindings;
  Route.Get('/signed/{paper}', Who).Name('signed').Middleware(['signed']);
  Route.Post('/hooks/pay', Who);
  Route.ExceptCsrf(['hooks/*']);
  Route.Get('/api/things', Who).Middleware(['api']);
end;

procedure TestCrypto;
var
  Text, Key: string;
  Failed: Boolean;
begin
  CheckEquals('ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad',
    ToHex(Sha256('abc')), 'SHA-256');
  CheckEquals('5bdcc146bf60754e6a042426089575c75a003f089d2739839dec58b964ec3843',
    ToHex(HmacSha256('what do ya want for nothing?', 'Jefe')), 'HMAC of RFC 4231');
  Key := '';
  while Length(Key) < 32 do
    Key := Key + Chr(Length(Key));
  CheckEquals('8ea2b7ca516745bfeafc49904b496089', ToHex(AesBlock(#$00#$11#$22#$33#$44#$55#$66#$77 +
    #$88#$99#$AA#$BB#$CC#$DD#$EE#$FF, Key, False)), 'AES-256 of FIPS 197');
  Check(Hash.Check('U*U', '$2a$05$CCCCCCCCCCCCCCCCCCCCC.E5YPO9kmyuRGyh0XouQYb4YMJKvyOeW'), 'bcrypt');
  Check(Hash.Check('password', '$2y$10$92IXUNpkjO0rOQ5byMi.Ye4oKoEa3Ro9llC/.og/at2.uheWG/igi'),
    'a password of Laravel');
  Check(not Hash.Check('Password', '$2y$10$92IXUNpkjO0rOQ5byMi.Ye4oKoEa3Ro9llC/.og/at2.uheWG/igi'),
    'another password');
  Check(not Hash.Check('password', 'password'), 'a text that is no hash');
  Text := Hash.Make('비밀번호', 4);
  Check(Hash.Check('비밀번호', Text), 'a new hash');
  SetEnv('BCRYPT_ROUNDS', '5');
  Check(Hash.NeedsRehash(Text), 'other rounds');
  SetEnv('BCRYPT_ROUNDS', '4');
  Check(not Hash.NeedsRehash(Text), 'the same rounds');

  SetEnv('APP_KEY', 'base64:MDEyMzQ1Njc4OTAxMjM0NTY3ODkwMTIzNDU2Nzg5MDE=');
  CheckEquals('01234567890123456789012345678901', AppKey, 'the key');
  for Text in TStringArray.Create('', 'a', '0123456789abcdef', '긴 글 '#0' 0123456789') do
    CheckEquals(Text, Crypt.Decrypt(Crypt.Encrypt(Text)), 'encrypted and back');
  { Made with the program openssl in the form of Laravel }
  CheckEquals('Laravel 13', Crypt.Decrypt('eyJpdiI6IkFBRUNBd1FGQmdjSUNRb0xEQTBPRHc9PSIsInZhbHVlIjoid2xKL0M2ZjBiVUV2UTRDS24z' +
    'bDM3Zz09IiwibWFjIjoiMjliNTNlMDFkMjViOTI3YTNhYmFiYTk2YWM4NmYzY2M1M2VhZjdhOGQzOTE2' +
    'MmU3ZDY2ZjE5NTcxOTBhYTBlYiIsInRhZyI6IiJ9'), 'a text in the form of Laravel');
  Check(Crypt.Encrypt('a') <> Crypt.Encrypt('a'), 'never the same');
  Text := FromBase64(Crypt.Encrypt('secret'));
  Failed := False;
  try
    Crypt.Decrypt(ToBase64(StringReplace(Text, '"value":"', '"value":"A', [])));
  except
    on E: EDecrypt do Failed := True;
  end;
  Check(Failed, 'a changed text');
end;

var
  { Two browsers of two people }
  Browser, Other: TBrowser;

procedure WithBrowsers;
var
  Kim, Lee: TMember;
  Paper, Closed: TPaper;
  Text: string;

  procedure Visit(const Path, Expected, What: string);
  begin
    CheckEquals(Expected, Browser.Get(Path).Content, What);
  end;

  procedure Status(Expected: Integer; const Path, What: string);
  begin
    CheckEquals(Expected, Browser.Get(Path).Status, What);
  end;

  { A POST without the token that Browser adds }
  function Plain(const Path, Headers: string): Integer;
  var
    Reply: TServerReply;
  begin
    Reply := Application.Handle('POST', Path, 'a=1', 'application/x-www-form-urlencoded', '', Headers);
    Result := Reply.Status;
    Reply.Free;
  end;

  function Cors(const Method, Path, Headers, Name: string): string;
  var
    Reply: TServerReply;
  begin
    Reply := Application.Handle(Method, Path, '', '', '', Headers);
    Result := Reply.Headers[Name];
    Reply.Free;
  end;

begin
  Kim := TMember.CreateFrom(['email', 'kim@example.com', 'password', Hash.Make('secret')]);
  Lee := TMember.CreateFrom(['email', 'lee@example.com', 'password', Hash.Make('other')]);
  Paper := TPaper.CreateFrom(['member_id', Kim.Id, 'slug', 'open']);
  Closed := TPaper.CreateFrom(['member_id', Lee.Id, 'slug', 'closed']);

  { Logging in and out }
  Visit('/auth/who', 'nobody', 'nobody at first');
  Browser.Get('/auth/home').AssertRedirect('/login');
  CheckEquals(401, Browser.GetJson('/auth/home').Status, 'JSON gets no page');
  CheckEquals(422, Browser.Post('/login', ['email', 'kim@example.com', 'password', 'x']).Status,
    'a wrong password');
  CheckEquals(422, Browser.Post('/login', ['email', 'no@example.com', 'password', 'x']).Status,
    'nobody has this address');
  CheckEquals(422, Browser.Post('/login', ['email', 'kim@example.com']).Status, 'no password');
  Text := Browser.Cookie('paravel_session');
  Browser.Post('/login', ['email', 'kim@example.com', 'password', 'secret'])
    .AssertRedirect('/auth/home');
  Check(Text <> Browser.Cookie('paravel_session'), 'the session has another number');
  CheckEquals('', Browser.Cookie('paravel_remember'), 'no cookie without remember');
  Visit('/auth/home', 'kim@example.com', 'after the login');
  Browser.Get('/auth/guests').AssertRedirect('/');
  Browser.Post('/logout').AssertRedirect('/auth/open');
  Visit('/auth/who', 'nobody', 'after the logout');

  { Remember }
  Browser.Post('/login', ['email', 'kim@example.com', 'password', 'secret', 'remember', '1']);
  Check(Browser.Cookie('paravel_remember') <> '', 'the cookie of remember');
  Browser.WithCookie('paravel_session', '');
  Visit('/auth/home', 'kim@example.com remembered', 'without the session');
  Text := UrlDecode(Browser.Cookie('paravel_remember'));
  Other.WithCookie('paravel_remember', IntToStr(Lee.Id) + Copy(Text, Pos('|', Text), 99));
  CheckEquals('nobody', Other.Get('/auth/who').Content, 'the token of somebody else');
  Other.WithCookie('paravel_remember', Text);
  CheckEquals('kim@example.com remembered', Other.Get('/auth/who').Content, 'the same cookie');
  Browser.Post('/logout');
  CheckEquals('', Browser.Cookie('paravel_remember'), 'the cookie is gone');
  Other.WithCookie('paravel_session', '');
  CheckEquals('nobody', Other.Get('/auth/who').Content, 'and is worth nothing elsewhere');

  { Other devices }
  Browser.Post('/login', ['email', 'kim@example.com', 'password', 'secret']);
  Other.Post('/login', ['email', 'kim@example.com', 'password', 'secret']);
  CheckEquals('no', Browser.Post('/auth/others', ['password', 'x']).Content, 'a wrong password');
  CheckEquals(200, Other.Get('/auth/device').Status, 'the other device still may');
  CheckEquals('yes', Browser.Post('/auth/others', ['password', 'secret']).Content, 'the right one');
  Status(200, '/auth/device', 'this device');
  Other.Get('/auth/device').AssertRedirect('/login');
  CheckEquals('nobody', Other.Get('/auth/who').Content, 'the other one has to log in again');

  { The password once more }
  Browser.Get('/auth/secret').AssertRedirect('/confirm-password');
  CheckEquals(422, Browser.Post('/auth/confirm', ['password', 'x']).Status, 'not confirmed');
  Browser.Post('/auth/confirm', ['password', 'secret']).AssertRedirect('/auth/secret');
  Status(200, '/auth/secret', 'confirmed');
  CheckEquals(401, Other.Get('/auth/basic').Status, 'basic without a password');
  Other.WithHeader('Authorization', 'Basic ' + ToBase64('lee@example.com:other'));
  CheckEquals('lee@example.com', Other.Get('/auth/basic').Content, 'basic');

  { Models in addresses }
  Visit('/papers/1', 'open', 'a model by its key');
  Status(404, '/papers/99', 'no such model');
  Visit('/papers/open/read', 'open', 'by another column');
  CheckHas('/papers/open/read', RouteUrl('papers.read', [Paper]), 'the address with that column');
  Visit('/members/1/papers/1', 'open', 'a paper of this member');
  Status(404, '/members/1/papers/2', 'a paper of another member');

  { What somebody may do }
  Status(200, '/papers/1/edit', 'the own paper');
  CheckHas('The paper is closed.', Browser.Get('/papers/2/edit').Content, 'the reason');
  CheckHas(' in kim@example.com ', Browser.Get('/papers/1/view').Content, '@auth');
  CheckHas(' may    adds   any ', Browser.Get('/papers/1/view').Content, '@can');
  CheckHas(' sees   not   adds ', Browser.Get('/papers/2/view').Content, '@elsecan');
  Browser.Post('/logout');
  CheckHas(' out   guest   sees   not  ', Browser.Get('/papers/1/view').Content, 'for guests');
  Browser.Get('/papers/1/edit').AssertRedirect('/login');
  Status(200, '/papers/open/read', 'a guest reads an open paper');
  Browser.Get('/papers/closed/read').AssertRedirect('/login');
  Check(Gate.AllowsFor(Lee, 'see-stats', [7]), 'a gate');
  Check(not Gate.AllowsFor(Lee, 'see-stats', [8]), 'a gate says no');
  Check(not Gate.AllowsFor(nil, 'see-stats', [7]), 'a gate without a user');
  Check(not Gate.AllowsFor(Lee, 'nothing', []), 'what nobody has defined');
  Check(not Gate.AllowsFor(Lee, 'burn', [Paper]), 'what the policy does not know');
  Lee.Admin := True;
  Check(Gate.AllowsFor(Lee, 'burn', [Closed]), 'an administrator');
  Browser.ActingAs(Kim);
  Visit('/auth/home', 'kim@example.com', 'ActingAs');

  { Signed addresses }
  Text := SignedUrl('signed', [5], 10);
  Status(200, Copy(Text, Pos('/signed', Text), MaxInt), 'a signed address');
  Status(403, Copy(StringReplace(Text, 'signed/5', 'signed/6', []), Pos('/signed', Text), MaxInt),
    'a changed one');
  Status(403, Copy(Text, Pos('/signed', Text), MaxInt) + '&a=1', 'one with more');
  Status(403, '/signed/5', 'one without a signature');

  { Other sites }
  CheckEquals(419, Plain('/login', ''), 'no token');
  CheckEquals(422, Plain('/login', 'Sec-Fetch-Site: same-origin'), 'a page of this site');
  CheckEquals(419, Plain('/login', 'Sec-Fetch-Site: cross-site'), 'a page of another site');
  CheckEquals(419, Plain('/login', 'Sec-Fetch-Site: same-site'), 'a page of a neighbour');
  CheckEquals(200, Plain('/hooks/pay', ''), 'an exception');
  SetEnv('CSRF_ORIGIN_ONLY', 'true');
  CheckEquals(403, Plain('/login', ''), 'only the origin');
  SetEnv('CSRF_ORIGIN_ONLY', '');
  Text := 'Origin: https://app.example.com'#10'Access-Control-Request-Method: PUT';
  CheckEquals('', Cors('GET', '/api/things', Text, 'Access-Control-Allow-Origin'), 'no CORS');
  SetEnv('CORS_ALLOWED_ORIGINS', 'https://*.example.com');
  CheckEquals('https://app.example.com', Cors('GET', '/api/things', Text,
    'Access-Control-Allow-Origin'), 'CORS');
  CheckEquals('PUT', Cors('OPTIONS', '/api/things', Text, 'Access-Control-Allow-Methods'),
    'the question before');
  CheckEquals('', Cors('GET', '/auth/who', Text, 'Access-Control-Allow-Origin'), 'another path');
  CheckEquals('', Cors('GET', '/api/things', 'Origin: https://example.org',
    'Access-Control-Allow-Origin'), 'another site');
  CheckEquals('https://app.example.com', Cors('GET', '/api/nothing', Text,
    'Access-Control-Allow-Origin'), 'an error can be read too');
  SetEnv('CORS_ALLOWED_ORIGINS', '');
end;

procedure OpenBrowser;
begin
  Browser.Open(WithBrowsers);
end;

procedure TestAuth;
begin
  RegisterMigration('2026_01_01_000001_create_members', TCreateMembers);
  RunMigrations;
  Browser := TBrowser.Create;
  Other := TBrowser.Create;
  try
    Other.Open(OpenBrowser);
  finally
    Browser.Free;
    Other.Free;
  end;
end;

initialization
  RegisterRoutes(AuthRoutes);
  Auth.UseModel(TMember);
  Gate.Policy(TPaper, TPaperPolicy);
  Gate.Define('see-stats', CanSeeStats);
  Gate.Before(AdminsMayAll);
end.
