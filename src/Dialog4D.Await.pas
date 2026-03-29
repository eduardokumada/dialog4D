// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Eduardo Kumada
// https://github.com/eduardokumada/dialog4D

{*
  Unit   : Dialog4D.Await
  Purpose: Worker-thread await helper. Allows a background thread to block
           on a Dialog4D dialog without touching the main thread. Smart
           overloads work in any thread context; explicit OnWorker variants
           are worker-thread only and raise EDialog4DAwait if called from
           the main thread.

  Part of the Dialog4D framework - see Dialog4D.Types for the overview.

  Author        : Eduardo Kumada
  Created       : 2026-03-24
  Last modified : 2026-03-24
  Version       : 1.0.0

  Change log:
    1.0.0  2026-03-24  Initial release.
                       TDialog4DAwaitStatus (dasCompleted / dasTimedOut).
                       EDialog4DAwait - exception raised when OnWorker variants
                         are called from the main thread.
                       MessageDialog - smart overload (any thread): delegates to
                         MessageDialogAsync on main thread; calls OnWorker variant
                         on worker thread; ACallbackOnMain re-dispatches the
                         callback to main thread when True.
                       MessageDialogOnWorker - blocking worker-thread variant;
                         standard (TMsgDlgButtons) and custom button overloads;
                         configurable timeout via ATimeoutMs (default 5 min).
                       IDialog4DAwaitState / TDialog4DAwaitState - internal
                         interface+class pair carrying TEvent, result, error and
                         completed flag across thread boundaries.
                       WaitOnState - shared helper consolidating event wait,
                         timeout detection and error propagation.
*}

unit Dialog4D.Await;

interface

uses
  System.Classes,
  System.SyncObjs,
  System.SysUtils,
  System.UITypes,
  FMX.Forms,
  Dialog4D.Types;

