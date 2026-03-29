// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Eduardo Kumada
// https://github.com/eduardokumada/dialog4D

{*
  Unit   : Dialog4D.Host.FMX
  Purpose: FMX visual host. Creates, displays, updates and tears down one
           dialog instance inside a parent form. Manages the full visual tree
           (overlay, card, icon, title, message, button bar), layout
           recalculation, open/close animations, keyboard and back-button
           handling, and structured telemetry emission.
           This unit is internal - callers should use Dialog4D.pas.

  Author        : Eduardo Kumada
  Created       : 2026-03-24
  Last modified : 2026-03-24
  Version       : 1.0.0

  Change log:
    1.0.0  2026-03-24  Initial release.
                       Full visual tree: TLayout overlay > TRectangle backdrop >
                         TRectangle card > TLayout header (icon + title) >
                         TVertScrollBox > TLayout content > TText message >
                         TLayout button bar.
                       ShowDialog - displays a dialog inside the parent form.
                       RecalcLayoutHeights - measures title and message via
                         TTextLayout; applies DialogMaxHeightRatio against the
                         parent form height; reserves DefaultScrollbarReservedWidth
                         on Windows via FContent.Margins.Right.
                       Button layout engine - horizontal for 1-2 buttons,
                         vertical for 3+; switches automatically when buttons
                         would be narrower than DefaultVerticalLayoutMinButtonWidth.
                       Keyboard handling - Enter triggers default button;
                         Esc triggers cancel button.
                       Android back-button consumed via OnKeyUp on the overlay;
                         Key := 0 always set to prevent propagation to the form.
                       TryFocusOverlay called in OnOpenFinished for immediate
                         keyboard readiness on all platforms.
                       FinalizeCloseNow - captures LReason before Cleanup resets
                         FCloseReason; routes callback after visual tree is gone.
                       CloseProgram - programmatic close with crProgrammatic.
                       TDialog4DFormHook - TComponent owned by the parent form;
                         destructor triggers safe async cleanup on form destroy.
                       SafeEmitTelemetry - emits all 7 TDialog4DTelemetryKind
                         events; exceptions in the sink are silently swallowed.
                       TDialog4DTextAlign applied to FMessage.HorzAlign.
                       AutoSize disabled on FMessage for consistent alignment
                         regardless of text length.
                       Default-button highlight rendered as an inset TRectangle
                         child of the button, fully controlled by the theme.
*}

unit Dialog4D.Host.FMX;

interface

uses
  System.Classes,
  System.Math,
  System.SysUtils,
  System.Types,
  System.UITypes,
  FMX.Ani,
  FMX.Controls,
  FMX.Forms,
  FMX.Graphics,
  FMX.Layouts,
  FMX.Objects,
  FMX.StdCtrls,
  FMX.Text,
  FMX.TextLayout,
  FMX.Types,
  Dialog4D.Types;

type
  TDialog4DHostFMX = class
  private
    type
      TDialogState            = (dgsClosed, dgsOpening, dgsOpen, dgsClosing);
      TDialogButtonLayoutMode = (blmHorizontal, blmVertical);

  private
    FState:             TDialogState;
    FFinalizing:        Boolean;
    FHandlingResize:    Boolean;
    FRebuildingButtons: Boolean;
    FButtonLayoutMode:  TDialogButtonLayoutMode;

    FTheme:      TDialog4DTheme;
    FParentForm: TCommonCustomForm;

    FTelemetry:   TDialog4DTelemetryProc;
    FOpenTick:    UInt64;
    FCloseReason: TDialog4DCloseReason;

    FTitleSnapshot:         string;
    FMessageLenSnapshot:    Integer;
    FButtonsCountSnapshot:  Integer;
    FDefaultResultSnapshot: TModalResult;

    FTriggeredButtonKind:       TMsgDlgBtn;
    FTriggeredButtonCaption:    string;
    FTriggeredButtonWasDefault: Boolean;

    FButtonSpecs: TArray<TDialog4DButtonConfiguration>;

    function TickMs: UInt64;
    function ElapsedMs: UInt64;

    procedure SafeEmitTelemetry(const AKind: TDialog4DTelemetryKind;
                                const AResult: TModalResult = mrNone;
                                const AReason: TDialog4DCloseReason = crNone;
                                const AElapsedOverrideMs: UInt64 = 0);

    procedure ResetTriggeredButtonInfo;
    procedure CaptureTriggeredButtonFromMeta(const AMeta: TObject);
    procedure CaptureTriggeredButtonFromIndex(const AIndex: Integer);

    function IsCancelLikeResult(const AResult: TModalResult): Boolean;
    function IndexOfFirstCancelableButton(const AButtonSpecs: TArray<TDialog4DButtonConfiguration>): Integer;
    function IndexOfFirstDefaultButton(const AButtonSpecs: TArray<TDialog4DButtonConfiguration>): Integer;
    function IndexOfFirstValidButton(const AButtonSpecs: TArray<TDialog4DButtonConfiguration>): Integer;
    function NormalizeButtonSpecs(const AButtonSpecs: TArray<TDialog4DButtonConfiguration>): TArray<TDialog4DButtonConfiguration>;

    /// <summary>
    ///   Converts TDialog4DTextAlign to FMX TTextAlign.
    /// </summary>
    function ToFMXTextAlign(const AAlign: TDialog4DTextAlign): TTextAlign;

    /// <summary>
    ///   Attempts to focus the overlay so it can receive keyboard input on
    ///   desktop and hardware back-button events on Android.
    ///   Called for all platforms in OnOpenFinished.
    /// </summary>
    procedure TryFocusOverlay;

{$IF DEFINED(MSWINDOWS) OR DEFINED(MACOS)}
    procedure OverlayKeyDown(Sender: TObject; var Key: Word; var KeyChar: Char; Shift: TShiftState);
    procedure HandleDialogKey(var Key: Word; var KeyChar: Char; Shift: TShiftState);
    function ResolveDefaultResult(out AResult: TModalResult; out AIndex: Integer): Boolean;
    function ResolveCancelResult(out AResult: TModalResult; out AIndex: Integer): Boolean;
{$ENDIF}

{$IFDEF ANDROID}
    /// <summary>
    ///   Intercepts the Android hardware back button (vkHardwareBack).
    ///   Always consumes the key event (Key := 0) to prevent the OS from
    ///   interpreting it as a navigation back and closing the activity.
    ///   When the dialog is cancelable and a cancel-like button is present,
    ///   also closes the dialog with that result (crKeyEsc).
    /// </summary>
    procedure OverlayKeyUpAndroid(Sender: TObject; var Key: Word; var KeyChar: Char; Shift: TShiftState);
{$ENDIF}

  private
    FFormHook:        TComponent;
    FOwnerDestroying: Boolean;

  private
    FOverlay:    TLayout;
    FBackdrop:   TRectangle;
    FCard:       TRectangle;
    FHeader:     TLayout;
    FScrollBox:  TVertScrollBox;
    FContent:    TLayout;
    FIconWrap:   TLayout;
    FIconCircle: TCircle;
    FIconGlyph:  TLabel;
    FXBar1:      TRectangle;
    FXBar2:      TRectangle;
    FTitle:      TLabel;
    FMessage:    TText;
    FButtonBar:  TLayout;
    FButtons:    TLayout;

  private
    FOnResult:        TDialog4DResultProc;
    FCancelable:      Boolean;
    FHasCancelButton: Boolean;
    FClosingResult:   TModalResult;
    FDialogType:      TMsgDlgType;

  private
    FAnimOpen:  TFloatAnimation;
    FAnimClose: TFloatAnimation;

  private
    FLastButtonsLayoutWidth: Single;

  private
    procedure EnsureUI(const AParent: TCommonCustomForm);
    procedure ApplyTheme;
    procedure ApplyIconForType(const ADlgType: TMsgDlgType);
    procedure SetupErrorIcon(const AIconSize: Single);
    procedure OverlayResized(Sender: TObject);

    function  ResolveButtonLayoutMode(const AButtonSpecs: TArray<TDialog4DButtonConfiguration>): TDialogButtonLayoutMode;
    function  CalculateHorizontalButtonWidth(const AButtonCount: Integer): Single;

    procedure BuildButtons(const AButtonSpecs: TArray<TDialog4DButtonConfiguration>);
    procedure BuildButtonsHorizontal(const AButtonSpecs: TArray<TDialog4DButtonConfiguration>);
    procedure BuildButtonsVertical(const AButtonSpecs: TArray<TDialog4DButtonConfiguration>);
    function  CreateButtonControl(const AParent: TFmxObject; const ASpec: TDialog4DButtonConfiguration): TControl;
    procedure ApplyDefaultHighlight(const AButtonRect: TRectangle; const ASpec: TDialog4DButtonConfiguration);
    procedure ClearButtons;
    procedure RebuildButtonsIfNeeded;

    function  MeasureTextHeight(const AText: string; const AMaxWidth: Single;
                                const AFont: TFont; const AFontSize: Single): Single;
    procedure RecalcLayoutHeights;

  private
    procedure BackdropTap(Sender: TObject; const Point: TPointF);
    procedure BackdropClick(Sender: TObject);
    procedure ButtonTap(Sender: TObject; const Point: TPointF);
    procedure ButtonClick(Sender: TObject);
    procedure ButtonMouseDown(Sender: TObject; AButton: TMouseButton; AShift: TShiftState; X, Y: Single);
    procedure ButtonMouseUp(Sender: TObject; AButton: TMouseButton; AShift: TShiftState; X, Y: Single);

  private
    procedure CloseWithResult(const AResult: TModalResult);
    procedure AnimateOpen;
    procedure AnimateClose;
    procedure OnOpenFinished(Sender: TObject);
    procedure OnCloseFinished(Sender: TObject);
    procedure DetachHook;
    procedure FinalizeCloseNow;
    procedure FinalizeCloseAsync;
    procedure Cleanup;

  public
    constructor Create(const ATheme: TDialog4DTheme);
    destructor  Destroy; override;

    property Telemetry: TDialog4DTelemetryProc read FTelemetry write FTelemetry;

    procedure NotifyOwnerDestroying;

    /// <summary>
    ///   Closes the dialog programmatically. Must be called on the main thread.
    ///   Silently ignored when the dialog is not open. Recorded as crProgrammatic.
    /// </summary>
    procedure CloseProgram(const AResult: TModalResult);

    procedure ShowDialog(const AParent: TCommonCustomForm;
                         const ATitle: string;
                         const AMessage: string;
                         const AButtons: TArray<TDialog4DButtonConfiguration>;
                         const ACancelable: Boolean;
                         const AOnResult: TDialog4DResultProc;
                         const ADlgType: TMsgDlgType = TMsgDlgType.mtCustom);

    function ButtonsAvailableWidth: Single;
  end;

