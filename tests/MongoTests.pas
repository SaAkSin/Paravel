{ Documents of MongoDB, and with TEST_MONGODB=mongodb://... also a server. The tests delete the
  database paravel_test there. }
unit MongoTests;

{$mode delphi}{$H+}

interface

procedure TestBson;
procedure TestMongo;

implementation

uses
  SysUtils, Classes, DateUtils, Testing, Paravel.Support, Paravel.Model, Paravel.Mongo;

type
  TClaimer = class(TThread)
  protected
    procedure Execute; override;
  public
    Claimed: Integer;
    Error: string;
  end;

function Hex(const S: string): string;
var
  C: Char;
begin
  Result := '';
  for C in S do
    Result := Result + LowerCase(IntToHex(Ord(C), 2));
end;

function Bytes(const S: string): string;
var
  I: Integer;
begin
  SetLength(Result, Length(S) div 2);
  for I := 1 to Length(Result) do
    Result[I] := Chr(StrToInt('$' + Copy(S, I * 2 - 1, 2)));
end;

procedure CheckInvalid(const Data, What: string);
begin
  try
    ParseBson(Bytes(Data));
    Check(False, What + ' was accepted');
  except
    on EMongo do Check(True, What);
  end;
end;

procedure TestBson;
var
  Id, Doc, Inner: TData;
  Moment: TDateTime;
  Encoded: string;
