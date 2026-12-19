unit WBGit;

{$mode objfpc}{$H+}

{ Runs the git command-line tool (BTT-Writer projects are git repos, and
  BTT-Writer itself needs git installed). No shell is involved: arguments
  go straight to the process, so paths with spaces or quotes are safe.

  LC_ALL=C keeps git's messages in English so callers can parse them;
  anything shown to a person is translated by the caller instead.

  A project's own .git/config and hooks can make git run commands (a
  project copied from someone else, or imported by BTT-Writer, may carry
  them). Every git command gets SafeGitArgs first: -c settings override the
  repository's, so fsmonitor, hooks, credential helpers and commit signing
  never run. Filter, diff and merge drivers have names of their own and
  cannot be switched off this way; GitRisks reports them instead. }

interface

uses
  Classes, SysUtils;

type
  TGitResult = record
    ExitCode: Integer;
    Output: string;      // stdout
    ErrorOutput: string; // stderr
  end;

const
  { git merge-tree --write-tree (WBImport's merge preflight) needs 2.38. }
  GitMinMajor = 2;
  GitMinMinor = 38;

type
  TGitCheck = (gcOK, gcMissing, gcOld,
    gcNoCommandLineTools);  // macOS: /usr/bin/git is only Apple's installer stub

{ The git that is run: BTW_GIT, then (Windows) the MinGit installed with
  Workbench in git\ beside the program, then git on PATH. '' if none. }
function GitExecutable: string;
{ Where GitExecutable came from: 'BTW_GIT', 'bundled' or 'PATH' ('' if none). }
function GitSource: string;
function GitAvailable: Boolean;
{ "2.43.0" from "git version 2.43.0[.windows.1]"; '' if git did not run. }
function GitVersion: string;
{ True if Version ("2.43.0") is at least Major.Minor. }
function VersionAtLeast(const Version: string; Major, Minor: Integer): Boolean;
{ Is there a git, and is it new enough? Version is what it says it is. }
function CheckGit(out Version: string): TGitCheck;
{ What is wrong and what to do about it, for this system; '' for gcOK. }
function GitCheckMessage(Check: TGitCheck; const Version: string): string;
{ The warning shown when CheckGit is not gcOK (GUI at start, CLI on
  stderr). On unless turned off: settings --hide-git-warning, or the
  GUI dialog's "Don't show this again". }
function GitWarningOn: Boolean;
procedure SetGitWarningOn(Value: Boolean);
var
  { Set by tests: the git to run, ahead of BTW_GIT. }
  GitExecutableOverride: string = '';

{$IFDEF DARWIN}
var
  { The git that is only Apple's installer stub until the Command Line
    Tools are installed, and the program that says whether they are. Tests
    point them at scripts of their own. }
  AppleGitStub: string = '/usr/bin/git';
  XcodeSelect: string = '/usr/bin/xcode-select';

{ Asks macOS to install the Command Line Tools (its own dialog). }
procedure RequestCommandLineTools;
{$ENDIF}
function RunGit(const WorkDir: string; const Args: array of string): TGitResult;
{ RunGit with extra NAME=value environment entries, e.g. git config passed
  as GIT_CONFIG_COUNT/KEY_n/VALUE_n so it stays out of the argument list
  (which other users of the machine can see) and out of .git/config. }
function RunGitEnv(const WorkDir: string; const Args, Env: array of string): TGitResult;
{ True if the installed git is at least Major.Minor. }
function GitAtLeast(Major, Minor: Integer): Boolean;
{ Stdout of a git command that must succeed, trimmed; raises on failure. }
function GitText(const WorkDir: string; const Args: array of string): string;
{ The -c settings put before every git command (see above). }
function SafeGitArgs: TStringArray;
{ Settings in Dir's .git/config, and hooks in .git/hooks, that can make git
  run a command: one 'key = value' or 'hooks/name' entry each. Read from the
  file, without following its includes (an include is itself reported). }
function GitRisks(const Dir: string): TStringArray;
{ S quoted for a Windows command line, as CommandLineToArgvW and the C
  runtime split it again: in double quotes when it holds a space, tab or
  quote or is empty, with backslashes doubled where they come before a
  quote. TProcess leaves an argument holding a quote as it is, but would
  pass 'touch "x"; false' unquoted and drop an empty argument. }
function QuoteWindowsArg(const S: string): string;

implementation

uses
  Process, Pipes, WBSettings;

function SafeGitArgs: TStringArray;
begin
  { A hooks folder that is never created: git finds no hooks there. It is
    in Workbench's own settings folder, so no other user can make it. }
  Result := ['-c', 'core.fsmonitor=false',
    '-c', 'core.hooksPath=' + ExtractFilePath(SettingsFile) + 'no-hooks',
    '-c', 'credential.helper=',      // empty: forget every helper
    '-c', 'commit.gpgSign=false', '-c', 'tag.gpgSign=false'];
end;

resourcestring
  rsGitMissingWindows = 'Git was not found. BTT Workbench comes with its own Git, in the ' +
    '"git" folder beside the program, and that folder is missing. Reinstall BTT Workbench.';
  rsGitMissingLinux = 'Git was not found. BTT Workbench needs Git %s or later to read, ' +
    'repair, download and upload projects. Install it with your package manager ' +
    '(for example: sudo apt install git).';
  rsGitMissingMac = 'Git was not found. BTT Workbench needs Git %s or later to read, ' +
    'repair, download and upload projects.';
  rsGitNoCommandLineTools = 'Git is not installed. BTT Workbench uses the Git in Apple''s ' +
    'Command Line Tools. To install them, run in Terminal: xcode-select --install';
  rsGitOld = 'The Git BTT Workbench found (%s, version %s) is older than %s. Projects ' +
    'still open and save, but downloads and imports that have to merge into an existing ' +
    'project will fail.';
  rsGitOldWindows = 'BTT Workbench comes with a newer Git, in the "git" folder beside ' +
    'the program. If BTW_GIT is set, clear it; otherwise reinstall BTT Workbench. ' +
    '(BTT-Writer''s own Git is not changed.)';
  rsGitOldLinux = 'Update git with your package manager. Ubuntu 22.04 and other older ' +
    'systems have an older git: the git-core PPA has a current one (sudo ' +
    'add-apt-repository ppa:git-core/ppa, then sudo apt install git).';
  rsGitOldMac = 'Update Apple''s Command Line Tools in System Settings > General > ' +
    'Software Update (or in Terminal: softwareupdate --list). If Xcode is selected ' +
    'instead (xcode-select -p), update Xcode.';

const
  GitSection = 'git';
  GitWarnKey = 'warn-old';

function BundledGit: string;
begin
  {$IFDEF WINDOWS}
  Result := ExtractFilePath(ParamStr(0)) + 'git\cmd\git.exe';
  if not FileExists(Result) then
    Result := '';
  {$ELSE}
  Result := '';
  {$ENDIF}
end;

function GitExecutable: string;
begin
  if GitExecutableOverride <> '' then
    Exit(GitExecutableOverride);
  Result := Trim(GetEnvironmentVariable('BTW_GIT'));
  if Result = '' then
    Result := BundledGit;
  if Result = '' then
    Result := ExeSearch({$IFDEF WINDOWS}'git.exe'{$ELSE}'git'{$ENDIF},
      GetEnvironmentVariable('PATH'));
end;

function GitSource: string;
begin
  if Trim(GetEnvironmentVariable('BTW_GIT')) <> '' then
    Result := 'BTW_GIT'
  else if BundledGit <> '' then
    Result := 'bundled'
  else if GitExecutable <> '' then
    Result := 'PATH'
  else
    Result := '';
end;

function GitAvailable: Boolean;
begin
  Result := GitExecutable <> '';
end;

function GitWarningOn: Boolean;
begin
  Result := GetSettingIn(GitSection, GitWarnKey) <> 'off';
end;

procedure SetGitWarningOn(Value: Boolean);
begin
  if Value then
    SetSettingIn(GitSection, GitWarnKey, '')
  else
    SetSettingIn(GitSection, GitWarnKey, 'off');
end;

{$IFDEF DARWIN}
function CommandLineToolsMissing: Boolean;
var
  Output: string;
begin
  { /usr/bin/git is a stub until the Command Line Tools (or Xcode) are
    installed; running it pops up Apple's installer, so ask xcode-select. }
  Result := (GitExecutable = AppleGitStub) and
    not RunCommand(XcodeSelect, ['-p'], Output, [poNoConsole]);
end;

procedure RequestCommandLineTools;
var
  Output: string;
begin
  RunCommand(XcodeSelect, ['--install'], Output, [poNoConsole]);
end;
{$ENDIF}

function VersionAtLeast(const Version: string; Major, Minor: Integer): Boolean;
var
  Parts: TStringArray;
begin
  Parts := Version.Split(['.']);
  if Length(Parts) < 2 then
    Exit(False);
  Result := (StrToIntDef(Parts[0], 0) > Major) or
    ((StrToIntDef(Parts[0], 0) = Major) and (StrToIntDef(Parts[1], 0) >= Minor));
end;

function GitVersion: string;
var
  R: TGitResult;
  V: string;
  Parts: TStringArray;
begin
  Result := '';
  R := RunGit(GetCurrentDir, ['--version']);
  if R.ExitCode <> 0 then
    Exit;
  { "git version 2.43.0" (Windows adds ".windows.1", Apple " (Apple Git-146)") }
  V := Trim(R.Output);
  if Copy(V, 1, 12) <> 'git version ' then
    Exit;
  V := Copy(V, 13, MaxInt);
  if Pos(' ', V) > 0 then
    SetLength(V, Pos(' ', V) - 1);
  Parts := V.Split(['.']);
  if Length(Parts) >= 3 then
    Result := Parts[0] + '.' + Parts[1] + '.' + Parts[2]
  else
    Result := V;
end;

function CheckGit(out Version: string): TGitCheck;
begin
  Version := '';
  {$IFDEF DARWIN}
  if CommandLineToolsMissing then
    Exit(gcNoCommandLineTools);
  {$ENDIF}
  if not GitAvailable then
    Exit(gcMissing);
  Version := GitVersion;
  if Version = '' then
    Result := gcMissing
  else if VersionAtLeast(Version, GitMinMajor, GitMinMinor) then
    Result := gcOK
  else
    Result := gcOld;
end;

function GitCheckMessage(Check: TGitCheck; const Version: string): string;
var
  Min: string;
begin
  Min := IntToStr(GitMinMajor) + '.' + IntToStr(GitMinMinor);
  case Check of
    gcMissing:
      Result := {$IF DEFINED(WINDOWS)}rsGitMissingWindows
        {$ELSEIF DEFINED(DARWIN)}Format(rsGitMissingMac, [Min]) + ' ' + rsGitNoCommandLineTools
        {$ELSE}Format(rsGitMissingLinux, [Min]){$ENDIF};
    gcNoCommandLineTools:
      Result := rsGitNoCommandLineTools;
    gcOld:
      Result := Format(rsGitOld, [GitExecutable, Version, Min]) + LineEnding + LineEnding +
        {$IF DEFINED(WINDOWS)}rsGitOldWindows{$ELSEIF DEFINED(DARWIN)}rsGitOldMac
        {$ELSE}rsGitOldLinux{$ENDIF};
  else
    Result := '';
  end;
end;

function ReadAll(Stream: TInputPipeStream; Into: TStream): Boolean;
var
  Buf: array[0..4095] of Byte;
  N: LongInt;
begin
  Result := False;
  while Stream.NumBytesAvailable > 0 do
  begin
    N := Stream.Read(Buf, SizeOf(Buf));
    if N <= 0 then
      Break;
    Into.WriteBuffer(Buf, N);
    Result := True;
  end;
end;

function RunGit(const WorkDir: string; const Args: array of string): TGitResult;
begin
  Result := RunGitEnv(WorkDir, Args, []);
end;

function QuoteWindowsArg(const S: string): string;
var
  C: Char;
  Slashes: Integer;
begin
  if (S <> '') and (LastDelimiter(' '#9'"', S) = 0) then
    Exit(S);
  Result := '"';
  Slashes := 0;
  for C in S do
    case C of
      '\':
        begin
          Inc(Slashes);
          Result := Result + C;
        end;
      '"':
        begin
          Result := Result + StringOfChar('\', Slashes + 1) + C;
          Slashes := 0;
        end;
    else
      Result := Result + C;
      Slashes := 0;
    end;
  Result := Result + StringOfChar('\', Slashes) + '"';
end;

function GitAtLeast(Major, Minor: Integer): Boolean;
begin
  Result := VersionAtLeast(GitVersion, Major, Minor);
end;

function RunGitEnv(const WorkDir: string; const Args, Env: array of string): TGitResult;
var
  P: TProcess;
  OutS, ErrS: TStringStream;
  A: string;
  I: Integer;
begin
  Result.ExitCode := -1;
  Result.Output := '';
  Result.ErrorOutput := '';
  if not GitAvailable then
  begin
    Result.ErrorOutput := 'git not found';
    Exit;
  end;
  { Windows refuses to start a process in a missing folder and TProcess
    raises; fail as git -C would instead, on every system. }
  if (WorkDir <> '') and not DirectoryExists(WorkDir) then
  begin
    Result.ErrorOutput := 'fatal: cannot change to ''' + WorkDir + ''': No such file or directory';
    Exit;
  end;
  P := TProcess.Create(nil);
  OutS := TStringStream.Create('');
  ErrS := TStringStream.Create('');
  try
    P.Executable := GitExecutable;
    P.CurrentDirectory := WorkDir;
    for A in SafeGitArgs do
      P.Parameters.Add({$IFDEF WINDOWS}QuoteWindowsArg(A){$ELSE}A{$ENDIF});
    for A in Args do
      P.Parameters.Add({$IFDEF WINDOWS}QuoteWindowsArg(A){$ELSE}A{$ENDIF});
    for I := 0 to GetEnvironmentVariableCount - 1 do
      P.Environment.Add(GetEnvironmentString(I));
    P.Environment.Values['LC_ALL'] := 'C';
    P.Environment.Values['GIT_TERMINAL_PROMPT'] := '0';
    for A in Env do
      P.Environment.Values[Copy(A, 1, Pos('=', A) - 1)] := Copy(A, Pos('=', A) + 1, MaxInt);
    P.Options := [poUsePipes, poNoConsole];
    P.ShowWindow := swoHIDE;
    try
      P.Execute;
    except
      on E: EProcess do
      begin
        Result.ErrorOutput := E.Message;
        Exit;
      end;
    end;
    { Drain both pipes while running so a chatty git cannot block. }
    while P.Running do
      if not (ReadAll(P.Output, OutS) or ReadAll(P.Stderr, ErrS)) then
        Sleep(5);
    ReadAll(P.Output, OutS);
    ReadAll(P.Stderr, ErrS);
    Result.ExitCode := P.ExitCode;   // ExitStatus is the raw wait status (1 -> 256)
    Result.Output := OutS.DataString;
    Result.ErrorOutput := ErrS.DataString;
  finally
    ErrS.Free;
    OutS.Free;
    P.Free;
  end;
end;

function GitText(const WorkDir: string; const Args: array of string): string;
var
  R: TGitResult;
begin
  R := RunGit(WorkDir, Args);
  if R.ExitCode <> 0 then
    raise Exception.CreateFmt('git %s failed (%d): %s',
      [Args[0], R.ExitCode, Trim(R.ErrorOutput)]);
  Result := Trim(R.Output);
end;

{ Config keys (lower case, as git config --list prints them) that name a
  command git can run while Workbench or BTT-Writer use the project, or
  pull settings in from elsewhere. }
function IsRiskyKey(const Key, Value: string): Boolean;
var
  Last: string;
begin
  Last := Copy(Key, LastDelimiter('.', Key) + 1, MaxInt);
  if Key = 'core.fsmonitor' then   // true/false: git's own daemon or none
    Exit(Pos('|' + LowerCase(Value) + '|', '||true|false|yes|no|on|off|1|0|') = 0);
  Result :=
    (Key = 'core.hookspath') or (Key = 'core.sshcommand') or
    (Key = 'core.askpass') or (Key = 'core.gitproxy') or
    (Key = 'core.alternaterefscommand') or
    (Key = 'diff.external') or (Key = 'gpg.program') or
    (Key = 'uploadpack.packobjectshook') or (Key = 'include.path') or
    (Copy(Key, 1, 10) = 'includeif.') or
    (Copy(Key, 1, 11) = 'credential.') and (Last = 'helper') or
    (Copy(Key, 1, 7) = 'filter.') and ((Last = 'clean') or (Last = 'smudge') or (Last = 'process')) or
    (Copy(Key, 1, 5) = 'diff.') and ((Last = 'textconv') or (Last = 'command')) or
    (Copy(Key, 1, 6) = 'merge.') and (Last = 'driver') or
    (Copy(Key, 1, 4) = 'gpg.') and (Last = 'program') or
    (Copy(Key, 1, 7) = 'remote.') and ((Last = 'uploadpack') or (Last = 'receivepack'));
end;

function GitRisks(const Dir: string): TStringArray;
var
  GitDir, Line, Key, Value: string;
  Lines: TStringArray;
  SR: TSearchRec;
  P: Integer;
begin
  Result := nil;
  GitDir := IncludeTrailingPathDelimiter(Dir) + '.git' + PathDelim;
  if FileExists(GitDir + 'config') then
  begin
    { --file reads no include files; run from Dir's parent so git looks at
      no repository of its own }
    Lines := RunGit(ExtractFilePath(ExcludeTrailingPathDelimiter(Dir)),
      ['config', '--file', GitDir + 'config', '--list', '-z']).Output.Split([#0]);
    { -z: entries end with NUL, the key ends with a newline, so a value
      with line breaks in it cannot pass for another key }
    for Line in Lines do
    begin
      P := Pos(#10, Line);
      if P = 0 then
        P := Length(Line) + 1;    // a key with no value
      Key := LowerCase(Copy(Line, 1, P - 1));
      Value := Copy(Line, P + 1, MaxInt);
      if (Key <> '') and IsRiskyKey(Key, Trim(Value)) then
        Result := Concat(Result, [Copy(Line, 1, P - 1) + ' = ' +
          StringReplace(Value, #10, ' ', [rfReplaceAll])]);
    end;
  end;
  if FindFirst(GitDir + 'hooks' + PathDelim + AllFilesMask, faAnyFile, SR) = 0 then
  try
    repeat
      if (SR.Name <> '.') and (SR.Name <> '..') and
         not SameText(ExtractFileExt(SR.Name), '.sample') then
        Result := Concat(Result, ['hooks/' + SR.Name]);
    until FindNext(SR) <> 0;
  finally
    FindClose(SR);
  end;
end;

end.