implementation

uses
  Dialog4D.Internal.Queue;

const
  DefaultOverlayOpenDuration  = 0.18;
  DefaultOverlayCloseDuration = 0.14;
  DefaultCardHeight           = 260;

  DefaultCardPaddingLeft   = 16;
  DefaultCardPaddingTop    = 16;
  DefaultCardPaddingRight  = 16;
  DefaultCardPaddingBottom = 12;

  DefaultButtonBarVerticalPad   = 10;
  DefaultButtonBarHorizontalPad = 12;

  DefaultButtonGap                    = 6;
  DefaultVerticalButtonGap            = 8;
  DefaultMinButtonWidth               = 80;
  DefaultVerticalLayoutMinButtonWidth = 110;

  DefaultDefaultButtonWidth    = 100;
  DefaultButtonCornerRadius    = 10;
  DefaultButtonBorderThickness = 1;

  DefaultIconWrapHeight       = 72;
  DefaultIconWrapBottomMargin = 12;
  DefaultIconCircleSize       = 56;
  DefaultGlyphFontSize        = 45;

  DefaultDefaultContentHeight = 160;

  DefaultButtonPressedOpacity = 0.82;
  DefaultButtonNormalOpacity  = 1.0;

  DefaultTextMeasureMaxHeight = 10000;

  DefaultTitleHeightPadding   = 2;
  DefaultMessageHeightPadding = 2;
  DefaultSpacingAfterMessage  = 10;
  DefaultTitleBottomMargin    = 8;

  // Scrollbar reservation — Windows only.
  // FContent.Margins.Right = DefaultScrollbarReservedWidth reserves a strip
  // at the right of FContent so the Windows scrollbar renders there instead
  // of overlapping FMessage. On other platforms the value is 0 (no-op).
{$IFDEF MSWINDOWS}
  DefaultScrollbarReservedWidth = 18;
{$ELSE}
  DefaultScrollbarReservedWidth = 0;
{$ENDIF}
  DefaultScrollTextWidthCompensation = 4;

  DefaultCardWidthPhoneRatio   = 0.92;
  DefaultCardWidthDesktopRatio = 0.78;
  DefaultCardMinWidth          = 260;
  DefaultCardMaxWidth          = 520;

type
  TDialog4DButtonMeta = class
  public
    Btn:         TMsgDlgBtn;
    ModalResult: TModalResult;
    Caption:     string;
    IsDefault:   Boolean;
  end;

  TDialog4DButtonRect = class(TRectangle)
  public
    destructor Destroy; override;
  end;

  TDialog4DFormHook = class(TComponent)
  private
    FHost: TDialog4DHostFMX;
  public
    constructor Create(AOwner: TComponent; AHost: TDialog4DHostFMX); reintroduce;
    destructor  Destroy; override;
    procedure   Detach;
  end;

destructor TDialog4DButtonRect.Destroy;
begin
  TagObject.Free;
  TagObject := nil;
  inherited;
end;

constructor TDialog4DFormHook.Create(AOwner: TComponent; AHost: TDialog4DHostFMX);
begin
  inherited Create(AOwner);
  FHost := AHost;
end;

procedure TDialog4DFormHook.Detach;
begin
  FHost := nil;
end;

destructor TDialog4DFormHook.Destroy;
var
  LHost: TDialog4DHostFMX;
begin
  LHost := FHost;
  FHost := nil;
  if Assigned(LHost) then
  begin
    LHost.NotifyOwnerDestroying;
    LHost.DetachHook;
    LHost.Free;
  end;
  inherited;
end;

{ TDialog4DHostFMX }

constructor TDialog4DHostFMX.Create(const ATheme: TDialog4DTheme);
begin
  inherited Create;
  FTheme                  := ATheme;
  FState                  := dgsClosed;
  FDialogType             := TMsgDlgType.mtCustom;
  FButtonLayoutMode       := blmHorizontal;
  FOwnerDestroying        := False;
  FFinalizing             := False;
  FHandlingResize         := False;
  FRebuildingButtons      := False;
  FTelemetry              := nil;
  FOpenTick               := 0;
  FCloseReason            := crNone;
  FTitleSnapshot          := '';
  FMessageLenSnapshot     := 0;
  FButtonsCountSnapshot   := 0;
  FDefaultResultSnapshot  := mrNone;
  FLastButtonsLayoutWidth := 0;
  SetLength(FButtonSpecs, 0);
  ResetTriggeredButtonInfo;
end;

destructor TDialog4DHostFMX.Destroy;
begin
  Cleanup;
  inherited;
end;

function TDialog4DHostFMX.TickMs: UInt64;
begin
  Result := TThread.GetTickCount64;
end;

function TDialog4DHostFMX.ElapsedMs: UInt64;
begin
  if FOpenTick = 0 then Exit(0);
  Result := TickMs - FOpenTick;
end;

procedure TDialog4DHostFMX.ResetTriggeredButtonInfo;
begin
  FTriggeredButtonKind       := TMsgDlgBtn.mbOK;
  FTriggeredButtonCaption    := '';
  FTriggeredButtonWasDefault := False;
end;

procedure TDialog4DHostFMX.CaptureTriggeredButtonFromMeta(const AMeta: TObject);
var
  LMeta: TDialog4DButtonMeta;
begin
  if not Assigned(AMeta) or not (AMeta is TDialog4DButtonMeta) then
  begin
    ResetTriggeredButtonInfo;
    Exit;
  end;
  LMeta := TDialog4DButtonMeta(AMeta);
  FTriggeredButtonKind       := LMeta.Btn;
  FTriggeredButtonCaption    := LMeta.Caption;
  FTriggeredButtonWasDefault := LMeta.IsDefault;
end;

procedure TDialog4DHostFMX.CaptureTriggeredButtonFromIndex(const AIndex: Integer);
begin
  if (AIndex < Low(FButtonSpecs)) or (AIndex > High(FButtonSpecs)) then
  begin
    ResetTriggeredButtonInfo;
    Exit;
  end;
  FTriggeredButtonKind       := FButtonSpecs[AIndex].Btn;
  FTriggeredButtonCaption    := FButtonSpecs[AIndex].Caption;
  FTriggeredButtonWasDefault := FButtonSpecs[AIndex].IsDefault;
end;