begin
  CheckEquals('0500000000', Hex(ToBson(TData.Map)), 'an empty document');
  { From bsonspec.org }
  CheckEquals('160000000268656c6c6f0006000000776f726c640000',
    Hex(ToBson(Pairs(['hello', 'world']))), 'a text');
  CheckEquals('310000000442534f4e002600000002300008000000617765736f6d65000131003333333333331440' +
    '103200c20700000000', Hex(ToBson(Pairs(['BSON', ParseJson('["awesome", 5.05, 1986]')]))), 'a list');
  CheckEquals('100000001061000100000008620001' + '00', Hex(ToBson(Pairs(['a', 1, 'b', True]))) ,
    'a number and a truth');
  CheckEquals('10000000126100000000800000000000', Hex(ToBson(Pairs(['a', Int64(2147483648)]))),
    'a large number');
  CheckEquals('0c0000001061000000008000', Hex(ToBson(Pairs(['a', -2147483648]))),
    'the least small number');
  CheckEquals('080000000a610000', Hex(ToBson(Pairs(['a', TData.Null]))), 'nothing');

  { 2026-12-26T01:02:03.456Z }
  Moment := UniversalTimeToLocal(EncodeDateTime(2026, 12, 26, 1, 2, 3, 456));
  Encoded := ToBson(Pairs(['a', Moment]));
  Check(PInt64(@Encoded[8])^ = 1798246923456, 'the milliseconds of a time');
  Doc := ParseBson(Encoded);
  Check(Doc['a'].Kind = dkDateTime, 'the kind of a time');
  CheckEquals(DateTimeText(Moment), Doc['a'].AsString, 'a time');
  CheckEquals(Hex(Encoded), Hex(ToBson(Doc)), 'a time that comes back');
  { Times that TDateTime does not have stay as they are. }
  Encoded := Bytes('1000000009610000000000000000' + '8000');
  CheckEquals(Hex(Encoded), Hex(ToBson(ParseBson(Encoded))), 'a time long ago');

  Id := ObjectId('0123456789abcdefABCDEF01');
  CheckEquals('0123456789abcdefabcdef01', Id.AsString, 'an ObjectId');
  Check(IsObjectId(Id) and not IsObjectId('0123456789abcdefabcdef01'), 'what an ObjectId is');
  CheckEquals('{"id":"0123456789abcdefabcdef01"}', ToJson(Pairs(['id', Id])), 'an ObjectId in JSON');
  Doc := ParseBson(ToBson(Pairs(['_id', Id])));
  Check(IsObjectId(Doc['_id']), 'an ObjectId that comes back');
  Check(ObjectId.AsString <> ObjectId.AsString, 'every ObjectId is new');
  CheckEquals(24, Length(ObjectId.AsString), 'the length of an ObjectId');
  try
    ObjectId('0123');
    Check(False, 'a short ObjectId was accepted');
  except
    on EMongo do Check(True, 'a short ObjectId');
  end;

  { Every other type comes back with the same bytes: binary, regular expression, code,
    timestamp, decimal, the least and the greatest key }
  Encoded := '056200020000000001ff' + '0b7200612e620069000d630002000000780011740001000000020000' +
    '00136400' + '7b000000000000000000000000004030' + 'ff6d00' + '7f6e00' + '00';
  Encoded := Hex(Chr(Length(Encoded) div 2 + 4) + #0#0#0) + Encoded;
  Doc := ParseBson(Bytes(Encoded));
  CheckEquals(Encoded, Hex(ToBson(Doc)), 'types that only MongoDB has');
  CheckEquals('/a.b/i', Doc['r'].AsString, 'a regular expression');
  CheckEquals('01ff', Hex(Doc['b'].AsString), 'binary data');

  { Written by the driver of PHP }
  Encoded := '42010000075f6964006a4ca7f0123456789abcdef0027469746c65000f000000ec95bdec82acebb29520' +
    'f09f988000106e6f000100000012626967000100000000002000106e656700fbffffff0168616c660000' +
    '0000000000e03f0177686f6c650000000000000000400879657300010a6e6f6e650009617400c07cdeaf' +
    'a2010000096265666f72650024faffffffffffff046c6973740025000000103000010000000231000200' +
    '000062000332000d00000004630005000000000000036d61700005000000000232000b0000006e756d62' +
    '6572206b6579000b7061747465726e00ec95bd5c2e0069000562797465730003000000000001ff057575' +
    '69640010000000040707070707070707070707070707070713707269636500e204000000000000000000' +
    '0000003c30117473000300000009000000ff6d696e007f6d61780000';
  Doc := ParseBson(Bytes(Encoded));
  CheckEquals(Encoded, Hex(ToBson(Doc)), 'a document of PHP');
  Check(Doc['at'].AsDateTime = Moment, 'a time of PHP');
  Check((Doc['whole'].Kind = dkFloat) and (Doc['big'].AsInteger = 9007199254740993),
    'the numbers of PHP');
  CheckHas('"bytes":"AAH/"', ToJson(Doc), 'binary data in JSON');

  { The order of the keys stays, also of names that look like numbers. }
  Inner := Pairs(['b', 1, 'a', Pairs(['2', 'x', '1', TData.List]), 'c', TData.Map]);
  CheckEquals(ToJson(Inner), ToJson(ParseBson(ToBson(Inner))), 'the order of the keys');
  CheckEquals('한글 😀' + #0 + 'x', ParseBson(ToBson(Pairs(['가', '한글 😀' + #0 + 'x'])))['가'].AsString,
    'a text with a zero byte');
  try
    ToBson(Pairs(['a', #$ff]));
    Check(False, 'a text that is not UTF-8 was accepted');
  except
    on EMongo do Check(True, 'not UTF-8');
  end;

  CheckInvalid('', 'nothing at all');
  CheckInvalid('0600000000', 'a wrong size');
  CheckInvalid('16000000026100ff00000061000000000000000000000000', 'a text that is too long');
  CheckInvalid('160000000261000000000061000000000000000000000000', 'a text without its end');
  CheckInvalid('0c0000001061000000', 'half a number');
  CheckInvalid('0d000000426100000000000000', 'an unknown type');
  CheckInvalid('ffffffff00', 'a negative size');

  CheckEquals('a\.b\*\(c\)', QuoteRegex('a.b*(c)'), 'text in a pattern');
end;

{ Several threads want the same documents. Each one can have only one owner. }
procedure TClaimer.Execute;
var
  Scope: TScope;
  Doc: TData;
begin
  Scope := TScope.Create;
  try
    try
      repeat
        Doc := Mongo.Collection('jobs').Where('state', 'waiting').OrderBy('_id')
          .FindAndUpdate(Pairs(['state', 'taken']));
        if not Doc.IsNull then
          Inc(Claimed);
      until Doc.IsNull;
    except
      on E: Exception do Error := E.Message;
    end;
  finally
    Scope.Free;
  end;
end;

function Laws: IMongoQuery;
begin
  Result := Mongo.Collection('laws');
end;

function Titles(const Query: IMongoQuery): string;
var
  Law: TData;
begin
  Result := '';
  for Law in Query.OrderBy('no').Cursor do
    Result := Result + Law['title'].AsString;
end;

procedure TestWrites;
var
  Id, Doc, Ids: TData;
  Outcome: TMongoResult;
begin
  Id := Laws.Insert(['title', 'A', 'no', 1, 'tags', ParseJson('["x", "y"]')]);
  Check(IsObjectId(Id), 'the new id');
  CheckEquals('_id', Laws.First.KeyAt(0), 'the id comes first');
  Ids := Laws.InsertMany([Pairs(['title', 'B', 'no', 2]), Pairs(['_id', 'own', 'title', 'C', 'no', 3]),
    Pairs(['title', 'D', 'no', 4, 'gone', TData.Null])]);
  CheckEquals('own', Ids.At(1).AsString, 'an id of its own');
  CheckEquals(4, Laws.Count, 'the number of documents');

  CheckEquals('A', Laws.Find(Id)['title'].AsString, 'Find');
  CheckEquals('A', Laws.Find(Id.AsString)['title'].AsString, 'Find with a text');
  CheckEquals('C', Laws.Find('own')['title'].AsString, 'Find with an id of its own');
  Check(Laws.Find('0123456789abcdefabcdef01').IsNull, 'Find without a document');
  try
    Laws.FindOrFail('nobody');
    Check(False, 'FindOrFail found something');
  except
    on EModelNotFound do Check(True, 'FindOrFail');
  end;

  { The condition decides whether something happens. }
  Outcome := Laws.Where('_id', Id).Where('no', 1).UpdateOne(Pairs(['no', 10, 'deep.er', 5]));
  Check((Outcome.Matched = 1) and (Outcome.Modified = 1) and Outcome.UpsertedId.IsNull, 'UpdateOne');
  Outcome := Laws.Where('_id', Id).Where('no', 1).UpdateOne(Pairs(['no', 11]));
  Check((Outcome.Matched = 0) and (Outcome.Modified = 0), 'UpdateOne without a document');
  Outcome := Laws.Where('_id', Id).UpdateOne(Pairs(['no', 10]));
  Check((Outcome.Matched = 1) and (Outcome.Modified = 0), 'UpdateOne without a difference');
  CheckEquals(5, Laws.Where('_id', Id).Value('deep.er').AsInteger, 'Value');
  Laws.Where('_id', Id).UpdateOne(Pairs(['$unset', Pairs(['deep', '']), '$set', Pairs(['no', 1])]));
  Check(not Laws.Find(Id).Has('deep'), '$unset');
  { A pipeline can use other fields. }
  Laws.Where('_id', Id).UpdateOne(ParseJson('[{"$set": {"copy": "$title"}}]'));
  CheckEquals('A', Laws.Find(Id)['copy'].AsString, 'a pipeline that changes');

  Outcome := Laws.Where('title', 'E').UpdateOne(Pairs(['no', 5]), True);
  Check(IsObjectId(Outcome.UpsertedId), 'the id of an upsert');
  CheckEquals('E', Laws.Find(Outcome.UpsertedId)['title'].AsString, 'an upsert has the condition');
  CheckEquals(2, Laws.Where('no', '>=', 4).Update(['late', True]), 'Update');
  CheckEquals(2, Laws.Where('late', True).Increment('votes', 3), 'Increment');
  CheckEquals(6, Laws.Where('no', 5).FindAndUpdate(Pairs(['$inc', Pairs(['votes', 3])]))['votes']
    .AsInteger, 'FindAndUpdate');
  CheckEquals(6, Laws.Where('no', 5).FindAndUpdate(Pairs(['votes', 1]), False)['votes'].AsInteger,
    'FindAndUpdate with the old document');
  Check(Laws.Where('no', 77).FindAndUpdate(Pairs(['votes', 1])).IsNull,
    'FindAndUpdate without a document');

  Outcome := Laws.Where('no', 5).Replace(Pairs(['title', 'E', 'no', 6]));
  Doc := Laws.Where('title', 'E').First;
  Check((Outcome.Modified = 1) and (Doc['no'].AsInteger = 6) and not Doc.Has('votes'), 'Replace');
  Outcome := Laws.Where('_id', 'new').Replace(Pairs(['_id', 'new', 'no', 9]), True);
  CheckEquals('new', Outcome.UpsertedId.AsString, 'Replace with an upsert');
  CheckEquals(9, Laws.Where('_id', 'new').FindAndDelete['no'].AsInteger, 'FindAndDelete');
  Check(Laws.Where('_id', 'new').DoesntExist, 'the document is gone');
end;

procedure TestReads;
var
  Law, Step: TData;
  Page: TPaginator;
  Text: string;
begin
  CheckEquals('ABCDE', Titles(Laws), 'all documents');
  CheckEquals('BCD', Titles(Laws.WhereBetween('no', 2, 4)), 'WhereBetween');
  CheckEquals('AD', Titles(Laws.Where('title', 'A').OrWhere('no', '>', 3).Where('no', '<', 5)),
    'OrWhere is weaker than Where');
  CheckEquals('AC', Titles(Laws.WhereIn('title', ['A', 'C', 'Z'])), 'WhereIn');
  CheckEquals('BDE', Titles(Laws.WhereNotIn('title', ['A', 'C', 'Z'])), 'WhereNotIn');
  CheckEquals('ABCDE', Titles(Laws.WhereNull('gone')), 'WhereNull');
  CheckEquals('A', Titles(Laws.WhereNotNull('tags')), 'WhereNotNull');
  CheckEquals('D', Titles(Laws.Where('gone', '$exists', True)), 'an operator');
  CheckEquals('A', Titles(Laws.Where('tags', 'y')), 'a value in a list');
  CheckEquals('A', Titles(Laws.Where('title', 'like', '%a%')), 'like');
  CheckEquals('B', Titles(Laws.Where('title', 'regexp', MongoRegex('^b', 'i'))), 'regexp');
  CheckEquals('C', Titles(Laws.WhereIn('_id', ['own', '0123456789abcdefabcdef01'])), 'ids');
  CheckEquals('A', Titles(Laws.Matching(Pairs(['tags', Pairs(['$size', 2])]))), 'Matching');
  { Input must not become an operator. }
  CheckEquals('', Titles(Laws.Where('title', ParseJson('{"$ne": "x"}'))), 'a map as a value');
  try
    Laws.Where('title', 'near', 'x');
    Check(False, 'an unknown operator was accepted');
  except
    on EMongo do Check(True, 'an unknown operator');
  end;
  CheckEquals('["E","D"]', ToJson(Laws.OrderByDesc('no').Limit(2).Pluck('title')), 'Pluck');
  CheckEquals('["C"]', ToJson(Laws.OrderBy('no').Offset(2).Limit(1).Pluck('title')), 'Offset');
  CheckEquals('{"_id":"own","title":"C"}', ToJson(Laws.Select(['title']).Find('own')), 'Select');

  Page := Laws.Where('no', '>', 1).OrderBy('no').Paginate(3, 2);
  CheckEquals(4, Page.Total, 'the total of a page');
  CheckEquals(1, Page.DataCount, 'the length of a page');
  CheckEquals('E', Page.DataAt(0)['title'].AsString, 'the content of a page');
  CheckHas('page=1', Page.Links, 'the links of a page');
  CheckHas('"last_page":2', ToJson(Page), 'a page as JSON');
  Check(TData(Page)['isEmpty'].AsBoolean = False, 'whether a page is empty');

  Text := '';
  for Step in Laws.Where('no', '<', 4).Aggregate([ParseJson('{"$sort": {"no": -1}}'),
    ParseJson('{"$project": {"_id": 0, "name": {"$concat": ["$title", "!"]}}}')]) do
    Text := Text + ToJson(Step);
  CheckEquals('{"name":"C!"}{"name":"B!"}{"name":"A!"}', Text, 'Aggregate');

  { A loop that stops gives its connection back, and so does an error. }
  for Law in Laws.Cursor do
    Break;
  try
    for Law in Laws.Matching(Pairs(['$nothing', 1])).Cursor do
      Check(False, 'a wrong filter found something');
    Check(False, 'a wrong filter was accepted');
  except
    on E: EMongo do Check((E.Code = 2) and not E.IsDuplicate, 'the code of an error');
  end;
end;

procedure TestIndexes;
var
  I: Integer;
  Found: TData;
begin
  Laws.CreateIndex(Pairs(['title', 1]), Pairs(['unique', True]));
  Laws.CreateIndex(Pairs(['title', 1]), Pairs(['unique', True]));
  Laws.CreateIndex(Pairs(['no', 1, 'title', -1]));
  Found := Laws.Indexes;
  CheckEquals(3, Found.Count, 'the number of indexes');
  CheckEquals('no_1_title_-1', Found.At(2)['name'].AsString, 'the name of an index');
  try
    Laws.Insert(['title', 'A']);
    Check(False, 'a second A was accepted');
  except
    on E: EMongo do Check(E.IsDuplicate and (E.Code = 11000), 'IsDuplicate');
  end;
  try
    Laws.Where('title', 'B').UpdateOne(Pairs(['title', 'A']));
    Check(False, 'a change to a second A was accepted');
  except
    on E: EMongo do Check(E.IsDuplicate, 'IsDuplicate of a change');
  end;
  try
    Laws.Where('title', 'B').FindAndUpdate(Pairs(['title', 'A']));
    Check(False, 'FindAndUpdate to a second A was accepted');
  except
    on E: EMongo do Check(E.IsDuplicate, 'IsDuplicate of FindAndUpdate');
  end;
  Laws.DropIndex('no_1_title_-1');
  CheckEquals(2, Laws.Indexes.Count, 'DropIndex');
  CheckEquals(0, Mongo.Collection('nothing').Indexes.Count, 'indexes without a collection');
  { More documents than one answer of the server has }
  for I := 1 to 3 do
    Mongo.Collection('many').InsertMany([Pairs(['i', I]), Pairs(['i', I * 10])]);
  CheckEquals(6, Mongo.Collection('many').Options(Pairs(['batchSize', 2])).Get.Count, 'batches');
  CheckEquals(3, Mongo.Collection('many').Where('i', '<', 10).Delete, 'Delete');
  CheckEquals(1, Mongo.Collection('many').DeleteOne, 'DeleteOne');
end;

procedure TestThreads;
const
  Jobs = 200;
var
  Threads: array[0..7] of TClaimer;
  Documents: array of TData;
  I, Total: Integer;
begin
  SetLength(Documents, Jobs);
  for I := 0 to Jobs - 1 do
    Documents[I] := Pairs(['state', 'waiting']);
  Mongo.Collection('jobs').InsertMany(Documents);
  for I := 0 to High(Threads) do
    Threads[I] := TClaimer.Create(False);
  Total := 0;
  for I := 0 to High(Threads) do
  begin
    Threads[I].WaitFor;
    CheckEquals('', Threads[I].Error, 'a thread');
    Inc(Total, Threads[I].Claimed);
    Threads[I].Free;
  end;
  CheckEquals(Jobs, Total, 'every document has one owner');
end;

procedure TestMongo;
var
  Uri: string;
begin
  Uri := GetEnvironmentVariable('TEST_MONGODB');
  if Uri = '' then
  begin
    WriteLn('The tests of a MongoDB server need TEST_MONGODB=mongodb://127.0.0.1:27017.');
    Exit;
  end;
  SetEnv('MONGODB_URI', Uri);
  SetEnv('MONGODB_DATABASE', 'paravel_test');
  CheckEquals('paravel_test', Mongo.Database, 'the name of the database');
  Mongo.Command(Pairs(['dropDatabase', 1]));
  CheckEquals(0, Mongo.Collections.Count, 'an empty database');
  Laws.Drop;
  TestWrites;
  TestReads;
  TestIndexes;
  TestThreads;
  Check(Mongo.HasCollection('laws') and not Mongo.HasCollection('law'), 'HasCollection');
  Laws.Drop;
  Check(not Mongo.HasCollection('laws'), 'Drop');
  Mongo.Command(Pairs(['dropDatabase', 1]));
end;

end.