type
  TDialog4DAwaitStatus = (
    dasCompleted,
    dasTimedOut
  );

  EDialog4DAwait = class(Exception);

  /// <summary>
  ///   Advanced helper API that allows a background thread to wait for the
  ///   result of a Dialog4D dialog without blocking the UI thread.
  /// </summary>
  TDialog4DAwait = class
  public

    {================================================}
    {== Standard button overloads (TMsgDlgButtons) ==}
    {================================================}

    /// <summary>
    ///   Smart method — works in any thread context.
    ///   Main thread: async, non-blocking. Worker thread: blocks until result.
    ///   ACallbackOnMain: when True and called from a worker thread, the
    ///   callback is re-dispatched to the main thread automatically.
    /// </summary>
    class procedure MessageDialog(
      const AMessage:        string;
      const ADialogType:     TMsgDlgType;
      const AButtons:        TMsgDlgButtons;
      const ADefaultButton:  TMsgDlgBtn;
      const AOnResult:       TDialog4DResultProc;
      const ATitle:          string = '';
      const AParent:         TCommonCustomForm = nil;
      const ACancelable:     Boolean = True;
      const ACallbackOnMain: Boolean = False;
      const ATimeoutMs:      Cardinal = 300000
    ); overload; static;

    /// <summary>
    ///   Low-level worker-thread only. Blocks the calling thread.
    ///   Must NOT be called from the main thread (raises EDialog4DAwait).
    /// </summary>
    class function MessageDialogOnWorker(
      const AMessage:        string;
      const ADialogType:     TMsgDlgType;
      const AButtons:        TMsgDlgButtons;
      const ADefaultButton:  TMsgDlgBtn;
      out AStatus:           TDialog4DAwaitStatus;
      const ATitle:          string = '';
      const AParent:         TCommonCustomForm = nil;
      const ACancelable:     Boolean = True;
      const ATimeoutMs:      Cardinal = 300000
    ): TModalResult; overload; static;

    {=============================================================}
    {== Custom button overloads (TArray<TDialog4DCustomButton>) ==}
    {--===========================================================}

    /// <summary>
    ///   Smart method — works in any thread context — using custom buttons.
    ///   Main thread: async, non-blocking. Worker thread: blocks until result.
    ///   ACallbackOnMain: when True and called from a worker thread, the
    ///   callback is re-dispatched to the main thread automatically.
    /// </summary>
    /// <remarks>
    ///   Example from a worker thread:
    ///     TDialog4DAwait.MessageDialog(
    ///       'File already exists. What should we do?',
    ///       TMsgDlgType.mtWarning,
    ///       [
    ///         TDialog4DCustomButton.Default('Replace',   mrYes),
    ///         TDialog4DCustomButton.Make('Keep Both',    mrNo),
    ///         TDialog4DCustomButton.Cancel('Cancel')
    ///       ],
    ///       procedure(const R: TModalResult)
    ///       begin
    ///         case R of
    ///           mrYes: ReplaceFile;
    ///           mrNo:  KeepBoth;
    ///         end;
    ///       end
    ///     );
    /// </remarks>
    class procedure MessageDialog(
      const AMessage:        string;
      const ADialogType:     TMsgDlgType;
      const AButtons:        TArray<TDialog4DCustomButton>;
      const AOnResult:       TDialog4DResultProc;
      const ATitle:          string = '';
      const AParent:         TCommonCustomForm = nil;
      const ACancelable:     Boolean = True;
      const ACallbackOnMain: Boolean = False;
      const ATimeoutMs:      Cardinal = 300000
    ); overload; static;

    /// <summary>
    ///   Low-level worker-thread only — using custom buttons.
    ///   Blocks the calling thread until the user responds or timeout expires.
    ///   Must NOT be called from the main thread (raises EDialog4DAwait).
    /// </summary>
    class function MessageDialogOnWorker(
      const AMessage:    string;
      const ADialogType: TMsgDlgType;
      const AButtons:    TArray<TDialog4DCustomButton>;
      out   AStatus:     TDialog4DAwaitStatus;
      const ATitle:      string = '';
      const AParent:     TCommonCustomForm = nil;
      const ACancelable: Boolean = True;
      const ATimeoutMs:  Cardinal = 300000
    ): TModalResult; overload; static;

  end;

implementation

uses
  Dialog4D,
  Dialog4D.Internal.Queue;

type
  IDialog4DAwaitState = interface
    ['{D18D4D1C-13C9-4F9F-9844-2A4A5B6D8F41}']
    function  GetEvent: TEvent;
    function  GetResultValue: TModalResult;
    procedure SetResultValue(const Value: TModalResult);
    function  GetShowError: string;
    procedure SetShowError(const Value: string);
    function  GetCompleted: Boolean;
    procedure SetCompleted(const Value: Boolean);

    property Event:       TEvent       read GetEvent;
    property ResultValue: TModalResult read GetResultValue write SetResultValue;
    property ShowError:   string       read GetShowError   write SetShowError;
    property Completed:   Boolean      read GetCompleted   write SetCompleted;
  end;

  TDialog4DAwaitState = class(TInterfacedObject, IDialog4DAwaitState)
  private
    FEvent:       TEvent;
    FResultValue: TModalResult;
    FShowError:   string;
    FCompleted:   Boolean;

    function  GetEvent: TEvent;
    function  GetResultValue: TModalResult;
    procedure SetResultValue(const Value: TModalResult);
    function  GetShowError: string;
    procedure SetShowError(const Value: string);
    function  GetCompleted: Boolean;
    procedure SetCompleted(const Value: Boolean);
  public
    constructor Create;
    destructor  Destroy; override;
  end;

constructor TDialog4DAwaitState.Create;
begin
  inherited Create;
  FEvent       := TEvent.Create(nil, True, False, '');
  FResultValue := mrNone;
  FShowError   := '';
  FCompleted   := False;
end;