procedure TDialog4DHostFMX.SafeEmitTelemetry(const AKind: TDialog4DTelemetryKind;
  const AResult: TModalResult; const AReason: TDialog4DCloseReason;
  const AElapsedOverrideMs: UInt64);
var
  P: TDialog4DTelemetryProc;
  D: TDialog4DTelemetry;
begin
  P := FTelemetry;
  if not Assigned(P) then Exit;

  D.Kind             := AKind;
  D.DialogType       := FDialogType;
  D.Title            := FTitleSnapshot;
  D.MessageLen       := FMessageLenSnapshot;
  D.ButtonsCount     := FButtonsCountSnapshot;
  D.HasCancelButton  := FHasCancelButton;
  D.DefaultResult    := FDefaultResultSnapshot;
  D.Result           := AResult;
  D.CloseReason      := AReason;
  D.ButtonKind       := FTriggeredButtonKind;
  D.ButtonCaption    := FTriggeredButtonCaption;
  D.ButtonWasDefault := FTriggeredButtonWasDefault;
  D.Tick             := TickMs;
  D.ElapsedMs        := IfThen(AElapsedOverrideMs <> 0, AElapsedOverrideMs, ElapsedMs);
  D.EventDateTime    := Now;
  try
    P(D);
  except
    // Telemetry must never affect dialog flow.
  end;
end;

function TDialog4DHostFMX.IsCancelLikeResult(const AResult: TModalResult): Boolean;
begin
  Result := (AResult = mrCancel) or
            (FTheme.TreatCloseAsCancel and (AResult = mrClose));
end;

function TDialog4DHostFMX.IndexOfFirstCancelableButton(
  const AButtonSpecs: TArray<TDialog4DButtonConfiguration>): Integer;
var
  I: Integer;
begin
  for I := 0 to High(AButtonSpecs) do
    if IsCancelLikeResult(AButtonSpecs[I].ModalResult) then
      Exit(I);
  Result := -1;
end;

function TDialog4DHostFMX.IndexOfFirstDefaultButton(
  const AButtonSpecs: TArray<TDialog4DButtonConfiguration>): Integer;
var
  I: Integer;
begin
  for I := 0 to High(AButtonSpecs) do
    if AButtonSpecs[I].IsDefault then
      Exit(I);
  Result := -1;
end;

function TDialog4DHostFMX.IndexOfFirstValidButton(
  const AButtonSpecs: TArray<TDialog4DButtonConfiguration>): Integer;
var
  I: Integer;
begin
  for I := 0 to High(AButtonSpecs) do
    if AButtonSpecs[I].ModalResult <> mrNone then
      Exit(I);
  Result := -1;
end;

function TDialog4DHostFMX.NormalizeButtonSpecs(
  const AButtonSpecs: TArray<TDialog4DButtonConfiguration>): TArray<TDialog4DButtonConfiguration>;
var
  I, LDefaultIndex: Integer;
begin
  Result := Copy(AButtonSpecs);
  if Length(Result) = 0 then Exit;
  LDefaultIndex := IndexOfFirstDefaultButton(Result);
  if LDefaultIndex < 0 then
    LDefaultIndex := IndexOfFirstValidButton(Result);
  for I := 0 to High(Result) do
    Result[I].IsDefault := (I = LDefaultIndex);
end;

function TDialog4DHostFMX.ToFMXTextAlign(const AAlign: TDialog4DTextAlign): TTextAlign;
begin
  case AAlign of
    dtaLeading:  Result := TTextAlign.Leading;
    dtaTrailing: Result := TTextAlign.Trailing;
  else
    Result := TTextAlign.Center;
  end;
end;

procedure TDialog4DHostFMX.TryFocusOverlay;
begin
  // Called on all platforms after the dialog becomes visible.
  // On desktop: allows Enter/Esc keyboard navigation.
  // On Android: allows the overlay to receive the hardware back button.
  if not Assigned(FOverlay) then
    Exit;
  try
    FOverlay.SetFocus;
  except
    // Best effort only.
  end;
end;

{$IF DEFINED(MSWINDOWS) OR DEFINED(MACOS)}
procedure TDialog4DHostFMX.OverlayKeyDown(Sender: TObject; var Key: Word;
  var KeyChar: Char; Shift: TShiftState);
begin
  HandleDialogKey(Key, KeyChar, Shift);
end;

procedure TDialog4DHostFMX.HandleDialogKey(var Key: Word; var KeyChar: Char;
  Shift: TShiftState);
var
  LResult: TModalResult;
  LIndex:  Integer;
begin
  if (FState <> dgsOpen) or FFinalizing or FOwnerDestroying then Exit;

  case Key of
    vkReturn:
      if ResolveDefaultResult(LResult, LIndex) then
      begin
        CaptureTriggeredButtonFromIndex(LIndex);
        Key := 0; KeyChar := #0;
        FCloseReason := crKeyEnter;
        CloseWithResult(LResult);
      end;

    vkEscape:
      if ResolveCancelResult(LResult, LIndex) then
      begin
        CaptureTriggeredButtonFromIndex(LIndex);
        Key := 0; KeyChar := #0;
        FCloseReason := crKeyEsc;
        CloseWithResult(LResult);
      end;
  end;
end;

function TDialog4DHostFMX.ResolveDefaultResult(out AResult: TModalResult;
  out AIndex: Integer): Boolean;
begin
  AIndex := IndexOfFirstDefaultButton(FButtonSpecs);
  if AIndex < 0 then
    AIndex := IndexOfFirstValidButton(FButtonSpecs);
  if AIndex >= 0 then
  begin
    AResult := FButtonSpecs[AIndex].ModalResult;
    Exit(AResult <> mrNone);
  end;
  AResult := mrNone;
  Result  := False;
end;

function TDialog4DHostFMX.ResolveCancelResult(out AResult: TModalResult;
  out AIndex: Integer): Boolean;
begin
  AIndex := IndexOfFirstCancelableButton(FButtonSpecs);
  if AIndex >= 0 then
  begin
    AResult := FButtonSpecs[AIndex].ModalResult;
    Exit(True);
  end;
  AResult := mrNone;
  Result  := False;
end;
{$ENDIF}

{$IFDEF ANDROID}
procedure TDialog4DHostFMX.OverlayKeyUpAndroid(Sender: TObject; var Key: Word;
  var KeyChar: Char; Shift: TShiftState);
var
  LCancelIndex: Integer;
begin
  if Key <> vkHardwareBack then
    Exit;

  // Always consume the back key.
  // Without Key := 0 the event propagates to the parent form and the OS
  // interprets it as a navigation back, closing the activity.
  Key := 0;

  if (FState <> dgsOpen) or FFinalizing or FOwnerDestroying then
    Exit;

  // When the dialog is cancelable and a cancel-like button is present,
  // treat back as cancel (same behavior as Esc on desktop).
  if FCancelable then
  begin
    LCancelIndex := IndexOfFirstCancelableButton(FButtonSpecs);
    if LCancelIndex >= 0 then
    begin
      FCloseReason := crKeyEsc;
      CaptureTriggeredButtonFromIndex(LCancelIndex);
      CloseWithResult(FButtonSpecs[LCancelIndex].ModalResult);
    end;
  end;
  // If not cancelable or no cancel button: back is consumed but dialog stays open.
end;
{$ENDIF}

procedure TDialog4DHostFMX.DetachHook;
begin
  FFormHook := nil;
end;

procedure TDialog4DHostFMX.NotifyOwnerDestroying;
begin
  FOwnerDestroying := True;
  FOnResult        := nil;
  FCloseReason     := crOwnerDestroying;
  SafeEmitTelemetry(tkOwnerDestroying, mrNone, crOwnerDestroying);
  if Assigned(FAnimOpen)  then FAnimOpen.OnFinish  := nil;
  if Assigned(FAnimClose) then FAnimClose.OnFinish := nil;
end;

procedure TDialog4DHostFMX.CloseProgram(const AResult: TModalResult);
begin
  if (FState <> dgsOpen) and (FState <> dgsOpening) then Exit;
  if FFinalizing or FOwnerDestroying then Exit;
  FCloseReason := crProgrammatic;
  ResetTriggeredButtonInfo;
  CloseWithResult(AResult);
end;

procedure TDialog4DHostFMX.EnsureUI(const AParent: TCommonCustomForm);
begin
  FParentForm := AParent;

  if Assigned(FParentForm) and (FFormHook = nil) then
    FFormHook := TDialog4DFormHook.Create(FParentForm, Self);

  FOverlay := TLayout.Create(nil);
  FOverlay.Parent   := FParentForm;
  FOverlay.Align    := TAlignLayout.Contents;
  FOverlay.HitTest  := True;
  FOverlay.Stored   := False;
  FOverlay.Opacity  := 0;
  FOverlay.Visible  := True;
  FOverlay.CanFocus := True; // required on all platforms for TryFocusOverlay to work
  FOverlay.OnResize := OverlayResized;
  FOverlay.BringToFront;

