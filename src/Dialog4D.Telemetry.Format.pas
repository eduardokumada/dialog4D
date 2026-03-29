// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Eduardo Kumada
// https://github.com/eduardokumada/dialog4D

{*
  Unit   : Dialog4D.Telemetry.Format
  Purpose: Formatting helpers for TDialog4DTelemetry records. Converts
           telemetry snapshots to human-readable strings suitable for logging,
           debug output or console display. Not required at runtime unless
           the application uses the built-in text formatters.

  Part of the Dialog4D framework - see Dialog4D.Types for the overview.

  Author        : Eduardo Kumada
  Created       : 2026-03-24
  Last modified : 2026-03-24
  Version       : 1.0

  Change log:
    1.0  2026-03-24  Initial release.
                     TelemetryKindToStr - converts TDialog4DTelemetryKind to
                       a short uppercase label (e.g. SHOW_REQUESTED).
                     CloseReasonToStr - converts TDialog4DCloseReason to a
                       short label (e.g. KEY_ESC, PROGRAMMATIC).
                     ModalResultToText - converts TModalResult to a readable
                       name for standard values (mrOk, mrCancel ...) or
                       Custom(N) for application-defined values above mrClose.
                     FormatTelemetry - formats a full TDialog4DTelemetry record
                       as a single multi-field string ready for log output.
*}

unit Dialog4D.Telemetry.Format;
interface
uses
  System.SysUtils,
  System.UITypes,
  Dialog4D.Types;
type
  /// <summary>
  ///   Utility formatter for Dialog4D telemetry data.
  /// </summary>
  /// <remarks>
  ///   Purpose of this unit:
  ///   - convert telemetry enums into readable text
  ///   - provide a stable single-line textual representation for telemetry events
  ///
  ///   Design notes:
  ///   - formatting is intentionally simple and log-friendly
  ///   - when a title is not explicitly present in telemetry, an optional
  ///     text provider may supply a fallback title for better readability
  /// </remarks>
  TDialog4DTelemetryFormat = class
  public
    /// <summary>
    ///   Converts a telemetry kind (TDialog4DTelemetryKind) into readable text.
    /// </summary>
    class function TelemetryKindToText(const K: TDialog4DTelemetryKind): string; static;
    /// <summary>
    ///   Converts a close reason (TDialog4DCloseReason) into readable text.
    /// </summary>
    class function CloseReasonToText(const R: TDialog4DCloseReason): string; static;
    /// <summary>
    ///   Converts a dialog type (TMsgDlgType) into readable text.
    /// </summary>
    class function MsgDlgTypeToText(const T: TMsgDlgType): string; static;
    /// <summary>
    ///   Converts a modal result (TModalResult) into readable text.
    /// </summary>
    /// <remarks>
    ///   Standard Delphi modal result constants (mrNone..mrClose) are
    ///   mapped to their symbolic names. Any other value is formatted as
    ///   Custom(N) where N is the raw integer — this includes application-
    ///   defined results regardless of their numeric range.
    /// </remarks>
    class function ModalResultToText(const R: TModalResult): string; static;
    /// <summary>
    ///   Converts a dialog button kind (TMsgDlgBtn) into readable text.
    /// </summary>
    class function MsgDlgBtnToText(const B: TMsgDlgBtn): string; static;
    /// <summary>
    ///   Formats a telemetry record as a single-line text entry suitable for logs.
    /// </summary>
    /// <param name="D">
    ///   Telemetry record to format.
    /// </param>
    /// <param name="AProvider">
    ///   Optional text provider used to resolve fallback titles.
    /// </param>
    /// <returns>
    ///   A formatted string containing the event data.
    /// </returns>
    class function FormatTelemetry(
      const D: TDialog4DTelemetry;
      const AProvider: IDialog4DTextProvider = nil): string; static;
  end;
implementation
class function TDialog4DTelemetryFormat.TelemetryKindToText(
  const K: TDialog4DTelemetryKind): string;
begin
  case K of
    tkShowRequested:      Result := 'ShowRequested';
    tkShowDisplayed:      Result := 'ShowDisplayed';
    tkCloseRequested:     Result := 'CloseRequested';
    tkClosed:             Result := 'Closed';
    tkCallbackInvoked:    Result := 'CallbackInvoked';
    tkCallbackSuppressed: Result := 'CallbackSuppressed';
    tkOwnerDestroying:    Result := 'OwnerDestroying';
  else
    Result := 'Unknown';
  end;
end;
class function TDialog4DTelemetryFormat.CloseReasonToText(
  const R: TDialog4DCloseReason): string;
