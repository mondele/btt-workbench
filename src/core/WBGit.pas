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

function GitAvailable: Boolean;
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

function GitExecutable: string;
begin
  Result := Trim(GetEnvironmentVariable('BTW_GIT'));
  if Result = '' then
    Result := ExeSearch({$IFDEF WINDOWS}'git.exe'{$ELSE}'git'{$ENDIF},
      GetEnvironmentVariable('PATH'));
end;

function GitAvailable: Boolean;
begin
  Result := GitExecutable <> '';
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
var
  V: string;
  Parts: TStringArray;
begin
  { "git version 2.43.0" (Windows adds ".windows.1") }
  V := Trim(RunGit(GetCurrentDir, ['--version']).Output);
  V := Copy(V, LastDelimiter(' ', V) + 1, MaxInt);
  Parts := V.Split(['.']);
  if Length(Parts) < 2 then
    Exit(False);
  Result := (StrToIntDef(Parts[0], 0) > Major) or
    ((StrToIntDef(Parts[0], 0) = Major) and (StrToIntDef(Parts[1], 0) >= Minor));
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