{$IF DEFINED(MSWINDOWS) OR DEFINED(MACOS)}
  // Desktop: Enter and Esc keyboard navigation.
  FOverlay.OnKeyDown := OverlayKeyDown;
{$ENDIF}

{$IFDEF ANDROID}
  // Android: intercept the hardware back button via OnKeyUp.
  // OnKeyUp is used (not OnKeyDown) because FMX delivers vkHardwareBack
  // on key-up on Android, consistent with the platform's back navigation model.
  FOverlay.OnKeyUp := OverlayKeyUpAndroid;
{$ENDIF}

  FBackdrop := TRectangle.Create(nil);
  FBackdrop.Parent      := FOverlay;
  FBackdrop.Align       := TAlignLayout.Contents;
  FBackdrop.Fill.Kind   := TBrushKind.Solid;
  FBackdrop.Fill.Color  := FTheme.OverlayColor;
  FBackdrop.Stroke.Kind := TBrushKind.None;
  FBackdrop.Opacity     := FTheme.OverlayOpacity;
  FBackdrop.HitTest     := True;
{$IFDEF ANDROID}
  FBackdrop.OnTap   := BackdropTap;
{$ELSE}
  FBackdrop.OnClick := BackdropClick;
{$ENDIF}

  FCard := TRectangle.Create(nil);
  FCard.Parent       := FOverlay;
  FCard.Align        := TAlignLayout.Center;
  FCard.Width        := FTheme.DialogWidth;
  FCard.Height       := DefaultCardHeight;
  FCard.Fill.Kind    := TBrushKind.Solid;
  FCard.Fill.Color   := FTheme.SurfaceColor;
  FCard.Stroke.Kind  := TBrushKind.None;
  FCard.XRadius      := FTheme.CornerRadius;
  FCard.YRadius      := FTheme.CornerRadius;
  FCard.Padding.Rect := RectF(DefaultCardPaddingLeft, DefaultCardPaddingTop,
                              DefaultCardPaddingRight, DefaultCardPaddingBottom);
  FCard.HitTest := True;

  FButtonBar := TLayout.Create(nil);
  FButtonBar.Parent       := FCard;
  FButtonBar.Align        := TAlignLayout.Bottom;
  FButtonBar.Height       := FTheme.ButtonHeight + (2 * DefaultButtonBarVerticalPad);
  FButtonBar.Padding.Rect := RectF(DefaultButtonBarHorizontalPad, DefaultButtonBarVerticalPad,
                                   DefaultButtonBarHorizontalPad, DefaultButtonBarVerticalPad);
  FButtonBar.Stored  := False;
  FButtonBar.HitTest := True;

  FButtons := TLayout.Create(nil);
  FButtons.Parent  := FButtonBar;
  FButtons.Align   := TAlignLayout.Client;
  FButtons.Stored  := False;
  FButtons.HitTest := True;

  FHeader := TLayout.Create(nil);
  FHeader.Parent  := FCard;
  FHeader.Align   := TAlignLayout.Top;
  FHeader.Stored  := False;
  FHeader.HitTest := False;
  FHeader.Height  := 0;

  FIconWrap := TLayout.Create(nil);
  FIconWrap.Parent         := FHeader;
  FIconWrap.Align          := TAlignLayout.Top;
  FIconWrap.Stored         := False;
  FIconWrap.Height         := DefaultIconWrapHeight;
  FIconWrap.Margins.Bottom := DefaultIconWrapBottomMargin;
  FIconWrap.HitTest        := False;

  FIconCircle := TCircle.Create(nil);
  FIconCircle.Parent      := FIconWrap;
  FIconCircle.Align       := TAlignLayout.Center;
  FIconCircle.Width       := DefaultIconCircleSize;
  FIconCircle.Height      := DefaultIconCircleSize;
  FIconCircle.Fill.Kind   := TBrushKind.Solid;
  FIconCircle.Fill.Color  := FTheme.AccentNeutralColor;
  FIconCircle.Stroke.Kind := TBrushKind.None;
  FIconCircle.HitTest     := False;

  FIconGlyph := TLabel.Create(nil);
  FIconGlyph.Parent                  := FIconCircle;
  FIconGlyph.Align                   := TAlignLayout.Contents;
  FIconGlyph.TextSettings.HorzAlign  := TTextAlign.Center;
  FIconGlyph.TextSettings.VertAlign  := TTextAlign.Center;
  FIconGlyph.TextSettings.Font.Size  := DefaultGlyphFontSize;
  FIconGlyph.TextSettings.Font.Style := [TFontStyle.fsBold];
  FIconGlyph.StyledSettings          := [TStyledSetting.Style, TStyledSetting.Family];
  FIconGlyph.HitTest                 := False;
  FIconGlyph.Text                    := '';
  FIconGlyph.Visible                 := False;

  FXBar1 := TRectangle.Create(nil);
  FXBar1.Parent      := FIconCircle;
  FXBar1.Stored      := False;
  FXBar1.HitTest     := False;
  FXBar1.Stroke.Kind := TBrushKind.None;
  FXBar1.Fill.Kind   := TBrushKind.Solid;
  FXBar1.Fill.Color  := TAlphaColorRec.White;
  FXBar1.Visible     := False;

  FXBar2 := TRectangle.Create(nil);
  FXBar2.Parent      := FIconCircle;
  FXBar2.Stored      := False;
  FXBar2.HitTest     := False;
  FXBar2.Stroke.Kind := TBrushKind.None;
  FXBar2.Fill.Kind   := TBrushKind.Solid;
  FXBar2.Fill.Color  := TAlphaColorRec.White;
  FXBar2.Visible     := False;

  FTitle := TLabel.Create(nil);
  FTitle.Parent                  := FHeader;
  FTitle.Align                   := TAlignLayout.Top;
  FTitle.Margins.Bottom          := DefaultTitleBottomMargin;
  FTitle.TextSettings.Font.Size  := FTheme.TitleFontSize;
  FTitle.TextSettings.Font.Style := [TFontStyle.fsBold];
  FTitle.TextSettings.FontColor  := FTheme.TextTitleColor;
  FTitle.TextSettings.HorzAlign  := TTextAlign.Center; // always centered
  FTitle.WordWrap                := True;
  FTitle.StyledSettings          := [TStyledSetting.Style, TStyledSetting.Family];
  FTitle.HitTest                 := False;

  FScrollBox := TVertScrollBox.Create(nil);
  FScrollBox.Parent   := FCard;
  FScrollBox.Align    := TAlignLayout.Client;
  FScrollBox.Stored   := False;
  FScrollBox.HitTest  := True;
  FScrollBox.Padding.Rect := RectF(0, 0, 0, 0);
  FScrollBox.AniCalculations.Animation       := False;
  FScrollBox.AniCalculations.BoundsAnimation := False;
  FScrollBox.AniCalculations.TouchTracking   := [ttVertical];

  FContent := TLayout.Create(nil);
  FContent.Parent        := FScrollBox;
  FContent.Align         := TAlignLayout.Top;
  FContent.Stored        := False;
  FContent.Height        := DefaultDefaultContentHeight;
  FContent.HitTest       := False;

  // Reserve the right strip for the Windows scrollbar.
  // FContent (Align=Top) Margins.Right reduces FContent.Width, so FMessage
  // (Client in FContent) is narrower than FScrollBox by this amount.
  // The scrollbar renders in the freed strip without overlapping the text.
  // On other platforms DefaultScrollbarReservedWidth = 0 (no-op).
  FContent.Margins.Right := DefaultScrollbarReservedWidth;

  FMessage := TText.Create(nil);
  FMessage.Parent    := FContent;
  FMessage.Align     := TAlignLayout.Client;
  FMessage.Stored    := False;
  FMessage.HitTest   := False;
  FMessage.WordWrap  := True;

  // AutoSize intentionally NOT set (defaults to False).
  // AutoSize=True with Align=Client conflicts: for short single-line text the
  // control may not fill the full parent width, making HorzAlign=Center appear
  // as left-aligned. With AutoSize=False, Align=Client always assigns the full
  // FContent width to FMessage and HorzAlign is applied consistently.
  FMessage.TextSettings.Font.Size := FTheme.MessageFontSize;
  FMessage.TextSettings.FontColor := FTheme.TextMessageColor;
  FMessage.TextSettings.HorzAlign := ToFMXTextAlign(FTheme.MessageTextAlign);
  FMessage.TextSettings.VertAlign := TTextAlign.Leading;

  FAnimOpen := TFloatAnimation.Create(nil);
  FAnimOpen.Parent        := FOverlay;
  FAnimOpen.Stored        := False;
  FAnimOpen.PropertyName  := 'Opacity';
  FAnimOpen.StartValue    := 0;
  FAnimOpen.StopValue     := 1;
  FAnimOpen.Duration      := DefaultOverlayOpenDuration;
  FAnimOpen.AnimationType := TAnimationType.&In;
  FAnimOpen.Interpolation := TInterpolationType.Circular;
  FAnimOpen.OnFinish      := OnOpenFinished;

  FAnimClose := TFloatAnimation.Create(nil);
  FAnimClose.Parent        := FOverlay;
  FAnimClose.Stored        := False;
  FAnimClose.PropertyName  := 'Opacity';
  FAnimClose.StartValue    := 1;
  FAnimClose.StopValue     := 0;
  FAnimClose.Duration      := DefaultOverlayCloseDuration;
  FAnimClose.AnimationType := TAnimationType.&In;
  FAnimClose.Interpolation := TInterpolationType.Circular;
  FAnimClose.OnFinish      := OnCloseFinished;
