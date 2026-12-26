{ Signed tokens of other servers (JWT).

    Claims := Jwt.Decode(Token, Keys, ['RS256'], 30);
    UserId := Claims['sub'].AsString;

  Keys is the JSON that the server has at its jwks_uri. Decode checks the signature and the
  times. Who the token is from and for is up to the program: iss and aud. Paravel.Oidc does that
  for a login.

  It knows RS256, RS384 and RS512. A token that says "none", or one with a secret instead of a
  key, is never right. }
unit Paravel.Jwt;

{$mode delphi}{$H+}

interface

uses
  SysUtils, Paravel.Support;

type
  { The token is not right. The text does not have the token in it. }
  EJwt = class(EParavel);

  Jwt = class
  public
    { The claims of a token, or EJwt. Algorithms are those that the program wants. The clocks of
      the servers may differ by Leeway seconds. }
    class function Decode(const Token: string; const Keys: TData;
      const Algorithms: array of string; Leeway: Integer = 0): TData; static;
    { What stands before the claims. Nothing is checked, so it is only good for finding a key. }
    class function Header(const Token: string): TData; static;
    { Whether there is a key with this name }
    class function HasKey(const Keys: TData; const Name: string): Boolean; static;
  end;

{ Base64 as tokens and addresses have it: with - and _ and without = }
function ToBase64Url(const Bytes: string): string;
{ False when Text is something else }
function FromBase64Url(const Text: string; out Bytes: string): Boolean;

implementation

uses
  DateUtils, Paravel.Crypto, Paravel.SslLib;

const
  { Shorter keys can be broken. }
  LeastKeyBytes = 256;

function ToBase64Url(const Bytes: string): string;
begin
  Result := StringReplace(ToBase64(Bytes), '+', '-', [rfReplaceAll]);
  Result := StringReplace(Result, '/', '_', [rfReplaceAll]);
  Result := StringReplace(Result, '=', '', [rfReplaceAll]);
end;

function FromBase64Url(const Text: string; out Bytes: string): Boolean;
var
  Plain: string;
  I: Integer;
begin
  Bytes := '';
  if Text = '' then Exit(True);
  Plain := Text;
  for I := 1 to Length(Plain) do
    case Plain[I] of
      'A'..'Z', 'a'..'z', '0'..'9': ;
      '-': Plain[I] := '+';
      '_': Plain[I] := '/';
    else
      Exit(False);
    end;
  if Length(Plain) mod 4 = 1 then Exit(False);
  while Length(Plain) mod 4 <> 0 do
    Plain := Plain + '=';
  Bytes := FromBase64(Plain);
  Result := Bytes <> '';
end;

function JsonPart(const Text, Name: string): TData;
var
  Json: string;
begin
  Result := TData.Null;
  if FromBase64Url(Text, Json) then
    try
      Result := ParseJson(Json);
    except
      on EParavel do ;
    end;
  if Result.Kind <> dkMap then
    raise EJwt.CreateFmt('The %s of the token cannot be read.', [Name]);
end;

function TextOf(const Map: TData; const Name: string): string;
begin
  Result := '';
  if Map[Name].Kind = dkString then
    Result := Map[Name].AsString;
end;

{ One element of DER: a kind, a length and what is in it }
function Der(Kind: Byte; const Content: string): string;
var
  Size: string;
  Rest: Integer;
begin
  if Length(Content) < 128 then
    Size := Chr(Length(Content))
  else
  begin
    Size := '';
    Rest := Length(Content);
    while Rest > 0 do
    begin
      Size := Chr(Rest and 255) + Size;
      Rest := Rest shr 8;
    end;
    Size := Chr($80 or Length(Size)) + Size;
  end;
  Result := Chr(Kind) + Size + Content;
end;

