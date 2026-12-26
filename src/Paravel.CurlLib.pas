{ The parts of libcurl that Paravel uses, for requests to other servers and for mail. The
  library is loaded when it is first needed. macOS has it in every version. On Linux it is
  in the package libcurl4 or libcurl, which also brings the certificates. On Windows its DLL
  has to lie next to the program. }
unit Paravel.CurlLib;

{$mode delphi}{$H+}

interface

const
  CURLOPT_PORT = 3;
  CURLOPT_LOW_SPEED_LIMIT = 19;
  CURLOPT_LOW_SPEED_TIME = 20;
  CURLOPT_NOBODY = 44;
  CURLOPT_UPLOAD = 46;
  CURLOPT_POST = 47;
  CURLOPT_FOLLOWLOCATION = 52;
  CURLOPT_SSL_VERIFYPEER = 64;
  CURLOPT_MAXREDIRS = 68;
  CURLOPT_SSL_VERIFYHOST = 81;
  CURLOPT_NOSIGNAL = 99;
  CURLOPT_USE_SSL = 119;
  CURLOPT_TIMEOUT_MS = 155;
  CURLOPT_CONNECTTIMEOUT_MS = 156;
  CURLOPT_PROTOCOLS = 181;
  CURLOPT_REDIR_PROTOCOLS = 182;
  CURLOPT_WRITEDATA = 10001;
  CURLOPT_URL = 10002;
  CURLOPT_READDATA = 10009;
  CURLOPT_ERRORBUFFER = 10010;
  CURLOPT_POSTFIELDS = 10015;
  CURLOPT_USERAGENT = 10018;
  CURLOPT_HTTPHEADER = 10023;
  CURLOPT_HEADERDATA = 10029;
  CURLOPT_CUSTOMREQUEST = 10036;
  CURLOPT_CAINFO = 10065;
  CURLOPT_CAPATH = 10097;
  CURLOPT_ACCEPT_ENCODING = 10102;
  CURLOPT_USERNAME = 10173;
  CURLOPT_PASSWORD = 10174;
  CURLOPT_MAIL_FROM = 10186;
  CURLOPT_MAIL_RCPT = 10187;
  CURLOPT_SSL_OPTIONS = 216;
  CURLOPT_WRITEFUNCTION = 20011;
  CURLOPT_READFUNCTION = 20012;
  CURLOPT_HEADERFUNCTION = 20079;
  CURLOPT_INFILESIZE_LARGE = 30115;
  CURLOPT_POSTFIELDSIZE_LARGE = 30120;

  CURLPROTO_HTTP = 1;
  CURLPROTO_HTTPS = 2;

  { The certificates that Windows trusts }
  CURLSSLOPT_NATIVE_CA = 16;

  CURLUSESSL_TRY = 1;
  { TLS or no connection at all }
  CURLUSESSL_ALL = 3;

  CURLINFO_RESPONSE_CODE = $200002;

type
  PCurlList = type Pointer;
  { The parameters after Option are not checked. Numbers have to be Int64. }
  TCurlSetOpt = function(Handle: Pointer; Option: LongInt): LongInt; cdecl; varargs;
  TCurlGetInfo = function(Handle: Pointer; Info: LongInt): LongInt; cdecl; varargs;
  { For reading, writing and headers }
  TCurlData = function(Data: PAnsiChar; Size, Count: PtrUInt; Target: Pointer): PtrUInt; cdecl;

var
  curl_easy_init: function: Pointer; cdecl;
  curl_easy_setopt: TCurlSetOpt;
  curl_easy_getinfo: TCurlGetInfo;
  curl_easy_perform: function(Handle: Pointer): LongInt; cdecl;
  curl_easy_cleanup: procedure(Handle: Pointer); cdecl;
  curl_easy_strerror: function(Code: LongInt): PAnsiChar; cdecl;
  curl_slist_append: function(List: PCurlList; Text: PAnsiChar): PCurlList; cdecl;
  curl_slist_free_all: procedure(List: PCurlList); cdecl;

