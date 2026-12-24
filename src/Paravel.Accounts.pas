(* Two things that need a mail: a new password for somebody who has forgotten the old one, and
  the proof that an address belongs to somebody.

  A new password. Password.CreateTable in a migration makes the table password_reset_tokens.
  The route of the page with the form is called password.reset:

    Route.Get('/reset-password/{token}', ShowForm).Name('password.reset');

    // The form that asks for the address
    Password.SendResetLink(Request['email'].AsString);
    // The form with the new password
    case Password.Reset(Request['email'].AsString, Request['token'].AsString, NewPassword) of
      psReset: Exit(RedirectRoute('login'));

  Tell the visitor the same for each result of SendResetLink. Otherwise anybody can find out
  who has an account.

  The proof of an address. The table of the users needs the column email_verified_at.

    EmailVerification.Send(User) mails a link to the route verification.verify, which has the
    parameters id and hash and the middleware auth and signed. Its handler calls
    EmailVerification.Fulfill(Request). The middleware verified lets only those pass who have
    done that, and leads others to the route verification.notice.

  The texts are in English unless the program has the views mail/reset-password.blade.html
  and mail/verify-email.blade.html, which get $url, $user and $minutes. The subjects are
  MAIL_RESET_SUBJECT and MAIL_VERIFY_SUBJECT. *)
unit Paravel.Accounts;

{$mode delphi}{$H+}

interface

uses
  SysUtils, Paravel.Support, Paravel.Model, Paravel.Http;

type
  TPasswordStatus = (
    { The mail is on its way. }
    psSent,
    { The password is changed. }
    psReset,
    { The last mail was less than a minute ago. }
    psThrottled,
    psUnknownUser,
    { Wrong, used already, or older than an hour }
    psInvalidToken);

  Password = class
  public
    class function SendResetLink(const Email: string): TPasswordStatus; static;
    { Sets the password, and ends all logins that were remembered }
    class function Reset(const Email, Token, NewPassword: string): TPasswordStatus; static;
    { For a mail of the program's own. The old token is worth nothing after it. }
    class function CreateToken(User: TModel): string; static;
    class function TokenExists(User: TModel; const Token: string): Boolean; static;
    { For a migration }
    class procedure CreateTable; static;
    class procedure DropTable; static;
  end;

  EmailVerification = class
  public
    class procedure Send(User: TModel); static;
    class function LinkFor(User: TModel): string; static;
    class function HasVerified(User: TModel): Boolean; static;
    { For the route of the link. False when it is for somebody else }
    class function Fulfill(Request: TRequest): Boolean; static;
  end;

implementation

uses
  DateUtils, Paravel.Crypto, Paravel.Database, Paravel.Auth, Paravel.Routing, Paravel.View,
  Paravel.Mail;

type
  TAccountMail = class(TMailable)
  private
    FView, FTitle, FText, FButton, FUrl: string;
    FUser: TModel;
    FMinutes: Integer;
  protected
    procedure Build; override;
  end;

procedure TAccountMail.Build;
begin
  Subject := FTitle;
  if ViewExists(FView) then
  begin
    View(FView, ['url', FUrl, 'user', FUser, 'minutes', FMinutes]);
    Exit;
  end;
  Html('<div style="font:16px/1.6 system-ui,sans-serif;max-width:36rem;margin:0 auto;padding:2rem">' +
    '<p>' + EscapeHtml(FText) + '</p><p><a href="' + EscapeHtml(FUrl) + '" style="display:' +
    'inline-block;padding:.6rem 1.2rem;border-radius:.4rem;background:#18181b;color:#fff;' +
    'text-decoration:none">' + EscapeHtml(FButton) + '</a></p><p>' +
    EscapeHtml(Format('The link works for %d minutes. If you did not ask for it, you need not ' +
    'do anything.', [FMinutes])) + '</p></div>');
  Plain(FText + #13#10#13#10 + FUrl + #13#10#13#10 + Format('The link works for %d minutes.',
    [FMinutes]));
end;

function ExpireMinutes: Integer;
begin
  Result := Env('AUTH_PASSWORD_RESET_EXPIRE', 60);
end;

function VerifyMinutes: Integer;
begin
  Result := Env('AUTH_VERIFICATION_EXPIRE', 60);
end;

function UserByEmail(const Email: string): TModel;
begin
  Result := Auth.FindBy('email', Email);
end;

{ Password }

class procedure Password.CreateTable;
begin
  with Schema.CreateTable('password_reset_tokens') do
  begin
    Str('email').Primary;
    Str('token');
    Timestamp('created_at').Nullable;
  end;
end;

class procedure Password.DropTable;
begin
  Schema.DropIfExists('password_reset_tokens');
end;

