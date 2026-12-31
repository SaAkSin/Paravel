{ Uploads that a module looks at. A function of this program takes the place of the module. }
unit UploadTests;

{$mode delphi}{$H+}

interface

procedure TestUploads;

implementation

uses
  SysUtils, Classes, ssockets, Testing, Paravel.Support, Paravel.Server, Paravel.Http,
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

  TLoop = class(TThread)
  protected
    procedure Execute; override;
  end;

var
  Server: TWebServer;
  { What the module does while Hold is set, and how often it was asked }
  Hold: Boolean;
  Asked: Integer;

function Module(const Name, Func: string; const Data: RawByteString; Progress: TUploadProgress): RawByteString;
var
  Text: string;
begin
  InterlockedIncrement(Asked);
  Text := Copy(Data, 3 + Ord(Data[1]) + Ord(Data[2]) shl 8, MaxInt);
  if Assigned(Progress) then
    Progress(40);
  while Hold do
    Sleep(5);
  if (Name <> 'upload') or (Func <> 'inspect') then
    raise Exception.Create('Another function: ' + Func);
  if Text = 'gone' then
    raise EModuleGone.Create('The module has ended.');
  if Text = 'busy' then
    raise EModuleBusy.Create('No machine was free.');
  if Text = 'nonsense' then
    Exit('{"ok": true, "extension": "../x"}');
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

procedure TestRefusals(Disk: TDisk);
var
  Data: TData;
  Before, I, Status: Integer;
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

  { Two are in work, one waits, and there is no room for another one. }
  SetEnv('UPLOAD_QUEUE_LIMIT', '1');
  Hold := True;
  for I := 1 to 4 do
  begin
    Url := Start;
    Ask('POST', Url, Status, FormOf(StringOfChar('x', 700000)));
    if I = 4 then
      CheckEquals(503, Status, 'too much waits')
    else
      CheckEquals(202, Status, 'there is room');
    if I < 3 then
      Await(Url, 'checking');
  end;
  CheckEquals('unavailable', Await(Url, 'failed')['reason'].AsString, 'the page sees it');
  Hold := False;
  SetEnv('UPLOAD_QUEUE_LIMIT', '256');
  while not Uploads.IsIdle do
    Sleep(5);
  Ask('POST', Url, Status, FormOf('picture'));
  CheckEquals(202, Status, 'it may come again');
  CheckEquals('done', Await(Url, 'done failed')['state'].AsString, 'now there is room');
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

procedure TestUploads;
var
  Scope: TScope;
  Disk: TDisk;
begin
  Scope := TScope.Create;
  Uploads.InspectWith(Module);
  Uploads.Routes('/pictures', TPictureUpload);
  Route.Post('/now', StoreNow);
  Route.Post('/check', CheckNow);
  Route.ExceptCsrf(['pictures', 'pictures/*', 'now', 'check']);
  Disk := Storage.Fake('public');
  try
    TestStates(Disk);
    TestRefusals(Disk);
    TestStoreNow(Disk);
    TestReceiving;
    Check(Uploads.IsIdle, 'nothing is left');
  finally
    Hold := False;
    Storage.StopFaking;
    { The other tests store files without a module. }
    Uploads.InspectWith(nil);
    Scope.Free;
  end;
end;

end.
