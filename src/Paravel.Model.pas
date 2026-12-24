{ The query builder and the models. DB.Table of Laravel is Table here, and a
  model is a class with published properties for the columns:

    type
      TPost = class;
      TPost = class(TModel<TPost>)
      private
        FId: Int64;
        FTitle: string;
      published
        property Id: Int64 read FId write FId;
        property Title: string read FTitle write FTitle;
      end;

    for Post in TPost.Where('votes', '>', 100).Latest.Get do ...

  Inside of a request or a command nobody has to free models and lists. }
unit Paravel.Model;

{$mode delphi}{$H+}

interface

uses
  SysUtils, Classes, TypInfo, Paravel.Support, Paravel.Database;

type
  { No row for First, Find and so on with OrFail. It becomes a 404 page. }
  EModelNotFound = class(EParavel);

  TModel = class;
  TModelClass = class of TModel;
  TModelList = class;
  TPaginator = class;

  TRelationKind = (rkBelongsTo, rkHasOne, rkHasMany, rkBelongsToMany);

  TRelation = class
  private
    FKind: TRelationKind;
    FName: string;
    FRelated: TModelClass;
    { The column that leads to the other table. For rkBelongsToMany it is in the
      pivot table and leads back to this one. }
    FForeignKey: string;
    FPivotTable, FPivotRelatedKey: string;
  public
    property Kind: TRelationKind read FKind;
    property Name: string read FName;
    property Related: TModelClass read FRelated;
    property ForeignKey: string read FForeignKey;
    property PivotTable: string read FPivotTable;
  end;

  TModelColumn = record
    { created_at for the property CreatedAt }
    Name: string;
    Prop: PPropInfo;
    IsDate, IsNullable: Boolean;
  end;

  { What Define says about a class. There is one for all models of the class. }
  TModelInfo = class
  private
    FClass: TModelClass;
    FColumns: array of TModelColumn;
    FFillable, FHidden: TStringList;
    FKeyName, FTableName: string;
    FRelations: TStringList;
    FSoftDeletes: Boolean;
    function AddRelation(AKind: TRelationKind; const AName: string; ARelated: TModelClass): TRelation;
    function GetColumn(Index: Integer): TModelColumn;
    function GetColumnCount: Integer;
    function GetRelation(Index: Integer): TRelation;
    function GetRelationCount: Integer;
    procedure ReadColumns;
  public
    constructor Create(AClass: TModelClass);
    destructor Destroy; override;
    { Without it, TBlogPost has blog_posts. }
    procedure Table(const Name: string);
    { Without it, the key is id. }
    procedure Key(const Name: string);
    { The columns that Fill and CreateFrom may set }
    procedure Fillable(const Names: array of string);
    { Columns and relations that never become JSON }
    procedure Hidden(const Names: array of string);
    { Zero, 0 and '' are stored as NULL in these columns. Dates always are. }
    procedure Nullable(const Names: array of string);
    { Delete only sets deleted_at. }
    procedure SoftDeletes;
    { This table has user_id. }
    procedure BelongsTo(const Name: string; Related: TModelClass; const ForeignKey: string = '');
    { The other table has post_id. }
    procedure HasOne(const Name: string; Related: TModelClass; const ForeignKey: string = '');
    procedure HasMany(const Name: string; Related: TModelClass; const ForeignKey: string = '');
    { A third table has both: post_tag with post_id and tag_id }
    procedure BelongsToMany(const Name: string; Related: TModelClass; const PivotTable: string = '';
      const ForeignKey: string = ''; const RelatedKey: string = '');
    { -1 without such a column }
    function IndexOf(const Column: string): Integer;
    { nil without such a relation }
    function FindRelation(const Name: string): TRelation;
    property TableName: string read FTableName;
    property KeyName: string read FKeyName;
    property ColumnCount: Integer read GetColumnCount;
    property Columns[Index: Integer]: TModelColumn read GetColumn;
    property RelationCount: Integer read GetRelationCount;
    property Relations[Index: Integer]: TRelation read GetRelation;
  end;

  TTrashMode = (tmWithout, tmWith, tmOnly);

  { The statement that a query makes. Names are always quoted and values always
    stay outside of the SQL. Only the methods with Raw take SQL. }
  TQueryCore = class
  private
    FInfo: TModelInfo;
    FClass: TModelClass;
    FTable: string;
    FColumns, FJoins, FWheres, FGroups, FHavings, FOrders: string;
    FColumnValues, FWhereValues, FHavingValues: TDataArray;
    FDistinct, FAfterBracket: Boolean;
    FOpenGroups: Integer;
    FLimit, FOffset: Integer;
    FTrash: TTrashMode;
    FRelated: TStringList;
    procedure AddCondition(const Connector, Sql: string; const Values: array of TData);
    procedure CheckGroups;
    function WhereSql: string;
    { select ... , or a condition that finds the same rows by their key }
    function RowsSql(out Values: TDataArray): string;
    function RelationSql(Relation: TRelation): string;
    function NeedRelation(const Name: string): TRelation;
  public
    constructor Create(const ATable: string; AClass: TModelClass);
    destructor Destroy; override;
    procedure Select(const Columns: array of string);
    procedure SelectRaw(const Sql: string; const Values: array of TData);
    procedure Distinct;
    procedure AddWhere(const Connector, Column, Op: string; const Value: TData);
    procedure AddWhereColumn(const First, Op, Second: string);
    procedure AddIn(const Connector, Column: string; const Values: array of TData; Negate: Boolean);
    procedure AddInList(const Connector, Column: string; const Values: TData; Negate: Boolean);
    procedure AddInQuery(const Connector, Column: string; const Query: IInterface; Negate: Boolean);
    procedure AddNull(const Connector, Column: string; Negate: Boolean);
    procedure AddBetween(const Column: string; const Least, Most: TData; Negate: Boolean);
    procedure AddRaw(const Connector, Sql: string; const Values: array of TData);
    procedure AddHas(const Relation: string; Negate: Boolean);
    procedure AddHasWhere(const Relation, Column, Op: string; const Value: TData);
    procedure OpenGroup(const Connector: string);
    procedure CloseGroup;
    procedure AddJoin(const Kind, Table, First, Op, Second: string);
    procedure GroupBy(const Columns: array of string);
    procedure Having(const Column, Op: string; const Value: TData);
    procedure HavingRaw(const Sql: string; const Values: array of TData);
    procedure OrderBy(const Column, Direction: string);
    procedure OrderByRaw(const Sql: string);
    procedure InRandomOrder;
    procedure SetLimit(Count: Integer);
    procedure SetOffset(Count: Integer);
    procedure ForPage(Page, PerPage: Integer);
    procedure WithRelated(const Relations: array of string);
    procedure WithCount(const Relations: array of string);
    procedure SetTrash(Mode: TTrashMode);
    function ToSql: string;
    function Bindings: TDataArray;
    { Adds the models to List }
    procedure Load(List: TModelList);
    { nil when there is none }
    function First: TModel;
    function Find(const Key: TData): TModel;
    procedure MissingModel;
    function Aggregate(const Sql: string): TData;
    function Count: Int64;
    function Exists: Boolean;
    function Value(const Column: string): TData;
    function Pluck(const Column: string): TData;
    function Paginate(List: TModelList; PerPage, Page: Integer): TPaginator;
    function Insert(const Values: TData): Int64;
    function Update(const Values: TData): Int64;
    function Delete: Int64;
    function Increment(const Column: string; const Amount: TData; const Sign: string): Int64;
    property Info: TModelInfo read FInfo;
  end;

  { A query as a part of another one }
  ISubQuery = interface
    function Core: TQueryCore;
  end;

  { Any number of models. TModels<T> knows their class. }
  TModelList = class(TDataObject)
  private
    FItems: TFPList;
    function GetCount: Integer;
    function GetModel(Index: Integer): TModel;
  public
    constructor Create; override;
    destructor Destroy; override;
    procedure Add(Model: TModel);
    { Loads relations of all models at once }
    procedure LoadRelated(const Relations: array of string);
    { The values of one column }
    function Pluck(const Column: string): TData;
    function ToData: TData; override;
    function Iterable: Boolean; override;
    function DataCount: Integer; override;
    function DataAt(Index: Integer): TData; override;
    function GetMember(const Name: string; out Value: TData): Boolean; override;
    property Count: Integer read GetCount;
    property Models[Index: Integer]: TModel read GetModel;
  end;

  { It must have no fields and no virtual methods of its own, because From uses
    a TModelList as if it was one. }
  TModels<T: class> = class(TModelList)
  private
    function GetTyped(Index: Integer): T;
  public type
    TEnumerator = class
    private
      FList: TModels<T>;
      FIndex: Integer;
      function GetCurrent: T;
    public
      constructor Create(AList: TModels<T>);
      function MoveNext: Boolean;
      property Current: T read GetCurrent;
    end;
  public
    { The models of a relation with HasMany or BelongsToMany }
    class function From(Model: TModel; const Relation: string): TModels<T>; static;
    function First: T;
    function Last: T;
    function GetEnumerator: TEnumerator;
    property Items[Index: Integer]: T read GetTyped; default;
  end;

  { One page of a long list. A view goes through it like through a list, and
    writes the links with $posts->links(). }
  TPaginator = class(TDataObject)
  private
    FItems: TModelList;
    FPage, FPerPage: Integer;
    FTotal: Int64;
  public
    function LastPage: Integer;
    function HasPages: Boolean;
    { HTML with links to the pages near this one }
    function Links: string;
    function Url(APage: Integer): string;
    function ToData: TData; override;
    function Iterable: Boolean; override;
    function DataCount: Integer; override;
    function DataAt(Index: Integer): TData; override;
    function GetMember(const Name: string; out Value: TData): Boolean; override;
    property Items: TModelList read FItems;
    { From 1 }
    property Page: Integer read FPage;
    property PerPage: Integer read FPerPage;
    property Total: Int64 read FTotal;
  end;

  IQuery<T: class> = interface(ISubQuery)
    function Select(const Columns: array of string): IQuery<T>;
    function SelectRaw(const Sql: string; const Values: array of TData): IQuery<T>;
    function Distinct: IQuery<T>;
    function Where(const Column: string; const Value: TData): IQuery<T>; overload;
    function Where(const Column, Op: string; const Value: TData): IQuery<T>; overload;
    function OrWhere(const Column: string; const Value: TData): IQuery<T>; overload;
    function OrWhere(const Column, Op: string; const Value: TData): IQuery<T>; overload;
    function WhereIn(const Column: string; const Values: array of TData): IQuery<T>; overload;
    function WhereIn(const Column: string; const Values: TData): IQuery<T>; overload;
    function WhereIn(const Column: string; const Inner: ISubQuery): IQuery<T>; overload;
    function WhereNotIn(const Column: string; const Values: array of TData): IQuery<T>; overload;
    function WhereNotIn(const Column: string; const Values: TData): IQuery<T>; overload;
    function WhereNotIn(const Column: string; const Inner: ISubQuery): IQuery<T>; overload;
    function WhereNull(const Column: string): IQuery<T>;
    function WhereNotNull(const Column: string): IQuery<T>;
    function OrWhereNull(const Column: string): IQuery<T>;
    function OrWhereNotNull(const Column: string): IQuery<T>;
    function WhereBetween(const Column: string; const Least, Most: TData): IQuery<T>;
    function WhereNotBetween(const Column: string; const Least, Most: TData): IQuery<T>;
    { Compares two columns }
    function WhereColumn(const First, Op, Second: string): IQuery<T>;
    function WhereRaw(const Sql: string; const Values: array of TData): IQuery<T>;
    function OrWhereRaw(const Sql: string; const Values: array of TData): IQuery<T>;
    { A bracket: WhereGroup.Where(...).OrWhere(...).EndGroup }
    function WhereGroup: IQuery<T>;
    function OrWhereGroup: IQuery<T>;
    function EndGroup: IQuery<T>;
    { Only models with something in this relation }
    function WhereHas(const Relation: string): IQuery<T>; overload;
    function WhereHas(const Relation, Column, Op: string; const Value: TData): IQuery<T>; overload;
    function WhereDoesntHave(const Relation: string): IQuery<T>;
    function Join(const Table, First, Op, Second: string): IQuery<T>;
    function LeftJoin(const Table, First, Op, Second: string): IQuery<T>;
    function GroupBy(const Columns: array of string): IQuery<T>;
    function Having(const Column, Op: string; const Value: TData): IQuery<T>;
    function HavingRaw(const Sql: string; const Values: array of TData): IQuery<T>;
    function OrderBy(const Column: string; const Direction: string = 'asc'): IQuery<T>;
    function OrderByDesc(const Column: string): IQuery<T>;
    function OrderByRaw(const Sql: string): IQuery<T>;
    { The newest first }
    function Latest(const Column: string = 'created_at'): IQuery<T>;
    function Oldest(const Column: string = 'created_at'): IQuery<T>;
    function InRandomOrder: IQuery<T>;
    function Limit(Count: Integer): IQuery<T>;
    function Offset(Count: Integer): IQuery<T>;
    function ForPage(Page, PerPage: Integer): IQuery<T>;
    { Loads relations of all models at once: WithRelated(['user', 'comments.user']) }
    function WithRelated(const Relations: array of string): IQuery<T>;
    { Adds comments_count and so on }
    function WithCount(const Relations: array of string): IQuery<T>;
    { Also the models that SoftDeletes has kept }
    function WithTrashed: IQuery<T>;
    function OnlyTrashed: IQuery<T>;
    function Get: TModels<T>;
    { nil without a row }
    function First: T;
    function FirstOrFail: T;
    function Find(const Key: TData): T;
    function FindOrFail(const Key: TData): T;
    { One value of the first row }
    function Value(const Column: string): TData;
    { One column of all rows }
    function Pluck(const Column: string): TData;
    function Exists: Boolean;
    function DoesntExist: Boolean;
    function Count: Int64;
    function Sum(const Column: string): TData;
    function Avg(const Column: string): TData;
    function Min(const Column: string): TData;
    function Max(const Column: string): TData;
    { Page 0 is the one in the address: ?page=2 }
    function Paginate(PerPage: Integer = 15; Page: Integer = 0): TPaginator;
    { Names and values in turn: Insert(['name', 'Kim', 'age', 20]). Returns the
      new id. These methods change rows without making models of them. }
    function Insert(const Values: array of TData): Int64;
    { Returns how many rows have changed }
    function Update(const Values: array of TData): Int64;
    function Delete: Int64;
    function Increment(const Column: string): Int64; overload;
    function Increment(const Column: string; const Amount: TData): Int64; overload;
    function Decrement(const Column: string): Int64; overload;
    function Decrement(const Column: string; const Amount: TData): Int64; overload;
    function ToSql: string;
    function Bindings: TDataArray;
  end;

  TQuery<T: class> = class(TInterfacedObject, ISubQuery, IQuery<T>)
  private
    FCore: TQueryCore;
  public
    constructor Create(const Table: string; ModelClass: TModelClass);
    destructor Destroy; override;
    function Core: TQueryCore;
    function Select(const Columns: array of string): IQuery<T>;
    function SelectRaw(const Sql: string; const Values: array of TData): IQuery<T>;
    function Distinct: IQuery<T>;
    function Where(const Column: string; const Value: TData): IQuery<T>; overload;
    function Where(const Column, Op: string; const Value: TData): IQuery<T>; overload;
    function OrWhere(const Column: string; const Value: TData): IQuery<T>; overload;
    function OrWhere(const Column, Op: string; const Value: TData): IQuery<T>; overload;
    function WhereIn(const Column: string; const Values: array of TData): IQuery<T>; overload;
    function WhereIn(const Column: string; const Values: TData): IQuery<T>; overload;
    function WhereIn(const Column: string; const Inner: ISubQuery): IQuery<T>; overload;
    function WhereNotIn(const Column: string; const Values: array of TData): IQuery<T>; overload;
    function WhereNotIn(const Column: string; const Values: TData): IQuery<T>; overload;
    function WhereNotIn(const Column: string; const Inner: ISubQuery): IQuery<T>; overload;
    function WhereNull(const Column: string): IQuery<T>;
    function WhereNotNull(const Column: string): IQuery<T>;
    function OrWhereNull(const Column: string): IQuery<T>;
    function OrWhereNotNull(const Column: string): IQuery<T>;
    function WhereBetween(const Column: string; const Least, Most: TData): IQuery<T>;
    function WhereNotBetween(const Column: string; const Least, Most: TData): IQuery<T>;
    function WhereColumn(const First, Op, Second: string): IQuery<T>;
    function WhereRaw(const Sql: string; const Values: array of TData): IQuery<T>;
    function OrWhereRaw(const Sql: string; const Values: array of TData): IQuery<T>;
    function WhereGroup: IQuery<T>;
    function OrWhereGroup: IQuery<T>;
    function EndGroup: IQuery<T>;
    function WhereHas(const Relation: string): IQuery<T>; overload;
    function WhereHas(const Relation, Column, Op: string; const Value: TData): IQuery<T>; overload;
    function WhereDoesntHave(const Relation: string): IQuery<T>;
    function Join(const Table, First, Op, Second: string): IQuery<T>;
    function LeftJoin(const Table, First, Op, Second: string): IQuery<T>;
    function GroupBy(const Columns: array of string): IQuery<T>;
    function Having(const Column, Op: string; const Value: TData): IQuery<T>;
    function HavingRaw(const Sql: string; const Values: array of TData): IQuery<T>;
    function OrderBy(const Column: string; const Direction: string = 'asc'): IQuery<T>;
    function OrderByDesc(const Column: string): IQuery<T>;
    function OrderByRaw(const Sql: string): IQuery<T>;
    function Latest(const Column: string = 'created_at'): IQuery<T>;
    function Oldest(const Column: string = 'created_at'): IQuery<T>;
    function InRandomOrder: IQuery<T>;
    function Limit(Count: Integer): IQuery<T>;
    function Offset(Count: Integer): IQuery<T>;
    function ForPage(Page, PerPage: Integer): IQuery<T>;
    function WithRelated(const Relations: array of string): IQuery<T>;
    function WithCount(const Relations: array of string): IQuery<T>;
    function WithTrashed: IQuery<T>;
    function OnlyTrashed: IQuery<T>;
    function Get: TModels<T>;
    function First: T;
    function FirstOrFail: T;
    function Find(const Key: TData): T;
    function FindOrFail(const Key: TData): T;
    function Value(const Column: string): TData;
    function Pluck(const Column: string): TData;
    function Exists: Boolean;
    function DoesntExist: Boolean;
    function Count: Int64;
    function Sum(const Column: string): TData;
    function Avg(const Column: string): TData;
    function Min(const Column: string): TData;
    function Max(const Column: string): TData;
    function Paginate(PerPage: Integer = 15; Page: Integer = 0): TPaginator;
    function Insert(const Values: array of TData): Int64;
    function Update(const Values: array of TData): Int64;
    function Delete: Int64;
    function Increment(const Column: string): Int64; overload;
    function Increment(const Column: string; const Amount: TData): Int64; overload;
    function Decrement(const Column: string): Int64; overload;
    function Decrement(const Column: string; const Amount: TData): Int64; overload;
    function ToSql: string;
    function Bindings: TDataArray;
  end;

  { A row. Use TModel<T> for the classes of a program. }
  TModel = class(TDataObject)
  private
    FExists: Boolean;
    FInfo: TModelInfo;
    { What is in the database, for the columns with a property }
    FOriginal: TData;
    { Columns without a property, such as votes_count }
    FExtra: TData;
    FNulls: TData;
    FRelations: TData;
    function GetValue(const Name: string): TData;
    procedure SetValue(const Name: string; const Value: TData);
    function PropertyData(const Column: TModelColumn): TData;
    function StoredData(const Column: TModelColumn): TData;
    procedure SetProperty(const Column: TModelColumn; const Value: TData);
    procedure ReadRow(const Row: TData);
    procedure Touch(const Name: string; Always: Boolean);
    procedure Remove(Force: Boolean);
  protected
    { Says what the names of the properties do not }
    class procedure Define(Model: TModelInfo); virtual;
    procedure BeforeSave; virtual;
    procedure BeforeCreate; virtual;
    procedure BeforeDelete; virtual;
    procedure AfterSave; virtual;
    procedure AfterCreate; virtual;
    procedure AfterDelete; virtual;
  public
    constructor Create; override;
    class function Info: TModelInfo;
    { Inserts or updates. An update only writes the columns that have changed. }
    procedure Save;
    { Sets several columns, given as names and values in turn. Only those that
      Define names with Fillable are set, so input can go here. }
    procedure Fill(const Values: array of TData); overload;
    procedure Fill(const Values: TData); overload;
    { Fill and Save }
    procedure Update(const Values: array of TData); overload;
    procedure Update(const Values: TData); overload;
    procedure Delete;
    { After Delete with SoftDeletes }
    procedure Restore;
    { Deletes in spite of SoftDeletes }
    procedure ForceDelete;
    { Reads the row again }
    procedure Refresh;
    procedure Increment(const Column: string); overload;
    procedure Increment(const Column: string; const Amount: TData); overload;
    { Leaves only the models of this relation in a query. For RelatedTo. }
    procedure LimitToRelated(Core: TQueryCore; const Name: string);
    function IsDirty: Boolean; overload;
    function IsDirty(const Column: string): Boolean; overload;
    { A property has no value for NULL. These tell it from zero and ''. }
    function IsNull(const Column: string): Boolean;
    procedure SetNull(const Column: string);
    function Key: TData;
    function Trashed: Boolean;
    { The object of a relation: a TModel, a TModelList or NULL. It is loaded when
      it is first needed. A class can have methods with the right types:

        function TPost.User: TUser;
          Result := TUser(Related('user').AsObject);
        function TPost.Comments: TModels<TComment>;
          Result := TModels<TComment>.From(Self, 'comments'); }
    function Related(const Name: string): TData;
    { For BelongsToMany: adds, removes or replaces the rows of the pivot table }
    procedure Attach(const Relation: string; const Keys: array of TData);
    procedure Detach(const Relation: string; const Keys: array of TData);
    procedure Sync(const Relation: string; const Keys: array of TData);
    function GetMember(const Name: string; out Value: TData): Boolean; override;
    function ToData: TData; override;
    { Whether it has a row in the database }
    property Exists: Boolean read FExists;
    { Any column, also one without a property }
    property Values[const Name: string]: TData read GetValue write SetValue; default;
  end;

  TModel<T: class> = class(TModel)
  public
    class function Query: IQuery<T>; static;
    class function Select(const Columns: array of string): IQuery<T>; static;
    class function Where(const Column: string; const Value: TData): IQuery<T>; overload; static;
    class function Where(const Column, Op: string; const Value: TData): IQuery<T>; overload; static;
    class function WhereIn(const Column: string; const Values: array of TData): IQuery<T>;
      overload; static;
    class function WhereIn(const Column: string; const Values: TData): IQuery<T>; overload; static;
    class function WhereIn(const Column: string; const Inner: ISubQuery): IQuery<T>; overload;
      static;
    class function WhereNull(const Column: string): IQuery<T>; static;
    class function WhereNotNull(const Column: string): IQuery<T>; static;
    class function WhereHas(const Relation: string): IQuery<T>; overload; static;
    class function WhereHas(const Relation, Column, Op: string; const Value: TData): IQuery<T>;
      overload; static;
    class function OrderBy(const Column: string; const Direction: string = 'asc'): IQuery<T>;
      static;
    class function OrderByDesc(const Column: string): IQuery<T>; static;
    class function Latest(const Column: string = 'created_at'): IQuery<T>; static;
    class function Oldest(const Column: string = 'created_at'): IQuery<T>; static;
    class function Limit(Count: Integer): IQuery<T>; static;
    class function WithRelated(const Relations: array of string): IQuery<T>; static;
    class function WithCount(const Relations: array of string): IQuery<T>; static;
    class function WithTrashed: IQuery<T>; static;
    class function OnlyTrashed: IQuery<T>; static;
    { A query for the models of a relation of another model:
      TComment.RelatedTo(Post, 'comments').Latest.Get }
    class function RelatedTo(Model: TModel; const Relation: string): IQuery<T>; static;
    class function All: TModels<T>; static;
    class function First: T; static;
    class function Find(const Key: TData): T; static;
    class function FindOrFail(const Key: TData): T; static;
    class function Count: Int64; static;
    class function Paginate(PerPage: Integer = 15): TPaginator; static;
    { Makes a model with Fill and saves it }
    class function CreateFrom(const Values: array of TData): T; overload; static;
    class function CreateFrom(const Values: TData): T; overload; static;
    { The first model with these values, or a new one with both }
    class function FirstOrCreate(const Search, Values: array of TData): T; static;
    class function UpdateOrCreate(const Search, Values: array of TData): T; static;
    { Deletes by key, and returns how many there were }
    class function Destroy(const Keys: array of TData): Integer; overload; static;
  end;

  { A row of a query without a model: Row['name'] }
  TRow = class(TModel)
  end;
  TRows = TModels<TRow>;

