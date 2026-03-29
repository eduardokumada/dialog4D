// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Eduardo Kumada
// https://github.com/eduardokumada/dialog4D

{*
  Dialog4D — Asynchronous dialog framework for Delphi FMX

  This is the main entry point. Import this unit (and optionally Dialog4D.Await
  for worker-thread support) to use the framework. All other units are internal
  implementation details.

  Quick start:
    TDialog4D.MessageDialogAsync(
      'Continue?', TMsgDlgType.mtConfirmation,
      [TMsgDlgBtn.mbYes, TMsgDlgBtn.mbNo], TMsgDlgBtn.mbNo,
      procedure(const R: TModalResult)
      begin
        if R = mrYes then DoSomething;
      end);

  See Dialog4D.Types for the full type reference and framework overview.

--------------------------------------------------------------------------------

  Unit   : Dialog4D
  Purpose: Public API - global configuration (theme, text provider, telemetry),
           per-form FIFO registry, and all MessageDialogAsync /
           CloseDialog entry points.

  Author        : Eduardo Kumada
  Created       : 2026-03-24
  Last modified : 2026-03-24
  Version       : 1.0.0

  Change log:
    1.0.0  2026-03-24  Initial release.
                       TDialog4D.ConfigureTheme - global theme applied to all
                         subsequent dialogs; captured as a snapshot at call time
                         so queued dialogs are not affected by later changes.
                       TDialog4D.ConfigureTextProvider - registers an
                         IDialog4DTextProvider for button captions and titles.
                       TDialog4D.ConfigureTelemetry - registers a
                         TDialog4DTelemetryProc sink for lifecycle events.
                       TDialog4D.MessageDialogAsync - two overloads: standard
                         (TMsgDlgButtons + default TMsgDlgBtn) and custom
                         (TArray<TDialog4DCustomButton>).
                       TDialog4D.CloseDialog - programmatic thread-safe close;
                         delivers crProgrammatic to the telemetry sink.
                       Internal FIFO registry - per-form queue serializes
                         concurrent requests; safe across form destruction.
*}

unit Dialog4D;

interface

uses
  System.SysUtils,
  System.UITypes,
  FMX.Forms,
  Dialog4D.Types;

type
  TDialog4D = class
  private
    class var FTheme:        TDialog4DTheme;
    class var FTextProvider: IDialog4DTextProvider;
    class var FTelemetry:    TDialog4DTelemetryProc;

    class function ResolveParentForm(const AParent: TCommonCustomForm): TCommonCustomForm; static;
    class function DefaultTitle(const AProvider: IDialog4DTextProvider;
                                const ADlgType: TMsgDlgType;
                                const AExplicitTitle: string): string; static;
    class function BtnToModalResult(const ABtn: TMsgDlgBtn): TModalResult; static;
    class function IsDestructiveBtn(const ABtn: TMsgDlgBtn): Boolean; static;
    class procedure SafeEmitTelemetry(const AData: TDialog4DTelemetry); static;
    class function TickMs: UInt64; static;

  public
    class constructor Create;

    class procedure ConfigureTheme(const ATheme: TDialog4DTheme); static;
    class procedure ConfigureTextProvider(const AProvider: IDialog4DTextProvider); static;
    class procedure ConfigureTelemetry(const AProc: TDialog4DTelemetryProc); static;

    /// <summary>
    ///   Shows a dialog asynchronously using standard TMsgDlgBtn buttons.
    ///   Button captions are resolved via the active IDialog4DTextProvider.
    /// </summary>
    class procedure MessageDialogAsync(
      const AMessage:       string;
      const ADialogType:    TMsgDlgType;
      const AButtons:       TMsgDlgButtons;
      const ADefaultButton: TMsgDlgBtn;
      const AOnResult:      TDialog4DResultProc;
      const ATitle:         string = '';
      const AParent:        TCommonCustomForm = nil;
      const ACancelable:    Boolean = True
    ); overload; static;

    /// <summary>
    ///   Shows a dialog asynchronously using fully custom buttons.
    ///   Button captions, modal results, and visual roles are specified
    ///   directly in each TDialog4DCustomButton — no TMsgDlgBtn or
    ///   IDialog4DTextProvider is involved.
    /// </summary>
    /// <remarks>
    ///   The default button (Enter key on desktop) is the first button in
    ///   AButtons that has IsDefault=True. If none has IsDefault=True, the
    ///   first button is promoted automatically.
    ///
    ///   Cancel detection (backdrop tap, Esc key) uses ModalResult = mrCancel,
    ///   or mrClose when TreatCloseAsCancel is True in the theme.
    ///
    ///   Example:
    ///     TDialog4D.MessageDialogAsync(
    ///       'Delete "Project Alpha"? This cannot be undone.',
    ///       TMsgDlgType.mtWarning,
    ///       [
    ///         TDialog4DCustomButton.Destructive('Delete Project', mrYes),
    ///         TDialog4DCustomButton.Cancel('Keep It')
    ///       ],
    ///       procedure(const R: TModalResult)
    ///       begin
    ///         if R = mrYes then DeleteProject;
    ///       end,
    ///       'Confirm Deletion'
    ///     );
    /// </remarks>
    class procedure MessageDialogAsync(
      const AMessage:    string;
      const ADialogType: TMsgDlgType;
      const AButtons:    TArray<TDialog4DCustomButton>;
      const AOnResult:   TDialog4DResultProc;
      const ATitle:      string = '';
      const AParent:     TCommonCustomForm = nil;
      const ACancelable: Boolean = True
    ); overload; static;

    /// <summary>
    ///   Programmatically closes the currently visible dialog for the given
    ///   form. Thread-safe. Silently ignored if no dialog is active.
    /// </summary>
    class procedure CloseDialog(
      const AForm:   TCommonCustomForm = nil;
      const AResult: TModalResult = mrCancel
    ); static;
  end;

