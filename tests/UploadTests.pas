{ Uploads that a module looks at. A function of this program takes the place of the module. }
unit UploadTests;

{$mode delphi}{$H+}

interface

procedure TestUploads;

implementation

uses
  SysUtils, Classes, Math, ssockets, Testing, Paravel.Support, Paravel.Server, Paravel.Http,
  Paravel.Routing, Paravel.Application, Paravel.Cache, Paravel.Validation, Paravel.Storage, Paravel.Uploads;

type
  { As the ones of misihi-nano are called }
  EModuleGone = class(Exception);
  EModuleBusy = class(Exception);

  TPictureUpload = class(TUploadHandler)
  public
    function Rules: string; override;
    procedure Store(Upload: TUploadedFile); override;
  end;

  TFilmUpload = class(TUploadHandler)
  public
    function Allow: string; override;
    function Block: string; override;
    function MaxSize: Int64; override;
  end;

  TLoop = class(TThread)
  protected
    procedure Execute; override;
  end;

var
  Server: TWebServer;
  { What the module does while Hold is set, and how often it was asked }
  Hold: Boolean;
  Asked: Integer;
  { What it was told, and what it has read at the end of the file }
  Allowed, LastByte: string;

function Module(const Name, Func: string; const Data: RawByteString; Progress: TUploadProgress;
  Source: TUploadSource; Size: Int64): RawByteString;
var
  Text: string;
  Settings: TData;
begin
  InterlockedIncrement(Asked);
  Settings := ParseJson(Data);
  Allowed := Settings['allow'].AsString + '|' + Settings['block'].AsString + '|' + Settings['pixels'].AsString;
  Text := Source(0, Min(Size, 20));
  LastByte := Source(Size - 1, 5);
  if Assigned(Progress) then
    Progress(40);
  while Hold do
    Sleep(5);
  if (Name <> 'upload') or (Func <> 'check') then
    raise Exception.Create('Another function: ' + Func);
  if Text = 'gone' then
    raise EModuleGone.Create('The module has ended.');
  if Text = 'busy' then
    raise EModuleBusy.Create('No machine was free.');
  if Text = 'nonsense' then
    Exit('{"ok": true, "extension": "../x"}');
  if Settings['allow'].AsString = 'pgn' then
    Exit('{"ok": false, "reason": "settings", "detail": "There is no pgn."}');
  if Text = 'bad' then
    Exit('{"ok": false, "reason": "broken", "detail": "It is bad."}');
  if Text = 'text' then
    Exit('{"ok": true, "type": "text/plain", "extension": "txt"}');
  Result := '{"ok": true, "type": "image/png", "extension": "png", "width": 4, "height": 3}';
end;

function TPictureUpload.Rules: string;
begin
  Result := 'mimes:png';
end;

procedure TPictureUpload.Store(Upload: TUploadedFile);
begin
  if Upload.Content = 'no place' then
    raise Exception.Create('The disk is full.');
  Path := Upload.Store('pictures', 'public');
  Data['title'] := Upload.ClientName;
end;

function TFilmUpload.Allow: string;
begin
  Result := 'video';
end;

function TFilmUpload.Block: string;
begin
  Result := 'avi';
end;

function TFilmUpload.MaxSize: Int64;
begin
  Result := 3;
end;

function StoreNow(Request: TRequest): TResponse;
begin
  Result := PlainText(Request.UploadedFile('file').Store('now', 'public'));
end;

function CheckNow(Request: TRequest): TResponse;
begin
  Request.Validate(['file', 'required|inspected|mimes:png']);
  Result := PlainText('good');
end;

procedure TLoop.Execute;
begin
  Server.Run;
end;

function FormOf(const Text: string): string;
begin
  Result := '--b'#13#10'Content-Disposition: form-data; name="file"; filename="C:\가.png"'#13#10 +
    'Content-Type: image/png'#13#10#13#10 + Text + #13#10'--b--'#13#10;
end;

function Ask(const Method, Path: string; out Status: Integer; const Text: string = ''): TData;
var
  Reply: TServerReply;
