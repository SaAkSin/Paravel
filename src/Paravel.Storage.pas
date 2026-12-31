{ Files, on this computer or in a service like S3:

    Storage.Put('reports/may.txt', Text);
    Storage.Disk('s3').Put('photos/1.jpg', Photo.Content);
    Result := Storage.Download('reports/may.txt');

  There are the disks local (storage/app), public (storage/app/public, which browsers reach
  after the command storage:link) and s3. FILESYSTEM_DISK in .env is the one without a name.
  More of them have settings with their names: DISK_BACKUP_DRIVER=local or s3, and for local
  DISK_BACKUP_ROOT and DISK_BACKUP_URL. For s3 they are those of AWS_ in the same way:
  DISK_BACKUP_BUCKET instead of AWS_BUCKET. }
unit Paravel.Storage;

{$mode delphi}{$H+}

interface

uses
  SysUtils, Classes, Paravel.Support, Paravel.Http, Paravel.HttpClient;

type
  EStorage = class(EParavel);

  { Paths have slashes and begin without one. A path with .. raises EStorage. }
  TDisk = class
  private
    FName: string;
  protected
    { Prefix is '' or ends with a slash. Folders get what is directly below it, and Files as
      well unless Deep. }
    procedure List(const Prefix: string; Deep: Boolean; Files, Folders: TStrings);
      virtual; abstract;
    procedure DoPut(const Path, Content: string; Visible: Boolean); virtual; abstract;
    { The same for a file that need not fit into the memory }
    procedure DoPutFile(const Path, FileName: string; Visible: Boolean); virtual;
    { False when there is none }
    function DoGet(const Path: string; out Content: string): Boolean; virtual; abstract;
    function DoDelete(const Path: string): Boolean; virtual; abstract;
    function Find(const Path: string; out Size: Int64; out Time: TDateTime): Boolean;
      virtual; abstract;
  public
    constructor Create(const AName: string); virtual;
    function Exists(const Path: string): Boolean;
    function Missing(const Path: string): Boolean;
    { Raises EStorage when there is no such file }
    function Get(const Path: string): string;
    { In a service, only the program can read it unless Visible. Files of the disk public can
      be read by everybody in any case. }
    procedure Put(const Path, Content: string; Visible: Boolean = False);
    { Gives it a new name in Dir, and returns that with Dir }
    function PutFile(const Dir: string; Upload: TUploadedFile; Visible: Boolean = False): string;
    function PutFileAs(const Dir: string; Upload: TUploadedFile; const Name: string;
      Visible: Boolean = False): string;
    { With this path. PutFile and PutFileAs use it. }
    procedure PutUpload(const Path: string; Upload: TUploadedFile; Visible: Boolean = False);
    { For small files, because the whole file is written again in a service }
    procedure Append(const Path, Text: string); virtual;
    procedure Prepend(const Path, Text: string);
    { False when it was not there }
    function Delete(const Path: string): Boolean; overload;
    procedure Delete(const Paths: array of string); overload;
    procedure Copy(const Source, Target: string); virtual;
    procedure Move(const Source, Target: string); virtual;
    function Size(const Path: string): Int64;
    function LastModified(const Path: string): TDateTime;
    { By the end of the name }
    function MimeType(const Path: string): string;
    { Their whole paths, in order. '' is the disk itself. }
    function Files(const Dir: string = ''): TStringArray;
    function AllFiles(const Dir: string = ''): TStringArray;
    function Directories(const Dir: string = ''): TStringArray;
    procedure MakeDirectory(const Dir: string); virtual;
    { With all that is in it }
    procedure DeleteDirectory(const Dir: string); virtual;
    { For files that everybody may see }
    function Url(const Path: string): string; virtual; abstract;
    { Works for some minutes, for whoever has it }
    function TemporaryUrl(const Path: string; Minutes: Integer): string; virtual; abstract;
    { The browser shows it, or saves it with a name }
    function Response(const Path: string): TResponse; virtual;
    function Download(const Path: string; const FileName: string = ''): TResponse;
    property Name: string read FName;
  end;

  { The disk without a name }
  Storage = class
  public
    class function Disk(const Name: string = ''): TDisk; static;
    { For tests: from now on this disk is an empty folder of its own. }
    class function Fake(const Name: string = ''): TDisk; static;
    class procedure StopFaking; static;
    class function Exists(const Path: string): Boolean; static;
    class function Missing(const Path: string): Boolean; static;
    class function Get(const Path: string): string; static;
    class procedure Put(const Path, Content: string; Visible: Boolean = False); static;
    class function PutFile(const Dir: string; Upload: TUploadedFile): string; static;
    class procedure Append(const Path, Text: string); static;
    class function Delete(const Path: string): Boolean; static;
    class procedure Copy(const Source, Target: string); static;
    class procedure Move(const Source, Target: string); static;
    class function Size(const Path: string): Int64; static;
    class function Files(const Dir: string = ''): TStringArray; static;
    class function AllFiles(const Dir: string = ''): TStringArray; static;
    class function Url(const Path: string): string; static;
    class function TemporaryUrl(const Path: string; Minutes: Integer): string; static;
    class function Response(const Path: string): TResponse; static;
    class function Download(const Path: string; const FileName: string = ''): TResponse; static;
  end;

{ An address with a signature of version 4 of AWS. Time is UTC. For TDisk and for the tests }
function SignedS3Url(const Method, Url, Region, Key, Secret, Token: string; Time: TDateTime;
  Seconds: Integer): string;

