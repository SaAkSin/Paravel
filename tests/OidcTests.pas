{ Tests of tokens that other servers have signed, and of the login with OpenID Connect }
unit OidcTests;

{$mode delphi}{$H+}

interface

procedure TestJwt;
procedure TestOidc;

implementation

uses
  SysUtils, DateUtils, Testing, Paravel.Testing, Paravel.Support, Paravel.Model, Paravel.Http,
  Paravel.Routing, Paravel.Application, Paravel.Cache, Paravel.Crypto, Paravel.HttpClient,
  Paravel.SslLib, Paravel.Jwt, Paravel.Oidc;

const
  { Made for these tests. Nothing else uses them. }
  KeyOne =
    'MIIEowIBAAKCAQEAjhD5eSJ03lNuqslUFTN4V9Ej5jEGjOkbhDfLA2HUa6YkSODtB9gaNzUJH+3v8TTRVS+OvyZY' +
    'wQpJOxBWxgo1nacKjM0vy2PtGcIYgf9YlTfylP8exo7Ox/m8QteB+09ruaMNQfotForhfa4vI/19f0L8rlKNA6/a' +
    'fMVXNGmKQxm7hJqJ8ObLcXlzwdHr1xBNz/7btLDIS4M0Xh2XQJ6GFa8ku1aoDGI9RWxPG6rTR4QkbPQbn3gxCbxM' +
    '/N/sx4DtnRlkgy8XpaX+RY0aKHkZxleZCv9VozpEPIomU7y3kNPvbUF5BsyS0AOfejTkZ5v/m97A3nCKRdObo+3V' +
    'u8Bs5wIDAQABAoIBAAN3a4ACcqCEjqbN6zeDnjMeW+ZbJrAZqNUXjH3/GfmbiIyW9k1pB8PLoF1OOEN5MVM6dth8' +
    'ZLfAmLNhg9DK/x1jNoVsFAiKzQ7gCxlyi2aZPkjOcJCJe6lECs04ERutuuYv+ESDRE7H6BZhuRRYmqSYPrbSek7I' +
    '7E3RF21xXyihsHZ11W01EQHJMmy39kQDSD9WTBuxOmQLxqUg3+ymJ6maqb+souFV92WHv7y9yixovc6fHBHUVqWe' +
    'veALXjvTubCIHGEl51YJU633jI5e3gg4wyjW+pCAJLIhTNU818EeVClQoA38yleLFHc9kNFZ/1L0vCaZy271F4OD' +
    'cEn5aHECgYEAxfc7syF13GkxEqr6DkHMRm5jgoPzD4PlorFXUbaH8cf+9jBH6Kn9lC+QydWcWSuXO8Twd5hJyVf8' +
    'H4lfDKbmlPIFV1uerVhCnkuMaPI57cHgE4QjIjQU4csJ2JusnxsIty9ifL14S/Omp0iWyxZBs+jIOKDe4uUzGTQ1' +
    'C7O2IA8CgYEAt7alj+rYAYTya/IqBkq0p/zjnW6DRCOubXfJuJcFa+d1REsBBPkiUhmiMuDqLtYkKFAN973nJ3wf' +
    'myJX3ATs1h0fwH7fbmZBbbqgCJQpGdP43+lSyCRbjDxPc3d7gRwUHv6NtYE2rsdCnicGhPvoHBjkyssjFPATny/o' +
    'gVxTjakCgYEAl2SeRDx3jQrpG3Sj7JlHJimvchWEoT3mNIhY1cW4qx+ejRmZNIYjxdqmaKQygEME0hGnMF7HNvJR' +
    'frCoft14gzme+hK4A6r2r2XpSCzOPlRBD8vCrpqTyaVjr0JGPhsHjEfxkqG3SKZZsZ6iq0cnEfYYgK4OJgjQDhtN' +
    '4dgalOMCgYAL5CSfRiIpJwPR/OC/e4JqBTJudELG3FBkAYbrDctqCpdKjlhIjB+ulL4s8OX3liDNAzGEQaR+p8gb' +
    '8IMjWKZDzarKeOvZZ4EAqz3EkGKAq3nGdIHJNqE+WIEEBk3WM40R3IQrpWt2sKsdNYV0giGp/+p/PdrNdiSu/xjb' +
    'lrBJ0QKBgHi8GfkBG+lstLXv86Xgvow04pW07stztLd2N4bCVSJn3Od8n6D+B0D4GLT0M11KKOvGA5k29DFZeH/C' +
    'ZW3EY33oKIZLTH4tgE1EL1vNtHBL67kVDe6duo+vfmTR6ESkjHMzcO4NA5DYJhTJ841ylapZrZfbOpkUBXq5rMhh' +
    '/e42';
  ModulusOne =
    'jhD5eSJ03lNuqslUFTN4V9Ej5jEGjOkbhDfLA2HUa6YkSODtB9gaNzUJH+3v8TTRVS+OvyZYwQpJOxBWxgo1nacK' +
    'jM0vy2PtGcIYgf9YlTfylP8exo7Ox/m8QteB+09ruaMNQfotForhfa4vI/19f0L8rlKNA6/afMVXNGmKQxm7hJqJ' +
    '8ObLcXlzwdHr1xBNz/7btLDIS4M0Xh2XQJ6GFa8ku1aoDGI9RWxPG6rTR4QkbPQbn3gxCbxM/N/sx4DtnRlkgy8X' +
    'paX+RY0aKHkZxleZCv9VozpEPIomU7y3kNPvbUF5BsyS0AOfejTkZ5v/m97A3nCKRdObo+3Vu8Bs5w==';
  KeyTwo =
    'MIIEogIBAAKCAQEAt+p6L26mMhDRLJsR41EgdhCL/Tvwthp33h2E3CJWgeyXXfi38sOZUmAwk9NUEyl1jpXOXeDR' +
    'EtqhaqpeQvoGIa3btKBK9kHPjnCU99pDLRDiQBSsFMmTALE4SS0guVHvT0bg84jkuMC1N6oOJ5+Qwb+OH2zfy5fE' +
    'YgwGAh6acGn6BOuaQ4ZLAyRvU7fSBENVChnwFr0NRQWbAfPYo3qzj5dqbhpxHaUvdwPRPkyrP33tYqAEBvg98l+P' +
    'hyBUNzqEncntJGXil0DLdUnFVgj7KsnkmzDbE0Fqh6kJBuuHY8+GIe327LB5Lx0Lt8vhgwGbwQV6t+R/JO6eXIcM' +
    'CJ/ZXwIDAQABAoIBAAEersQ9lKy29QnE4Ku/5m2mH3o+xnIcY+q3DwrjfGF2z51yYU40HRrotkMCoRl6NLaN1HM2' +
    'WSdZcOLxkAKNKX38SevNaDcIaxdMgeKtfcd6i9bzsKgJSQxZSYqhWIJ1fpF2knvS+6Q2tYLzfQcJm98jyHSNTKxf' +
    'LFSC92j2nKNorx0tFgq+7Lb8igj2BE0t3gFHN/AenYXc8r6wKnNH7abZDEx0mHI+oFhFp0p02IE6IGSPGLM+pq9B' +
    'MH2//Q13U8aHfRn4gVR+EBHqaZZgikB/MqPKGwQZvWyKcuEYQ0YNODx9ShHv+IZxSMXkcNn9tJE95bIwIBxvS5Qs' +
    '4Mj/evECgYEA/H3M3dJKxrlHcayJs7JEMDHi9vrhTLcxG174nVYDicNuerFCkzYmwJAqP/FPq7jD2uvTs447pFv/' +
    'QNicloq2e1S8IIwyJzhvWysnMzw+X4s2a6dMgPSJPBxKqc3nj0acMlqc8Sx3WXZPnDU1d3u34pjLuuhyG5GLK7Wi' +
    '5pmX+8kCgYEAuni67hhpT+e+saYo8xCJFaJp8ToAGqb9xkoMUNxQlWNCE19uD/aY2dZ748XNhH0HKr9e9TS9iJcI' +
    'YnF55jnNNkzl5l82AaByCLCAfF/qR8pmrPk0OQ5tP1SA6LxBXkaytOaYRGijMCtQHk1JTMBYz5hPF0g/6WSgL7KW' +
    '8TiT7+cCgYBtj9ET+CqGbON5ihr+pL4+A4evEFIvTda7P8y1yRsj7m/EQaLX6kmKiYQr1vRxWW1zU527bl6nBVyP' +
    'sO7RzEM+5Rf1L6CbsDtx3hnWe6+9GdV1hVUHKBVcxhIH+NcgLs2cdAFiDZ+EbHhDGjunK0Ixy4esBS1ulQtE3j5f' +
    'vgpbMQKBgFrvdXmXPgRRp5VKyr1+WtvKEJArENHujeOdSNRGHKY9eYOpDiuKvo+9IT26wLbToiMeoFhEGAn8XYJk' +
    'hGXZ2lGYvqTR2ayBahsCuCXvQHkyI1BHV0hb2LsBorvc0qP/JjdCHQ9/V9Wtyax9VDmxs53JUQixmzlecR/Rn/qS' +
    '9NIRAoGAZ5auX/xFvqqz+O8xd7bYQR0kahEN5oEqbYVzLP7c6wNhg+hF8R5y78hblE/K6RfqSLR3YB2Gts2dREK7' +
    'UNB+S7En2febqqBnHsTJjqC7z2ovr4gsjFjSp2HBzYGvVwnTxdsRDSJ6xiHuHm7Bkdv/TGx7figo2Y0nmiM88L85' +
    'xG0=';
  ModulusTwo =
    't+p6L26mMhDRLJsR41EgdhCL/Tvwthp33h2E3CJWgeyXXfi38sOZUmAwk9NUEyl1jpXOXeDREtqhaqpeQvoGIa3b' +
    'tKBK9kHPjnCU99pDLRDiQBSsFMmTALE4SS0guVHvT0bg84jkuMC1N6oOJ5+Qwb+OH2zfy5fEYgwGAh6acGn6BOua' +
    'Q4ZLAyRvU7fSBENVChnwFr0NRQWbAfPYo3qzj5dqbhpxHaUvdwPRPkyrP33tYqAEBvg98l+PhyBUNzqEncntJGXi' +
    'l0DLdUnFVgj7KsnkmzDbE0Fqh6kJBuuHY8+GIe327LB5Lx0Lt8vhgwGbwQV6t+R/JO6eXIcMCJ/ZXw==';
  KeyWeak =
    'MIICXgIBAAKBgQDYkVMTX6UnmFLRYAkWZDO0tGB9X3x4VlJbokz9UaPpXywlG7q2AmK8/Sxmwnl3Sw20DG8drggR' +
    'GFgFlkPqtB03sEJsARBe8O414YCCjnxX986KxdUEJpwjMM6mVUhaBGJvVnfze5c1MYbcPd2VwreqKqqafSZuVpeC' +
    '6OuPQrIG5QIDAQABAoGBAJNZHTr7QnVUMFUAkG5JstxqNZRX2WpO4S4zmUppt6pa9MAyw7B+owuO/hzUiKxfxm0Q' +
    'YLHC7P4koA79FCyma5FtQpWc2u8E/xMzu3bAdSKiMz4CmP2ip70O1Oe6ktCnXvhR8yGLypS6yeBK5e/Y5RFpa/XP' +
    'V5z2Sp9YDH+3QE8BAkEA+fFTGfCSt30/5+CwsdJwLIYU6rJ5/l4lpeo64q1KZZgmuX4gxK8bduRKX/GRB3LUnesa' +
    '3MI/Oc6huCLR5c3HIQJBAN3Q7+/WEexEfQbBnwS0FYVST6HMLeL+08/vpXLAeZ/q6CrSMFM9HPh/qyh8v/J7gvcx' +
    'hexCQ2cCX8TFKJY++0UCQQC5Wk6PSQn0ywyOT+GZLX8EdbajShIQIg93WBmtKmemqcvl+XQhh94tMCU7u3Aa/vxP' +
    '1B9KoT60BtmFLUVNT2ohAkEAiviwmu7f48s1GdqNKoE5SoI7af9mcGV/hzN50N9OVCb0tn9hz4TmdbpnHcKq79z6' +
    'PK1GXrNVT2BpZ/quZxOmkQJALp8srKa+I0Tjn6uodYd43noUcmvFReNxXx97x5uI0yrSEbspdSfaDaBJUkzIghFZ' +
    'S594L9H53ymhpQeBxTWqFQ==';
  ModulusWeak =
    '2JFTE1+lJ5hS0WAJFmQztLRgfV98eFZSW6JM/VGj6V8sJRu6tgJivP0sZsJ5d0sNtAxvHa4IERhYBZZD6rQdN7BC' +
    'bAEQXvDuNeGAgo58V/fOisXVBCacIzDOplVIWgRib1Z383uXNTGG3D3dlcK3qiqqmn0mblaXgujrj0KyBuU=';

  Issuer = 'https://id.example.com';
  Client = 'my app';

