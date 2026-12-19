unit TestSettings;

{$mode objfpc}{$H+}

(* Tests for the settings module and finding BTT-Writer's bundled sources.
   TestCore points WBSettings at a temp file, so the user's settings are
   never read or changed. *)

interface

procedure TestSettingsModule(const TempRoot: string);

implementation

uses
  Classes, SysUtils, {$IFDEF UNIX}BaseUnix,{$ENDIF} WBReporter, WBSettings, WBDataPaths, WBGit, TestUtil;

function Run(const Args: array of string; out Output: string): Integer;
var
  R: TWBListReporter;
  I: Integer;
begin
  Result := RunModule('settings', Args, R);
  Output := '';
  for I := 0 to R.Count - 1 do
    Output := Output + LevelName(R.Levels[I]) + ': ' + R.Texts[I] + #10;
  R.Free;
end;

{$IFDEF DARWIN}
{ macOS: /usr/bin/git is Apple's installer stub until the Command Line
  Tools are in; xcode-select -p says whether they are. Both are scripts
  here (AppleGitStub, XcodeSelect), so no Apple dialog ever opens. }
procedure TestCommandLineTools(const Root, Fake: string);
var
  Tool, Log, Version: string;
begin
  Tool := Root + 'xcode-select';
  Log := Root + 'xcode-select.log';
  DeleteFile(Log);
  AppleGitStub := Fake;
  XcodeSelect := Tool;
  try
    WriteFileText(Tool, '#!/bin/sh'#10'echo "$@" >> "' + Log + '"'#10 +
      'if [ "$1" = "-p" ]; then exit 2; fi'#10'exit 0'#10);
    FpChmod(Tool, &755);
    Check(CheckGit(Version) = gcNoCommandLineTools,
      'macOS: no Command Line Tools is reported as such');
    Check(Pos('xcode-select --install', GitCheckMessage(gcNoCommandLineTools, '')) > 0,
      '... and the message says how to install them');
    Check(ReadFileText(Log) = '-p'#10, '... asked xcode-select -p, without running the git stub');
    RequestCommandLineTools;
    Check(ReadFileText(Log) = '-p'#10'--install'#10,
      'macOS: the install button runs xcode-select --install');
    WriteFileText(Tool, '#!/bin/sh'#10'echo /Library/Developer/CommandLineTools'#10);
    Check((CheckGit(Version) = gcOK) and (Version = '2.39.5'),
      'macOS: with the Command Line Tools, their git is checked as usual');
    Check(Pos('Software Update', GitCheckMessage(gcOld, '2.30.0')) > 0,
      'macOS: an old git gets the advice to update the Command Line Tools');
  finally
    AppleGitStub := '/usr/bin/git';
    XcodeSelect := '/usr/bin/xcode-select';
  end;
end;
{$ENDIF}

procedure TestGitCheck(const Root: string);
var
  Output, Version: string;
  {$IFDEF UNIX}
  Fake: string;
  {$ENDIF}
begin
  Section('git check');
  Check(VersionAtLeast('2.38.0', 2, 38) and VersionAtLeast('2.56.1', 2, 38) and
    VersionAtLeast('3.0.0', 2, 38) and VersionAtLeast('2.38', 2, 38),
    'versions from 2.38 on are new enough');
  Check(not VersionAtLeast('2.33.0', 2, 38) and not VersionAtLeast('1.99.0', 2, 38) and
    not VersionAtLeast('', 2, 38) and not VersionAtLeast('2', 2, 38),
    'older or unreadable versions are not');

  Check(GitWarningOn, 'the git warning is on by default');
  Check(Run(['--hide-git-warning'], Output) = 0, '--hide-git-warning runs');
  Check(not GitWarningOn and (Pos('Git warning: hidden', Output) > 0),
    '... and turns the warning off');
  Check(Run(['--clear'], Output) = 0, '--clear runs');
  Check(not GitWarningOn, '--clear leaves the git warning as it is');
  Check(Run(['--show-git-warning'], Output) = 0, '--show-git-warning runs');
  Check(GitWarningOn and (Pos('Git warning: shown', Output) > 0), '... and turns it on again');
  Check(Run(['--show-git-warning', '--hide-git-warning'], Output) = 1,
    'both at once is refused');
  Check(GitWarningOn, '... and changes nothing');

  GitExecutableOverride := Root + 'no-such-git';
  try
    Check(CheckGit(Version) = gcMissing, 'a git that does not run counts as missing');
    Check(GitCheckMessage(gcMissing, '') <> '', '... with a message');
    {$IFDEF UNIX}
    Fake := Root + 'old-git';
    WriteFileText(Fake, '#!/bin/sh'#10'echo "git version 2.33.0.windows.2"'#10);
    FpChmod(Fake, &755);
    GitExecutableOverride := Fake;
    Check((CheckGit(Version) = gcOld) and (Version = '2.33.0'), 'git 2.33 is too old');
    Check(Pos('version 2.33.0', GitCheckMessage(gcOld, Version)) > 0,
      '... and the message names the version');
    Run([], Output);
    Check(Pos('warning: The Git BTT Workbench found', Output) > 0,
      'settings shows the warning about an old git');
    WriteFileText(Fake, '#!/bin/sh'#10'echo "git version 2.39.5 (Apple Git-154)"'#10);
    Check((CheckGit(Version) = gcOK) and (Version = '2.39.5'), 'Apple''s git 2.39 will do');
    {$ENDIF}
    {$IFDEF DARWIN}
    TestCommandLineTools(Root, Fake);
    {$ENDIF}
  finally
    GitExecutableOverride := '';
  end;
  {$IFNDEF WINDOWS}
  { Linux and macOS test machines have a current git (WBImport needs it). }
  Check(CheckGit(Version) = gcOK, 'this computer''s git is new enough (' + Version + ')');
  {$ENDIF}
end;

procedure TestSettingsModule(const TempRoot: string);
var
  Root, Linux, Mac, Sources, MacSources, Empty, Data, Output: string;
  EnvFree: Boolean;
begin
  Section('settings');
  Root := TempRoot + 'settings' + PathDelim;
  Linux := Root + 'btt-writer' + PathDelim;
  Sources := Linux + 'resources' + PathDelim + 'app' + PathDelim + 'src' + PathDelim +
    'index' + PathDelim + 'resource_containers' + PathDelim;
  ForceDirectories(Sources);
  WriteFileText(Sources + 'fr_tit_f10.tsrc', 'x');
  WriteFileText(Linux + 'BTT-Writer', 'program');
  Mac := Root + 'BTT-Writer.app' + PathDelim;
  MacSources := Mac + 'Contents' + PathDelim + 'resources' + PathDelim + 'app' + PathDelim +
    'src' + PathDelim + 'index' + PathDelim + 'resource_containers' + PathDelim;
  ForceDirectories(MacSources);
  WriteFileText(MacSources + 'en_tit_ulb.tsrc', 'x');
  Empty := Root + 'empty' + PathDelim;
  ForceDirectories(Empty);
  Data := Root + 'data' + PathDelim;
  ForceDirectories(Data);

  Check(BundledSourcesIn(Linux) = Sources, 'sources found from the install folder');
  Check(BundledSourcesIn(Linux + 'BTT-Writer') = Sources, '... from the program file');
  Check(BundledSourcesIn(Sources) = Sources, '... from the sources folder itself');
  Check(BundledSourcesIn(Linux + 'resources') = Sources, '... from resources/');
  Check(BundledSourcesIn(Mac) = MacSources, '... from a macOS .app');
  Check((BundledSourcesIn(Empty) = '') and (BundledSourcesIn(Root + 'nowhere') = ''),
    'nothing found where there are no .tsrc files');

  Check(Run(['--btt-writer', Empty], Output) = 1, 'a folder without sources is refused');
  Check((Pos('error: No BTT-Writer source texts', Output) > 0) and
    (GetSetting(SetBttWriterInstall) = ''), '... and nothing saved');
  Check(Run(['--data-dir', Root + 'nowhere'], Output) = 1, 'a missing data folder is refused');

  Check(Run(['--btt-writer', Linux + 'BTT-Writer', '--data-dir', Data], Output) = 0,
    'install and data folder saved');
  Check(GetSetting(SetBttWriterInstall) = Linux + 'BTT-Writer', '... install as given');
  Check(GetSetting(SetBttWriterData) = ExcludeTrailingPathDelimiter(Data), '... data folder');
  Check(Pos('warning: ' + ExcludeTrailingPathDelimiter(Data) + ' has no targetTranslations',
    Output) > 0, 'warns when the data folder has no targetTranslations');

  EnvFree := (GetEnvironmentVariable('BTW_BUNDLED_SOURCES') = '') and
    (GetEnvironmentVariable('BTT_WRITER_DATA') = '');
  if EnvFree then
  begin
    BundledSourcesOverride := '';
    Check(BundledSourcesPath = Sources, 'saved install used for bundled sources');
    Check(BttWriterDataPath = Data, 'saved data folder used');
    Check(TargetTranslationsPath = Data + 'targetTranslations' + PathDelim,
      '... and for targetTranslations');
    Run([], Output);
    Check((Pos('BTT-Writer data folder: ' + ExcludeTrailingPathDelimiter(Data) +
      ' (saved setting)', Output) > 0) and
      (Pos('source texts: ' + ExcludeTrailingPathDelimiter(Sources) +
      ' (saved setting, 1 source texts)', Output) > 0), 'settings shown with their origin');

    RenameFile(Sources + 'fr_tit_f10.tsrc', Sources + 'fr_tit_f10.gone');
    Run([], Output);
    Check(Pos('warning: The saved BTT-Writer location', Output) > 0,
      'a saved install that lost its sources is reported');
    RenameFile(Sources + 'fr_tit_f10.gone', Sources + 'fr_tit_f10.tsrc');
  end
  else
    WriteLn('  (skipped lookup checks: BTW_BUNDLED_SOURCES or BTT_WRITER_DATA is set)');

  Check(Run(['--clear'], Output) = 0, '--clear runs');
  Check((GetSetting(SetBttWriterInstall) = '') and (GetSetting(SetBttWriterData) = ''),
    '--clear forgets both settings');
  if EnvFree then
    Check(BttWriterDataPath = DefaultBttWriterDataPath, 'data folder back to the default');
  TestGitCheck(Root);
end;

end.
