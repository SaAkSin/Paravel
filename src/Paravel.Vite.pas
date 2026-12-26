{ Finds the files that Vite makes from resources/css and resources/js, as Laravel does.
  While "npm run dev" runs, the browser gets them from the server of Vite, whose address
  is in public/hot. Otherwise public/build/manifest.json tells what "npm run build" has
  made of them. Both files come from the plugin laravel-vite-plugin. Projects without
  Vite do not need any of this. }
unit Paravel.Vite;

{$mode delphi}{$H+}

interface

uses
  SysUtils, Paravel.Support, Paravel.View;

{ The tags for the head of a page, as @vite writes them. Entries is one name or a list,
  such as 'resources/js/app.js'. BuildDir is a directory in public. }
function ViteTags(const Entries: TData; const BuildDir: string = 'build'): string;
{ The address of one file, such as 'resources/images/logo.svg' }
function ViteAsset(const Name: string; const BuildDir: string = 'build'): string;
{ The address of the server of Vite, or nothing when it does not run. In production it
  is always nothing: a file that was left behind must not send visitors there. }
function ViteServer: string;
{ Whether a path in public belongs to a file with a hash in its name. Its content never
  changes, so browsers can keep it. }
function IsHashedAsset(const Path: string): Boolean;

var
  { More for each tag of a built file. Paravel.Livewire marks them, so that wire:navigate loads
    the whole page again when the files have changed. }
  BuiltTagAttributes: string = '';

implementation

uses
  Classes;

type
  TManifest = record
    FileName: string;
    Age: TDateTime;
    Size: Int64;
    Data: TData;
  end;

var
  Lock: TRTLCriticalSection;
  Manifests: array of TManifest;

function ViteServer: string;
var
  Name: string;
begin
  Result := '';
  if Env('APP_ENV', 'production') = 'production' then Exit;
  Name := BasePath('public/hot');
  if not FileExists(Name) then Exit;
  try
    Result := Trim(ReadFileText(Name));
  except
    { Vite has ended in this moment. }
    on EStreamError do Exit('');
  end;
  while EndsWith('/', Result) do
    SetLength(Result, Length(Result) - 1);
end;

function LoadManifest(const BuildDir: string): TData;
var
  Name: string;
  Search: TSearchRec;
  Found: Boolean;
  I: Integer;
begin
  Name := BasePath('public/' + BuildDir + '/manifest.json');
  Found := FindFirst(Name, 0, Search) = 0;
  FindClose(Search);
  if not Found then
    raise EParavel.CreateFmt('public/%s/manifest.json was not found. Vite makes it: ' +
      '"npm run dev" while you work on the program, or "npm run build" before it goes to a server.',
      [BuildDir]);
  EnterCriticalSection(Lock);
  try
    I := High(Manifests);
    while (I >= 0) and (Manifests[I].FileName <> Name) do
      Dec(I);
    if I < 0 then
    begin
      I := Length(Manifests);
      SetLength(Manifests, I + 1);
    end
    else if (Manifests[I].Age = Search.TimeStamp) and (Manifests[I].Size = Search.Size) then
      Exit(Manifests[I].Data);
    { Only a file that could be read is remembered. }
    Manifests[I].FileName := '';
    Result := ParseJson(ReadFileText(Name));
    Manifests[I].Data := Result;
    Manifests[I].Age := Search.TimeStamp;
    Manifests[I].Size := Search.Size;
    Manifests[I].FileName := Name;
  finally
    LeaveCriticalSection(Lock);
  end;
end;

function ChunkOf(const Manifest: TData; const Name, BuildDir: string): TData;
begin
  Result := Manifest[Name];
  if Result.IsNull then
    raise EParavel.CreateFmt('%s is not in public/%s/manifest.json. It has to be an input in ' +
      'vite.config.js, or be used by one, and "npm run build" has to run after that.',
      [Name, BuildDir]);
end;

{ The address of a file in public }
function BuiltAddress(const BuildDir, Name: string): string;
begin
  Result := AssetUrl(BuildDir + '/' + Name);
end;

function IsStyle(const Name: string): Boolean;
var
  Kind: string;
begin
  Kind := LowerCase(ExtractFileExt(Name));
  Result := (Kind = '.css') or (Kind = '.scss') or (Kind = '.sass') or (Kind = '.less') or
    (Kind = '.styl') or (Kind = '.stylus') or (Kind = '.pcss') or (Kind = '.postcss');
end;

function TagFor(const Name, Address: string; const Attributes: string = ''): string;
begin
  if IsStyle(Name) then
    Result := '<link rel="stylesheet" href="' + EscapeHtml(Address) + '"' + Attributes + '>'#10
  else
    Result := '<script type="module" src="' + EscapeHtml(Address) + '"' + Attributes +
      '></script>'#10;
end;