begin
  case R of
    crNone:            Result := 'None';
    crButton:          Result := 'Button';
    crBackdrop:        Result := 'Backdrop';
    crKeyEsc:          Result := 'KeyEsc';
    crKeyEnter:        Result := 'KeyEnter';
    crOwnerDestroying: Result := 'OwnerDestroying';
    crProgrammatic:    Result := 'Programmatic';
  else
    Result := 'Unknown';
  end;
end;
class function TDialog4DTelemetryFormat.MsgDlgTypeToText(
  const T: TMsgDlgType): string;
begin
  case T of
    TMsgDlgType.mtWarning:      Result := 'Warning';
    TMsgDlgType.mtError:        Result := 'Error';
    TMsgDlgType.mtInformation:  Result := 'Information';
    TMsgDlgType.mtConfirmation: Result := 'Confirmation';
    TMsgDlgType.mtCustom:       Result := 'Custom';
  else
    Result := 'Unknown';
  end;
end;
class function TDialog4DTelemetryFormat.ModalResultToText(
  const R: TModalResult): string;
begin
  // Standard Delphi modal result constants are mapped to symbolic names.
  // Any value not in this set is an application-defined result and is
  // formatted as Custom(N) regardless of its numeric range.
  // (The previous implementation used >= 100 as a threshold, which caused
  //  values such as 9-99 to appear as Unknown(N) in logs.)
  case R of
    mrNone:     Exit('None');
    mrOk:       Exit('OK');
    mrCancel:   Exit('Cancel');
    mrYes:      Exit('Yes');
    mrNo:       Exit('No');
    mrAbort:    Exit('Abort');
    mrRetry:    Exit('Retry');
    mrIgnore:   Exit('Ignore');
    mrAll:      Exit('All');
    mrNoToAll:  Exit('NoToAll');
    mrYesToAll: Exit('YesToAll');
    mrHelp:     Exit('Help');
    mrClose:    Exit('Close');
  end;
  Result := 'Custom(' + IntToStr(Ord(R)) + ')';
end;
class function TDialog4DTelemetryFormat.MsgDlgBtnToText(
  const B: TMsgDlgBtn): string;
begin
  case B of
    TMsgDlgBtn.mbOK:       Result := 'OK';
    TMsgDlgBtn.mbCancel:   Result := 'Cancel';
    TMsgDlgBtn.mbYes:      Result := 'Yes';
    TMsgDlgBtn.mbNo:       Result := 'No';
    TMsgDlgBtn.mbAbort:    Result := 'Abort';
    TMsgDlgBtn.mbRetry:    Result := 'Retry';
    TMsgDlgBtn.mbIgnore:   Result := 'Ignore';
    TMsgDlgBtn.mbAll:      Result := 'All';
    TMsgDlgBtn.mbNoToAll:  Result := 'NoToAll';
    TMsgDlgBtn.mbYesToAll: Result := 'YesToAll';
    TMsgDlgBtn.mbHelp:     Result := 'Help';
    TMsgDlgBtn.mbClose:    Result := 'Close';
  else
    Result := 'Unknown';
  end;
end;
class function TDialog4DTelemetryFormat.FormatTelemetry(
  const D: TDialog4DTelemetry;
  const AProvider: IDialog4DTextProvider): string;
var
  LTitle: string;
  LButtonCaption: string;
  LEventText: string;
begin
  LTitle := D.Title;
  if (LTitle.Trim = '') and Assigned(AProvider) then
    LTitle := AProvider.TitleForType(D.DialogType);
  LButtonCaption := D.ButtonCaption;
  if LButtonCaption.Trim = '' then
    LButtonCaption := '-';
  if D.EventDateTime > 0 then
    LEventText := FormatDateTime('hh:nn:ss.zzz', D.EventDateTime)
  else
    LEventText := FormatDateTime('hh:nn:ss.zzz', Now);
  Result :=
    LEventText                                                   + '  ' +
    TelemetryKindToText(D.Kind)                                  +
    '  Type='          + MsgDlgTypeToText(D.DialogType)          +
    '  Reason='        + CloseReasonToText(D.CloseReason)        +
    '  Result='        + ModalResultToText(D.Result)             +
    '  Default='       + ModalResultToText(D.DefaultResult)      +
    '  Cancel='        + BoolToStr(D.HasCancelButton, True)      +
    '  Buttons='       + IntToStr(D.ButtonsCount)                +
    '  Len='           + IntToStr(D.MessageLen)                  +
    '  ButtonKind='    + MsgDlgBtnToText(D.ButtonKind)           +
    '  ButtonCaption=' + '"' + LButtonCaption + '"'              +
    '  ButtonDefault=' + BoolToStr(D.ButtonWasDefault, True)     +
    '  ElapsedMs='     + D.ElapsedMs.ToString                    +
    '  Title='         + '"' + LTitle + '"';
end;
end.