end;

procedure TDialog4DHostFMX.ApplyTheme;
begin
  if not Assigned(FBackdrop) then Exit;

  FBackdrop.Fill.Color := FTheme.OverlayColor;
  FBackdrop.Opacity    := FTheme.OverlayOpacity;

  FCard.Fill.Color := FTheme.SurfaceColor;
  FCard.XRadius    := FTheme.CornerRadius;
  FCard.YRadius    := FTheme.CornerRadius;

  FTitle.TextSettings.Font.Size := FTheme.TitleFontSize;
  FTitle.TextSettings.FontColor := FTheme.TextTitleColor;
  // Title is always centered — MessageTextAlign does not affect it.

  FMessage.TextSettings.Font.Size := FTheme.MessageFontSize;
  FMessage.TextSettings.FontColor := FTheme.TextMessageColor;
  FMessage.TextSettings.HorzAlign := ToFMXTextAlign(FTheme.MessageTextAlign);
end;

procedure TDialog4DHostFMX.SetupErrorIcon(const AIconSize: Single);
const
  DefaultStrokeLengthFactor    = 0.60;
  DefaultStrokeThicknessFactor = 0.075;
  DefaultMinStrokeThickness    = 3;
var
  LLen, LThick, LLeft, LTop: Single;
begin
  LLen   := Round(AIconSize * DefaultStrokeLengthFactor);
  LThick := Max(DefaultMinStrokeThickness, Round(AIconSize * DefaultStrokeThicknessFactor));
  LLeft  := (AIconSize - LLen)   / 2;
  LTop   := (AIconSize - LThick) / 2;

  FXBar1.SetBounds(LLeft, LTop, LLen, LThick);
  FXBar1.XRadius := LThick / 2; FXBar1.YRadius := LThick / 2;
  FXBar1.RotationAngle := 45;   FXBar1.Visible := True;

  FXBar2.SetBounds(LLeft, LTop, LLen, LThick);
  FXBar2.XRadius := LThick / 2; FXBar2.YRadius := LThick / 2;
  FXBar2.RotationAngle := 135;  FXBar2.Visible := True;
end;

procedure TDialog4DHostFMX.ApplyIconForType(const ADlgType: TMsgDlgType);
var
  LIconChar: string;
  LCircleColor: TAlphaColor;
begin
  FIconGlyph.Text := ''; FIconGlyph.Visible := False;
  FXBar1.Visible  := False; FXBar2.Visible  := False;

  LIconChar    := '';
  LCircleColor := FTheme.AccentNeutralColor;

  case ADlgType of
    TMsgDlgType.mtInformation:  begin LIconChar := 'i'; LCircleColor := FTheme.AccentInfoColor;    end;
    TMsgDlgType.mtWarning:      begin LIconChar := '!'; LCircleColor := FTheme.AccentWarningColor; end;
    TMsgDlgType.mtError:        begin LIconChar := '';  LCircleColor := FTheme.AccentErrorColor;   end;
    TMsgDlgType.mtConfirmation: begin LIconChar := '?'; LCircleColor := FTheme.AccentConfirmColor; end;
    TMsgDlgType.mtCustom:       begin LIconChar := '';  LCircleColor := FTheme.AccentNeutralColor; end;
  end;

  FIconWrap.Visible := (ADlgType <> TMsgDlgType.mtCustom);
  if not FIconWrap.Visible then Exit;

  FIconCircle.Fill.Color := LCircleColor;

  if ADlgType = TMsgDlgType.mtError then
    SetupErrorIcon(FIconCircle.Width)
  else
  begin
    FIconGlyph.TextSettings.Font.Size := DefaultGlyphFontSize;
    FIconGlyph.TextSettings.FontColor := TAlphaColorRec.White;
    FIconGlyph.Text    := LIconChar;
    FIconGlyph.Visible := (LIconChar <> '');
  end;
end;

procedure TDialog4DHostFMX.OverlayResized(Sender: TObject);
begin
  if (FState = dgsClosed) or FFinalizing or FOwnerDestroying then Exit;
  if FHandlingResize then Exit;
  if not Assigned(FCard) then Exit;

  FHandlingResize := True;
  try
    RecalcLayoutHeights;
  finally
    FHandlingResize := False;
  end;
end;

function TDialog4DHostFMX.CalculateHorizontalButtonWidth(const AButtonCount: Integer): Single;
begin
  if AButtonCount <= 0 then Exit(0);
  Result := (ButtonsAvailableWidth - (DefaultButtonGap * (AButtonCount - 1))) / AButtonCount;
end;

function TDialog4DHostFMX.ResolveButtonLayoutMode(
  const AButtonSpecs: TArray<TDialog4DButtonConfiguration>): TDialogButtonLayoutMode;
var
  LButtonWidth: Single;
begin
  if Length(AButtonSpecs) >= 3 then Exit(blmVertical);
  LButtonWidth := CalculateHorizontalButtonWidth(Length(AButtonSpecs));
  if LButtonWidth < DefaultVerticalLayoutMinButtonWidth then
    Result := blmVertical
  else
    Result := blmHorizontal;
end;

procedure TDialog4DHostFMX.BuildButtons(const AButtonSpecs: TArray<TDialog4DButtonConfiguration>);
var
  LSpecs: TArray<TDialog4DButtonConfiguration>;
  LDefaultIndex: Integer;
begin
  ClearButtons;
  if Length(AButtonSpecs) = 0 then
    raise Exception.Create('Dialog4D: at least one button is required.');

  LSpecs       := NormalizeButtonSpecs(AButtonSpecs);
  FButtonSpecs := Copy(LSpecs);

  FHasCancelButton      := (IndexOfFirstCancelableButton(FButtonSpecs) >= 0);
  FButtonsCountSnapshot := Length(FButtonSpecs);

  LDefaultIndex          := IndexOfFirstDefaultButton(FButtonSpecs);
  FDefaultResultSnapshot := IfThen(LDefaultIndex >= 0,
                                   FButtonSpecs[LDefaultIndex].ModalResult, mrNone);

  FButtonLayoutMode := ResolveButtonLayoutMode(FButtonSpecs);
  case FButtonLayoutMode of
    blmHorizontal: BuildButtonsHorizontal(FButtonSpecs);
    blmVertical:   BuildButtonsVertical(FButtonSpecs);
  end;
end;

procedure TDialog4DHostFMX.BuildButtonsHorizontal(
  const AButtonSpecs: TArray<TDialog4DButtonConfiguration>);
var
  I: Integer;
  LButtonWidth, LButtonsRowWidth, LAvailableBarWidth, LRowStartX: Single;
  LButtonCtrl: TControl;