type
  TOidcBrowser = class(TFeatureTestCase)
  protected
    procedure RunTest; override;
  end;

var
  { What is different from a right token: names and values, where NULL means without it }
  Claims, Head: TData;
  { What is different in the address with which the browser comes back }
  Address: TData;
  { The key that signs, and what the server answers for the code }
  SigningKey: string;
  TokenStatus: Integer;
  Browser: TOidcBrowser;

function Time: Int64;
begin
  Result := DateTimeToUnix(Now, False);
end;

{ RS256 and so on, with a private key }
function Sign(const Text, Key, Digest: string): string;
var
  ReadKey: function(Target: Pointer; var Data: PByte; Size: LongInt): PSslKey; cdecl;
  Init: function(Context: PSslContext; Method: Pointer; Digest: PSslDigest; Engine: Pointer;
    Key: PSslKey): LongInt; cdecl;
  DigestSign: function(Context: PSslContext; Target: PByte; var TargetSize: PtrUInt; Data: PByte;
    Size: PtrUInt): LongInt; cdecl;
  Bytes: string;
  Data: PByte;
  Handle: PSslKey;
  Context: PSslContext;
  Size: PtrUInt;
begin
  @ReadKey := SslFunction('d2i_AutoPrivateKey');
  @Init := SslFunction('EVP_DigestSignInit');
  @DigestSign := SslFunction('EVP_DigestSign');
  Bytes := FromBase64(Key);
  Data := PByte(PAnsiChar(Bytes));
  Handle := ReadKey(nil, Data, Length(Bytes));
  Check(Handle <> nil, 'the key of the test');
  Context := EVP_MD_CTX_new();
  SetLength(Result, 1024);
  Size := Length(Result);
  Check(Init(Context, nil, EVP_get_digestbyname(PAnsiChar(Digest)), nil, Handle) = 1, 'sign');
  Check(DigestSign(Context, PByte(PAnsiChar(Result)), Size, PByte(PAnsiChar(Text)),
    Length(Text)) = 1, 'signed');
  SetLength(Result, Size);
  EVP_MD_CTX_free(Context);
  EVP_PKEY_free(Handle);
