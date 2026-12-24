{ Mail to people. A class says what is in it:

    type
      TWelcome = class(TMailable)
      private
        FUser: TUser;
      protected
        procedure Build; override;
      public
        property User: TUser read FUser write FUser;
      end;

    procedure TWelcome.Build;
    begin
      Subject := 'Welcome!';
      View('mail.welcome', ['user', User]);
      Attach(BasePath('storage/app/guide.pdf'));
    end;

    Welcome := TWelcome.Create;
    Welcome.User := User;
    Mail.QueueTo(User, Welcome);

  Someone who gets it is an address, 'Kim <kim@example.com>', a model with the columns email
  and name, or a list of them. SendTo sends it at once. QueueTo makes the mail now, and a job
  sends it, see Paravel.Queue.

  .env says how it is sent:

    MAIL_MAILER        smtp, or log: into the log only, which is the default. array keeps
                       them for tests.
    MAIL_HOST, MAIL_PORT, MAIL_USERNAME, MAIL_PASSWORD
    MAIL_ENCRYPTION    tls: only with STARTTLS. ssl: from the beginning, as on port 465.
                       none: never. Without it, TLS is used when the server has it, and is
                       needed when there is a password for another computer.
    MAIL_FROM_ADDRESS, MAIL_FROM_NAME }
unit Paravel.Mail;

{$mode delphi}{$H+}

interface

uses
  SysUtils, Paravel.Support;

type
  { A mail that is ready }
  TMessage = record
    { Without names }
    From: string;
    Recipients: TStringArray;
    Subject: string;
    { As it goes over the line, with all headers but Bcc }
    Text: string;
  end;

  TMailable = class(TDataObject)
  private
    FSubject, FHtml, FPlain: string;
    FFrom: string;
    FCc, FBcc, FReplyTo: TStringArray;
    FHeaders: TStringArray;
    FAttachments: array of record
      Name, Content, ContentType: string;
    end;
  protected
    { Sets the subject and the text }
    procedure Build; virtual; abstract;
    { Names and values for the view in turn }
    procedure View(const Name: string; const Data: array of TData); overload;
    procedure View(const Name: string); overload;
    { The same mail for programs that show no HTML }
    procedure PlainView(const Name: string; const Data: array of TData);
    procedure Html(const Text: string);
    procedure Plain(const Text: string);
    procedure Attach(const FileName: string; const Name: string = '');
    procedure AttachData(const Name, Content: string; const ContentType: string = '');
    procedure Header(const Name, Value: string);
  public
    { Without it, MAIL_FROM_ADDRESS }
    procedure From(const Address: string);
    procedure Cc(const Address: string);
    procedure Bcc(const Address: string);
    procedure ReplyTo(const Address: string);
    property Subject: string read FSubject write FSubject;
  end;

  TMailer = procedure(const Message: TMessage);

  Mail = class
  public
    class procedure SendTo(const Receiver: TData; Mailable: TMailable); static;
    class procedure QueueTo(const Receiver: TData; Mailable: TMailable); static;
    class procedure LaterTo(Seconds: Integer; const Receiver: TData; Mailable: TMailable); static;
    { A short text without a class }
    class procedure Raw(const Receiver: TData; const Subject, Text: string); static;
    { For tests: nothing is sent. MAIL_MAILER=array does the same. }
    class procedure Fake; static;
    { Maps with mailable, to, subject, html, plain, attachments and queued }
    class function Sent: TData; static;
    class procedure StopFaking; static;
  end;

{ Another way to send, with a name for MAIL_MAILER: a service with an API, for instance }
procedure RegisterMailer(const Name: string; Mailer: TMailer);

implementation

uses
  StrUtils, Classes, DateUtils, Paravel.Crypto, Paravel.CurlLib, Paravel.View, Paravel.Http,
  Paravel.Model, Paravel.Queue, Paravel.Logging;