begin
  LAvailableBarWidth := ButtonsAvailableWidth;
  LButtonWidth       := CalculateHorizontalButtonWidth(Length(AButtonSpecs));
  if LButtonWidth < DefaultMinButtonWidth then
    LButtonWidth := DefaultMinButtonWidth;

  LButtonsRowWidth := (LButtonWidth * Length(AButtonSpecs)) +
                      (DefaultButtonGap * (Length(AButtonSpecs) - 1));

  if LButtonsRowWidth > LAvailableBarWidth then
  begin
    BuildButtonsVertical(AButtonSpecs);
    Exit;
  end;

  FButtonLayoutMode       := blmHorizontal;
  FButtonBar.Height       := FTheme.ButtonHeight + (2 * DefaultButtonBarVerticalPad);
  FLastButtonsLayoutWidth := LAvailableBarWidth;
  LRowStartX              := Max(0, (LAvailableBarWidth - LButtonsRowWidth) / 2);

  for I := 0 to High(AButtonSpecs) do
  begin
    LButtonCtrl            := CreateButtonControl(FButtons, AButtonSpecs[I]);
    LButtonCtrl.Width      := Round(LButtonWidth);
    LButtonCtrl.Position.X := Round(LRowStartX + (I * (LButtonWidth + DefaultButtonGap)));
    LButtonCtrl.Position.Y := 0;
  end;
end;

procedure TDialog4DHostFMX.BuildButtonsVertical(
  const AButtonSpecs: TArray<TDialog4DButtonConfiguration>);
var
  I: Integer;
  LButtonCtrl: TControl;
  LAvailableBarWidth, LButtonWidth, LButtonTop: Single;
begin
  FButtonLayoutMode  := blmVertical;
  LAvailableBarWidth := ButtonsAvailableWidth;
  LButtonWidth       := IfThen(LAvailableBarWidth < DefaultVerticalLayoutMinButtonWidth,
                                Max(0, LAvailableBarWidth), LAvailableBarWidth);
  FLastButtonsLayoutWidth := LAvailableBarWidth;
  LButtonTop := 0;

  for I := 0 to High(AButtonSpecs) do
  begin
    LButtonCtrl            := CreateButtonControl(FButtons, AButtonSpecs[I]);
    LButtonCtrl.Width      := Round(LButtonWidth);
    LButtonCtrl.Position.X := 0;
    LButtonCtrl.Position.Y := Round(LButtonTop);
    LButtonTop := LButtonTop + FTheme.ButtonHeight + DefaultVerticalButtonGap;
  end;

  if Length(AButtonSpecs) > 0 then
    FButtonBar.Height := (2 * DefaultButtonBarVerticalPad) +
                         (Length(AButtonSpecs) * FTheme.ButtonHeight) +
                         ((Length(AButtonSpecs) - 1) * DefaultVerticalButtonGap)
  else
    FButtonBar.Height := FTheme.ButtonHeight + (2 * DefaultButtonBarVerticalPad);
end;

function TDialog4DHostFMX.CreateButtonControl(const AParent: TFmxObject;
  const ASpec: TDialog4DButtonConfiguration): TControl;
var
  LButtonRect:  TDialog4DButtonRect;
  LButtonLabel: TLabel;
  LFillColor, LTextColor, LBorderColor: TAlphaColor;
  LMeta: TDialog4DButtonMeta;
begin
  if ASpec.IsDestructive then
  begin
    LFillColor := FTheme.AccentErrorColor; LTextColor := TAlphaColorRec.White; LBorderColor := LFillColor;
  end
  else if ASpec.IsDefault then
  begin
    LFillColor := FTheme.AccentInfoColor;  LTextColor := TAlphaColorRec.White; LBorderColor := LFillColor;
  end
  else
  begin
    LFillColor   := FTheme.ButtonNeutralFillColor;
    LTextColor   := FTheme.ButtonNeutralTextColor;
    LBorderColor := FTheme.ButtonNeutralBorderColor;
  end;

  LButtonRect := TDialog4DButtonRect.Create(nil);
  LButtonRect.Parent           := AParent;
  LButtonRect.Stored           := False;
  LButtonRect.Width            := DefaultDefaultButtonWidth;
  LButtonRect.Height           := FTheme.ButtonHeight;
  LButtonRect.XRadius          := DefaultButtonCornerRadius;
  LButtonRect.YRadius          := DefaultButtonCornerRadius;
  LButtonRect.Fill.Kind        := TBrushKind.Solid;
  LButtonRect.Fill.Color       := LFillColor;
  LButtonRect.Stroke.Kind      := TBrushKind.Solid;
  LButtonRect.Stroke.Color     := LBorderColor;
  LButtonRect.Stroke.Thickness := DefaultButtonBorderThickness;
  LButtonRect.HitTest          := True;
  LButtonRect.Opacity          := DefaultButtonNormalOpacity;
  LButtonRect.Tag              := Ord(ASpec.ModalResult);

  LMeta             := TDialog4DButtonMeta.Create;
  LMeta.Btn         := ASpec.Btn;
  LMeta.ModalResult := ASpec.ModalResult;
  LMeta.Caption     := ASpec.Caption;
  LMeta.IsDefault   := ASpec.IsDefault;
  LButtonRect.TagObject := LMeta;

{$IFDEF ANDROID}
  LButtonRect.OnTap       := ButtonTap;
{$ELSE}
  LButtonRect.OnClick     := ButtonClick;
  LButtonRect.OnMouseDown := ButtonMouseDown;
  LButtonRect.OnMouseUp   := ButtonMouseUp;
{$ENDIF}

  LButtonLabel := TLabel.Create(nil);
  LButtonLabel.Parent                  := LButtonRect;
  LButtonLabel.Align                   := TAlignLayout.Contents;
  LButtonLabel.Stored                  := False;
  LButtonLabel.Text                    := ASpec.Caption;
  LButtonLabel.TextSettings.HorzAlign  := TTextAlign.Center;
  LButtonLabel.TextSettings.VertAlign  := TTextAlign.Center;
  LButtonLabel.TextSettings.Font.Size  := FTheme.ButtonFontSize;
  LButtonLabel.TextSettings.Font.Style := [TFontStyle.fsBold];
  LButtonLabel.TextSettings.FontColor  := LTextColor;
  LButtonLabel.StyledSettings          := [TStyledSetting.Style, TStyledSetting.Family];
  LButtonLabel.HitTest                 := False;

  ApplyDefaultHighlight(LButtonRect, ASpec);
  LButtonLabel.BringToFront;
  Result := LButtonRect;
end;

procedure TDialog4DHostFMX.ApplyDefaultHighlight(const AButtonRect: TRectangle;
  const ASpec: TDialog4DButtonConfiguration);
var
  LRing: TRectangle;
  LThickness, LOpacity, LInset: Single;
begin
  if not Assigned(AButtonRect)             then Exit;
  if not ASpec.IsDefault                   then Exit;
  if not FTheme.ShowDefaultButtonHighlight then Exit;

  LThickness := IfThen(FTheme.DefaultButtonHighlightThickness > 0,
                        FTheme.DefaultButtonHighlightThickness, 2);
  LOpacity   := Min(1, Max(0.01, FTheme.DefaultButtonHighlightOpacity));
  LInset     := Max(0, FTheme.DefaultButtonHighlightInset);

  LRing := TRectangle.Create(nil);
  LRing.Parent           := AButtonRect;
  LRing.Align            := TAlignLayout.Contents;
  LRing.Stored           := False;
  LRing.Margins.Left     := LInset;
  LRing.Margins.Top      := LInset;
  LRing.Margins.Right    := LInset;
  LRing.Margins.Bottom   := LInset;
  LRing.Fill.Kind        := TBrushKind.None;
  LRing.Stroke.Kind      := TBrushKind.Solid;
  LRing.Stroke.Color     := FTheme.DefaultButtonHighlightColor;
  LRing.Stroke.Thickness := LThickness;
  LRing.XRadius          := Max(0, DefaultButtonCornerRadius - LInset);
  LRing.YRadius          := Max(0, DefaultButtonCornerRadius - LInset);
  LRing.HitTest          := False;
  LRing.Opacity          := LOpacity;
end;

procedure TDialog4DHostFMX.ClearButtons;
begin
  while Assigned(FButtons) and (FButtons.ControlsCount > 0) do
    FButtons.Controls[0].DisposeOf;
end;

procedure TDialog4DHostFMX.RebuildButtonsIfNeeded;
var
  LNewMode: TDialogButtonLayoutMode;
  LCurrentWidth: Single;
begin
  if Length(FButtonSpecs) = 0 then Exit;
  if FRebuildingButtons        then Exit;

  LNewMode      := ResolveButtonLayoutMode(FButtonSpecs);
  LCurrentWidth := ButtonsAvailableWidth;

  if (FButtons.ControlsCount = 0) or
     (LNewMode <> FButtonLayoutMode) or
     (Abs(LCurrentWidth - FLastButtonsLayoutWidth) > 1.0) then
  begin
    FRebuildingButtons := True;
    try
      BuildButtons(FButtonSpecs);
    finally
      FRebuildingButtons := False;
    end;
  end;
end;

