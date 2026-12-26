{% lafdeventerh.inc included by levents.pas }

// arti-studio: new. Without it, lNet has only select for Windows.

{$ifdef LAFD}

  { What the system writes to while it watches a socket }

  TLIoStatus = record
    Status: PtrUInt; // only the lower 32 bits
    Information: PtrUInt;
  end;

  {$push}{$packrecords C}
  TLAfdPollInfo = record
    Timeout: Int64;
    Count: DWord;
    Exclusive: DWord;
    // the first and only one of an array
    Socket: THandle;
    Events: DWord;
    Status: LongInt;
  end;

  TLCompletion = record
    Key: PtrUInt;
    Context: Pointer;
    Internal: PtrUInt;
    Bytes: DWord;
  end;
  {$pop}

  { One socket. It outlives its handle while the system still watches. }

  PLAfdWatch = ^TLAfdWatch;
  TLAfdWatch = record
    IoStatus: TLIoStatus;
    Info: TLAfdPollInfo;
    Handle: TLHandle;        // nil when it has gone
    Socket: THandle;
    Device: Integer;         // index in FDevices
    Asked: DWord;            // what the system watches for
    Pending: Boolean;        // the system still has it
    Canceled: Boolean;
    Queued: Boolean;         // it is in the list of FQueue
    Next: PLAfdWatch;
  end;

  { TLAfdEventer

    Asks the socket driver of Windows (AFD) to watch each socket, and gets its answers from
    an I/O completion port. So waiting takes no longer when there are more sockets, and what
    comes is what poll would tell: a socket can be read or written. wepoll and libuv do the
    same. Microsoft does not document this use of the driver. }

  TLAfdEventer = class(TLEventer)
   protected
    FTimeout: Integer;
    FPort: THandle;
    FDevices: array of record
      Handle: THandle;
      Count: Integer;
    end;
    FQueue: PLAfdWatch;      // those that may need a new question
    FPending: Integer;
    FReady: array[0..127] of TLCompletion;
    FReadyCount, FReadyAt: Integer;
    function GetTimeout: Integer; override;
    procedure SetTimeout(const Value: Integer); override;
    procedure HandleIgnoreRead(aHandle: TLHandle); override;
    procedure HandleIgnoreWrite(aHandle: TLHandle); override;
    procedure InternalUnplugHandle(aHandle: TLHandle); override;
    function TakeDevice: Integer;
    procedure Enqueue(aWatch: PLAfdWatch);
    procedure FreeWatch(aWatch: PLAfdWatch);
    procedure Cancel(aWatch: PLAfdWatch);
    procedure Ask(aWatch: PLAfdWatch);
    procedure AskAll;
    function Wait(const aTimeout: DWord): Boolean;
    function Answer(aWatch: PLAfdWatch): Boolean;
   public
    constructor Create; override;
    destructor Destroy; override;
    function AddHandle(aHandle: TLHandle): Boolean; override;
    procedure UnregisterHandle(aHandle: TLHandle); override;
    function CallAction: Boolean; override;
    class function Works: Boolean;
  end;

{$endif} // LAFD