implementation

uses
  System.Generics.Collections,
  System.Classes,
  System.SyncObjs,
  FMX.Types,
  Dialog4D.Host.FMX,
  Dialog4D.Internal.Queue,
  Dialog4D.TextProvider.Default;

type
  {======================}
  {== Request snapshot ==}
  {======================}
  TDialog4DRequest = class
  public
    ParentForm:  TCommonCustomForm;
    MessageText: string;
    DialogType:  TMsgDlgType;

    { Standard button path (TMsgDlgButtons) }
    Buttons:       TMsgDlgButtons;
    DefaultButton: TMsgDlgBtn;

    { Custom button path (TArray<TDialog4DCustomButton>) }
    HasCustomButtons: Boolean;
    CustomButtons:    TArray<TDialog4DCustomButton>;

    OnResult:     TDialog4DResultProc;
    Title:        string;
    Cancelable:   Boolean;
    Theme:        TDialog4DTheme;
    TextProvider: IDialog4DTextProvider;

    /// <summary>Constructor for the standard TMsgDlgButtons path.</summary>
    constructor Create(
      const AParent:        TCommonCustomForm;
      const AMessage:       string;
      const ADialogType:    TMsgDlgType;
      const AButtons:       TMsgDlgButtons;
      const ADefaultButton: TMsgDlgBtn;
      const AOnResult:      TDialog4DResultProc;
      const ATitle:         string;
      const ACancelable:    Boolean;
      const ATheme:         TDialog4DTheme;
      const AProvider:      IDialog4DTextProvider
    );

    /// <summary>Constructor for the TDialog4DCustomButton path.</summary>
    constructor CreateCustom(
      const AParent:     TCommonCustomForm;
      const AMessage:    string;
      const ADialogType: TMsgDlgType;
      const AButtons:    TArray<TDialog4DCustomButton>;
      const AOnResult:   TDialog4DResultProc;
      const ATitle:      string;
      const ACancelable: Boolean;
      const ATheme:      TDialog4DTheme;
      const AProvider:   IDialog4DTextProvider
    );
  end;

constructor TDialog4DRequest.Create(
  const AParent:        TCommonCustomForm;
  const AMessage:       string;
  const ADialogType:    TMsgDlgType;
  const AButtons:       TMsgDlgButtons;
  const ADefaultButton: TMsgDlgBtn;
  const AOnResult:      TDialog4DResultProc;
  const ATitle:         string;
  const ACancelable:    Boolean;
  const ATheme:         TDialog4DTheme;
  const AProvider:      IDialog4DTextProvider);
