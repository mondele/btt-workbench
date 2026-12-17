unit WBImport;

{$mode objfpc}{$H+}

(* Bringing a copy of a project (from a .tstudio package, or later a WACS
   repo) into targetTranslations: place it if new, else check and merge or
   overwrite, as BTT-Writer Desktop 1.6.0 does. Shared by the modules that
   import. See ModTStudioImport for the BTT-Writer rules followed:
   project format 8 (v6 and v7 upgraded), branch master, merge by commit hash with
   Desktop-readable conflict markers committed, overwrite keeping a backup,
   and a preflight (git merge-tree in a throwaway shared bare clone) that
   never touches the existing project. With Simulate, a check of several
   incoming copies runs each against a scratch copy of the project as the
   earlier ones would leave it. *)

interface

uses
  Classes, SysUtils, fpjson, WBGit, WBReporter, WBSources;

const
  ProjectManifestVersion = 8;

type
  TMergeKind = (mkUpToDate, mkFastForward, mkClean, mkConflicts);

  TPreflight = record
    Kind: TMergeKind;
    Unrelated: Boolean;
    ConflictPaths: TStringArray;
  end;

  TImportContext = record
    SourceLabel: string;  // what is being imported, for messages and commits
    TargetDir: string;
    WorkRoot: string;     // this copy's scratch folder (preflight clones)
    SimRoot: string;      // check of several copies: projects as imported so far
    BackupRoot: string;
    OnExisting: string;   // stop, merge, overwrite
    OnConflict: string;   // merge that would conflict: 'skip' it, else commit markers
    FromServer: Boolean;  // a WACS repo, not a package (wording only)
    DryRun: Boolean;
    Simulate: Boolean;    // DryRun with more than one incoming copy
    Reporter: TWBReporter;
  end;

