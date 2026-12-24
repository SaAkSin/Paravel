{ Tests of streams, of websockets and of broadcasting, with a real server }
unit RealtimeTests;

{$mode delphi}{$H+}

interface

procedure TestStreams;

implementation

uses
  SysUtils, Classes, ssockets, Testing, Paravel.Support, Paravel.Server, Paravel.Http,
  Paravel.Routing, Paravel.Application, Paravel.HttpClient, Paravel.Livewire,
  Paravel.Model;

type
  TLoop = class(TThread)
  protected
    procedure Execute; override;
  end;

  TTyping = class(TLivewireComponent)
  private
    FText: string;
    procedure Write;
  protected
    procedure Define; override;
    function Render: TResponse; override;
  published
    property Text: string read FText write FText;
  end;

var
  Server: TWebServer;
  Loop: TLoop;
  { What the streams have done }
  Written: Integer;
  Stopped: Boolean;

procedure TLoop.Execute;
begin
  Server.Run;
end;

procedure StartServer;
var
  Port: Integer;
begin
  Server := TWebServer.Create(HandleRequest);
  Server.WorkerCount := 1;
  for Port := 18261 to 18290 do
    try
      Server.Listen('127.0.0.1', Port);
      Break;
    except
      on E: EServer do Continue;
    end;
  Application.Server := Server;
  Application.Quiet := True;
  Loop := TLoop.Create(False);
end;

procedure StopServer;
begin
  Server.Stop;
  Loop.WaitFor;
  Loop.Free;
  Application.Server := nil;
  Application.Quiet := False;
  Server.Free;
end;

{ Streams }

procedure Count(Output: TOutput);
var
  I: Integer;
begin
  for I := 1 to 3 do
    Output.WriteLine(CurrentRequest.Input('name').AsString + IntToStr(I));
end;