begin
  inherited Create;
  ParentForm       := AParent;
  MessageText      := AMessage;
  DialogType       := ADialogType;
  Buttons          := AButtons;
  DefaultButton    := ADefaultButton;
  HasCustomButtons := False;
  SetLength(CustomButtons, 0);
  OnResult         := AOnResult;
  Title            := ATitle;
  Cancelable       := ACancelable;
  Theme            := ATheme;
  TextProvider     := AProvider;
end;

constructor TDialog4DRequest.CreateCustom(
  const AParent:     TCommonCustomForm;
  const AMessage:    string;
  const ADialogType: TMsgDlgType;
  const AButtons:    TArray<TDialog4DCustomButton>;
  const AOnResult:   TDialog4DResultProc;
  const ATitle:      string;
  const ACancelable: Boolean;
  const ATheme:      TDialog4DTheme;
  const AProvider:   IDialog4DTextProvider);
begin
  inherited Create;
  ParentForm       := AParent;
  MessageText      := AMessage;
  DialogType       := ADialogType;
  Buttons          := [];
  DefaultButton    := TMsgDlgBtn.mbOK;
  HasCustomButtons := True;
  CustomButtons    := AButtons;
  OnResult         := AOnResult;
  Title            := ATitle;
  Cancelable       := ACancelable;
  Theme            := ATheme;
  TextProvider     := AProvider;
end;

type
  TDialog4DFormState = class;

  TDialog4DFormHook = class(TComponent)
  private
    FForm: TCommonCustomForm;
  public
    constructor Create(AOwner: TComponent; AForm: TCommonCustomForm); reintroduce;
    destructor Destroy; override;
  end;

  TDialog4DFormState = class
  public
    Active:        Boolean;
    Queue:         TQueue<TDialog4DRequest>;
    Hook:          TDialog4DFormHook;
    ActiveRequest: TDialog4DRequest;
    ActiveHost:    TDialog4DHostFMX;

    constructor Create;
    destructor Destroy; override;
  end;

constructor TDialog4DFormState.Create;
begin
  inherited Create;
  Active        := False;
  Queue         := TQueue<TDialog4DRequest>.Create;
  Hook          := nil;
  ActiveRequest := nil;
  ActiveHost    := nil;
end;

destructor TDialog4DFormState.Destroy;
var
  LRequest: TDialog4DRequest;
begin
  if Assigned(Queue) then
    while Queue.Count > 0 do
    begin
      LRequest := Queue.Dequeue;
      LRequest.Free;
    end;
  FreeAndNil(ActiveRequest);
  ActiveHost := nil;
  Queue.Free;
  inherited;
end;

constructor TDialog4DFormHook.Create(AOwner: TComponent; AForm: TCommonCustomForm);
begin
  inherited Create(AOwner);
  FForm := AForm;
end;

type
  TDialog4DRegistry = class
  private
    FCrit: TCriticalSection;
    FMap:  TDictionary<TCommonCustomForm, TDialog4DFormState>;

    function GetOrCreateStateLocked(const AForm: TCommonCustomForm): TDialog4DFormState;
    procedure ShowRequestOnUI(const AReq: TDialog4DRequest);

  public
    constructor Create;
    destructor Destroy; override;

    procedure EnqueueOrShow(const AReq: TDialog4DRequest);
    procedure OnFormDestroyed(const AForm: TCommonCustomForm);
    procedure OnDialogFinished(const AForm: TCommonCustomForm);
    procedure CloseActiveDialog(const AForm: TCommonCustomForm; const AResult: TModalResult);
  end;

var
  GRegistry: TDialog4DRegistry = nil;

destructor TDialog4DFormHook.Destroy;
var
  LForm: TCommonCustomForm;
begin
  LForm := FForm;
  FForm := nil;
  if Assigned(LForm) and Assigned(GRegistry) then
    QueueOnMainThread(
      procedure
      begin
        if Assigned(GRegistry) then
          GRegistry.OnFormDestroyed(LForm);
      end);
  inherited;
end;

