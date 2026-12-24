{ Models for tests and seeders, with values that look real:

    TPostFactory = class(TFactory<TPost>)
    protected
      function Definition: TData; override;
    end;

    function TPostFactory.Definition: TData;
    begin
      Result := Pairs(['title', Fake.Sentence, 'user_id', TUserFactory.Create]);
    end;

    Post := TPostFactory.Create.Save;
    Posts := TPostFactory.Create.State(['votes', 5]).SaveMany(10);
    User := TUserFactory.Create.Has('posts', TPostFactory.Create, 3).Save;

  A factory as a value makes its model first, and its key becomes the value. A program that
  runs with a scope, as all requests, commands and tests do, needs no Free. }
unit Paravel.Factory;

{$mode delphi}{$H+}

interface

uses
  SysUtils, Paravel.Support, Paravel.Model;

type
  TFactoryCore = class(TDataObject)
  private type
    TChildren = record
      Relation: string;
      Factory: TFactoryCore;
      Count: Integer;
    end;
  private
    FStates: TData;
    FSequence: TDataArray;
    FChildren: array of TChildren;
    FMade: Integer;
    { Values that children get from their parent. They win over all others. }
    FForced: TData;
  protected
    { Names of columns and their values, new for each model. They do not have to be
      Fillable. }
    function Definition: TData; virtual; abstract;
    function ModelClass: TModelClass; virtual; abstract;
    { After Make and after Save }
    procedure Made(Model: TModel); virtual;
    procedure Saved(Model: TModel); virtual;
    procedure AddState(const Values: array of TData);
    procedure AddChildren(const Relation: string; Factory: TFactoryCore; Count: Integer);
  public
    constructor Create; override;
    function MakeModel: TModel;
    function SaveModel: TModel;
    { From 0: which model of this factory it is }
    property Index: Integer read FMade;
  end;

  TFactory<T: class> = class(TFactoryCore)
  protected
    function ModelClass: TModelClass; override;
  public
    { Other values than those of Definition, given as names and values in turn }
    function State(const Values: array of TData): TFactory<T>;
    { One map after the other, again and again: Sequence([Pairs(['kind', 'a']), ...]) }
    function Sequence(const Values: array of TData): TFactory<T>;
    { Saves these models of a relation as well. For BelongsToMany they are attached. }
    function Has(const Relation: string; Factory: TFactoryCore; Count: Integer = 1): TFactory<T>;
    { The other side of a relation: ForModel('user', User) }
    function ForModel(const Relation: string; Model: TModel): TFactory<T>;
    { Without the database }
    function Make: T;
    function MakeMany(Count: Integer): TModels<T>;
    function Save: T;
    function SaveMany(Count: Integer): TModels<T>;
  end;

  { Values that look real. Names, cities and companies are Korean when the language is ko. }
  Fake = class
  public
    class function Name: string; static;
    class function FirstName: string; static;
    class function LastName: string; static;
    { One that no other call has returned in this program. Mails to it go nowhere. }
    class function Email: string; static;
    class function UserName: string; static;
    class function Company: string; static;
    class function City: string; static;
    class function Address: string; static;
    class function Phone: string; static;
    class function Word: string; static;
    class function Words(Count: Integer = 3): string; static;
    class function Sentence(Count: Integer = 6): string; static;
    class function Paragraph(Count: Integer = 3): string; static;
    class function Url: string; static;
    class function Slug: string; static;
    class function Uuid: string; static;
    { Both can be the result. }
    class function Number(Least, Most: Integer): Integer; static;
    { With so many decimal places }
    class function Decimal(Least, Most: Double; Places: Integer = 2): Double; static;
    { True so often of a hundred times }
    class function Bool(Percent: Integer = 50): Boolean; static;
    { A time between so many days ago and now }
    class function PastDate(Days: Integer = 365): TDateTime; static;
    class function FutureDate(Days: Integer = 365): TDateTime; static;
    class function Element(const Values: array of TData): TData; static;
  end;

implementation

uses
  Math, StrUtils, Paravel.Lang, Paravel.Crypto;

{ TFactoryCore }

constructor TFactoryCore.Create;
begin
  inherited Create;
  FStates := TData.Map;
  FForced := TData.Map;
end;

procedure TFactoryCore.Made(Model: TModel);
begin
end;

procedure TFactoryCore.Saved(Model: TModel);
begin
end;

procedure TFactoryCore.AddState(const Values: array of TData);
var
  More: TData;
  I: Integer;
begin
  More := Pairs(Values);
  for I := 0 to More.Count - 1 do
    FStates[More.KeyAt(I)] := More.At(I);
end;

procedure TFactoryCore.AddChildren(const Relation: string; Factory: TFactoryCore; Count: Integer);
begin
  SetLength(FChildren, Length(FChildren) + 1);
  FChildren[High(FChildren)].Relation := Relation;
  FChildren[High(FChildren)].Factory := Factory;
  FChildren[High(FChildren)].Count := Count;
end;