function TDialog4DHostFMX.MeasureTextHeight(const AText: string;
  const AMaxWidth: Single; const AFont: TFont; const AFontSize: Single): Single;
var
  LTextLayout: TTextLayout;
begin
  if (AText.Trim = '') or (AMaxWidth <= 0) then Exit(0);

  LTextLayout := TTextLayoutManager.DefaultTextLayout.Create;
  try
    LTextLayout.BeginUpdate;
    LTextLayout.Font.Assign(AFont);
    LTextLayout.Font.Size := AFontSize;
    LTextLayout.WordWrap  := True;
    LTextLayout.MaxSize   := TSizeF.Create(AMaxWidth, DefaultTextMeasureMaxHeight);
    LTextLayout.Text      := AText;
    LTextLayout.EndUpdate;
    Result := Ceil(LTextLayout.TextHeight);
  finally
    LTextLayout.Free;
  end;
end;

procedure TDialog4DHostFMX.RecalcLayoutHeights;
var
  LTextMaxWidth: Single;
  LTitleHeight, LMessageHeight, LContentHeight: Single;
  LDesiredCardHeight, LMaxCardHeight: Single;
  LTitleVisible: Boolean;
  LMinContentHeight, LMinCardHeight, LMaxCardHeightRatio: Single;
  LHeaderHeight, LHeaderBottomSpacing: Single;
  LFormWidth, LWidthRatio, LTargetCardWidth: Single;
begin
  LMinContentHeight := IfThen(FTheme.ContentMinHeight > 0, FTheme.ContentMinHeight, 50);
  LMinCardHeight    := IfThen(FTheme.DialogMinHeight  > 0, FTheme.DialogMinHeight,  170);

  LMaxCardHeightRatio := FTheme.DialogMaxHeightRatio;
  if (LMaxCardHeightRatio <= 0) or (LMaxCardHeightRatio > 1.0) then
    LMaxCardHeightRatio := 0.85;

  LFormWidth := IfThen(Assigned(FParentForm) and (FParentForm.Width > 0),
                        FParentForm.Width, FTheme.DialogWidth);

  LWidthRatio      := IfThen(LFormWidth <= 480,
                              DefaultCardWidthPhoneRatio, DefaultCardWidthDesktopRatio);
  LTargetCardWidth := Min(DefaultCardMaxWidth,
                          Max(DefaultCardMinWidth, LFormWidth * LWidthRatio));
  if FTheme.DialogWidth > 0 then
    LTargetCardWidth := Min(LTargetCardWidth, FTheme.DialogWidth);

  FCard.Width := LTargetCardWidth;
  RebuildButtonsIfNeeded;

  // Text measurement width must match FMessage's actual render width.
  // FMessage (Client in FContent) = FContent.Width.
  // FContent.Margins.Right = DefaultScrollbarReservedWidth on Windows,
  // so FContent.Width = FScrollBox.Width - DefaultScrollbarReservedWidth.
  // Subtract the same amount here so the height estimate is accurate.
  if Assigned(FScrollBox) and (FScrollBox.Width > 0) then
    LTextMaxWidth := FScrollBox.Width
                     - DefaultScrollbarReservedWidth
                     - DefaultScrollTextWidthCompensation
  else
    LTextMaxWidth := FCard.Width
                     - FCard.Padding.Left - FCard.Padding.Right
                     - DefaultScrollbarReservedWidth
                     - DefaultScrollTextWidthCompensation;

  if LTextMaxWidth < 40 then
    LTextMaxWidth := 40;

  LTitleVisible := FTitle.Visible and (FTitle.Text.Trim <> '');

  FTitle.Height := IfThen(LTitleVisible,
    MeasureTextHeight(FTitle.Text,
                      FCard.Width - FCard.Padding.Left - FCard.Padding.Right,
                      FTitle.TextSettings.Font, FTheme.TitleFontSize) +
                      DefaultTitleHeightPadding,
                      0);

  LHeaderHeight := 0;
  if FIconWrap.Visible then
    LHeaderHeight := LHeaderHeight + FIconWrap.Height + FIconWrap.Margins.Bottom;
  if LTitleVisible then
    LHeaderHeight := LHeaderHeight + FTitle.Height + FTitle.Margins.Bottom;

  LHeaderBottomSpacing := IfThen(FIconWrap.Visible or LTitleVisible, 4, 0);
  FHeader.Height := Ceil(LHeaderHeight + LHeaderBottomSpacing);

  // Height source: TTextLayout explicit measurement.
  // AutoSize is disabled on FMessage so FMessage.Height = FContent.Height,
  // which is not a valid text height at this point.
  //
  // Bottom safety margin: add Ceil(FTheme.MessageFontSize) to LContentHeight.
  // TTextLayout.TextHeight returns a tight bounding box. FMX adds line
  // leading and descender padding when rendering, which is not reflected in
  // TextHeight. Without this margin the last visible line can be clipped by
  // approximately half its height, especially on Windows with certain DPI
  // settings. One font size worth of extra space (≈ one line height) is
  // sufficient to guarantee the last line is always fully visible.
  LMessageHeight := MeasureTextHeight(FMessage.Text, LTextMaxWidth,
                                      FMessage.TextSettings.Font,
                                      FTheme.MessageFontSize) +
                                      DefaultMessageHeightPadding;

  LContentHeight := Ceil(LMessageHeight + DefaultSpacingAfterMessage +
                         FTheme.MessageFontSize); // <- bottom safety margin
  if LContentHeight < LMinContentHeight then
    LContentHeight := LMinContentHeight;

  FContent.Height := LContentHeight;

  if Assigned(FScrollBox) then
  begin
    FScrollBox.RealignContent;
    FScrollBox.ViewportPosition := PointF(0, 0);
  end;

  LDesiredCardHeight := FCard.Padding.Top + FHeader.Height + LContentHeight +
                        FButtonBar.Height + FCard.Padding.Bottom;
  if LDesiredCardHeight < LMinCardHeight then
    LDesiredCardHeight := LMinCardHeight;

  LMaxCardHeight := IfThen(Assigned(FParentForm) and (FParentForm.Height > 0),
                            Floor(FParentForm.Height * LMaxCardHeightRatio),
                            LDesiredCardHeight);
  if LMaxCardHeight < LMinCardHeight then
    LMaxCardHeight := LMinCardHeight;

  FCard.Height := IfThen(LDesiredCardHeight > LMaxCardHeight,
                          LMaxCardHeight, LDesiredCardHeight);
end;

procedure TDialog4DHostFMX.BackdropClick(Sender: TObject);
var
  LCancelIndex: Integer;
begin
  if not FCancelable then Exit;
  LCancelIndex := IndexOfFirstCancelableButton(FButtonSpecs);
  if LCancelIndex < 0 then Exit;
  FCloseReason := crBackdrop;
  CaptureTriggeredButtonFromIndex(LCancelIndex);
  CloseWithResult(FButtonSpecs[LCancelIndex].ModalResult);
end;

procedure TDialog4DHostFMX.BackdropTap(Sender: TObject; const Point: TPointF);
begin
  BackdropClick(Sender);
end;

procedure TDialog4DHostFMX.ButtonMouseDown(Sender: TObject; AButton: TMouseButton;
  AShift: TShiftState; X, Y: Single);
begin
  if Sender is TRectangle then
    TRectangle(Sender).Opacity := DefaultButtonPressedOpacity;
end;

procedure TDialog4DHostFMX.ButtonMouseUp(Sender: TObject; AButton: TMouseButton;
  AShift: TShiftState; X, Y: Single);
begin
  if Sender is TRectangle then
    TRectangle(Sender).Opacity := DefaultButtonNormalOpacity;
end;

function TDialog4DHostFMX.ButtonsAvailableWidth: Single;
begin
  if Assigned(FButtons) and (FButtons.Width > 0) then
    Exit(FButtons.Width);
  if Assigned(FButtonBar) and (FButtonBar.Width > 0) then
    Exit(FButtonBar.Width - (FButtonBar.Padding.Left + FButtonBar.Padding.Right));
  if Assigned(FCard) then
    Exit(FCard.Width - FCard.Padding.Left - FCard.Padding.Right -
         (FButtonBar.Padding.Left + FButtonBar.Padding.Right));
  Result := FTheme.DialogWidth;
end;

procedure TDialog4DHostFMX.ButtonClick(Sender: TObject);
var
  LButtonRect: TRectangle;
begin
  if not (Sender is TRectangle) then Exit;
  FCloseReason := crButton;
  LButtonRect  := TRectangle(Sender);
  CaptureTriggeredButtonFromMeta(LButtonRect.TagObject);
  CloseWithResult(TModalResult(LButtonRect.Tag));