constructor TDialog4DRegistry.Create;
begin
  inherited Create;
  FCrit := TCriticalSection.Create;
  FMap  := TDictionary<TCommonCustomForm, TDialog4DFormState>.Create;
end;

destructor TDialog4DRegistry.Destroy;
var
  Pair: TPair<TCommonCustomForm, TDialog4DFormState>;
begin
  for Pair in FMap do
    Pair.Value.Free;
  FMap.Free;
  FCrit.Free;
  inherited;
end;

function TDialog4DRegistry.GetOrCreateStateLocked(const AForm: TCommonCustomForm): TDialog4DFormState;
begin
  if not FMap.TryGetValue(AForm, Result) then
  begin
    Result      := TDialog4DFormState.Create;
    Result.Hook := TDialog4DFormHook.Create(AForm, AForm);
    FMap.Add(AForm, Result);
  end;
end;

procedure TDialog4DRegistry.OnFormDestroyed(const AForm: TCommonCustomForm);
var
  LState: TDialog4DFormState;
begin
  if not Assigned(AForm) then Exit;
  FCrit.Acquire;
  try
    if FMap.TryGetValue(AForm, LState) then
    begin
      FMap.Remove(AForm);
      LState.Free;
    end;
  finally
    FCrit.Release;
  end;
end;

procedure TDialog4DRegistry.CloseActiveDialog(const AForm: TCommonCustomForm;
  const AResult: TModalResult);
var
  LState: TDialog4DFormState;
  LHost:  TDialog4DHostFMX;
begin
  if not Assigned(AForm) then Exit;
  LHost := nil;
  FCrit.Acquire;
  try
    if FMap.TryGetValue(AForm, LState) then
      LHost := LState.ActiveHost;
  finally
    FCrit.Release;
  end;
  if Assigned(LHost) then
    LHost.CloseProgram(AResult);
end;

procedure TDialog4DRegistry.ShowRequestOnUI(const AReq: TDialog4DRequest);
var
  LHost:          TDialog4DHostFMX;
  LButtonList:    TList<TDialog4DButtonConfiguration>;
  LMsgDlgBtn:     TMsgDlgBtn;
  LSpec:          TDialog4DButtonConfiguration;
  LTitleResolved: string;
  LProvider:      IDialog4DTextProvider;
  LTheme:         TDialog4DTheme;
  LForm:          TCommonCustomForm;
  LRequest:       TDialog4DRequest;
  LState:         TDialog4DFormState;
  I:              Integer;
