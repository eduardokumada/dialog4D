// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Eduardo Kumada
// https://github.com/eduardokumada/dialog4D

{*
  Unit   : Dialog4D.TextProvider.Default
  Purpose: Built-in English implementation of IDialog4DTextProvider.
           Provides button captions (OK, Cancel, Yes, No ...) and default
           dialog titles (Information, Warning, Error, Confirmation) used
           when the caller does not supply an explicit title and no custom
           provider has been registered via TDialog4D.ConfigureTextProvider.
           Replace or complement this unit to add i18n support.

  Part of the Dialog4D framework - see Dialog4D.Types for the overview.

  Author        : Eduardo Kumada
  Created       : 2026-03-24
  Last modified : 2026-03-24
  Version       : 1.0

  Change log:
    1.0  2026-03-24  Initial release.
                     TDialog4DDefaultTextProvider - implements
                       IDialog4DTextProvider with English captions for all
                       12 TMsgDlgBtn values and titles for all 5 TMsgDlgType
                       values. Registered automatically as the global default
                       in TDialog4D class constructor; replaceable at any time
                       via TDialog4D.ConfigureTextProvider.
*}

unit Dialog4D.TextProvider.Default;
interface
uses
  System.UITypes,
  Dialog4D.Types;
type
  /// <summary>
  ///   Default English text provider used by Dialog4D when no custom
  ///   IDialog4DTextProvider is configured.
  /// </summary>
  /// <remarks>
  ///   Purpose of this unit:
  ///   - provide default captions for standard dialog buttons
  ///   - provide default titles for built-in dialog types
  ///
  ///   Design notes:
  ///   - mtCustom intentionally returns an empty title so the caller can
  ///     provide an explicit title or show no title at all
  ///   - this provider is deliberately simple and predictable, serving as
  ///     the baseline text behavior for Dialog4D
  /// </remarks>
  TDialog4DDefaultTextProvider = class(TInterfacedObject, IDialog4DTextProvider)
  public
    /// <summary>
    ///   Returns the default English caption for a standard dialog button.
    /// </summary>
    /// <param name="ABtn">
    ///   The dialog button kind (TMsgDlgBtn).
    /// </param>
    /// <returns>
    ///   The text string corresponding to the button. Returns 'Button' for
    ///   any value not explicitly covered.
    /// </returns>
    function ButtonText(const ABtn: TMsgDlgBtn): string;
    /// <summary>
    ///   Returns the default English title for a built-in dialog type.
    /// </summary>
    /// <param name="ADlgType">
    ///   The message dialog type (TMsgDlgType).
    /// </param>
    /// <returns>
    ///   The title text string. Returns an empty string for mtCustom and for
    ///   any unrecognized type.
    /// </returns>
    function TitleForType(const ADlgType: TMsgDlgType): string;
  end;
implementation
{ TDialog4DDefaultTextProvider }
function TDialog4DDefaultTextProvider.ButtonText(const ABtn: TMsgDlgBtn): string;
begin
  case ABtn of
    TMsgDlgBtn.mbOK:       Result := 'OK';
    TMsgDlgBtn.mbCancel:   Result := 'Cancel';
    TMsgDlgBtn.mbYes:      Result := 'Yes';
    TMsgDlgBtn.mbNo:       Result := 'No';
    TMsgDlgBtn.mbAbort:    Result := 'Abort';
    TMsgDlgBtn.mbRetry:    Result := 'Retry';
    TMsgDlgBtn.mbIgnore:   Result := 'Ignore';
    TMsgDlgBtn.mbAll:      Result := 'All';
    TMsgDlgBtn.mbNoToAll:  Result := 'No to All';
    TMsgDlgBtn.mbYesToAll: Result := 'Yes to All';
    TMsgDlgBtn.mbHelp:     Result := 'Help';
    TMsgDlgBtn.mbClose:    Result := 'Close';
  else
    // Defensive fallback for unexpected values.
    Result := 'Button';
  end;
end;
function TDialog4DDefaultTextProvider.TitleForType(const ADlgType: TMsgDlgType): string;
begin
  case ADlgType of
    TMsgDlgType.mtWarning:      Result := 'Warning';
    TMsgDlgType.mtError:        Result := 'Error';
    TMsgDlgType.mtInformation:  Result := 'Information';
    TMsgDlgType.mtConfirmation: Result := 'Confirmation';
    TMsgDlgType.mtCustom:       Result := '';
  else
    // Unknown type -> no default title.
    Result := '';
  end;
end;
end.
