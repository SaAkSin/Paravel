{ Tokens for programs that use the API of this one, such as an app on a phone:

    Text := Tokens.Make(User, 'phone', ['posts:read']);   // the only time that it is readable

    Route.Get('/api/posts', Index).Middleware(['api', 'auth.token', 'abilities:posts:read']);

  The program sends it as Authorization: Bearer 5|abc... The table is made in a migration with
  Tokens.CreateTable. Auth.UseModel says who the users are. }
unit Paravel.Tokens;

{$mode delphi}{$H+}

interface

uses
  SysUtils, Paravel.Support, Paravel.Model, Paravel.Http;

type
  TAccessToken = class(TDataObject)
  private
    FId: Int64;
    FName: string;
    FAbilities, FLastUsed, FExpires: TData;
  public
    { Always True with the ability * }
    function Can(const Ability: string): Boolean;
    function ToData: TData; override;
    function GetMember(const Name: string; out Value: TData): Boolean; override;
    property Id: Int64 read FId;
    property Name: string read FName;
    { A list of texts }
    property Abilities: TData read FAbilities;
    { NULL when there is none }
    property LastUsed: TData read FLastUsed;
    property Expires: TData read FExpires;
  end;
  TAccessTokens = array of TAccessToken;

  Tokens = class
  public
    class procedure CreateTable; static;
    { Returns the text for the other program. Only its hash is stored. Without Minutes, it ends
      after those of API_TOKEN_EXPIRATION, or never. }
    class function Make(User: TModel; const Name: string; const Abilities: array of string;
      Minutes: Integer = 0): string; overload; static;
    { One that may do everything }
    class function Make(User: TModel; const Name: string): string; overload; static;
    class function ListOf(User: TModel): TAccessTokens; static;
    { Only a token of this user. False when there is none }
    class function Revoke(User: TModel; Id: Int64): Boolean; static;
    { Returns how many there were }
    class function RevokeAll(User: TModel): Integer; static;
    { The token of this request, or nil }
    class function Current: TAccessToken; static;
    { Whether the token of this request may do it. Somebody who has logged in with a browser
      has no token, and may do everything here. A policy still has the last word. }
    class function Can(const Ability: string): Boolean; static;
    { The user of a text of Make, or nil }
    class function UserOf(const Text: string; out Token: TAccessToken): TModel; static;
  end;

implementation

uses
  StrUtils, DateUtils, Paravel.Database, Paravel.Crypto, Paravel.Auth, Paravel.Routing,
  Paravel.Application;

const
  TableName = 'personal_access_tokens';

{ TAccessToken }

function TAccessToken.Can(const Ability: string): Boolean;
var
  I: Integer;
begin
  Result := False;
  for I := 0 to FAbilities.Count - 1 do
    Result := Result or (FAbilities.At(I).AsString = '*') or (FAbilities.At(I).AsString = Ability);
end;

function TAccessToken.ToData: TData;
begin
  Result := Pairs(['id', FId, 'name', FName, 'abilities', FAbilities, 'last_used_at', FLastUsed,
    'expires_at', FExpires]);
end;

function TAccessToken.GetMember(const Name: string; out Value: TData): Boolean;
begin
  Value := ToData;
  Result := Value.Has(Name);
  Value := Value[Name];
end;

function TokenOf(Row: TRow): TAccessToken;
begin
  Result := TAccessToken.Create;
  Result.FId := Row['id'].AsInteger;
  Result.FName := Row['name'].AsString;
  Result.FAbilities := ParseJson(Row['abilities'].AsString);
  Result.FLastUsed := Row['last_used_at'];
  Result.FExpires := Row['expires_at'];
end;

function RowsOf(User: TModel): IQuery<TRow>;
begin
  Result := Table(TableName).Where('tokenable_type', User.Info.MorphType)
    .Where('tokenable_id', User.Key.AsString);
end;

{ Tokens }

class procedure Tokens.CreateTable;
begin
  with Schema.CreateTable(TableName) do
  begin
    Id;
    Str('tokenable_type');
    { A text, for users with a UUID }
    Str('tokenable_id', 64);
    Str('name');
    Str('token', 64).Unique;
    Text('abilities').Nullable;
    Timestamp('last_used_at').Nullable;
    Timestamp('expires_at').Nullable.Index;
    Timestamps;
    Index(['tokenable_type', 'tokenable_id']);
  end;
end;

class function Tokens.Make(User: TModel; const Name: string; const Abilities: array of string;
  Minutes: Integer): string;
var
  Secret, Ability: string;
  List, Row: TData;
