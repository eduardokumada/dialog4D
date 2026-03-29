// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Eduardo Kumada
// https://github.com/eduardokumada/dialog4D

{*
  Dialog4D — Asynchronous dialog framework for Delphi FMX

  A lightweight, zero-dependency library that replaces FMX.DialogService with
  visually consistent, fully themeable dialogs across Windows, macOS, iOS and
  Android. Key features:

    * Per-form FIFO queue  — dialogs for the same form never overlap
    * Worker-thread await  — TDialog4DAwait blocks a background thread without
                             touching the main thread
    * Custom buttons       — arbitrary captions and TModalResult values
    * Structured telemetry — 7 lifecycle events with close-reason tracking
    * Theme snapshots      — configuration captured at call time, not at render

  Minimum Delphi version : 10.4 Sydney
  Platforms              : Windows . macOS . iOS . Android
  GetIt package          : Dialog4D
  Repository             : https://github.com/seuperfil/dialog4d
  License                : MIT - see LICENSE in the repository root

--------------------------------------------------------------------------------

  Unit   : Dialog4D.Types
  Purpose: Core type definitions - enums, records, interfaces and callbacks
           consumed by every other unit in the framework.

  Author        : Eduardo Kumada
  Created       : 2026-03-24
  Last modified : 2026-03-24
  Version       : 1.0.0

  Change log:
    1.0.0  2026-03-24  Initial release.
                       IDialog4DTextProvider - interface for button captions and
                         dialog titles; enables full i18n support.
                       TDialog4DTheme - visual configuration record with fields
                         for geometry, overlay, typography, buttons, surface
                         colors, accent colors, and default-button highlight.
                       TDialog4DTextAlign (dtaCenter/Leading/Trailing) -
                         controls horizontal alignment of the message body text.
                       TDialog4DButtonConfiguration - normalized button
                         descriptor consumed by the visual host; built from
                         either TMsgDlgBtn or TDialog4DCustomButton.
                       TDialog4DCustomButton - arbitrary-caption button with
                         Make, Default, Destructive and Cancel constructors.
                       TDialog4DResultProc - standard modal-result callback.
                       TDialog4DTelemetryKind - 7 lifecycle events
                         (ShowRequested, ShowDisplayed, CloseRequested, Closed,
                         CallbackInvoked, CallbackSuppressed, OwnerDestroying).
                       TDialog4DCloseReason - 7 close-reason values
                         (None, Button, Backdrop, KeyEsc, KeyEnter,
                         OwnerDestroying, Programmatic).
                       TDialog4DTelemetry - immutable snapshot safe to consume
                         after the dialog visual tree is destroyed.
                       TDialog4DTelemetryProc - telemetry sink callback.
*}

unit Dialog4D.Types;

interface

uses
  System.UITypes,
  System.SysUtils;

