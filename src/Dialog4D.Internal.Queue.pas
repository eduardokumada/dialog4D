// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Eduardo Kumada
// https://github.com/eduardokumada/dialog4D

{*
  Unit   : Dialog4D.Internal.Queue
  Purpose: Internal utility - exposes QueueOnMainThread, a single thread-safe
           procedure that dispatches an anonymous procedure to the main thread
           via TThread.Queue. Centralises this pattern so it is not duplicated
           across Dialog4D, Dialog4D.Host.FMX and Dialog4D.Await.
           Do not use this unit directly from application code.

  Author        : Eduardo Kumada
  Created       : 2026-03-24
  Last modified : 2026-03-24
  Version       : 1.0

  Change log:
    1.0  2026-03-24  Initial release.
                     QueueOnMainThread(AProc: TProc) - dispatches AProc to the
                       main thread via TThread.Queue(nil, AProc). Safe to call
                       from any thread including the main thread itself.
*}

unit Dialog4D.Internal.Queue;
interface
type
  /// <summary>
  ///   Anonymous procedure reference used to queue work onto the main thread.
  /// </summary>
  TDialog4DProc = reference to procedure;
/// <summary>
///   Queues the execution of an anonymous procedure onto the main thread
///   using TThread.Queue. The call is fire-and-forget: the wrapper object
///   frees itself after execution.
/// </summary>
/// <remarks>
///   - Safe to call from any thread, including the main thread itself.
///   - If AProc is nil the call is silently ignored.
///   - The wrapper object is always freed, even if AProc raises an exception
///     (the exception is re-raised after the wrapper is freed).
/// </remarks>
procedure QueueOnMainThread(const AProc: TDialog4DProc);
implementation
uses
  System.Classes;
type
  /// <summary>
  ///   Self-freeing wrapper that carries an anonymous procedure to the main
  ///   thread via TThread.Queue.
  /// </summary>
  TDialog4DQueuedCall = class
  private
    FProc: TDialog4DProc;
  public
    constructor Create(const AProc: TDialog4DProc);
    /// <summary>
    ///   Executes the stored procedure and frees this object.
    ///   This method is used directly as a TThreadProcedure by TThread.Queue.
    /// </summary>
    procedure Execute;
  end;
constructor TDialog4DQueuedCall.Create(const AProc: TDialog4DProc);
begin
  inherited Create;
  FProc := AProc;
end;
procedure TDialog4DQueuedCall.Execute;
var
  LProc: TDialog4DProc;
begin
  // Clear the field first so the reference is released even if the
  // procedure itself raises an exception.
  LProc  := FProc;
  FProc  := nil;
  try
    if Assigned(LProc) then
      LProc;
  finally
    Free;
  end;
end;
procedure QueueOnMainThread(const AProc: TDialog4DProc);
var
  LCall: TDialog4DQueuedCall;
begin
  if not Assigned(AProc) then
    Exit;
  LCall := TDialog4DQueuedCall.Create(AProc);
  TThread.Queue(nil, LCall.Execute);
end;

end.