{ Table('users').Where('active', True).Get }
function Table(const Name: string): IQuery<TRow>;
{ Names and values in turn, as a map }
function Pairs(const Values: array of TData): TData;

var
  { The web server says which page a request asks for, and the address of
    another one. }
  CurrentPage: function: Integer = nil;
  PageUrl: function(Page: Integer): string = nil;
  { More attributes for a link to a page, or nil }
  PageAttributes: function(Page: Integer): string = nil;

implementation

uses
  Math;

var
  InfoLock: TRTLCriticalSection;
  Infos: TStringList;

function Table(const Name: string): IQuery<TRow>;
begin
  Result := TQuery<TRow>.Create(Name, TRow);
end;

function Pairs(const Values: array of TData): TData;
var
  I: Integer;
begin
  Result := TData.Map;
  if Odd(Length(Values)) then
    raise EParavel.Create('There is a name without a value.');
  for I := 0 to Length(Values) div 2 - 1 do
    Result[Values[I * 2].AsString] := Values[I * 2 + 1];
end;

{ TModelInfo }

constructor TModelInfo.Create(AClass: TModelClass);
begin
  inherited Create;
  FClass := AClass;
  FFillable := TStringList.Create;
  FHidden := TStringList.Create;
  FRelations := TStringList.Create;
  FRelations.OwnsObjects := True;
  FKeyName := 'id';
  FTableName := Plural(SnakeCase(Copy(AClass.ClassName, 2, MaxInt)));
  ReadColumns;
  AClass.Define(Self);
