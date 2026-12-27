{ Passwords, secrets and signatures. Everything has the form that Laravel uses, so a
  Paravel program can share its database and its APP_KEY with a program in PHP. }
unit Paravel.Crypto;

{$mode delphi}{$H+}{$pointermath on}

interface

uses
  SysUtils, Paravel.Support;

type
  { For a value that was not encrypted here, or that somebody has changed }
  EDecrypt = class(EParavel);

  { Passwords. They are stored with bcrypt, which is slow on purpose and cannot be turned
    back:
      User.Password := Hash.Make(Input['password'].AsString);
      if Hash.Check(Input['password'].AsString, User.Password) then ... }
  Hash = class
  public
    { Rounds is a power of two, and so each more takes twice the time. Without it,
      BCRYPT_ROUNDS of .env counts, or 12. Only the first 72 bytes of a password matter. }
    class function Make(const Password: string; Rounds: Integer = 0): string; static;
    class function Check(const Password, Hashed: string): Boolean; static;
    { Whether it was made with other rounds than now }
    class function NeedsRehash(const Hashed: string): Boolean; static;
    { Whether it looks like a hash of Make }
    class function IsHashed(const Text: string): Boolean; static;
  end;

  { Values that can be read again, with the key of APP_KEY. Nobody else can read or change
    them. }
  Crypt = class
  public
    { AES-256-CBC with a signature, as Crypt::encryptString of Laravel }
    class function Encrypt(const Text: string): string; static;
    { Raises EDecrypt }
    class function Decrypt(const Payload: string): string; static;
    { A new value for APP_KEY }
    class function NewKey: string; static;
  end;

{ 32 bytes, from APP_KEY in .env. Raises EParavel without one }
function AppKey: string;

{ The result has the bytes themselves. ToHex makes a text of them. }
function Sha256(const Text: string): string;
function HmacSha256(const Text, Key: string): string;
function ToHex(const Bytes: string): string;
{ Bytes from the generator of the system }
function RandomBytes(Count: Integer): string;
function ToBase64(const Bytes: string): string;
{ '' when Text is no Base64 }
function FromBase64(const Text: string): string;

{ One block of AES with a key of 32 bytes, for the tests }
function AesBlock(const Block, Key: string; Decrypting: Boolean): string;

implementation

uses
  Classes, base64, fpsha256;

{$R-}{$Q-}

const
{$I paravel.pi.inc}

{ Helpers }

function ToHex(const Bytes: string): string;
const
  Digits: array[0..15] of Char = '0123456789abcdef';
var
  I: Integer;
begin
  SetLength(Result, Length(Bytes) * 2);
  for I := 1 to Length(Bytes) do
  begin
    Result[I * 2 - 1] := Digits[Ord(Bytes[I]) shr 4];
    Result[I * 2] := Digits[Ord(Bytes[I]) and 15];
  end;
end;

function FromHex(const Text: string): string;
var
  I: Integer;
begin
  SetLength(Result, Length(Text) div 2);
  for I := 1 to Length(Result) do
    Result[I] := Chr(StrToInt('$' + Copy(Text, I * 2 - 1, 2)));
end;

function RandomBytes(Count: Integer): string;
begin
  Result := FromHex(RandomToken(Count));
end;

function ToBase64(const Bytes: string): string;
begin
  Result := EncodeStringBase64(Bytes);
end;

function FromBase64(const Text: string): string;
var
  I: Integer;
begin
  Result := '';
  if (Text = '') or (Length(Text) mod 4 <> 0) then Exit;
  for I := 1 to Length(Text) do
    if not (Text[I] in ['A'..'Z', 'a'..'z', '0'..'9', '+', '/']) and
      not ((Text[I] = '=') and (I > Length(Text) - 2)) then Exit;
  Result := DecodeStringBase64(Text);
end;

function BytesText(const Digest: TSHA256Digest): string;
begin
  SetLength(Result, SizeOf(Digest));
  Move(Digest, Result[1], SizeOf(Digest));
end;

function Sha256(const Text: string): string;
var
  State: TSHA256;