begin
  Reply := Application.Handle(Method, Path, Text, 'multipart/form-data; boundary=b', '',
    'Accept: application/json');
  Status := Reply.Status;
  Result := TData.Null;
  if StartsWith('{', Reply.Body) then
    Result := ParseJson(Reply.Body);
  Reply.Free;
end;

{ Until the state is one of these }
function Await(const Url, States: string): TData;
var
  I, Status: Integer;
begin
  for I := 1 to 600 do
  begin
    Result := Ask('GET', Url, Status);
    if Pos(' ' + Result['state'].AsString + ' ', ' ' + States + ' ') > 0 then Exit;
    Sleep(5);
  end;
  Check(False, 'It never was ' + States + ' but ' + ToJson(Result));
end;

function Start: string;
var
  Status: Integer;
  Data: TData;
begin
  Data := Ask('POST', '/pictures', Status);
  CheckEquals(201, Status, 'a new upload');
  Result := Data['url'].AsString;
  CheckEquals('/pictures/' + Data['id'].AsString, Result, 'its address');
end;

{ The last state of a file with this text }
function EndOf(const Text: string): TData;
var
  Status: Integer;
  Url: string;
begin
  Url := Start;
  Ask('POST', Url, Status, FormOf(Text));
  CheckEquals(202, Status, 'taken: ' + Text);
  Result := Await(Url, 'done failed');
end;

procedure TestStates(Disk: TDisk);
var
  Url, Id: string;
  Data: TData;
  Status: Integer;