class function Password.CreateToken(User: TModel): string;
begin
  Result := RandomToken(32);
  DB.Statement('delete from `password_reset_tokens` where `email` = ?', [User['email']]);
  { Who can read the table must not be able to use it. The token is long and random, so a
    fast hash is enough. }
  DB.Statement('insert into `password_reset_tokens` (`email`, `token`, `created_at`) values (?, ?, ?)',
    [User['email'], ToHex(Sha256(Result)), Now]);
end;

class function Password.TokenExists(User: TModel; const Token: string): Boolean;
var
  Rows: TDataArray;
begin
  Rows := DB.Select('select * from `password_reset_tokens` where `email` = ?', [User['email']]);
  Result := (Rows <> nil) and SameSecret(Rows[0]['token'].AsString, ToHex(Sha256(Token))) and
    (IncMinute(Rows[0]['created_at'].AsDateTime, ExpireMinutes) > Now);
end;

class function Password.SendResetLink(const Email: string): TPasswordStatus;
var
  User: TModel;
  Rows: TDataArray;
  Message: TAccountMail;
begin
  User := UserByEmail(Email);
  if User = nil then Exit(psUnknownUser);
  Rows := DB.Select('select * from `password_reset_tokens` where `email` = ?', [User['email']]);
  if (Rows <> nil) and (IncSecond(Rows[0]['created_at'].AsDateTime,
    Env('AUTH_PASSWORD_RESET_THROTTLE', 60)) > Now) then
    Exit(psThrottled);
  Message := TAccountMail.Create;
  Message.FView := 'mail.reset-password';
  Message.FTitle := Env('MAIL_RESET_SUBJECT', 'Reset your password');
  Message.FText := 'Somebody asked for a new password for your account.';
  Message.FButton := 'Reset password';
  Message.FMinutes := ExpireMinutes;
  Message.FUser := User;
  Message.FUrl := MailAddress(RouteUrl('password.reset', Pairs(['token', CreateToken(User), 'email',
    User['email']])));
  Mail.QueueTo(User, Message);
  Result := psSent;
end;

class function Password.Reset(const Email, Token, NewPassword: string): TPasswordStatus;
var
  User: TModel;
begin
  User := UserByEmail(Email);
  if User = nil then Exit(psUnknownUser);
  if (NewPassword = '') or not TokenExists(User, Token) then Exit(psInvalidToken);
  Auth.ChangePassword(User, NewPassword);
  DB.Statement('delete from `password_reset_tokens` where `email` = ?', [User['email']]);
  Result := psReset;
end;

{ EmailVerification }

{ Another address needs another link. }
function HashOfEmail(User: TModel): string;
begin
  Result := ToHex(Sha256(User['email'].AsString));
end;

class function EmailVerification.LinkFor(User: TModel): string;
begin
  Result := MailAddress(SignedUrl('verification.verify', [Pairs(['id', User.Key, 'hash',
    HashOfEmail(User)])], VerifyMinutes));
end;

class procedure EmailVerification.Send(User: TModel);
var
  Message: TAccountMail;
begin
  if HasVerified(User) then Exit;
  Message := TAccountMail.Create;
  Message.FView := 'mail.verify-email';
  Message.FTitle := Env('MAIL_VERIFY_SUBJECT', 'Confirm your email address');
  Message.FText := 'Please confirm that this address belongs to you.';
  Message.FButton := 'Confirm address';
  Message.FMinutes := VerifyMinutes;
  Message.FUser := User;
  Message.FUrl := LinkFor(User);
  Mail.QueueTo(User, Message);
end;

class function EmailVerification.HasVerified(User: TModel): Boolean;
begin
  Result := not User['email_verified_at'].IsNull and (User['email_verified_at'].AsString <> '');
end;

class function EmailVerification.Fulfill(Request: TRequest): Boolean;
var
  User: TModel;
begin
  User := Request.User;
  Result := (User <> nil) and (User.Key.AsString = Request.Params['id'].AsString) and
    SameSecret(HashOfEmail(User), Request.Params['hash'].AsString);
  if not Result or HasVerified(User) then Exit;
  User['email_verified_at'] := Now;
  Table(User.Info.TableName).Where(User.Info.KeyName, User.Key).Update(['email_verified_at', Now]);
end;

function OnlyVerified(Request: TRequest; const Next: TNext): TResponse;
begin
  if Request.User = nil then
    Exit(AskForLogin(Request));
  if EmailVerification.HasVerified(Request.User) then
    Exit(Next.Call(Request));
  if Request.WantsJson then
    raise EHttp.Create(403, 'Your email address is not verified.');
  Result := RedirectRoute('verification.notice');
end;

initialization
  RegisterMiddleware('verified', OnlyVerified);
end.