implementation

uses
  {$ifdef UNIX}BaseUnix,{$endif} StrUtils, DateUtils, Math, Paravel.Platform, Paravel.Crypto, Paravel.Routing,
  Paravel.Application;

type
  TLocalDisk = class(TDisk)
  private
    FRoot, FUrl: string;
    function FileOf(const Path: string): string;
    procedure PutWhole(const Path, Content, Source: string);
  protected
    procedure List(const Prefix: string; Deep: Boolean; Files, Folders: TStrings); override;
    procedure DoPut(const Path, Content: string; Visible: Boolean); override;
    procedure DoPutFile(const Path, FileName: string; Visible: Boolean); override;
    function DoGet(const Path: string; out Content: string): Boolean; override;
    function DoDelete(const Path: string): Boolean; override;
    function Find(const Path: string; out Size: Int64; out Time: TDateTime): Boolean; override;
  public
    procedure Append(const Path, Text: string); override;
    procedure Copy(const Source, Target: string); override;
    procedure Move(const Source, Target: string); override;
    procedure MakeDirectory(const Dir: string); override;
    procedure DeleteDirectory(const Dir: string); override;
    function Url(const Path: string): string; override;
    function TemporaryUrl(const Path: string; Minutes: Integer): string; override;
    function Response(const Path: string): TResponse; override;
  end;

  TS3Disk = class(TDisk)
  private
    function Setting(const Name: string; const Default: string = ''): string;
    { The address of the bucket without a slash at the end }
    function Address: string;
    function Region: string;
    { Headers are names and values in turn. Query is encoded and in order already. }
    function Send(const Method, Path, Query, Body: string;
      const Headers: array of string): IHttpResponse;
  protected
    procedure List(const Prefix: string; Deep: Boolean; Files, Folders: TStrings); override;
    procedure DoPut(const Path, Content: string; Visible: Boolean); override;
    procedure DoPutFile(const Path, FileName: string; Visible: Boolean); override;
    function DoGet(const Path: string; out Content: string): Boolean; override;
    function DoDelete(const Path: string): Boolean; override;
    function Find(const Path: string; out Size: Int64; out Time: TDateTime): Boolean; override;
  public
    procedure Copy(const Source, Target: string); override;
    function Url(const Path: string): string; override;
    function TemporaryUrl(const Path: string; Minutes: Integer): string; override;
  end;

const
  { faSymLink, which the compiler warns about }
  LINK_BIT = $400;

var
  Lock: TRTLCriticalSection;
  { They have no state besides their settings, so all threads share them. }
  Disks: TStringList;

{ What a visitor sends must not lead out of the disk. }
function Clean(const Path: string; NeedName: Boolean = True): string;
var
  Part: string;
  I: Integer;