function TFactoryCore.MakeModel: TModel;
var
  Values: TData;

  procedure Take(const Source: TData);
  var
    I: Integer;
  begin
    for I := 0 to Source.Count - 1 do
      Values[Source.KeyAt(I)] := Source.At(I);
  end;

var
  Value: TData;
  I: Integer;
begin
  Values := TData.Map;
  Take(Definition);
  Take(FStates);
  if FSequence <> nil then
    Take(FSequence[FMade mod Length(FSequence)]);
  Take(FForced);
  Result := ModelClass.Create;
  for I := 0 to Values.Count - 1 do
  begin
    { Only what is left of all states makes another model. }
    Value := Values.At(I);
    if Value.Kind = dkObject then
      if Value.AsObject is TFactoryCore then
        Value := TFactoryCore(Value.AsObject).SaveModel.Key
      else if Value.AsObject is TModel then
        Value := TModel(Value.AsObject).Key;
    if Value.IsNull then
      Result.SetNull(Values.KeyAt(I))
    else
      Result[Values.KeyAt(I)] := Value;
  end;
  Made(Result);
  Inc(FMade);
end;

function TFactoryCore.SaveModel: TModel;
var
  Relation: TRelation;
  Child: TModel;
  I, J: Integer;
begin
  Result := MakeModel;
  Result.Save;
  for I := 0 to High(FChildren) do
  begin
    Relation := Result.Info.FindRelation(FChildren[I].Relation);
    if (Relation = nil) or not (Relation.Kind in [rkHasOne, rkHasMany, rkBelongsToMany]) then
      raise EParavel.CreateFmt('%s has no relation "%s" that a factory can fill.',
        [Result.ClassName, FChildren[I].Relation]);
    if Relation.Kind <> rkBelongsToMany then
    begin
      FChildren[I].Factory.FForced[Relation.ForeignKey] := Result.Key;
      if Relation.TypeColumn <> '' then
        FChildren[I].Factory.FForced[Relation.TypeColumn] := Result.Info.MorphType;
    end;
    for J := 1 to FChildren[I].Count do
    begin
      Child := FChildren[I].Factory.SaveModel;
      if Relation.Kind = rkBelongsToMany then
        Result.Attach(Relation.Name, [Child.Key]);
    end;
  end;
  Saved(Result);
end;

{ TFactory<T> }

function TFactory<T>.ModelClass: TModelClass;
begin
  Result := TModelClass(T);
end;

function TFactory<T>.State(const Values: array of TData): TFactory<T>;
begin
  AddState(Values);
  Result := Self;
end;

function TFactory<T>.Sequence(const Values: array of TData): TFactory<T>;
var
  I: Integer;
begin
  SetLength(FSequence, Length(Values));
  for I := 0 to High(Values) do
    FSequence[I] := Values[I];
  Result := Self;
end;

function TFactory<T>.Has(const Relation: string; Factory: TFactoryCore; Count: Integer): TFactory<T>;
begin
  AddChildren(Relation, Factory, Count);
  Result := Self;
end;

function TFactory<T>.ForModel(const Relation: string; Model: TModel): TFactory<T>;
var
  Item: TRelation;
begin
  Item := ModelClass.Info.FindRelation(Relation);
  if (Item = nil) or not (Item.Kind in [rkBelongsTo, rkMorphTo]) then
    raise EParavel.CreateFmt('%s does not belong to a "%s".', [ModelClass.ClassName, Relation]);
  AddState([Item.ForeignKey, Model.Key]);
  if Item.Kind = rkMorphTo then
    AddState([Item.TypeColumn, Model.Info.MorphType]);
  Result := Self;
end;

function TFactory<T>.Make: T;
begin
  Result := T(MakeModel);
end;

function TFactory<T>.MakeMany(Count: Integer): TModels<T>;
var
  I: Integer;
begin
  Result := TModels<T>.Create;
  for I := 1 to Count do
    Result.Add(MakeModel);
end;

function TFactory<T>.Save: T;
begin
  Result := T(SaveModel);
end;

function TFactory<T>.SaveMany(Count: Integer): TModels<T>;
var
  I: Integer;
begin
  Result := TModels<T>.Create;
  for I := 1 to Count do
    Result.Add(SaveModel);
end;

{ Fake }