type
  /// <summary>
  ///   Callback invoked when a dialog finishes and produces a modal result.
  /// </summary>
  TDialog4DResultProc = reference to procedure(const AResult: TModalResult);

  /// <summary>
  ///   Abstraction responsible for providing localized/default button captions
  ///   and default titles for dialog types.
  /// </summary>
  IDialog4DTextProvider = interface
    ['{9D2F8E7A-0D3D-4A86-9B3E-6A9E4F2E1B11}']
    function ButtonText(const ABtn: TMsgDlgBtn): string;
    function TitleForType(const ADlgType: TMsgDlgType): string;
  end;

  /// <summary>
  ///   Horizontal alignment of the dialog message body text.
  /// </summary>
  /// <remarks>
  ///   dtaCenter  : centered text (default, suitable for short messages)
  ///   dtaLeading : left-aligned (recommended for messages longer than ~8
  ///                words or any text that breaks into more than one line)
  ///   dtaTrailing: right-aligned (RTL layouts or specific design needs)
  ///
  ///   The title is always centered regardless of this setting.
  /// </remarks>
  TDialog4DTextAlign = (
    dtaCenter,
    dtaLeading,
    dtaTrailing
  );

  /// <summary>
  ///   Lifecycle events emitted by Dialog4D telemetry.
  /// </summary>
  TDialog4DTelemetryKind = (
    tkShowRequested,
    tkShowDisplayed,
    tkCloseRequested,
    tkClosed,
    tkCallbackInvoked,
    tkCallbackSuppressed,
    tkOwnerDestroying
  );

  /// <summary>
  ///   Logical reason why a dialog was closed.
  /// </summary>
  /// <remarks>
  ///   crProgrammatic is set when the caller explicitly closes the dialog via
  ///   TDialog4D.CloseDialog.
  /// </remarks>
  TDialog4DCloseReason = (
    crNone,
    crButton,
    crBackdrop,
    crKeyEsc,
    crKeyEnter,
    crOwnerDestroying,
    crProgrammatic
  );

  /// <summary>
  ///   Immutable telemetry snapshot emitted during the dialog lifecycle.
  ///   Safe to consume even after the dialog visual tree has been destroyed.
  /// </summary>
  TDialog4DTelemetry = record
    Kind: TDialog4DTelemetryKind;

    DialogType:       TMsgDlgType;
    Title:            string;
    MessageLen:       Integer;

    ButtonsCount:     Integer;
    HasCancelButton:  Boolean;
    DefaultResult:    TModalResult;

    Result:           TModalResult;
    CloseReason:      TDialog4DCloseReason;

    ButtonKind:       TMsgDlgBtn;
    ButtonCaption:    string;
    ButtonWasDefault: Boolean;

    Tick:             UInt64;
    ElapsedMs:        UInt64;
    EventDateTime:    TDateTime;
  end;

  /// <summary>
  ///   Telemetry sink callback. Must be non-blocking and must never raise
  ///   exceptions that affect dialog flow.
  /// </summary>
  TDialog4DTelemetryProc = reference to procedure(const AData: TDialog4DTelemetry);

  /// <summary>
  ///   Visual and behavioral configuration snapshot for a Dialog4D instance.
  ///   Captured at request time so later global changes do not affect dialogs
  ///   that are already queued.
  /// </summary>
  TDialog4DTheme = record
  public
    { Geometry }
    DialogWidth:          Single;
    DialogMinHeight:      Single;
    DialogMaxHeightRatio: Single;
    ContentMinHeight:     Single;
    CornerRadius:         Single;

    { Overlay }
    OverlayOpacity: Single;
    OverlayColor:   TAlphaColor;

    { Typography }
    TitleFontSize:   Single;
    MessageFontSize: Single;
    /// <summary>
    ///   Horizontal alignment of the message body text.
    ///   Default: dtaCenter. Use dtaLeading for long or multi-line messages.
    ///   The title is always centered regardless of this setting.
    /// </summary>
    MessageTextAlign: TDialog4DTextAlign;

    { Buttons }
    ButtonHeight:   Single;
    ButtonFontSize: Single;

    ButtonNeutralFillColor:   TAlphaColor;
    ButtonNeutralTextColor:   TAlphaColor;
    ButtonNeutralBorderColor: TAlphaColor;

    { Surface / text colors }
    SurfaceColor:     TAlphaColor;
    TextTitleColor:   TAlphaColor;
    TextMessageColor: TAlphaColor;

    { Accent colors by semantic role }
    AccentInfoColor:    TAlphaColor;
    AccentWarningColor: TAlphaColor;
    AccentErrorColor:   TAlphaColor;
    AccentConfirmColor: TAlphaColor;
    AccentNeutralColor: TAlphaColor;

    { Semantics }
    TreatCloseAsCancel: Boolean;

    { Default button highlight }
    ShowDefaultButtonHighlight:      Boolean;
    DefaultButtonHighlightColor:     TAlphaColor;
    DefaultButtonHighlightThickness: Single;
    DefaultButtonHighlightOpacity:   Single;
    DefaultButtonHighlightInset:     Single;

    class function Default: TDialog4DTheme; static;
  end;

  /// <summary>
  ///   Defines a fully custom dialog button with an arbitrary caption and
  ///   any TModalResult value.
  /// </summary>
  /// <remarks>
  ///   Use this type with the TDialog4D.MessageDialogAsync overload that
  ///   accepts TArray&lt;TDialog4DCustomButton&gt; instead of TMsgDlgButtons.
  ///   Custom buttons bypass the TMsgDlgBtn / IDialog4DTextProvider pipeline
  ///   entirely — the Caption you provide is used exactly as given.
  ///
  ///   ModalResult values:
  ///   You may use any TModalResult value, including application-defined ones
  ///   above the standard range. The only reserved value is mrNone (0), which
  ///   Dialog4D uses internally to signal "no result". Using mrNone as a
  ///   button result is not supported and will be treated as an invalid button.
  ///
  ///   Cancel detection:
  ///   A button with ModalResult = mrCancel is treated as a cancel-like button
  ///   (backdrop tap, Esc key). If TreatCloseAsCancel is True in the theme,
  ///   mrClose is also treated as cancel.
  ///
  ///   Telemetry:
  ///   The ButtonKind field in TDialog4DTelemetry will show mbOK for all
  ///   custom buttons (it is a placeholder — TMsgDlgBtn has no custom value).
  ///   Use ButtonCaption to identify which button was clicked in telemetry.
  ///
  ///   Construction:
  ///   Use TDialog4DCustomButton.Make(...) or one of the convenience
  ///   shortcuts Default / Destructive / Cancel.
  ///
  ///   Example:
  ///     TDialog4D.MessageDialogAsync(
  ///       'Your session is about to expire.',
  ///       TMsgDlgType.mtWarning,
  ///       [
  ///         TDialog4DCustomButton.Make('Stay Logged In', mrOk,      True),
  ///         TDialog4DCustomButton.Make('Log Out Now',    mrCancel)
  ///       ],
  ///       procedure(const R: TModalResult)
  ///       begin
  ///         if R = mrOk then RenewSession;
  ///       end
  ///     );
  /// </remarks>
  TDialog4DCustomButton = record
    /// <summary>Text displayed on the button face.</summary>
    Caption: string;

    /// <summary>
    ///   Result delivered to OnResult when this button is clicked.
    ///   Must not be mrNone.
    /// </summary>
    ModalResult: TModalResult;

    /// <summary>
    ///   When True, this button is rendered as the primary action
    ///   (filled with AccentInfoColor) and is triggered by the Enter key
    ///   on desktop.
    ///   At most one button in the set should have IsDefault=True.
    ///   If none is True, the first valid button is promoted automatically.
    /// </summary>
    IsDefault: Boolean;

    /// <summary>
    ///   When True, this button is rendered as a destructive action
    ///   (filled with AccentErrorColor). Suitable for Delete, Remove,
    ///   Discard, etc.
    /// </summary>
    IsDestructive: Boolean;

    /// <summary>
    ///   Creates a TDialog4DCustomButton with all fields explicitly set.
    /// </summary>
    class function Make(
      const ACaption:       string;
      const AModalResult:   TModalResult;
      const AIsDefault:     Boolean = False;
      const AIsDestructive: Boolean = False
    ): TDialog4DCustomButton; static;

    /// <summary>
    ///   Shortcut for a default (primary) action button.
    ///   Equivalent to Make(ACaption, AModalResult, True, False).
    /// </summary>
    class function Default(
      const ACaption:     string;
      const AModalResult: TModalResult
    ): TDialog4DCustomButton; static;

    /// <summary>
    ///   Shortcut for a destructive action button.
    ///   Equivalent to Make(ACaption, AModalResult, False, True).
    /// </summary>
    class function Destructive(
      const ACaption:     string;
      const AModalResult: TModalResult
    ): TDialog4DCustomButton; static;

    /// <summary>
    ///   Shortcut for a cancel button (ModalResult = mrCancel).
    ///   Equivalent to Make(ACaption, mrCancel, False, False).
    ///   This button acts as the Esc / backdrop-tap target.
    /// </summary>
    class function Cancel(
      const ACaption: string
    ): TDialog4DCustomButton; static;
  end;

  /// <summary>
  ///   Normalized button configuration consumed by the visual host.
  ///   Built from either TMsgDlgBtn (standard path) or TDialog4DCustomButton
  ///   (custom path). The host does not distinguish between the two.
  /// </summary>
  TDialog4DButtonConfiguration = record
    /// <summary>
    ///   Standard button kind. For custom buttons this is mbOK (placeholder).
    ///   Use Caption to identify the button in telemetry when using custom
    ///   buttons.
    /// </summary>
    Btn:           TMsgDlgBtn;
    ModalResult:   TModalResult;
    Caption:       string;
    IsDefault:     Boolean;
    IsDestructive: Boolean;
  end;

