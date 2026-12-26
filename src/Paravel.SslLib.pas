{ The parts of OpenSSL that Paravel uses, for the signatures of other servers. Only libcrypto is
  needed, version 1.1 or 3, and it is loaded when it is first needed. On Linux it is there with
  libcurl. Homebrew has it: brew install openssl@3. On Windows its DLL has to lie next to the
  program. The one of macOS itself cannot be used by programs. }
unit Paravel.SslLib;

{$mode delphi}{$H+}

interface

type
  { They are known only to the library. }
  PSslKey = type Pointer;
  PSslContext = type Pointer;
  PSslDigest = type Pointer;

var
  { Reads a public key in the format DER, and moves Data behind it }
  d2i_PUBKEY: function(Target: Pointer; var Data: PByte; Size: LongInt): PSslKey; cdecl;
  EVP_PKEY_free: procedure(Key: PSslKey); cdecl;
  EVP_get_digestbyname: function(Name: PAnsiChar): PSslDigest; cdecl;
  EVP_MD_CTX_new: function: PSslContext; cdecl;
  EVP_MD_CTX_free: procedure(Context: PSslContext); cdecl;
  EVP_DigestVerifyInit: function(Context: PSslContext; Method: Pointer; Digest: PSslDigest;
    Engine: Pointer; Key: PSslKey): LongInt; cdecl;
  { 1 when the signature is right }
  EVP_DigestVerify: function(Context: PSslContext; Signature: PByte; SignatureSize: PtrUInt;
    Data: PByte; Size: PtrUInt): LongInt; cdecl;
  { The library keeps errors for each thread, until somebody takes them. }
  ERR_clear_error: procedure; cdecl;

{ Loads the library the first time, from any thread. Raises EParavel without it. }
procedure LoadSslLibrary;
{ Any other function of it. Raises EParavel when there is none }
function SslFunction(const Name: string): Pointer;

implementation

uses
  DynLibs, Paravel.Platform, Paravel.Support;

const
  {$ifdef DARWIN}
  Places: array[0..1] of string = ('/opt/homebrew/opt/openssl@3/lib/libcrypto.3.dylib',
    '/usr/local/opt/openssl@3/lib/libcrypto.3.dylib');
  Advice = 'Install it with: brew install openssl@3';
  {$else}{$ifdef WINDOWS}
  Places: array[0..1] of string = ('libcrypto-3-x64.dll', 'libcrypto-1_1-x64.dll');
  Advice = 'Put libcrypto-3-x64.dll of OpenSSL next to the program.';
  {$else}
  Places: array[0..1] of string = ('libcrypto.so.3', 'libcrypto.so.1.1');
  Advice = 'On Debian and Ubuntu, this installs it: apt install libssl3';
  {$endif}{$endif}

var
  Lock: TRTLCriticalSection;
  Library_: TLibHandle = NilHandle;

function Find(Handle: TLibHandle; const Name: string): Pointer;
begin
  Result := GetProcAddress(Handle, Name);
  if Result = nil then
    raise EParavel.CreateFmt('OpenSSL has no %s.', [Name]);
end;

procedure Load;
var
  Loaded: TLibHandle;
  Name: string;
begin
  Name := EnvironmentValue('PARAVEL_LIBCRYPTO');
  if Name <> '' then
    Loaded := LoadFirstLibrary([Name])
  else
    Loaded := LoadFirstLibrary(Places);
  if Loaded = NilHandle then
    raise EParavel.Create('OpenSSL cannot be loaded. ' + Advice);
  @d2i_PUBKEY := Find(Loaded, 'd2i_PUBKEY');
  @EVP_PKEY_free := Find(Loaded, 'EVP_PKEY_free');
  @EVP_get_digestbyname := Find(Loaded, 'EVP_get_digestbyname');
  @EVP_MD_CTX_new := Find(Loaded, 'EVP_MD_CTX_new');
  @EVP_MD_CTX_free := Find(Loaded, 'EVP_MD_CTX_free');
  @EVP_DigestVerifyInit := Find(Loaded, 'EVP_DigestVerifyInit');
  @EVP_DigestVerify := Find(Loaded, 'EVP_DigestVerify');
  @ERR_clear_error := Find(Loaded, 'ERR_clear_error');
  Library_ := Loaded;
end;

procedure LoadSslLibrary;
begin
  EnterCriticalSection(Lock);
  try
    if Library_ = NilHandle then
      Load;
  finally
    LeaveCriticalSection(Lock);
  end;
end;

function SslFunction(const Name: string): Pointer;
begin
  LoadSslLibrary;
  Result := Find(Library_, Name);
end;

initialization
  InitCriticalSection(Lock);

{ The section is not freed, because a thread may still use it. }
end.