begin
  Result := Path;
  while EndsWith('/', Result) do
    SetLength(Result, Length(Result) - 1);
  if Result = '' then
    if NeedName then
      raise EStorage.Create('A file needs a name.')
    else
      Exit;
  for I := 1 to Length(Result) do
    if Result[I] in [#0..#31, '\'] then
      raise EStorage.Create('The path of a file has a character that is not allowed.');
  for Part in SplitText(Result, '/') do
    if (Part = '') or (Part = '.') or (Part = '..') then
      raise EStorage.CreateFmt('"%s" is not the path of a file.', [Path]);
end;

function EncodedPath(const Path: string): string;
begin
  Result := StringReplace(UrlEncode(Path), '%2F', '/', [rfReplaceAll]);
end;

{ TDisk }

constructor TDisk.Create(const AName: string);
begin
  inherited Create;
  FName := AName;
end;

function TDisk.Exists(const Path: string): Boolean;
var
  Size: Int64;
  Time: TDateTime;
begin
  Result := Find(Clean(Path), Size, Time);
end;

function TDisk.Missing(const Path: string): Boolean;
begin
  Result := not Exists(Path);
end;

procedure NoFile(Disk: TDisk; const Path: string);
begin
  raise EStorage.CreateFmt('There is no file "%s" on the disk %s.', [Path, Disk.Name]);
end;

function TDisk.Get(const Path: string): string;
begin
  if not DoGet(Clean(Path), Result) then
    NoFile(Self, Path);
end;

procedure TDisk.Put(const Path, Content: string; Visible: Boolean);
begin
  DoPut(Clean(Path), Content, Visible);
end;

function TDisk.PutFile(const Dir: string; Upload: TUploadedFile; Visible: Boolean): string;
begin
  Upload.Approve;
  Result := PutFileAs(Dir, Upload, RandomToken(20) + IfThen(Upload.Extension <> '', '.') +
    Upload.Extension, Visible);
end;

function TDisk.PutFileAs(const Dir: string; Upload: TUploadedFile; const Name: string;
  Visible: Boolean): string;
begin
  Result := Clean(Dir, False);
  Result := Clean(Result + IfThen(Result <> '', '/') + Name);
  PutUpload(Result, Upload, Visible);
end;

procedure TDisk.PutUpload(const Path: string; Upload: TUploadedFile; Visible: Boolean);
begin
  Upload.Approve;
  if Upload.FileName <> '' then
    DoPutFile(Clean(Path), Upload.FileName, Visible)
  else
    DoPut(Clean(Path), Upload.Content, Visible);
end;

procedure TDisk.DoPutFile(const Path, FileName: string; Visible: Boolean);
begin
  DoPut(Path, ReadFileText(FileName), Visible);
end;

procedure TDisk.Append(const Path, Text: string);
var
  Old: string;
begin
  if not DoGet(Clean(Path), Old) then
    Old := '';
  DoPut(Clean(Path), Old + Text, False);
end;

procedure TDisk.Prepend(const Path, Text: string);
var
  Old: string;
begin
  if not DoGet(Clean(Path), Old) then
    Old := '';
  DoPut(Clean(Path), Text + Old, False);
end;

function TDisk.Delete(const Path: string): Boolean;
begin
  Result := DoDelete(Clean(Path));
end;

procedure TDisk.Delete(const Paths: array of string);
var
  Path: string;
begin
  for Path in Paths do
    Delete(Path);
end;

procedure TDisk.Copy(const Source, Target: string);
begin
  Put(Target, Get(Source));
end;

procedure TDisk.Move(const Source, Target: string);
begin
  if Clean(Source) = Clean(Target) then Exit;
  Copy(Source, Target);
  Delete(Source);
end;

function TDisk.Size(const Path: string): Int64;
var
  Time: TDateTime;
begin
  if not Find(Clean(Path), Result, Time) then
    NoFile(Self, Path);
end;

function TDisk.LastModified(const Path: string): TDateTime;
var
  Size: Int64;
begin
  if not Find(Clean(Path), Size, Result) then
    NoFile(Self, Path);
end;

function TDisk.MimeType(const Path: string): string;
begin
  Result := ContentTypeOf(Path);
end;

function Listed(Disk: TDisk; const Dir: string; Deep, WantFolders: Boolean): TStringArray;
var
  Files, Folders, Wanted: TStringList;
  Prefix: string;
  I: Integer;
begin
  Prefix := Clean(Dir, False);
  if Prefix <> '' then
    Prefix := Prefix + '/';
  Result := nil;
  Files := TStringList.Create;
  Folders := TStringList.Create;
  try
    Disk.List(Prefix, Deep, Files, Folders);
    Wanted := Files;
    if WantFolders then
      Wanted := Folders;
    Wanted.CaseSensitive := True;
    Wanted.Sort;
    SetLength(Result, Wanted.Count);
    for I := 0 to Wanted.Count - 1 do
      Result[I] := Wanted[I];
  finally
    Folders.Free;
    Files.Free;
  end;
end;

function TDisk.Files(const Dir: string): TStringArray;
begin
  Result := Listed(Self, Dir, False, False);
end;

function TDisk.AllFiles(const Dir: string): TStringArray;
begin
  Result := Listed(Self, Dir, True, False);
end;

function TDisk.Directories(const Dir: string): TStringArray;
begin
  Result := Listed(Self, Dir, False, True);
end;

procedure TDisk.MakeDirectory(const Dir: string);
begin
  { A service has only files. Their names look like folders. }
  Clean(Dir);
end;

procedure TDisk.DeleteDirectory(const Dir: string);
begin
  Delete(AllFiles(Clean(Dir)));
end;

function TDisk.Response(const Path: string): TResponse;
var
  Content: string;
begin
  if not DoGet(Clean(Path), Content) then
    raise EHttp.Create(404);
  Result := TResponse.Create;
  Result.WithType(MimeType(Path));
  Result.WithHeader('X-Content-Type-Options', 'nosniff');
  Result.Content := Content;
end;

function TDisk.Download(const Path, FileName: string): TResponse;
var
  Name, Plain: string;
  I: Integer;
begin
  Result := Response(Path);
  Name := FileName;
  if Name = '' then
    Name := System.Copy(Path, RPos('/', Path) + 1, MaxInt);
  Plain := Name;
  for I := 1 to Length(Plain) do
    if not (Plain[I] in [' '..'~']) or (Plain[I] in ['"', '\', '%', '/']) then
      Plain[I] := '_';
  Result.WithHeader('Content-Disposition', 'attachment; filename="' + Plain +
    '"; filename*=UTF-8''''' + UrlEncode(Name));
end;

{ TLocalDisk }

function TLocalDisk.FileOf(const Path: string): string;
begin
  if not IsPlainPath(Path) or IsShortName(FRoot, Path) then
    raise EStorage.CreateFmt('"%s" is not the path of a file on Windows.', [Path]);
  Result := FRoot + '/' + Path;
end;

procedure TLocalDisk.List(const Prefix: string; Deep: Boolean; Files, Folders: TStrings);
var
  Search: TSearchRec;
begin
  if FindFirst(FRoot + '/' + Prefix + '*', faAnyFile or LINK_BIT, Search) = 0 then
    repeat
      if (Search.Name = '.') or (Search.Name = '..') then Continue;
      if not DirectoryExists(FileOf(Prefix + Search.Name)) then
        Files.Add(Prefix + Search.Name)
      else
      begin
        Folders.Add(Prefix + Search.Name);
        { A link could lead out of the disk, or in a circle. }
        if Deep and (Search.Attr and LINK_BIT = 0) then
          List(Prefix + Search.Name + '/', True, Files, Folders);
      end;
    until FindNext(Search) <> 0;
  FindClose(Search);
end;

procedure TLocalDisk.DoPut(const Path, Content: string; Visible: Boolean);
begin
  PutWhole(Path, Content, '');
end;

procedure TLocalDisk.DoPutFile(const Path, FileName: string; Visible: Boolean);
begin
  PutWhole(Path, '', FileName);
end;

{ The text, or what is in the file Source }
procedure TLocalDisk.PutWhole(const Path, Content, Source: string);
var
  Name: string;
begin
  { Nobody ever sees half of a file. }
  Name := FileOf(Path) + '.' + RandomToken(6) + '.tmp';
  if not ForceDirectories(ExtractFileDir(Name)) then
    raise EStorage.CreateFmt('The folder of "%s" cannot be made on the disk %s.', [Path, FName]);
  if Source = '' then
    WriteFileText(Name, Content)
  else if not DuplicateFile(Source, Name) then
  begin
    DeleteFile(Name);
    raise EStorage.CreateFmt('"%s" cannot be written on the disk %s.', [Path, FName]);
  end;
  if not ReplaceFile(Name, FileOf(Path)) then
  begin
    DeleteFile(Name);
    raise EStorage.CreateFmt('"%s" cannot be written on the disk %s.', [Path, FName]);
  end;
end;

function TLocalDisk.DoGet(const Path: string; out Content: string): Boolean;
begin
  Result := FileExists(FileOf(Path)) and not DirectoryExists(FileOf(Path));
  if Result then
    Content := ReadFileText(FileOf(Path));
end;

function TLocalDisk.DoDelete(const Path: string): Boolean;
begin
  Result := FileExists(FileOf(Path)) and not DirectoryExists(FileOf(Path));
  if Result and not DeleteFile(FileOf(Path)) then
    raise EStorage.CreateFmt('"%s" cannot be deleted on the disk %s.', [Path, FName]);
end;

function TLocalDisk.Find(const Path: string; out Size: Int64; out Time: TDateTime): Boolean;
var
  Search: TSearchRec;
begin
  Size := 0;
  Time := 0;
  { FindFirst would take a star for any name. }
  Result := FileExists(FileOf(Path)) and not DirectoryExists(FileOf(Path));
  if not Result then Exit;
  FileAge(FileOf(Path), Time);
  if FindFirst(StringReplace(FileOf(Path), '*', '?', [rfReplaceAll]), faAnyFile, Search) = 0 then
    repeat
      if Search.Name = ExtractFileName(FileOf(Path)) then
        Size := Search.Size;
    until FindNext(Search) <> 0;
  FindClose(Search);
end;

procedure TLocalDisk.Append(const Path, Text: string);
var
  Stream: TFileStream;
begin
  if Missing(Path) then
    Put(Path, Text)
  else if Text <> '' then
  begin
    Stream := TFileStream.Create(FileOf(Clean(Path)), fmOpenWrite or fmShareDenyNone);
    try
      Stream.Seek(0, soEnd);
      Stream.WriteBuffer(Text[1], Length(Text));
    finally
      Stream.Free;
    end;
  end;
end;

procedure TLocalDisk.Copy(const Source, Target: string);
begin
  if Clean(Source) <> Clean(Target) then
    inherited Copy(Source, Target);
end;

procedure TLocalDisk.Move(const Source, Target: string);
begin
  if Missing(Source) then
    NoFile(Self, Source);
  ForceDirectories(ExtractFileDir(FileOf(Clean(Target))));
  if not ReplaceFile(FileOf(Clean(Source)), FileOf(Clean(Target))) then
    inherited Move(Source, Target);
end;

procedure TLocalDisk.MakeDirectory(const Dir: string);
begin
  if not ForceDirectories(FileOf(Clean(Dir))) then
    raise EStorage.CreateFmt('The folder "%s" cannot be made on the disk %s.', [Dir, FName]);
end;

procedure TLocalDisk.DeleteDirectory(const Dir: string);
var
  Files, Folders: TStringList;
  I: Integer;
  Path: string;
begin
  Path := Clean(Dir);
  if not DirectoryExists(FileOf(Path)) then Exit;
  Files := TStringList.Create;
  Folders := TStringList.Create;
  try
    List(Path + '/', True, Files, Folders);
    for I := 0 to Files.Count - 1 do
      DeleteFile(FileOf(Files[I]));
    { Outer folders come first in the list. }
    for I := Folders.Count - 1 downto 0 do
      {$ifdef UNIX}
      { Only the link goes, and not what it leads to. }
      if fpUnlink(FileOf(Folders[I])) <> 0 then
      {$endif}
        RemoveDir(FileOf(Folders[I]));
    RemoveDir(FileOf(Path));
  finally
    Folders.Free;
    Files.Free;
  end;
end;

function TLocalDisk.Url(const Path: string): string;
begin
  if FUrl = '' then
    raise EStorage.CreateFmt('The files on the disk %s have no address. TemporaryUrl makes one.',
      [FName]);
  Result := FUrl + '/' + EncodedPath(Clean(Path));
end;

function TLocalDisk.TemporaryUrl(const Path: string; Minutes: Integer): string;
begin
  if Minutes < 1 then
    raise EStorage.Create('A temporary address needs at least one minute.');
  Result := SignedUrl('storage.file', [TData(FName), Clean(Path)], Minutes);
end;

function TLocalDisk.Response(const Path: string): TResponse;
begin
  { This one knows parts of files, and what the browser has already. }
  Result := SendFile(FileOf(Clean(Path)));
end;

{ The page of TemporaryUrl }
function ShowFile(Request: TRequest): TResponse;
var
  Disk: TDisk;
begin
  Disk := Storage.Disk(Request.Param('disk'));
  Result := Disk.Response(Request.Param('path'));
  Result.WithHeader('Cache-Control', 'private, no-store');
  { A page or a picture with scripts in it could act for the visitor. }
  Result.WithHeader('Content-Security-Policy', 'default-src ''none''; style-src ' +
    '''unsafe-inline''; img-src ''self'' data:; media-src ''self''; sandbox');
end;

procedure StorageRoutes;
begin
  Route.Get('/storage-files/{disk}/{path...}', ShowFile).Name('storage.file').Middleware(['signed']);
end;

{ S3 }

function StampOf(Time: TDateTime): string;
begin
  Result := FormatDateTime('yyyymmdd"T"hhnnss"Z"', Time);
end;

function SignatureKey(const Day, Region, Secret: string): string;
begin
  Result := HmacSha256('aws4_request', HmacSha256('s3', HmacSha256(Region, HmacSha256(Day,
    'AWS4' + Secret))));
end;

{ https://host/path as its host and path }
procedure SplitUrl(const Url: string; out Host, Path: string);
var
  Start: Integer;
begin
  Host := System.Copy(Url, Pos('://', Url) + 3, MaxInt);
  Start := Pos('/', Host + '/');
  Path := System.Copy(Host, Start, MaxInt);
  if Path = '' then
    Path := '/';
  SetLength(Host, Start - 1);
end;

function SignedS3Url(const Method, Url, Region, Key, Secret, Token: string; Time: TDateTime;
  Seconds: Integer): string;
var
  Host, Path, Scope, Query, Text: string;
begin
  SplitUrl(Url, Host, Path);
  Scope := FormatDateTime('yyyymmdd', Time) + '/' + Region + '/s3/aws4_request';
  { In the order of their names }
  Query := 'X-Amz-Algorithm=AWS4-HMAC-SHA256&X-Amz-Credential=' + UrlEncode(Key + '/' + Scope) +
    '&X-Amz-Date=' + StampOf(Time) + '&X-Amz-Expires=' + IntToStr(Seconds) +
    IfThen(Token <> '', '&X-Amz-Security-Token=' + UrlEncode(Token)) +
    '&X-Amz-SignedHeaders=host';
  Text := Method + #10 + Path + #10 + Query + #10'host:' + Host + #10#10'host'#10'UNSIGNED-PAYLOAD';
  Text := 'AWS4-HMAC-SHA256'#10 + StampOf(Time) + #10 + Scope + #10 + ToHex(Sha256(Text));
  Result := Url + '?' + Query + '&X-Amz-Signature=' + ToHex(HmacSha256(Text,
    SignatureKey(FormatDateTime('yyyymmdd', Time), Region, Secret)));
end;

function TS3Disk.Setting(const Name, Default: string): string;
begin
  { The disk s3 has the names of Laravel. Others may leave out what is the same for them. }
  if FName <> 's3' then
  begin
    Result := Env('DISK_' + UpperCase(FName) + '_' + Name);
    if Result <> '' then Exit;
    if Name = 'URL' then Exit(Default);
  end;
  if (Name = 'KEY') or (Name = 'SECRET') then
    Result := Env('AWS_' + IfThen(Name = 'KEY', 'ACCESS_KEY_ID', 'SECRET_ACCESS_KEY'), Default)
  else if Name = 'REGION' then
    Result := Env('AWS_DEFAULT_REGION', Default)
  else if Name = 'TOKEN' then
    Result := Env('AWS_SESSION_TOKEN', Default)
  else if Name = 'USE_PATH_STYLE' then
    Result := Env('AWS_USE_PATH_STYLE_ENDPOINT', Default)
  else
    Result := Env('AWS_' + Name, Default);
end;

function TS3Disk.Region: string;
begin
  Result := Setting('REGION', 'us-east-1');
end;

function TS3Disk.Address: string;
var
  Bucket: string;
  At: Integer;
begin
  Bucket := Setting('BUCKET');
  if Bucket = '' then
    raise EStorage.CreateFmt('The disk %s needs a bucket in .env: AWS_BUCKET.', [FName]);
  Result := Setting('ENDPOINT', 'https://s3.' + Region + '.amazonaws.com');
  while EndsWith('/', Result) do
    SetLength(Result, Length(Result) - 1);
  { A certificate for *.s3... does not cover a name with points. }
  if (LowerCase(Setting('USE_PATH_STYLE')) = 'true') or (Pos('.', Bucket) > 0) then
    Exit(Result + '/' + Bucket);
  At := Pos('://', Result) + 3;
  Result := System.Copy(Result, 1, At - 1) + Bucket + '.' + System.Copy(Result, At, MaxInt);
end;

function TS3Disk.Send(const Method, Path, Query, Body: string;
  const Headers: array of string): IHttpResponse;
var
  Url, Host, Place, Scope, Text, Names, All, Digest: string;
  Time: TDateTime;
  Sorted: TStringList;
  Request: IHttpRequest;
  I: Integer;
begin
  Url := Address + '/' + EncodedPath(Path);
  SplitUrl(Url, Host, Place);
  Time := LocalTimeToUniversal(Now);
  Scope := FormatDateTime('yyyymmdd', Time) + '/' + Region + '/s3/aws4_request';
  Digest := ToHex(Sha256(Body));
  Sorted := TStringList.Create;
  try
    Sorted.Add('host:' + Host);
    Sorted.Add('x-amz-content-sha256:' + Digest);
    Sorted.Add('x-amz-date:' + StampOf(Time));
    if Setting('TOKEN') <> '' then
      Sorted.Add('x-amz-security-token:' + Setting('TOKEN'));
    for I := 0 to Length(Headers) div 2 - 1 do
      Sorted.Add(LowerCase(Headers[I * 2]) + ':' + Headers[I * 2 + 1]);
    Sorted.Sort;
    Names := '';
    All := '';
    Request := Http.Request.Timeout(StrToIntDef(Setting('TIMEOUT'), 60)).WithoutRedirecting;
    for I := 0 to Sorted.Count - 1 do
    begin
      Text := System.Copy(Sorted[I], 1, Pos(':', Sorted[I]) - 1);
      Names := Names + IfThen(I > 0, ';') + Text;
      All := All + Sorted[I] + #10;
      if (Text <> 'host') and (Text <> 'content-type') then
        Request := Request.WithHeader(Text, System.Copy(Sorted[I], Length(Text) + 2, MaxInt));
    end;
  finally
    Sorted.Free;
  end;
  Text := Method + #10 + Place + #10 + Query + #10 + All + #10 + Names + #10 + Digest;
  Text := 'AWS4-HMAC-SHA256'#10 + StampOf(Time) + #10 + Scope + #10 + ToHex(Sha256(Text));
  Request := Request.WithHeader('Authorization', 'AWS4-HMAC-SHA256 Credential=' + Setting('KEY') +
    '/' + Scope + ', SignedHeaders=' + Names + ', Signature=' + ToHex(HmacSha256(Text,
    SignatureKey(FormatDateTime('yyyymmdd', Time), Region, Setting('SECRET')))));
  if (Method = 'PUT') or (Method = 'POST') then
  begin
    Text := 'application/octet-stream';
    for I := 0 to Length(Headers) div 2 - 1 do
      if SameText(Headers[I * 2], 'content-type') then
        Text := Headers[I * 2 + 1];
    Request := Request.WithBody(Body, Text);
  end;
  Result := Request.Send(Method, Url + IfThen(Query <> '', '?') + Query);
end;

{ The text of the first <Name> behind At, which moves behind it. '' when there is none }
function XmlText(const Xml, Name: string; var At: Integer): string;
var
  Start, Stop: Integer;
begin
  Result := '';
  Start := PosEx('<' + Name + '>', Xml, At);
  if Start = 0 then
  begin
    At := 0;
    Exit;
  end;
  Inc(Start, Length(Name) + 2);
  Stop := PosEx('</' + Name + '>', Xml, Start);
  Result := System.Copy(Xml, Start, Stop - Start);
  At := Stop;
end;

procedure NeedSuccess(Disk: TDisk; const Response: IHttpResponse; const What: string);
var
  At: Integer;
  Text: string;
begin
  if Response.Successful then Exit;
  At := 1;
  Text := XmlText(Response.Body, 'Code', At);
  At := 1;
  if Text <> '' then
    Text := Text + ': ' + XmlText(Response.Body, 'Message', At);
  raise EStorage.CreateFmt('%s on the disk %s has failed with %d. %s', [What, Disk.Name,
    Response.Status, Text]);
end;

procedure TS3Disk.List(const Prefix: string; Deep: Boolean; Files, Folders: TStrings);
var
  Response: IHttpResponse;
  Next, Query, Name: string;
  At: Integer;
begin
  Next := '';
  repeat
    { The names of the values are in order for the signature. }
    Query := IfThen(Next <> '', 'continuation-token=' + UrlEncode(Next) + '&') +
      IfThen(not Deep, 'delimiter=%2F&') + 'encoding-type=url&list-type=2&prefix=' +
      UrlEncode(Prefix);
    Response := Send('GET', '', Query, '', []);
    NeedSuccess(Self, Response, 'The list of files');
    At := 1;
    repeat
      Name := UrlDecode(XmlText(Response.Body, 'Key', At), True);
      { Some programs make empty files that stand for folders. }
      if (Name <> '') and not EndsWith('/', Name) then
        Files.Add(Name);
    until At = 0;
    At := Pos('<CommonPrefixes>', Response.Body);
    while At > 0 do
    begin
      Name := UrlDecode(XmlText(Response.Body, 'Prefix', At), True);
      if At > 0 then
        Folders.Add(System.Copy(Name, 1, Length(Name) - 1));
      if At > 0 then
        At := PosEx('<CommonPrefixes>', Response.Body, At);
    end;
    At := 1;
    Next := XmlText(Response.Body, 'NextContinuationToken', At);
  until Next = '';
end;

procedure TS3Disk.DoPut(const Path, Content: string; Visible: Boolean);
var
  Response: IHttpResponse;
begin
  if Visible then
    Response := Send('PUT', Path, '', Content, ['Content-Type', MimeType(Path), 'x-amz-acl',
      'public-read'])
  else
    Response := Send('PUT', Path, '', Content, ['Content-Type', MimeType(Path)]);
  NeedSuccess(Self, Response, 'Writing "' + Path + '"');
end;

{ A large file goes in parts, as S3 takes no more than 5 GB at once. }
procedure TS3Disk.DoPutFile(const Path, FileName: string; Visible: Boolean);
const
  MB = 1024 * 1024;
  MaxParts = 10000;
var
  Response: IHttpResponse;
  Stream: TStream;
  Id, List, Tag, Text: string;
  Part, Size: Int64;
  At, Number: Integer;
begin
  Stream := OpenToRead(FileName);
  try
    if Stream.Size <= 32 * MB then
    begin
      inherited DoPutFile(Path, FileName, Visible);
      Exit;
    end;
    Part := Max(16 * MB, Stream.Size div (MaxParts - 1) + 1);
    if Visible then
      Response := Send('POST', Path, 'uploads=', '', ['Content-Type', MimeType(Path), 'x-amz-acl',
        'public-read'])
    else
      Response := Send('POST', Path, 'uploads=', '', ['Content-Type', MimeType(Path)]);
    NeedSuccess(Self, Response, 'Writing "' + Path + '"');
    At := 1;
    Id := XmlText(Response.Body, 'UploadId', At);
    if Id = '' then
      raise EStorage.CreateFmt('The disk %s has given no number for "%s".', [FName, Path]);
    try
      List := '';
      Number := 0;
      while Stream.Position < Stream.Size do
      begin
        Inc(Number);
        Size := Min(Part, Stream.Size - Stream.Position);
        SetLength(Text, Size);
        Stream.ReadBuffer(Text[1], Size);
        Response := Send('PUT', Path, 'partNumber=' + IntToStr(Number) + '&uploadId=' + UrlEncode(Id),
          Text, []);
        NeedSuccess(Self, Response, Format('Writing part %d of "%s"', [Number, Path]));
        Tag := Response.Header('ETag');
        List := List + Format('<Part><PartNumber>%d</PartNumber><ETag>%s</ETag></Part>', [Number,
          EscapeHtml(Tag)]);
      end;
      Response := Send('POST', Path, 'uploadId=' + UrlEncode(Id), '<CompleteMultipartUpload>' + List +
        '</CompleteMultipartUpload>', []);
      NeedSuccess(Self, Response, 'Writing "' + Path + '"');
      { This one can fail after it has said 200. }
      if Pos('<Error>', Response.Body) > 0 then
        raise EStorage.CreateFmt('The parts of "%s" cannot be put together on the disk %s.', [Path, FName]);
    except
      { Parts cost money as long as they are there. }
      try
        Send('DELETE', Path, 'uploadId=' + UrlEncode(Id), '', []);
      except
        on E: Exception do ;
      end;
      raise;
    end;
  finally
    Stream.Free;
  end;
end;

function TS3Disk.DoGet(const Path: string; out Content: string): Boolean;
var
  Response: IHttpResponse;
begin
  Response := Send('GET', Path, '', '', []);
  Result := Response.Status <> 404;
  if not Result then Exit;
  NeedSuccess(Self, Response, 'Reading "' + Path + '"');
  Content := Response.Body;
end;

function TS3Disk.DoDelete(const Path: string): Boolean;
var
  Response: IHttpResponse;
begin
  { The service does not say whether there was one. }
  Response := Send('DELETE', Path, '', '', []);
  Result := Response.Status <> 404;
  if Result then
    NeedSuccess(Self, Response, 'Deleting "' + Path + '"');
end;

function TS3Disk.Find(const Path: string; out Size: Int64; out Time: TDateTime): Boolean;
var
  Response: IHttpResponse;
begin
  Size := 0;
  Time := 0;
  Response := Send('HEAD', Path, '', '', []);
  Result := Response.Status <> 404;
  if not Result then Exit;
  NeedSuccess(Self, Response, 'Looking for "' + Path + '"');
  Size := StrToInt64Def(Response.Header('Content-Length'), 0);
  TryParseHttpDate(Response.Header('Last-Modified'), Time);
end;

procedure TS3Disk.Copy(const Source, Target: string);
var
  Response: IHttpResponse;
begin
  Response := Send('PUT', Clean(Target), '', '', ['x-amz-copy-source', '/' + Setting('BUCKET') +
    '/' + EncodedPath(Clean(Source))]);
  if Response.Status = 404 then
    NoFile(Self, Source);
  NeedSuccess(Self, Response, 'Copying "' + Source + '"');
  { An error can come after the status, as copying a large file takes long. }
  if Pos('<Error>', Response.Body) > 0 then
    raise EStorage.CreateFmt('Copying "%s" on the disk %s has failed.', [Source, FName]);
end;

function TS3Disk.Url(const Path: string): string;
begin
  Result := Setting('URL');
  if Result = '' then
    Result := Address;
  while EndsWith('/', Result) do
    SetLength(Result, Length(Result) - 1);
  Result := Result + '/' + EncodedPath(Clean(Path));
end;

function TS3Disk.TemporaryUrl(const Path: string; Minutes: Integer): string;
begin
  if (Minutes < 1) or (Minutes > 7 * 24 * 60) then
    raise EStorage.Create('A temporary address works for one minute to seven days.');
  Result := SignedS3Url('GET', Address + '/' + EncodedPath(Clean(Path)), Region, Setting('KEY'),
    Setting('SECRET'), Setting('TOKEN'), LocalTimeToUniversal(Now), Minutes * 60);
end;

{ Storage }

function NewDisk(const Name: string): TDisk;
var
  Driver, Root, Url: string;
  I: Integer;
begin
  for I := 1 to Length(Name) do
    if not (Name[I] in ['a'..'z', 'A'..'Z', '0'..'9', '_']) then
      raise EStorage.CreateFmt('"%s" is not the name of a disk.', [Name]);
  Driver := LowerCase(Env('DISK_' + UpperCase(Name) + '_DRIVER'));
  if Driver = '' then
    if Name = 's3' then
      Driver := 's3'
    else if (Name = 'local') or (Name = 'public') then
      Driver := 'local';
  if Driver = 's3' then Exit(TS3Disk.Create(Name));
  if Driver <> 'local' then
    raise EStorage.CreateFmt('There is no disk "%s". DISK_%s_DRIVER in .env can be local or s3.',
      [Name, UpperCase(Name)]);
  Root := Env('DISK_' + UpperCase(Name) + '_ROOT');
  Url := Env('DISK_' + UpperCase(Name) + '_URL');
  if Name = 'public' then
  begin
    if Root = '' then
      Root := 'storage/app/public';
    if Url = '' then
      Url := '/storage';
  end
  else if Root = '' then
    Root := 'storage/app' + IfThen(Name <> 'local', '/' + Name);
  if not IsFullPath(Root) then
    Root := BasePath(Root);
  Result := TLocalDisk.Create(Name);
  TLocalDisk(Result).FRoot := ExcludeTrailingPathDelimiter(Root);
  while EndsWith('/', Url) do
    SetLength(Url, Length(Url) - 1);
  TLocalDisk(Result).FUrl := Url;
end;

function DiskName(const Name: string): string;
begin
  Result := Name;
  if Result = '' then
    Result := Env('FILESYSTEM_DISK', 'local');
end;

class function Storage.Disk(const Name: string): TDisk;
var
  Index: Integer;
begin
  EnterCriticalSection(Lock);
  try
    Index := Disks.IndexOf(DiskName(Name));
    if Index < 0 then
      Index := Disks.AddObject(DiskName(Name), NewDisk(DiskName(Name)));
    Result := TDisk(Disks.Objects[Index]);
  finally
    LeaveCriticalSection(Lock);
  end;
end;

class function Storage.Fake(const Name: string): TDisk;
var
  Item: TLocalDisk;
  Index: Integer;
begin
  Item := TLocalDisk.Create(DiskName(Name));
  Item.FRoot := BasePath('storage/framework/testing/disks');
  if DirectoryExists(Item.FRoot + '/' + Item.Name) then
    Item.DeleteDirectory(Item.Name);
  Item.FRoot := Item.FRoot + '/' + Item.Name;
  Item.FUrl := '/storage';
  EnterCriticalSection(Lock);
  try
    Index := Disks.IndexOf(Item.Name);
    if Index >= 0 then
      Disks.Delete(Index);
    Disks.AddObject(Item.Name, Item);
  finally
    LeaveCriticalSection(Lock);
  end;
  Result := Item;
end;

class procedure Storage.StopFaking;
begin
  EnterCriticalSection(Lock);
  try
    Disks.Clear;
  finally
    LeaveCriticalSection(Lock);
  end;
end;

class function Storage.Exists(const Path: string): Boolean;
begin
  Result := Disk.Exists(Path);
end;

class function Storage.Missing(const Path: string): Boolean;
begin
  Result := Disk.Missing(Path);
end;

class function Storage.Get(const Path: string): string;
begin
  Result := Disk.Get(Path);
end;

class procedure Storage.Put(const Path, Content: string; Visible: Boolean);
begin
  Disk.Put(Path, Content, Visible);
end;

class function Storage.PutFile(const Dir: string; Upload: TUploadedFile): string;
begin
  Result := Disk.PutFile(Dir, Upload);
end;

class procedure Storage.Append(const Path, Text: string);
begin
  Disk.Append(Path, Text);
end;

class function Storage.Delete(const Path: string): Boolean;
begin
  Result := Disk.Delete(Path);
end;

class procedure Storage.Copy(const Source, Target: string);
begin
  Disk.Copy(Source, Target);
end;

class procedure Storage.Move(const Source, Target: string);
begin
  Disk.Move(Source, Target);
end;

class function Storage.Size(const Path: string): Int64;
begin
  Result := Disk.Size(Path);
end;

class function Storage.Files(const Dir: string): TStringArray;
begin
  Result := Disk.Files(Dir);
end;

class function Storage.AllFiles(const Dir: string): TStringArray;
begin
  Result := Disk.AllFiles(Dir);
end;

class function Storage.Url(const Path: string): string;
begin
  Result := Disk.Url(Path);
end;

class function Storage.TemporaryUrl(const Path: string; Minutes: Integer): string;
begin
  Result := Disk.TemporaryUrl(Path, Minutes);
end;

class function Storage.Response(const Path: string): TResponse;
begin
  Result := Disk.Response(Path);
end;

class function Storage.Download(const Path, FileName: string): TResponse;
begin
  Result := Disk.Download(Path, FileName);
end;

{ For TUploadedFile.Store }
procedure StoreUpload(const Disk, Path: string; Upload: TUploadedFile);
begin
  Storage.Disk(Disk).PutUpload(Path, Upload);
end;

initialization
  InitCriticalSection(Lock);
  Disks := TStringList.Create(True);
  Disks.CaseSensitive := True;
  StoreOnDisk := StoreUpload;
  RegisterRoutes(StorageRoutes, True);
end.