{ Loads the library the first time, from any thread. Raises EParavel without it. }
procedure LoadCurlLibrary;
{ Which certificates count: those of the system, or of the file in SSL_CERT_FILE }
procedure ChooseCertificates(Handle: Pointer);
{ Adds what comes to the string at Target }
function CurlAppend(Data: PAnsiChar; Size, Count: PtrUInt; Target: Pointer): PtrUInt; cdecl;

implementation

uses
  SysUtils, DynLibs, Paravel.Platform, Paravel.Support;

const
  {$ifdef DARWIN}
  FileNames: array[0..0] of string = ('/usr/lib/libcurl.4.dylib');
  {$else}{$ifdef WINDOWS}
  { The first name is the one in the download of curl.se. }
  FileNames: array[0..2] of string = ('libcurl-x64.dll', 'libcurl.dll', 'libcurl-4.dll');
  {$else}
  FileNames: array[0..2] of string = ('libcurl.so.4', 'libcurl-gnutls.so.4', 'libcurl.so');
  {$endif}{$endif}

var
  Lock: TRTLCriticalSection;
  Library_: TLibHandle = NilHandle;

procedure Load;
var
  Loaded: TLibHandle;
  Name: string;
  Start: function(Flags: Int64): LongInt; cdecl;

  function Find(const Name: string): Pointer;
  begin
    Result := GetProcAddress(Loaded, Name);
    if Result = nil then
      raise EParavel.CreateFmt('The curl library has no %s.', [Name]);
  end;

begin
  Name := EnvironmentValue('PARAVEL_LIBCURL');
  if Name <> '' then
    Loaded := LoadFirstLibrary([Name])
  else
    Loaded := LoadFirstLibrary(FileNames);
  if Loaded = NilHandle then
    raise EParavel.Create('The curl library cannot be loaded. ' + {$ifdef WINDOWS}
      'Put libcurl-x64.dll from https://curl.se/windows/ next to the program.'
      {$else}'On Debian and Ubuntu, this installs it: apt install libcurl4'{$endif});
  @curl_easy_init := Find('curl_easy_init');
  @curl_easy_setopt := Find('curl_easy_setopt');
  @curl_easy_getinfo := Find('curl_easy_getinfo');
  @curl_easy_perform := Find('curl_easy_perform');
  @curl_easy_cleanup := Find('curl_easy_cleanup');
  @curl_easy_strerror := Find('curl_easy_strerror');
  @curl_slist_append := Find('curl_slist_append');
  @curl_slist_free_all := Find('curl_slist_free_all');
  @Start := Find('curl_global_init');
  { Everything }
  Start(3);
  Library_ := Loaded;
end;

procedure LoadCurlLibrary;
begin
  EnterCriticalSection(Lock);
  try
    if Library_ = NilHandle then
      Load;
  finally
    LeaveCriticalSection(Lock);
  end;
end;

procedure ChooseCertificates(Handle: Pointer);
var
  FileName: string;
begin
  FileName := EnvironmentValue('SSL_CERT_FILE');
  if FileName <> '' then
    curl_easy_setopt(Handle, CURLOPT_CAINFO, PAnsiChar(FileName))
  {$ifdef WINDOWS}
  else
    { Without this, a library with OpenSSL knows no certificates there. }
    curl_easy_setopt(Handle, CURLOPT_SSL_OPTIONS, Int64(CURLSSLOPT_NATIVE_CA))
  {$endif};
end;

function CurlAppend(Data: PAnsiChar; Size, Count: PtrUInt; Target: Pointer): PtrUInt; cdecl;
var
  Old: PtrUInt;
begin
  Result := Size * Count;
  if Result = 0 then Exit;
  Old := Length(PAnsiString(Target)^);
  SetLength(PAnsiString(Target)^, Old + Result);
  Move(Data^, PAnsiString(Target)^[Old + 1], Result);
end;

initialization
  InitCriticalSection(Lock);

{ The section is not freed, because a thread may still use it. }
end.
