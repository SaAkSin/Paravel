{ The declarations that lcommon.pp needs on Windows. The unit of this name that belongs to
  lNet never returns what getaddrinfo has found, so this one takes its place. }
unit lws2tcpip;

{$mode objfpc}{$H+}

interface

uses
  WinSock2;

const
  AI_PASSIVE = $1;
  AI_CANONNAME = $2;
  AI_NUMERICHOST = $4;

type
  PAddrInfo = ^TAddrInfo;
  TAddrInfo = record
    ai_flags: LongInt;
    ai_family: LongInt;
    ai_socktype: LongInt;
    ai_protocol: LongInt;
    ai_addrlen: PtrUInt;
    ai_canonname: PAnsiChar;
    ai_addr: PSockAddr;
    ai_next: PAddrInfo;
  end;

function getaddrinfo(Name, Service: PAnsiChar; Hints: PAddrInfo; out Found: PAddrInfo): LongInt;
  stdcall; external 'ws2_32.dll';
procedure freeaddrinfo(Found: PAddrInfo); stdcall; external 'ws2_32.dll';

implementation

end.