end;

destructor TModelInfo.Destroy;
begin
  FRelations.Free;
  FHidden.Free;
  FFillable.Free;
  inherited Destroy;
end;

procedure TModelInfo.ReadColumns;
var
  List: PPropList;
  I, Count, Found: Integer;
begin
  if FClass.ClassInfo = nil then Exit;
  Count := GetPropList(PTypeInfo(FClass.ClassInfo), List);
  if Count = 0 then Exit;
  SetLength(FColumns, Count);
  Found := 0;
  for I := 0 to Count - 1 do
  begin
    if not (List^[I]^.PropType^.Kind in [tkInteger, tkInt64, tkQWord, tkBool, tkEnumeration,
      tkFloat, tkAString, tkUString, tkSString, tkLString]) then Continue;
    FColumns[Found].Name := SnakeCase(List^[I]^.Name);
    FColumns[Found].Prop := List^[I];
    FColumns[Found].IsDate := (List^[I]^.PropType = TypeInfo(TDateTime)) or
      (List^[I]^.PropType = TypeInfo(TDate));
    Inc(Found);
  end;
  SetLength(FColumns, Found);
  FreeMem(List);
end;

procedure TModelInfo.Table(const Name: string);
begin
  FTableName := Name;
end;

procedure TModelInfo.Key(const Name: string);
begin
  FKeyName := Name;
end;

procedure TModelInfo.Fillable(const Names: array of string);
var
  Name: string;
begin
  for Name in Names do
    FFillable.Add(Name);
end;

procedure TModelInfo.Hidden(const Names: array of string);
var
  Name: string;
begin
  for Name in Names do
    FHidden.Add(Name);
end;

procedure TModelInfo.Nullable(const Names: array of string);
var
  Name: string;
  Index: Integer;
begin
  for Name in Names do
  begin
    Index := IndexOf(Name);
    if Index < 0 then
      raise EParavel.CreateFmt('%s has no property for the column %s.', [FClass.ClassName, Name]);
    FColumns[Index].IsNullable := True;
  end;
end;

procedure TModelInfo.SoftDeletes;
begin
  FSoftDeletes := True;
end;

function TModelInfo.AddRelation(AKind: TRelationKind; const AName: string;
  ARelated: TModelClass): TRelation;
begin
  Result := TRelation.Create;
  Result.FKind := AKind;
  Result.FName := AName;
  Result.FRelated := ARelated;
  FRelations.AddObject(AName, Result);
end;

{ blog_post_id for TBlogPost }
function KeyFor(ModelClass: TClass): string;
begin
  Result := SnakeCase(Copy(ModelClass.ClassName, 2, MaxInt)) + '_id';
end;

procedure TModelInfo.BelongsTo(const Name: string; Related: TModelClass; const ForeignKey: string);
var
  Relation: TRelation;
begin
  Relation := AddRelation(rkBelongsTo, Name, Related);
  Relation.FForeignKey := ForeignKey;
  if ForeignKey = '' then
    Relation.FForeignKey := SnakeCase(Name) + '_id';
end;

procedure TModelInfo.HasOne(const Name: string; Related: TModelClass; const ForeignKey: string);
begin
  HasMany(Name, Related, ForeignKey);
  GetRelation(RelationCount - 1).FKind := rkHasOne;
end;

procedure TModelInfo.HasMany(const Name: string; Related: TModelClass; const ForeignKey: string);
var
  Relation: TRelation;
begin
  Relation := AddRelation(rkHasMany, Name, Related);
  Relation.FForeignKey := ForeignKey;
  if ForeignKey = '' then
    Relation.FForeignKey := KeyFor(FClass);
end;

procedure TModelInfo.BelongsToMany(const Name: string; Related: TModelClass;
  const PivotTable, ForeignKey, RelatedKey: string);
var
  Relation: TRelation;
  Own, Other: string;
begin
  Relation := AddRelation(rkBelongsToMany, Name, Related);
  Own := SnakeCase(Copy(FClass.ClassName, 2, MaxInt));
  Other := SnakeCase(Copy(Related.ClassName, 2, MaxInt));
  Relation.FPivotTable := PivotTable;
  if PivotTable = '' then
    if CompareStr(Own, Other) < 0 then
      Relation.FPivotTable := Own + '_' + Other
    else
      Relation.FPivotTable := Other + '_' + Own;
  Relation.FForeignKey := ForeignKey;
  if ForeignKey = '' then
    Relation.FForeignKey := KeyFor(FClass);
  Relation.FPivotRelatedKey := RelatedKey;
  if RelatedKey = '' then
    Relation.FPivotRelatedKey := KeyFor(Related);
end;

function TModelInfo.IndexOf(const Column: string): Integer;
var
  I: Integer;
begin
  for I := 0 to High(FColumns) do
    if SameText(FColumns[I].Name, Column) then
      Exit(I);
  Result := -1;
end;

function TModelInfo.FindRelation(const Name: string): TRelation;
var
  Index: Integer;
begin
  Index := FRelations.IndexOf(Name);
  if Index < 0 then
    Result := nil
  else
    Result := TRelation(FRelations.Objects[Index]);
end;

function TModelInfo.GetColumn(Index: Integer): TModelColumn;
begin
  Result := FColumns[Index];
end;

function TModelInfo.GetColumnCount: Integer;
begin
  Result := Length(FColumns);
end;

function TModelInfo.GetRelation(Index: Integer): TRelation;
begin
  Result := TRelation(FRelations.Objects[Index]);
end;

function TModelInfo.GetRelationCount: Integer;
begin
  Result := FRelations.Count;
end;

{ TQueryCore }

constructor TQueryCore.Create(const ATable: string; AClass: TModelClass);
begin
  inherited Create;
  FClass := AClass;
  FInfo := AClass.Info;
  FTable := ATable;
  FLimit := -1;
  FOffset := 0;
  FRelated := TStringList.Create;
end;

destructor TQueryCore.Destroy;
begin
  FRelated.Free;
  inherited Destroy;
end;

{ `table`.`name`, `name` as `alias`, or a part of a JSON column: options->theme }
function ColumnSql(const Name: string): string;
var
  At: Integer;
  Part, Path: string;