begin
  if not Assigned(AReq) then Exit;

  LRequest := AReq;
  LForm    := LRequest.ParentForm;

  if (not Assigned(LForm)) or (csDestroying in LForm.ComponentState) then
  begin
    LRequest.Free;
    Exit;
  end;

  LProvider := LRequest.TextProvider;
  if not Assigned(LProvider) then
    LProvider := TDialog4DDefaultTextProvider.Create;

  LTheme := LRequest.Theme;

  LButtonList := TList<TDialog4DButtonConfiguration>.Create;
  try
    if LRequest.HasCustomButtons then
    begin
      // Custom button path
      // Build TDialog4DButtonConfiguration directly from TDialog4DCustomButton.
      // - Caption  : provided verbatim by the caller
      // - Btn      : mbOK placeholder (no standard kind for custom buttons;
      //              telemetry consumers should use ButtonCaption instead)
      // - IsDefault/IsDestructive: forwarded as-is
      for I := 0 to High(LRequest.CustomButtons) do
      begin
        LSpec.Btn           := TMsgDlgBtn.mbOK; // placeholder
        LSpec.ModalResult   := LRequest.CustomButtons[I].ModalResult;
        LSpec.IsDefault     := LRequest.CustomButtons[I].IsDefault;
        LSpec.IsDestructive := LRequest.CustomButtons[I].IsDestructive;
        LSpec.Caption       := LRequest.CustomButtons[I].Caption;
        LButtonList.Add(LSpec);
      end;
    end
    else
    begin
      // Standard button path (TMsgDlgButtons + IDialog4DTextProvider)
      for LMsgDlgBtn in LRequest.Buttons do
      begin
        LSpec.Btn           := LMsgDlgBtn;
        LSpec.ModalResult   := TDialog4D.BtnToModalResult(LMsgDlgBtn);
        LSpec.IsDefault     := (LMsgDlgBtn = LRequest.DefaultButton);
        LSpec.IsDestructive := TDialog4D.IsDestructiveBtn(LMsgDlgBtn);
        LSpec.Caption       := LProvider.ButtonText(LMsgDlgBtn);
        LButtonList.Add(LSpec);
      end;
    end;

    LTitleResolved := TDialog4D.DefaultTitle(LProvider, LRequest.DialogType, LRequest.Title);

    LHost := TDialog4DHostFMX.Create(LTheme);
    try
      LHost.Telemetry := TDialog4D.FTelemetry;

      FCrit.Acquire;
      try
        if FMap.TryGetValue(LForm, LState) then
        begin
          LState.ActiveRequest := LRequest;
          LState.ActiveHost    := LHost;
        end;
      finally
        FCrit.Release;
      end;

      LHost.ShowDialog(
        LForm,
        LTitleResolved,
        LRequest.MessageText,
        LButtonList.ToArray,
        LRequest.Cancelable,
        procedure(const AResult: TModalResult)
        begin
          QueueOnMainThread(
            procedure
            begin
              try
                if Assigned(LForm) and not (csDestroying in LForm.ComponentState) then
                  if Assigned(LRequest.OnResult) then
                    LRequest.OnResult(AResult);
              finally
                FCrit.Acquire;
                try
                  if FMap.TryGetValue(LForm, LState) then
                  begin
                    if LState.ActiveRequest = LRequest then LState.ActiveRequest := nil;
                    if LState.ActiveHost    = LHost    then LState.ActiveHost    := nil;
                  end;
                finally
                  FCrit.Release;
                end;
                LHost.Free;
                LRequest.Free;
                if Assigned(GRegistry) and Assigned(LForm) and
                   not (csDestroying in LForm.ComponentState) then
                  GRegistry.OnDialogFinished(LForm);
              end;
            end);
        end,
        LRequest.DialogType
      );
    except
      FCrit.Acquire;
      try
        if FMap.TryGetValue(LForm, LState) then
        begin
          if LState.ActiveRequest = LRequest then LState.ActiveRequest := nil;
          if LState.ActiveHost    = LHost    then LState.ActiveHost    := nil;
          LState.Active := False;
        end;
      finally
        FCrit.Release;
      end;
      LHost.Free;
      LRequest.Free;
      raise;
    end;

  finally
    LButtonList.Free;
  end;
end;

procedure TDialog4DRegistry.EnqueueOrShow(const AReq: TDialog4DRequest);
var
  LState:    TDialog4DFormState;
  LShowNow:  Boolean;
begin
  if not Assigned(AReq) then Exit;
  if not Assigned(AReq.ParentForm) then
    raise Exception.Create('Dialog4D: parent form is required.');

  LShowNow := False;
  FCrit.Acquire;
  try
    LState := GetOrCreateStateLocked(AReq.ParentForm);
    if LState.Active then
    begin
      LState.Queue.Enqueue(AReq);
      Exit;
    end;
    LState.Active := True;
    LShowNow      := True;
  finally
    FCrit.Release;
  end;

  if LShowNow then
    ShowRequestOnUI(AReq);
end;

procedure TDialog4DRegistry.OnDialogFinished(const AForm: TCommonCustomForm);
var
  LState:       TDialog4DFormState;
  LNextRequest: TDialog4DRequest;
begin
  if not Assigned(AForm) then Exit;
  LNextRequest := nil;

  FCrit.Acquire;
  try
    if not FMap.TryGetValue(AForm, LState) then Exit;
    LState.Active := False;
    if LState.Queue.Count > 0 then
    begin
      LNextRequest  := LState.Queue.Dequeue;
      LState.Active := True;
    end;
  finally
    FCrit.Release;
  end;

  if Assigned(LNextRequest) then
    ShowRequestOnUI(LNextRequest);
end;

{ TDialog4D }

class function TDialog4D.TickMs: UInt64;
begin
  Result := TThread.GetTickCount64;
end;

class procedure TDialog4D.SafeEmitTelemetry(const AData: TDialog4DTelemetry);
var
  LProc: TDialog4DTelemetryProc;