{ Non-empty trimmed lines. }
function Lines(const Text: string): TStringArray;
function IsDirty(const RepoDir: string): Boolean;
function IsRepo(const Dir: string): Boolean;
{ git add --all and commit, with a fallback identity if none is set. }
function CommitAll(const RepoDir, Message: string): Boolean;
function RunGitCommitting(const RepoDir: string; const Args: array of string): TGitResult;
type
  { What Desktop's migrateV6 moves in a project marked format version 6. }
  TV6Layout = record
    TitleFolder: Boolean;  // 00/, the book title, which version 7 calls front/
    LastChapter: string;   // highest numbered chapter folder, '00' if none
    ChapterEnd: Boolean;   // <LastChapter>/00.txt, filed under the chapter's
                           // last chunk from version 7 on
  end;

function V6Layout(const Dir: string): TV6Layout;
{ False: nothing to move, only the number is old. BTT-Writer Desktop before
  1.6.0 marked every new project (USFM imports too) as version 6. }
function IsOldV6Layout(const Layout: TV6Layout): Boolean;
{ Desktop 1.6.0 migrateV6 on the project copy at Dir: moves 00/ to front/
  and <last chapter>/00.txt to that chapter's last chunk in en_<book>_ulb,
  renames them in finished_chunks, and bumps the version to 7. Does nothing
  unless the version is 6. Where Desktop would overwrite a file with
  different text, or the source chunking is missing (Sources may be nil
  when ChapterEnd is False), it reports an error, changes nothing and
  returns False. }
function MigrateV6(const Dir: string; Manifest: TJSONObject;
  Sources: TSourceLibrary; R: TWBReporter): Boolean;
function MigrateV7(Manifest: TJSONObject): Boolean;
function MergeManifests(Local, Imported: TJSONObject;
  const Conflicted: TStringArray): TJSONObject;
function AnalyzeMerge(const LocalDir, ImportedDir, ScratchDir: string;
  out Info: TPreflight; out ErrorMsg: string): Boolean;
procedure ReportConflicts(const Info: TPreflight; const LocalDir: string;
  LocalManifest: TJSONObject; Reporter: TWBReporter);
function DoMerge(const Ctx: TImportContext; const LocalDir, ImportedDir: string;
  var LocalManifest: TJSONObject; ImportedManifest: TJSONObject): Integer;
function DoOverwrite(const Ctx: TImportContext; const LocalDir, ImportedDir: string): Integer;
{ The project folder Src (a git repo with manifest.json, ours to change)
  into Ctx.TargetDir. EntryPath names it in messages. 0 OK, 1 failed. }
function ImportProject(const Ctx: TImportContext; const Src, EntryPath: string): Integer;
{ Scratch session folder and backup folder next to the projects folder, on
  the same disk, so moving a project into place is a rename. }
function ImportSessionRoot(const TargetDir: string): string;
function ImportBackupRoot(const TargetDir: string): string;
{ Moves a project on git branch main to master, the only branch BTT-Writer
  uses (gitnative.js: git init -b master, pull and push master by name).
  Refuses when both exist; reports other branches and a detached HEAD.
  True if it was moved, or would be with DryRun. }
function FixBranch(const Dir: string; DryRun: Boolean; R: TWBReporter): Boolean;
{ Rebuilds what a project's .git folder has lost when its history is still
  there: HEAD, config and the index (a copy that left out the loose files
  at the top of .git: git no longer sees a repository there, though every
  commit is intact). HEAD is pointed at master (else main, else the only
  branch), config gets git's defaults, the index is rebuilt from the last
  commit (git reset; the files are not touched). Kept only if git fsck then
  finds the history whole. True if repaired, or it would be with DryRun. }
function RepairGitFolder(const Dir: string; DryRun: Boolean; R: TWBReporter): Boolean;
{ Makes the git folders of an unpacked package safe to run git in, before
  any git command runs there. A package's .git/config can name commands
  git runs by itself (core.fsmonitor on git status, hooks on commit, and
  more), so in every .git folder under Root only HEAD, objects, refs,
  packed-refs, index, logs and shallow are kept (no object alternates), and
  config is rewritten as git's defaults plus the three settings BTT-Writer
  writes: user.name, user.email and core.autocrlf. False (reported) if
  Root holds a .git that is not a folder: a "gitdir:" file can point git at
  any repository on the computer. }
function CleanPackageGit(const Root: string; R: TWBReporter): Boolean;

implementation

uses
  WBJson, WBFiles, WBProject, WBDataPaths;

resourcestring
  rsGitNotFolder = 'The package holds a .git that is not a folder (%s); git ' +
    'could be pointed at another repository. Nothing was imported.';
  rsBranchRenamed = 'The git branch was main; moved it to master, the only ' +
    'branch BTT-Writer uses.';
  rsBranchWouldRename = 'The git branch is main, but BTT-Writer only uses ' +
    'master; it would be moved to master (dry run).';
  rsBranchBoth = 'The project is on git branch main, and a master branch ' +
    'exists too; not changed. BTT-Writer only uses master, so merge main into ' +
    'master by hand.';
  rsBranchOther = 'The git branch is %s, not master; BTT-Writer only uses master.';
  rsDetached = 'git is not on any branch (detached HEAD); BTT-Writer only uses master.';
  rsBranchFailed = 'Could not move the git branch from main to master: %s';
  rsGitLost = 'The .git folder has lost %s, though its history is there (branch %s, ' +
    'last commit %s).';
  rsGitWouldRepair = 'Run rebuilds them; the history and the files are not changed.';
  rsGitRepaired = 'Rebuilt them: git sees the project again, with its history; the ' +
    'files were not changed.';
  rsGitStillDirty = 'Files that differ from the last commit (BTT-Writer will commit ' +
    'them): %d.';
  rsGitRepairFailed = 'Could not rebuild them (%s); left as it was.';
  rsGitNoBranch = 'The .git folder has no HEAD and no branch to point it at, so ' +
    'it cannot be rebuilt here.';
  rsBadEntryPath = 'Project entry has an unsafe or missing path: "%s". Skipped.';
  rsNoProjectManifest = '%s has no manifest.json. Skipped.';
  rsBadProjectManifest = '%s: manifest.json could not be read (%s). Skipped.';
  rsOldProjectVersion = '%s is an older project format (version %s). Import it ' +
    'with BTT-Writer, which can upgrade it. Skipped.';
  rsMigratedV7 = 'Upgraded the project format from version 7 to 8, as BTT-Writer does.';
  rsMigratedV6Number = 'Upgraded the project format from version 6 to 8. Only ' +
    'the number was old: BTT-Writer before 1.6.0 marked new projects as version 6.';
  rsMigratedV6 = 'Upgraded the project format from version 6 to 8, as BTT-Writer does.';
  rsV6MovedTitle = 'Moved the book title from 00/ to front/.';
  rsV6MovedEnd = 'Moved %s/00.txt to %s/%s.txt, the chapter''s last chunk in %s.';
  rsV6NoSource = 'Version 6 keeps the end of the last chapter in %s/00.txt; ' +
    'BTT-Writer files it under that chapter''s last chunk in %s, which is ' +
    'neither downloaded nor bundled with BTT-Writer (or has no chapter %s). ' +
    'Import it with BTT-Writer. Skipped.';
  rsV6Clash = 'Upgrading from version 6 would put %s over %s, which has ' +
    'different text (BTT-Writer would overwrite it). Compare them by hand, or ' +
    'import it with BTT-Writer. Skipped.';
  rsV6MoveFailed = 'Could not move %s to %s. Skipped.';
  rsV6TitleFolders = 'The version 6 title folder 00/ has folders in it, which ' +
    'BTT-Writer does not expect. Look at it by hand, or import it with ' +
    'BTT-Writer. Skipped.';
  rsRenamedBranch = 'Renamed the package''s branch "%s" to "master", which BTT-Writer expects.';
  rsNewProjectVersion = '%s uses a newer project format (version %s) than this ' +
    'tool knows. Skipped.';
  rsNoGitRepo = '%s has no git history in the package. Skipped.';
  rsProject = 'Project %s: %s, %s (last change %s).';
  rsPackageDirty = 'The package had uncommitted changes; they were committed in ' +
    'the temporary copy.';
  rsNewProject = 'New project: will be added as %s.';
  rsAdded = 'Imported %s.';
  rsExists = 'A project named %s already exists.';
  rsLocalNotRepo = 'The existing %s is not a git repository, so it cannot be ' +
    'merged. Use overwrite (the old copy is backed up) or fix it first.';
  rsLocalMidMerge = 'The existing %s has an unfinished merge. Finish or abort ' +
    'it in BTT-Writer first. Nothing changed.';
  rsLocalDirty = 'The existing project has uncommitted changes. A merge will ' +
    'commit them first; the conflict list below does not include them.';
  rsUpToDate = 'The existing project already contains everything in the ' +
    'package. Nothing to import.';
  rsFastForward = 'The package only adds newer work to the existing project. ' +
    'A merge will have no conflicts.';
  rsCleanMerge = 'Both copies have changes. A merge will combine them with ' +
    'no conflicts.';
  rsUnrelated = 'The two copies were started separately (no shared history), ' +
    'so every chunk that differs will conflict.';
  rsConflictCount = 'A merge would leave %d chunk(s) in conflict, to be ' +
    'resolved in BTT-Writer: %s';
  rsConflictFiles = 'Other files in conflict: %s';
  rsReopened = 'These finished chunks would be marked unfinished again: %s';
  rsManifestMerged = 'manifest.json differs; it is merged automatically ' +
    '(translators and finished chunks are combined).';
  rsChooseAction = 'To import it, choose merge or overwrite.';
  rsStopped = '%s already exists. Choose merge or overwrite to import it. ' +
    'Nothing changed.';
  rsPreflightFailed = 'Could not check the merge: %s';
  rsSnapshot = 'Committed uncommitted changes in the existing project first.';
  rsMerged = 'Merged into %s.';
  rsMergedConflicts = 'Merged into %s with %d chunk(s) in conflict. Open the ' +
    'project in BTT-Writer to choose between the versions.';
  rsMergeFailed = 'Merge failed: %s. The existing project was left as it was.';
  rsBackedUp = 'The existing project was moved to %s.';
  rsOverwritten = 'Replaced %s with the imported copy.';
  rsMoveFailed = 'Could not move %s to %s. Nothing changed.';
  rsExistsEarlier = '%s is also in an earlier package; checking against that ' +
    'result.';
  rsStacked = 'These chunks already have an unresolved conflict, so the ' +
    'conflicts will stack. BTT-Writer will offer every version to choose ' +
    'from: %s';
  rsRenamedBranchRepo = 'Renamed the downloaded branch "%s" to "master", which ' +
    'BTT-Writer expects.';
  rsNoGitRepoRepo = '%s has no git history on the server. Skipped.';
  rsRepoDirty = 'The downloaded copy had uncommitted changes; they were ' +
    'committed in the temporary copy.';
  rsUpToDateRepo = 'The existing project already contains everything in the ' +
    'server copy. Nothing to download.';
  rsFastForwardRepo = 'The server copy only adds newer work to the existing ' +
    'project. A merge will have no conflicts.';
  rsExistsEarlierRepo = '%s is also in an earlier repo; checking against that result.';
  rsSimulateFailedRepo = 'Could not simulate downloading %s; checks of later ' +
    'repos for this project may be incomplete.';
  rsWouldSkipConflicts = '%s would not be merged, because it would leave ' +
    'conflicts and conflicts are set to skip.';
  rsSkippedConflicts = '%s was not merged, because it would leave conflicts ' +
    '(conflicts are set to skip). The existing project was not changed.';
  rsSimulateFailed = 'Could not simulate importing %s; checks of later ' +
    'packages for this project may be incomplete.';

const
  WorkbenchIdentity: array[0..3] of string =
    ('-c', 'user.name=BTT Workbench', '-c', 'user.email=btt-workbench@localhost');

{ --- small helpers --- }

function JoinNames(const Items: TStringArray): string;
begin
  Result := String.Join(', ', Items);
end;

{ Package or server wording. }
function Pick(const Ctx: TImportContext; const ForPackage, ForRepo: string): string;
begin
  if Ctx.FromServer then
    Result := ForRepo
  else
    Result := ForPackage;
end;

function Lines(const Text: string): TStringArray;
var
  L: string;
begin
  Result := nil;
  for L in Text.Split([#10]) do
    if Trim(L) <> '' then
      Result := Concat(Result, [Trim(L)]);
end;

{ Local manifest as base; translators and finished_chunks are the union
  (local order first); conflicted chunks are removed from finished_chunks.
  Same rules as Desktop's gitnative.merge. }
const
  { A typed array: a bare ['a', 'bb'] literal in for-in becomes fixed-length
    short strings sized to the first item, truncating the rest. }
  MergedLists: array[0..1] of string = ('translators', 'finished_chunks');

function MergeManifests(Local, Imported: TJSONObject;
  const Conflicted: TStringArray): TJSONObject;
var
  Key, S: string;
  Merged: TStringArray;
  Arr: TJSONArray;
begin
  Result := TJSONObject(Local.Clone);
  for Key in MergedLists do
  begin
    Merged := StringsOf(Local.Find(Key));
    for S in StringsOf(Imported.Find(Key)) do
      if not Contains(Merged, S) then
        Merged := Concat(Merged, [S]);
    Arr := TJSONArray.Create;
    for S in Merged do
      if (Key <> 'finished_chunks') or not Contains(Conflicted, S) then
        Arr.Add(S);
    if Result.IndexOfName(Key) >= 0 then
      Result.Elements[Key] := Arr     // in place: keeps the key order
    else
      Result.Add(Key, Arr);
  end;
end;

function CommitDate(const RepoDir: string): string;
var
  R: TGitResult;
begin
  R := RunGit(RepoDir, ['log', '-1', '--format=%cs']);
  Result := Trim(R.Output);
  if Result = '' then
    Result := '?';
end;

function HasIdentity(const RepoDir: string): Boolean;
begin
  Result := Trim(RunGit(RepoDir, ['config', 'user.email']).Output) <> '';
end;

{ git <identity if missing> <Args>: commits must not fail just because
  this machine has no git user configured. }
function RunGitCommitting(const RepoDir: string; const Args: array of string): TGitResult;
var
  All: array of string;
  I, N: Integer;
begin
  All := nil;
  if not HasIdentity(RepoDir) then
    for I := 0 to High(WorkbenchIdentity) do
      All := Concat(All, [WorkbenchIdentity[I]]);
  N := Length(All);
  SetLength(All, N + Length(Args));
  for I := 0 to High(Args) do
    All[N + I] := Args[I];
  Result := RunGit(RepoDir, All);
end;

function IsDirty(const RepoDir: string): Boolean;
begin
  Result := Trim(RunGit(RepoDir, ['status', '--porcelain']).Output) <> '';
end;

function IsRepo(const Dir: string): Boolean;
begin
  Result := DirectoryExists(Dir + PathDelim + '.git') and
    (RunGit(Dir, ['rev-parse', '--verify', 'HEAD']).ExitCode = 0);
end;

function CommitAll(const RepoDir, Message: string): Boolean;
var
  R: TGitResult;
begin
  R := RunGit(RepoDir, ['add', '--all']);
  if R.ExitCode <> 0 then
    Exit(False);
  { git status can list a file whose line ends alone changed (core.autocrlf,
    the Git for Windows default: a CRLF checkout rewritten with LF), yet add
    stages nothing for it. Nothing staged is nothing to commit, not a failure. }
  if RunGit(RepoDir, ['diff', '--cached', '--quiet']).ExitCode = 0 then
    Exit(True);
  R := RunGitCommitting(RepoDir, ['commit', '-q', '-m', Message]);
  Result := R.ExitCode = 0;
end;

function IsChapterName(const Name: string): Boolean;
var
  C: Char;
begin
  if Name = '' then
    Exit(False);
  for C in Name do
    if not (C in ['0'..'9']) then
      Exit(False);
  Result := StrToIntDef(Name, 0) > 0;
end;

function V6Layout(const Dir: string): TV6Layout;
var
  SR: TSearchRec;
  Base: string;
begin
  Result := Default(TV6Layout);
  Result.LastChapter := '00';
  Base := IncludeTrailingPathDelimiter(Dir);
  if FindFirst(Base + AllFilesMask, faDirectory, SR) = 0 then
  try
    repeat
      if (SR.Attr and faDirectory) = 0 then
        Continue;
      if SR.Name = '00' then
        Result.TitleFolder := True
      else if IsChapterName(SR.Name) and
              (StrToInt(SR.Name) > StrToIntDef(Result.LastChapter, 0)) then
        Result.LastChapter := SR.Name;
    until FindNext(SR) <> 0;
  finally
    FindClose(SR);
  end;
  Result.ChapterEnd := FileExists(Base + Result.LastChapter + PathDelim + '00.txt');
end;

function IsOldV6Layout(const Layout: TV6Layout): Boolean;
begin
  Result := Layout.TitleFolder or Layout.ChapterEnd;
end;

function FileBytes(const FileName: string): RawByteString;
var
  F: TFileStream;
begin
  Result := '';
  F := TFileStream.Create(FileName, fmOpenRead or fmShareDenyNone);
  try
    SetLength(Result, F.Size);
    if F.Size > 0 then
      F.ReadBuffer(Result[1], F.Size);
  finally
    F.Free;
  end;
end;

{ True if Dest is missing or holds the same bytes as Source: moving Source
  there loses nothing. }
function SafeToMove(const Source, Dest: string): Boolean;
begin
  Result := not FileExists(Dest) or (FileBytes(Source) = FileBytes(Dest));
end;

{ Moves Source to Dest, which SafeToMove allowed. }
function MoveOver(const Source, Dest: string): Boolean;
begin
  if FileExists(Dest) then
    Result := DeleteFile(Source)
  else
    Result := RenameFile(Source, Dest);
end;

{ Highest numbered chunk of Chapter in a source, as migrateV6 picks it
  (starting from '01'); '' if the source has no such chapter. }
function LastSourceChunk(Src: TSourceChunking; const Chapter: string): string;
var
  C: TSourceChunk;
begin
  Result := '';
  for C in Src.Chunks do
    if StrToIntDef(C.Chapter, -1) = StrToIntDef(Chapter, -2) then
    begin
      if Result = '' then
        Result := '01';
      if StrToIntDef(C.Chunk, 0) > StrToIntDef(Result, 0) then
        Result := C.Chunk;
    end;
end;

{ migrateV6's finished_chunks edit: OldId out, NewId in at the start or
  the end (not twice). }
procedure RenameFinished(Manifest: TJSONObject; const OldId, NewId: string;
  AtStart: Boolean);
var
  Data: TJSONData;
  Arr: TJSONArray;
  I, Found: Integer;
begin
  Data := Manifest.Find('finished_chunks');
  if not (Data is TJSONArray) then
    Exit;
  Arr := TJSONArray(Data);
  Found := -1;
  for I := 0 to Arr.Count - 1 do
    if (Arr.Items[I].JSONType = jtString) and (Arr.Strings[I] = OldId) then
    begin
      Found := I;
      Break;
    end;
  if Found < 0 then
    Exit;
  Arr.Delete(Found);
  for I := 0 to Arr.Count - 1 do
    if (Arr.Items[I].JSONType = jtString) and (Arr.Strings[I] = NewId) then
      Exit;
  if AtStart then
    Arr.Insert(0, TJSONString.Create(NewId))
  else
    Arr.Add(NewId);
end;

function MigrateV6(const Dir: string; Manifest: TJSONObject;
  Sources: TSourceLibrary; R: TWBReporter): Boolean;
var
  Layout: TV6Layout;
  Base, TitleDir, FrontDir, Container, Chunk, EndFrom, EndTo: string;
  Src: TSourceChunking;
  Titles: TStringList;
  SR: TSearchRec;
  Name: string;
begin
  Result := True;
  if StrToIntDef(StrField(Manifest, 'package_version'), 0) <> 6 then
    Exit;
  Base := IncludeTrailingPathDelimiter(Dir);
  Layout := V6Layout(Dir);
  TitleDir := Base + '00' + PathDelim;
  FrontDir := Base + 'front' + PathDelim;
  Titles := TStringList.Create;
  try
    { Check everything first, so a refusal leaves the copy as it was. }
    if Layout.ChapterEnd then
    begin
      Container := 'en_' + StrField(Manifest, 'project.id') + '_ulb';
      Src := nil;
      if Sources <> nil then
        Src := Sources.Find(Container);
      Chunk := '';
      if Src <> nil then
        Chunk := LastSourceChunk(Src, Layout.LastChapter);
      if Chunk = '' then
      begin
        R.Error(Format(rsV6NoSource, [Layout.LastChapter, Container, Layout.LastChapter]));
        Exit(False);
      end;
      EndFrom := Base + Layout.LastChapter + PathDelim + '00.txt';
      EndTo := Base + Layout.LastChapter + PathDelim + Chunk + '.txt';
      if not SafeToMove(EndFrom, EndTo) then
      begin
        R.Error(Format(rsV6Clash, [Layout.LastChapter + '/00.txt',
          Layout.LastChapter + '/' + Chunk + '.txt']));
        Exit(False);
      end;
    end;
    if Layout.TitleFolder then
    begin
      if FindFirst(TitleDir + AllFilesMask, faAnyFile or faDirectory, SR) = 0 then
      try
        repeat
          if (SR.Name = '.') or (SR.Name = '..') then
            Continue;
          if (SR.Attr and faDirectory) <> 0 then
          begin
            R.Error(rsV6TitleFolders);
            Exit(False);
          end;
          Titles.Add(SR.Name);
        until FindNext(SR) <> 0;
      finally
        FindClose(SR);
      end;
      for Name in Titles do
        if not SafeToMove(TitleDir + Name, FrontDir + Name) then
        begin
          R.Error(Format(rsV6Clash, ['00/' + Name, 'front/' + Name]));
          Exit(False);
        end;
    end;

    if Layout.ChapterEnd then
    begin
      if not MoveOver(EndFrom, EndTo) then
      begin
        R.Error(Format(rsV6MoveFailed, [EndFrom, EndTo]));
        Exit(False);
      end;
      RenameFinished(Manifest, Layout.LastChapter + '-00',
        Layout.LastChapter + '-' + Chunk, False);
      R.Info(Format(rsV6MovedEnd, [Layout.LastChapter, Layout.LastChapter, Chunk,
        Container]));
    end;
    if Layout.TitleFolder then
    begin
      ForceDirectories(FrontDir);
      for Name in Titles do
        if not MoveOver(TitleDir + Name, FrontDir + Name) then
        begin
          R.Error(Format(rsV6MoveFailed, [TitleDir + Name, FrontDir + Name]));
          Exit(False);
        end;
      RemoveDir(TitleDir);
      RenameFinished(Manifest, '00-title', 'front-title', True);
      R.Info(rsV6MovedTitle);
    end;
    if IsOldV6Layout(Layout) then
      R.Info(rsMigratedV6)
    else
      R.Info(rsMigratedV6Number);
    Manifest.Integers['package_version'] := 7;
  finally
    Titles.Free;
  end;
end;

{ Desktop 1.6.0 migrateV7 (migrator.js): fill resource.name, default
  source_translations, bump to 8. Returns True if it changed anything. }
function MigrateV7(Manifest: TJSONObject): Boolean;
var
  Res: TJSONData;
  Id, Name: string;
begin
  Result := False;
  if StrToIntDef(StrField(Manifest, 'package_version'), 0) <> 7 then
    Exit;
  if Manifest.Find('source_translations') = nil then
    Manifest.Add('source_translations', TJSONObject.Create);
  Res := Manifest.Find('resource');
  if Res is TJSONObject then
  begin
    Id := TJSONObject(Res).Get('id', '');
    Name := TJSONObject(Res).Get('name', '');
    if Name = '' then
    begin
      if Id = 'reg' then Name := 'Regular'
      else if (Id = 'ulb') or (Id = 'udb') then Name := 'Unlocked Literal Bible'
      else if Id = 'obs' then Name := 'Open Bible Stories'
      else Name := Id;
      TJSONObject(Res).Strings['name'] := Name;
    end;
  end;
  Manifest.Integers['package_version'] := 8;
  Result := True;
end;

{ --- preflight --- }

function AnalyzeMerge(const LocalDir, ImportedDir, ScratchDir: string;
  out Info: TPreflight; out ErrorMsg: string): Boolean;
var
  R: TGitResult;
  Bare: string;
  OutLines: TStringArray;
  I: Integer;
begin
  Result := False;
  ErrorMsg := '';
  Info.Kind := mkClean;
  Info.Unrelated := False;
  Info.ConflictPaths := nil;
  Bare := ScratchDir + PathDelim + 'preflight.git';

  R := RunGit(ScratchDir, ['clone', '-q', '--bare', '--shared', '--no-tags', LocalDir, Bare]);
  if R.ExitCode <> 0 then
  begin
    ErrorMsg := Trim(R.ErrorOutput);
    Exit;
  end;
  try
    R := RunGit(Bare, ['fetch', '-q', '--no-tags', ImportedDir, 'HEAD']);
    if R.ExitCode <> 0 then
    begin
      ErrorMsg := Trim(R.ErrorOutput);
      Exit;
    end;
    if RunGit(Bare, ['merge-base', '--is-ancestor', 'FETCH_HEAD', 'HEAD']).ExitCode = 0 then
      Info.Kind := mkUpToDate
    else if RunGit(Bare, ['merge-base', '--is-ancestor', 'HEAD', 'FETCH_HEAD']).ExitCode = 0 then
      Info.Kind := mkFastForward
    else
    begin
      Info.Unrelated := RunGit(Bare, ['merge-base', 'HEAD', 'FETCH_HEAD']).ExitCode <> 0;
      R := RunGit(Bare, ['-c', 'merge.conflictStyle=merge', 'merge-tree', '--write-tree',
        '--name-only', '--no-messages', '--allow-unrelated-histories', 'HEAD', 'FETCH_HEAD']);
      if not (R.ExitCode in [0, 1]) then
      begin
        ErrorMsg := Trim(R.ErrorOutput);
        Exit;
      end;
      if R.ExitCode = 1 then
      begin
        Info.Kind := mkConflicts;
        OutLines := Lines(R.Output);
        for I := 1 to High(OutLines) do      // line 0 is the tree id
          if not Contains(Info.ConflictPaths, OutLines[I]) then
            Info.ConflictPaths := Concat(Info.ConflictPaths, [OutLines[I]]);
      end;
    end;
    Result := True;
  finally
    DeleteTree(Bare);
  end;
end;

procedure ReportConflicts(const Info: TPreflight; const LocalDir: string;
  LocalManifest: TJSONObject; Reporter: TWBReporter);
var
  P, C: string;
  Chunks, Others, Reopened, Stacked: TStringArray;
  Finished: TStringArray;
begin
  Chunks := nil;
  Others := nil;
  Reopened := nil;
  Stacked := nil;
  Finished := StringsOf(LocalManifest.Find('finished_chunks'));
  for P in Info.ConflictPaths do
  begin
    if P = 'manifest.json' then
      Continue;
    C := ChunkIdFromPath(P);
    if C <> '' then
    begin
      Chunks := Concat(Chunks, [C]);
      if Contains(Finished, C) then
        Reopened := Concat(Reopened, [C]);
      if HasConflictMarkers(LocalDir + PathDelim + SetDirSeparators(P)) then
        Stacked := Concat(Stacked, [C]);
    end
    else
      Others := Concat(Others, [P]);
  end;
  if Contains(Info.ConflictPaths, 'manifest.json') then
    Reporter.Info(rsManifestMerged);
  if Length(Chunks) > 0 then
    Reporter.Warn(Format(rsConflictCount, [Length(Chunks), JoinNames(Chunks)]));
  if Length(Others) > 0 then
    Reporter.Warn(Format(rsConflictFiles, [JoinNames(Others)]));
  if Length(Reopened) > 0 then
    Reporter.Warn(Format(rsReopened, [JoinNames(Reopened)]));
  if Length(Stacked) > 0 then
    Reporter.Warn(Format(rsStacked, [JoinNames(Stacked)]));
end;

{ --- actions --- }

function DoMerge(const Ctx: TImportContext; const LocalDir, ImportedDir: string;
  var LocalManifest: TJSONObject; ImportedManifest: TJSONObject): Integer;
var
  R: TGitResult;
  Sha, Name: string;
  Conflicted, ChunkIds: TStringArray;
  P, C: string;
  Merged: TJSONObject;
begin
  Result := 1;
  Name := ExtractFileName(LocalDir);
  if IsDirty(LocalDir) then
  begin
    if not CommitAll(LocalDir, 'Snapshot before import') then
    begin
      Ctx.Reporter.Error(Format(rsMergeFailed, ['git commit']));
      Exit;
    end;
    Ctx.Reporter.Info(rsSnapshot);
    FreeAndNil(LocalManifest);  // re-read: the snapshot may include manifest edits
    LocalManifest := ReadJSONObjectFile(LocalDir + PathDelim + 'manifest.json');
  end;

  Sha := Trim(RunGit(ImportedDir, ['rev-parse', 'HEAD']).Output);
  R := RunGit(LocalDir, ['fetch', '-q', '--no-tags', ImportedDir, 'HEAD']);
  if R.ExitCode <> 0 then
  begin
    Ctx.Reporter.Error(Format(rsMergeFailed, [Trim(R.ErrorOutput)]));
    Exit;
  end;

  { Merging the full hash makes the theirs marker ">>>>>>> <sha>". }
  R := RunGitCommitting(LocalDir, ['-c', 'merge.conflictStyle=merge',
    '-c', 'core.autocrlf=input', 'merge', '-q', '--no-edit',
    '--allow-unrelated-histories', '-m',
    'Import ' + Ctx.SourceLabel, Sha]);
  Conflicted := Lines(RunGit(LocalDir, ['diff', '--name-only', '--diff-filter=U']).Output);
  if (R.ExitCode <> 0) and (Length(Conflicted) = 0) then
  begin
    RunGit(LocalDir, ['merge', '--abort']);
    Ctx.Reporter.Error(Format(rsMergeFailed, [Trim(R.ErrorOutput + ' ' + R.Output)]));
    Exit;
  end;

  ChunkIds := nil;
  for P in Conflicted do
  begin
    C := ChunkIdFromPath(P);
    if C <> '' then
      ChunkIds := Concat(ChunkIds, [C]);
  end;

  Merged := MergeManifests(LocalManifest, ImportedManifest, ChunkIds);
  try
    WriteBttJSONFile(LocalDir + PathDelim + 'manifest.json', Merged);
  finally
    Merged.Free;
  end;

  { Commit everything, markers included, as Desktop does. Harmless no-op
    when the merge already committed and the manifest did not change. }
  if (Length(Conflicted) > 0) or IsDirty(LocalDir) then
    if not CommitAll(LocalDir, 'Import ' + Ctx.SourceLabel) then
    begin
      Ctx.Reporter.Error(Format(rsMergeFailed, ['git commit']));
      Exit;
    end;

  if Length(ChunkIds) > 0 then
    Ctx.Reporter.Warn(Format(rsMergedConflicts, [Name, Length(ChunkIds)]))
  else
    Ctx.Reporter.Info(Format(rsMerged, [Name]));
  Result := 0;
end;

function DoOverwrite(const Ctx: TImportContext; const LocalDir, ImportedDir: string): Integer;
var
  Backup, Why: string;
begin
  Result := 1;
  ForceDirectories(Ctx.BackupRoot);
  Backup := IncludeTrailingPathDelimiter(Ctx.BackupRoot) + ExtractFileName(LocalDir) +
    '-' + FormatDateTime('yyyymmdd-hhnnss', Now);
  if not MoveWithRetry(LocalDir, Backup, Why) then
  begin
    Ctx.Reporter.Error(Format(rsMoveFailed, [LocalDir, Backup]) + ' ' + Why);
    Exit;
  end;
  if not MoveWithRetry(ImportedDir, LocalDir, Why) then
  begin
    MoveWithRetry(Backup, LocalDir);
    Ctx.Reporter.Error(Format(rsMoveFailed, [ImportedDir, LocalDir]) + ' ' + Why);
    Exit;
  end;
  Ctx.Reporter.Info(Format(rsBackedUp, [Backup]));
  Ctx.Reporter.Info(Format(rsOverwritten, [ExtractFileName(LocalDir)]));
  Result := 0;
end;

{ --- check of several packages: keep a scratch copy of each project as
  the earlier packages would leave it --- }

function SimDir(const Ctx: TImportContext; const Name: string): string;
begin
  Result := Ctx.SimRoot + PathDelim + Name;
end;

{ The imported copy becomes the project (new project, or overwrite). }
procedure SimulatePlace(const Ctx: TImportContext; const Name, Src: string);
var
  Why: string;
begin
  if DirectoryExists(SimDir(Ctx, Name)) then
    DeleteTree(SimDir(Ctx, Name));
  ForceDirectories(Ctx.SimRoot);
  if not MoveWithRetry(Src, SimDir(Ctx, Name), Why) then
    Ctx.Reporter.Warn(Format(Pick(Ctx, rsSimulateFailed, rsSimulateFailedRepo),
      [Ctx.SourceLabel]) + ' ' + Why);
end;

{ Merge into the scratch copy, cloning the real project first if needed.
  The real project is only read (a --shared clone borrows its objects). }
procedure SimulateMerge(const Ctx: TImportContext; const Name, LocalDir, Src: string;
  ImportedManifest: TJSONObject);
var
  Sim: string;
  Quiet: TWBListReporter;
  QuietCtx: TImportContext;
  SimManifest: TJSONObject;
  Ok: Boolean;
begin
  Sim := SimDir(Ctx, Name);
  ForceDirectories(Ctx.SimRoot);
  if (LocalDir <> Sim) and
     (RunGit(Ctx.SimRoot, ['clone', '-q', '--shared', '--no-tags', LocalDir, Sim]).ExitCode <> 0) then
  begin
    Ctx.Reporter.Warn(Format(Pick(Ctx, rsSimulateFailed, rsSimulateFailedRepo), [Ctx.SourceLabel]));
    Exit;
  end;
  Quiet := TWBListReporter.Create;
  SimManifest := nil;
  try
    QuietCtx := Ctx;
    QuietCtx.Reporter := Quiet;
    try
      SimManifest := ReadJSONObjectFile(Sim + PathDelim + 'manifest.json');
      Ok := DoMerge(QuietCtx, Sim, Src, SimManifest, ImportedManifest) = 0;
    except
      Ok := False;
    end;
    if not Ok then
      Ctx.Reporter.Warn(Format(Pick(Ctx, rsSimulateFailed, rsSimulateFailedRepo), [Ctx.SourceLabel]));
  finally
    SimManifest.Free;
    Quiet.Free;
  end;
end;

function ImportProject(const Ctx: TImportContext; const Src, EntryPath: string): Integer;
var
  Name, Dest, Local, ErrorMsg, Version, Branch: string;
  Manifest, LocalManifest: TJSONObject;
  Info: TPreflight;
  InSim, WasDirty: Boolean;
  Sources: TSourceLibrary;
begin
  Result := 1;
  if not FileExists(Src + PathDelim + 'manifest.json') then
  begin
    Ctx.Reporter.Error(Format(rsNoProjectManifest, [EntryPath]));
    Exit;
  end;
  try
    Manifest := ReadJSONObjectFile(Src + PathDelim + 'manifest.json');
  except
    on E: Exception do
    begin
      Ctx.Reporter.Error(Format(rsBadProjectManifest, [EntryPath, E.Message]));
      Exit;
    end;
  end;

  LocalManifest := nil;
  try
    Version := StrField(Manifest, 'package_version');
    { 6 and 7 are upgraded below, as Desktop does; older ones need the rest
      of its migrator. }
    if StrToIntDef(Version, 0) < ProjectManifestVersion - 2 then
    begin
      Ctx.Reporter.Error(Format(rsOldProjectVersion, [EntryPath, Version]));
      Exit;
    end;
    if StrToIntDef(Version, 0) > ProjectManifestVersion then
    begin
      Ctx.Reporter.Error(Format(rsNewProjectVersion, [EntryPath, Version]));
      Exit;
    end;
    if not IsRepo(Src) then
    begin
      Ctx.Reporter.Error(Format(Pick(Ctx, rsNoGitRepo, rsNoGitRepoRepo), [EntryPath]));
      Exit;
    end;

    Name := ProjectFolderName(Manifest, EntryPath);
    if not IsSafeName(Name) then
    begin
      Ctx.Reporter.Error(Format(rsBadEntryPath, [Name]));
      Exit;
    end;
    Dest := Ctx.TargetDir + Name;
    { What the project looks like now: the real one, or in a check of
      several packages, the result of the earlier ones. }
    InSim := Ctx.Simulate and DirectoryExists(SimDir(Ctx, Name));
    if InSim then
      Local := SimDir(Ctx, Name)
    else
      Local := Dest;
    Ctx.Reporter.Info(Format(rsProject, [Name,
      StrField(Manifest, 'target_language.name'), StrField(Manifest, 'project.name'),
      CommitDate(Src)]));

    { The package copy is ours to change. Like Desktop's migrate step:
      upgrade v6 and v7, then commit, loose work included, so it is part of
      what gets merged. }
    WasDirty := IsDirty(Src);
    if StrToIntDef(Version, 0) = 6 then
    begin
      Sources := nil;
      try
        if V6Layout(Src).ChapterEnd then
          Sources := TSourceLibrary.Create(LibrarySourcesPath(Ctx.TargetDir),
            BundledSourcesPath);
        if not MigrateV6(Src, Manifest, Sources, Ctx.Reporter) then
          Exit;
      finally
        Sources.Free;
      end;
    end;
    if MigrateV7(Manifest) then
    begin
      WriteBttJSONFile(Src + PathDelim + 'manifest.json', Manifest);
      if StrToIntDef(Version, 0) = 7 then  // MigrateV6 reported the rest
        Ctx.Reporter.Info(rsMigratedV7);
    end;
    if WasDirty then
    begin
      CommitAll(Src, 'Import snapshot');
      Ctx.Reporter.Info(Pick(Ctx, rsPackageDirty, rsRepoDirty));
    end
    else if IsDirty(Src) then
      CommitAll(Src, 'Upgrade project format to ' + IntToStr(ProjectManifestVersion));
    Branch := Trim(RunGit(Src, ['symbolic-ref', '--short', 'HEAD']).Output);
    if (Branch <> '') and (Branch <> 'master') and
       (RunGit(Src, ['branch', '-m', Branch, 'master']).ExitCode = 0) then
      Ctx.Reporter.Info(Format(Pick(Ctx, rsRenamedBranch, rsRenamedBranchRepo), [Branch]));

    if not DirectoryExists(Local) then
    begin
      Ctx.Reporter.Info(Format(rsNewProject, [Dest]));
      if Ctx.DryRun then
      begin
        if Ctx.Simulate then
          SimulatePlace(Ctx, Name, Src);
        Exit(0);
      end;
      ForceDirectories(Ctx.TargetDir);
      if not MoveWithRetry(Src, Dest, ErrorMsg) then
      begin
        Ctx.Reporter.Error(Format(rsMoveFailed, [Src, Dest]) + ' ' + ErrorMsg);
        Exit;
      end;
      Ctx.Reporter.Info(Format(rsAdded, [Name]));
      Exit(0);
    end;

    if InSim then
      Ctx.Reporter.Info(Format(Pick(Ctx, rsExistsEarlier, rsExistsEarlierRepo), [Name]))
    else
      Ctx.Reporter.Warn(Format(rsExists, [Name]));

    if not IsRepo(Local) then
    begin
      if (Ctx.OnExisting = 'overwrite') and not Ctx.DryRun then
        Exit(DoOverwrite(Ctx, Dest, Src));
      if Ctx.DryRun then
      begin
        Ctx.Reporter.Warn(Format(rsLocalNotRepo, [Name]));
        if Ctx.Simulate and (Ctx.OnExisting = 'overwrite') then
          SimulatePlace(Ctx, Name, Src);
      end
      else
        Ctx.Reporter.Error(Format(rsLocalNotRepo, [Name]));
      Exit(Ord(not Ctx.DryRun));
    end;
    if FileExists(Local + PathDelim + '.git' + PathDelim + 'MERGE_HEAD') then
    begin
      Ctx.Reporter.Error(Format(rsLocalMidMerge, [Name]));
      Exit;
    end;
    if IsDirty(Local) then
      Ctx.Reporter.Warn(rsLocalDirty);

    if not AnalyzeMerge(Local, Src, Ctx.WorkRoot, Info, ErrorMsg) then
    begin
      Ctx.Reporter.Error(Format(rsPreflightFailed, [ErrorMsg]));
      Exit;
    end;
    LocalManifest := ReadJSONObjectFile(Local + PathDelim + 'manifest.json');
    case Info.Kind of
      mkUpToDate:    Ctx.Reporter.Info(Pick(Ctx, rsUpToDate, rsUpToDateRepo));
      mkFastForward: Ctx.Reporter.Info(Pick(Ctx, rsFastForward, rsFastForwardRepo));
      mkClean:       Ctx.Reporter.Info(rsCleanMerge);
      mkConflicts:
        begin
          if Info.Unrelated then
            Ctx.Reporter.Warn(rsUnrelated);
          ReportConflicts(Info, Local, LocalManifest, Ctx.Reporter);
        end;
    end;

    { Merging is wanted, but not if it would leave conflicts. }
    if (Info.Kind = mkConflicts) and (Ctx.OnConflict = 'skip') and
       (Ctx.OnExisting <> 'overwrite') then
    begin
      if Ctx.DryRun then
        Ctx.Reporter.Warn(Format(rsWouldSkipConflicts, [Name]))
      else if Ctx.OnExisting = 'merge' then
        Ctx.Reporter.Warn(Format(rsSkippedConflicts, [Name]));
      if Ctx.DryRun or (Ctx.OnExisting = 'merge') then
        Exit(0);
    end;

    if Ctx.DryRun then
    begin
      if (Ctx.OnExisting = 'stop') and (Info.Kind <> mkUpToDate) then
        Ctx.Reporter.Info(rsChooseAction);
      if Ctx.Simulate then
        if Ctx.OnExisting = 'overwrite' then
          SimulatePlace(Ctx, Name, Src)
        else if Info.Kind <> mkUpToDate then
          SimulateMerge(Ctx, Name, Local, Src, Manifest);
      Exit(0);
    end;

    if Ctx.OnExisting = 'overwrite' then
      Exit(DoOverwrite(Ctx, Dest, Src));
    if Info.Kind = mkUpToDate then
      Exit(0);
    if Ctx.OnExisting = 'merge' then
      Exit(DoMerge(Ctx, Dest, Src, LocalManifest, Manifest));

    Ctx.Reporter.Error(Format(rsStopped, [Name]));
  finally
    Manifest.Free;
    LocalManifest.Free;
  end;
end;

function ImportSessionRoot(const TargetDir: string): string;
begin
  Result := ExtractFileDir(ExcludeTrailingPathDelimiter(TargetDir)) + PathDelim +
    '.btw-import-' + IntToStr(GetProcessID) + '-' + IntToStr(GetTickCount64);
end;

function ImportBackupRoot(const TargetDir: string): string;
begin
  Result := ExtractFileDir(ExcludeTrailingPathDelimiter(TargetDir)) + PathDelim +
    'workbench-backups';
end;

{ Moves a project on branch main to master (see the unit comment). True if
  it was moved, or would be with DryRun. }
function FixBranch(const Dir: string; DryRun: Boolean; R: TWBReporter): Boolean;
var
  G: TGitResult;
  Ref: string;
begin
  Result := False;
  if not DirectoryExists(IncludeTrailingPathDelimiter(Dir) + '.git') then
    Exit;
  G := RunGit(Dir, ['symbolic-ref', '-q', 'HEAD']);
  if G.ExitCode <> 0 then
  begin
    if RunGit(Dir, ['rev-parse', '--verify', '-q', 'HEAD']).ExitCode = 0 then
      R.Warn(rsDetached);
    Exit;
  end;
  Ref := Trim(G.Output);
  if Ref = 'refs/heads/master' then
    Exit;
  if Ref <> 'refs/heads/main' then
  begin
    R.Warn(Format(rsBranchOther, [StringReplace(Ref, 'refs/heads/', '', [])]));
    Exit;
  end;
  if RunGit(Dir, ['rev-parse', '--verify', '-q', 'refs/heads/master']).ExitCode = 0 then
  begin
    R.Warn(rsBranchBoth);
    Exit;
  end;
  if DryRun then
  begin
    R.Warn(rsBranchWouldRename);
    Exit(True);
  end;
  if RunGit(Dir, ['rev-parse', '--verify', '-q', 'refs/heads/main']).ExitCode = 0 then
    G := RunGit(Dir, ['branch', '-m', 'main', 'master'])
  else
    { No commits yet: only HEAD names the branch. }
    G := RunGit(Dir, ['symbolic-ref', 'HEAD', 'refs/heads/master']);
  if G.ExitCode <> 0 then
  begin
    R.Error(Format(rsBranchFailed, [Trim(G.ErrorOutput)]));
    Exit;
  end;
  R.Warn(rsBranchRenamed);
  Result := True;
end;

function SmallFileText(const FileName: string): string;
var
  S: TStringStream;
begin
  S := TStringStream.Create('');
  try
    S.LoadFromFile(FileName);
    Result := S.DataString;
  finally
    S.Free;
  end;
end;

procedure SaveSmallFile(const FileName, Text: string);
var
  S: TStringStream;
begin
  S := TStringStream.Create(Text);
  try
    S.SaveToFile(FileName);
  finally
    S.Free;
  end;
end;

{ What git init writes to .git/config. }
function DefaultGitConfig: string;
begin
  Result := '[core]' + #10 + #9'repositoryformatversion = 0' + #10 +
    {$IFDEF WINDOWS}#9'filemode = false' + #10 + #9'symlinks = false' + #10 +
    #9'ignorecase = true' + #10 +{$ELSE}#9'filemode = true' + #10 +{$ENDIF}
    #9'bare = false' + #10 + #9'logallrefupdates = true' + #10;
end;

{ The branch HEAD should name, from .git/refs/heads or packed-refs:
  master, else main, else the only one; '' if none or several. }
function BranchToUse(const GitDir: string; out Commit: string): string;
var
  SR: TSearchRec;
  Names, Commits: TStringList;
  Line, PackedRefs: string;
  I: Integer;
begin
  Result := '';
  Commit := '';
  Names := TStringList.Create;
  Commits := TStringList.Create;
  try
    if FindFirst(GitDir + 'refs' + PathDelim + 'heads' + PathDelim + '*', faAnyFile, SR) = 0 then
    try
      repeat
        if (SR.Name <> '.') and (SR.Name <> '..') and ((SR.Attr and faDirectory) = 0) then
        begin
          Names.Add(SR.Name);
          Commits.Add(Trim(SmallFileText(GitDir + 'refs' + PathDelim + 'heads' + PathDelim + SR.Name)));
        end;
      until FindNext(SR) <> 0;
    finally
      FindClose(SR);
    end;
    if FileExists(GitDir + 'packed-refs') then
    begin
      PackedRefs := SmallFileText(GitDir + 'packed-refs');
      for Line in PackedRefs.Split([#10]) do
        if (Length(Line) > 52) and (Copy(Line, 42, 11) = 'refs/heads/') and
           (Names.IndexOf(Copy(Line, 53, MaxInt)) < 0) then
        begin
          Names.Add(Trim(Copy(Line, 53, MaxInt)));
          Commits.Add(Copy(Line, 1, 40));
        end;
    end;
    I := Names.IndexOf('master');
    if I < 0 then
      I := Names.IndexOf('main');
    if (I < 0) and (Names.Count = 1) then
      I := 0;
    if I >= 0 then
    begin
      Result := Names[I];
      Commit := Commits[I];
    end;
  finally
    Commits.Free;
    Names.Free;
  end;
end;

function RepairGitFolder(const Dir: string; DryRun: Boolean; R: TWBReporter): Boolean;
var
  GitDir, Branch, Commit, Lost, Problem: string;
  Parts: TStringArray;
  NeedHead, NeedConfig, NeedIndex, Recognised: Boolean;
  G: TGitResult;
  Dirty: Integer;

  procedure Undo;
  begin
    if NeedHead then
      DeleteFile(GitDir + 'HEAD');
    if NeedConfig then
      DeleteFile(GitDir + 'config');
  end;

begin
  Result := False;
  GitDir := IncludeTrailingPathDelimiter(Dir) + '.git' + PathDelim;
  if not DirectoryExists(GitDir) or not DirectoryExists(GitDir + 'objects') then
    Exit;
  Recognised := RunGit(Dir, ['rev-parse', '--verify', '-q', 'HEAD']).ExitCode = 0;
  NeedHead := not FileExists(GitDir + 'HEAD');
  NeedConfig := not FileExists(GitDir + 'config');
  NeedIndex := not FileExists(GitDir + 'index');
  if Recognised and not NeedIndex then
    Exit;                // whole (or damaged in a way this does not mend)
  if not Recognised and not NeedHead and not NeedConfig then
    Exit;                // HEAD is there but broken: not this kind of damage
  Branch := BranchToUse(GitDir, Commit);
  if NeedHead and (Branch = '') then
  begin
    R.Warn(rsGitNoBranch);
    Exit;
  end;
  Parts := nil;
  if NeedHead then
    Parts := Concat(Parts, ['HEAD']);
  if NeedConfig then
    Parts := Concat(Parts, ['config']);
  if NeedIndex then
    Parts := Concat(Parts, ['its index']);
  Lost := Parts[High(Parts)];
  if Length(Parts) > 1 then
    Lost := String.Join(', ', Copy(Parts, 0, High(Parts))) + ' and ' + Lost;
  if Branch = '' then
  begin
    G := RunGit(Dir, ['symbolic-ref', '--short', '-q', 'HEAD']);
    Branch := Trim(G.Output);
    Commit := Trim(RunGit(Dir, ['rev-parse', '-q', 'HEAD']).Output);
  end;
  R.Warn(Format(rsGitLost, [Lost, Branch, Copy(Commit, 1, 7)]));
  if DryRun then
  begin
    R.Warn(rsGitWouldRepair);
    Exit(True);
  end;

  Problem := '';
  try
    if NeedHead then
      SaveSmallFile(GitDir + 'HEAD', 'ref: refs/heads/' + Branch + #10);
    if NeedConfig then
      SaveSmallFile(GitDir + 'config', DefaultGitConfig);
    ForceDirectories(GitDir + 'refs' + PathDelim + 'tags');
  except
    on E: Exception do
      Problem := E.Message;
  end;
  if Problem = '' then
  begin
    G := RunGit(Dir, ['rev-parse', '--verify', '-q', 'HEAD']);
    if G.ExitCode <> 0 then
      Problem := 'HEAD does not lead to a commit';
  end;
  if Problem = '' then
  begin
    G := RunGit(Dir, ['fsck', '--no-dangling', '--connectivity-only']);
    if G.ExitCode <> 0 then
      Problem := 'git fsck: ' + Trim(G.Output + ' ' + G.ErrorOutput);
  end;
  if Problem = '' then
  begin
    if NeedIndex then
    begin
      G := RunGit(Dir, ['reset', '-q']);   // the index from HEAD; files untouched
      if G.ExitCode <> 0 then
        Problem := 'git reset: ' + Trim(G.ErrorOutput);
    end;
  end;
  if Problem <> '' then
  begin
    Undo;
    if NeedIndex then
      DeleteFile(GitDir + 'index');
    R.Error(Format(rsGitRepairFailed, [Copy(Problem, 1, 300)]));
    Exit;
  end;
  R.Warn(rsGitRepaired);
  Dirty := 0;
  G := RunGit(Dir, ['status', '--porcelain']);
  if G.ExitCode = 0 then
    Dirty := Length(Lines(G.Output));
  if Dirty > 0 then
    R.Warn(Format(rsGitStillDirty, [Dirty]));
  Result := True;
end;

const
  { What git needs to read a project's history; the rest of a package's
    .git folder (hooks, info, commondir, worktrees, modules, ...) goes. }
  KeptGitEntries: array[0..6] of string =
    ('HEAD', 'objects', 'refs', 'packed-refs', 'index', 'logs', 'shallow');

function IsKeptGitEntry(const Name: string): Boolean;
var
  K: string;
begin
  for K in KeptGitEntries do
    if SameText(Name, K) then
      Exit(True);
  Result := False;
end;

{ One setting of a config file that came in a package. Read with git, from
  a folder of our own; --file reads no include files. }
function PackageGitSetting(const ConfigFile, Key: string): string;
begin
  Result := Trim(RunGit(GetTempDir(False),
    ['config', '--file', ConfigFile, '--get', Key]).Output);
end;

procedure CleanGitFolder(const GitDir: string);
var
  SR: TSearchRec;
  Full, ConfigFile, Name, Email, Crlf: string;
begin
  ConfigFile := GitDir + 'config';
  Name := '';
  Email := '';
  Crlf := '';
  if FileExists(ConfigFile) then
  begin
    Name := PackageGitSetting(ConfigFile, 'user.name');
    Email := PackageGitSetting(ConfigFile, 'user.email');
    Crlf := LowerCase(PackageGitSetting(ConfigFile, 'core.autocrlf'));
  end;
  if FindFirst(GitDir + AllFilesMask, faAnyFile, SR) = 0 then
  try
    repeat
      if (SR.Name = '.') or (SR.Name = '..') or IsKeptGitEntry(SR.Name) then
        Continue;
      Full := GitDir + SR.Name;
      if ((SR.Attr and faDirectory) <> 0) and ((SR.Attr and faSymLink) = 0) then
        DeleteTree(Full)
      else
        DeleteFile(Full);
    until FindNext(SR) <> 0;
  finally
    FindClose(SR);
  end;
  { objects/info/alternates would read objects from anywhere on disk }
  Full := GitDir + 'objects' + PathDelim + 'info';
  if DirectoryExists(Full) then
    DeleteTree(Full);
  SaveSmallFile(ConfigFile, DefaultGitConfig);
  { Written by git, which quotes and escapes the values as needed. }
  if Name <> '' then
    RunGit(GetTempDir(False), ['config', '--file', ConfigFile, 'user.name', Name]);
  if Email <> '' then
    RunGit(GetTempDir(False), ['config', '--file', ConfigFile, 'user.email', Email]);
  if (Crlf = 'true') or (Crlf = 'false') or (Crlf = 'input') then
    RunGit(GetTempDir(False), ['config', '--file', ConfigFile, 'core.autocrlf', Crlf]);
end;

function CleanPackageGit(const Root: string; R: TWBReporter): Boolean;

  function Walk(const Dir: string): Boolean;
  var
    SR: TSearchRec;
    Full: string;
    IsDir: Boolean;
  begin
    Result := True;
    if FindFirst(Dir + AllFilesMask, faAnyFile, SR) = 0 then
    try
      repeat
        if (SR.Name = '.') or (SR.Name = '..') then
          Continue;
        Full := Dir + SR.Name;
        IsDir := ((SR.Attr and faDirectory) <> 0) and ((SR.Attr and faSymLink) = 0);
        if SameText(SR.Name, '.git') then
        begin
          if not IsDir then
          begin
            R.Error(Format(rsGitNotFolder, [Copy(Full, Length(Root) + 1, MaxInt)]));
            Exit(False);
          end;
          CleanGitFolder(IncludeTrailingPathDelimiter(Full));
        end
        else if IsDir and not Walk(IncludeTrailingPathDelimiter(Full)) then
          Exit(False);
      until FindNext(SR) <> 0;
    finally
      FindClose(SR);
    end;
  end;

begin
  Result := Walk(IncludeTrailingPathDelimiter(Root));
end;

end.