end;

procedure TDialog4DHostFMX.ButtonTap(Sender: TObject; const Point: TPointF);
begin
  ButtonClick(Sender);
end;

procedure TDialog4DHostFMX.CloseWithResult(const AResult: TModalResult);
begin
  if (FState = dgsClosing) or (FState = dgsClosed) then Exit;
  if Assigned(FOverlay)  then FOverlay.HitTest  := False;
  if Assigned(FBackdrop) then FBackdrop.HitTest := False;
  if Assigned(FCard)     then FCard.HitTest     := False;
  FClosingResult := AResult;
  SafeEmitTelemetry(tkCloseRequested, FClosingResult, FCloseReason);
  AnimateClose;
end;

procedure TDialog4DHostFMX.AnimateOpen;
begin
  if FState <> dgsClosed then Exit;
  if Assigned(FAnimClose) then FAnimClose.Stop;
  FState := dgsOpening;
  FOverlay.Visible := True;
  FOverlay.HitTest := True;
  FOverlay.BringToFront;

{$IFDEF ANDROID}
  // Android: skip open animation to reduce touch-lifecycle timing issues.
  FOverlay.Opacity := 1;
  OnOpenFinished(nil);
{$ELSE}
  FOverlay.Opacity := 0;
  if Assigned(FAnimOpen) then FAnimOpen.Start;
{$ENDIF}
end;

procedure TDialog4DHostFMX.AnimateClose;
begin
  if (FState = dgsClosing) or (FState = dgsClosed) then Exit;
  if Assigned(FAnimOpen) then FAnimOpen.Stop;
  FState := dgsClosing;

{$IFDEF ANDROID}
  // Android: defer destruction to the main loop (see FinalizeCloseAsync).
  FOverlay.Opacity := 0;
  OnCloseFinished(nil);
{$ELSE}
  if Assigned(FAnimClose) then
  begin
    FAnimClose.StartValue := FOverlay.Opacity;
    FAnimClose.StopValue  := 0;
    FAnimClose.Start;
  end
  else
    OnCloseFinished(nil);
{$ENDIF}
end;

procedure TDialog4DHostFMX.OnOpenFinished(Sender: TObject);
begin
  if FState = dgsOpening then
    FState := dgsOpen;

  // Focus the overlay on all platforms.
  // Desktop: enables Enter/Esc keyboard navigation.
  // Android: enables OnKeyUp to receive vkHardwareBack.
  TryFocusOverlay;

  SafeEmitTelemetry(tkShowDisplayed, mrNone, crNone);
end;

procedure TDialog4DHostFMX.FinalizeCloseNow;
var
  LProc:   TDialog4DResultProc;
  LRes:    TModalResult;
  LReason: TDialog4DCloseReason;
begin
  if FFinalizing then Exit;
  FFinalizing := True;

  if FOwnerDestroying then
  begin
    SafeEmitTelemetry(tkClosed,             mrNone, crOwnerDestroying);
    SafeEmitTelemetry(tkCallbackSuppressed, mrNone, crOwnerDestroying);
    Cleanup;
    FState := dgsClosed;
    Exit;
  end;

  LProc   := FOnResult;
  LRes    := FClosingResult;
  LReason := FCloseReason; // must capture before Cleanup resets it to crNone

  SafeEmitTelemetry(tkClosed, LRes, LReason);
  Cleanup;
  FState := dgsClosed;

  if Assigned(LProc) then
  begin
    try
      LProc(LRes);
      SafeEmitTelemetry(tkCallbackInvoked, LRes, LReason);
    except
      SafeEmitTelemetry(tkCallbackInvoked, LRes, LReason);
    end;
  end
  else
    SafeEmitTelemetry(tkCallbackSuppressed, LRes, LReason);
end;

procedure TDialog4DHostFMX.FinalizeCloseAsync;
begin
  QueueOnMainThread(procedure begin FinalizeCloseNow; end);
end;

procedure TDialog4DHostFMX.OnCloseFinished(Sender: TObject);
begin
  if FState <> dgsClosing then Exit;
{$IFDEF ANDROID}
  // Android: always defer destruction to avoid destroying the visual tree
  // inline during touch/gesture processing.
  FinalizeCloseAsync;
{$ELSE}
  FinalizeCloseNow;
{$ENDIF}
end;

procedure TDialog4DHostFMX.Cleanup;
begin
  FOnResult        := nil;
  FCancelable      := False;
  FHasCancelButton := False;
  FClosingResult   := mrNone;
  FDialogType      := TMsgDlgType.mtCustom;
  FOpenTick        := 0;
  FCloseReason     := crNone;

  FTitleSnapshot         := '';
  FMessageLenSnapshot    := 0;
  FButtonsCountSnapshot  := 0;
  FDefaultResultSnapshot := mrNone;

  SetLength(FButtonSpecs, 0);
  ResetTriggeredButtonInfo;

  FHandlingResize    := False;
  FRebuildingButtons := False;
  FButtonLayoutMode  := blmHorizontal;

  if Assigned(FAnimOpen)  then begin FAnimOpen.Stop;  FAnimOpen.OnFinish  := nil; end;
  if Assigned(FAnimClose) then begin FAnimClose.Stop; FAnimClose.OnFinish := nil; end;

  if FOwnerDestroying then
  begin
    if Assigned(FOverlay) then
    begin
{$IF DEFINED(MSWINDOWS) OR DEFINED(MACOS)}
      FOverlay.OnKeyDown := nil;
{$ENDIF}
{$IFDEF ANDROID}
      FOverlay.OnKeyUp := nil;
{$ENDIF}
      FOverlay.OnResize := nil;
      FOverlay.HitTest  := False;
      FOverlay.Visible  := False;
      FOverlay.Opacity  := 0;
    end;
  end
  else
  begin
    if Assigned(FButtons) then ClearButtons;
    if Assigned(FOverlay) then
    begin
{$IF DEFINED(MSWINDOWS) OR DEFINED(MACOS)}
      FOverlay.OnKeyDown := nil;
{$ENDIF}
{$IFDEF ANDROID}
      FOverlay.OnKeyUp := nil;
{$ENDIF}
      FOverlay.OnResize := nil;
      FOverlay.HitTest  := False;
      FOverlay.Visible  := False;
      FOverlay.Opacity  := 0;
      FOverlay.Parent   := nil;
      FOverlay.DisposeOf;
    end;
  end;

  if not FOwnerDestroying then
  begin
    if Assigned(FFormHook) and (FFormHook is TDialog4DFormHook) then
      TDialog4DFormHook(FFormHook).Detach;
    FreeAndNil(FFormHook);
  end;

  FOverlay    := nil; FBackdrop   := nil; FCard       := nil; FHeader  := nil;
  FScrollBox  := nil; FContent    := nil;
  FIconWrap   := nil; FIconCircle := nil; FIconGlyph  := nil;
  FXBar1      := nil; FXBar2      := nil;
  FTitle      := nil; FMessage    := nil;
  FButtonBar  := nil; FButtons    := nil;
  FAnimOpen   := nil; FAnimClose  := nil;
  FParentForm := nil;
  FFinalizing := False;
end;

procedure TDialog4DHostFMX.ShowDialog(const AParent: TCommonCustomForm;
  const ATitle, AMessage: string;
  const AButtons: TArray<TDialog4DButtonConfiguration>;
  const ACancelable: Boolean; const AOnResult: TDialog4DResultProc;
  const ADlgType: TMsgDlgType);
begin
  if Assigned(FOverlay) or (FState <> dgsClosed) then
    raise Exception.Create('Dialog4D: a dialog is already active on this host.');
  if not Assigned(AParent) then
    raise Exception.Create('Dialog4D: parent form is required.');

  FDialogType           := ADlgType;
  FTitleSnapshot        := ATitle;
  FMessageLenSnapshot   := Length(AMessage);
  FButtonsCountSnapshot := Length(AButtons);
  FCloseReason          := crNone;
  FOpenTick             := TickMs;
  ResetTriggeredButtonInfo;

  EnsureUI(AParent);
  ApplyTheme;

  FCancelable := ACancelable;
  FOnResult   := AOnResult;

  ApplyIconForType(ADlgType);

  FTitle.Text    := ATitle;
  FTitle.Visible := (ATitle.Trim <> '');
  FMessage.Text  := AMessage;

  BuildButtons(AButtons);
  RecalcLayoutHeights;

  FOverlay.BringToFront;
  AnimateOpen;
end;

end.