end;

procedure Change(const Map, Changes: TData);
var
  I: Integer;
begin
  for I := 0 to Changes.Count - 1 do
    if Changes.At(I).IsNull then
      Map.Remove(Changes.KeyAt(I))
    else
      Map[Changes.KeyAt(I)] := Changes.At(I);
end;

function Token(const Values: TData; const Key: string; const Algorithm: string = 'RS256'): string;
var
  Header: TData;
begin
  Header := Pairs(['alg', Algorithm, 'typ', 'JWT', 'kid', 'one']);
  Change(Header, Head);
  Result := ToBase64Url(ToJson(Header)) + '.' + ToBase64Url(ToJson(Values));
  Result := Result + '.' + ToBase64Url(Sign(Result, Key, 'SHA' + Copy(Algorithm, 3, 3)));
end;

function PublicKey(const Name, Modulus: string): TData;
begin
  Result := Pairs(['kty', 'RSA', 'use', 'sig', 'alg', 'RS256', 'kid', Name, 'e', 'AQAB',
    'n', ToBase64Url(FromBase64(Modulus))]);
end;

function KeySet(const Keys: array of TData): TData;
var
  Key: TData;
begin
  Result := TData.Map;
  Result['keys'] := TData.List;
  for Key in Keys do
    Result['keys'].Add(Key);
