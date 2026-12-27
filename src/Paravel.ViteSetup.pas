{ The files that a project needs for Vite. The command vite:install writes them, and so
  does Arti Pascal Studio, which has no views and no server. So this unit only uses Paravel.Support. }
unit Paravel.ViteSetup;

{$mode delphi}{$H+}

interface

uses
  SysUtils, Classes, Paravel.Support;

{ Whether the project has been set up for Vite }
function HasVite(const Directory: string): Boolean;
{ Writes the files that are missing and changes none that has a different purpose.
  Returns what was done, line by line. Raises EParavel when there is a package.json
  already, which may belong to something else. }
function InstallVite(const Directory: string): TStringArray;

implementation

const
  { Vite 8 and its plugin need Node.js 20.19, 22.12 or newer. }
  Package =
    '{'#10 +
    '  "private": true,'#10 +
    '  "type": "module",'#10 +
    '  "scripts": {'#10 +
    '    "dev": "vite",'#10 +
    '    "build": "vite build"'#10 +
    '  },'#10 +
    '  "devDependencies": {'#10 +
    '    "laravel-vite-plugin": "^3.2.0",'#10 +
    '    "vite": "^8.0.0"'#10 +
    '  }'#10 +
    '}'#10;

  Config =
    'import { defineConfig } from ''vite'';'#10 +
    'import laravel from ''laravel-vite-plugin'';'#10 +
    #10 +
    'export default defineConfig({'#10 +
    '  plugins: ['#10 +
    '    laravel({'#10 +
    '      // What @vite in a view can name'#10 +
    '      input: [''resources/css/app.css'', ''resources/js/app.js''],'#10 +
    '      // What Vite::asset() can name'#10 +
    '      assets: [''resources/images/**''],'#10 +
    '      // Reloads the page when a view changes'#10 +
    '      refresh: [''resources/views/**''],'#10 +
    '    }),'#10 +
    '  ],'#10 +
    '  server: {'#10 +
    '    watch: {'#10 +
    '      ignored: [''**/storage/**'', ''**/bin/**'', ''**/macOS/**'', ''**/Linux64/**''],'#10 +
    '    },'#10 +
    '  },'#10 +
    '});'#10;

  Style = '/* The styles of all pages. Vite puts them into public/build. */'#10;
  Script = '// The JavaScript of all pages. Other files and packages can be imported here.'#10;

  ViteLine = '@vite([''resources/css/app.css'', ''resources/js/app.js''])';
  LayoutName = 'resources/views/layouts/app.blade.html';
  Ignored: array[0..2] of string = ('/node_modules/', '/public/build/', '/public/hot');

function HasVite(const Directory: string): Boolean;
var
  Search: TSearchRec;
  Dir: string;
begin
  Dir := IncludeTrailingPathDelimiter(Directory);
  Result := False;
  if not FileExists(Dir + 'package.json') then Exit;
  Result := FindFirst(Dir + 'vite.config.*', 0, Search) = 0;
  FindClose(Search);
end;

function InstallVite(const Directory: string): TStringArray;
var
  Dir, Text, Break: string;
  I, At, Start: Integer;
  Lines: TStringList;
  Changed: Boolean;

  procedure Note(const Line: string);
  begin
    SetLength(Result, Length(Result) + 1);
    Result[High(Result)] := Line;
  end;

  procedure Make(const Name, Content: string);
  begin
    if FileExists(Dir + Name) then
    begin
      Note(Name + ' is there already');
      Exit;
    end;
    if not ForceDirectories(ExtractFileDir(Dir + Name)) then
      raise EParavel.CreateFmt('The directory of %s cannot be made.', [Name]);
    WriteFileText(Dir + Name, Content);
    Note(Name);
  end;

begin
  Result := nil;
  Dir := IncludeTrailingPathDelimiter(Directory);
  if HasVite(Dir) then
    raise EParavel.Create('This project has Vite already.');
  if FileExists(Dir + 'package.json') then
    raise EParavel.Create('There is a package.json already. Add Vite to it with ' +
      '"npm install -D vite laravel-vite-plugin", and write a vite.config.js.');
  Make('package.json', Package);
  Make('vite.config.js', Config);
  Make('resources/css/app.css', Style);
  Make('resources/js/app.js', Script);

  { What Vite makes does not belong into the repository. }
  Lines := TStringList.Create;
  try
    if FileExists(Dir + '.gitignore') then
      Lines.Text := ReadFileText(Dir + '.gitignore');
    Changed := False;
    for I := 0 to High(Ignored) do
      if Lines.IndexOf(Ignored[I]) < 0 then
      begin
        Lines.Add(Ignored[I]);
        Changed := True;
      end;
    if Changed then
    begin
      Lines.LineBreak := #10;
      WriteFileText(Dir + '.gitignore', Lines.Text);
      Note('.gitignore');
    end;
  finally
    Lines.Free;
  end;

  Text := '';
  if FileExists(Dir + LayoutName) then
    Text := ReadFileText(Dir + LayoutName);
  if Pos('@vite(', Text) > 0 then Exit;
  At := Pos('</head>', LowerCase(Text));
  if At = 0 then
  begin
    Note('Write ' + ViteLine + ' into the head of your pages.');
    Exit;
  end;
  Break := #10;
  if Pos(#13#10, Text) > 0 then
    Break := #13#10;
  { On a line of its own, with the indent of </head> and two spaces more }
  Start := At;
  while (Start > 1) and (Text[Start - 1] in [' ', #9]) do
    Dec(Start);
  if (Start > 1) and (Text[Start - 1] <> #10) then
    Start := At;
  Insert(Copy(Text, Start, At - Start) + '  ' + ViteLine + Break, Text, Start);
  WriteFileText(Dir + LayoutName, Text);
  Note(LayoutName + ' has ' + ViteLine);
end;

end.
