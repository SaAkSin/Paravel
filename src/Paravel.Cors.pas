{ Lets pages of other sites use the API, as the file config/cors.php of Laravel does. These
  names in .env decide it:

    CORS_ALLOWED_ORIGINS       https://app.example.com, with commas between several, or *.
                               Nothing is allowed without it.
    CORS_PATHS                 api/*
    CORS_ALLOWED_METHODS       *
    CORS_ALLOWED_HEADERS       *
    CORS_EXPOSED_HEADERS       what a script can read in the answer
    CORS_MAX_AGE               0, the seconds that a browser remembers it
    CORS_SUPPORTS_CREDENTIALS  false. true sends cookies along.

  An origin can have a * in it: https://*.example.com }
unit Paravel.Cors;

{$mode delphi}{$H+}

interface

uses
  Paravel.Http;

{ The answer to the question that a browser asks before the request itself, or nil when this
  is no such question }
function CorsPreflight(Request: TRequest): TResponse;
{ Tells the browser that the page may read the answer }
procedure AddCorsHeaders(Request: TRequest; Response: TResponse);

implementation

uses
  SysUtils, Paravel.Support;

function ListHas(const List, Value: string): Boolean;
var
  Item: string;
begin
  Result := False;
  for Item in SplitText(List, ',') do
    Result := Result or (Trim(Item) <> '') and MatchesPattern(Trim(Item), Value);
end;

{ What Access-Control-Allow-Origin has to say, or '' }
function AllowedOrigin(Request: TRequest): string;
var
  Origin, Origins: string;
  Item: string;
  Matches: Boolean;
begin
  Result := '';
  Origins := Trim(Env('CORS_ALLOWED_ORIGINS'));
  Origin := Request.Header('Origin');
  if (Origins = '') or (Origin = '') then Exit;
  Matches := False;
  for Item in SplitText(Env('CORS_PATHS', 'api/*'), ',') do
    Matches := Matches or Request.Matches(Trim(Item));
  if not Matches or not ListHas(Origins, Origin) then Exit;
  Result := Origin;
  { With cookies, a browser accepts no *. }
  if (Origins = '*') and not Env('CORS_SUPPORTS_CREDENTIALS', False) then
    Result := '*';
end;

procedure AddOrigin(Response: TResponse; const Origin: string);
begin
  Response.WithHeader('Access-Control-Allow-Origin', Origin);
  if Origin <> '*' then
    Response.Headers.Add('Vary', 'Origin');
  if Env('CORS_SUPPORTS_CREDENTIALS', False) then
    Response.WithHeader('Access-Control-Allow-Credentials', 'true');
end;

function CorsPreflight(Request: TRequest): TResponse;
var
  Origin, Text: string;
begin
  Result := nil;
  if not Request.IsMethod('OPTIONS') or
    (Request.Header('Access-Control-Request-Method') = '') then Exit;
  Origin := AllowedOrigin(Request);
  if Origin = '' then Exit;
  Result := NoContent;
  AddOrigin(Result, Origin);
  Text := Env('CORS_ALLOWED_METHODS', '*');
  if Text = '*' then
    Text := UpperCase(Request.Header('Access-Control-Request-Method'));
  Result.WithHeader('Access-Control-Allow-Methods', Text);
  Text := Env('CORS_ALLOWED_HEADERS', '*');
  if Text = '*' then
    Text := Request.Header('Access-Control-Request-Headers');
  if Text <> '' then
    Result.WithHeader('Access-Control-Allow-Headers', Text);
  Result.WithHeader('Access-Control-Max-Age', IntToStr(Env('CORS_MAX_AGE', 0)));
end;

procedure AddCorsHeaders(Request: TRequest; Response: TResponse);
var
  Origin: string;
begin
  Origin := AllowedOrigin(Request);
  if (Origin = '') or Response.Headers.Has('Access-Control-Allow-Origin') then Exit;
  AddOrigin(Response, Origin);
  if Env('CORS_EXPOSED_HEADERS') <> '' then
    Response.WithHeader('Access-Control-Expose-Headers', Env('CORS_EXPOSED_HEADERS'));
end;

end.