type
  { Everything is finished before it goes into the queue, so the job needs no models. }
  TSendMail = class(TJob)
  private
    FFrom, FRecipients, FSubject, FText, FMailer: string;
  public
    procedure Handle; override;
  published
    property From: string read FFrom write FFrom;
    property Recipients: string read FRecipients write FRecipients;
    property Subject: string read FSubject write FSubject;
    property Text: string read FText write FText;
    property Mailer: string read FMailer write FMailer;
  end;

  TRawMail = class(TMailable)
  private
    FText: string;
  protected
    procedure Build; override;
  end;

  TNamedMailer = record
    Name: string;
    Mailer: TMailer;
  end;

const
  EndLine = #13#10;

var
  Mailers: array of TNamedMailer;
  Faking: Boolean = False;
  FakeMails: TStringArray;
  Lock: TRTLCriticalSection;

procedure AddTo(var List: TStringArray; const Text: string);
begin
  SetLength(List, Length(List) + 1);
  List[High(List)] := Text;
end;

{ Addresses }

{ kim@example.com, from 'Kim <kim@example.com>' as well }
function PlainAddress(const Text: string): string;
var
  C: Char;
begin
  Result := Trim(Text);
  for C in Result do
    if C < ' ' then
      raise EParavel.CreateFmt('"%s" is no address for a mail.', [Text]);
  if EndsWith('>', Result) then
    Result := Trim(Copy(Result, RPos('<', Result) + 1, Length(Result) - RPos('<', Result) - 1));
  if (Pos('@', Result) < 2) or EndsWith('@', Result) then
    raise EParavel.CreateFmt('"%s" is no address for a mail.', [Text]);
  { They would end the address in the talk with the server. }
  for C in Result do
    if C in [#0..' ', '<', '>', ',', ';', #127] then
      raise EParavel.CreateFmt('"%s" is no address for a mail.', [Text]);
end;

{ =?UTF-8?B?...?= in pieces of whole characters, when Text has more than ASCII }
function Encoded(const Text: string): string;
var
  I, From: Integer;
  Plain: Boolean;
begin
  Plain := True;
  for I := 1 to Length(Text) do
    Plain := Plain and (Text[I] in [' '..'~']);
  if Plain and (Pos('=?', Text) = 0) then Exit(Text);
  Result := '';
  From := 1;
  while From <= Length(Text) do
  begin
    I := From + 42;
    if I > Length(Text) then
      I := Length(Text) + 1;
    { Not in the middle of a character }
    while (I <= Length(Text)) and (Ord(Text[I]) and $C0 = $80) and (I > From + 1) do
      Dec(I);
    Result := Result + IfThen(Result <> '', EndLine + ' ') + '=?UTF-8?B?' +
      ToBase64(Copy(Text, From, I - From)) + '?=';
    From := I;
  end;
end;

{ With the name, for a header }
function HeaderAddress(const Text: string): string;
var
  Name: string;
begin
  Result := PlainAddress(Text);
  if not EndsWith('>', Trim(Text)) then Exit;
  Name := Trim(Copy(Text, 1, RPos('<', Text) - 1));
  if (Length(Name) > 1) and (Name[1] = '"') and EndsWith('"', Name) then
    Name := Copy(Name, 2, Length(Name) - 2);
  if Name = '' then Exit;
  if Encoded(Name) <> Name then
    Name := Encoded(Name)
  else
    Name := '"' + StringReplace(StringReplace(Name, '\', '\\', [rfReplaceAll]), '"', '\"',
      [rfReplaceAll]) + '"';
  Result := Name + ' <' + Result + '>';
end;

procedure FindReceivers(const Receiver: TData; var List: TStringArray);
var
  I: Integer;
  Model: TModel;
  Name: string;
begin
  if Receiver.Kind = dkList then
    for I := 0 to Receiver.Count - 1 do
      FindReceivers(Receiver.At(I), List)
  else if (Receiver.Kind = dkObject) and (Receiver.AsObject is TModelList) then
    for I := 0 to TModelList(Receiver.AsObject).Count - 1 do
      FindReceivers(TModelList(Receiver.AsObject).Models[I], List)
  else if (Receiver.Kind = dkObject) and (Receiver.AsObject is TModel) then
  begin
    Model := TModel(Receiver.AsObject);
    Name := '';
    if Model.Info.IndexOf('name') >= 0 then
      Name := StringReplace(Model['name'].AsString, '<', '', [rfReplaceAll]);
    AddTo(List, IfThen(Name <> '', Name + ' <' + Model['email'].AsString + '>',
      Model['email'].AsString));
  end
  else
    AddTo(List, Receiver.AsString);
end;

function Joined(const List: TStringArray): string;
var
  I: Integer;
begin
  Result := '';
  for I := 0 to High(List) do
    Result := Result + IfThen(I > 0, ',' + EndLine + ' ') + HeaderAddress(List[I]);
end;

{ TMailable }

procedure TMailable.View(const Name: string; const Data: array of TData);
begin
  FHtml := RenderView(Name, Pairs(Data));
end;

procedure TMailable.View(const Name: string);
begin
  FHtml := RenderView(Name, TData.Map);
end;

procedure TMailable.PlainView(const Name: string; const Data: array of TData);
begin
  FPlain := RenderView(Name, Pairs(Data));
end;

procedure TMailable.Html(const Text: string);
begin
  FHtml := Text;
end;

procedure TMailable.Plain(const Text: string);
begin
  FPlain := Text;
end;

procedure TMailable.Attach(const FileName, Name: string);
begin
  AttachData(IfThen(Name <> '', Name, ExtractFileName(FileName)), ReadFileText(FileName),
    ContentTypeOf(FileName));
end;

procedure TMailable.AttachData(const Name, Content, ContentType: string);
begin
  SetLength(FAttachments, Length(FAttachments) + 1);
  FAttachments[High(FAttachments)].Name := Name;
  FAttachments[High(FAttachments)].Content := Content;
  FAttachments[High(FAttachments)].ContentType := IfThen(ContentType <> '', ContentType,
    ContentTypeOf(Name));
end;

procedure TMailable.Header(const Name, Value: string);
begin
  AddTo(FHeaders, Name + ': ' + Encoded(Value));
end;

procedure TMailable.From(const Address: string);
begin
  FFrom := Address;
end;

procedure TMailable.Cc(const Address: string);
begin
  AddTo(FCc, Address);
end;

procedure TMailable.Bcc(const Address: string);
begin
  AddTo(FBcc, Address);
end;

procedure TMailable.ReplyTo(const Address: string);
begin
  AddTo(FReplyTo, Address);
end;

procedure TRawMail.Build;
begin
  Plain(FText);
end;

{ The text of a mail }

function Base64Lines(const Content: string): string;
var
  Text: string;
  I: Integer;
begin
  Text := ToBase64(Content);
  Result := '';
  I := 1;
  while I <= Length(Text) do
  begin
    Result := Result + Copy(Text, I, 76) + EndLine;
    Inc(I, 76);
  end;
end;

function TextPart(const Kind, Text: string): string;
begin
  Result := 'Content-Type: text/' + Kind + '; charset=utf-8' + EndLine +
    'Content-Transfer-Encoding: base64' + EndLine + EndLine + Base64Lines(Text);
end;

function Parts(const Kind: string; const Items: TStringArray): string;
var
  Border, Item: string;
begin
  Border := 'paravel-' + RandomToken(12);
  Result := 'Content-Type: multipart/' + Kind + '; boundary="' + Border + '"' + EndLine + EndLine;
  for Item in Items do
    Result := Result + '--' + Border + EndLine + Item + EndLine;
  Result := Result + '--' + Border + '--' + EndLine;
end;

{ Sun, 06 Nov 1994 08:49:37 +0000 }
function MailDate: string;
begin
  Result := StringReplace(HttpDate(Now), 'GMT', '+0000', []);
end;

function MakeMessage(const Receivers: TStringArray; Mailable: TMailable): TMessage;
var
  Body, From, Address, Domain, Name: string;
  Items: TStringArray;
  I: Integer;
begin
  Mailable.Build;
  From := Mailable.FFrom;
  if From = '' then
  begin
    From := Env('MAIL_FROM_ADDRESS', 'hello@example.com');
    if Env('MAIL_FROM_NAME', Env('APP_NAME')) <> '' then
      From := Env('MAIL_FROM_NAME', Env('APP_NAME')) + ' <' + From + '>';
  end;
  if Receivers = nil then
    raise EParavel.Create('Nobody would get this mail.');
  Result.From := PlainAddress(From);
  Result.Subject := Mailable.Subject;
  Result.Recipients := nil;
  for Address in Concat(Receivers, Mailable.FCc, Mailable.FBcc) do
    AddTo(Result.Recipients, PlainAddress(Address));
  Domain := Copy(Result.From, Pos('@', Result.From) + 1, MaxInt);

  Items := nil;
  if (Mailable.FPlain <> '') or (Mailable.FHtml = '') then
    AddTo(Items, TextPart('plain', Mailable.FPlain));
  if Mailable.FHtml <> '' then
    AddTo(Items, TextPart('html', Mailable.FHtml));
  { The last one is the best one. }
  if Length(Items) > 1 then
    Body := Parts('alternative', Items)
  else
    Body := Items[0];
  if Mailable.FAttachments <> nil then
  begin
    Items := nil;
    AddTo(Items, Body);
    for I := 0 to High(Mailable.FAttachments) do
    begin
      Name := UrlEncode(Mailable.FAttachments[I].Name);
      AddTo(Items, 'Content-Type: ' + Mailable.FAttachments[I].ContentType + EndLine +
        'Content-Transfer-Encoding: base64' + EndLine +
        'Content-Disposition: attachment; filename*=UTF-8''''' + Name + EndLine + EndLine +
        Base64Lines(Mailable.FAttachments[I].Content));
    end;
    Body := Parts('mixed', Items);
  end;

  { Encoded also takes care of line breaks, which would begin another header. }
  Result.Text := 'Date: ' + MailDate + EndLine +
    'From: ' + HeaderAddress(From) + EndLine +
    'To: ' + Joined(Receivers) + EndLine;
  if Mailable.FCc <> nil then
    Result.Text := Result.Text + 'Cc: ' + Joined(Mailable.FCc) + EndLine;
  if Mailable.FReplyTo <> nil then
    Result.Text := Result.Text + 'Reply-To: ' + Joined(Mailable.FReplyTo) + EndLine;
  Result.Text := Result.Text + 'Subject: ' + Encoded(Mailable.Subject) + EndLine +
    'Message-ID: <' + RandomToken(16) + '@' + Domain + '>' + EndLine +
    'MIME-Version: 1.0' + EndLine;
  for Name in Mailable.FHeaders do
    Result.Text := Result.Text + Name + EndLine;
  Result.Text := Result.Text + Body;
end;

{ Mailers }

procedure RegisterMailer(const Name: string; Mailer: TMailer);
begin
  SetLength(Mailers, Length(Mailers) + 1);
  Mailers[High(Mailers)].Name := Name;
  Mailers[High(Mailers)].Mailer := Mailer;
end;

procedure SendWith(const Name: string; const Message: TMessage);
var
  I: Integer;
begin
  { The last one, so that a program can have its own smtp }
  for I := High(Mailers) downto 0 do
    if Mailers[I].Name = Name then
    begin
      Mailers[I].Mailer(Message);
      Exit;
    end;
  raise EParavel.CreateFmt('There is no mailer "%s" for MAIL_MAILER.', [Name]);
end;

type
  TUpload = record
    Text: string;
    At: Integer;
  end;
  PUpload = ^TUpload;

function ReadUpload(Data: PAnsiChar; Size, Count: PtrUInt; Target: Pointer): PtrUInt; cdecl;
begin
  Result := Size * Count;
  with PUpload(Target)^ do
  begin
    if Result > PtrUInt(Length(Text) - At) then
      Result := Length(Text) - At;
    if Result > 0 then
      Move(Text[At + 1], Data^, Result);
    Inc(At, Result);
  end;
end;

procedure SmtpMailer(const Message: TMessage);
var
  Handle: Pointer;
  List: PCurlList;
  Upload: TUpload;
  Host, Kind, Url, Error, Address: string;
  Texts: TStringArray;
  Problem: array[0..255] of AnsiChar;
  Port, Code: Integer;
  Local: Boolean;

  { The library keeps a copy, but not of the list. }
  procedure Text(Option: LongInt; const Value: string);
  begin
    curl_easy_setopt(Handle, Option, PAnsiChar(Value));
  end;

  procedure Number(Option: LongInt; Value: Int64);
  begin
    curl_easy_setopt(Handle, Option, Value);
  end;

begin
  Host := Env('MAIL_HOST', '127.0.0.1');
  Port := Env('MAIL_PORT', 2525);
  Kind := LowerCase(Env('MAIL_ENCRYPTION', Env('MAIL_SCHEME')));
  if (Kind = '') and (Port = 465) or (Kind = 'smtps') then
    Kind := 'ssl';
  Local := (Host = '127.0.0.1') or (Host = 'localhost') or (Host = '::1');
  LoadCurlLibrary;
  Handle := curl_easy_init();
  if Handle = nil then
    raise EParavel.Create('The curl library cannot begin a mail.');
  List := nil;
  Problem[0] := #0;
  Upload.Text := Message.Text;
  Upload.At := 0;
  try
    { Behind the slash is what this computer calls itself. }
    Url := IfThen(Kind = 'ssl', 'smtps', 'smtp') + '://' + Host + ':' + IntToStr(Port) + '/' +
      UrlEncode(Env('MAIL_EHLO_DOMAIN', Copy(Message.From, Pos('@', Message.From) + 1, MaxInt)));
    Text(CURLOPT_URL, Url);
    Number(CURLOPT_NOSIGNAL, 1);
    Number(CURLOPT_TIMEOUT_MS, 60000);
    Number(CURLOPT_CONNECTTIMEOUT_MS, 15000);
    curl_easy_setopt(Handle, CURLOPT_ERRORBUFFER, Pointer(@Problem));
    if (Kind = 'tls') or (Kind = 'ssl') or (Kind <> 'none') and not Local and
      (Env('MAIL_USERNAME') <> '') then
      Number(CURLOPT_USE_SSL, CURLUSESSL_ALL)
    else if Kind <> 'none' then
      Number(CURLOPT_USE_SSL, CURLUSESSL_TRY);
    Error := SysUtils.GetEnvironmentVariable('SSL_CERT_FILE');
    if Error <> '' then
      Text(CURLOPT_CAINFO, Error);
    if Env('MAIL_USERNAME') <> '' then
    begin
      Text(CURLOPT_USERNAME, Env('MAIL_USERNAME'));
      Text(CURLOPT_PASSWORD, Env('MAIL_PASSWORD'));
    end;
    Text(CURLOPT_MAIL_FROM, '<' + Message.From + '>');
    Texts := Message.Recipients;
    for Address in Texts do
      List := curl_slist_append(List, PAnsiChar('<' + Address + '>'));
    curl_easy_setopt(Handle, CURLOPT_MAIL_RCPT, List);
    Number(CURLOPT_UPLOAD, 1);
    Number(CURLOPT_INFILESIZE_LARGE, Length(Message.Text));
    curl_easy_setopt(Handle, CURLOPT_READFUNCTION, Pointer(@ReadUpload));
    curl_easy_setopt(Handle, CURLOPT_READDATA, Pointer(@Upload));
    { What the server says must not go to the console. }
    Error := '';
    curl_easy_setopt(Handle, CURLOPT_WRITEFUNCTION, Pointer(@CurlAppend));
    curl_easy_setopt(Handle, CURLOPT_WRITEDATA, Pointer(@Error));
    Code := curl_easy_perform(Handle);
    if Code <> 0 then
    begin
      Error := string(PAnsiChar(@Problem));
      if Error = '' then
        Error := string(curl_easy_strerror(Code));
      raise EParavel.CreateFmt('The mail could not be sent with %s:%d: %s', [Host, Port, Error]);
    end;
  finally
    curl_easy_cleanup(Handle);
    if List <> nil then
      curl_slist_free_all(List);
  end;
end;

procedure LogMailer(const Message: TMessage);
begin
  Logger.Info('Mail to ' + string.Join(', ', Message.Recipients) + #10 + Message.Text);
end;

{ Mail }

function IsFaking: Boolean;
begin
  Result := Faking or (Env('MAIL_MAILER', 'log') = 'array');
end;

procedure Remember(const Receivers: TStringArray; Mailable: TMailable; Queued: Boolean);
var
  Data, List: TData;
  I: Integer;
begin
  { Finds mistakes in it, though nothing is sent }
  MakeMessage(Receivers, Mailable);
  List := TData.List;
  for I := 0 to High(Receivers) do
    List.Add(PlainAddress(Receivers[I]));
  Data := TData.Map;
  Data['mailable'] := Mailable.ClassName;
  Data['to'] := List;
  Data['subject'] := Mailable.Subject;
  Data['html'] := Mailable.FHtml;
  Data['plain'] := Mailable.FPlain;
  Data['queued'] := Queued;
  List := TData.List;
  for I := 0 to High(Mailable.FAttachments) do
    List.Add(Mailable.FAttachments[I].Name);
  Data['attachments'] := List;
  EnterCriticalSection(Lock);
  try
    AddTo(FakeMails, ToJson(Data));
  finally
    LeaveCriticalSection(Lock);
  end;
end;

class procedure Mail.SendTo(const Receiver: TData; Mailable: TMailable);
var
  Receivers: TStringArray;
begin
  Receivers := nil;
  FindReceivers(Receiver, Receivers);
  if IsFaking then
    Remember(Receivers, Mailable, False)
  else
    SendWith(Env('MAIL_MAILER', 'log'), MakeMessage(Receivers, Mailable));
end;

class procedure Mail.LaterTo(Seconds: Integer; const Receiver: TData; Mailable: TMailable);
var
  Receivers: TStringArray;
  Message: TMessage;
  Job: TSendMail;
  List: TData;
  I: Integer;
begin
  Receivers := nil;
  FindReceivers(Receiver, Receivers);
  if IsFaking then
  begin
    Remember(Receivers, Mailable, True);
    Exit;
  end;
  Message := MakeMessage(Receivers, Mailable);
  List := TData.List;
  for I := 0 to High(Message.Recipients) do
    List.Add(Message.Recipients[I]);
  Job := TSendMail.Create;
  Job.From := Message.From;
  Job.Recipients := ToJson(List);
  Job.Subject := Message.Subject;
  Job.Text := Message.Text;
  Job.Mailer := Env('MAIL_MAILER', 'log');
  Queue.Later(Seconds, Job);
end;

class procedure Mail.QueueTo(const Receiver: TData; Mailable: TMailable);
begin
  LaterTo(0, Receiver, Mailable);
end;

class procedure Mail.Raw(const Receiver: TData; const Subject, Text: string);
var
  Mailable: TRawMail;
begin
  Mailable := TRawMail.Create;
  Mailable.Subject := Subject;
  Mailable.FText := Text;
  SendTo(Receiver, Mailable);
end;

class procedure Mail.Fake;
begin
  Faking := True;
  FakeMails := nil;
end;

class function Mail.Sent: TData;
var
  I: Integer;
begin
  Result := TData.List;
  for I := 0 to High(FakeMails) do
    Result.Add(ParseJson(FakeMails[I]));
end;

class procedure Mail.StopFaking;
begin
  Faking := False;
  FakeMails := nil;
end;

procedure TSendMail.Handle;
var
  Message: TMessage;
  List: TData;
  I: Integer;
begin
  Message.From := From;
  Message.Subject := Subject;
  Message.Text := Text;
  List := ParseJson(Recipients);
  SetLength(Message.Recipients, List.Count);
  for I := 0 to List.Count - 1 do
    Message.Recipients[I] := List.At(I).AsString;
  SendWith(Mailer, Message);
end;

initialization
  InitCriticalSection(Lock);
  RegisterJob(TSendMail);
  RegisterMailer('smtp', SmtpMailer);
  RegisterMailer('log', LogMailer);
end.