begin
  LProc := FTelemetry;
  if not Assigned(LProc) then Exit;
  try
    LProc(AData);
  except
    // Telemetry must never affect dialog flow.
  end;
end;

class constructor TDialog4D.Create;
begin
  FTheme        := TDialog4DTheme.Default;
  FTextProvider := TDialog4DDefaultTextProvider.Create;
  FTelemetry    := nil;
  if not Assigned(GRegistry) then
    GRegistry := TDialog4DRegistry.Create;
end;

class procedure TDialog4D.ConfigureTheme(const ATheme: TDialog4DTheme);
begin
  FTheme := ATheme;
end;

class procedure TDialog4D.ConfigureTextProvider(const AProvider: IDialog4DTextProvider);
begin
  if not Assigned(AProvider) then
    raise Exception.Create('Dialog4D: TextProvider cannot be nil.');
  FTextProvider := AProvider;
end;

class procedure TDialog4D.ConfigureTelemetry(const AProc: TDialog4DTelemetryProc);
begin
  FTelemetry := AProc;
end;

class function TDialog4D.ResolveParentForm(const AParent: TCommonCustomForm): TCommonCustomForm;
begin
  if Assigned(AParent) then Exit(AParent);
  if Assigned(Screen.ActiveForm) then Exit(Screen.ActiveForm);
  Result := Application.MainForm;
end;

class function TDialog4D.DefaultTitle(const AProvider: IDialog4DTextProvider;
  const ADlgType: TMsgDlgType; const AExplicitTitle: string): string;
begin
  if AExplicitTitle.Trim <> '' then
    Exit(AExplicitTitle);
  if Assigned(AProvider) then
    Result := AProvider.TitleForType(ADlgType)
  else
    Result := '';
end;

class function TDialog4D.BtnToModalResult(const ABtn: TMsgDlgBtn): TModalResult;
begin
  case ABtn of
    TMsgDlgBtn.mbOK:       Result := mrOk;
    TMsgDlgBtn.mbCancel:   Result := mrCancel;
    TMsgDlgBtn.mbYes:      Result := mrYes;
    TMsgDlgBtn.mbNo:       Result := mrNo;
    TMsgDlgBtn.mbAbort:    Result := mrAbort;
    TMsgDlgBtn.mbRetry:    Result := mrRetry;
    TMsgDlgBtn.mbIgnore:   Result := mrIgnore;
    TMsgDlgBtn.mbAll:      Result := mrAll;
    TMsgDlgBtn.mbNoToAll:  Result := mrNoToAll;
    TMsgDlgBtn.mbYesToAll: Result := mrYesToAll;
    TMsgDlgBtn.mbHelp:     Result := mrHelp;
    TMsgDlgBtn.mbClose:    Result := mrClose;
  else
    Result := mrNone;
  end;
end;

class function TDialog4D.IsDestructiveBtn(const ABtn: TMsgDlgBtn): Boolean;
begin
  Result := (ABtn = TMsgDlgBtn.mbAbort);
end;

function CountMsgDlgButtons(const AButtons: TMsgDlgButtons): Integer;
var
  LBtn: TMsgDlgBtn;
begin
  Result := 0;
  for LBtn := Low(TMsgDlgBtn) to High(TMsgDlgBtn) do
    if LBtn in AButtons then
      Inc(Result);
end;

{ Standard button overload }

class procedure TDialog4D.MessageDialogAsync(
  const AMessage:       string;
  const ADialogType:    TMsgDlgType;
  const AButtons:       TMsgDlgButtons;
  const ADefaultButton: TMsgDlgBtn;
  const AOnResult:      TDialog4DResultProc;
  const ATitle:         string;
  const AParent:        TCommonCustomForm;
  const ACancelable:    Boolean);
var
  LParentForm: TCommonCustomForm;
  LRequest:    TDialog4DRequest;
  LProvider:   IDialog4DTextProvider;
