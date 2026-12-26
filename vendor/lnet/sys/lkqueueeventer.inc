{% lkqueueeventer.inc included by levents.pas }

{$ifdef BSD}

{ TLKQueueEventer }

constructor TLKQueueEventer.Create;
begin
  inherited Create;
  Inflate;
  FFreeSlot := 0;
  FTimeout.tv_sec := 0;
  FTimeout.tv_nsec := 0;
  FQueue := KQueue;
  if FQueue < 0 then
    raise Exception.Create('Unable to create kqueue: ' + StrError(fpGetErrno));
end;

destructor TLKQueueEventer.Destroy;
begin
  inherited Destroy; // arti-studio: first, because the handles unregister here
  fpClose(FQueue);
end;

function TLKQueueEventer.GetTimeout: Integer;
begin
  if FTimeout.tv_sec < 0 then // arti-studio: the units were wrong here and in SetTimeout
    Result := -1
  else
    Result := FTimeout.tv_sec * 1000 + FTimeout.tv_nsec div (1000 * 1000);
end;

procedure TLKQueueEventer.SetTimeout(const Value: Integer);
begin
  if Value >= 0 then begin
    FTimeout.tv_sec := Value div 1000;
    FTimeout.tv_nsec := (Value mod 1000) * 1000 * 1000;
  end else begin
    FTimeout.tv_sec := -1;
    FTimeout.tv_nsec := 0;
  end;
end;

// arti-studio: makes room before it writes. It was the other way round, and one too late.
procedure TLKQueueEventer.AddChange(aHandle: TLHandle; const aFilter, aFlags: Integer);
begin
  if FFreeSlot >= Length(FChanges) then
    Inflate;
  EV_SET(@FChanges[FFreeSlot], aHandle.FHandle, aFilter, aFlags, 0, 0, Pointer(aHandle));
  Inc(FFreeSlot);
end;

procedure TLKQueueEventer.HandleIgnoreRead(aHandle: TLHandle);
begin
  if aHandle.IgnoreRead then
    AddChange(aHandle, EVFILT_READ, EV_DISABLE)
  else // arti-studio: AddHandle leaves it out when nobody wants to read yet
    AddChange(aHandle, EVFILT_READ, EV_ADD or EV_ENABLE);
end;

procedure TLKQueueEventer.Inflate;
const
  BASE_SIZE = 100;
var
  OldLength: Integer;
begin
  OldLength := Length(FChanges);
  if OldLength > 1 then begin
    SetLength(FChanges, OldLength * 2); // arti-studio: was Sqr, 100 million after 10000
    SetLength(FEvents, OldLength * 2);
  end else begin
    SetLength(FChanges, BASE_SIZE);
    SetLength(FEvents, BASE_SIZE);
  end;
end;

function TLKQueueEventer.AddHandle(aHandle: TLHandle): Boolean;
begin
  Result := inherited AddHandle(aHandle);
  if not Result then
    Exit;

  AddChange(aHandle, EVFILT_WRITE, EV_ADD or EV_CLEAR);
  if not aHandle.FIgnoreRead then
    AddChange(aHandle, EVFILT_READ, EV_ADD or EV_ENABLE);
end;

// arti-studio: kqueue would go on to tell of a handle that is not there anymore
procedure TLKQueueEventer.InternalUnplugHandle(aHandle: TLHandle);
var
  i, Kept: Integer;
  Change: TKEvent;
begin
  if (aHandle.FEventer = Self) and not FInLoop then begin
    Kept := 0;
    for i := 0 to FFreeSlot - 1 do
      if FChanges[i].uData <> Pointer(aHandle) then begin
        FChanges[Kept] := FChanges[i];
        Inc(Kept);
      end;
    FFreeSlot := Kept;
    if OwnsDescriptor(aHandle) then begin
      EV_SET(@Change, aHandle.FHandle, EVFILT_WRITE, EV_DELETE, 0, 0, nil);
      KEvent(FQueue, @Change, 1, nil, 0, nil);
      EV_SET(@Change, aHandle.FHandle, EVFILT_READ, EV_DELETE, 0, 0, nil);
      KEvent(FQueue, @Change, 1, nil, 0, nil);
    end;
  end;
  inherited InternalUnplugHandle(aHandle);
end;

function TLKQueueEventer.CallAction: Boolean;
var
  i, n: Integer;
  Temp: TLHandle;
begin
  Result := False;
  if FInLoop then
    Exit;

  if FTimeout.tv_sec >= 0 then
    n := KEvent(FQueue, @FChanges[0], FFreeSlot,
              @FEvents[0], Length(FEvents), @FTimeout)
  else
    n := KEvent(FQueue, @FChanges[0], FFreeSlot,
              @FEvents[0], Length(FEvents), nil);

  FFreeSlot := 0;
  if n < 0 then
    Bail('Error on kqueue', LSocketError);
  Result := n > 0;
  if Result then begin
    FInLoop := True;
    for i := 0 to n-1 do begin
      Temp := TLHandle(FEvents[i].uData);
      
      // arti-studio: this is a change that failed, and nothing to read or to write. Data has
      // the error. The filter is the one of the change.
      if (FEvents[i].Flags and EV_ERROR) > 0 then begin
        if  (not Temp.FDispose)
        and Assigned(Temp.FOnError) and not Temp.IgnoreError then
          Temp.FOnError(Temp, 'Handle error' + LStrError(FEvents[i].Data));
      end else begin
        if  (not Temp.FDispose)
        and (FEvents[i].Filter = EVFILT_WRITE) then
          if Assigned(Temp.FOnWrite) and not Temp.IgnoreWrite then
            Temp.FOnWrite(Temp);

        if  (not Temp.FDispose)
        and (FEvents[i].Filter = EVFILT_READ) then
          if Assigned(Temp.FOnRead) and not Temp.IgnoreRead then
            Temp.FOnRead(Temp);
      end;

      if Temp.FDispose then
        AddForFree(Temp);
    end;
    FInLoop := False;
    if Assigned(FFreeRoot) then
      FreeHandles;
  end;
end;

function BestEventerClass: TLEventerClass;
begin
  {$IFNDEF FORCE_SELECT}
  Result := TLKQueueEventer;
  {$ELSE}
  Result := TLSelectEventer;
  {$ENDIF}
end;

{$endif} // BSD