begin
  Secret := Env('API_TOKEN_PREFIX') + RandomToken(20);
  List := TData.List;
  for Ability in Abilities do
    List.Add(Ability);
  if Minutes = 0 then
    Minutes := Env('API_TOKEN_EXPIRATION', 0);
  Row := Pairs(['tokenable_type', User.Info.MorphType, 'tokenable_id', User.Key.AsString, 'name',
    Name, 'token', ToHex(Sha256(Secret)), 'abilities', ToJson(List), 'created_at', Now,
    'updated_at', Now]);
  if Minutes > 0 then
    Row['expires_at'] := IncMinute(Now, Minutes);
  { The number finds the row, and only the rest is a secret. }
  Result := IntToStr(Table(TableName).Core.Insert(Row)) + '|' + Secret;
end;

class function Tokens.Make(User: TModel; const Name: string): string;
begin
  Result := Make(User, Name, ['*']);
end;

class function Tokens.ListOf(User: TModel): TAccessTokens;
var
  Row: TRow;
begin
  Result := nil;
  for Row in RowsOf(User).OrderBy('id').Get do
  begin
    SetLength(Result, Length(Result) + 1);
    Result[High(Result)] := TokenOf(Row);
  end;
end;

class function Tokens.Revoke(User: TModel; Id: Int64): Boolean;
begin
  Result := RowsOf(User).Where('id', Id).Delete > 0;
end;

class function Tokens.RevokeAll(User: TModel): Integer;
begin
  Result := RowsOf(User).Delete;
end;

class function Tokens.Current: TAccessToken;
begin
  Result := nil;
  if CurrentRequest <> nil then
    Result := TAccessToken(CurrentRequest.Token);
end;

class function Tokens.Can(const Ability: string): Boolean;
begin
  if Current <> nil then
    Result := Current.Can(Ability)
  else
    Result := Auth.Check;
end;

class function Tokens.UserOf(const Text: string; out Token: TAccessToken): TModel;
var
  Row: TRow;
  Id: Int64;
  Bar: Integer;
begin
  Result := nil;
  Token := nil;
  Bar := Pos('|', Text);
  if not TryStrToInt64(Copy(Text, 1, Bar - 1), Id) then Exit;
  Row := Table(TableName).Where('id', Id).First;
  if (Row = nil) or not SameSecret(Row['token'].AsString,
    ToHex(Sha256(Copy(Text, Bar + 1, MaxInt)))) then Exit;
  if not Row['expires_at'].IsNull and (Row['expires_at'].AsDateTime <= Now) then Exit;
  if Auth.UserClass = nil then
    raise EParavel.Create('Auth.UseModel has to name the class of the users.');
  if Row['tokenable_type'].AsString <> Auth.UserClass.Info.MorphType then Exit;
  Result := Auth.FindBy(Auth.UserClass.Info.KeyName, Row['tokenable_id'].AsString);
  if Result = nil then Exit;
  Token := TokenOf(Row);
  { Once in a minute is enough, as every write takes time. }
  if Row['last_used_at'].IsNull or (SecondsBetween(Now, Row['last_used_at'].AsDateTime) >= 60) then
    Table(TableName).Where('id', Id).Core.Update(Pairs(['last_used_at', Now]));
end;

{ auth.token }
function OnlyTokens(Request: TRequest; const Next: TNext): TResponse;
var
  Token: TAccessToken;
  User: TModel;
begin
  if Request.BearerToken <> '' then
  begin
    { A wrong token is an error, also for somebody who has logged in. }
    User := Tokens.UserOf(Request.BearerToken, Token);
    Auth.SetUser(User);
    Request.Token := Token;
  end;
  if Request.User = nil then
    Exit(AskForLogin(Request));
  Result := Next.Call(Request);
end;

{ abilities:a,b needs all of them, and ability:a,b one. }
function AllAbilities(Request: TRequest; const Next: TNext): TResponse;
var
  Ability: string;
begin
  if Request.User = nil then
    Exit(AskForLogin(Request));
  for Ability in Next.Args do
    if not Tokens.Can(Trim(Ability)) then
      raise EHttp.Create(403, 'The token may not do this.');
  Result := Next.Call(Request);
end;

function OneAbility(Request: TRequest; const Next: TNext): TResponse;
var
  Ability: string;
begin
  if Request.User = nil then
    Exit(AskForLogin(Request));
  for Ability in Next.Args do
    if Tokens.Can(Trim(Ability)) then
      Exit(Next.Call(Request));
  raise EHttp.Create(403, 'The token may not do this.');
end;

procedure PruneTokens(const Args: TStringArray);
var
  Hours: Integer;
begin
  Hours := StrToIntDef(Option(Args, 'hours', '24'), 24);
  Say(Format('%d tokens deleted.', [Table(TableName).Where('expires_at', '<',
    IncHour(Now, -Hours)).Delete]));
end;

initialization
  RegisterMiddleware('auth.token', OnlyTokens);
  RegisterMiddleware('abilities', AllAbilities);
  RegisterMiddleware('ability', OneAbility);
  RegisterCommand('tokens:prune', 'Delete tokens that are over: --hours=24', PruneTokens);
end.