implementation

{ TDialog4DTheme }

class function TDialog4DTheme.Default: TDialog4DTheme;
begin
  FillChar(Result, SizeOf(Result), 0);

  Result.DialogWidth          := 320;
  Result.DialogMinHeight      := 170;
  Result.DialogMaxHeightRatio := 0.85;
  Result.ContentMinHeight     := 50;
  Result.CornerRadius         := 14;

  Result.OverlayOpacity := 0.45;
  Result.OverlayColor   := $FF000000;

  Result.TitleFontSize    := 16;
  Result.MessageFontSize  := 14;
  Result.MessageTextAlign := dtaCenter;

  Result.ButtonHeight   := 44;
  Result.ButtonFontSize := 14;

  Result.ButtonNeutralFillColor   := $FFF3F3F3;
  Result.ButtonNeutralTextColor   := $FF2C2C2C;
  Result.ButtonNeutralBorderColor := $FFCECECE;

  Result.SurfaceColor     := TAlphaColorRec.White;
  Result.TextTitleColor   := $FF2C2C2C;
  Result.TextMessageColor := $FF848484;

  Result.AccentInfoColor    := $FF3085D6;
  Result.AccentWarningColor := $FFF3A867;
  Result.AccentErrorColor   := $FFE64D4D;
  Result.AccentConfirmColor := $FF9E9E9E;
  Result.AccentNeutralColor := $FFEFEFEF;

  Result.TreatCloseAsCancel := False;

  Result.ShowDefaultButtonHighlight      := True;
  Result.DefaultButtonHighlightColor     := TAlphaColorRec.White;
  Result.DefaultButtonHighlightThickness := 1;
  Result.DefaultButtonHighlightOpacity   := 0.95;
  Result.DefaultButtonHighlightInset     := 1;
end;

{ TDialog4DCustomButton }

class function TDialog4DCustomButton.Make(
  const ACaption:       string;
  const AModalResult:   TModalResult;
  const AIsDefault:     Boolean;
  const AIsDestructive: Boolean): TDialog4DCustomButton;
begin
  Result.Caption      := ACaption;
  Result.ModalResult  := AModalResult;
  Result.IsDefault    := AIsDefault;
  Result.IsDestructive := AIsDestructive;
end;

class function TDialog4DCustomButton.Default(
  const ACaption: string;
  const AModalResult: TModalResult): TDialog4DCustomButton;
begin
  Result := Make(ACaption, AModalResult, True, False);
end;

class function TDialog4DCustomButton.Destructive(
  const ACaption: string;
  const AModalResult: TModalResult): TDialog4DCustomButton;
begin
  Result := Make(ACaption, AModalResult, False, True);
end;

class function TDialog4DCustomButton.Cancel(
  const ACaption: string): TDialog4DCustomButton;
begin
  Result := Make(ACaption, mrCancel, False, False);
end;

end.