begin
  At := Pos(' as ', LowerCase(Name));
  if At > 0 then
    Exit(ColumnSql(Trim(Copy(Name, 1, At - 1))) + ' as ' + QuoteName(Trim(Copy(Name, At + 4, MaxInt))));
  At := Pos('->', Name);
  if At = 0 then Exit(QuoteName(Name));
  Path := '$';
  for Part in SplitText(StringReplace(Copy(Name, At + 2, MaxInt), '->', #0, [rfReplaceAll]), #0) do
  begin
    if (Pos('"', Part) > 0) or (Pos('''', Part) > 0) or (Pos('\', Part) > 0) then
      raise EDatabase.CreateFmt('%s is not a valid column.', [Name]);
    Path := Path + '."' + Part + '"';
  end;
  Result := 'json_extract(' + QuoteName(Copy(Name, 1, At - 1)) + ', ''' + Path + ''')';
  if DB.Connection.Driver = 'mysql' then
    Result := 'json_unquote(' + Result + ')';
end;

function OperatorSql(const Op: string): string;
const
  Known: array[0..12] of string = ('=', '<', '>', '<=', '>=', '<>', '!=', 'like', 'not like',
    'regexp', 'not regexp', 'is', 'is not');
var
  I: Integer;
begin
  Result := LowerCase(Trim(Op));
  for I := 0 to High(Known) do
    if Known[I] = Result then Exit;
  raise EDatabase.CreateFmt('"%s" is not an operator for a query.', [Op]);
end;

procedure Append(var List: TDataArray; const Values: array of TData);
var
  I, Old: Integer;
begin
  Old := Length(List);
  SetLength(List, Old + Length(Values));
  for I := 0 to High(Values) do
    List[Old + I] := Values[I];
end;

{ ? with the value, or the SQL of DB.Raw }
function ValueSql(const Value: TData; var Values: TDataArray): string;
begin
  if (Value.Kind = dkObject) and (Value.AsObject is TRawSql) then
    Exit(TRawSql(Value.AsObject).Sql);
  if Value.Kind = dkObject then
    if Value.AsObject is TModel then
    begin
      Append(Values, [TModel(Value.AsObject).Key]);
      Exit('?');
    end;
  Append(Values, [Value]);
  Result := '?';
end;

procedure TQueryCore.AddCondition(const Connector, Sql: string; const Values: array of TData);
begin
  if (FWheres <> '') and not FAfterBracket then
    FWheres := FWheres + ' ' + Connector + ' ';
  FAfterBracket := False;
  FWheres := FWheres + Sql;
  Append(FWhereValues, Values);
end;

procedure TQueryCore.CheckGroups;
begin
  if FOpenGroups > 0 then
    raise EDatabase.Create('A WhereGroup has no EndGroup.');
end;

function TQueryCore.WhereSql: string;
var
  Column: string;
begin
  CheckGroups;
  Result := FWheres;
  if FInfo.FSoftDeletes and (FTrash <> tmWith) then
  begin
    Column := QuoteName(FTable + '.deleted_at') + ' is null';
    if FTrash = tmOnly then
      Column := QuoteName(FTable + '.deleted_at') + ' is not null';
    if Result <> '' then
      Result := '(' + Result + ') and ';
    Result := Result + Column;
  end;
  if Result <> '' then
    Result := ' where ' + Result;
end;

procedure TQueryCore.Select(const Columns: array of string);
var
  Column: string;
begin
  for Column in Columns do
  begin
    if FColumns <> '' then
      FColumns := FColumns + ', ';
    FColumns := FColumns + ColumnSql(Column);
  end;
end;

procedure TQueryCore.SelectRaw(const Sql: string; const Values: array of TData);
begin
  if FColumns <> '' then
    FColumns := FColumns + ', ';
  FColumns := FColumns + Sql;
  Append(FColumnValues, Values);
end;

procedure TQueryCore.Distinct;
begin
  FDistinct := True;
end;

procedure TQueryCore.AddWhere(const Connector, Column, Op: string; const Value: TData);
var
  Sql: string;
  Values: TDataArray;
begin
  if Value.IsNull then
  begin
    { "= null" is never true. }
    Sql := OperatorSql(Op);
    if (Sql <> '=') and (Sql <> '<>') and (Sql <> '!=') and (Sql <> 'is') and (Sql <> 'is not') then
      raise EDatabase.CreateFmt('NULL cannot be compared with "%s".', [Op]);
    AddNull(Connector, Column, (Sql <> '=') and (Sql <> 'is'));
    Exit;
  end;
  Values := nil;
  Sql := ColumnSql(Column) + ' ' + OperatorSql(Op) + ' ' + ValueSql(Value, Values);
  AddCondition(Connector, Sql, Values);
end;

procedure TQueryCore.AddWhereColumn(const First, Op, Second: string);
begin
  AddCondition('and', ColumnSql(First) + ' ' + OperatorSql(Op) + ' ' + ColumnSql(Second), []);
end;

procedure TQueryCore.AddIn(const Connector, Column: string; const Values: array of TData;
  Negate: Boolean);
const
  Words: array[Boolean] of string = (' in (', ' not in (');
var
  I: Integer;
  Marks: string;
begin
  if Length(Values) = 0 then
  begin
    { Nothing is in an empty list. }
    AddCondition(Connector, IntToStr(Ord(Negate)) + ' = 1', []);
    Exit;
  end;
  Marks := '?';
  for I := 1 to High(Values) do
    Marks := Marks + ', ?';
  AddCondition(Connector, ColumnSql(Column) + Words[Negate] + Marks + ')', Values);
end;

procedure TQueryCore.AddInList(const Connector, Column: string; const Values: TData; Negate: Boolean);
var
  Items: TDataArray;
  I: Integer;
begin
  Items := nil;
  SetLength(Items, Values.Count);
  for I := 0 to High(Items) do
    Items[I] := Values.At(I);
  AddIn(Connector, Column, Items, Negate);
end;

procedure TQueryCore.AddInQuery(const Connector, Column: string; const Query: IInterface;
  Negate: Boolean);
const
  Words: array[Boolean] of string = (' in (', ' not in (');
var
  Inner: TQueryCore;
begin
  Inner := ISubQuery(Query).Core;
  AddCondition(Connector, ColumnSql(Column) + Words[Negate] + Inner.ToSql + ')', Inner.Bindings);
end;

procedure TQueryCore.AddNull(const Connector, Column: string; Negate: Boolean);
const
  Words: array[Boolean] of string = (' is null', ' is not null');
begin
  AddCondition(Connector, ColumnSql(Column) + Words[Negate], []);
end;

procedure TQueryCore.AddBetween(const Column: string; const Least, Most: TData; Negate: Boolean);
const
  Words: array[Boolean] of string = (' between ? and ?', ' not between ? and ?');
begin
  AddCondition('and', ColumnSql(Column) + Words[Negate], [Least, Most]);
end;

procedure TQueryCore.AddRaw(const Connector, Sql: string; const Values: array of TData);
begin
  AddCondition(Connector, '(' + Sql + ')', Values);
end;

function TQueryCore.NeedRelation(const Name: string): TRelation;
begin
  Result := FInfo.FindRelation(Name);
  if Result = nil then
    raise EDatabase.CreateFmt('%s has no relation "%s". Define names them.', [FClass.ClassName, Name]);
end;

{ from ... where ..., for the rows that belong to a row of this query }
function TQueryCore.RelationSql(Relation: TRelation): string;
var
  Other: TModelInfo;
  Name: string;
begin
  Other := Relation.Related.Info;
  { A table that leads to itself needs a second name. }
  Name := 'related';
  Result := ' from ' + QuoteName(Other.TableName) + ' as ' + QuoteName(Name);
  case Relation.Kind of
    rkBelongsTo:
      Result := Result + ' where ' + QuoteName(Name + '.' + Other.KeyName) + ' = ' +
        QuoteName(FTable + '.' + Relation.ForeignKey);
    rkHasOne, rkHasMany:
      Result := Result + ' where ' + QuoteName(Name + '.' + Relation.ForeignKey) + ' = ' +
        QuoteName(FTable + '.' + FInfo.KeyName);
    rkBelongsToMany:
      Result := Result + ' inner join ' + QuoteName(Relation.PivotTable) + ' as pivot on ' +
        QuoteName('pivot.' + Relation.FPivotRelatedKey) + ' = ' +
        QuoteName(Name + '.' + Other.KeyName) + ' where ' +
        QuoteName('pivot.' + Relation.ForeignKey) + ' = ' + QuoteName(FTable + '.' + FInfo.KeyName);
  end;
  if Other.FSoftDeletes then
    Result := Result + ' and ' + QuoteName(Name + '.deleted_at') + ' is null';
end;

procedure TQueryCore.AddHas(const Relation: string; Negate: Boolean);
const
  Words: array[Boolean] of string = ('exists (select 1', 'not exists (select 1');
begin
  AddCondition('and', Words[Negate] + RelationSql(NeedRelation(Relation)) + ')', []);
end;

procedure TQueryCore.AddHasWhere(const Relation, Column, Op: string; const Value: TData);
var
  Values: TDataArray;
  Sql: string;
begin
  Values := nil;
  Sql := ValueSql(Value, Values);
  AddCondition('and', 'exists (select 1' + RelationSql(NeedRelation(Relation)) + ' and ' +
    QuoteName('related.' + Column) + ' ' + OperatorSql(Op) + ' ' + Sql + ')', Values);
end;

procedure TQueryCore.OpenGroup(const Connector: string);
begin
  AddCondition(Connector, '(', []);
  FAfterBracket := True;
  Inc(FOpenGroups);
end;

procedure TQueryCore.CloseGroup;
begin
  if FOpenGroups = 0 then
    raise EDatabase.Create('EndGroup has no WhereGroup.');
  if FAfterBracket then
    { An empty bracket is no SQL. }
    FWheres := FWheres + '1 = 1';
  FAfterBracket := False;
  FWheres := FWheres + ')';
  Dec(FOpenGroups);
end;

procedure TQueryCore.AddJoin(const Kind, Table, First, Op, Second: string);
begin
  FJoins := FJoins + ' ' + Kind + ' join ' + ColumnSql(Table) + ' on ' + ColumnSql(First) + ' ' +
    OperatorSql(Op) + ' ' + ColumnSql(Second);
end;

procedure TQueryCore.GroupBy(const Columns: array of string);
var
  Column: string;
begin
  for Column in Columns do
  begin
    if FGroups <> '' then
      FGroups := FGroups + ', ';
    FGroups := FGroups + ColumnSql(Column);
  end;
end;

procedure TQueryCore.Having(const Column, Op: string; const Value: TData);
var
  Values: TDataArray;
  Sql: string;
begin
  Values := nil;
  Sql := ColumnSql(Column) + ' ' + OperatorSql(Op) + ' ' + ValueSql(Value, Values);
  HavingRaw(Sql, Values);
end;

procedure TQueryCore.HavingRaw(const Sql: string; const Values: array of TData);
begin
  if FHavings <> '' then
    FHavings := FHavings + ' and ';
  FHavings := FHavings + Sql;
  Append(FHavingValues, Values);
end;

procedure TQueryCore.OrderBy(const Column, Direction: string);
begin
  if not SameText(Direction, 'asc') and not SameText(Direction, 'desc') then
    raise EDatabase.CreateFmt('The order is "%s". It can be asc or desc.', [Direction]);
  OrderByRaw(ColumnSql(Column) + ' ' + LowerCase(Direction));
end;

procedure TQueryCore.OrderByRaw(const Sql: string);
begin
  if FOrders <> '' then
    FOrders := FOrders + ', ';
  FOrders := FOrders + Sql;
end;

procedure TQueryCore.InRandomOrder;
begin
  if DB.Connection.Driver = 'mysql' then
    OrderByRaw('rand()')
  else
    OrderByRaw('random()');
end;

procedure TQueryCore.SetLimit(Count: Integer);
begin
  FLimit := Max(0, Count);
end;

procedure TQueryCore.SetOffset(Count: Integer);
begin
  FOffset := Max(0, Count);
end;

procedure TQueryCore.ForPage(Page, PerPage: Integer);
begin
  FLimit := Max(1, PerPage);
  { An address can ask for any page. }
  FOffset := EnsureRange(Int64(Max(1, Page) - 1) * FLimit, 0, MaxInt);
end;

procedure TQueryCore.WithRelated(const Relations: array of string);
var
  Relation: string;
begin
  for Relation in Relations do
  begin
    { A wrong name should not wait for the first row. }
    NeedRelation(SplitText(Relation, '.')[0]);
    FRelated.Add(Relation);
  end;
end;

procedure TQueryCore.WithCount(const Relations: array of string);
var
  Relation: string;
begin
  if FColumns = '' then
    FColumns := QuoteName(FTable) + '.*';
  for Relation in Relations do
    SelectRaw('(select count(*)' + RelationSql(NeedRelation(Relation)) + ') as ' +
      QuoteName(SnakeCase(Relation) + '_count'), []);
end;

procedure TQueryCore.SetTrash(Mode: TTrashMode);
begin
  FTrash := Mode;
end;

function TQueryCore.ToSql: string;
begin
  Result := 'select ';
  if FDistinct then
    Result := Result + 'distinct ';
  if FColumns <> '' then
    Result := Result + FColumns
  else if FJoins <> '' then
    { The id of another table must not take the place of the own one. }
    Result := Result + QuoteName(FTable) + '.*'
  else
    Result := Result + '*';
  Result := Result + ' from ' + ColumnSql(FTable) + FJoins + WhereSql;
  if FGroups <> '' then
    Result := Result + ' group by ' + FGroups;
  if FHavings <> '' then
    Result := Result + ' having ' + FHavings;
  if FOrders <> '' then
    Result := Result + ' order by ' + FOrders;
  if FLimit >= 0 then
    Result := Result + ' limit ' + IntToStr(FLimit)
  else if FOffset > 0 then
    { There is no offset without a limit. }
    Result := Result + ' limit 9223372036854775807';
  if FOffset > 0 then
    Result := Result + ' offset ' + IntToStr(FOffset);
end;

function TQueryCore.Bindings: TDataArray;
begin
  Result := nil;
  Append(Result, FColumnValues);
  Append(Result, FWhereValues);
  Append(Result, FHavingValues);
end;

procedure TQueryCore.Load(List: TModelList);
var
  Rows: TDataArray;
  I: Integer;
  Model: TModel;
  Names: array of string;
begin
  Rows := DB.Select(ToSql, Bindings);
  for I := 0 to High(Rows) do
  begin
    Model := FClass.Create;
    List.Add(Model);
    Model.ReadRow(Rows[I]);
  end;
  if (FRelated.Count = 0) or (List.Count = 0) then Exit;
  SetLength(Names, FRelated.Count);
  for I := 0 to High(Names) do
    Names[I] := FRelated[I];
  List.LoadRelated(Names);
end;

function TQueryCore.First: TModel;
var
  List: TModelList;
  Old: Integer;
begin
  Result := nil;
  Old := FLimit;
  FLimit := 1;
  List := TModelList.Create;
  try
    Load(List);
    if List.Count > 0 then
      Result := List.Models[0];
  finally
    FLimit := Old;
    List.Free;
  end;
end;

function TQueryCore.Find(const Key: TData): TModel;
begin
  AddWhere('and', FTable + '.' + FInfo.KeyName, '=', Key);
  Result := First;
end;

procedure TQueryCore.MissingModel;
begin
  if FClass = TRow then
    raise EModelNotFound.CreateFmt('There is no such row in %s.', [FTable]);
  raise EModelNotFound.CreateFmt('There is no such %s.', [Copy(FClass.ClassName, 2, MaxInt)]);
end;

function TQueryCore.Aggregate(const Sql: string): TData;
var
  Text: string;
  Rows: TDataArray;
begin
  if (FGroups <> '') or FDistinct or (FLimit >= 0) or (FOffset > 0) then
    Rows := DB.Select('select ' + Sql + ' as result from (' + ToSql + ') as rows_found', Bindings)
  else
  begin
    Text := 'select ' + Sql + ' as result from ' + ColumnSql(FTable) + FJoins + WhereSql;
    Rows := DB.Select(Text, FWhereValues);
  end;
  Result := Rows[0]['result'];
end;

function TQueryCore.Count: Int64;
begin
  Result := Aggregate('count(*)').AsInteger;
end;

function TQueryCore.Exists: Boolean;
begin
  Result := DB.Select('select exists(' + ToSql + ') as result', Bindings)[0]['result'].AsBoolean;
end;

function TQueryCore.Value(const Column: string): TData;
var
  Old: Integer;
begin
  Old := FLimit;
  FLimit := 1;
  try
    Result := Pluck(Column).At(0);
  finally
    FLimit := Old;
  end;
end;

function TQueryCore.Pluck(const Column: string): TData;
var
  Rows: TDataArray;
  Old: string;
  OldValues: TDataArray;
  I: Integer;
begin
  Old := FColumns;
  OldValues := FColumnValues;
  FColumns := ColumnSql(Column);
  FColumnValues := nil;
  try
    Rows := DB.Select(ToSql, Bindings);
  finally
    FColumns := Old;
    FColumnValues := OldValues;
  end;
  Result := TData.List;
  for I := 0 to High(Rows) do
    Result.Add(Rows[I].At(0));
end;

function TQueryCore.Paginate(List: TModelList; PerPage, Page: Integer): TPaginator;
begin
  if (Page < 1) and Assigned(CurrentPage) then
    Page := CurrentPage;
  Page := Max(1, Page);
  PerPage := Max(1, PerPage);
  Result := TPaginator.Create;
  Result.FItems := List;
  Result.FPage := Page;
  Result.FPerPage := PerPage;
  Result.FTotal := Count;
  ForPage(Page, PerPage);
  Load(List);
end;

function TQueryCore.Insert(const Values: TData): Int64;
var
  Names, Marks: string;
  Items: TDataArray;
  I: Integer;
begin
  Names := '';
  Marks := '';
  Items := nil;
  for I := 0 to Values.Count - 1 do
  begin
    if I > 0 then
    begin
      Names := Names + ', ';
      Marks := Marks + ', ';
    end;
    Names := Names + QuoteName(Values.KeyAt(I));
    Marks := Marks + ValueSql(Values.At(I), Items);
  end;
  if (Names = '') and (DB.Connection.Driver = 'sqlite') then
    DB.Statement('insert into ' + QuoteName(FTable) + ' default values')
  else
    DB.Statement('insert into ' + QuoteName(FTable) + ' (' + Names + ') values (' + Marks + ')', Items);
  Result := DB.Connection.LastId;
end;

function TQueryCore.RowsSql(out Values: TDataArray): string;
var
  Key, Old: string;
begin
  Values := nil;
  if (FLimit < 0) and (FOffset = 0) and (FJoins = '') and (FGroups = '') then
  begin
    Append(Values, FWhereValues);
    Exit(WhereSql);
  end;
  { Not every database has a limit here, and it must never be forgotten. }
  Key := QuoteName(FTable + '.' + FInfo.KeyName);
  Old := FColumns;
  FColumns := Key + ' as id_found';
  try
    Result := ' where ' + QuoteName(FInfo.KeyName) + ' in (select id_found from (' + ToSql +
      ') as rows_found)';
  finally
    FColumns := Old;
  end;
  Append(Values, FWhereValues);
  Append(Values, FHavingValues);
end;

function TQueryCore.Update(const Values: TData): Int64;
var
  Sets, Rows: string;
  Items, RowValues: TDataArray;
  I: Integer;
begin
  if Values.Count = 0 then Exit(0);
  Sets := '';
  Items := nil;
  for I := 0 to Values.Count - 1 do
  begin
    if I > 0 then
      Sets := Sets + ', ';
    Sets := Sets + QuoteName(Values.KeyAt(I)) + ' = ' + ValueSql(Values.At(I), Items);
  end;
  Rows := RowsSql(RowValues);
  Append(Items, RowValues);
  Result := DB.Statement('update ' + QuoteName(FTable) + ' set ' + Sets + Rows, Items);
end;

function TQueryCore.Delete: Int64;
var
  Rows: string;
  Values: TDataArray;
begin
  if FInfo.FSoftDeletes and (FTrash = tmWithout) then
    Exit(Update(Pairs(['deleted_at', Now])));
  Rows := RowsSql(Values);
  Result := DB.Statement('delete from ' + QuoteName(FTable) + Rows, Values);
end;

function TQueryCore.Increment(const Column: string; const Amount: TData; const Sign: string): Int64;
var
  Rows: string;
  Values, Items: TDataArray;
begin
  Rows := RowsSql(Values);
  Items := nil;
  Append(Items, [Amount]);
  Append(Items, Values);
  Result := DB.Statement('update ' + QuoteName(FTable) + ' set ' + QuoteName(Column) + ' = ' +
    QuoteName(Column) + Sign + '?' + Rows, Items);
end;

{ TModelList }

constructor TModelList.Create;
begin
  inherited Create;
  FItems := TFPList.Create;
end;

destructor TModelList.Destroy;
begin
  FItems.Free;
  inherited Destroy;
end;

function TModelList.GetCount: Integer;
begin
  Result := FItems.Count;
end;

function TModelList.GetModel(Index: Integer): TModel;
begin
  Result := TModel(FItems[Index]);
end;

procedure TModelList.Add(Model: TModel);
begin
  FItems.Add(Model);
end;

{ Reads one relation for all models with one query }
procedure LoadRelation(List: TModelList; Relation: TRelation; Loaded: TModelList);
var
  Core: TQueryCore;
  Keys, Key: TData;
  Own, Other, Value: string;
  I, J: Integer;
  Model, Item: TModel;
  Owners: TStringList;
  Info: TModelInfo;
begin
  Info := List.Models[0].FInfo;
  { What the models have, and what the others have to match }
  if Relation.Kind = rkBelongsTo then
  begin
    Own := Relation.ForeignKey;
    Other := Relation.Related.Info.KeyName;
  end
  else
  begin
    Own := Info.KeyName;
    Other := Relation.ForeignKey;
  end;
  Keys := TData.List;
  Owners := TStringList.Create;
  try
    { Sorted, so that the models of a key are found without looking at all }
    for I := 0 to List.Count - 1 do
    begin
      Key := List.Models[I][Own];
      if Key.AsBoolean then
        Owners.AddObject(Key.AsString, List.Models[I]);
      if Relation.Kind in [rkHasMany, rkBelongsToMany] then
        List.Models[I].FRelations[Relation.Name] := TModelList.Create
      else
        List.Models[I].FRelations[Relation.Name] := TData.Null;
    end;
    if Owners.Count = 0 then Exit;
    Owners.Sorted := True;
    for I := 0 to Owners.Count - 1 do
      if (I = 0) or (Owners[I] <> Owners[I - 1]) then
        Keys.Add(TModel(Owners.Objects[I])[Own]);
    Core := TQueryCore.Create(Relation.Related.Info.TableName, Relation.Related);
    try
      if Relation.Kind = rkBelongsToMany then
      begin
        Core.Select([Core.FTable + '.*', 'pivot.' + Relation.ForeignKey + ' as pivot_' +
          Relation.ForeignKey]);
        Core.AddJoin('inner', Relation.PivotTable + ' as pivot', 'pivot.' +
          Relation.FPivotRelatedKey, '=', Core.FTable + '.' + Core.Info.KeyName);
        Other := 'pivot_' + Relation.ForeignKey;
        Core.AddInList('and', 'pivot.' + Relation.ForeignKey, Keys, False);
      end
      else
        Core.AddInList('and', Core.FTable + '.' + Other, Keys, False);
      Core.Load(Loaded);
    finally
      Core.Free;
    end;
    for I := 0 to Loaded.Count - 1 do
    begin
      Item := Loaded.Models[I];
      Value := Item[Other].AsString;
      J := Owners.IndexOf(Value);
      { IndexOf may find any of several. }
      while (J > 0) and (Owners[J - 1] = Value) do
        Dec(J);
      while (J >= 0) and (J < Owners.Count) and (Owners[J] = Value) do
      begin
        Model := TModel(Owners.Objects[J]);
        if Relation.Kind in [rkHasMany, rkBelongsToMany] then
          TModelList(Model.FRelations[Relation.Name].AsObject).Add(Item)
        else if Model.FRelations[Relation.Name].IsNull then
          Model.FRelations[Relation.Name] := Item;
        Inc(J);
      end;
    end;
  finally
    Owners.Free;
  end;
end;

procedure TModelList.LoadRelated(const Relations: array of string);
var
  Path, Name, Rest: string;
  Relation: TRelation;
  Loaded: TModelList;
  Value: TData;
  I, J, At: Integer;
begin
  if Count = 0 then Exit;
  for Path in Relations do
  begin
    At := Pos('.', Path + '.');
    Name := Copy(Path, 1, At - 1);
    Rest := Copy(Path, At + 1, MaxInt);
    Relation := Models[0].FInfo.FindRelation(Name);
    if Relation = nil then
      raise EDatabase.CreateFmt('%s has no relation "%s". Define names them.',
        [Models[0].ClassName, Name]);
    Loaded := TModelList.Create;
    try
      if Models[0].FRelations.Has(Name) then
      begin
        { "comments" and "comments.user" share the comments. }
        for I := 0 to Count - 1 do
        begin
          Value := Models[I].Related(Name);
          if Relation.Kind in [rkHasMany, rkBelongsToMany] then
            for J := 0 to Value.Count - 1 do
              Loaded.Add(TModel(Value.At(J).AsObject))
          else if not Value.IsNull then
            Loaded.Add(TModel(Value.AsObject));
        end;
      end
      else
        LoadRelation(Self, Relation, Loaded);
      if Rest <> '' then
        Loaded.LoadRelated([Rest]);
    finally
      Loaded.Free;
    end;
  end;
end;

function TModelList.Pluck(const Column: string): TData;
var
  I: Integer;
begin
  Result := TData.List;
  for I := 0 to Count - 1 do
    Result.Add(Models[I][Column]);
end;

function TModelList.ToData: TData;
var
  I: Integer;
begin
  Result := TData.List;
  for I := 0 to Count - 1 do
    Result.Add(Models[I]);
end;

function TModelList.Iterable: Boolean;
begin
  Result := True;
end;

function TModelList.DataCount: Integer;
begin
  Result := Count;
end;

function TModelList.DataAt(Index: Integer): TData;
begin
  if (Index < 0) or (Index >= Count) then
    Result := TData.Null
  else
    Result := Models[Index];
end;

function TModelList.GetMember(const Name: string; out Value: TData): Boolean;
begin
  Result := True;
  if Name = 'count' then
    Value := Count
  else if Name = 'isEmpty' then
    Value := Count = 0
  else if Name = 'isNotEmpty' then
    Value := Count > 0
  else if Name = 'first' then
    Value := DataAt(0)
  else if Name = 'last' then
    Value := DataAt(Count - 1)
  else
    Result := inherited GetMember(Name, Value);
end;

{ TModels<T> }

constructor TModels<T>.TEnumerator.Create(AList: TModels<T>);
begin
  inherited Create;
  FList := AList;
  FIndex := -1;
end;

function TModels<T>.TEnumerator.GetCurrent: T;
begin
  Result := FList[FIndex];
end;

function TModels<T>.TEnumerator.MoveNext: Boolean;
begin
  Inc(FIndex);
  Result := FIndex < FList.Count;
end;

function TModels<T>.GetTyped(Index: Integer): T;
begin
  Result := T(TObject(Models[Index]));
end;

class function TModels<T>.From(Model: TModel; const Relation: string): TModels<T>;
begin
  Result := TModels<T>(Pointer(Model.Related(Relation).AsObject));
end;

function TModels<T>.First: T;
begin
  Result := nil;
  if Count > 0 then
    Result := GetTyped(0);
end;

function TModels<T>.Last: T;
begin
  Result := nil;
  if Count > 0 then
    Result := GetTyped(Count - 1);
end;

function TModels<T>.GetEnumerator: TEnumerator;
begin
  Result := TEnumerator.Create(Self);
end;

{ TPaginator }

function TPaginator.LastPage: Integer;
begin
  Result := Max(1, (FTotal + FPerPage - 1) div FPerPage);
end;

function TPaginator.HasPages: Boolean;
begin
  Result := (LastPage > 1) or (FPage > 1);
end;

function TPaginator.Url(APage: Integer): string;
begin
  if Assigned(PageUrl) then
    Result := PageUrl(APage)
  else
    Result := '?page=' + IntToStr(APage);
end;

function TPaginator.Links: string;
var
  I, From: Integer;

  procedure Add(Number: Integer; const Caption, Name: string; Enabled: Boolean);
  var
    More: string;
  begin
    More := '';
    if Enabled and Assigned(PageAttributes) then
      More := PageAttributes(Number);
    if Enabled then
      Result := Result + '<a href="' + EscapeHtml(Url(Number)) + '" class="' + Name + '"' + More +
        '>' + Caption + '</a>'
    else
      Result := Result + '<span class="' + Name + '">' + Caption + '</span>';
  end;

begin
  Result := '';
  if not HasPages then Exit;
  Result := '<nav class="pagination" role="navigation">';
  Add(FPage - 1, '&laquo;', 'page previous', FPage > 1);
  From := Max(1, Min(FPage - 2, LastPage - 4));
  if From > 1 then
    Add(1, '1', 'page', True);
  if From > 2 then
    Add(0, '&hellip;', 'page gap', False);
  for I := From to Min(LastPage, From + 4) do
    if I = FPage then
      Result := Result + '<span class="page current" aria-current="page">' + IntToStr(I) + '</span>'
    else
      Add(I, IntToStr(I), 'page', True);
  if From + 4 < LastPage - 1 then
    Add(0, '&hellip;', 'page gap', False);
  if From + 4 < LastPage then
    Add(LastPage, IntToStr(LastPage), 'page', True);
  Add(FPage + 1, '&raquo;', 'page next', FPage < LastPage);
  Result := Result + '</nav>';
end;

function TPaginator.ToData: TData;
begin
  Result := Pairs(['data', FItems, 'current_page', FPage, 'last_page', LastPage,
    'per_page', FPerPage, 'total', FTotal]);
end;

function TPaginator.Iterable: Boolean;
begin
  Result := True;
end;

function TPaginator.DataCount: Integer;
begin
  Result := FItems.Count;
end;

function TPaginator.DataAt(Index: Integer): TData;
begin
  Result := FItems.DataAt(Index);
end;

function TPaginator.GetMember(const Name: string; out Value: TData): Boolean;
begin
  Result := True;
  if Name = 'links' then
    Value := TData.Html(Links)
  else if Name = 'total' then
    Value := FTotal
  else if Name = 'currentPage' then
    Value := FPage
  else if Name = 'lastPage' then
    Value := LastPage
  else if Name = 'perPage' then
    Value := FPerPage
  else if Name = 'hasPages' then
    Value := HasPages
  else if Name = 'hasMorePages' then
    Value := FPage < LastPage
  else if Name = 'nextPageUrl' then
  begin
    if FPage < LastPage then
      Value := Url(FPage + 1)
    else
      Value := TData.Null;
  end
  else if Name = 'previousPageUrl' then
  begin
    if FPage > 1 then
      Value := Url(FPage - 1)
    else
      Value := TData.Null;
  end
  else
    Result := FItems.GetMember(Name, Value);
end;

{ TQuery<T> }

constructor TQuery<T>.Create(const Table: string; ModelClass: TModelClass);
begin
  inherited Create;
  FCore := TQueryCore.Create(Table, ModelClass);
end;

destructor TQuery<T>.Destroy;
begin
  FCore.Free;
  inherited Destroy;
end;

function TQuery<T>.Core: TQueryCore;
begin
  Result := FCore;
end;

function TQuery<T>.Select(const Columns: array of string): IQuery<T>;
begin
  FCore.Select(Columns);
  Result := Self;
end;

function TQuery<T>.SelectRaw(const Sql: string; const Values: array of TData): IQuery<T>;
begin
  FCore.SelectRaw(Sql, Values);
  Result := Self;
end;

function TQuery<T>.Distinct: IQuery<T>;
begin
  FCore.Distinct;
  Result := Self;
end;

function TQuery<T>.Where(const Column: string; const Value: TData): IQuery<T>;
begin
  FCore.AddWhere('and', Column, '=', Value);
  Result := Self;
end;

function TQuery<T>.Where(const Column, Op: string; const Value: TData): IQuery<T>;
begin
  FCore.AddWhere('and', Column, Op, Value);
  Result := Self;
end;

function TQuery<T>.OrWhere(const Column: string; const Value: TData): IQuery<T>;
begin
  FCore.AddWhere('or', Column, '=', Value);
  Result := Self;
end;

function TQuery<T>.OrWhere(const Column, Op: string; const Value: TData): IQuery<T>;
begin
  FCore.AddWhere('or', Column, Op, Value);
  Result := Self;
end;

function TQuery<T>.WhereIn(const Column: string; const Values: array of TData): IQuery<T>;
begin
  FCore.AddIn('and', Column, Values, False);
  Result := Self;
end;

function TQuery<T>.WhereIn(const Column: string; const Values: TData): IQuery<T>;
begin
  FCore.AddInList('and', Column, Values, False);
  Result := Self;
end;

function TQuery<T>.WhereIn(const Column: string; const Inner: ISubQuery): IQuery<T>;
begin
  FCore.AddInQuery('and', Column, Inner, False);
  Result := Self;
end;

function TQuery<T>.WhereNotIn(const Column: string; const Values: array of TData): IQuery<T>;
begin
  FCore.AddIn('and', Column, Values, True);
  Result := Self;
end;

function TQuery<T>.WhereNotIn(const Column: string; const Values: TData): IQuery<T>;
begin
  FCore.AddInList('and', Column, Values, True);
  Result := Self;
end;

function TQuery<T>.WhereNotIn(const Column: string; const Inner: ISubQuery): IQuery<T>;
begin
  FCore.AddInQuery('and', Column, Inner, True);
  Result := Self;
end;

function TQuery<T>.WhereNull(const Column: string): IQuery<T>;
begin
  FCore.AddNull('and', Column, False);
  Result := Self;
end;

function TQuery<T>.WhereNotNull(const Column: string): IQuery<T>;
begin
  FCore.AddNull('and', Column, True);
  Result := Self;
end;

function TQuery<T>.OrWhereNull(const Column: string): IQuery<T>;
begin
  FCore.AddNull('or', Column, False);
  Result := Self;
end;

function TQuery<T>.OrWhereNotNull(const Column: string): IQuery<T>;
begin
  FCore.AddNull('or', Column, True);
  Result := Self;
end;

function TQuery<T>.WhereBetween(const Column: string; const Least, Most: TData): IQuery<T>;
begin
  FCore.AddBetween(Column, Least, Most, False);
  Result := Self;
end;

function TQuery<T>.WhereNotBetween(const Column: string; const Least, Most: TData): IQuery<T>;
begin
  FCore.AddBetween(Column, Least, Most, True);
  Result := Self;
end;

function TQuery<T>.WhereColumn(const First, Op, Second: string): IQuery<T>;
begin
  FCore.AddWhereColumn(First, Op, Second);
  Result := Self;
end;

function TQuery<T>.WhereRaw(const Sql: string; const Values: array of TData): IQuery<T>;
begin
  FCore.AddRaw('and', Sql, Values);
  Result := Self;
end;

function TQuery<T>.OrWhereRaw(const Sql: string; const Values: array of TData): IQuery<T>;
begin
  FCore.AddRaw('or', Sql, Values);
  Result := Self;
end;

function TQuery<T>.WhereGroup: IQuery<T>;
begin
  FCore.OpenGroup('and');
  Result := Self;
end;

function TQuery<T>.OrWhereGroup: IQuery<T>;
begin
  FCore.OpenGroup('or');
  Result := Self;
end;

function TQuery<T>.EndGroup: IQuery<T>;
begin
  FCore.CloseGroup;
  Result := Self;
end;

function TQuery<T>.WhereHas(const Relation: string): IQuery<T>;
begin
  FCore.AddHas(Relation, False);
  Result := Self;
end;

function TQuery<T>.WhereHas(const Relation, Column, Op: string; const Value: TData): IQuery<T>;
begin
  FCore.AddHasWhere(Relation, Column, Op, Value);
  Result := Self;
end;

function TQuery<T>.WhereDoesntHave(const Relation: string): IQuery<T>;
begin
  FCore.AddHas(Relation, True);
  Result := Self;
end;

function TQuery<T>.Join(const Table, First, Op, Second: string): IQuery<T>;
begin
  FCore.AddJoin('inner', Table, First, Op, Second);
  Result := Self;
end;

function TQuery<T>.LeftJoin(const Table, First, Op, Second: string): IQuery<T>;
begin
  FCore.AddJoin('left', Table, First, Op, Second);
  Result := Self;
end;

function TQuery<T>.GroupBy(const Columns: array of string): IQuery<T>;
begin
  FCore.GroupBy(Columns);
  Result := Self;
end;

function TQuery<T>.Having(const Column, Op: string; const Value: TData): IQuery<T>;
begin
  FCore.Having(Column, Op, Value);
  Result := Self;
end;

function TQuery<T>.HavingRaw(const Sql: string; const Values: array of TData): IQuery<T>;
begin
  FCore.HavingRaw(Sql, Values);
  Result := Self;
end;

function TQuery<T>.OrderBy(const Column: string; const Direction: string): IQuery<T>;
begin
  FCore.OrderBy(Column, Direction);
  Result := Self;
end;

function TQuery<T>.OrderByDesc(const Column: string): IQuery<T>;
begin
  FCore.OrderBy(Column, 'desc');
  Result := Self;
end;

function TQuery<T>.OrderByRaw(const Sql: string): IQuery<T>;
begin
  FCore.OrderByRaw(Sql);
  Result := Self;
end;

function TQuery<T>.Latest(const Column: string): IQuery<T>;
begin
  FCore.OrderBy(Column, 'desc');
  Result := Self;
end;

function TQuery<T>.Oldest(const Column: string): IQuery<T>;
begin
  FCore.OrderBy(Column, 'asc');
  Result := Self;
end;

function TQuery<T>.InRandomOrder: IQuery<T>;
begin
  FCore.InRandomOrder;
  Result := Self;
end;

function TQuery<T>.Limit(Count: Integer): IQuery<T>;
begin
  FCore.SetLimit(Count);
  Result := Self;
end;

function TQuery<T>.Offset(Count: Integer): IQuery<T>;
begin
  FCore.SetOffset(Count);
  Result := Self;
end;

function TQuery<T>.ForPage(Page, PerPage: Integer): IQuery<T>;
begin
  FCore.ForPage(Page, PerPage);
  Result := Self;
end;

function TQuery<T>.WithRelated(const Relations: array of string): IQuery<T>;
begin
  FCore.WithRelated(Relations);
  Result := Self;
end;

function TQuery<T>.WithCount(const Relations: array of string): IQuery<T>;
begin
  FCore.WithCount(Relations);
  Result := Self;
end;

function TQuery<T>.WithTrashed: IQuery<T>;
begin
  FCore.SetTrash(tmWith);
  Result := Self;
end;

function TQuery<T>.OnlyTrashed: IQuery<T>;
begin
  FCore.SetTrash(tmOnly);
  Result := Self;
end;

function TQuery<T>.Get: TModels<T>;
begin
  Result := TModels<T>.Create;
  FCore.Load(Result);
end;

function TQuery<T>.First: T;
begin
  Result := T(TObject(FCore.First));
end;

function TQuery<T>.FirstOrFail: T;
begin
  Result := First;
  if Result = nil then
    FCore.MissingModel;
end;

function TQuery<T>.Find(const Key: TData): T;
begin
  Result := T(TObject(FCore.Find(Key)));
end;

function TQuery<T>.FindOrFail(const Key: TData): T;
begin
  Result := Find(Key);
  if Result = nil then
    FCore.MissingModel;
end;

function TQuery<T>.Value(const Column: string): TData;
begin
  Result := FCore.Value(Column);
end;

function TQuery<T>.Pluck(const Column: string): TData;
begin
  Result := FCore.Pluck(Column);
end;

function TQuery<T>.Exists: Boolean;
begin
  Result := FCore.Exists;
end;

function TQuery<T>.DoesntExist: Boolean;
begin
  Result := not FCore.Exists;
end;

function TQuery<T>.Count: Int64;
begin
  Result := FCore.Count;
end;

function TQuery<T>.Sum(const Column: string): TData;
begin
  Result := FCore.Aggregate('coalesce(sum(' + QuoteName(Column) + '), 0)');
end;

function TQuery<T>.Avg(const Column: string): TData;
begin
  Result := FCore.Aggregate('avg(' + QuoteName(Column) + ')');
end;

function TQuery<T>.Min(const Column: string): TData;
begin
  Result := FCore.Aggregate('min(' + QuoteName(Column) + ')');
end;

function TQuery<T>.Max(const Column: string): TData;
begin
  Result := FCore.Aggregate('max(' + QuoteName(Column) + ')');
end;

function TQuery<T>.Paginate(PerPage, Page: Integer): TPaginator;
begin
  Result := FCore.Paginate(TModels<T>.Create, PerPage, Page);
end;

function TQuery<T>.Insert(const Values: array of TData): Int64;
begin
  Result := FCore.Insert(Pairs(Values));
end;

function TQuery<T>.Update(const Values: array of TData): Int64;
begin
  Result := FCore.Update(Pairs(Values));
end;

function TQuery<T>.Delete: Int64;
begin
  Result := FCore.Delete;
end;

function TQuery<T>.Increment(const Column: string): Int64;
begin
  Result := FCore.Increment(Column, 1, ' + ');
end;

function TQuery<T>.Increment(const Column: string; const Amount: TData): Int64;
begin
  Result := FCore.Increment(Column, Amount, ' + ');
end;

function TQuery<T>.Decrement(const Column: string): Int64;
begin
  Result := FCore.Increment(Column, 1, ' - ');
end;

function TQuery<T>.Decrement(const Column: string; const Amount: TData): Int64;
begin
  Result := FCore.Increment(Column, Amount, ' - ');
end;

function TQuery<T>.ToSql: string;
begin
  Result := FCore.ToSql;
end;

function TQuery<T>.Bindings: TDataArray;
begin
  Result := FCore.Bindings;
end;

{ TModel }

constructor TModel.Create;
begin
  inherited Create;
  FInfo := Info;
  FOriginal := TData.Map;
  FExtra := TData.Map;
  FNulls := TData.Map;
  FRelations := TData.Map;
end;

class procedure TModel.Define(Model: TModelInfo);
begin
end;

class function TModel.Info: TModelInfo;
var
  Index: Integer;
  Name: string;
begin
  { Two classes may have the same name in different units. }
  Name := HexStr(Pointer(Self));
  EnterCriticalSection(InfoLock);
  try
    if Infos.Find(Name, Index) then
      Exit(TModelInfo(Infos.Objects[Index]));
    Result := TModelInfo.Create(TModelClass(Self));
    Infos.AddObject(Name, Result);
  finally
    LeaveCriticalSection(InfoLock);
  end;
end;

procedure TModel.BeforeSave;
begin
end;

procedure TModel.BeforeCreate;
begin
end;

procedure TModel.BeforeDelete;
begin
end;

procedure TModel.AfterSave;
begin
end;

procedure TModel.AfterCreate;
begin
end;

procedure TModel.AfterDelete;
begin
end;

function TModel.PropertyData(const Column: TModelColumn): TData;
var
  Date: TDateTime;
  Number: Double;
begin
  case Column.Prop^.PropType^.Kind of
    tkInteger: Result := Int64(GetOrdProp(Self, Column.Prop));
    tkBool: Result := GetOrdProp(Self, Column.Prop) <> 0;
    tkEnumeration: Result := GetEnumProp(Self, Column.Prop);
    tkInt64, tkQWord: Result := GetInt64Prop(Self, Column.Prop);
    tkFloat:
      if Column.IsDate then
      begin
        Date := GetFloatProp(Self, Column.Prop);
        Result := Date;
      end
      else
      begin
        Number := GetFloatProp(Self, Column.Prop);
        Result := Number;
      end;
  else
    Result := GetStrProp(Self, Column.Prop);
  end;
end;

{ As the database gets it }
function TModel.StoredData(const Column: TModelColumn): TData;
var
  Empty: Boolean;
begin
  Result := PropertyData(Column);
  if Column.IsDate then
  begin
    if Result.AsDateTime = 0 then
      Result := TData.Null
    else if Column.Prop^.PropType = TypeInfo(TDate) then
      Result := FormatDate('Y-m-d', Result.AsDateTime)
    else
      Result := Result.AsString;
    Exit;
  end;
  if Result.Kind = dkString then
    Empty := Result.AsString = ''
  else
    Empty := Result.AsFloat = 0;
  if Empty and (Column.IsNullable and (Result.Kind <> dkBoolean) or FNulls.Has(Column.Name)) then
    Result := TData.Null;
end;

procedure TModel.SetProperty(const Column: TModelColumn; const Value: TData);
var
  Text: string;
  Number: Integer;
begin
  if Value.IsNull then
    FNulls[Column.Name] := True
  else
    FNulls.Remove(Column.Name);
  case Column.Prop^.PropType^.Kind of
    tkInteger: SetOrdProp(Self, Column.Prop, Value.AsInteger);
    tkBool:
      begin
        Text := LowerCase(Value.AsString);
        SetOrdProp(Self, Column.Prop, Ord(Value.AsBoolean and (Text <> 'false') and (Text <> 'off')));
      end;
    tkEnumeration:
      begin
        Text := Value.AsString;
        Number := GetEnumValue(Column.Prop^.PropType, Text);
        if (Number < 0) and Value.IsNumeric then
          Number := Value.AsInteger;
        if (Number < 0) or (Number > GetTypeData(Column.Prop^.PropType)^.MaxValue) then
          if Value.IsNull or (Text = '') then
            Number := 0
          else
            raise EParavel.CreateFmt('"%s" is no value for %s.', [Text, Column.Name]);
        SetOrdProp(Self, Column.Prop, Number);
      end;
    tkInt64, tkQWord: SetInt64Prop(Self, Column.Prop, Value.AsInteger);
    tkFloat:
      if Column.IsDate then
        SetFloatProp(Self, Column.Prop, Value.AsDateTime)
      else
        SetFloatProp(Self, Column.Prop, Value.AsFloat);
  else
    SetStrProp(Self, Column.Prop, Value.AsString);
  end;
end;

procedure TModel.ReadRow(const Row: TData);
var
  I, Index: Integer;
  Name: string;
begin
  FExtra := TData.Map;
  FNulls := TData.Map;
  FOriginal := TData.Map;
  for I := 0 to Row.Count - 1 do
  begin
    Name := Row.KeyAt(I);
    Index := FInfo.IndexOf(Name);
    if Index < 0 then
      FExtra[Name] := Row.At(I)
    else
    begin
      SetProperty(FInfo.FColumns[Index], Row.At(I));
      FOriginal[FInfo.FColumns[Index].Name] := StoredData(FInfo.FColumns[Index]);
    end;
  end;
  FExists := True;
end;

function TModel.GetValue(const Name: string): TData;
var
  Index: Integer;
begin
  Index := FInfo.IndexOf(Name);
  if Index < 0 then
    Exit(FExtra[Name]);
  Result := PropertyData(FInfo.FColumns[Index]);
  if (Result.Kind = dkDateTime) and (Result.AsDateTime = 0) or
    FNulls.Has(FInfo.FColumns[Index].Name) and StoredData(FInfo.FColumns[Index]).IsNull then
    Result := TData.Null;
end;

procedure TModel.SetValue(const Name: string; const Value: TData);
var
  Index: Integer;
begin
  Index := FInfo.IndexOf(Name);
  if Index < 0 then
    FExtra[Name] := Value
  else
    SetProperty(FInfo.FColumns[Index], Value);
end;

function TModel.Key: TData;
begin
  Result := GetValue(FInfo.KeyName);
end;

function TModel.IsNull(const Column: string): Boolean;
begin
  Result := GetValue(Column).IsNull;
end;

procedure TModel.SetNull(const Column: string);
begin
  SetValue(Column, TData.Null);
end;

function TModel.IsDirty(const Column: string): Boolean;
var
  Index: Integer;
  Old, New: TData;
begin
  Index := FInfo.IndexOf(Column);
  if Index < 0 then Exit(False);
  New := StoredData(FInfo.FColumns[Index]);
  if not FOriginal.Has(FInfo.FColumns[Index].Name) then
    { After Select with only some columns: what was not read is not written,
      unless it has a value now. }
    Exit(not FExists or New.AsBoolean and
      ((FInfo.FColumns[Index].Prop^.PropType^.Kind <> tkEnumeration) or
      (GetOrdProp(Self, FInfo.FColumns[Index].Prop) <> 0)));
  Old := FOriginal[FInfo.FColumns[Index].Name];
  Result := (Old.IsNull <> New.IsNull) or (Old.AsString <> New.AsString);
end;

function TModel.IsDirty: Boolean;
var
  I: Integer;
begin
  for I := 0 to High(FInfo.FColumns) do
    if IsDirty(FInfo.FColumns[I].Name) then
      Exit(True);
  Result := False;
end;

procedure TModel.Touch(const Name: string; Always: Boolean);
var
  Index: Integer;
begin
  Index := FInfo.IndexOf(Name);
  if (Index >= 0) and (Always or StoredData(FInfo.FColumns[Index]).IsNull) then
    SetProperty(FInfo.FColumns[Index], Now);
end;

procedure TModel.Save;
var
  Core: TQueryCore;
  Values, Value: TData;
  I, Index: Integer;
  NewId: Int64;
  Created: Boolean;
begin
  if Length(FInfo.FColumns) = 0 then
    raise EParavel.CreateFmt('%s has no published properties to save.', [ClassName]);
  Created := not FExists;
  BeforeSave;
  if Created then
  begin
    BeforeCreate;
    Touch('created_at', False);
    Touch('updated_at', False);
  end
  else
  begin
    if not IsDirty then Exit;
    if not IsDirty('updated_at') then
      Touch('updated_at', True);
  end;
  Values := TData.Map;
  for I := 0 to High(FInfo.FColumns) do
  begin
    Value := StoredData(FInfo.FColumns[I]);
    { The database numbers the rows. }
    if SameText(FInfo.FColumns[I].Name, FInfo.KeyName) and not Value.AsBoolean then Continue;
    if Created or IsDirty(FInfo.FColumns[I].Name) then
      Values[FInfo.FColumns[I].Name] := Value;
  end;
  Core := TQueryCore.Create(FInfo.TableName, TModelClass(ClassType));
  try
    if Created then
    begin
      NewId := Core.Insert(Values);
      Index := FInfo.IndexOf(FInfo.KeyName);
      if (Index >= 0) and not StoredData(FInfo.FColumns[Index]).AsBoolean then
        SetProperty(FInfo.FColumns[Index], NewId);
      FExists := True;
    end
    else
    begin
      Core.SetTrash(tmWith);
      { The old key, in case it has changed }
      Core.AddWhere('and', FInfo.KeyName, '=', FOriginal[FInfo.KeyName]);
      Core.Update(Values);
    end;
  finally
    Core.Free;
  end;
  for I := 0 to High(FInfo.FColumns) do
    FOriginal[FInfo.FColumns[I].Name] := StoredData(FInfo.FColumns[I]);
  { Another user_id leads to another user. }
  for I := 0 to Values.Count - 1 do
    for Index := 0 to FInfo.RelationCount - 1 do
      if (FInfo.Relations[Index].Kind = rkBelongsTo) and
        (FInfo.Relations[Index].ForeignKey = Values.KeyAt(I)) then
        FRelations.Remove(FInfo.Relations[Index].Name);
  if Created then
    AfterCreate;
  AfterSave;
end;

procedure TModel.Fill(const Values: TData);
var
  I: Integer;
  Name: string;
begin
  if (Values.Count > 0) and (FInfo.FFillable.Count = 0) then
    raise EParavel.CreateFmt('%s names no columns with Fillable, so nothing can be filled in.',
      [ClassName]);
  for I := 0 to Values.Count - 1 do
  begin
    Name := Values.KeyAt(I);
    if FInfo.FFillable.IndexOf(Name) >= 0 then
      SetValue(Name, Values.At(I));
  end;
end;

procedure TModel.Fill(const Values: array of TData);
begin
  Fill(Pairs(Values));
end;

procedure TModel.Update(const Values: array of TData);
begin
  Fill(Pairs(Values));
  Save;
end;

procedure TModel.Update(const Values: TData);
begin
  Fill(Values);
  Save;
end;

procedure TModel.Remove(Force: Boolean);
var
  Core: TQueryCore;
begin
  if not FExists then Exit;
  BeforeDelete;
  Core := TQueryCore.Create(FInfo.TableName, TModelClass(ClassType));
  try
    if Force then
      Core.SetTrash(tmWith);
    Core.AddWhere('and', FInfo.KeyName, '=', Key);
    Core.Delete;
  finally
    Core.Free;
  end;
  if FInfo.FSoftDeletes and not Force then
    SetValue('deleted_at', Now)
  else
    FExists := False;
  AfterDelete;
end;

procedure TModel.Delete;
begin
  Remove(False);
end;

procedure TModel.ForceDelete;
begin
  Remove(True);
end;

procedure TModel.Restore;
var
  Core: TQueryCore;
begin
  Core := TQueryCore.Create(FInfo.TableName, TModelClass(ClassType));
  try
    Core.SetTrash(tmWith);
    Core.AddWhere('and', FInfo.KeyName, '=', Key);
    Core.Update(Pairs(['deleted_at', TData.Null]));
  finally
    Core.Free;
  end;
  SetNull('deleted_at');
end;

function TModel.Trashed: Boolean;
begin
  Result := FInfo.FSoftDeletes and not GetValue('deleted_at').IsNull;
end;

procedure TModel.Refresh;
var
  Core: TQueryCore;
  Rows: TDataArray;
begin
  Core := TQueryCore.Create(FInfo.TableName, TModelClass(ClassType));
  try
    Core.SetTrash(tmWith);
    Core.AddWhere('and', FInfo.KeyName, '=', Key);
    Rows := DB.Select(Core.ToSql, Core.Bindings);
    if Rows = nil then
      Core.MissingModel;
  finally
    Core.Free;
  end;
  FRelations := TData.Map;
  ReadRow(Rows[0]);
end;

procedure TModel.Increment(const Column: string);
begin
  Increment(Column, 1);
end;

procedure TModel.Increment(const Column: string; const Amount: TData);
var
  Core: TQueryCore;
  Index: Integer;
begin
  Core := TQueryCore.Create(FInfo.TableName, TModelClass(ClassType));
  try
    Core.AddWhere('and', FInfo.KeyName, '=', Key);
    Core.Increment(Column, Amount, ' + ');
    SetValue(Column, Core.Value(Column));
  finally
    Core.Free;
  end;
  Index := FInfo.IndexOf(Column);
  if Index >= 0 then
    FOriginal[FInfo.FColumns[Index].Name] := StoredData(FInfo.FColumns[Index]);
end;

function TModel.Related(const Name: string): TData;
var
  List: TModelList;
begin
  if not FRelations.Has(Name) then
  begin
    List := TModelList.Create;
    try
      List.Add(Self);
      List.LoadRelated([Name]);
    finally
      List.Free;
    end;
  end;
  Result := FRelations[Name];
end;

procedure TModel.LimitToRelated(Core: TQueryCore; const Name: string);
var
  Relation: TRelation;
begin
  Relation := FInfo.FindRelation(Name);
  if Relation = nil then
    raise EDatabase.CreateFmt('%s has no relation "%s". Define names them.', [ClassName, Name]);
  case Relation.Kind of
    rkBelongsTo:
      Core.AddIn('and', Core.FTable + '.' + Core.Info.KeyName, [GetValue(Relation.ForeignKey)], False);
    rkHasOne, rkHasMany:
      Core.AddIn('and', Core.FTable + '.' + Relation.ForeignKey, [Key], False);
    rkBelongsToMany:
      begin
        Core.AddJoin('inner', Relation.PivotTable + ' as pivot', 'pivot.' +
          Relation.FPivotRelatedKey, '=', Core.FTable + '.' + Core.Info.KeyName);
        Core.AddIn('and', 'pivot.' + Relation.ForeignKey, [Key], False);
      end;
  end;
end;

function PivotOf(Info: TModelInfo; const Name: string): TRelation;
begin
  Result := Info.FindRelation(Name);
  if (Result = nil) or (Result.Kind <> rkBelongsToMany) then
    raise EDatabase.CreateFmt('"%s" is no relation with BelongsToMany.', [Name]);
end;

procedure TModel.Attach(const Relation: string; const Keys: array of TData);
var
  Pivot: TRelation;
  Item: TData;
begin
  Pivot := PivotOf(FInfo, Relation);
  for Item in Keys do
    Table(Pivot.PivotTable).Insert([Pivot.ForeignKey, Key, Pivot.FPivotRelatedKey, Item]);
  FRelations.Remove(Relation);
end;

procedure TModel.Detach(const Relation: string; const Keys: array of TData);
var
  Pivot: TRelation;
begin
  Pivot := PivotOf(FInfo, Relation);
  Table(Pivot.PivotTable).Where(Pivot.ForeignKey, Key).WhereIn(Pivot.FPivotRelatedKey, Keys).Delete;
  FRelations.Remove(Relation);
end;

procedure TModel.Sync(const Relation: string; const Keys: array of TData);
var
  Pivot: TRelation;
  Old, Item, Other: TData;
  Transaction: ITransaction;
  I: Integer;
  Found: Boolean;
begin
  Pivot := PivotOf(FInfo, Relation);
  Transaction := DB.Transaction;
  Table(Pivot.PivotTable).Where(Pivot.ForeignKey, Key).WhereNotIn(Pivot.FPivotRelatedKey, Keys).Delete;
  Old := Table(Pivot.PivotTable).Where(Pivot.ForeignKey, Key).Pluck(Pivot.FPivotRelatedKey);
  for Item in Keys do
  begin
    Found := False;
    for I := 0 to Old.Count - 1 do
    begin
      Other := Old.At(I);
      Found := Found or (Other.AsString = Item.AsString);
    end;
    if not Found then
    begin
      Attach(Relation, [Item]);
      Old.Add(Item);
    end;
  end;
  Transaction.Commit;
  FRelations.Remove(Relation);
end;

function TModel.GetMember(const Name: string; out Value: TData): Boolean;
begin
  Result := True;
  if (FInfo.IndexOf(Name) >= 0) or FExtra.Has(Name) then
    Value := GetValue(Name)
  else if FInfo.FindRelation(Name) <> nil then
    Value := Related(Name)
  else
    Result := inherited GetMember(Name, Value);
end;

function TModel.ToData: TData;
var
  I: Integer;
begin
  Result := TData.Map;
  for I := 0 to High(FInfo.FColumns) do
    if (FInfo.FHidden.IndexOf(FInfo.FColumns[I].Name) < 0) and
      { After Select, what was not read is left out. }
      (not FExists or FOriginal.Has(FInfo.FColumns[I].Name) or IsDirty(FInfo.FColumns[I].Name)) then
      Result.Add(FInfo.FColumns[I].Name, GetValue(FInfo.FColumns[I].Name));
  for I := 0 to FExtra.Count - 1 do
    if FInfo.FHidden.IndexOf(FExtra.KeyAt(I)) < 0 then
      Result[FExtra.KeyAt(I)] := FExtra.At(I);
  for I := 0 to FRelations.Count - 1 do
    if FInfo.FHidden.IndexOf(FRelations.KeyAt(I)) < 0 then
      Result[FRelations.KeyAt(I)] := FRelations.At(I);
end;

{ TModel<T> }

class function TModel<T>.Query: IQuery<T>;
var
  ModelClass: TModelClass;
begin
  ModelClass := TModelClass(TClass(T));
  Result := TQuery<T>.Create(ModelClass.Info.TableName, ModelClass);
end;

class function TModel<T>.Select(const Columns: array of string): IQuery<T>;
begin
  Result := Query.Select(Columns);
end;

class function TModel<T>.Where(const Column: string; const Value: TData): IQuery<T>;
begin
  Result := Query.Where(Column, Value);
end;

class function TModel<T>.Where(const Column, Op: string; const Value: TData): IQuery<T>;
begin
  Result := Query.Where(Column, Op, Value);
end;

class function TModel<T>.WhereIn(const Column: string; const Values: array of TData): IQuery<T>;
begin
  Result := Query.WhereIn(Column, Values);
end;

class function TModel<T>.WhereIn(const Column: string; const Values: TData): IQuery<T>;
begin
  Result := Query.WhereIn(Column, Values);
end;

class function TModel<T>.WhereIn(const Column: string; const Inner: ISubQuery): IQuery<T>;
begin
  Result := Query.WhereIn(Column, Inner);
end;

class function TModel<T>.WhereNull(const Column: string): IQuery<T>;
begin
  Result := Query.WhereNull(Column);
end;

class function TModel<T>.WhereNotNull(const Column: string): IQuery<T>;
begin
  Result := Query.WhereNotNull(Column);
end;

class function TModel<T>.WhereHas(const Relation: string): IQuery<T>;
begin
  Result := Query.WhereHas(Relation);
end;

class function TModel<T>.WhereHas(const Relation, Column, Op: string;
  const Value: TData): IQuery<T>;
begin
  Result := Query.WhereHas(Relation, Column, Op, Value);
end;

class function TModel<T>.OrderBy(const Column: string; const Direction: string): IQuery<T>;
begin
  Result := Query.OrderBy(Column, Direction);
end;

class function TModel<T>.OrderByDesc(const Column: string): IQuery<T>;
begin
  Result := Query.OrderByDesc(Column);
end;

class function TModel<T>.Latest(const Column: string): IQuery<T>;
begin
  Result := Query.Latest(Column);
end;

class function TModel<T>.Oldest(const Column: string): IQuery<T>;
begin
  Result := Query.Oldest(Column);
end;

class function TModel<T>.Limit(Count: Integer): IQuery<T>;
begin
  Result := Query.Limit(Count);
end;

class function TModel<T>.WithRelated(const Relations: array of string): IQuery<T>;
begin
  Result := Query.WithRelated(Relations);
end;

class function TModel<T>.WithCount(const Relations: array of string): IQuery<T>;
begin
  Result := Query.WithCount(Relations);
end;

class function TModel<T>.WithTrashed: IQuery<T>;
begin
  Result := Query.WithTrashed;
end;

class function TModel<T>.OnlyTrashed: IQuery<T>;
begin
  Result := Query.OnlyTrashed;
end;

class function TModel<T>.RelatedTo(Model: TModel; const Relation: string): IQuery<T>;
begin
  Result := Query;
  Model.LimitToRelated(Result.Core, Relation);
end;

class function TModel<T>.All: TModels<T>;
begin
  Result := Query.Get;
end;

class function TModel<T>.First: T;
begin
  Result := Query.First;
end;

class function TModel<T>.Find(const Key: TData): T;
begin
  Result := Query.Find(Key);
end;

class function TModel<T>.FindOrFail(const Key: TData): T;
begin
  Result := Query.FindOrFail(Key);
end;

class function TModel<T>.Count: Int64;
begin
  Result := Query.Count;
end;

class function TModel<T>.Paginate(PerPage: Integer): TPaginator;
begin
  Result := Query.Paginate(PerPage, 0);
end;

class function TModel<T>.CreateFrom(const Values: TData): T;
var
  Model: TModel;
begin
  Model := TModelClass(TClass(T)).Create;
  Model.Update(Values);
  Result := T(TObject(Model));
end;

class function TModel<T>.CreateFrom(const Values: array of TData): T;
begin
  Result := CreateFrom(Pairs(Values));
end;

class function TModel<T>.FirstOrCreate(const Search, Values: array of TData): T;
var
  Found: IQuery<T>;
  Model: TModel;
  I: Integer;
  Wanted: TData;
begin
  Wanted := Pairs(Search);
  Found := Query;
  for I := 0 to Wanted.Count - 1 do
    Found.Where(Wanted.KeyAt(I), Wanted.At(I));
  Result := Found.First;
  if Result <> nil then Exit;
  Model := TModelClass(TClass(T)).Create;
  { The program names these columns, so they need not be fillable. }
  for I := 0 to Wanted.Count - 1 do
    Model[Wanted.KeyAt(I)] := Wanted.At(I);
  Wanted := Pairs(Values);
  for I := 0 to Wanted.Count - 1 do
    Model[Wanted.KeyAt(I)] := Wanted.At(I);
  Model.Save;
  Result := T(TObject(Model));
end;

class function TModel<T>.UpdateOrCreate(const Search, Values: array of TData): T;
var
  Model: TModel;
  I: Integer;
  Wanted: TData;
begin
  Result := FirstOrCreate(Search, Values);
  Model := TModel(TObject(Result));
  Wanted := Pairs(Values);
  for I := 0 to Wanted.Count - 1 do
    Model[Wanted.KeyAt(I)] := Wanted.At(I);
  Model.Save;
end;

class function TModel<T>.Destroy(const Keys: array of TData): Integer;
var
  Found: IQuery<T>;
  Models: TModels<T>;
  I: Integer;
begin
  { One by one, so that BeforeDelete and AfterDelete are called }
  Found := Query;
  Found.Core.AddIn('and', Found.Core.Info.KeyName, Keys, False);
  Models := Found.Get;
  for I := 0 to Models.Count - 1 do
    Models.Models[I].Delete;
  Result := Models.Count;
end;

initialization
  InitCriticalSection(InfoLock);
  Infos := TStringList.Create;
  Infos.Sorted := True;
  Infos.OwnsObjects := True;

finalization
  Infos.Free;
end.