end;

procedure TestJwt;
var
  Scope: TScope;
  Keys, Weak, Plain, Body: TData;
  Good, Text: string;

  { The error, or '' when the token is right }
  function ErrorOf(const Token: string; const Keys: TData; Leeway: Integer = 0): string;
  begin
    Result := '';
    try
      Jwt.Decode(Token, Keys, ['RS256'], Leeway);
    except
      on E: EJwt do Result := E.Message;
    end;
  end;

  function With_(const Name: string; const Value: TData): string;
  begin
    Result := Token(Pairs(['sub', 'kim', Name, Value]), KeyOne);
  end;

begin
  Scope := TScope.Create;
  try
    Head := TData.Map;
    Keys := KeySet([PublicKey('zero', ModulusTwo), PublicKey('one', ModulusOne)]);
    Good := Token(Pairs(['sub', '김', 'exp', Time + 60, 'nbf', Time, 'iat', Time]), KeyOne);
    CheckEquals('김', Jwt.Decode(Good, Keys, ['RS256'])['sub'].AsString, 'the claims');
    CheckEquals('one', Jwt.Header(Good)['kid'].AsString, 'the header');
    Check(Jwt.HasKey(Keys, 'one') and not Jwt.HasKey(Keys, 'two'), 'the names of keys');

    { Signatures }
    CheckHas('signature', ErrorOf(Token(Pairs(['sub', 'kim']), KeyTwo), Keys), 'another key');
    Text := Copy(Good, 1, Pos('.', Good)) + ToBase64Url('{"sub":"lee"}') +
      Copy(Good, LastDelimiter('.', Good), MaxInt);
    CheckHas('signature', ErrorOf(Text, Keys), 'other claims');
    CheckHas('signature', ErrorOf(Copy(Good, 1, LastDelimiter('.', Good)), Keys), 'without one');
    CheckHas('signature', ErrorOf(Copy(Good, 1, LastDelimiter('.', Good)) + '!!', Keys),
      'no Base64');
    CheckHas('no key', ErrorOf(Good, KeySet([PublicKey('two', ModulusOne)])), 'an unknown key');
    CheckHas('no key', ErrorOf(Good, TData.Null), 'no keys at all');
    Plain := PublicKey('one', ModulusOne);
    Plain['use'] := 'enc';
    CheckHas('no key', ErrorOf(Good, KeySet([Plain])), 'a key for something else');
    Plain := PublicKey('one', ModulusOne);
    Plain['alg'] := 'RS512';
    CheckHas('no key', ErrorOf(Good, KeySet([Plain])), 'a key for another algorithm');
    Plain := PublicKey('one', ModulusOne);
    Plain['e'] := 'AQ';
    CheckHas('weak', ErrorOf(Good, KeySet([Plain])), 'an exponent of one');
    Plain.Remove('n');
    CheckHas('cannot be read', ErrorOf(Good, KeySet([Plain])), 'half a key');
    Weak := KeySet([PublicKey('one', ModulusWeak)]);
    CheckHas('weak', ErrorOf(Token(Pairs(['sub', 'kim']), KeyWeak), Weak), 'a short key');

    { Algorithms }
    CheckHas('not allowed', ErrorOf(Token(Pairs(['sub', 'kim']), KeyOne, 'RS512'), Keys),
      'one that nobody wants');
    Plain := PublicKey('one', ModulusOne);
    Plain.Remove('alg');
    CheckEquals('kim', Jwt.Decode(Token(Pairs(['sub', 'kim']), KeyOne, 'RS384'), KeySet([Plain]),
      ['RS256', 'RS384'])['sub'].AsString, 'RS384');
    CheckEquals('kim', Jwt.Decode(Token(Pairs(['sub', 'kim']), KeyOne, 'RS512'), KeySet([Plain]),
      ['RS512'])['sub'].AsString, 'RS512');
    Text := ToBase64Url('{"alg":"none","kid":"one"}') + '.' + ToBase64Url('{"sub":"kim"}') + '.';
    CheckHas('not allowed', ErrorOf(Text, Keys), 'none');
    { The public key as the secret of HS256, an old trick }
    Text := ToBase64Url('{"alg":"HS256","kid":"one"}') + '.' + ToBase64Url('{"sub":"kim"}');
    Text := Text + '.' + ToBase64Url(HmacSha256(Text, FromBase64(ModulusOne)));
    CheckHas('not allowed', ErrorOf(Text, Keys), 'HS256');
    try
      Jwt.Decode(Text, Keys, ['HS256', 'none']);
      Check(False, 'HS256, although the program wants it');
    except
      on E: EJwt do CheckHas('not allowed', E.Message, 'HS256, although the program wants it');
    end;
    Head['crit'] := ParseJson('["exp"]');
    CheckHas('not known', ErrorOf(Token(Pairs(['sub', 'kim']), KeyOne), Keys), 'crit');
    Head := TData.Map;

    { Times }
    CheckHas('no longer', ErrorOf(With_('exp', Time - 5), Keys), 'over');
    CheckEquals('', ErrorOf(With_('exp', Time - 5), Keys, 30), 'over, but the clocks differ');
    CheckHas('no longer', ErrorOf(With_('exp', Time - 31), Keys, 30), 'over for too long');
    CheckHas('not valid yet', ErrorOf(With_('nbf', Time + 90), Keys, 30), 'nbf');
    CheckHas('not valid yet', ErrorOf(With_('iat', Time + 90), Keys, 30), 'iat');
    CheckEquals('', ErrorOf(With_('nbf', Time + 5), Keys, 30), 'almost');
    CheckHas('no number', ErrorOf(With_('exp', 'tomorrow'), Keys), 'a text');

    { Forms }
    CheckHas('three parts', ErrorOf('a.b', Keys), 'two parts');
    CheckHas('three parts', ErrorOf('', Keys), 'nothing');
    CheckHas('header', ErrorOf('a.b.c', Keys), 'no JSON');
    CheckHas('header', ErrorOf(ToBase64Url('[1]') + '.b.c', Keys), 'a list');
    Body := TData.List;
    Body.Add('kim');
    CheckHas('body', ErrorOf(Token(Body, KeyOne), Keys), 'claims without names');
    Check(FromBase64Url('_-8', Text) and (Text = #$FF#$EF), 'Base64 of addresses');
    CheckEquals('_-8', ToBase64Url(#$FF#$EF), 'and back');
    Check(not FromBase64Url('_-8=', Text) and not FromBase64Url('/+8', Text) and
      not FromBase64Url('A', Text), 'the other Base64');
  finally
    Scope.Free;
  end;
end;

{ A login }

function StartLogin(Request: TRequest): TResponse;
begin
  try
    Result := Redirect(Oidc.Start(Request, Request.Query['return'].AsString));
  except
    on E: EOidc do Result := PlainText(IntToStr(Ord(E.Reason)) + ' ' + E.Message);
  end;
end;

function EndLogin(Request: TRequest): TResponse;
var
  Login: TOidcLogin;
begin
  try
    Login := Oidc.Finish(Request);
    Result := PlainText(Login.Claims['sub'].AsString + ' ' + Login.ReturnTo);
  except
    on E: EOidc do
      Result := PlainText(IntToStr(Ord(E.Reason)) + ' ' + E.ReturnTo + ' ' + E.Message);
  end;
end;

procedure OidcRoutes;
begin
  Route.Get('/oidc/login', StartLogin);
  Route.Get('/oidc/callback', EndLogin);
end;

function DiscoveryOf(const Name: string): TData;
begin
  Result := Pairs(['issuer', Name, 'authorization_endpoint', Issuer + '/authorize?a=1',
    'token_endpoint', Issuer + '/token', 'jwks_uri', Issuer + '/keys',
    'end_session_endpoint', Issuer + '/end']);
end;

procedure FakeServer(const Discovery: TData);
begin
  Http.StopFaking;
  Http.Fake(Issuer + '/.well-known/openid-configuration', Discovery);
  Http.Fake(Issuer + '/keys', KeySet([PublicKey('one', ModulusOne)]));
end;

{ The parameters of an address }
function ParametersOf(const Url: string): TData;
var
  Part: string;
begin
  Result := TData.Map;
  for Part in SplitText(Copy(Url, Pos('?', Url) + 1, MaxInt), '&') do
    Result[Copy(Part, 1, Pos('=', Part) - 1)] := UrlDecode(Copy(Part, Pos('=', Part) + 1, MaxInt));
end;

{ Logs in, and returns what the page then says. Everything that differs goes back to normal. }
function LogIn(const Return: string = '/after?a=1'): string;
var
  Sent, Values, Answer: TData;
  Query: string;
  I: Integer;
begin
  Sent := ParametersOf(Browser.Get('/oidc/login?return=' + UrlEncode(Return)).Header('Location'));
  Values := Pairs(['iss', Issuer, 'aud', Client, 'sub', 'kim', 'exp', Time + 60,
    'nonce', Sent['nonce']]);
  Change(Values, Claims);
  if TokenStatus = 200 then
    Http.Fake(Issuer + '/token', Pairs(['id_token', Token(Values, SigningKey),
      'access_token', 'x']))
  else
    Http.Fake(Issuer + '/token', Pairs(['error', 'invalid_grant', 'more', 'secret']), TokenStatus);
  Answer := Pairs(['code', 'c0de', 'state', Sent['state']]);
  Change(Answer, Address);
  Query := '';
  for I := 0 to Answer.Count - 1 do
    Query := Query + '&' + Answer.KeyAt(I) + '=' + UrlEncode(Answer.At(I).AsString);
  Result := Browser.Get('/oidc/callback?' + Copy(Query, 2, MaxInt)).Content;
  Claims := TData.Map;
  Head := TData.Map;
  Address := TData.Map;
  SigningKey := KeyOne;
  TokenStatus := 200;
end;

{ Another ending for the same server }
function LogInWith(const Map: TData; const Name: string; const Value: TData): string;
begin
  FakeServer(DiscoveryOf(Issuer));
  Map[Name] := Value;
  Result := LogIn;
end;

procedure TestLogins;
var
  Sent, Record_, Document: TData;
  Text: string;
  I, Count: Integer;

  procedure Refused(const Part, Text, What: string);
  begin
    CheckEquals('3 /after?a=1 ', Copy(Text, 1, 13), What);
    CheckHas(Part, Text, What);
  end;

  { How often the server was asked for an address }
  function Asked(const Path: string): Integer;
  var
    I: Integer;
  begin
    Result := 0;
    for I := 0 to Http.Recorded.Count - 1 do
      if Http.Recorded.At(I)['url'].AsString = Issuer + Path then
        Inc(Result);
  end;

begin
  Claims := TData.Map;
  Head := TData.Map;
  Address := TData.Map;
  SigningKey := KeyOne;
  TokenStatus := 200;
  Cache.Flush;
  Check(not Oidc.IsConfigured, 'nothing in .env');
  CheckHas('0 OpenID Connect: OIDC_ISSUER', Browser.Get('/oidc/login').Content,
    'no login without it');
  CheckHas('0 / ', Browser.Get('/oidc/callback?code=a').Content, 'no answer without it');
  CheckEquals('', Oidc.LogoutUrl('t'), 'no logout without it');
  SetEnv('OIDC_ISSUER', Issuer);
  SetEnv('OIDC_CLIENT_ID', Client);
  SetEnv('OIDC_CLIENT_SECRET', 'a/b c');
  SetEnv('OIDC_REDIRECT_URI', 'https://site.example.com/oidc/callback');
  Check(Oidc.IsConfigured, 'everything in .env');
  for Text in ['http://id.example.com', 'https://', 'https:///a', 'https://id.example.com?a=1'] do
  begin
    SetEnv('OIDC_ISSUER', Text);
    Check(not Oidc.IsConfigured, 'the issuer ' + Text);
  end;
  SetEnv('OIDC_ISSUER', Issuer);

  { The address of the login page }
  FakeServer(DiscoveryOf(Issuer));
  Text := Browser.Get('/oidc/login').Header('Location');
  CheckEquals(Issuer + '/authorize?a=1&response_type=code&client_id=my%20app&redirect_uri=' +
    'https%3A%2F%2Fsite.example.com%2Foidc%2Fcallback&scope=openid%20profile%20email&state=',
    Copy(Text, 1, Pos('state=', Text) + 5), 'the address');
  Sent := ParametersOf(Text);
  CheckEquals('S256', Sent['code_challenge_method'].AsString, 'PKCE');
  CheckEquals(43, Length(Sent['state'].AsString), 'the state');
  Text := Browser.Get('/oidc/login').Header('Location');
  Check(Sent['nonce'].AsString <> ParametersOf(Text)['nonce'].AsString,
    'another one each time');

  { It works }
  CheckEquals('kim /after?a=1', LogIn, 'a login');
  Record_ := Http.Recorded.At(Http.Recorded.Count - 2);
  CheckEquals(Issuer + '/token', Record_['url'].AsString, 'the code was sent');
  Text := Record_['body'].AsString;
  CheckHas('grant_type=authorization_code&code=c0de&redirect_uri=https%3A%2F%2Fsite.example.com' +
    '%2Foidc%2Fcallback&code_verifier=', Text, 'what was sent');
  Check(Pos('client_', Text) = 0, 'the secret is in the header');
  CheckHas(ToBase64('my%20app:a%2Fb%20c'), ToJson(Record_['headers']), 'encoded');
  CheckEquals(1, Asked('/.well-known/openid-configuration'), 'the document is kept');
  FakeServer(DiscoveryOf(Issuer));
  CheckEquals('kim /after?a=1', LogIn, 'another login');
  CheckEquals(0, Asked('/keys'), 'the keys are kept');
  CheckHas('has not started', Browser.Get('/oidc/callback?code=c0de&state=x').Content, 'only once');
  FakeServer(DiscoveryOf(Issuer));
  CheckEquals('kim /', LogIn('//evil.test'), 'not to another site');

  { What comes back is wrong }
  Refused('state', LogInWith(Address, 'state', 'other'), 'another state');
  Refused('state', LogInWith(Address, 'state', TData.Null), 'no state');
  Refused('no code', LogInWith(Address, 'code', TData.Null), 'no code');
  Refused('issuer', LogInWith(Address, 'iss', 'https://evil.test'), 'iss in the address');
  CheckEquals('kim /after?a=1', LogInWith(Address, 'iss', Issuer), 'the right iss');
  Text := LogInWith(Address, 'error', 'access_denied');
  CheckEquals('2 /after?a=1 OpenID Connect: The server has answered access_denied.', Text,
    'cancelled');
  SetEnv('OIDC_FLOW_TTL', '1');
  FakeServer(DiscoveryOf(Issuer));
  Text := ParametersOf(Browser.Get('/oidc/login').Header('Location'))['state'].AsString;
  Sleep(2100);
  CheckHas('too long', Browser.Get('/oidc/callback?code=c0de&state=' + Text).Content, 'too late');
  SetEnv('OIDC_FLOW_TTL', '');

  { The token is wrong }
  Refused('issuer', LogInWith(Claims, 'iss', 'https://evil.test'), 'another issuer');
  Refused('issuer', LogInWith(Claims, 'iss', Issuer + '/'), 'almost the issuer');
  Refused('program', LogInWith(Claims, 'aud', 'other'), 'for another program');
  Refused('program', LogInWith(Claims, 'aud', TData.Null), 'for nobody');
  Refused('program', LogInWith(Claims, 'aud', ParseJson('["my app","other"]')), 'for several');
  Claims['azp'] := Client;
  CheckEquals('kim /after?a=1', LogInWith(Claims, 'aud', ParseJson('["other","my app"]')),
    'for several, with azp');
  CheckEquals('kim /after?a=1', LogInWith(Claims, 'aud', ParseJson('["my app"]')), 'a list of one');
  Refused('no longer', LogInWith(Claims, 'exp', Time - 60), 'over');
  Refused('how long', LogInWith(Claims, 'exp', TData.Null), 'without an end');
  Refused('another login', LogInWith(Claims, 'nonce', 'x'), 'another nonce');
  Refused('another login', LogInWith(Claims, 'nonce', TData.Null), 'no nonce');
  Refused('who', LogInWith(Claims, 'sub', TData.Null), 'nobody');
  Refused('who', LogInWith(Claims, 'sub', StringOfChar('a', 256)), 'a long name');
  Refused('who', LogInWith(Claims, 'sub', 5), 'a number');
  Refused('which key', LogInWith(Head, 'kid', TData.Null), 'no name of a key');
  Refused('not allowed', LogInWith(Head, 'alg', 'none'), 'no algorithm');
  FakeServer(DiscoveryOf(Issuer));
  SigningKey := KeyTwo;
  Refused('signature', LogIn, 'forged');

  { A new key }
  FakeServer(DiscoveryOf(Issuer));
  SigningKey := KeyTwo;
  Head['kid'] := 'two';
  Refused('no key', LogIn, 'a key that the server does not have');
  CheckEquals(1, Asked('/keys'), 'asked again, once');
  Http.StopFaking;
  Http.Fake(Issuer + '/keys', KeySet([PublicKey('two', ModulusTwo)]));
  SigningKey := KeyTwo;
  Head['kid'] := 'two';
  CheckEquals('kim /after?a=1', LogIn, 'a new key');

  { The other server has a problem }
  FakeServer(DiscoveryOf(Issuer));
  TokenStatus := 400;
  Text := LogIn;
  Refused('invalid_grant', Text, 'the code is refused');
  Check(Pos('secret', Text) = 0, 'without the rest of the answer');
  FakeServer(DiscoveryOf(Issuer));
  TokenStatus := 503;
  CheckHas('1 /after?a=1 ', LogIn, 'an error of the server');
  Document := DiscoveryOf(Issuer);
  Document['token_endpoint_auth_methods_supported'] := ParseJson('["client_secret_post"]');
  Cache.Flush;
  FakeServer(Document);
  CheckEquals('kim /after?a=1', LogIn, 'the secret in the form');
  Count := 0;
  for I := 0 to Http.Recorded.Count - 1 do
    if Pos('client_id=my%20app&client_secret=a%2Fb%20c',
      StringReplace(Http.Recorded.At(I)['body'].AsString, '+', '%20', [rfReplaceAll])) > 0 then
      Inc(Count);
  CheckEquals(1, Count, 'it was there');
  Document['token_endpoint_auth_methods_supported'] := ParseJson('["private_key_jwt"]');
  Cache.Flush;
  FakeServer(Document);
  CheckHas('1 /after?a=1 ', LogIn, 'a way that is not known');
  for I := 1 to 6 do
  begin
    Cache.Flush;
    Document := DiscoveryOf(Issuer);
    case I of
      1: Document := DiscoveryOf(Issuer + '/');
      2: Document['token_endpoint'] := 'http://id.example.com/token';
      3: Document.Remove('jwks_uri');
      4: Document := 'no JSON';
    end;
    Http.StopFaking;
    if I = 5 then
      Http.Fake('*', Document, 302)
    else if I = 6 then
      Http.FakeFailure('*')
    else
      Http.Fake('*', Document);
    CheckEquals('1 OpenID Connect: ', Copy(Browser.Get('/oidc/login').Content, 1, 18),
      'a wrong document ' + IntToStr(I));
  end;

  { Logout }
  Check(Oidc.LogoutUrl('t') = '', 'the server does not answer');
  Cache.Flush;
  FakeServer(DiscoveryOf(Issuer));
  CheckEquals(Issuer + '/end', Oidc.LogoutUrl, 'the page for the logout');
  SetEnv('OIDC_POST_LOGOUT_REDIRECT_URI', 'https://site.example.com/');
  CheckEquals(Issuer + '/end?id_token_hint=t&post_logout_redirect_uri=' +
    'https%3A%2F%2Fsite.example.com%2F', Oidc.LogoutUrl('t'), 'and back');
  Cache.Flush;
  Document := DiscoveryOf(Issuer);
  Document['end_session_endpoint'] := 'javascript:alert(1)';
  FakeServer(Document);
  CheckEquals('', Oidc.LogoutUrl('t'), 'not an address');
end;

procedure TOidcBrowser.RunTest;
begin
  TestLogins;
end;

procedure TestOidc;
var
  Path, Name: string;
begin
  for Path in ['/', '/a?b=//c', '/한글', '/a%20b'] do
    Check(IsLocalPath(Path), 'here: ' + Path);
  for Path in ['', 'a', '//evil.test', '/\evil.test', '/%2fevil.test', '/%252fevil.test',
    'https://evil.test', '/a%0d%0ab', '/%5cevil.test', #9'/a'] do
    Check(not IsLocalPath(Path), 'somewhere else: ' + Path);
  try
    Browser := TOidcBrowser.Create;
    try
      Browser.RunBare;
    finally
      Browser.Free;
    end;
  finally
    Http.StopFaking;
    Cache.Flush;
    for Name in ['ISSUER', 'CLIENT_ID', 'CLIENT_SECRET', 'REDIRECT_URI', 'FLOW_TTL',
      'POST_LOGOUT_REDIRECT_URI'] do
      SetEnv('OIDC_' + Name, '');
  end;
end;

initialization
  RegisterRoutes(OidcRoutes);
end.