destructor TDialog4DAwaitState.Destroy;
begin
  FEvent.Free;
  inherited;
end;

function  TDialog4DAwaitState.GetEvent:       TEvent;       begin Result := FEvent;       end;
function  TDialog4DAwaitState.GetResultValue: TModalResult; begin Result := FResultValue; end;
function  TDialog4DAwaitState.GetShowError:   string;       begin Result := FShowError;   end;
function  TDialog4DAwaitState.GetCompleted:   Boolean;      begin Result := FCompleted;   end;
procedure TDialog4DAwaitState.SetResultValue(const Value: TModalResult); begin FResultValue := Value; end;
procedure TDialog4DAwaitState.SetShowError(const Value: string);         begin FShowError   := Value; end;
procedure TDialog4DAwaitState.SetCompleted(const Value: Boolean);        begin FCompleted   := Value; end;

function IsMainThread: Boolean;
begin
  Result := TThread.CurrentThread.ThreadID = MainThreadID;
end;

{ TDialog4DAwait — standard button overloads }

class procedure TDialog4DAwait.MessageDialog(
  const AMessage:        string;
  const ADialogType:     TMsgDlgType;
  const AButtons:        TMsgDlgButtons;
  const ADefaultButton:  TMsgDlgBtn;
  const AOnResult:       TDialog4DResultProc;
  const ATitle:          string;
  const AParent:         TCommonCustomForm;
  const ACancelable:     Boolean;
  const ACallbackOnMain: Boolean;
  const ATimeoutMs:      Cardinal);
var
  LResult: TModalResult;
  LStatus: TDialog4DAwaitStatus;
begin
  if IsMainThread then
  begin
    TDialog4D.MessageDialogAsync(
      AMessage,
      ADialogType,
      AButtons,
      ADefaultButton,
      AOnResult,
      ATitle,
      AParent,
      ACancelable);
  end
  else
  begin
    LResult := MessageDialogOnWorker(
      AMessage,
      ADialogType,
      AButtons,
      ADefaultButton,
      LStatus,
      ATitle,
      AParent,
      ACancelable,
      ATimeoutMs);

    if Assigned(AOnResult) then
    begin
      if ACallbackOnMain then
        QueueOnMainThread(procedure begin AOnResult(LResult); end)
      else
        AOnResult(LResult);
    end;
  end;
end;

class function TDialog4DAwait.MessageDialogOnWorker(
  const AMessage:       string;
  const ADialogType:    TMsgDlgType;
  const AButtons:       TMsgDlgButtons;
  const ADefaultButton: TMsgDlgBtn;
  out AStatus:          TDialog4DAwaitStatus;
  const ATitle:         string;
  const AParent:        TCommonCustomForm;
  const ACancelable:    Boolean;
  const ATimeoutMs:     Cardinal): TModalResult;
var
  LState:      IDialog4DAwaitState;
  LWaitResult: TWaitResult;
begin
  AStatus := dasTimedOut;

  if IsMainThread then
    raise EDialog4DAwait.Create(
      'Dialog4D.Await: MessageDialogOnWorker cannot be called on the main thread. ' +
      'Use MessageDialog for automatic compatibility.');

  if AButtons = [] then
    raise EDialog4DAwait.Create('Dialog4D.Await: At least one button is required.');

  LState := TDialog4DAwaitState.Create;

  QueueOnMainThread(
    procedure
    var
      LAsyncState: IDialog4DAwaitState;
    begin
      LAsyncState := LState;
      try
        TDialog4D.MessageDialogAsync(
          AMessage,
          ADialogType,
          AButtons,
          ADefaultButton,
          procedure(const AResult: TModalResult)
          begin
            LAsyncState.ResultValue := AResult;
            LAsyncState.Completed   := True;
            LAsyncState.Event.SetEvent;
          end,
          ATitle, AParent, ACancelable);
      except
        on E: Exception do
        begin
          LAsyncState.ShowError := E.Message;
          LAsyncState.Event.SetEvent;
        end;
      end;
    end);

  LWaitResult := LState.Event.WaitFor(ATimeoutMs);
  if LWaitResult <> TWaitResult.wrSignaled then
    Exit(mrNone);
  if LState.ShowError <> '' then
    raise EDialog4DAwait.Create('Dialog4D.Await: Failed to show dialog. ' + LState.ShowError);
  if not LState.Completed then
    Exit(mrNone);

  AStatus := dasCompleted;
  Result  := LState.ResultValue;