const
  FirstNames = 'Alice Ben Clara David Emma Felix Grace Henry Iris Jack Kate Liam Mia Noah Olive ' +
    'Paul Quinn Rose Sam Tina Uma Victor Wendy Xavier Yara Zoe';
  LastNames = 'Adams Baker Carter Davis Evans Foster Green Harris Irwin Jones King Lewis Miller ' +
    'Nelson Owens Parker Reed Scott Turner Vance Walker Young';
  Cities = 'Ashford Brookside Clearwater Dunmore Eastfield Fairview Glenwood Harborview Kingsport ' +
    'Lakeside Milton Northgate Oakdale Riverton Springdale Westbrook';
  KoreanFirst = '민준 서연 도윤 서준 하은 지우 예준 수아 지호 하윤 주원 지아 현우 유진 은우 채원 시우 다은 ' +
    '준서 소율';
  KoreanLast = '김 이 박 최 정 강 조 윤 장 임 한 오 서 신 권 황 안 송 류 홍';
  KoreanCities = '서울 부산 대구 인천 광주 대전 울산 수원 창원 고양 용인 청주 전주 천안 포항 제주';
  KoreanCompanies = '한빛 새길 푸른솔 다온 가람 누리 미래 온누리 해오름 마루 별빛 큰나무';
  LatinWords = 'lorem ipsum dolor sit amet consectetur adipiscing elit sed do eiusmod tempor ' +
    'incididunt ut labore et dolore magna aliqua enim ad minim veniam quis nostrud exercitation ' +
    'ullamco laboris nisi aliquip ex ea commodo consequat duis aute irure in reprehenderit ' +
    'voluptate velit esse cillum fugiat nulla pariatur';

var
  Emails: LongInt;

function OneOf(const List: string): string;
var
  Items: TStringArray;
begin
  Items := SplitText(List, ' ');
  Result := Items[Random(Length(Items))];
end;

function IsKorean: Boolean;
begin
  Result := Copy(Lang.Locale, 1, 2) = 'ko';
end;

class function Fake.FirstName: string;
begin
  Result := OneOf(IfThen(IsKorean, KoreanFirst, FirstNames));
end;

class function Fake.LastName: string;
begin
  Result := OneOf(IfThen(IsKorean, KoreanLast, LastNames));
end;

class function Fake.Name: string;
begin
  if IsKorean then
    Result := LastName + FirstName
  else
    Result := FirstName + ' ' + LastName;
end;

class function Fake.UserName: string;
begin
  Result := LowerCase(OneOf(FirstNames)) + IntToStr(Number(10, 9999));
end;

class function Fake.Email: string;
begin
  { example.com is kept for examples, so nobody has an address there. The random part is for
    rows that another run of the program has left. }
  Result := LowerCase(OneOf(FirstNames)) + '.' + IntToStr(InterlockedIncrement(Emails)) +
    RandomToken(3) + '@example.com';
end;

class function Fake.Company: string;
begin
  if IsKorean then
    Result := '주식회사 ' + OneOf(KoreanCompanies)
  else
    Result := OneOf(LastNames) + ' ' + OneOf('Group Ltd Inc Partners Labs');
end;

class function Fake.City: string;
begin
  Result := OneOf(IfThen(IsKorean, KoreanCities, Cities));
end;

class function Fake.Address: string;
begin
  if IsKorean then
    Result := City + ' ' + OneOf('중앙로 시청로 공원로 해안로 학교길 새마을길') + ' ' + IntToStr(Number(1, 300))
  else
    Result := IntToStr(Number(1, 999)) + ' ' + OneOf('Main Oak Park Hill Lake Mill') + ' ' +
      OneOf('Street Road Avenue Lane') + ', ' + City;
end;

class function Fake.Phone: string;
begin
  { Numbers that belong to nobody }
  if IsKorean then
    Result := Format('010-0000-%.4d', [Number(0, 9999)])
  else
    Result := Format('555-01%.2d', [Number(0, 99)]);
end;

class function Fake.Word: string;
begin
  Result := OneOf(LatinWords);
end;

class function Fake.Words(Count: Integer): string;
var
  I: Integer;
begin
  Result := '';
  for I := 1 to Count do
    Result := Result + IfThen(I > 1, ' ') + Word;
end;

class function Fake.Sentence(Count: Integer): string;
begin
  Result := Words(Max(1, Count)) + '.';
  Result[1] := UpCase(Result[1]);
end;

class function Fake.Paragraph(Count: Integer): string;
var
  I: Integer;
begin
  Result := '';
  for I := 1 to Count do
    Result := Result + IfThen(I > 1, ' ') + Sentence(Number(5, 12));
end;

class function Fake.Slug: string;
begin
  Result := StringReplace(Words(3), ' ', '-', [rfReplaceAll]);
end;

class function Fake.Url: string;
begin
  Result := 'https://example.com/' + Slug;
end;

class function Fake.Uuid: string;
begin
  Result := NewUuid;
end;

class function Fake.Number(Least, Most: Integer): Integer;
begin
  Result := Least + Random(Int64(Most) - Least + 1);
end;

class function Fake.Decimal(Least, Most: Double; Places: Integer): Double;
begin
  Result := Min(Most, RoundTo(Least + Random * (Most - Least), -Places));
end;

class function Fake.Bool(Percent: Integer): Boolean;
begin
  Result := Random(100) < Percent;
end;

class function Fake.PastDate(Days: Integer): TDateTime;
begin
  Result := Now - Random * Days;
end;

class function Fake.FutureDate(Days: Integer): TDateTime;
begin
  Result := Now + Random * Days;
end;

class function Fake.Element(const Values: array of TData): TData;
begin
  Result := TData.Null;
  if Length(Values) > 0 then
    Result := Values[Random(Length(Values))];
end;

initialization
  Randomize;
end.