procedure Tell(Output: TOutput);
begin
  Output.Event('one'#10'two', 'news', '7');
  Output.Event(Pairs(['a', 1]));
  { Until the browser goes }
  while Output.Wait(20) do
    Inc(Written);
  Stopped := True;
end;

procedure Much(Output: TOutput);
var
  I: Integer;
begin
  for I := 1 to 40 do
    Output.Write(StringOfChar('x', 100000));
end;

procedure Fall(Output: TOutput);
begin
  Output.Write('before');
  raise EParavel.Create('It fell.');
end;

function CountPage(Request: TRequest): TResponse;
begin
  Result := Stream(Count);
end;

function TellPage(Request: TRequest): TResponse;
begin
  Result := EventStream(Tell);
end;

function MuchPage(Request: TRequest): TResponse;
begin
  Result := Stream(Much);
end;

function FallPage(Request: TRequest): TResponse;
begin
  Result := Stream(Fall);
end;

function SavePage(Request: TRequest): TResponse;
begin
  Result := StreamDownload(Count, 'a b.csv');
end;

function QuickPage(Request: TRequest): TResponse;
begin
  Result := PlainText('quick');
end;

procedure TTyping.Define;
begin
  Action('write', Write);
end;

procedure TTyping.Write;
begin
  Stream('answer', '한 <b>');
  StreamHtml('answer', '<i>x</i>', True);
  Text := 'all';
end;

function TTyping.Render: TResponse;
begin
  Result := HtmlText('<div><p wire:stream="answer">' + Text + '</p></div>');
end;

function Connect: TInetSocket;
begin
  Result := TInetSocket.Create('127.0.0.1', Server.Port);
  Result.IOTimeout := 5000;
end;

procedure SendText(Socket: TInetSocket; const Text: string);
begin
  Socket.WriteBuffer(Text[1], Length(Text));
end;

{ Reads until Text has come, or the connection ends }
function ReadTo(Socket: TInetSocket; const Text: string): string;
var
  Buffer: array[0..4095] of Char;
  Got: Integer;
begin
  Result := '';
  while (Text = '') or (Pos(Text, Result) = 0) do
  begin
    Got := Socket.Read(Buffer, SizeOf(Buffer));
    if Got <= 0 then Exit;
    Result := Result + Copy(Buffer, 1, Got);
  end;
end;

procedure WaitFor(var Flag: Boolean);
var
  I: Integer;
begin
  for I := 1 to 300 do
    if not Flag then
      Sleep(10);
end;

procedure TestStreams;
var
  Socket, Second: TInetSocket;
  Base, Text: string;
  Answer: IHttpResponse;
  Reply: TServerReply;
  Raised: Boolean;
begin
  StartServer;
  try
    Base := 'http://127.0.0.1:' + IntToStr(Server.Port);
    Answer := Http.Get(Base + '/stream/count', ['name', 'n']);
    CheckEquals('n1'#10'n2'#10'n3'#10, Answer.Body, 'the whole stream');
    CheckEquals('chunked', Answer.Header('Transfer-Encoding'), 'in chunks');
    CheckEquals('', Http.Request.Head(Base + '/stream/count').Body, 'only the head');
    CheckEquals(4000000, Length(Http.Get(Base + '/stream/much').Body), 'more than fits at once');
    CheckHas('filename="a b.csv"', Http.Get(Base + '/stream/save').Header('Content-Disposition'),
      'a download');
    Raised := False;
    try
      Http.Get(Base + '/stream/fall');
    except
      on E: EHttpConnection do Raised := True;
    end;
    Check(Raised, 'a stream that breaks off is no complete answer');

    { An older browser, and the connection stays for the next request with a newer one }
    Socket := Connect;
    SendText(Socket, 'GET /stream/count HTTP/1.0'#13#10#13#10);
    Text := ReadTo(Socket, '');
    CheckEquals('1'#10'2'#10'3'#10, Copy(Text, Pos(#13#10#13#10, Text) + 4, MaxInt),
      'without chunks');
    Socket.Free;
    Socket := Connect;
    SendText(Socket, 'GET /stream/count HTTP/1.1'#13#10'Host: a'#13#10#13#10 +
      'GET /quick HTTP/1.1'#13#10'Host: a'#13#10#13#10);
    CheckHas(#13#10'0'#13#10#13#10'HTTP/1.1 200', ReadTo(Socket, 'quick'), 'the next answer');
    Socket.Free;

    { Events, while the only worker stays free for others }
    Socket := Connect;
    Second := Connect;
    Written := 0;
    Stopped := False;
    SendText(Socket, 'GET /stream/tell HTTP/1.1'#13#10'Host: a'#13#10#13#10);
    Text := ReadTo(Socket, '{"a":1}'#10#10);
    CheckHas('event: news'#10'id: 7'#10'data: one'#10'data: two'#10#10, Text, 'an event');
    CheckHas('Content-Type: text/event-stream', Text, 'its type');
    SendText(Second, 'GET /quick HTTP/1.1'#13#10'Host: a'#13#10#13#10);
    CheckHas('quick', ReadTo(Second, 'quick'), 'another request meanwhile');
    Check(not Stopped, 'it still runs');
    Socket.Free;
    Second.Free;
    WaitFor(Stopped);
    Check(Stopped, 'the browser has gone');

    { No more than allowed }
    Server.StreamLimit := 0;
    CheckEquals(503, Http.Get(Base + '/stream/count').Status, 'too many');
    Server.StreamLimit := 5;
    { A stream does not keep the server from ending. }
    Stopped := False;
    Socket := Connect;
    SendText(Socket, 'GET /stream/tell HTTP/1.1'#13#10'Host: a'#13#10#13#10);
    ReadTo(Socket, '{"a":1}');
  finally
    StopServer;
  end;
  Check(Stopped, 'it ends with the server');
  Socket.Free;

  { Without a server }
  Reply := Application.Handle('GET', '/stream/count');
  CheckEquals('1'#10'2'#10'3'#10, Reply.Body, 'for tests');
  Reply.Free;
  SetCurrentReply(nil);
end;

procedure Routes;
begin
  Route.Get('/stream/count', CountPage);
  Route.Get('/stream/tell', TellPage);
  Route.Get('/stream/much', MuchPage);
  Route.Get('/stream/fall', FallPage);
  Route.Get('/stream/save', SavePage);
  Route.Get('/quick', QuickPage);
end;

initialization
  RegisterRoutes(Routes);
  RegisterLivewire('typing', TTyping);
end.