end;

{ TDialog4DAwait — custom button overloads }

class procedure TDialog4DAwait.MessageDialog(
  const AMessage:        string;
  const ADialogType:     TMsgDlgType;
  const AButtons:        TArray<TDialog4DCustomButton>;
  const AOnResult:       TDialog4DResultProc;
  const ATitle:          string;
  const AParent:         TCommonCustomForm;
  const ACancelable:     Boolean;
  const ACallbackOnMain: Boolean;
  const ATimeoutMs:      Cardinal);
var
  LResult: TModalResult;
  LStatus: TDialog4DAwaitStatus;
begin
  if IsMainThread then
  begin
    TDialog4D.MessageDialogAsync(
      AMessage,
      ADialogType,
      AButtons,
      AOnResult,
      ATitle,
      AParent,
      ACancelable);
  end
  else
  begin
    LResult := MessageDialogOnWorker(
      AMessage,
      ADialogType,
      AButtons,
      LStatus,
      ATitle,
      AParent,
      ACancelable,
      ATimeoutMs);

    if Assigned(AOnResult) then
    begin
      if ACallbackOnMain then
        QueueOnMainThread(procedure begin AOnResult(LResult); end)
      else
        AOnResult(LResult);
    end;
  end;
end;

class function TDialog4DAwait.MessageDialogOnWorker(
  const AMessage:    string;
  const ADialogType: TMsgDlgType;
  const AButtons:    TArray<TDialog4DCustomButton>;
  out AStatus:       TDialog4DAwaitStatus;
  const ATitle:      string;
  const AParent:     TCommonCustomForm;
  const ACancelable: Boolean;
  const ATimeoutMs:  Cardinal): TModalResult;
var
  LState:      IDialog4DAwaitState;
  LWaitResult: TWaitResult;
begin
  AStatus := dasTimedOut;

  if IsMainThread then
    raise EDialog4DAwait.Create(
      'Dialog4D.Await: MessageDialogOnWorker cannot be called on the main thread. ' +
      'Use MessageDialog for automatic compatibility.');

  if Length(AButtons) = 0 then
    raise EDialog4DAwait.Create('Dialog4D.Await: At least one button is required.');

  LState := TDialog4DAwaitState.Create;

  QueueOnMainThread(
    procedure
    var
      LAsyncState: IDialog4DAwaitState;
    begin
      LAsyncState := LState;
      try
        TDialog4D.MessageDialogAsync(
          AMessage, ADialogType, AButtons,
          procedure(const AResult: TModalResult)
          begin
            LAsyncState.ResultValue := AResult;
            LAsyncState.Completed   := True;
            LAsyncState.Event.SetEvent;
          end,
          ATitle, AParent, ACancelable);
      except
        on E: Exception do
        begin
          LAsyncState.ShowError := E.Message;
          LAsyncState.Event.SetEvent;
        end;
      end;
    end);

  LWaitResult := LState.Event.WaitFor(ATimeoutMs);
  if LWaitResult <> TWaitResult.wrSignaled then
    Exit(mrNone);
  if LState.ShowError <> '' then
    raise EDialog4DAwait.Create('Dialog4D.Await: Failed to show dialog. ' + LState.ShowError);
  if not LState.Completed then
    Exit(mrNone);

  AStatus := dasCompleted;
  Result  := LState.ResultValue;
end;

end.
