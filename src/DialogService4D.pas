// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Eduardo Kumada
// https://github.com/eduardokumada/dialog4D

{*
  Unit   : DialogService4D
  Purpose: Migration facade over Dialog4D. Provides a TDialogService-style
           surface so existing codebases can adopt Dialog4D with minimal
           changes: replace FMX.DialogService with DialogService4D in the
           uses clause and TDialogService. with TDialogService4D.
           Also exposes CloseDialog, which has no equivalent in
           FMX.DialogService.

  Part of the Dialog4D framework - see Dialog4D.Types for the overview.

  Author        : Eduardo Kumada
  Created       : 2026-03-24
  Last modified : 2026-03-24
  Version       : 1.0.0

  Change log:
    1.0.0  2026-03-24  Initial release.
                       TDialogService4DOnClose - callback alias matching the
                         TDialogService signature for drop-in migration.
                       MessageDialogAsync - standard (TMsgDlgButtons) and custom
                         button overloads; thin wrappers over TDialog4D.
                       CloseDialog - programmatic close passthrough to
                         TDialog4D; not available in FMX.DialogService.
*}

unit DialogService4D;

interface

uses
  System.UITypes,
  FMX.Forms,
  Dialog4D.Types;

type
  TDialogService4DOnClose = reference to procedure(const AResult: TModalResult);

  /// <summary>
  ///   Lightweight adapter facade over Dialog4D.
  ///   Reduces migration friction when moving from FMX.DialogService.
  /// </summary>
  TDialogService4D = class
  public

    {===============================================}
    {== Standard button overload (TMsgDlgButtons) ==}
    {===============================================}

    /// <summary>
    ///   Shows a dialog using standard TMsgDlgBtn buttons.
    ///   Drop-in replacement for TDialogService.MessageDialog.
    /// </summary>
    class procedure MessageDialogAsync(
      const AMessage:       string;
      const ADialogType:    TMsgDlgType;
      const AButtons:       TMsgDlgButtons;
      const ADefaultButton: TMsgDlgBtn;
      const AOnClose:       TDialogService4DOnClose;
      const ATitle:         string = '';
      const AParent:        TCommonCustomForm = nil;
      const ACancelable:    Boolean = True
    ); overload; static;

    {============================================================}
    {== Custom button overload (TArray<TDialog4DCustomButton>) ==}
    {============================================================}

    /// <summary>
    ///   Shows a dialog using fully custom buttons.
    ///   Forwards to TDialog4D.MessageDialogAsync(TArray&lt;TDialog4DCustomButton&gt;).
    /// </summary>
    /// <remarks>
    ///   Example:
    ///     TDialogService4D.MessageDialogAsync(
    ///       'Do you want to save before closing?',
    ///       TMsgDlgType.mtConfirmation,
    ///       [
    ///         TDialog4DCustomButton.Default('Save and Close', mrYes),
    ///         TDialog4DCustomButton.Make('Close Without Saving', mrNo),
    ///         TDialog4DCustomButton.Cancel('Cancel')
    ///       ],
    ///       procedure(const R: TModalResult)
    ///       begin
    ///         case R of
    ///           mrYes: SaveAndClose;
    ///           mrNo:  CloseWithoutSaving;
    ///         end;
    ///       end
    ///     );
    /// </remarks>
    class procedure MessageDialogAsync(
      const AMessage:    string;
      const ADialogType: TMsgDlgType;
      const AButtons:    TArray<TDialog4DCustomButton>;
      const AOnClose:    TDialogService4DOnClose;
      const ATitle:      string = '';
      const AParent:     TCommonCustomForm = nil;
      const ACancelable: Boolean = True
    ); overload; static;

    {========================}
    {== Programmatic close ==}
    {========================}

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
  Dialog4D;

class procedure TDialogService4D.MessageDialogAsync(
  const AMessage:       string;
  const ADialogType:    TMsgDlgType;
  const AButtons:       TMsgDlgButtons;
  const ADefaultButton: TMsgDlgBtn;
  const AOnClose:       TDialogService4DOnClose;
  const ATitle:         string;
  const AParent:        TCommonCustomForm;
  const ACancelable:    Boolean);
begin
  TDialog4D.MessageDialogAsync(
    AMessage, ADialogType, AButtons, ADefaultButton,
    procedure(const R: TModalResult)
    begin
      if Assigned(AOnClose) then AOnClose(R);
    end,
    ATitle, AParent, ACancelable);
end;

class procedure TDialogService4D.MessageDialogAsync(
  const AMessage:    string;
  const ADialogType: TMsgDlgType;
  const AButtons:    TArray<TDialog4DCustomButton>;
  const AOnClose:    TDialogService4DOnClose;
  const ATitle:      string;
  const AParent:     TCommonCustomForm;
  const ACancelable: Boolean);
begin
  TDialog4D.MessageDialogAsync(
    AMessage, ADialogType, AButtons,
    procedure(const R: TModalResult)
    begin
      if Assigned(AOnClose) then AOnClose(R);
    end,
    ATitle, AParent, ACancelable);
end;

class procedure TDialogService4D.CloseDialog(const AForm: TCommonCustomForm;
  const AResult: TModalResult);
begin
  TDialog4D.CloseDialog(AForm, AResult);
end;

end.
