unit WBGitWarning;

{$mode objfpc}{$H+}

{ The warning shown when Workbench starts and git is missing or older than
  2.38 (WBGit.CheckGit). It has a "Don't show this again" box, which turns
  the warning off as settings --hide-git-warning does. On macOS, when the
  Command Line Tools are missing, it also offers to install them. Built in
  code, like the main window. }

interface

uses
  Classes, SysUtils, Forms, Controls, StdCtrls, ExtCtrls, Graphics, WBGit;

{ Checks git and shows the warning if needed and not turned off. }
procedure WarnAboutGitIfNeeded(Owner: TCustomForm);

implementation

resourcestring
  rsTitle = 'Git';
  rsDontShow = 'Don''t show this again';
  rsOK = 'OK';
  rsInstallTools = 'Install Command Line Tools';
  rsSettingsHint = 'The warning can be turned on again in Settings (Show the Git warning).';

type
  TGitWarningForm = class(TForm)
  private
    procedure InstallClick(Sender: TObject);
  end;

procedure TGitWarningForm.InstallClick(Sender: TObject);
begin
  {$IFDEF DARWIN}
  RequestCommandLineTools;
  {$ENDIF}
  ModalResult := mrOK;
end;

procedure ShowGitWarning(Owner: TCustomForm; Check: TGitCheck; const Version: string);
var
  F: TGitWarningForm;
  Msg, Hint: TLabel;
  DontShow: TCheckBox;
  Buttons: TPanel;
  OK, Install: TButton;
begin
  F := TGitWarningForm.CreateNew(Owner, 1);
  try
    F.Caption := rsTitle;
    F.BorderStyle := bsDialog;
    F.Position := poOwnerFormCenter;
    F.BiDiMode := Owner.BiDiMode;
    F.Width := 520;
    F.AutoSize := True;
    F.ChildSizing.LeftRightSpacing := 16;
    F.ChildSizing.TopBottomSpacing := 12;

    Msg := TLabel.Create(F);
    Msg.Parent := F;
    Msg.Align := alTop;
    Msg.WordWrap := True;
    Msg.AutoSize := True;
    Msg.Constraints.MinWidth := 480;
    Msg.Constraints.MaxWidth := 480;
    Msg.Caption := GitCheckMessage(Check, Version);

    DontShow := TCheckBox.Create(F);
    DontShow.Parent := F;
    DontShow.Align := alTop;
    DontShow.Top := 1000;
    DontShow.BorderSpacing.Top := 12;
    DontShow.Caption := rsDontShow;

    Hint := TLabel.Create(F);
    Hint.Parent := F;
    Hint.Align := alTop;
    Hint.Top := 2000;
    Hint.WordWrap := True;
    Hint.AutoSize := True;
    Hint.Constraints.MaxWidth := 480;
    Hint.Font.Color := clGrayText;
    Hint.Caption := rsSettingsHint;

    Buttons := TPanel.Create(F);
    Buttons.Parent := F;
    Buttons.Align := alTop;
    Buttons.Top := 3000;
    Buttons.BevelOuter := bvNone;
    Buttons.ParentColor := True;
    Buttons.AutoSize := True;
    Buttons.BorderSpacing.Top := 12;

    OK := TButton.Create(F);
    OK.Parent := Buttons;
    OK.Align := alRight;
    OK.AutoSize := True;
    OK.Caption := rsOK;
    OK.ModalResult := mrOK;
    OK.Default := True;
    OK.Cancel := True;

    {$IFDEF DARWIN}
    if Check in [gcNoCommandLineTools, gcMissing] then
    begin
      Install := TButton.Create(F);
      Install.Parent := Buttons;
      Install.Align := alRight;
      Install.Left := 0;
      Install.AutoSize := True;
      Install.BorderSpacing.Right := 8;
      Install.Caption := rsInstallTools;
      Install.OnClick := @F.InstallClick;
    end;
    {$ELSE}
    Install := nil;
    if Install <> nil then;
    {$ENDIF}

    F.ShowModal;
    if DontShow.Checked then
      SetGitWarningOn(False);
  finally
    F.Free;
  end;
end;

procedure WarnAboutGitIfNeeded(Owner: TCustomForm);
var
  Check: TGitCheck;
  Version: string;
begin
  if not GitWarningOn then
    Exit;
  Check := CheckGit(Version);
  if Check <> gcOK then
    ShowGitWarning(Owner, Check, Version);
end;

end.