begin
  State.Init;
  if Text <> '' then
    State.Update(PByte(@Text[1]), Length(Text));
  State.Final;
  Result := BytesText(State.Digest);
end;

function HmacSha256(const Text, Key: string): string;
var
  Block, Inner, Outer: string;
  I: Integer;
begin
  Block := Key;
  if Length(Block) > 64 then
    Block := Sha256(Block);
  Block := Block + StringOfChar(#0, 64 - Length(Block));
  SetLength(Inner, 64);
  SetLength(Outer, 64);
  for I := 1 to 64 do
  begin
    Inner[I] := Chr(Ord(Block[I]) xor $36);
    Outer[I] := Chr(Ord(Block[I]) xor $5C);
  end;
  Result := Sha256(Outer + Sha256(Inner + Text));
end;

{ bcrypt }

type
  TBlowfish = record
    Keys: array[0..17] of LongWord;
    Tables: array[0..1023] of LongWord;
  end;

procedure Encipher(var State: TBlowfish; var Left, Right: LongWord);
var
  I: Integer;
  L, R, Old: LongWord;
  T: PLongWord;
begin
  L := Left;
  R := Right;
  T := @State.Tables[0];
  for I := 0 to 15 do
  begin
    L := L xor State.Keys[I];
    Old := R xor (((T[L shr 24] + T[256 + (L shr 16) and 255]) xor T[512 + (L shr 8) and 255]) +
      T[768 + L and 255]);
    R := L;
    L := Old;
  end;
  Left := R xor State.Keys[17];
  Right := L xor State.Keys[16];
end;

{ The next four bytes, from the beginning again after the end }
function NextWord(const Text: string; var At: Integer): LongWord;
var
  I: Integer;
begin
  Result := 0;
  for I := 1 to 4 do
  begin
    Result := (Result shl 8) or Ord(Text[At + 1]);
    Inc(At);
    if At = Length(Text) then
      At := 0;
  end;
end;

{ Salt has 16 bytes, or none }
procedure ExpandKey(var State: TBlowfish; const Key, Salt: string);
var
  I, At: Integer;
  Left, Right: LongWord;
begin
  At := 0;
  for I := 0 to 17 do
    State.Keys[I] := State.Keys[I] xor NextWord(Key, At);
  At := 0;
  Left := 0;
  Right := 0;
  for I := 0 to 520 do
  begin
    if Salt <> '' then
    begin
      Left := Left xor NextWord(Salt, At);
      Right := Right xor NextWord(Salt, At);
    end;
    Encipher(State, Left, Right);
    if I < 9 then
    begin
      State.Keys[I * 2] := Left;
      State.Keys[I * 2 + 1] := Right;
    end
    else
    begin
      State.Tables[(I - 9) * 2] := Left;
      State.Tables[(I - 9) * 2 + 1] := Right;
    end;
  end;
end;

const
  BcryptLetters = './ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789';

function BcryptText(const Bytes: string): string;
var
  I, Bits: Integer;
  Value: LongWord;
begin
  Result := '';
  Value := 0;
  Bits := 0;
  for I := 1 to Length(Bytes) do
  begin
    Value := (Value shl 8) or Ord(Bytes[I]);
    Inc(Bits, 8);
    while Bits >= 6 do
    begin
      Dec(Bits, 6);
      Result := Result + BcryptLetters[(Value shr Bits) and 63 + 1];
    end;
  end;
  if Bits > 0 then
    Result := Result + BcryptLetters[(Value shl (6 - Bits)) and 63 + 1];
end;

function BcryptBytes(const Text: string; Count: Integer): string;
var
  I, Bits: Integer;
  Value: LongWord;
begin
  Result := '';
  Value := 0;
  Bits := 0;
  for I := 1 to Length(Text) do
  begin
    Value := (Value shl 6) or LongWord(Pos(Text[I], BcryptLetters) - 1);
    Inc(Bits, 6);
    if Bits < 8 then Continue;
    Dec(Bits, 8);
    Result := Result + Chr((Value shr Bits) and 255);
  end;
  SetLength(Result, Count);
end;

{ The 31 letters after the salt }
function Bcrypt(const Password, Salt: string; Rounds: Integer): string;
const
  Words: array[0..5] of LongWord = ($4F727068, $65616E42, $65686F6C, $64657253, $63727944,
    $6F756274);
var
  State: TBlowfish;
  Key, Bytes: string;
  Block: array[0..5] of LongWord;
  I, J: Integer;
begin
  Key := Copy(Password + #0, 1, 72);
  Move(PiDigits[0], State.Keys, SizeOf(State.Keys));
  Move(PiDigits[18], State.Tables, SizeOf(State.Tables));
  ExpandKey(State, Key, Salt);
  for I := 1 to Int64(1) shl Rounds do
  begin
    ExpandKey(State, Key, '');
    ExpandKey(State, Salt, '');
  end;
  for I := 0 to 5 do
    Block[I] := Words[I];
  for J := 0 to 2 do
    for I := 1 to 64 do
      Encipher(State, Block[J * 2], Block[J * 2 + 1]);
  Bytes := '';
  for I := 0 to 5 do
    Bytes := Bytes + Chr(Block[I] shr 24) + Chr((Block[I] shr 16) and 255) +
      Chr((Block[I] shr 8) and 255) + Chr(Block[I] and 255);
  { The last byte was forgotten in the first version, and has been missing since. }
  Result := BcryptText(Copy(Bytes, 1, 23));
end;

function UsualRounds: Integer;
begin
  Result := Env('BCRYPT_ROUNDS', 12);
  if (Result < 4) or (Result > 31) then
    raise EParavel.Create('BCRYPT_ROUNDS can be 4 to 31.');
end;

class function Hash.Make(const Password: string; Rounds: Integer): string;
var
  Salt: string;
begin
  if Rounds = 0 then
    Rounds := UsualRounds;
  if (Rounds < 4) or (Rounds > 31) then
    raise EParavel.Create('The rounds of a hash can be 4 to 31.');
  if Pos(#0, Password) > 0 then
    raise EParavel.Create('A password cannot have the character 0.');
  Salt := RandomBytes(16);
  Result := Format('$2y$%.2d$', [Rounds]) + BcryptText(Salt) + Bcrypt(Password, Salt, Rounds);
end;

class function Hash.IsHashed(const Text: string): Boolean;
var
  I, Rounds: Integer;
begin
  Result := (Length(Text) = 60) and (Copy(Text, 1, 2) = '$2') and (Text[3] in ['a', 'b', 'y']) and
    (Text[4] = '$') and (Text[7] = '$') and TryStrToInt(Copy(Text, 5, 2), Rounds) and
    (Rounds >= 4) and (Rounds <= 31);
  if Result then
    for I := 8 to 60 do
      Result := Result and (Pos(Text[I], BcryptLetters) > 0);
end;

class function Hash.Check(const Password, Hashed: string): Boolean;
begin
  if not IsHashed(Hashed) or (Pos(#0, Password) > 0) then Exit(False);
  Result := SameSecret(Copy(Hashed, 30, 31), Bcrypt(Password, BcryptBytes(Copy(Hashed, 8, 22), 16),
    StrToInt(Copy(Hashed, 5, 2))));
end;

class function Hash.NeedsRehash(const Hashed: string): Boolean;
begin
  Result := not IsHashed(Hashed) or (StrToInt(Copy(Hashed, 5, 2)) <> UsualRounds);
end;

{ AES with 14 rounds }

type
  TAesKeys = array[0..239] of Byte;
  TAesBlock = array[0..15] of Byte;

var
  Box, BackBox: array[Byte] of Byte;

{ Twice Value in the field of AES }
function Twice(Value: Byte): Byte; inline;
begin
  Result := Byte(Value shl 1) xor ((Value shr 7) * $1B);
end;

function Times(Value: Byte; Factor: Integer): Byte; inline;
begin
  Result := 0;
  while Factor > 0 do
  begin
    if Odd(Factor) then
      Result := Result xor Value;
    Value := Twice(Value);
    Factor := Factor shr 1;
  end;
end;

procedure MakeBoxes;
var
  P, Q, X: Byte;

  function Turn(Value: Byte; Count: Integer): Byte;
  begin
    Result := Byte(Value shl Count) or (Value shr (8 - Count));
  end;

begin
  { P goes through all numbers, and Q is always the one that makes 1 with it. }
  P := 1;
  Q := 1;
  repeat
    P := P xor Twice(P);
    Q := Q xor Byte(Q shl 1);
    Q := Q xor Byte(Q shl 2);
    Q := Q xor Byte(Q shl 4);
    if Q and $80 <> 0 then
      Q := Q xor $09;
    X := Q xor Turn(Q, 1) xor Turn(Q, 2) xor Turn(Q, 3) xor Turn(Q, 4) xor $63;
    Box[P] := X;
    BackBox[X] := P;
  until P = 1;
  Box[0] := $63;
  BackBox[$63] := 0;
end;

procedure MakeKeys(const Key: string; out Keys: TAesKeys);
var
  I, J: Integer;
  Part: array[0..3] of Byte;
  Old, Round: Byte;
begin
  Move(Key[1], Keys[0], 32);
  Round := 1;
  for I := 8 to 59 do
  begin
    Move(Keys[I * 4 - 4], Part, 4);
    if I mod 8 = 0 then
    begin
      Old := Part[0];
      Part[0] := Box[Part[1]] xor Round;
      Part[1] := Box[Part[2]];
      Part[2] := Box[Part[3]];
      Part[3] := Box[Old];
      Round := Twice(Round);
    end
    else if I mod 8 = 4 then
      for J := 0 to 3 do
        Part[J] := Box[Part[J]];
    for J := 0 to 3 do
      Keys[I * 4 + J] := Keys[I * 4 - 32 + J] xor Part[J];
  end;
end;

procedure AddKey(var Block: TAesBlock; const Keys: TAesKeys; Round: Integer); inline;
var
  I: Integer;
begin
  for I := 0 to 15 do
    Block[I] := Block[I] xor Keys[Round * 16 + I];
end;

procedure EncryptBlock(var Block: TAesBlock; const Keys: TAesKeys);
var
  Round, I: Integer;
  Old: TAesBlock;
  All: Byte;
begin
  AddKey(Block, Keys, 0);
  for Round := 1 to 14 do
  begin
    Old := Block;
    for I := 0 to 15 do
      Block[I] := Box[Old[(I + (I and 3) * 4) and 15]];
    if Round < 14 then
    begin
      Old := Block;
      for I := 0 to 15 do
      begin
        All := Old[I and 12] xor Old[I and 12 + 1] xor Old[I and 12 + 2] xor Old[I and 12 + 3];
        Block[I] := Old[I] xor All xor Twice(Old[I] xor Old[I and 12 + (I + 1) and 3]);
      end;
    end;
    AddKey(Block, Keys, Round);
  end;
end;

procedure DecryptBlock(var Block: TAesBlock; const Keys: TAesKeys);
var
  Round, I: Integer;
  Old: TAesBlock;
begin
  AddKey(Block, Keys, 14);
  for Round := 13 downto 0 do
  begin
    Old := Block;
    for I := 0 to 15 do
      Block[I] := BackBox[Old[(I - (I and 3) * 4) and 15]];
    AddKey(Block, Keys, Round);
    if Round = 0 then Break;
    Old := Block;
    for I := 0 to 15 do
      Block[I] := Times(Old[I], 14) xor Times(Old[I and 12 + (I + 1) and 3], 11) xor
        Times(Old[I and 12 + (I + 2) and 3], 13) xor Times(Old[I and 12 + (I + 3) and 3], 9);
  end;
end;

function AesBlock(const Block, Key: string; Decrypting: Boolean): string;
var
  Keys: TAesKeys;
  Data: TAesBlock;
begin
  MakeKeys(Key, Keys);
  Move(Block[1], Data, 16);
  if Decrypting then
    DecryptBlock(Data, Keys)
  else
    EncryptBlock(Data, Keys);
  SetLength(Result, 16);
  Move(Data, Result[1], 16);
end;

{ Crypt }

function AppKey: string;
var
  Text: string;
begin
  Text := Env('APP_KEY');
  if Text = '' then
    raise EParavel.Create('There is no APP_KEY, neither in the environment nor in .env. ' +
      'The command key:generate writes one into .env.');
  if StartsWith('base64:', Text) then
  begin
    Result := FromBase64(Copy(Text, 8, MaxInt));
    if Length(Result) <> 32 then
      raise EParavel.Create('APP_KEY has to stand for 32 bytes. The command key:generate makes such a key.');
    Exit;
  end;
  if Length(Text) < 32 then
    raise EParavel.Create('APP_KEY needs at least 32 characters.');
  { Laravel takes 32 characters as they are. }
  if Length(Text) = 32 then
    Result := Text
  else
    Result := Sha256(Text);
end;

class function Crypt.NewKey: string;
begin
  Result := 'base64:' + ToBase64(RandomBytes(32));
end;

class function Crypt.Encrypt(const Text: string): string;
var
  Keys: TAesKeys;
  Key, Start, Data, Value: string;
  Block: TAesBlock;
  Last: TAesBlock;
  I, J, Fill: Integer;
  Payload: TData;
begin
  Key := AppKey;
  MakeKeys(Key, Keys);
  Start := RandomBytes(16);
  Fill := 16 - Length(Text) mod 16;
  Data := Text + StringOfChar(Chr(Fill), Fill);
  Move(Start[1], Last, 16);
  for I := 0 to Length(Data) div 16 - 1 do
  begin
    Move(Data[I * 16 + 1], Block, 16);
    for J := 0 to 15 do
      Block[J] := Block[J] xor Last[J];
    EncryptBlock(Block, Keys);
    Move(Block, Data[I * 16 + 1], 16);
    Last := Block;
  end;
  Start := ToBase64(Start);
  Value := ToBase64(Data);
  Payload := TData.Map;
  Payload['iv'] := Start;
  Payload['value'] := Value;
  Payload['mac'] := ToHex(HmacSha256(Start + Value, Key));
  Payload['tag'] := '';
  Result := ToBase64(ToJson(Payload));
end;

class function Crypt.Decrypt(const Payload: string): string;
var
  Keys: TAesKeys;
  Key, Start, Data: string;
  Parts: TData;
  Block, Coded, Last: TAesBlock;
  I, J, Fill: Integer;
begin
  Key := AppKey;
  try
    Parts := ParseJson(FromBase64(Payload));
  except
    on E: EParavel do raise EDecrypt.Create('The payload is invalid.');
  end;
  if (Parts.Kind <> dkMap) or (Parts['iv'].Kind <> dkString) or (Parts['value'].Kind <> dkString) or
    (Parts['mac'].Kind <> dkString) then
    raise EDecrypt.Create('The payload is invalid.');
  { First of all, so that nobody learns anything from how a wrong one fails }
  if not SameSecret(ToHex(HmacSha256(Parts['iv'].AsString + Parts['value'].AsString, Key)),
    Parts['mac'].AsString) then
    raise EDecrypt.Create('The payload has a wrong signature.');
  Start := FromBase64(Parts['iv'].AsString);
  Data := FromBase64(Parts['value'].AsString);
  if (Length(Start) <> 16) or (Data = '') or (Length(Data) mod 16 <> 0) then
    raise EDecrypt.Create('The payload is invalid.');
  MakeKeys(Key, Keys);
  Move(Start[1], Last, 16);
  for I := 0 to Length(Data) div 16 - 1 do
  begin
    Move(Data[I * 16 + 1], Block, 16);
    Coded := Block;
    DecryptBlock(Block, Keys);
    for J := 0 to 15 do
      Block[J] := Block[J] xor Last[J];
    Move(Block, Data[I * 16 + 1], 16);
    Last := Coded;
  end;
  Fill := Ord(Data[Length(Data)]);
  if (Fill < 1) or (Fill > 16) then
    raise EDecrypt.Create('The payload is invalid.');
  Result := Copy(Data, 1, Length(Data) - Fill);
end;

initialization
  MakeBoxes;
end.