begin
  Url := Start;
  Id := Copy(Url, 11, MaxInt);
  CheckEquals('waiting', Ask('GET', Url, Status)['state'].AsString, 'before the file');
  Hold := True;
  Data := Ask('POST', Url, Status, FormOf('picture'));
  CheckEquals(202, Status, 'the answer does not wait for the module');
  CheckEquals('queued', Data['state'].AsString, 'and says so');
  repeat
    Data := Await(Url, 'checking');
  until (Data['progress'].AsInteger = 40) or (Failures > 0);
  CheckEquals('가.png', Data['file']['name'].AsString, 'the name without its folder');
  { The other programs see it in the cache. }
  Sleep(700);
  CheckEquals(40, Cache.Get('upload:' + Id)['progress'].AsInteger, 'in the cache');
  Ask('POST', Url, Status, FormOf('picture'));
  CheckEquals(409, Status, 'only one file');
  Hold := False;
  Data := Await(Url, 'done failed');
  CheckEquals('done', Data['state'].AsString, 'the end');
  CheckEquals(100, Data['progress'].AsInteger, 'all of it');
  CheckEquals(4, Data['file']['width'].AsInteger, 'what the module knows');
  CheckEquals('가.png', Data['data']['title'].AsString, 'what the handler says');
  Check(not Data.Has('path') and not Data.Has('user'), 'the visitor does not see where it is');
  Data := Uploads.Find(Id);
  CheckEquals('picture', Disk.Get(Data['path'].AsString), 'the program does');
  Check(EndsWith('.png', Data['path'].AsString), 'with the right extension');

  Ask('GET', '/pictures/' + StringOfChar('0', 40), Status);
  CheckEquals(404, Status, 'an unknown one');
  Ask('GET', '/pictures/x', Status);
  CheckEquals(404, Status, 'no number');
  Url := Start;
  Ask('POST', Url, Status, '--b--'#13#10);
  CheckEquals(422, Status, 'no file');
  CheckEquals('waiting', Ask('GET', Url, Status)['state'].AsString, 'it can still come');
  { It belongs to a user who is not here. }
  Data := Cache.Get('upload:' + Id);
  Data['user'] := '7';
  Cache.Put('upload:' + Id, Data, 60);
  Ask('GET', '/pictures/' + Id, Status);
  CheckEquals(404, Status, 'that of somebody else');
end;

{ A part of a file }
function Send(const Url: string; At: Int64; const Bytes: string; out Status: Integer): TData;
var
  Reply: TServerReply;
begin
  Reply := Application.Handle('PUT', Url + '?at=' + IntToStr(At), Bytes, 'application/octet-stream', '',
    'Accept: application/json');
  Status := Reply.Status;
  Result := TData.Null;
  if StartsWith('{', Reply.Body) then
    Result := ParseJson(Reply.Body);
  Reply.Free;
end;

function Begin_(const Path, Form: string; out Status: Integer): TData;
var
  Reply: TServerReply;
begin
  Reply := Application.Handle('POST', Path, Form, 'application/x-www-form-urlencoded', '',
    'Accept: application/json');
  Status := Reply.Status;
  Result := ParseJson(Reply.Body);
  Reply.Free;
end;

procedure TestParts(Disk: TDisk);
var
  Data: TData;
  Url, Whole, Id: string;
  Status, Before: Integer;
begin
  Whole := StringOfChar('a', 1000000) + StringOfChar('b', 1000000) + 'end';
  Data := Begin_('/pictures', 'size=2000003&name=C%3A%5Cx%5C%EA%B0%80.png&type=image/png', Status);
  CheckEquals(201, Status, 'a large one');
  CheckEquals(8 * 1024 * 1024, Data['part'].AsInteger, 'the size of the parts');
  Url := Data['url'].AsString;
  Id := Data['id'].AsString;
  Send(Url, 5, 'x', Status);
  CheckEquals(409, Status, 'not the first part');
  Data := Send(Url, 0, Copy(Whole, 1, 1000000), Status);
  CheckEquals(200, Status, 'the first part');
  CheckEquals('receiving 49 1000000', Data['state'].AsString + ' ' + Data['progress'].AsString + ' ' +
    Data['received'].AsString, 'half of it');
  { The answer has got lost, and the page sends it again. }
  Data := Send(Url, 0, Copy(Whole, 1, 1000000), Status);
  CheckEquals(409, Status, 'the same part');
  CheckEquals(1000000, Data['received'].AsInteger, 'where to go on');
  Send(Url, 1000000, Whole, Status);
  CheckEquals(422, Status, 'more than the file');
  Send(Url, 1000000, '', Status);
  CheckEquals(422, Status, 'nothing');
  { Nobody has heard of it for a while. }
  Data := Cache.Get('upload:' + Id);
  Data['seen'] := Data['seen'].AsInteger - 100;
  Cache.Put('upload:' + Id, Data, 60);
  Data := Ask('GET', Url, Status);
  CheckEquals('failed interrupted 1 1000000', Data['state'].AsString + ' ' + Data['reason'].AsString + ' ' +
    Data['open'].AsString + ' ' + Data['received'].AsString, 'the page is gone');
  Before := Length(Disk.AllFiles);
  Data := Send(Url, 1000000, Copy(Whole, 1000001, MaxInt), Status);
  CheckEquals(202, Status, 'the last part, after a while');
  Data := Await(Url, 'done failed');
  CheckEquals('done', Data['state'].AsString, 'the end');
  CheckEquals('가.png', Data['file']['name'].AsString, 'its name');
  CheckEquals('d', LastByte, 'the module reads where it wants');
  CheckEquals(Before + 1, Length(Disk.AllFiles), 'one more');
  Check(Disk.Get(Uploads.Find(Id)['path'].AsString) = Whole, 'all of it in the right order');
  Send(Url, 0, 'x', Status);
  CheckEquals(409, Status, 'it has its file');

  Begin_('/pictures', 'size=0&name=a', Status);
  CheckEquals(422, Status, 'an empty one');
  Data := Begin_('/films', 'size=3145729&name=a.mp4', Status);
  CheckEquals(422, Status, 'larger than this address takes');
  CheckHas('too large', Data['message'].AsString, 'and says so');
  Begin_('/films', 'size=99999999999999999999&name=a.mp4', Status);
  CheckEquals(422, Status, 'no number');
  SetEnv('UPLOAD_MAX', '0');
  Begin_('/pictures', 'size=1000000000000000&name=a', Status);
  CheckEquals(503, Status, 'any size, but not more than the disk has');
  SetEnv('UPLOAD_MAX', '1024');
  Begin_('/pictures', 'size=2000000000', Status);
  CheckEquals(422, Status, 'the usual limit');

  { The rest of a file has gone. }
  Data := Begin_('/films', 'size=10', Status);
  Url := Data['url'].AsString;
  Send(Url, 0, '12345', Status);
  DeleteFile(BasePath('storage/uploads/' + Data['id'].AsString + '.part'));
  Data := Send(Url, 5, '67890', Status);
  CheckEquals(409, Status, 'nothing to go on with');
  CheckEquals('failed', Data['state'].AsString, 'it has to begin again');
  Send(Url, 0, '12345', Status);
  CheckEquals(409, Status, 'with a new number');
end;

procedure TestTypes;
var
  Data: TData;
  Status: Integer;
begin
  EndOf('picture');
  CheckEquals('default||100', Allowed, 'without settings');
  SetEnv('UPLOAD_ALLOW', 'default,svg');
  SetEnv('UPLOAD_BLOCK', 'zip');
  SetEnv('UPLOAD_PIXELS', '200');
  EndOf('picture');
  CheckEquals('default,svg|zip|200', Allowed, 'the settings');
  Ask('POST', '/now', Status, FormOf('picture'));
  CheckEquals('default,svg|zip|200', Allowed, 'also without a page that waits');
  Data := Begin_('/films', 'size=7', Status);
  Send(Data['url'].AsString, 0, 'picture', Status);
  Await(Data['url'].AsString, 'done');
  CheckEquals('video|avi|200', Allowed, 'those of the address');
  SetEnv('UPLOAD_ALLOW', 'pgn');
  CheckEquals('unavailable', EndOf('picture')['reason'].AsString, 'a type that is written wrong');
  SetEnv('UPLOAD_ALLOW', 'default');
  SetEnv('UPLOAD_BLOCK', '');
  SetEnv('UPLOAD_PIXELS', '100');
end;

procedure TestRefusals(Disk: TDisk);
var
  Data: TData;
  Before: Integer;
  Url: string;
begin
  Before := Length(Disk.AllFiles);
  Data := EndOf('bad');
  CheckEquals('failed broken', Data['state'].AsString + ' ' + Data['reason'].AsString, 'a bad file');
  CheckEquals('The 가.png is damaged.', Data['message'].AsString, 'for people');
  CheckEquals('unreadable', EndOf('gone')['reason'].AsString, 'the module has ended');
  CheckEquals('unreadable', EndOf('nonsense')['reason'].AsString, 'the module says nonsense');
  CheckEquals('unavailable', EndOf('busy')['reason'].AsString, 'no machine');
  CheckEquals('invalid', EndOf('text')['reason'].AsString, 'the rules');
  CheckEquals('not_stored', EndOf('no place')['reason'].AsString, 'the disk');
  CheckEquals(Before, Length(Disk.AllFiles), 'none of them is stored');
  { The program that had it has gone. }
  Url := Start;
  Data := Cache.Get('upload:' + Copy(Url, 11, MaxInt));
  Data['state'] := 'checking';
  Data['seen'] := Data['seen'].AsInteger - 100;
  Cache.Put('upload:' + Copy(Url, 11, MaxInt), Data, 60);
  CheckEquals('interrupted', Await(Url, 'failed')['reason'].AsString, 'nobody works on it');

end;

procedure TestStoreNow(Disk: TDisk);
var
  Reply: TServerReply;
  Status, Before: Integer;
begin
  Before := Asked;
  Reply := Application.Handle('POST', '/now', FormOf('picture'), 'multipart/form-data; boundary=b', '', '');
  Check(EndsWith('.png', Reply.Body), 'stored at once: ' + Reply.Body);
  CheckEquals(Before + 1, Asked, 'it was looked at once');
  Reply.Free;
  Before := Length(Disk.AllFiles);
  Ask('POST', '/now', Status, FormOf('bad'));
  CheckEquals(422, Status, 'not stored');
  Ask('POST', '/now', Status, FormOf('busy'));
  CheckEquals(503, Status, 'no machine');
  CheckEquals(Before, Length(Disk.AllFiles), 'nothing new');
  Before := Asked;
  Ask('POST', '/check', Status, FormOf('picture'));
  CheckEquals(200, Status, 'the rule');
  CheckEquals(Before + 1, Asked, 'the rule asks once');
  CheckHas('damaged', ToJson(Ask('POST', '/check', Status, FormOf('bad'))), 'its message');
  CheckEquals(422, Status, 'the status of the rule');
end;

{ With a server, because only it knows how much has come }
procedure TestReceiving;
var
  Loop: TLoop;
  Port: Integer;
  Url, Body, Head: string;
  Socket: TInetSocket;
  Data: TData;

  procedure Connect(Size: Integer);
  begin
    Socket := TInetSocket.Create('127.0.0.1', Server.Port);
    Head := Format('POST %s?a=b HTTP/1.1'#13#10'Host: x'#13#10'Content-Length: %d'#13#10 +
      'Content-Type: multipart/form-data; boundary=b'#13#10#13#10, [Url, Size]);
    Socket.WriteBuffer(Head[1], Length(Head));
  end;

begin
  Server := TWebServer.Create(HandleRequest);
  Server.BodyLimit := 1000000;
  for Port := 18291 to 18320 do
    try
      Server.Listen('127.0.0.1', Port);
      Break;
    except
      on E: EServer do Continue;
    end;
  Loop := TLoop.Create(False);
  try
    Url := Start;
    Body := FormOf(StringOfChar('x', 400000));
    Connect(Length(Body));
    Socket.WriteBuffer(Body[1], Length(Body) div 2);
    Data := Await(Url, 'receiving');
    while (Data['progress'].AsInteger < 49) and (Failures = 0) do
      Data := Await(Url, 'receiving');
    CheckEquals(Length(Body), Data['total'].AsInteger, 'all that comes');
    CheckEquals(Length(Body) div 2, Data['received'].AsInteger, 'what has come');
    Sleep(600);
    CheckEquals('receiving', Cache.Get('upload:' + Copy(Url, 11, MaxInt))['state'].AsString, 'in the cache');
    Socket.WriteBuffer(Body[Length(Body) div 2 + 1], Length(Body) - Length(Body) div 2);
    CheckEquals('done', Await(Url, 'done failed')['state'].AsString, 'the rest');
    Socket.Free;

    { The connection breaks, and the browser tries again. }
    Url := Start;
    Connect(Length(Body));
    Socket.WriteBuffer(Body[1], 50000);
    Await(Url, 'receiving');
    Socket.Free;
    CheckEquals('interrupted', Await(Url, 'failed')['reason'].AsString, 'broken off');
    Connect(Length(Body));
    Socket.WriteBuffer(Body[1], Length(Body));
    CheckEquals('done', Await(Url, 'done')['state'].AsString, 'again');
    Socket.Free;

    Url := Start;
    Connect(2000000);
    CheckEquals('too_large', Await(Url, 'failed')['reason'].AsString, 'more than the server takes');
    Socket.Free;
  finally
    Server.Stop;
    Loop.WaitFor;
    Loop.Free;
    FreeAndNil(Server);
  end;
end;

function CountOfFiles(const Dir: string): Integer;
var
  Search: TSearchRec;
begin
  Result := 0;
  if FindFirst(Dir + '/*', faAnyFile, Search) = 0 then
    repeat
      if Search.Attr and faDirectory = 0 then
        Inc(Result);
    until FindNext(Search) <> 0;
  FindClose(Search);
end;

procedure TestUploads;
var
  Scope: TScope;
  Disk: TDisk;
begin
  Scope := TScope.Create;
  Uploads.InspectWith(Module);
  Uploads.Routes('/pictures', TPictureUpload);
  Uploads.Routes('/films', TFilmUpload);
  Route.Post('/now', StoreNow);
  Route.Post('/check', CheckNow);
  Route.ExceptCsrf(['pictures', 'pictures/*', 'films', 'films/*', 'now', 'check']);
  Disk := Storage.Fake('public');
  try
    TestStates(Disk);
    TestRefusals(Disk);
    TestParts(Disk);
    TestTypes;
    TestStoreNow(Disk);
    TestReceiving;
    Check(Uploads.IsIdle, 'nothing is left');
    CheckEquals(0, CountOfFiles(BasePath('storage/uploads')), 'also not on the disk');
  finally
    Hold := False;
    Storage.StopFaking;
    { The other tests store files without a module. }
    Uploads.InspectWith(nil);
    Scope.Free;
  end;
end;

end.