function ViteTags(const Entries: TData; const BuildDir: string): string;
var
  Names, Seen: TStringList;
  Server, Preloads, Styles, Scripts: string;
  Manifest: TData;
  I: Integer;

  procedure AddStyle(const FileName: string);
  var
    Address: string;
  begin
    if Seen.IndexOf(FileName) >= 0 then Exit;
    Seen.Add(FileName);
    Address := BuiltAddress(BuildDir, FileName);
    Preloads := Preloads + '<link rel="preload" as="style" href="' + EscapeHtml(Address) + '">'#10;
    Styles := Styles + TagFor(FileName, Address, BuiltTagAttributes);
  end;

  { What a script imports comes first, so that its own styles win. Scripts can import
    each other in a circle. }
  procedure AddChunk(const Name: string; IsEntry: Boolean);
  var
    Chunk: TData;
    FileName: string;
    I: Integer;
  begin
    if not IsEntry and (Seen.IndexOf('chunk:' + Name) >= 0) then Exit;
    Seen.Add('chunk:' + Name);
    Chunk := ChunkOf(Manifest, Name, BuildDir);
    FileName := Chunk['file'].AsString;
    if IsStyle(FileName) then
    begin
      AddStyle(FileName);
      Exit;
    end;
    for I := 0 to Chunk['imports'].Count - 1 do
      AddChunk(Chunk['imports'].At(I).AsString, False);
    for I := 0 to Chunk['css'].Count - 1 do
      AddStyle(Chunk['css'].At(I).AsString);
    if Seen.IndexOf(FileName) < 0 then
    begin
      Seen.Add(FileName);
      Preloads := Preloads + '<link rel="modulepreload" href="' +
        EscapeHtml(BuiltAddress(BuildDir, FileName)) + '">'#10;
    end;
    if IsEntry and (Seen.IndexOf('entry:' + FileName) < 0) then
    begin
      Seen.Add('entry:' + FileName);
      Scripts := Scripts + TagFor(FileName, BuiltAddress(BuildDir, FileName), BuiltTagAttributes);
    end;
  end;

begin
  Names := TStringList.Create;
  Seen := TStringList.Create;
  try
    Seen.CaseSensitive := True;
    if Entries.IsIterable then
      for I := 0 to Entries.Count - 1 do
        Names.Add(Entries.At(I).AsString)
    else
      Names.Add(Entries.AsString);
    Server := ViteServer;
    if Server <> '' then
    begin
      Result := TagFor('client.js', Server + '/@vite/client');
      for I := 0 to Names.Count - 1 do
        Result := Result + TagFor(Names[I], Server + '/' + Names[I]);
      Exit;
    end;
    Preloads := '';
    Styles := '';
    Scripts := '';
    { Tests look at the pages, and do not need what Vite makes. }
    if (Env('APP_ENV') = 'testing') and
      not FileExists(BasePath('public/' + BuildDir + '/manifest.json')) then
      Exit('');
    Manifest := LoadManifest(BuildDir);
    for I := 0 to Names.Count - 1 do
      AddChunk(Names[I], True);
    Result := Preloads + Styles + Scripts;
  finally
    Seen.Free;
    Names.Free;
  end;
end;

function ViteAsset(const Name, BuildDir: string): string;
begin
  Result := ViteServer;
  if Result <> '' then
    Result := Result + '/' + Name
  else
    Result := BuiltAddress(BuildDir, ChunkOf(LoadManifest(BuildDir), Name, BuildDir)['file'].AsString);
end;

function IsHashedAsset(const Path: string): Boolean;
var
  Name: string;
  I, Stop: Integer;
begin
  Result := False;
  if not StartsWith('/build/assets/', Path) then Exit;
  { app-DiwrgTda.js, and app-DiwrgTda.js.map. A hash can have a dash in it as well. }
  Name := Copy(Path, LastDelimiter('/', Path) + 1, MaxInt);
  Stop := Pos('.', Name);
  if Stop < 11 then Exit;
  for I := Stop - 8 to Stop - 1 do
    if not (Name[I] in ['A'..'Z', 'a'..'z', '0'..'9', '_', '-']) then Exit;
  Result := Name[Stop - 9] = '-';
end;

{ For views }

function BuildDirOf(const Args: array of TData): string;
begin
  Result := 'build';
  if (High(Args) > 0) and (Args[1].AsString <> '') then
    Result := Args[1].AsString;
end;

procedure NeedName(const Args: array of TData; const What: string);
begin
  if Length(Args) = 0 then
    raise EParavel.CreateFmt('%s needs the name of a file, such as ''resources/js/app.js''.', [What]);
end;

function DirectiveVite(const Args: array of TData): TData;
begin
  NeedName(Args, '@vite');
  Result := TData.Html(ViteTags(Args[0], BuildDirOf(Args)));
end;

{ React needs it before @vite, and only from the server of Vite. }
function DirectiveReactRefresh(const Args: array of TData): TData;
var
  Server: string;
begin
  Server := ViteServer;
  if Server = '' then
    Exit(TData.Html(''));
  Result := TData.Html('<script type="module">'#10 +
    'import RefreshRuntime from ' + ToJson(Server + '/@react-refresh') + #10 +
    'RefreshRuntime.injectIntoGlobalHook(window)'#10 +
    'window.$RefreshReg$ = () => {}'#10 +
    'window.$RefreshSig$ = () => (type) => type'#10 +
    'window.__vite_plugin_react_preamble_installed__ = true'#10 +
    '</script>'#10);
end;

function FnViteAsset(const Args: array of TData): TData;
begin
  NeedName(Args, 'Vite::asset()');
  Result := ViteAsset(Args[0].AsString, BuildDirOf(Args));
end;

initialization
  InitCriticalSection(Lock);
  RegisterDirective('vite', DirectiveVite);
  RegisterDirective('viteReactRefresh', DirectiveReactRefresh);
  RegisterViewFunction('Vite::asset', FnViteAsset);

finalization
  DoneCriticalSection(Lock);
end.