{ A number that is not negative }
function DerNumber(const Bytes: string): string;
begin
  if Ord(Bytes[1]) >= $80 then
    Result := Der(2, #0 + Bytes)
  else
    Result := Der(2, Bytes);
end;

{ The number of a key without zeros before it. '' when there is none }
function KeyNumber(const Key: TData; const Name: string): string;
begin
  if not FromBase64Url(TextOf(Key, Name), Result) then Exit('');
  while (Result <> '') and (Result[1] = #0) do
    Delete(Result, 1, 1);
end;

{ The key in the form that OpenSSL reads }
function PublicKey(const Key: TData): string;
const
  { rsaEncryption without parameters }
  Rsa = #$30#$0D#$06#$09#$2A#$86#$48#$86#$F7#$0D#$01#$01#$01#$05#$00;
var
  Modulus, Exponent: string;
begin
  Modulus := KeyNumber(Key, 'n');
  Exponent := KeyNumber(Key, 'e');
  if (Modulus = '') or (Exponent = '') then
    raise EJwt.Create('The key of the token cannot be read.');
  if (Length(Modulus) < LeastKeyBytes) or (Exponent = #1) or
    not Odd(Ord(Exponent[Length(Exponent)])) then
    raise EJwt.Create('The key of the token is too weak.');
  Result := Der($30, Rsa + Der(3, #0 + Der($30, DerNumber(Modulus) + DerNumber(Exponent))));
end;

function IsSigned(const Text, Signature, Key, DigestName: string): Boolean;
var
  Data: PByte;
  Handle: PSslKey;
  Context: PSslContext;
begin
  LoadSslLibrary;
  Result := False;
  Data := PByte(PAnsiChar(Key));
  Handle := d2i_PUBKEY(nil, Data, Length(Key));
  Context := EVP_MD_CTX_new();
  try
    if (Handle <> nil) and (Context <> nil) and
      (EVP_DigestVerifyInit(Context, nil, EVP_get_digestbyname(PAnsiChar(DigestName)), nil,
        Handle) = 1) then
      Result := EVP_DigestVerify(Context, PByte(PAnsiChar(Signature)), Length(Signature),
        PByte(PAnsiChar(Text)), Length(Text)) = 1;
  finally
    if Context <> nil then
      EVP_MD_CTX_free(Context);
    if Handle <> nil then
      EVP_PKEY_free(Handle);
    ERR_clear_error();
  end;
end;

{ The key with this name for signatures of RSA, or NULL }
function FindKey(const Keys: TData; const Name, Algorithm: string): TData;
var
  I: Integer;
  Key: TData;
begin
  Result := TData.Null;
  if (Name = '') or not (Keys['keys'].Kind in [dkList, dkMap]) then Exit;
  for I := 0 to Keys['keys'].Count - 1 do
  begin
    Key := Keys['keys'].At(I);
    if (Key.Kind = dkMap) and (TextOf(Key, 'kid') = Name) and (TextOf(Key, 'kty') = 'RSA') and
      (not Key.Has('use') or (TextOf(Key, 'use') = 'sig')) and
      (not Key.Has('alg') or (Algorithm = '') or (TextOf(Key, 'alg') = Algorithm)) then
      Exit(Key);
  end;
end;

{ Whether there is such a time. Raises EJwt when it is no number }
function HasTime(const Claims: TData; const Name: string; out Time: Double): Boolean;
begin
  Time := 0;
  Result := Claims.Has(Name);
  if not Result then Exit;
  if not Claims[Name].IsNumber then
    raise EJwt.CreateFmt('The time %s of the token is no number.', [Name]);
  Time := Claims[Name].AsFloat;
end;

{ Jwt }

class function Jwt.Header(const Token: string): TData;
var
  Parts: TStringArray;
begin
  Parts := SplitText(Token, '.');
  if Length(Parts) <> 3 then
    raise EJwt.Create('The token does not have three parts.');
  Result := JsonPart(Parts[0], 'header');
end;

class function Jwt.HasKey(const Keys: TData; const Name: string): Boolean;
begin
  Result := not FindKey(Keys, Name, '').IsNull;
end;

class function Jwt.Decode(const Token: string; const Keys: TData;
  const Algorithms: array of string; Leeway: Integer): TData;
var
  Parts: TStringArray;
  Head, Key: TData;
  Algorithm, Digest, Signature, Wanted: string;
  Allowed: Boolean;
  Moment, Time: Double;
begin
  Head := Header(Token);
  Parts := SplitText(Token, '.');
  Algorithm := TextOf(Head, 'alg');
  Allowed := False;
  for Wanted in Algorithms do
    Allowed := Allowed or (Wanted = Algorithm);
  { The token cannot choose anything that is not in this list. }
  Digest := '';
  if Algorithm = 'RS256' then
    Digest := 'SHA256'
  else if Algorithm = 'RS384' then
    Digest := 'SHA384'
  else if Algorithm = 'RS512' then
    Digest := 'SHA512';
  if not Allowed or (Digest = '') then
    raise EJwt.Create('The token is signed in a way that is not allowed.');
  { An extension that has to be understood }
  if Head.Has('crit') then
    raise EJwt.Create('The token needs something that is not known here.');
  Key := FindKey(Keys, TextOf(Head, 'kid'), Algorithm);
  if Key.IsNull then
    raise EJwt.Create('There is no key for the token.');
  if not FromBase64Url(Parts[2], Signature) or (Signature = '') or
    not IsSigned(Parts[0] + '.' + Parts[1], Signature, PublicKey(Key), Digest) then
    raise EJwt.Create('The signature of the token is wrong.');
  Result := JsonPart(Parts[1], 'body');
  Moment := DateTimeToUnix(Now, False);
  if HasTime(Result, 'exp', Time) and (Moment - Leeway >= Time) then
    raise EJwt.Create('The token is no longer valid.');
  if HasTime(Result, 'nbf', Time) and (Moment + Leeway < Time) or
    HasTime(Result, 'iat', Time) and (Moment + Leeway < Time) then
    raise EJwt.Create('The token is not valid yet.');
end;

end.
