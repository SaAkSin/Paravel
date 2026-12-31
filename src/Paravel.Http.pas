{ Requests and responses, as the program sees them }
unit Paravel.Http;

{$mode delphi}{$H+}

interface

uses
  SysUtils, Classes, Paravel.Support, Paravel.Server, Paravel.Session, Paravel.Validation,
  Paravel.Model;

type
  { Becomes a page with this status: Abort(404) }
  EHttp = class(EParavel)
  private
    FStatus: Integer;
    FHeaders: TData;
  public
    constructor Create(AStatus: Integer; const Text: string = ''); reintroduce;
    property Status: Integer read FStatus;
    { More headers for the answer }
    property Headers: TData read FHeaders write FHeaders;
  end;

  { Paravel.Uploads has found something wrong with a file, so it is not stored. Becomes a page
    with the status 422 }
  EUploadRefused = class(EHttp)
  private
    FReason: string;
  public
    constructor Create(const AReason, Text: string); reintroduce;
    { Such as broken or hidden_data }
    property Reason: string read FReason;
  end;

  { A file from a form with enctype="multipart/form-data" }
  TUploadedFile = class(TDataObject)
  private
    FClientName, FContent, FContentType, FFileName: string;
    FReport: TData;
    function GetSize: Int64;
    function GetContent: string;
  public
    constructor CreateFrom(const AClientName, AContentType, AContent: string);
    { For one that is on the disk, in the file AFileName. It stays there. }
    constructor CreateFromFile(const AClientName, AContentType, AFileName: string);
    { Lets the module of Paravel.Uploads look at it, once. Returns what it says: ok, type,
      extension, width, height and so on, or reason. NULL when the program uses no module }
    function Inspect: TData;
    { Raises EUploadRefused when the module does not like it. Store and Storage call it. }
    procedure Approve;
    { What Inspect has found }
    property Report: TData read FReport write FReport;
    { From what is in the file, and not from its name, as the name could lie. ''
      when it is not known }
    function MimeType: string;
    { From MimeType if that is known: jpg }
    function Extension: string;
    { The size of a picture in pixels, or False }
    function PictureSize(out Width, Height: Integer): Boolean;
    { Writes it into storage/app and Dir with a new name, and returns that name
      with Dir. 'public/...' can be reached by browsers when public/storage is a
      link to it. Disk is one of Paravel.Storage, for programs that use it. }
    function Store(const Dir: string; const Disk: string = ''): string;
    function StoreAs(const Dir, Name: string; const Disk: string = ''): string;
    function GetMember(const Name: string; out Value: TData): Boolean; override;
    { As the browser says. Never use it as the name of a file. }
    property ClientName: string read FClientName;
    property ClientType: string read FContentType;
    { All of it. For a large file, take Part. }
    property Content: string read GetContent;
    { Offset begins with 0. Shorter at the end of the file }
    function Part(Offset: Int64; Count: Integer): RawByteString;
    { Where it is on the disk, or '' for one that is only in the memory. It goes when the
      handler of Paravel.Uploads is done. }
    property FileName: string read FFileName;
    property Size: Int64 read GetSize;
  end;

  TRequest = class;

  { A form with its rules, so that they are not in the controller:

      TStorePost = class(TFormRequest)
      public
        function Rules: TStringArray; override;
      end;

      Input := TStorePost.Validate(Request); }
  TFormRequest = class
  private
    FRequest: TRequest;
    FInput: TData;
  public
    constructor Create(ARequest: TRequest); virtual;
    { False is an answer with the status 403. }
    function Authorize: Boolean; virtual;
    { Changes Input before the rules see it }
    procedure Prepare; virtual;
    { Names of fields and rules in turn: ['title', 'required|max:255'] }
    function Rules: TStringArray; virtual; abstract;
    function Messages: TStringArray; virtual;
    { More checks after the rules: Errors.Add('title', '...') }
    procedure Check(Errors: TErrorBag); virtual;
    { The last change to what Validate returns }
    procedure Passed(var Valid: TData); virtual;
    class function Validate(Request: TRequest): TData;
    property Request: TRequest read FRequest;
    property Input: TData read FInput write FInput;
  end;

  TRequest = class(TDataObject)
  private
    FBody, FBodyError, FMethod, FPath, FQueryText, FRemoteAddress, FTarget: string;
    FCookies, FForm, FParams, FQuery: TData;
    FHeaders: THeaders;
    FSession: TSession;
    FStateless, FNeverStored: Boolean;
    FRoute: TObject;
    FModels: TData;
    FUser: TModel;
    FUserKnown: Boolean;
    FToken: TDataObject;
    FQueued: TData;
    procedure SetParams(const Value: TData);
    procedure SetUser(Value: TModel);
    function GetInput(const Name: string): TData;
    function GetSession: TSession;
    procedure ReadCookies;
    procedure ReadBody;
    procedure ReadMultipart(const Boundary: string);
    function FromProxy: Boolean;
  public
    constructor Create(Source: TServerRequest); reintroduce;
    destructor Destroy; override;
    { GET, POST and so on. A form can say PUT, PATCH or DELETE with @method. }
    function IsMethod(const Name: string): Boolean;
    { A value from the form, the JSON or the address }
    function Input(const Name: string; const Default: TData): TData; overload;
    function Input(const Name: string): TData; overload;
    { Everything }
    function All: TData;
    function Only(const Names: array of string): TData;
    function Without(const Names: array of string): TData;
    { Whether the field was sent }
    function Has(const Name: string): Boolean;
    { Whether there is something in it }
    function Filled(const Name: string): Boolean;
    { True for 1, true, on and yes. A checkbox that is not checked is not sent. }
    function Bool(const Name: string): Boolean;
    { A part of the path: post when the route is /posts/ and post in braces }
    function Param(const Name: string): string;
    { The model that a part of the path stands for: TPost(Request.Model('post')). The route
      says which one with Bind, or Route.Model does for all routes. }
    function Model(const Name: string): TModel;
    { Who has logged in, or nil. See Paravel.Auth. }
    function User: TModel;
    function Header(const Name: string; const Default: string = ''): string;
    { The token of the header "Authorization: Bearer ..." }
    function BearerToken: string;
    function Cookie(const Name: string; const Default: string = ''): string;
    { One of WithEncryptedCookie. '' when somebody has changed it }
    function EncryptedCookie(const Name: string): string;
    { Goes with whatever response this request gets }
    procedure QueueCookie(const Name, Value: string; Minutes: Integer = 0);
    { For the program that answers }
    procedure SendQueuedCookies(Response: TObject);
    { nil without a file }
    function UploadedFile(const Name: string): TUploadedFile;
    { Raises EValidation, which leads back to the form. Returns the fields with a
      rule: Request.Validate(['title', 'required|max:255']) }
    function Validate(const Rules: array of string): TData; overload;
    function Validate(const Rules, Messages: array of string): TData; overload;
    { The first of Names that the browser asks for, or the first one:
        Lang.SetLocale(Request.PreferredLanguage(['en', 'ko'])); }
    function PreferredLanguage(const Names: array of string): string;
    function Ip: string;
    function UserAgent: string;
    function IsSecure: Boolean;
    function IsJson: Boolean;
    { Whether the answer should be JSON }
    function WantsJson: Boolean;
    { http://localhost:8000 }
    function Root: string;
    { Without what follows the question mark }
    function Url: string;
    function FullUrl: string;
    { Path with a pattern: 'admin/*' }
    function Matches(const Pattern: string): Boolean;
    function HasSession: Boolean;
    function GetMember(const Name: string; out Value: TData): Boolean; override;
    function CallMember(const Name: string; const Args: array of TData;
      out Value: TData): Boolean; override;
    property Method: string read FMethod;
    { /posts/5 }
    property Path: string read FPath;
    property Query: TData read FQuery;
    { The body as it came }
    property Body: string read FBody;
    { Why the body is not JSON although it should be, or ''. The router answers with the status 400
      then, unless the route has RawBody. }
    property BodyError: string read FBodyError;
    property Headers: THeaders read FHeaders;
    property Cookies: TData read FCookies;
    property Params: TData read FParams write SetParams;
    property Session: TSession read GetSession;
    { Set for routes with the middleware api }
    property Stateless: Boolean read FStateless write FStateless;
    { For Paravel.Livewire: the browser may not even show the page again with its button to go back,
      because the values in it would be old. }
    property NeverStored: Boolean read FNeverStored write FNeverStored;
    { The TRoute, or nil }
    property Route: TObject read FRoute write FRoute;
    { For Paravel.Auth, which finds the user once in a request }
    property KnownUser: TModel read FUser write SetUser;
    property IsUserKnown: Boolean read FUserKnown write FUserKnown;
    { For Paravel.Tokens: the token that came with this request, or nil }
    property Token: TDataObject read FToken write FToken;
    { Request['title'] is Request.Input('title'). }
    property Values[const Name: string]: TData read GetInput; default;
  end;

  { Where a stream writes to }
  TOutput = class(TDataObject)
  private
    FReply: TServerReply;
    FHasEvents: Boolean;
    FLast: QWord;
  public
    { False when the browser has gone, so that the work can end. The same for the others }
    function Write(const Text: string): Boolean;
    function WriteLine(const Text: string = ''): Boolean;
    { For EventStream. A map or a list becomes JSON. A browser that comes back says the last Id in
      the header Last-Event-ID. }
    function Event(const Data: TData; const Name: string = ''; const Id: string = ''): Boolean;
    { Waits, but not longer than the browser is there. An EventStream says now and then that it
      is alive, because what is between it and the browser may close a silent connection. }
    function Wait(Milliseconds: Integer): Boolean;
    function IsOpen: Boolean;
  end;

  TStreamProc = procedure(Output: TOutput);
  TStreamMethod = procedure(Output: TOutput) of object;

  TResponse = class(TDataObject)
  private
    FStatus: Integer;
    FContent, FFileName, FView: string;
    FData: TData;
    FHeaders: THeaders;
    FFileStart, FFileSize: Int64;
    FStreamProc: TStreamProc;
    FStreamMethod: TStreamMethod;
    FUpgrade: TSocketHandler;
  public
    constructor Create; override;
    destructor Destroy; override;
    function WithStatus(Value: Integer): TResponse;
    function WithHeader(const Name, Value: string): TResponse;
    function WithType(const Value: string): TResponse;
    { Zero minutes: until the browser is closed }
    function WithCookie(const Name, Value: string; Minutes: Integer = 0): TResponse;
    function WithoutCookie(const Name: string): TResponse;
    { One that the browser cannot read or change. It needs APP_KEY. }
    function WithEncryptedCookie(const Name, Value: string; Minutes: Integer = 0): TResponse;
    { A variable for the view }
    function WithData(const Name: string; const Value: TData): TResponse;
    { A value for the next request: session('status') }
    function WithFlash(const Name: string; const Value: TData): TResponse;
    { What the user has written, for old() in the next request }
    function WithInput: TResponse;
    { Messages for $errors and @error in the next request }
    function WithErrors(const Errors: TData): TResponse;
    { Renders the view }
    procedure Prepare;
    procedure SendTo(Reply: TServerReply);
    { Whether the body is written by a function, which RunStream calls after SendTo }
    function IsStream: Boolean;
    procedure RunStream(Reply: TServerReply);
    property Status: Integer read FStatus write FStatus;
    property Content: string read FContent write FContent;
    property Headers: THeaders read FHeaders;
    { '' for other responses }
    property ViewName: string read FView;
    { The variables for the view }
    property ViewData: TData read FData;
    property FileName: string read FFileName;
  end;

{ resources/views/posts/index.blade.html, with names and values in turn:
  View('posts.index', ['posts', Posts]) }
function View(const Name: string): TResponse; overload;
function View(const Name: string; const Data: array of TData): TResponse; overload;
function Json(const Data: TData; Status: Integer = 200): TResponse;
function HtmlText(const Text: string; Status: Integer = 200): TResponse;
function PlainText(const Text: string; Status: Integer = 200): TResponse;
function NoContent: TResponse;
{ Sends each part as soon as it is written, for what takes long or does not fit into the memory:

    procedure Export(Output: TOutput);
    begin
      for Row in Rows do
        if not Output.WriteLine(Row) then Exit;
    end;

    Result := Stream(Export, 'text/csv; charset=utf-8');

  CurrentRequest is there as before. Changes of the session are lost, because it was saved
  before the head was sent. }
function Stream(Proc: TStreamProc; const ContentType: string = 'text/plain; charset=utf-8'):
  TResponse; overload;
function Stream(Method: TStreamMethod; const ContentType: string = 'text/plain; charset=utf-8'):
  TResponse; overload;
{ For new EventSource('/address') in a browser. Write with Output.Event. }
function EventStream(Proc: TStreamProc): TResponse; overload;
function EventStream(Method: TStreamMethod): TResponse; overload;
{ Saves it as a file with this name }
function StreamDownload(Proc: TStreamProc; const Name: string): TResponse; overload;
function StreamDownload(Method: TStreamMethod; const Name: string): TResponse; overload;
{ Makes a websocket of the connection, for new WebSocket('ws://...') in a browser }
function UpgradeSocket(Request: TRequest; Handler: TSocketHandler): TResponse;
function Redirect(const Url: string; Status: Integer = 302): TResponse;
{ To the page that this request came from }
function Back(const Default: string = '/'): TResponse;
{ Shows a file in the browser }
function SendFile(const FileName: string): TResponse;
{ Saves it with this name }
function Download(const FileName: string; const Name: string = ''): TResponse;
procedure Abort(Status: Integer; const Text: string = '');

{ The request of this thread, or nil }
function CurrentRequest: TRequest;
procedure SetCurrentRequest(Value: TRequest);
{ Where the answer for this thread goes. For parts that write before there is a TResponse }
function CurrentReply: TServerReply;
procedure SetCurrentReply(Value: TServerReply);
{ $errors and $request for the views of this request }
procedure ShareForViews;

type
  TPageFilter = function(const Html: string): string;
var
  { Gets every page that a view has made. Paravel.Livewire adds its script. }
  PageFilter: TPageFilter = nil;
  { Paravel.Auth finds the user here. }
  { Set by Uploads.InspectWith. The report for a file, and the text for a reason }
  InspectUpload: function(Upload: TUploadedFile): TData = nil;
  UploadMessage: function(const Reason, Name: string): string = nil;
  { nil without Paravel.Storage in the program }
  StoreOnDisk: procedure(const Disk, Path: string; Upload: TUploadedFile) = nil;
  FindUser: function(Request: TRequest): TModel = nil;
  { Paravel.Routing finds the model of a parameter, and raises EModelNotFound. }
  FindModel: function(Request: TRequest; const Name: string): TModel = nil;

{ /posts -> http://localhost:8000/posts }
function FullAddress(const Path: string): string;
{ The same address on the server of APP_URL, when .env has that. A request can claim to be for
  any server, so links in mails must not take the name from there. }
function MailAddress(const Url: string): string;
{ a=1&b[]=2&c[d]=3 }
function ParseForm(const Text: string): TData;
function ContentTypeOf(const FileName: string): string;
{ The last part of the path in the address, for the links of TPaginator }
function AddressWith(const Name, Value: string): string;

implementation

uses
  StrUtils, DateUtils, Math, sha1, Paravel.Platform, Paravel.View, Paravel.Crypto;

threadvar
  Current: TRequest;
  CurrentAnswer: TServerReply;

const
  { More fields than this are an attack. }
  MaxFields = 1000;

type
  TKnownType = record
    Extension, ContentType: string;
  end;

const
  KnownTypes: array[0..37] of TKnownType = (
    (Extension: 'html'; ContentType: 'text/html; charset=utf-8'),
    (Extension: 'htm'; ContentType: 'text/html; charset=utf-8'),
    (Extension: 'css'; ContentType: 'text/css; charset=utf-8'),
    (Extension: 'js'; ContentType: 'text/javascript; charset=utf-8'),
    (Extension: 'mjs'; ContentType: 'text/javascript; charset=utf-8'),
    (Extension: 'json'; ContentType: 'application/json'),
    (Extension: 'map'; ContentType: 'application/json'),
    (Extension: 'txt'; ContentType: 'text/plain; charset=utf-8'),
    (Extension: 'md'; ContentType: 'text/plain; charset=utf-8'),
    (Extension: 'csv'; ContentType: 'text/csv; charset=utf-8'),
    (Extension: 'xml'; ContentType: 'application/xml'),
    (Extension: 'webmanifest'; ContentType: 'application/manifest+json'),
    (Extension: 'svg'; ContentType: 'image/svg+xml'),
    (Extension: 'png'; ContentType: 'image/png'),
    (Extension: 'jpg'; ContentType: 'image/jpeg'),
    (Extension: 'jpeg'; ContentType: 'image/jpeg'),
    (Extension: 'gif'; ContentType: 'image/gif'),
    (Extension: 'webp'; ContentType: 'image/webp'),
    (Extension: 'avif'; ContentType: 'image/avif'),
    (Extension: 'bmp'; ContentType: 'image/bmp'),
    (Extension: 'ico'; ContentType: 'image/x-icon'),
    (Extension: 'woff'; ContentType: 'font/woff'),
    (Extension: 'woff2'; ContentType: 'font/woff2'),
    (Extension: 'ttf'; ContentType: 'font/ttf'),
    (Extension: 'otf'; ContentType: 'font/otf'),
    (Extension: 'mp3'; ContentType: 'audio/mpeg'),
    (Extension: 'wav'; ContentType: 'audio/wav'),
    (Extension: 'ogg'; ContentType: 'audio/ogg'),
    (Extension: 'mp4'; ContentType: 'video/mp4'),
    (Extension: 'webm'; ContentType: 'video/webm'),
    (Extension: 'mov'; ContentType: 'video/quicktime'),
    (Extension: 'pdf'; ContentType: 'application/pdf'),
    (Extension: 'zip'; ContentType: 'application/zip'),
    (Extension: 'gz'; ContentType: 'application/gzip'),
    (Extension: 'wasm'; ContentType: 'application/wasm'),
    (Extension: 'docx';
      ContentType: 'application/vnd.openxmlformats-officedocument.wordprocessingml.document'),
    (Extension: 'xlsx';
      ContentType: 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet'),
    (Extension: 'pptx';
      ContentType: 'application/vnd.openxmlformats-officedocument.presentationml.presentation'));

function ContentTypeOf(const FileName: string): string;
var
  Extension: string;
  I: Integer;
begin
  Extension := LowerCase(Copy(ExtractFileExt(FileName), 2, MaxInt));
  for I := 0 to High(KnownTypes) do
    if KnownTypes[I].Extension = Extension then
      Exit(KnownTypes[I].ContentType);
  Result := 'application/octet-stream';
end;

function CurrentRequest: TRequest;
begin
  Result := Current;
end;

procedure SetCurrentRequest(Value: TRequest);
begin
  Current := Value;
end;

function CurrentReply: TServerReply;
begin
  Result := CurrentAnswer;
end;

procedure SetCurrentReply(Value: TServerReply);
begin
  CurrentAnswer := Value;
end;

{ Content-Disposition for a file with this name }
function AttachmentHeader(const Name: string): string;
var
  Plain: string;
  I: Integer;
begin
  Plain := Name;
  for I := 1 to Length(Plain) do
    if not (Plain[I] in [' '..'~']) or (Plain[I] in ['"', '\', '/']) then
      Plain[I] := '_';
  Result := 'attachment; filename="' + Plain + '"; filename*=UTF-8''''' + UrlEncode(Name);
end;

{ EHttp }

constructor EHttp.Create(AStatus: Integer; const Text: string);
begin
  if Text = '' then
    inherited Create(StatusText(AStatus))
  else
    inherited Create(Text);
  FStatus := AStatus;
  FHeaders := TData.Map;
end;

procedure Abort(Status: Integer; const Text: string);
begin
  raise EHttp.Create(Status, Text);
end;

{ EUploadRefused }

constructor EUploadRefused.Create(const AReason, Text: string);
begin
  inherited Create(422, Text);
  FReason := AReason;
end;

{ TUploadedFile }

constructor TUploadedFile.CreateFrom(const AClientName, AContentType, AContent: string);
begin
  Create;
  FClientName := AClientName;
  FContentType := AContentType;
  FContent := AContent;
end;

constructor TUploadedFile.CreateFromFile(const AClientName, AContentType, AFileName: string);
begin
  CreateFrom(AClientName, AContentType, '');
  FFileName := AFileName;
end;

function TUploadedFile.GetContent: string;
begin
  if FFileName = '' then
    Result := FContent
  else
    Result := ReadFileText(FFileName);
end;

function TUploadedFile.Part(Offset: Int64; Count: Integer): RawByteString;
var
  Stream: TStream;
begin
  if (Offset < 0) or (Count < 1) or (Offset >= Size) then Exit('');
  if Count > Size - Offset then
    Count := Size - Offset;
  if FFileName = '' then
    Exit(Copy(FContent, Offset + 1, Count));
  Stream := OpenToRead(FFileName);
  try
    Stream.Position := Offset;
    SetLength(Result, Count);
    Stream.ReadBuffer(Result[1], Count);
  finally
    Stream.Free;
  end;
end;

function TUploadedFile.Inspect: TData;
begin
  if FReport.IsNull and Assigned(InspectUpload) then
    FReport := InspectUpload(Self);
  Result := FReport;
end;

procedure TUploadedFile.Approve;
begin
  if Inspect.IsNull or FReport['ok'].AsBoolean then Exit;
  raise EUploadRefused.Create(FReport['reason'].AsString,
    UploadMessage(FReport['reason'].AsString, FClientName));
end;

function TUploadedFile.GetSize: Int64;
begin
  if FFileName = '' then
    Result := Length(FContent)
  else
    Result := FileLength(FFileName);
end;

function TUploadedFile.MimeType: string;
var
  Head: string;
begin
  Result := '';
  Head := Part(0, 16);
  if not FReport.IsNull then
  begin
    { It has looked at more than the first bytes. }
    if FReport['ok'].AsBoolean then
      Result := FReport['type'].AsString;
  end
  else if StartsWith(#$FF#$D8#$FF, Head) then
    Result := 'image/jpeg'
  else if StartsWith(#$89'PNG'#13#10#$1A#10, Head) then
    Result := 'image/png'
  else if StartsWith('GIF87a', Head) or StartsWith('GIF89a', Head) then
    Result := 'image/gif'
  else if StartsWith('RIFF', Head) and (Copy(Head, 9, 4) = 'WEBP') then
    Result := 'image/webp'
  else if StartsWith('BM', Head) and (Size > 54) then
    Result := 'image/bmp'
  else if StartsWith('%PDF-', Head) then
    Result := 'application/pdf'
  else if StartsWith('PK'#3#4, Head) then
  begin
    { Office files are zip files as well. }
    Result := ContentTypeOf(FClientName);
    if not StartsWith('application/vnd.openxml', Result) then
      Result := 'application/zip';
  end;
end;

function TUploadedFile.Extension: string;
var
  Kind, Name: string;
  I: Integer;
begin
  if not FReport.IsNull then
  begin
    if FReport['ok'].AsBoolean then
      Exit(FReport['extension'].AsString);
    Exit('');
  end;
  Kind := MimeType;
  if Kind = 'image/jpeg' then
    Exit('jpg');
  if Kind <> '' then
    for I := 0 to High(KnownTypes) do
      if KnownTypes[I].ContentType = Kind then
        Exit(KnownTypes[I].Extension);
  { For others, the name is all there is. But it must not say that a text is a
    picture. }
  Result := '';
  Name := LowerCase(Copy(ExtractFileExt(FClientName), 2, MaxInt));
  Kind := ContentTypeOf(FClientName);
  if StartsWith('image/', Kind) and (Name <> 'svg') or (Kind = 'application/pdf') or
    (Length(Name) > 10) then Exit;
  for I := 1 to Length(Name) do
    if not (Name[I] in ['a'..'z', '0'..'9']) then Exit;
  Result := Name;
end;

function TUploadedFile.Store(const Dir, Disk: string): string;
var
  Name: string;
begin
  Approve;
  Name := RandomToken(20);
  if Extension <> '' then
    Name := Name + '.' + Extension;
  Result := StoreAs(Dir, Name, Disk);
end;

function TUploadedFile.StoreAs(const Dir, Name, Disk: string): string;
begin
  Result := Name;
  if Dir <> '' then
    Result := ExcludeTrailingPathDelimiter(Dir) + '/' + Name;
  if (Name = '') or (Pos('..', Result) > 0) or (Result[1] = '/') or (Pos(#0, Result) > 0) or
    not IsPlainPath(Result) then
    raise EParavel.CreateFmt('A file cannot be stored as "%s".', [Result]);
  Approve;
  if Assigned(StoreOnDisk) then
  begin
    StoreOnDisk(Disk, Result, Self);
    Exit;
  end;
  if Disk <> '' then
    raise EParavel.Create('The program needs Paravel.Storage for the disk ' + Disk + '.');
  ForceDirectories(ExtractFileDir(BasePath('storage/app/' + Result)));
  if FFileName = '' then
    WriteFileText(BasePath('storage/app/' + Result), FContent)
  else if not DuplicateFile(FFileName, BasePath('storage/app/' + Result)) then
    raise EParavel.CreateFmt('"%s" cannot be written.', [Result]);
end;

function TUploadedFile.PictureSize(out Width, Height: Integer): Boolean;
var
  Kind, Part, Whole: string;
  At, Size: Integer;

  { A number of several bytes, with the largest one first or last }
  function Number(Index, Count: Integer; LargeFirst: Boolean): Integer;
  var
    I: Integer;
  begin
    Result := 0;
    if Index + Count - 1 > Length(Whole) then Exit;
    for I := 0 to Count - 1 do
      if LargeFirst then
        Result := Result shl 8 or Ord(Whole[Index + I])
      else
        Result := Result or Ord(Whole[Index + I]) shl (8 * I);
  end;

begin
  Width := 0;
  Height := 0;
  if FReport.Has('width') and FReport.Has('height') then
  begin
    Width := FReport['width'].AsInteger;
    Height := FReport['height'].AsInteger;
    Exit((Width > 0) and (Height > 0));
  end;
  Kind := MimeType;
  Whole := Content;
  if Kind = 'image/png' then
  begin
    Width := Number(17, 4, True);
    Height := Number(21, 4, True);
  end
  else if Kind = 'image/gif' then
  begin
    Width := Number(7, 2, False);
    Height := Number(9, 2, False);
  end
  else if Kind = 'image/bmp' then
  begin
    Width := Number(19, 4, False);
    { Less than zero when the first line is at the top }
    Height := Abs(Number(23, 4, False));
  end
  else if Kind = 'image/webp' then
  begin
    Part := Copy(Whole, 13, 4);
    if Part = 'VP8 ' then
    begin
      Width := Number(27, 2, False) and $3FFF;
      Height := Number(29, 2, False) and $3FFF;
    end
    else if Part = 'VP8L' then
    begin
      Width := Number(22, 2, False) and $3FFF + 1;
      Height := Number(23, 3, False) shr 6 and $3FFF + 1;
    end
    else if Part = 'VP8X' then
    begin
      Width := Number(25, 3, False) + 1;
      Height := Number(28, 3, False) + 1;
    end;
  end
  else if Kind = 'image/jpeg' then
  begin
    { Parts with a length, until the one that describes the picture }
    At := 3;
    while (At + 8 <= Length(Whole)) and (Whole[At] = #$FF) do
    begin
      if Whole[At + 1] = #$FF then
      begin
        Inc(At);
        Continue;
      end;
      if (Whole[At + 1] in [#$C0..#$CF]) and not (Whole[At + 1] in [#$C4, #$C8, #$CC]) then
      begin
        Height := Number(At + 5, 2, True);
        Width := Number(At + 7, 2, True);
        Break;
      end;
      Size := Number(At + 2, 2, True);
      if Size < 2 then Break;
      Inc(At, Size + 2);
    end;
  end;
  Result := (Width > 0) and (Height > 0);
end;

function TUploadedFile.GetMember(const Name: string; out Value: TData): Boolean;
var
  Width, Height: Integer;
begin
  Result := True;
  if Name = 'size' then
    Value := Size
  else if Name = 'extension' then
    Value := Extension
  else if Name = 'name' then
    Value := FClientName
  else if Name = 'mime' then
    Value := MimeType
  else if (Name = 'width') or (Name = 'height') then
  begin
    if not PictureSize(Width, Height) then
      Value := 0
    else if Name = 'width' then
      Value := Width
    else
      Value := Height;
  end
  else
    Result := inherited GetMember(Name, Value);
end;

{ Forms }

{ Puts a value where "user[tags][]" says. }
procedure PutField(var Target: TData; const Name: string; const Value: TData);

  procedure Put(var Holder: TData; const Rest: string);
  var
    Stop: Integer;
    Key: string;
    Inner: TData;
  begin
    { Rest begins with a bracket. }
    Stop := Pos(']', Rest);
    Key := Copy(Rest, 2, Stop - 2);
    if Key = '' then
      Key := IntToStr(Holder.Count);
    if Copy(Rest, Stop + 1, 1) <> '[' then
      Inner := Value
    else
    begin
      Inner := Holder[Key].Copy;
      if not (Inner.Kind in [dkList, dkMap]) then
        Inner := TData.List;
      Put(Inner, Copy(Rest, Stop + 1, MaxInt));
    end;
    if Holder.Has(Key) then
      Holder[Key] := Inner
    else if (Holder.Kind = dkList) and (Key = IntToStr(Holder.Count)) then
      Holder.Add(Inner)
    else if Holder.Kind = dkList then
      Holder.Add(Key, Inner)
    else
      Holder[Key] := Inner;
  end;

var
  Bracket, I, Depth: Integer;
  Holder: TData;
  First: string;
begin
  Bracket := Pos('[', Name);
  Depth := 0;
  for I := 1 to Length(Name) do
    if Name[I] = '[' then
      Inc(Depth);
  if (Bracket < 2) or (Name[Length(Name)] <> ']') or (Depth > 8) then
  begin
    if Name <> '' then
      Target[Name] := Value;
    Exit;
  end;
  First := Copy(Name, 1, Bracket - 1);
  Holder := Target[First].Copy;
  if not (Holder.Kind in [dkList, dkMap]) then
    Holder := TData.List;
  Put(Holder, Copy(Name, Bracket, MaxInt));
  Target[First] := Holder;
end;

{ Spaces around a text are nearly always a mistake, but not in a password. An
  empty field is NULL. }
function CleanField(const Name, Text: string): TData;
var
  S: string;
begin
  if not IsUtf8(Text) then
    raise EHttp.Create(400, 'The input is not valid UTF-8.');
  S := Text;
  if Pos('password', LowerCase(Name)) = 0 then
    S := Trim(S);
  if S = '' then
    Result := TData.Null
  else
    Result := S;
end;

function ParseForm(const Text: string): TData;
var
  Start, Stop, Equal, Count: Integer;
  Part, Name: string;
begin
  Result := TData.Map;
  Start := 1;
  Count := 0;
  while Start <= Length(Text) do
  begin
    Stop := PosEx('&', Text, Start);
    if Stop = 0 then
      Stop := Length(Text) + 1;
    Part := Copy(Text, Start, Stop - Start);
    Start := Stop + 1;
    if Part = '' then Continue;
    Inc(Count);
    if Count > MaxFields then
      raise EHttp.Create(400, 'The form has too many fields.');
    Equal := Pos('=', Part);
    if Equal = 0 then
      Equal := Length(Part) + 1;
    Name := UrlDecode(Copy(Part, 1, Equal - 1), True);
    PutField(Result, Name, CleanField(Name, UrlDecode(Copy(Part, Equal + 1, MaxInt), True)));
  end;
end;

{ TRequest }

constructor TRequest.Create(Source: TServerRequest);
var
  Mark: Integer;
  Spoofed: string;
begin
  inherited Create;
  FHeaders := THeaders.Create;
  FHeaders.Assign(Source.Headers);
  FMethod := Source.Method;
  FTarget := Source.Target;
  FBody := Source.Body;
  FRemoteAddress := Source.RemoteAddress;
  FParams := TData.Map;
  FModels := TData.Map;
  FQueued := TData.Map;
  FForm := TData.Map;
  FQuery := TData.Map;
  FCookies := TData.Map;
  Mark := Pos('?', FTarget);
  if Mark = 0 then
    FPath := FTarget
  else
  begin
    FPath := Copy(FTarget, 1, Mark - 1);
    FQueryText := Copy(FTarget, Mark + 1, MaxInt);
  end;
  { The parts of the path are decoded one by one later, so that %2F is not taken
    for a slash. }
  if not IsUtf8(UrlDecode(FPath)) or (Pos(#0, UrlDecode(FPath)) > 0) then
    raise EHttp.Create(400);
  FQuery := ParseForm(FQueryText);
  ReadCookies;
  if FBody <> '' then
    ReadBody;
  if FMethod = 'POST' then
  begin
    Spoofed := UpperCase(FForm['_method'].AsString);
    if Spoofed = '' then
      Spoofed := UpperCase(Header('X-HTTP-Method-Override'));
    if (Spoofed = 'PUT') or (Spoofed = 'PATCH') or (Spoofed = 'DELETE') then
      FMethod := Spoofed;
  end;
end;

destructor TRequest.Destroy;
begin
  if Current = Self then
    Current := nil;
  FSession.Free;
  FHeaders.Free;
  inherited Destroy;
end;

procedure TRequest.ReadCookies;
var
  Parts: TStringArray;
  I, Equal: Integer;
  Name: string;
begin
  Parts := SplitText(Header('Cookie'), ';');
  for I := 0 to High(Parts) do
  begin
    Equal := Pos('=', Parts[I]);
    if Equal < 2 then Continue;
    Name := Trim(Copy(Parts[I], 1, Equal - 1));
    { The first one is the one for the longest path. }
    if (Name <> '') and not FCookies.Has(Name) then
      FCookies[Name] := UrlDecode(Trim(Copy(Parts[I], Equal + 1, MaxInt)));
  end;
end;

procedure TRequest.ReadBody;
var
  Kind, Boundary: string;
  At: Integer;
  Data: TData;
begin
  Data := TData.Null;
  Kind := Header('Content-Type');
  if StartsWith('multipart/form-data', LowerCase(Kind)) then
  begin
    At := Pos('boundary=', LowerCase(Kind));
    if At = 0 then
      raise EHttp.Create(400);
    Boundary := Copy(Kind, At + 9, MaxInt);
    if Pos(';', Boundary) > 0 then
      Boundary := Copy(Boundary, 1, Pos(';', Boundary) - 1);
    Boundary := AnsiDequotedStr(Trim(Boundary), '"');
    if (Boundary = '') or (Length(Boundary) > 200) then
      raise EHttp.Create(400);
    ReadMultipart(Boundary);
  end
  else if IsJson then
  begin
    try
      if not IsUtf8(FBody) then
        raise EParavel.Create('The input is not valid UTF-8.');
      Data := ParseJson(FBody);
    except
      on E: EParavel do FBodyError := E.Message;
    end;
    if Data.Kind = dkMap then
      FForm := Data
    else if Data.Kind = dkList then
      FForm := Data;
  end
  else if StartsWith('application/x-www-form-urlencoded', LowerCase(Kind)) then
    FForm := ParseForm(FBody);
end;

{ name of: form-data; name="a"; filename="b.txt" }
function HeaderPart(const Text, Name: string; out Value: string): Boolean;
var
  At: Integer;
begin
  Value := '';
  At := 1;
  repeat
    At := PosEx(LowerCase(Name) + '="', LowerCase(Text), At);
    Result := At > 0;
    if not Result then Exit;
    { "filename" ends with "name". }
    if (At = 1) or (Text[At - 1] in [' ', ';', #9]) then Break;
    Inc(At);
  until False;
  Inc(At, Length(Name) + 2);
  while (At <= Length(Text)) and (Text[At] <> '"') do
  begin
    if (Text[At] = '\') and (At < Length(Text)) and (Text[At + 1] in ['"', '\']) then
      Inc(At);
    Value := Value + Text[At];
    Inc(At);
  end;
  { Browsers write quotes and line breaks this way. }
  Value := StringReplace(Value, '%22', '"', [rfReplaceAll]);
end;

procedure TRequest.ReadMultipart(const Boundary: string);
var
  Start, Stop, HeadEnd, Count, I: Integer;
  Mark, Name, FileName, Line, Disposition, Kind: string;
  Lines: TStringArray;
  Item: TUploadedFile;
begin
  Mark := '--' + Boundary;
  Start := Pos(Mark, FBody);
  Count := 0;
  while Start > 0 do
  begin
    Inc(Start, Length(Mark));
    if Copy(FBody, Start, 2) <> #13#10 then Exit;
    Inc(Start, 2);
    HeadEnd := PosEx(#13#10#13#10, FBody, Start);
    Stop := PosEx(#13#10 + Mark, FBody, Start);
    if (HeadEnd = 0) or (Stop = 0) or (HeadEnd > Stop) then
      raise EHttp.Create(400, 'The form is not complete.');
    Inc(Count);
    if Count > MaxFields then
      raise EHttp.Create(400, 'The form has too many fields.');
    Disposition := '';
    Kind := '';
    Lines := SplitText(Copy(FBody, Start, HeadEnd - Start), #10);
    for I := 0 to High(Lines) do
    begin
      Line := Trim(Lines[I]);
      if StartsWith('content-disposition:', LowerCase(Line)) then
        Disposition := Trim(Copy(Line, 21, MaxInt))
      else if StartsWith('content-type:', LowerCase(Line)) then
        Kind := Trim(Copy(Line, 14, MaxInt));
    end;
    Inc(HeadEnd, 4);
    if HeaderPart(Disposition, 'name', Name) and (Name <> '') then
      if HeaderPart(Disposition, 'filename', FileName) then
      begin
        { Without a file, the browser sends an empty name. }
        if FileName <> '' then
        begin
          Item := TUploadedFile.Create;
          Item.FClientName := FileName;
          Item.FContentType := Kind;
          Item.FContent := Copy(FBody, HeadEnd, Stop - HeadEnd);
          PutField(FForm, Name, Item);
        end;
      end
      else
        PutField(FForm, Name, CleanField(Name, Copy(FBody, HeadEnd, Stop - HeadEnd)));
    Start := Stop + 2;
  end;
end;

function TRequest.GetSession: TSession;
begin
  if FStateless then
    raise EParavel.Create('Routes with the middleware api have no session.');
  if FSession = nil then
    FSession := TSession.Create(Cookie(Env('SESSION_COOKIE', 'paravel_session')));
  Result := FSession;
end;

function TRequest.HasSession: Boolean;
begin
  Result := FSession <> nil;
end;

function TRequest.IsMethod(const Name: string): Boolean;
begin
  Result := SameText(FMethod, Name);
end;

function TRequest.Input(const Name: string; const Default: TData): TData;
begin
  Result := FForm.Get(Name);
  if Result.IsNull and not FForm.Has(Name) then
    Result := FQuery.Get(Name);
  if Result.IsNull then
    Result := Default;
end;

function TRequest.Input(const Name: string): TData;
begin
  Result := Input(Name, TData.Null);
end;

function TRequest.GetInput(const Name: string): TData;
begin
  Result := Input(Name, TData.Null);
end;

function TRequest.All: TData;
var
  I: Integer;
begin
  if FForm.Kind = dkList then
    Exit(FForm);
  Result := FQuery.Copy;
  for I := 0 to FForm.Count - 1 do
    Result[FForm.KeyAt(I)] := FForm.At(I);
end;

function TRequest.Only(const Names: array of string): TData;
var
  I: Integer;
begin
  Result := TData.Map;
  for I := 0 to High(Names) do
    if Has(Names[I]) then
      Result[Names[I]] := Input(Names[I]);
end;

function TRequest.Without(const Names: array of string): TData;
var
  I: Integer;
begin
  Result := All.Copy;
  for I := 0 to High(Names) do
    Result.Remove(Names[I]);
end;

function TRequest.Has(const Name: string): Boolean;
begin
  Result := FForm.Has(Name) or FQuery.Has(Name) or not Input(Name).IsNull;
end;

function TRequest.Filled(const Name: string): Boolean;
begin
  Result := not Input(Name).IsNull and ((Input(Name).Kind = dkObject) or
    (Input(Name).AsString <> ''));
end;

function TRequest.Bool(const Name: string): Boolean;
var
  Text: string;
begin
  if Input(Name).Kind = dkBoolean then
    Exit(Input(Name).AsBoolean);
  Text := LowerCase(Input(Name).AsString);
  Result := (Text = '1') or (Text = 'true') or (Text = 'on') or (Text = 'yes');
end;

function TRequest.Param(const Name: string): string;
begin
  Result := FParams[Name].AsString;
end;

procedure TRequest.SetParams(const Value: TData);
begin
  FParams := Value;
  FModels := TData.Map;
end;

procedure TRequest.SetUser(Value: TModel);
begin
  FUser := Value;
  FUserKnown := True;
end;

function TRequest.Model(const Name: string): TModel;
begin
  if not FModels.Has(Name) then
  begin
    Result := nil;
    if Assigned(FindModel) then
      Result := FindModel(Self, Name);
    if Result = nil then
      raise EParavel.CreateFmt('The route has no model for "%s". Bind names one.', [Name]);
    FModels[Name] := Result;
  end;
  Result := TModel(FModels[Name].AsObject);
end;

function TRequest.User: TModel;
begin
  if not FUserKnown and Assigned(FindUser) then
    SetUser(FindUser(Self));
  Result := FUser;
end;

function TRequest.BearerToken: string;
begin
  Result := '';
  if StartsWith('bearer ', LowerCase(Header('Authorization'))) then
    Result := Trim(Copy(Header('Authorization'), 8, MaxInt));
end;

{ The name is a part of the text, so that one cookie cannot take the place of another. }
function TRequest.EncryptedCookie(const Name: string): string;
begin
  Result := '';
  if Cookie(Name) = '' then Exit;
  try
    Result := Crypt.Decrypt(Cookie(Name));
  except
    on E: EDecrypt do Exit;
  end;
  if StartsWith(Name + '|', Result) then
    Delete(Result, 1, Length(Name) + 1)
  else
    Result := '';
end;

procedure TRequest.QueueCookie(const Name, Value: string; Minutes: Integer);
begin
  FQueued[Name] := Pairs(['value', Value, 'minutes', Minutes]);
end;

procedure TRequest.SendQueuedCookies(Response: TObject);
var
  I: Integer;
begin
  for I := 0 to FQueued.Count - 1 do
    TResponse(Response).WithCookie(FQueued.KeyAt(I), FQueued.At(I)['value'].AsString,
      FQueued.At(I)['minutes'].AsInteger);
  FQueued := TData.Map;
end;

function TRequest.Header(const Name, Default: string): string;
begin
  Result := FHeaders[Name];
  if Result = '' then
    Result := Default;
end;

function TRequest.Cookie(const Name, Default: string): string;
begin
  Result := FCookies[Name].AsString;
  if Result = '' then
    Result := Default;
end;

function TRequest.UploadedFile(const Name: string): TUploadedFile;
var
  Value: TData;
begin
  Result := nil;
  Value := FForm.Get(Name);
  if (Value.Kind = dkObject) and (Value.AsObject is TUploadedFile) then
    Result := TUploadedFile(Value.AsObject);
end;

function TRequest.Validate(const Rules: array of string): TData;
begin
  Result := ValidateData(All, Rules, []);
end;

function TRequest.Validate(const Rules, Messages: array of string): TData;
begin
  Result := ValidateData(All, Rules, Messages);
end;

function TRequest.PreferredLanguage(const Names: array of string): string;
var
  Part, Name, Wanted: string;
  Best, Weight: Double;
  At: Integer;
begin
  Result := '';
  if Length(Names) > 0 then
    Result := Names[0];
  Best := 0;
  { ko-KR,ko;q=0.9,en;q=0.8 }
  for Part in SplitText(Header('Accept-Language'), ',') do
  begin
    At := Pos(';q=', LowerCase(Part));
    Weight := 1;
    Wanted := Trim(Part);
    if At > 0 then
    begin
      Weight := StrToFloatDef(Trim(Copy(Part, At + 3, MaxInt)), 0, PlainFormat);
      Wanted := Trim(Copy(Part, 1, At - 1));
    end;
    if Weight <= Best then Continue;
    Wanted := LowerCase(StringReplace(Wanted, '_', '-', [rfReplaceAll]));
    for Name in Names do
      if (Wanted = LowerCase(StringReplace(Name, '_', '-', [rfReplaceAll]))) or
        (Copy(Wanted, 1, 2) = LowerCase(Copy(Name, 1, 2))) and
        ((Length(Wanted) = 2) or (Length(Name) = 2)) then
      begin
        Best := Weight;
        Result := Name;
        Break;
      end;
  end;
end;

{ TFormRequest }

constructor TFormRequest.Create(ARequest: TRequest);
begin
  inherited Create;
  FRequest := ARequest;
  FInput := ARequest.All;
end;

function TFormRequest.Authorize: Boolean;
begin
  Result := True;
end;

procedure TFormRequest.Prepare;
begin
end;

function TFormRequest.Messages: TStringArray;
begin
  Result := nil;
end;

procedure TFormRequest.Check(Errors: TErrorBag);
begin
end;

procedure TFormRequest.Passed(var Valid: TData);
begin
end;

class function TFormRequest.Validate(Request: TRequest): TData;
var
  Form: TFormRequest;
  Errors: TErrorBag;
begin
  Form := Create(Request);
  try
    if not Form.Authorize then
      raise EHttp.Create(403);
    Form.Prepare;
    Errors := TErrorBag.Create;
    Result := CheckData(Form.Input, Form.Rules, Form.Messages, Errors);
    Form.Check(Errors);
    if Errors.Any then
      raise EValidation.Create(Errors.Messages);
    Form.Passed(Result);
  finally
    Form.Free;
  end;
end;

{ Anybody can send X-Forwarded-For. It only counts from the proxies that .env
  names. }
function TRequest.FromProxy: Boolean;
var
  Names: TStringArray;
  I: Integer;
begin
  Result := False;
  Names := SplitText(Env('TRUSTED_PROXIES'), ',');
  for I := 0 to High(Names) do
    if (Trim(Names[I]) = '*') or (Trim(Names[I]) <> '') and (Trim(Names[I]) = FRemoteAddress) then
      Exit(True);
end;

function TRequest.Ip: string;
var
  Names: TStringArray;
begin
  Result := FRemoteAddress;
  if FromProxy and (Header('X-Forwarded-For') <> '') then
  begin
    { The proxy adds the address that it has seen at the end. }
    Names := SplitText(Header('X-Forwarded-For'), ',');
    Result := Trim(Names[High(Names)]);
  end;
end;

function TRequest.UserAgent: string;
begin
  Result := Header('User-Agent');
end;

function TRequest.IsSecure: Boolean;
begin
  Result := FromProxy and SameText(Header('X-Forwarded-Proto'), 'https');
end;

function TRequest.IsJson: Boolean;
var
  Kind: string;
begin
  Kind := LowerCase(Header('Content-Type'));
  Result := (Pos('/json', Kind) > 0) or (Pos('+json', Kind) > 0);
end;

function TRequest.WantsJson: Boolean;
var
  First: string;
begin
  First := LowerCase(Header('Accept'));
  if Pos(',', First) > 0 then
    First := Copy(First, 1, Pos(',', First) - 1);
  Result := FStateless or (Pos('/json', First) > 0) or (Pos('+json', First) > 0) or
    SameText(Header('X-Requested-With'), 'XMLHttpRequest') and ((First = '') or
    (Pos('*/*', First) > 0));
end;

function TRequest.Root: string;
var
  Host: string;
  I: Integer;
begin
  Host := Header('Host');
  if FromProxy and (Header('X-Forwarded-Host') <> '') then
    Host := Header('X-Forwarded-Host');
  { It goes into links. }
  for I := 1 to Length(Host) do
    if not (Host[I] in ['a'..'z', 'A'..'Z', '0'..'9', '-', '.', ':', '[', ']', '_']) then
      raise EHttp.Create(400);
  if Host = '' then
    Exit(ExcludeTrailingPathDelimiter(Env('APP_URL', 'http://localhost')));
  Result := 'http://' + Host;
  if IsSecure then
    Result := 'https://' + Host;
end;

function TRequest.Url: string;
begin
  Result := Root + FPath;
end;

function TRequest.FullUrl: string;
begin
  Result := Root + FTarget;
end;

function TRequest.Matches(const Pattern: string): Boolean;
var
  Text: string;
begin
  Text := UrlDecode(FPath);
  if Length(Text) > 1 then
    Delete(Text, 1, 1);
  Result := MatchesPattern(Pattern, Text);
end;

function TRequest.GetMember(const Name: string; out Value: TData): Boolean;
begin
  Result := Has(Name);
  Value := Input(Name);
end;

{ For views: $request->path() }
function TRequest.CallMember(const Name: string; const Args: array of TData;
  out Value: TData): Boolean;
begin
  Result := True;
  if (Name = 'path') and (Length(Args) = 0) then
    Value := UrlDecode(FPath)
  else if (Name = 'url') and (Length(Args) = 0) then
    Value := Url
  else if (Name = 'fullUrl') and (Length(Args) = 0) then
    Value := FullUrl
  else if (Name = 'method') and (Length(Args) = 0) then
    Value := FMethod
  else if (Name = 'is') and (Length(Args) = 1) then
    Value := Matches(Args[0].AsString)
  else if (Name = 'has') and (Length(Args) = 1) then
    Value := Has(Args[0].AsString)
  else if (Name = 'input') and (Length(Args) = 1) then
    Value := Input(Args[0].AsString)
  else if (Name = 'input') and (Length(Args) = 2) then
    Value := Input(Args[0].AsString, Args[1])
  else if (Name = 'user') and (Length(Args) = 0) then
  begin
    Value := TData.Null;
    if User <> nil then
      Value := User;
  end
  else
    Result := inherited CallMember(Name, Args, Value);
end;

{ TResponse }

constructor TResponse.Create;
begin
  inherited Create;
  FStatus := 200;
  FHeaders := THeaders.Create;
  FData := TData.Map;
end;

destructor TResponse.Destroy;
begin
  FHeaders.Free;
  inherited Destroy;
end;

function TResponse.WithStatus(Value: Integer): TResponse;
begin
  FStatus := Value;
  Result := Self;
end;

function TResponse.WithHeader(const Name, Value: string): TResponse;
begin
  FHeaders[Name] := Value;
  Result := Self;
end;

function TResponse.WithType(const Value: string): TResponse;
begin
  Result := WithHeader('Content-Type', Value);
end;

function TResponse.WithCookie(const Name, Value: string; Minutes: Integer): TResponse;
var
  Text: string;
begin
  Text := Name + '=' + UrlEncode(Value) + '; Path=/; HttpOnly; SameSite=Lax';
  if Minutes <> 0 then
    Text := Text + '; Max-Age=' + IntToStr(Max(Minutes, 0) * 60) + '; Expires=' +
      HttpDate(IncMinute(Now, Minutes));
  if (Current <> nil) and Current.IsSecure then
    Text := Text + '; Secure';
  FHeaders.Add('Set-Cookie', Text);
  Result := Self;
end;

function TResponse.WithoutCookie(const Name: string): TResponse;
begin
  Result := WithCookie(Name, '', -60 * 24 * 365);
end;

function TResponse.WithEncryptedCookie(const Name, Value: string; Minutes: Integer): TResponse;
begin
  Result := WithCookie(Name, Crypt.Encrypt(Name + '|' + Value), Minutes);
end;

function TResponse.WithData(const Name: string; const Value: TData): TResponse;
begin
  FData[Name] := Value;
  Result := Self;
end;

function TResponse.WithFlash(const Name: string; const Value: TData): TResponse;
begin
  Current.Session.Flash(Name, Value);
  Result := Self;
end;

function TResponse.WithInput: TResponse;
var
  Old, Source: TData;
  I: Integer;
begin
  Source := Current.All;
  Old := TData.Map;
  { No passwords and no files }
  for I := 0 to Source.Count - 1 do
    if (Pos('password', LowerCase(Source.KeyAt(I))) = 0) and (Source.At(I).Kind <> dkObject) and
      (Copy(Source.KeyAt(I), 1, 1) <> '_') then
      Old[Source.KeyAt(I)] := Source.At(I);
  Current.Session.Flash('_old_input', Old);
  Result := Self;
end;

function TResponse.WithErrors(const Errors: TData): TResponse;
var
  Bag: TErrorBag;
begin
  Bag := TErrorBag.Create;
  Bag.AddAll(Errors);
  Current.Session.Flash('errors', Bag.Messages);
  Result := Self;
end;

procedure ShareForViews;
var
  Errors: TErrorBag;
begin
  if Current = nil then Exit;
  Errors := TErrorBag.Create;
  { A browser without a cookie has no messages, and needs no session for it. }
  if not Current.FStateless and (Current.HasSession or
    (Current.Cookie(Env('SESSION_COOKIE', 'paravel_session')) <> '')) then
    Errors.AddAll(Current.Session['errors']);
  ShareRequest('errors', Errors);
  ShareRequest('request', Current);
end;

procedure TResponse.Prepare;
begin
  if FView = '' then Exit;
  ShareForViews;
  FContent := RenderView(FView, FData);
  if Assigned(PageFilter) then
    FContent := PageFilter(FContent);
  FView := '';
end;

procedure TResponse.SendTo(Reply: TServerReply);
begin
  Reply.Status := FStatus;
  Reply.Headers.Assign(FHeaders);
  Reply.Body := FContent;
  Reply.FileName := FFileName;
  Reply.FileStart := FFileStart;
  Reply.FileSize := FFileSize;
  Reply.Upgrade := FUpgrade;
end;

function TResponse.IsStream: Boolean;
begin
  Result := Assigned(FStreamProc) or Assigned(FStreamMethod);
end;

procedure TResponse.RunStream(Reply: TServerReply);
var
  Output: TOutput;
begin
  Output := TOutput.Create;
  Output.FReply := Reply;
  Output.FHasEvents := FHeaders['Content-Type'] = 'text/event-stream';
  if Assigned(FStreamProc) then
    FStreamProc(Output)
  else if Assigned(FStreamMethod) then
    FStreamMethod(Output);
end;

{ TOutput }

function TOutput.IsOpen: Boolean;
begin
  Result := FReply.IsOpen;
end;

function TOutput.Write(const Text: string): Boolean;
begin
  Result := FReply.Write(Text);
  FLast := GetTickCount64;
end;

function TOutput.WriteLine(const Text: string): Boolean;
begin
  Result := Write(Text + #10);
end;

function TOutput.Event(const Data: TData; const Name, Id: string): Boolean;
var
  Text, Line: string;
begin
  for Line in [Name, Id] do
    if (Pos(#10, Line) > 0) or (Pos(#13, Line) > 0) then
      raise EParavel.Create('The name and the id of an event are one line.');
  Text := '';
  if Name <> '' then
    Text := 'event: ' + Name + #10;
  if Id <> '' then
    Text := Text + 'id: ' + Id + #10;
  if Data.Kind in [dkList, dkMap, dkObject] then
    Text := Text + 'data: ' + ToJson(Data) + #10
  else if Data.AsString = '' then
    { Without any line for the data, the browser would not call anybody. }
    Text := Text + 'data:'#10
  else
    { A line break would end the field, and the browser puts it back between two of them. }
    for Line in SplitText(StringReplace(StringReplace(Data.AsString, #13#10, #10, [rfReplaceAll]),
      #13, #10, [rfReplaceAll]), #10) do
      Text := Text + 'data: ' + Line + #10;
  Result := Write(Text + #10);
end;

function TOutput.Wait(Milliseconds: Integer): Boolean;
var
  Until_: QWord;
  Left: Int64;
begin
  Until_ := GetTickCount64 + QWord(Max(Milliseconds, 0));
  repeat
    if not IsOpen then Exit(False);
    Left := Int64(Until_) - Int64(GetTickCount64);
    if Left <= 0 then Break;
    { A line with a colon at its beginning is a comment. }
    if FHasEvents and (GetTickCount64 > FLast + 15000) and not Write(':'#10#10) then
      Exit(False);
    Sleep(Min(Left, 100));
  until False;
  Result := True;
end;

{ Making them }

function View(const Name: string): TResponse;
begin
  Result := View(Name, []);
end;

function View(const Name: string; const Data: array of TData): TResponse;
begin
  Result := HtmlText('');
  Result.FView := Name;
  Result.FData := Pairs(Data);
end;

function Json(const Data: TData; Status: Integer): TResponse;
begin
  Result := TResponse.Create;
  Result.Status := Status;
  Result.WithType('application/json');
  Result.Content := ToJson(Data);
end;

function HtmlText(const Text: string; Status: Integer): TResponse;
begin
  Result := TResponse.Create;
  Result.Status := Status;
  Result.WithType('text/html; charset=utf-8');
  Result.Content := Text;
end;

function PlainText(const Text: string; Status: Integer): TResponse;
begin
  Result := HtmlText(Text, Status);
  Result.WithType('text/plain; charset=utf-8');
end;

function StreamOf(Proc: TStreamProc; Method: TStreamMethod; const ContentType: string): TResponse;
begin
  Result := TResponse.Create;
  Result.WithType(ContentType);
  Result.WithHeader('Cache-Control', 'no-cache');
  { nginx would keep it until all of it is there. }
  Result.WithHeader('X-Accel-Buffering', 'no');
  Result.FStreamProc := Proc;
  Result.FStreamMethod := Method;
end;

function Stream(Proc: TStreamProc; const ContentType: string): TResponse;
begin
  Result := StreamOf(Proc, nil, ContentType);
end;

function Stream(Method: TStreamMethod; const ContentType: string): TResponse;
begin
  Result := StreamOf(nil, Method, ContentType);
end;

function EventStream(Proc: TStreamProc): TResponse;
begin
  Result := StreamOf(Proc, nil, 'text/event-stream');
end;

function EventStream(Method: TStreamMethod): TResponse;
begin
  Result := StreamOf(nil, Method, 'text/event-stream');
end;

function StreamDownload(Proc: TStreamProc; const Name: string): TResponse;
begin
  Result := StreamOf(Proc, nil, ContentTypeOf(Name));
  Result.WithHeader('Content-Disposition', AttachmentHeader(Name));
end;

function StreamDownload(Method: TStreamMethod; const Name: string): TResponse;
begin
  Result := StreamOf(nil, Method, ContentTypeOf(Name));
  Result.WithHeader('Content-Disposition', AttachmentHeader(Name));
end;

function UpgradeSocket(Request: TRequest; Handler: TSocketHandler): TResponse;
var
  Key: string;
  Digest: TSHA1Digest;
  Bytes: string;
begin
  Key := Request.Header('Sec-WebSocket-Key');
  if not SameText(Request.Header('Upgrade'), 'websocket') or
    (Pos('upgrade', LowerCase(Request.Header('Connection'))) = 0) then
    raise EHttp.Create(426, 'This address is for websockets.');
  if (Request.Header('Sec-WebSocket-Version') <> '13') or (Length(FromBase64(Key)) <> 16) then
    raise EHttp.Create(400);
  { The standard has this text in it. }
  Digest := SHA1String(Key + '258EAFA5-E914-47DA-95CA-C5AB0DC85B11');
  SetLength(Bytes, SizeOf(Digest));
  Move(Digest, Bytes[1], SizeOf(Digest));
  Result := TResponse.Create;
  Result.Status := 101;
  Result.WithHeader('Upgrade', 'websocket');
  Result.WithHeader('Sec-WebSocket-Accept', ToBase64(Bytes));
  Result.FUpgrade := Handler;
end;

function NoContent: TResponse;
begin
  Result := TResponse.Create;
  Result.Status := 204;
end;

function Redirect(const Url: string; Status: Integer): TResponse;
var
  Address: string;
begin
  Address := FullAddress(Url);
  Result := HtmlText('<!DOCTYPE html><meta charset="utf-8"><title>Redirect</title>' +
    '<a href="' + EscapeHtml(Address) + '">' + EscapeHtml(Address) + '</a>', Status);
  Result.WithHeader('Location', Address);
end;

function Back(const Default: string): TResponse;
var
  From: string;
begin
  From := '';
  if Current <> nil then
    From := Current.Header('Referer');
  { Only within this site }
  if (From <> '') and ((From = Current.Root) or StartsWith(Current.Root + '/', From)) then
    Result := Redirect(From)
  else
    Result := Redirect(Default);
end;

{ bytes=0-499 }
function ReadRange(const Text: string; Size: Int64; out Start, Stop: Int64): Boolean;
var
  Dash: Integer;
  First, Last: string;
begin
  Result := StartsWith('bytes=', Text) and (Pos(',', Text) = 0);
  if not Result then Exit;
  Dash := Pos('-', Text);
  First := Trim(Copy(Text, 7, Dash - 7));
  Last := Trim(Copy(Text, Dash + 1, MaxInt));
  Result := Dash > 0;
  if First = '' then
  begin
    { The last bytes }
    Start := Max(Size - StrToInt64Def(Last, 0), 0);
    Stop := Size - 1;
  end
  else
  begin
    Start := StrToInt64Def(First, -1);
    Stop := Min(StrToInt64Def(Last, Size - 1), Size - 1);
  end;
  Result := Result and (Start >= 0);
end;

function SendFile(const FileName: string): TResponse;
var
  Search: TSearchRec;
  Time, Known: TDateTime;
  Start, Stop: Int64;
  Tag: string;
begin
  if (FindFirst(FileName, 0, Search) <> 0) or (Search.Attr and faDirectory <> 0) then
  begin
    FindClose(Search);
    raise EHttp.Create(404);
  end;
  Time := Search.TimeStamp;
  Result := TResponse.Create;
  Result.WithType(ContentTypeOf(FileName));
  Result.FFileName := FileName;
  Result.FFileSize := Search.Size;
  FindClose(Search);
  Tag := '"' + LowerCase(IntToHex(DateTimeToUnix(Time, False), 8) + '-' +
    IntToHex(Result.FFileSize, 1)) + '"';
  Result.WithHeader('ETag', Tag);
  Result.WithHeader('Last-Modified', HttpDate(Time));
  Result.WithHeader('Accept-Ranges', 'bytes');
  Result.WithHeader('X-Content-Type-Options', 'nosniff');
  if Current = nil then Exit;
  { The browser may have it already. }
  if (Current.Header('If-None-Match') = Tag) or (Current.Header('If-None-Match') = '') and
    TryParseHttpDate(Current.Header('If-Modified-Since'), Known) and
    (DateTimeToUnix(Time) <= DateTimeToUnix(Known)) then
  begin
    Result.Status := 304;
    Result.FFileName := '';
    Exit;
  end;
  if (Current.Header('Range') <> '') and ((Current.Header('If-Range') = '') or
    (Current.Header('If-Range') = Tag)) and
    ReadRange(Current.Header('Range'), Result.FFileSize, Start, Stop) then
  begin
    if (Start >= Result.FFileSize) or (Stop < Start) then
    begin
      Result.WithHeader('Content-Range', Format('bytes */%d', [Result.FFileSize]));
      Result.Status := 416;
      Result.FFileName := '';
      Exit;
    end;
    Result.WithHeader('Content-Range', Format('bytes %d-%d/%d', [Start, Stop, Result.FFileSize]));
    Result.Status := 206;
    Result.FFileStart := Start;
    Result.FFileSize := Stop - Start + 1;
  end;
end;

function Download(const FileName, Name: string): TResponse;
var
  Title: string;
begin
  Result := SendFile(FileName);
  Title := Name;
  if Title = '' then
    Title := ExtractFileName(FileName);
  Result.WithHeader('Content-Disposition', AttachmentHeader(Title));
end;

function FullAddress(const Path: string): string;
begin
  if (Pos('://', Path) > 0) or StartsWith('//', Path) or StartsWith('mailto:', Path) then
    Exit(Path);
  if Current <> nil then
    Result := Current.Root
  else
    Result := ExcludeTrailingPathDelimiter(Env('APP_URL', 'http://localhost'));
  if StartsWith('/', Path) then
    Result := Result + Path
  else if Path <> '' then
    Result := Result + '/' + Path;
end;

function MailAddress(const Url: string): string;
var
  At: Integer;
begin
  Result := FullAddress(Url);
  if Env('APP_URL') = '' then Exit;
  At := PosEx('/', Result, Pos('://', Result) + 3);
  if At = 0 then
    At := Length(Result) + 1;
  Result := ExcludeTrailingPathDelimiter(Env('APP_URL')) + Copy(Result, At, MaxInt);
end;

function AddressWith(const Name, Value: string): string;
var
  Parts: TStringArray;
  I: Integer;
begin
  Result := '';
  if Current = nil then
    Exit('?' + Name + '=' + UrlEncode(Value));
  Parts := SplitText(Current.FQueryText, '&');
  for I := 0 to High(Parts) do
    if (Parts[I] <> '') and (Parts[I] <> Name) and not StartsWith(Name + '=', Parts[I]) then
      Result := Result + Parts[I] + '&';
  Result := Current.Url + '?' + Result + Name + '=' + UrlEncode(Value);
end;

{ For TPaginator }
function PageOfRequest: Integer;
begin
  Result := 1;
  if Current <> nil then
    Result := Max(StrToIntDef(Current.Query['page'].AsString, 1), 1);
end;

function AddressOfPage(Page: Integer): string;
begin
  Result := AddressWith('page', IntToStr(Page));
end;

{ For TCursorPaginator }
function CursorOfRequest: string;
begin
  Result := '';
  if Current <> nil then
    Result := Current.Query['cursor'].AsString;
end;

function AddressOfCursor(const Cursor: string): string;
begin
  Result := AddressWith('cursor', Cursor);
end;

{ For views }

function FnCsrfToken(const Args: array of TData): TData;
begin
  Result := '';
  if (Current <> nil) and not Current.Stateless then
    Result := Current.Session.Token;
end;

function FnCsrfField(const Args: array of TData): TData;
begin
  Result := TData.Html('<input type="hidden" name="_token" value="' +
    EscapeHtml(FnCsrfToken([]).AsString) + '" autocomplete="off">');
end;

function FnOld(const Args: array of TData): TData;
begin
  Result := TData.Null;
  if (Current <> nil) and not Current.Stateless and (Length(Args) > 0) and
    (Current.HasSession or (Current.Cookie(Env('SESSION_COOKIE', 'paravel_session')) <> '')) then
  begin
    { A field that was sent empty stays empty, and does not get its first value
      back. }
    if Current.Session['_old_input'].Has(Args[0].AsString) then
      Exit(Current.Session['_old_input'][Args[0].AsString]);
    Result := Current.Session['_old_input'].Get(Args[0].AsString);
  end;
  if Result.IsNull and (Length(Args) > 1) then
    Result := Args[1];
end;

function FnSession(const Args: array of TData): TData;
begin
  Result := TData.Null;
  if (Current <> nil) and not Current.Stateless and (Length(Args) > 0) then
    Result := Current.Session[Args[0].AsString];
  if Result.IsNull and (Length(Args) > 1) then
    Result := Args[1];
end;

function FnRequest(const Args: array of TData): TData;
begin
  Result := TData.Null;
  if Current = nil then Exit;
  if Length(Args) = 0 then
    Result := Current
  else
    Result := Current.Input(Args[0].AsString);
end;

function FnUrl(const Args: array of TData): TData;
begin
  if Length(Args) = 0 then
    Result := FullAddress('')
  else
    Result := FullAddress(Args[0].AsString);
end;

function FnPrevious(const Args: array of TData): TData;
begin
  Result := Back.Headers['Location'];
end;

initialization
  CurrentPage := PageOfRequest;
  PageUrl := AddressOfPage;
  CurrentCursor := CursorOfRequest;
  CursorUrl := AddressOfCursor;
  RegisterViewFunction('csrf_token', FnCsrfToken);
  RegisterViewFunction('csrf_field', FnCsrfField);
  RegisterViewFunction('old', FnOld);
  RegisterViewFunction('session', FnSession);
  RegisterViewFunction('request', FnRequest);
  RegisterViewFunction('url', FnUrl);
  RegisterViewFunction('url_previous', FnPrevious);
end.