begin
  LParentForm := ResolveParentForm(AParent);
  if not Assigned(LParentForm) then
    raise Exception.Create('Dialog4D: no parent form available.');
  if AButtons = [] then
    raise Exception.Create('Dialog4D: at least one button is required.');

  LProvider := FTextProvider;
  if not Assigned(LProvider) then
    LProvider := TDialog4DDefaultTextProvider.Create;

  LRequest := TDialog4DRequest.Create(
    LParentForm, AMessage, ADialogType, AButtons, ADefaultButton,
    AOnResult, ATitle, ACancelable, FTheme, LProvider);

  QueueOnMainThread(
    procedure
    var
      D: TDialog4DTelemetry;
    begin
      D.Kind            := tkShowRequested;
      D.DialogType      := ADialogType;
      D.Title           := ATitle;
      D.MessageLen      := Length(AMessage);
      D.ButtonsCount    := CountMsgDlgButtons(AButtons);
      D.HasCancelButton := (TMsgDlgBtn.mbCancel in AButtons);
      D.DefaultResult   := BtnToModalResult(ADefaultButton);
      D.Result          := mrNone;
      D.CloseReason     := crNone;
      D.Tick            := TickMs;
      D.ElapsedMs       := 0;
      SafeEmitTelemetry(D);

      if Assigned(GRegistry) then
        GRegistry.EnqueueOrShow(LRequest)
      else
        LRequest.Free;
    end);
end;

{ Custom button overload }

class procedure TDialog4D.MessageDialogAsync(
  const AMessage:    string;
  const ADialogType: TMsgDlgType;
  const AButtons:    TArray<TDialog4DCustomButton>;
  const AOnResult:   TDialog4DResultProc;
  const ATitle:      string;
  const AParent:     TCommonCustomForm;
  const ACancelable: Boolean);
var
  LParentForm: TCommonCustomForm;
  LRequest:    TDialog4DRequest;
  LProvider:   IDialog4DTextProvider;
begin
  LParentForm := ResolveParentForm(AParent);
  if not Assigned(LParentForm) then
    raise Exception.Create('Dialog4D: no parent form available.');
  if Length(AButtons) = 0 then
    raise Exception.Create('Dialog4D: at least one button is required.');

  LProvider := FTextProvider;
  if not Assigned(LProvider) then
    LProvider := TDialog4DDefaultTextProvider.Create;

  LRequest := TDialog4DRequest.CreateCustom(
    LParentForm, AMessage, ADialogType, AButtons,
    AOnResult, ATitle, ACancelable, FTheme, LProvider);

  QueueOnMainThread(
    procedure
    var
      D: TDialog4DTelemetry;
      I: Integer;
      LHasCancel: Boolean;
      LDefaultResult: TModalResult;
    begin
      // Compute telemetry fields from the custom button array.
      LHasCancel    := False;
      LDefaultResult := mrNone;
      for I := 0 to High(AButtons) do
      begin
        if AButtons[I].ModalResult = mrCancel then
          LHasCancel := True;
        if AButtons[I].IsDefault and (LDefaultResult = mrNone) then
          LDefaultResult := AButtons[I].ModalResult;
      end;
      // If no explicit default, first button is the fallback.
      if (LDefaultResult = mrNone) and (Length(AButtons) > 0) then
        LDefaultResult := AButtons[0].ModalResult;

      D.Kind            := tkShowRequested;
      D.DialogType      := ADialogType;
      D.Title           := ATitle;
      D.MessageLen      := Length(AMessage);
      D.ButtonsCount    := Length(AButtons);
      D.HasCancelButton := LHasCancel;
      D.DefaultResult   := LDefaultResult;
      D.Result          := mrNone;
      D.CloseReason     := crNone;
      D.Tick            := TickMs;
      D.ElapsedMs       := 0;
      SafeEmitTelemetry(D);

      if Assigned(GRegistry) then
        GRegistry.EnqueueOrShow(LRequest)
      else
        LRequest.Free;
    end);
end;

class procedure TDialog4D.CloseDialog(const AForm: TCommonCustomForm;
  const AResult: TModalResult);
var
  LForm: TCommonCustomForm;
begin
  LForm := ResolveParentForm(AForm);
  if not Assigned(LForm) then Exit;
  QueueOnMainThread(
    procedure
    begin
      if Assigned(GRegistry) then
        GRegistry.CloseActiveDialog(LForm, AResult);
    end);
end;

initialization

finalization
  FreeAndNil(GRegistry);

end.
