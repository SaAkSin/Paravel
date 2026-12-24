{ A message to somebody that can take several ways at once: a mail, a row that the page shows
  under a bell, or a message in Slack. A notification is a class:

    type
      TInvoicePaid = class(TNotification)
      public
        Invoice: TInvoice;
      protected
        function Via(const Receiver: TData): TStringArray; override;
        function ToMail(const Receiver: TData): TMailable; override;
        function ToDatabase(const Receiver: TData): TData; override;
      end;

    function TInvoicePaid.Via(const Receiver: TData): TStringArray;
    begin
      Result := ['mail', 'database'];
    end;

    function TInvoicePaid.ToMail(const Receiver: TData): TMailable;
    begin
      Result := MailLines.Title('Invoice paid').Line('Thank you.').Action('Show it', Url);
    end;

    Notify.Send(User, Notification);     // now
    Notify.Queue(Users, Notification);   // by a job, one for each receiver and way

  Everything is written before it goes into the queue, so the jobs need no models. The rows for
  the page are in the table that Notify.CreateTable makes in a migration. }
unit Paravel.Notifications;

{$mode delphi}{$H+}

interface

uses
  SysUtils, Paravel.Support, Paravel.Model, Paravel.Mail;

type
  { A mail of some lines and a button, for which nobody has to write a view. With a view
    mail.notification, that one is taken. It gets title, greeting, intro, action_text,
    action_url, outro and is_error. }
  TMailLines = class(TMailable)
  private
    FGreeting, FActionText, FActionUrl: string;
    FIntro, FOutro: TStringArray;
    FError: Boolean;
  protected
    procedure Build; override;
  public
    function Title(const Text: string): TMailLines;
    function Greeting(const Text: string): TMailLines;
    { Above the button, or below it when Action was called before }
    function Line(const Text: string): TMailLines;
    function Action(const Text, Url: string): TMailLines;
    { A red button }
    function IsError: TMailLines;
  end;

  { A message for Slack, made of its blocks }
  TSlackMessage = class(TDataObject)
  private
    FText, FChannel: string;
    FBlocks: TData;
  public
    constructor Create; override;
    { What a phone shows when the message comes, and the whole message without any block }
    function Text(const Text: string): TSlackMessage;
    { Only with a token. A webhook has a channel of its own. }
    function ToChannel(const Channel: string): TSlackMessage;
    function Header(const Text: string): TSlackMessage;
    { With the marks of Slack: *bold*, _italic_, <https://...|a link> }
    function Section(const Markdown: string): TSlackMessage;
    { Names and values in turn, in two columns }
    function Fields(const Values: array of string): TSlackMessage;
    { Small grey text }
    function Context(const Markdown: string): TSlackMessage;
    function Divider: TSlackMessage;
    function Button(const Text, Url: string): TSlackMessage;
    { Any other block, as Slack describes it }
    function Block(const Data: TData): TSlackMessage;
    { What is sent }
    function ToData: TData; override;
  end;

  TNotification = class(TDataObject)
  private
    FLocale: string;
  protected
    { The ways that it takes: mail, database, slack, broadcast or one of RegisterChannel }
    function Via(const Receiver: TData): TStringArray; virtual; abstract;
    function ToMail(const Receiver: TData): TMailable; virtual;
    { A map }
    function ToDatabase(const Receiver: TData): TData; virtual;
    { What a browser gets at once, in the private channel user.5 for the user 5. See
      Paravel.Broadcast. Without it, ToDatabase }
    function ToBroadcast(const Receiver: TData): TData; virtual;
    function ToSlack(const Receiver: TData): TSlackMessage; virtual;
    { For the channels of RegisterChannel }
    function ToChannel(const Channel: string; const Receiver: TData): TData; virtual;
    { Where a channel finds the receiver. Without it: the column email for a mail, and the column
      slack_route for Slack, if there is one. NULL leaves the channel out. }
    function RouteFor(const Channel: string; const Receiver: TData): TData; virtual;
    { The last chance to leave it out }
    function ShouldSend(const Channel: string; const Receiver: TData): Boolean; virtual;
  public
    { The language in which it is written. '' for that of the request }
    property Locale: string read FLocale write FLocale;
  end;
  TNotificationClass = class of TNotification;

  { A row of the table }
  TNote = class(TDataObject)
  private
    FId, FKind: string;
    FData, FReadAt, FCreatedAt: TData;
  public
    function IsRead: Boolean;
    procedure MarkAsRead;
    procedure MarkAsUnread;
    procedure Delete;
    function ToData: TData; override;
    function GetMember(const Name: string; out Value: TData): Boolean; override;
    property Id: string read FId;
    { The name of its class }
    property Kind: string read FKind;
    property Data: TData read FData;
    { NULL when nobody has read it }
    property ReadAt: TData read FReadAt;
    property CreatedAt: TData read FCreatedAt;
  end;
  TNotes = array of TNote;

  Notify = class
  public
    { Receiver is a user, or a list of them. }
    class procedure Send(const Receiver: TData; Notification: TNotification); static;
    class procedure Queue(const Receiver: TData; Notification: TNotification); static;
    class procedure Later(Seconds: Integer; const Receiver: TData; Notification: TNotification);
      static;
    { To somebody without an account. Channels and addresses in turn:
      Notify.Route(['mail', 'kim@example.com', 'slack', '#sales'], Notification) }
    class procedure Route(const Addresses: array of TData; Notification: TNotification); static;

    { The rows of a user, the newest first }
    class function ListOf(User: TModel; Limit: Integer = 50): TNotes; static;
    class function UnreadOf(User: TModel; Limit: Integer = 50): TNotes; static;
    class function CountUnread(User: TModel): Integer; static;
    { Only a row of this user. nil when there is none }
    class function Find(User: TModel; const Id: string): TNote; static;
    class procedure MarkAllAsRead(User: TModel); static;
    { The table notifications, for a migration }
    class procedure CreateTable; static;
    class procedure DropTable; static;

    { For tests: they are written, but nothing is sent. }
    class procedure Fake; static;
    { Maps with notification, channel, to, content and queued. to is an address, or the kind and
      the key of a model, such as user:5. }
    class function Sent: TData; static;
    class procedure StopFaking; static;
  end;

  { Address is what RouteFor said, and Content what ToChannel said. }
  TNotifyChannel = procedure(const Address, Content: TData);

{ For Result := MailLines.Line('...') }
function MailLines: TMailLines;
function SlackMessage: TSlackMessage;
{ Another way for notifications, such as an SMS }
procedure RegisterChannel(const Name: string; Channel: TNotifyChannel);

implementation

uses
  StrUtils, Paravel.Broadcast, Paravel.Database, Paravel.Queue, Paravel.HttpClient, Paravel.Lang, Paravel.View;

type
  TNamedChannel = record
    Name: string;
    Channel: TNotifyChannel;
  end;

  { One way of one notification. Mails are jobs already. }
  TSendNotification = class(TJob)
  private
    FNotification, FChannel, FAddress, FContent: string;
  public
    procedure Handle; override;
  published
    property Notification: string read FNotification write FNotification;
    property Channel: string read FChannel write FChannel;
    property Address: string read FAddress write FAddress;
    property Content: string read FContent write FContent;
  end;

  { Somebody of Notify.Route }
  TNobody = class(TDataObject)
  private
    FAddresses: TData;
  public
    function GetMember(const Name: string; out Value: TData): Boolean; override;
  end;

var
  Channels: array of TNamedChannel;
  Faking: Boolean = False;
  FakeSent: TStringArray;
  Lock: TRTLCriticalSection;

function MailLines: TMailLines;
begin
  Result := TMailLines.Create;
end;

function SlackMessage: TSlackMessage;
begin
  Result := TSlackMessage.Create;
end;

procedure RegisterChannel(const Name: string; Channel: TNotifyChannel);
begin
  SetLength(Channels, Length(Channels) + 1);
  Channels[High(Channels)].Name := Name;
  Channels[High(Channels)].Channel := Channel;
end;

{ TMailLines }

procedure AddTo(var List: TStringArray; const Text: string);
begin
  SetLength(List, Length(List) + 1);
  List[High(List)] := Text;
end;

function ListOfTexts(const Texts: TStringArray): TData;
var
  Text: string;
begin
  Result := TData.List;
  for Text in Texts do
    Result.Add(Text);
end;

function TMailLines.Title(const Text: string): TMailLines;
begin
  Subject := Text;
  Result := Self;
end;

function TMailLines.Greeting(const Text: string): TMailLines;
begin
  FGreeting := Text;
  Result := Self;
end;

function TMailLines.Line(const Text: string): TMailLines;
begin
  if FActionUrl = '' then
    AddTo(FIntro, Text)
  else
    AddTo(FOutro, Text);
  Result := Self;
end;

function TMailLines.Action(const Text, Url: string): TMailLines;
begin
  FActionText := Text;
  FActionUrl := Url;
  Result := Self;
end;

function TMailLines.IsError: TMailLines;
begin
  FError := True;
  Result := Self;
end;

procedure TMailLines.Build;
const
  EndLine = #13#10;
var
  Page, Text, Line: string;

  procedure AddLines(const Lines: TStringArray);
  var
    Line: string;
  begin
    for Line in Lines do
    begin
      Page := Page + '<p>' + EscapeHtml(Line) + '</p>';
      Text := Text + Line + EndLine + EndLine;
    end;
  end;

begin
  Page := '';
  Text := '';
  if FGreeting <> '' then
    AddLines([FGreeting]);
  AddLines(FIntro);
  if FActionUrl <> '' then
  begin
    Page := Page + '<p><a href="' + EscapeHtml(FActionUrl) + '" style="display:inline-block;' +
      'padding:.6rem 1.2rem;border-radius:.4rem;background:' + IfThen(FError, '#b91c1c', '#18181b') +
      ';color:#fff;text-decoration:none">' + EscapeHtml(FActionText) + '</a></p>';
    Line := FActionText + ': ' + FActionUrl;
    Text := Text + Line + EndLine + EndLine;
  end;
  AddLines(FOutro);
  Plain(TrimRight(Text) + EndLine);
  if ViewExists('mail.notification') then
    View('mail.notification', ['title', Subject, 'greeting', FGreeting, 'intro',
      ListOfTexts(FIntro), 'action_text', FActionText, 'action_url', FActionUrl, 'outro',
      ListOfTexts(FOutro), 'is_error', FError])
  else
    Html('<div style="font:16px/1.6 system-ui,sans-serif;max-width:36rem;margin:0 auto;' +
      'padding:2rem">' + Page + '</div>');
end;

{ TSlackMessage }

constructor TSlackMessage.Create;
begin
  inherited Create;
  FBlocks := TData.List;
end;

function SlackText(const Kind, Text: string): TData;
begin
  Result := Pairs(['type', Kind, 'text', Text]);
end;

function TSlackMessage.Text(const Text: string): TSlackMessage;
begin
  FText := Text;
  Result := Self;
end;

function TSlackMessage.ToChannel(const Channel: string): TSlackMessage;
begin
  FChannel := Channel;
  Result := Self;
end;

function TSlackMessage.Block(const Data: TData): TSlackMessage;
begin
  FBlocks.Add(Data);
  Result := Self;
end;

function TSlackMessage.Header(const Text: string): TSlackMessage;
begin
  Result := Block(Pairs(['type', 'header', 'text', SlackText('plain_text', Text)]));
end;

function TSlackMessage.Section(const Markdown: string): TSlackMessage;
begin
  Result := Block(Pairs(['type', 'section', 'text', SlackText('mrkdwn', Markdown)]));
end;

function TSlackMessage.Fields(const Values: array of string): TSlackMessage;
var
  List: TData;
  I: Integer;
begin
  List := TData.List;
  for I := 0 to High(Values) div 2 do
    List.Add(SlackText('mrkdwn', '*' + Values[I * 2] + '*'#10 + Values[I * 2 + 1]));
  Result := Block(Pairs(['type', 'section', 'fields', List]));
end;

function TSlackMessage.Context(const Markdown: string): TSlackMessage;
var
  List: TData;
begin
  List := TData.List;
  List.Add(SlackText('mrkdwn', Markdown));
  Result := Block(Pairs(['type', 'context', 'elements', List]));
end;

function TSlackMessage.Divider: TSlackMessage;
begin
  Result := Block(Pairs(['type', 'divider']));
end;

function TSlackMessage.Button(const Text, Url: string): TSlackMessage;
var
  List: TData;
begin
  List := TData.List;
  List.Add(Pairs(['type', 'button', 'text', SlackText('plain_text', Text), 'url', Url]));
  Result := Block(Pairs(['type', 'actions', 'elements', List]));
end;

function TSlackMessage.ToData: TData;
begin
  Result := TData.Map;
  Result['text'] := FText;
  if FChannel <> '' then
    Result['channel'] := FChannel;
  if FBlocks.Count > 0 then
    Result['blocks'] := FBlocks;
end;

{ TNotification }

function ModelOf(const Receiver: TData): TModel;
begin
  Result := nil;
  if (Receiver.Kind = dkObject) and (Receiver.AsObject is TModel) then
    Result := TModel(Receiver.AsObject);
end;

procedure Missing(Notification: TNotification; const Method: string);
begin
  raise EParavel.CreateFmt('%s needs a function %s for what Via says.', [Notification.ClassName,
    Method]);
end;

function TNotification.ToMail(const Receiver: TData): TMailable;
begin
  Result := nil;
  Missing(Self, 'ToMail');
end;

function TNotification.ToDatabase(const Receiver: TData): TData;
begin
  Result := TData.Null;
  Missing(Self, 'ToDatabase');
end;

function TNotification.ToBroadcast(const Receiver: TData): TData;
begin
  Result := ToDatabase(Receiver);
end;

function TNotification.ToSlack(const Receiver: TData): TSlackMessage;
begin
  Result := nil;
  Missing(Self, 'ToSlack');
end;

function TNotification.ToChannel(const Channel: string; const Receiver: TData): TData;
begin
  Result := TData.Null;
  Missing(Self, 'ToChannel');
end;

function TNotification.RouteFor(const Channel: string; const Receiver: TData): TData;
var
  Model: TModel;
begin
  Result := TData.Null;
  Model := ModelOf(Receiver);
  if (Receiver.Kind = dkObject) and (Receiver.AsObject is TNobody) then
    Result := TNobody(Receiver.AsObject).FAddresses[Channel]
  else if Channel = 'mail' then
    Result := Receiver
  else if Model = nil then
    Exit
  else if (Channel = 'database') or (Channel = 'broadcast') then
    { As a text, so that it can go into the queue }
    Result := Model.Info.MorphType + ':' + Model.Key.AsString
  else if (Channel = 'slack') and (Model.Info.IndexOf('slack_route') < 0) then
    { The one from .env }
    Result := ''
  else if Model.Info.IndexOf(Channel + '_route') >= 0 then
    Result := Model[Channel + '_route'];
end;

function TNotification.ShouldSend(const Channel: string; const Receiver: TData): Boolean;
begin
  Result := True;
end;

function TNobody.GetMember(const Name: string; out Value: TData): Boolean;
begin
  Result := FAddresses.Has(Name);
  if Result then
    Value := FAddresses[Name];
end;

{ The channels }

procedure SplitOwner(const Address: TData; out Kind, Key: string);
var
  Text: string;
begin
  Text := Address.AsString;
  Kind := Copy(Text, 1, Pos(':', Text) - 1);
  Key := Copy(Text, Pos(':', Text) + 1, Length(Text));
end;

procedure ToTable(const Kind: string; const Address, Content: TData);
var
  Owner, Key: string;
begin
  SplitOwner(Address, Owner, Key);
  DB.Statement('insert into `notifications` (`id`, `type`, `notifiable_type`, `notifiable_id`, ' +
    '`data`, `created_at`) values (?, ?, ?, ?, ?, ?)', [RandomToken(16), Kind, Owner, Key,
    ToJson(Content), Now]);
end;

{ An address with https:// is a webhook, anything else a channel. '' takes what is in .env. }
procedure ToSlackServer(const Address, Content: TData);
var
  Target: string;
  Answer: IHttpResponse;
begin
  Target := Address.AsString;
  if Target = '' then
    Target := Env('SLACK_WEBHOOK_URL', '');
  if StartsText('https://', Target) then
  begin
    Content.Remove('channel');
    Http.Request.WithBody(ToJson(Content), 'application/json').Send('POST', Target).Throw;
    Exit;
  end;
  if Env('SLACK_BOT_TOKEN', '') = '' then
    raise EParavel.Create('Slack needs SLACK_WEBHOOK_URL or SLACK_BOT_TOKEN in .env.');
  if Address.AsString <> '' then
    Content['channel'] := Address
  else if not Content.Has('channel') then
    Content['channel'] := Env('SLACK_CHANNEL', '');
  Answer := Http.WithToken(Env('SLACK_BOT_TOKEN', '')).WithBody(ToJson(Content),
    'application/json; charset=utf-8').Send('POST', 'https://slack.com/api/chat.postMessage');
  Answer.Throw;
  { It says 200 for an error as well. }
  if not Answer.Json('ok').AsBoolean then
    raise EParavel.Create('Slack did not take the message: ' + Answer.Json('error').AsString);
end;

{ As Laravel names it, so that Echo.private('user.5').notification(...) hears it }
procedure ToBrowsers(const Kind: string; const Address, Content: TData);
var
  Owner, Key: string;
  Data: TData;
begin
  SplitOwner(Address, Owner, Key);
  Data := TData.Map;
  if Content.Kind = dkMap then
    Data := Content.Copy;
  Data['id'] := RandomToken(16);
  Data['type'] := Kind;
  Broadcast.Send([PrivateChannel(Owner + '.' + Key)],
    'Illuminate\Notifications\Events\BroadcastNotificationCreated', Data);
end;

procedure Deliver(const Kind, Channel: string; const Address, Content: TData);
var
  I: Integer;
begin
  if Channel = 'database' then
    ToTable(Kind, Address, Content)
  else if Channel = 'broadcast' then
    ToBrowsers(Kind, Address, Content)
  else if Channel = 'slack' then
    ToSlackServer(Address, Content)
  else
  begin
    for I := High(Channels) downto 0 do
      if Channels[I].Name = Channel then
      begin
        Channels[I].Channel(Address, Content);
        Exit;
      end;
    raise EParavel.CreateFmt('There is no channel "%s" for notifications. RegisterChannel makes ' +
      'one.', [Channel]);
  end;
end;

procedure TSendNotification.Handle;
begin
  Deliver(Notification, Channel, ParseJson(Address), ParseJson(Content));
end;

{ Notify }

procedure Remember(Notification: TNotification; const Channel: string; const Receiver, Address,
  Content: TData; Queued: Boolean);
var
  Data: TData;
begin
  Data := TData.Map;
  Data['notification'] := Notification.ClassName;
  Data['channel'] := Channel;
  if ModelOf(Receiver) <> nil then
    Data['to'] := ModelOf(Receiver).Info.MorphType + ':' + ModelOf(Receiver).Key.AsString
  else
    Data['to'] := Address;
  Data['content'] := Content;
  Data['queued'] := Queued;
  EnterCriticalSection(Lock);
  try
    AddTo(FakeSent, ToJson(Data));
  finally
    LeaveCriticalSection(Lock);
  end;
end;

{ Seconds is -1 for now. }
procedure SendOne(const Receiver: TData; Notification: TNotification; Seconds: Integer);
var
  Channel: string;
  Address, Content: TData;
  Mailable: TMailable;
  Slack: TSlackMessage;
  Job: TSendNotification;
begin
  for Channel in Notification.Via(Receiver) do
  begin
    Address := Notification.RouteFor(Channel, Receiver);
    if Address.IsNull or not Notification.ShouldSend(Channel, Receiver) then Continue;
    if Channel = 'mail' then
    begin
      Mailable := Notification.ToMail(Receiver);
      if Faking then
        Remember(Notification, Channel, Receiver, Address, Pairs(['subject', Mailable.Subject]),
          Seconds >= 0)
      else if Seconds < 0 then
        Mail.SendTo(Address, Mailable)
      else
        Mail.LaterTo(Seconds, Address, Mailable);
      Continue;
    end;
    if Channel = 'database' then
      Content := Notification.ToDatabase(Receiver)
    else if Channel = 'broadcast' then
      Content := Notification.ToBroadcast(Receiver)
    else if Channel = 'slack' then
    begin
      Slack := Notification.ToSlack(Receiver);
      Content := Slack.ToData;
    end
    else
      Content := Notification.ToChannel(Channel, Receiver);
    if Faking then
      Remember(Notification, Channel, Receiver, Address, Content, Seconds >= 0)
    else if Seconds < 0 then
      { The same way through a text as in the queue }
      Deliver(Notification.ClassName, Channel, ParseJson(ToJson(Address)),
        ParseJson(ToJson(Content)))
    else
    begin
      Job := TSendNotification.Create;
      Job.Notification := Notification.ClassName;
      Job.Channel := Channel;
      Job.Address := ToJson(Address);
      Job.Content := ToJson(Content);
      Paravel.Queue.Queue.Later(Seconds, Job);
    end;
  end;
end;

procedure SendAll(const Receiver: TData; Notification: TNotification; Seconds: Integer);
var
  I: Integer;
begin
  if Receiver.Kind = dkList then
    for I := 0 to Receiver.Count - 1 do
      SendAll(Receiver.At(I), Notification, Seconds)
  else if (Receiver.Kind = dkObject) and (Receiver.AsObject is TModelList) then
    for I := 0 to TModelList(Receiver.AsObject).Count - 1 do
      SendOne(TModelList(Receiver.AsObject).Models[I], Notification, Seconds)
  else if (Receiver.Kind = dkObject) and ((Receiver.AsObject is TModel) or
    (Receiver.AsObject is TNobody)) then
    SendOne(Receiver, Notification, Seconds)
  else
    raise EParavel.Create('A notification goes to models. Notify.Route is for an address.');
end;

procedure SendIn(const Receiver: TData; Notification: TNotification; Seconds: Integer);
var
  Before: string;
begin
  Before := Lang.Locale;
  if Notification.Locale <> '' then
    Lang.SetLocale(Notification.Locale);
  try
    SendAll(Receiver, Notification, Seconds);
  finally
    if Notification.Locale <> '' then
      Lang.SetLocale(Before);
  end;
end;

class procedure Notify.Send(const Receiver: TData; Notification: TNotification);
begin
  SendIn(Receiver, Notification, -1);
end;

class procedure Notify.Later(Seconds: Integer; const Receiver: TData; Notification: TNotification);
begin
  SendIn(Receiver, Notification, Seconds);
end;

class procedure Notify.Queue(const Receiver: TData; Notification: TNotification);
begin
  Later(0, Receiver, Notification);
end;

class procedure Notify.Route(const Addresses: array of TData; Notification: TNotification);
var
  Nobody: TNobody;
begin
  Nobody := TNobody.Create;
  Nobody.FAddresses := Pairs(Addresses);
  SendIn(Nobody, Notification, -1);
end;

{ The rows }

function NoteOf(const Row: TData): TNote;
begin
  Result := TNote.Create;
  Result.FId := Row['id'].AsString;
  Result.FKind := Row['type'].AsString;
  Result.FData := ParseJson(Row['data'].AsString);
  Result.FReadAt := Row['read_at'];
  Result.FCreatedAt := Row['created_at'];
end;

function NotesOf(User: TModel; const Condition: string; const More: array of TData;
  Limit: Integer): TNotes;
var
  Rows: TDataArray;
  Values: TDataArray;
  I: Integer;
begin
  Values := [User.Info.MorphType, User.Key.AsString];
  for I := 0 to High(More) do
    Values := Concat(Values, [More[I]]);
  Rows := DB.Select('select * from `notifications` where `notifiable_type` = ? and ' +
    '`notifiable_id` = ?' + Condition + ' order by `number` desc limit ' + IntToStr(Limit), Values);
  Result := nil;
  SetLength(Result, Length(Rows));
  for I := 0 to High(Rows) do
    Result[I] := NoteOf(Rows[I]);
end;

class function Notify.ListOf(User: TModel; Limit: Integer): TNotes;
begin
  Result := NotesOf(User, '', [], Limit);
end;

class function Notify.UnreadOf(User: TModel; Limit: Integer): TNotes;
begin
  Result := NotesOf(User, ' and `read_at` is null', [], Limit);
end;

class function Notify.CountUnread(User: TModel): Integer;
begin
  Result := DB.Select('select count(*) as total from `notifications` where `notifiable_type` = ? ' +
    'and `notifiable_id` = ? and `read_at` is null', [User.Info.MorphType,
    User.Key.AsString])[0]['total'].AsInteger;
end;

class function Notify.Find(User: TModel; const Id: string): TNote;
var
  Notes: TNotes;
begin
  Result := nil;
  Notes := NotesOf(User, ' and `id` = ?', [Id], 1);
  if Notes <> nil then
    Result := Notes[0];
end;

class procedure Notify.MarkAllAsRead(User: TModel);
begin
  DB.Statement('update `notifications` set `read_at` = ? where `notifiable_type` = ? and ' +
    '`notifiable_id` = ? and `read_at` is null', [Now, User.Info.MorphType, User.Key.AsString]);
end;

class procedure Notify.CreateTable;
begin
  with Schema.CreateTable('notifications') do
  begin
    { For the order. Several can come in the same second. }
    Id('number');
    Str('id').Unique;
    Str('type');
    Str('notifiable_type');
    Str('notifiable_id');
    LongText('data');
    Timestamp('read_at').Nullable;
    Timestamp('created_at').Nullable;
    Index(['notifiable_type', 'notifiable_id']);
  end;
end;

class procedure Notify.DropTable;
begin
  Schema.DropIfExists('notifications');
end;

class procedure Notify.Fake;
begin
  Faking := True;
  FakeSent := nil;
end;

class function Notify.Sent: TData;
var
  I: Integer;
begin
  Result := TData.List;
  for I := 0 to High(FakeSent) do
    Result.Add(ParseJson(FakeSent[I]));
end;

class procedure Notify.StopFaking;
begin
  Faking := False;
  FakeSent := nil;
end;

{ TNote }

function TNote.IsRead: Boolean;
begin
  Result := not FReadAt.IsNull;
end;

procedure TNote.MarkAsRead;
begin
  if IsRead then Exit;
  FReadAt := Now;
  DB.Statement('update `notifications` set `read_at` = ? where `id` = ?', [FReadAt, FId]);
end;

procedure TNote.MarkAsUnread;
begin
  FReadAt := TData.Null;
  DB.Statement('update `notifications` set `read_at` = null where `id` = ?', [FId]);
end;

procedure TNote.Delete;
begin
  DB.Statement('delete from `notifications` where `id` = ?', [FId]);
end;

function TNote.ToData: TData;
begin
  Result := Pairs(['id', FId, 'type', FKind, 'data', FData, 'read_at', FReadAt, 'created_at',
    FCreatedAt]);
end;

function TNote.GetMember(const Name: string; out Value: TData): Boolean;
var
  All: TData;
begin
  All := ToData;
  Result := All.Has(SnakeCase(Name));
  if Result then
    Value := All[SnakeCase(Name)];
end;

initialization
  InitCriticalSection(Lock);
  RegisterJob(TSendNotification);
end.
