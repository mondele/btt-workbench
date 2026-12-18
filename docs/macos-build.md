# macOS build

Plan for the first macOS build of BTT Workbench. Written on Linux on
2026-10-28; work on the Mac (Apple Silicon, macOS 15, fpcupdeluxe with
FPC 3.2.2 and Lazarus 4.6) began the same day. Update this file as steps
are done, and move what turns out to be permanent into `CLAUDE.md`.

The build has to be made on a Mac: FPC cannot link macOS programs from
Linux without Apple's SDK.

## What already works on macOS (in the code)

- BTT-Writer's data folder: `WBDataPaths` uses
  `~/Library/Application Support/BTT-Writer` under `{$IFDEF DARWIN}`.
- BTT-Writer installs: `/Applications/BTT-Writer.app` and
  `~/Applications/BTT-Writer.app`, including the bundled sources inside
  `Contents/Resources/app/src/…` (`FindBttWriterInstalls`).
- SQLite: `WBSqliteDb` loads `libsqlite3.dylib` (macOS ships it).
- Settings: `WBSettings` has a Darwin path.
- WACS client id: `WBGitea` reports `macos`.
- One window per user: `WBSingleWindow` falls back to the temp folder
  when `$XDG_RUNTIME_DIR` is not set (it never is on macOS).
- git: the Xcode Command Line Tools git (`/usr/bin/git`, Apple Git 2.39
  or later) meets the 2.38 minimum. A GUI app started from Finder gets a
  short PATH (`/usr/bin:/bin:/usr/sbin:/sbin`), so Homebrew's git is not
  seen there; `/usr/bin/git` is. Until the Command Line Tools are
  installed, `/usr/bin/git` is only a stub that pops up Apple's installer,
  so `WBGit.CheckGit` asks `xcode-select -p` first; the start-up warning
  (`WBGitWarning`) then offers "Install Command Line Tools", which runs
  `xcode-select --install`. An older git there gets the advice to update
  the Command Line Tools in Software Update.

## Decisions (2026-10-28)

- HTTPS: native backend (NSURLSession), not bundled OpenSSL.
- Architecture: universal binary (Apple Silicon + Intel).
- Signing: ad hoc for now. The user has a free Apple Developer account,
  which cannot make Developer ID certificates or notarize (see 5).

## Work to do

### 1. HTTPS (`WBHttp`): done (2026-10-29)

macOS has no usable OpenSSL (its `/usr/lib/libssl.dylib` is LibreSSL, and
loading it can abort the program), so on macOS `WBHttp` sends requests
through NSURLSession, in `WBMacHttp`, the way it uses WinHTTP on Windows:
TLS, certificates and proxies come from macOS, nothing extra ships, and
the Cloudflare `post_handshake_auth` workaround is not needed.

- `WBMacHttp.MacHttpRequest` is shaped like `WinHttpRequest`. FPC 3.2.2
  cannot pass closures as completion blocks, so an Objective-Pascal
  delegate (`TMacHttpDelegate`) collects the reply in an `NSMutableData`
  and signals a dispatch semaphore. Its methods run on NSURLSession's
  threads, which FPC did not start: they use no Pascal strings or heap.
- Ephemeral session (nothing kept on disk); the request timeout is the
  idle timeout and always ends the task. `HttpKeepConnections` keeps one
  session per thread (the library updates), so connections are reused.
- Errors: NSURLErrorDomain codes map to the same messages as WinHTTP's
  (`FailureText`); others use macOS's own description.
- Uses `CocoaAll` (Foundation alone is not prebuilt in FPC 3.2.2) with
  `{$modeswitch objectivec1}`. Its initialization starts one no-op
  NSThread so Cocoa knows the program is multithreaded.

Checked on arm64 and x86_64 (Rosetta): `wacs-download --list` (WACS GETs
and the BIEL POST), `library-languages --dry-run` (1.3 s),
`library-sources --dry-run` (parallel, 31.6 s, no errors), and the
messages for an unknown host, an expired and a wrong-host certificate
(badssl.com), a 404 and a timeout. TestCore's FakeWacs (plain HTTP to
127.0.0.1) passes too. Token auth (arm64, saved login of the test user
Raphael): downloaded Raphael/icl_jol_text_reg into a scratch folder,
committed a test change, `wacs-upload --dry-run` said it would push,
the upload pushed (the token reached git through `GIT_CONFIG_*`; nothing
was written to `.git/config`), and a fresh download had the commit.

### 2. "Is BTT-Writer running?" (`WBProcesses`): done (2026-10-29)

macOS has no `/proc`, so the non-Windows branch always answered "not
running" there, and `library-languages` / `library-sources` could have
replaced `index.sqlite` under a running BTT-Writer. A `{$ELSEIF
DEFINED(DARWIN)}` branch lists processes with `proc_listpids` and names
them with `proc_pidpath` (libproc, in libSystem: `external 'c'`). On macOS
BTT-Writer's main process is `…/BTT-Writer.app/Contents/MacOS/BTT-Writer`;
the Electron helpers (`BTT-Writer Helper (Renderer)` etc., in
`Contents/Frameworks`) do not match `IsBttWriterName`, so it counts once.
Checked on arm64 and x86_64 with a stand-in process named `BTT-Writer`
(found) and one named like a helper (not found). Still to check with the
real BTT-Writer open.

### 3. Build script (`build.sh`): done (2026-10-28)

`build.sh` runs under macOS's `/bin/bash` 3.2 and BSD sed:

- `PATH` uses the FPC bin folder for the host, `$LAZ_ROOT/fpc/bin/<cpu>-<os>`
  from `uname` (`x86_64-linux`, `aarch64-darwin`).
- Empty arrays are expanded as `${a[@]+"${a[@]}"}` (bash 3.2 calls them
  unset under `set -u`), and `versioned_lpi` uses separate `sed -e`
  expressions instead of `\|`.
- On macOS the default projects are TestCore, the CLI and the GUI (no
  `src/lib`), with the Cocoa widgetset (Lazarus's default).
- `./build.sh --universal [<x.lpi>...]` builds each project with
  `--cpu=aarch64` and `--cpu=x86_64`, keeps the slices in
  `lib/<cpu>-darwin/`, joins them with `lipo` into `bin/`, and runs
  TestCore under `arch -arm64` and `arch -x86_64` (Rosetta).
- `MACOSX_DEPLOYMENT_TARGET` defaults to 11.0. fpcupdeluxe's `fpc.cfg`
  gives native (arm64) builds `-WM10.15`, which beats the variable, so the
  arm64 slice says 10.15 and the x86_64 slice 11.0. That is harmless:
  Apple Silicon Macs all run 11 or later. Do not force `-WM11.0` on arm64:
  Apple's ld 1167.5 (Command Line Tools, 2025) crashes with a segfault
  linking the GUI with it (the CLI links). `-ld_classic` avoids the crash
  but Apple is removing it.

Still to do here: make the app bundle (step 4), probably as
`--universal`'s last stage or a separate `--bundle`.

### 4. App bundle, icon and version: bundle done (2026-10-29)

`build.sh` makes `bin/BTT Workbench.app` on macOS whenever the GUI is
built (native or `--universal`, which makes it universal), signed ad hoc:
`Contents/MacOS/btt-workbench`, `Contents/Resources/BttWorkbench.icns`,
`Contents/Resources/locale/` (WBI18n looks there), `PkgInfo`, and an
`Info.plist` with the version (`CFBundleShortVersionString` = release,
`CFBundleVersion` = build number, which must be numeric: Finder shows
"0.2.0 (53)"), `LSMinimumSystemVersion` and `.tstudio` as a document type
(`org.wycliffeassociates.tstudio`, imported, conforming to
`public.zip-archive`; BTT-Writer.app declares none).

- `NSPrincipalClass` must be `TCocoaApplication`, LCL's NSApplication
  subclass: LCL makes NSApp from it. With plain `NSApplication` nothing
  woke the main thread for `TThread.Synchronize` or queued calls, so the
  GUI sat on "Working..." until the mouse moved.
- Finder never passes files in argv: a double-clicked `.tstudio` arrives
  as `Application.OnDropFiles`, both at launch and while the window is
  open; `TWorkbenchForm.OpenFiles` turns it into a tstudio-import request
  (`AddFromOtherInstance`).
- Icon: `tools/make-icns.sh` renders `btt-wb-icon.svg` with `sips` (it
  keeps transparency; Homebrew's librsvg did not load on macOS 15) and
  packs `src/gui/BttWorkbench.icns` with `iconutil`. The `.icns` is
  committed.
- Checked on arm64 and under Rosetta: the window and Dock icon, a
  `.tstudio` opened at launch and while open (added to the list, Check
  run again), and the Check's report.

Release: on a Mac, `tools/release.sh` builds `--universal` and makes
`dist/btt-workbench-<version>-macos.dmg` (a disk image rather than a zip,
by choice): the app with `btw` inside it (`Contents/MacOS/btw`, so it
finds the translations in `Contents/Resources`), stripped and signed ad
hoc again, a link to Applications, README, CHANGELOG, LICENSE and "Read
me first.txt" (the Gatekeeper steps from 5, and how to put `btw` on
PATH); `hdiutil create -format UDZO`, checksum with `shasum -a 256`.
Checked: mounted, signature valid, both programs universal, `btw` runs
on both CPUs and loads Spanish; `spctl` rejects it, as expected without
notarization.

### 5. Architecture and signing

- Universal: build twice, `lazbuild --cpu=aarch64` and `--cpu=x86_64`
  (`--os=darwin`), into separate output folders, then `lipo -create -output
  <exe> <arm64 exe> <x86_64 exe>` for `btt-workbench` and `btw`. Check with
  `lipo -info` and run the tests natively plus under Rosetta (`arch -x86_64
  ./bin/TestCore`, needs `softwareupdate --install-rosetta`). The official
  FPC 3.2.2 macOS installer (`fpc-3.2.2.intelarm64-macosx.dmg`) has both
  compilers; with fpcupdeluxe, add the other CPU as a cross-compiler. The
  LCL and packages get compiled once per CPU. `LSMinimumSystemVersion`:
  11.0 covers every Apple Silicon Mac; pass the same `-WM` (deployment
  target) to both builds.
- On Apple Silicon every program must be signed to run; Apple's linker
  signs ad hoc, which is enough on the build machine. After changing a
  bundle, re-sign: `codesign --force --deep -s - "BTT Workbench.app"`.
- For other people's Macs, a download that is not notarized is blocked
  by Gatekeeper. On macOS 15 (Sequoia) and later, right-click → Open no
  longer gets past it: testers open the app once, then System Settings →
  Privacy & Security → "Open Anyway". Or, in Terminal:
  `xattr -dr com.apple.quarantine "/Applications/BTT Workbench.app"`.
  Put these steps in the archive's README.
- A free Apple Developer account does not help here: its "Apple
  Development" certificate (via Xcode) is for running on the developer's
  own registered devices, and Developer ID certificates and notarization
  need the paid Apple Developer Program (US$99/year, could be a WA
  organization account). With that: sign with the Developer ID
  Application certificate and hardened runtime (`codesign --options
  runtime --timestamp`), `xcrun notarytool submit … --wait`, then `xcrun
  stapler staple`. Leave room for this in the release script; ad hoc
  until then.

### 6. Tests and checks on the Mac

First run (2026-10-28, arm64): 62 checks passed, then TestCore stopped.
Three causes, all fixed on 2026-10-29; now 463/463 pass on arm64 and
under Rosetta (`./build.sh --universal`):
- FPC 3.2.2's TUnZipper chmods files of entries made on OS X (which its
  TZipper writes on macOS) to 000: `TPackageUnZipper` in
  ModTStudioImport. Also hit Linux and Windows with such packages.
- FPC 3.2.2's regexpr reads `{m,n}` counts from the wrong offset on
  aarch64 (writes with `AlignToInt`, reads with `AlignToPtr`), so `a{3}`
  matched like `a{0,...}`: fixed in WBRegExpr, and the import tests moved
  from FPC's RegExpr to WBRegExpr. Also affected the Android library.
- `/var/folders` is a link to `/private/var/folders`; settings tests
  compared a resolved path with an unresolved one: TestCore now resolves
  its temp root (`ResolveLinks` is public in WBDataPaths).

- `./build.sh` then `./bin/TestCore`; all checks must pass (459 on
  Linux at commit 3a9fa37). Tests use temp folders and `FakeWacs` (a
  local fphttpserver with `file://` clone URLs), never real WACS or real
  BTT-Writer data. Some may assume Linux (paths, `/proc`); fix the
  assumption, not the check.
- The GUI on Cocoa is untested: controls are built in code (no `.lfm`);
  watch layout and fonts, the pickers (`WBPicker` uses `QueueAsyncCall`
  because GTK put text and caret back; Cocoa may differ), RTL flipping,
  the background-thread Run/Check, and Save report.
- Open a `.tstudio` file with the app (the GUI starts on
  `tstudio-import` with a Check); on macOS that needs a document type in
  `Info.plist` and handling the open-file event (`Application.OnDropFiles`
  / `TApplicationProperties.OnDropFiles`), not argv.
- If BTT-Writer is installed on the Mac, try `btw projects` on its data,
  and BTT-Writer-running detection while it is open.

## Setting up the Mac

1. `xcode-select --install` (Apple's linker for FPC, and git).
2. FPC 3.2.2 and Lazarus: Lazarus 4.x is recommended on macOS (much
   better Cocoa support than the 3.6 used on Linux); fpcupdeluxe for
   macOS or the official installers. With fpcupdeluxe, install into
   `~/fpcupdeluxe` (`build.sh`'s default `LAZ_ROOT`): the app suggests a
   folder beside itself, e.g. on the Desktop. Use `fpc/bin/aarch64-darwin/
   fpc.sh`, not `fpc`, when calling the compiler by hand: only `fpc.sh`
   passes fpcupdeluxe's `fpc.cfg`.
3. The x86_64 cross-compiler (for `--universal`), see below. Rosetta to
   run the x86_64 tests: `softwareupdate --install-rosetta
   --agree-to-license`.
4. Clone over SSH, the same way the Mac reaches `mondele/claude-config`
   (same host alias from `~/.ssh/config`), e.g. `git clone
   git@github-WA:mondele/btt-workbench.git`. If it was cloned over HTTPS,
   `git remote set-url origin` to the SSH form before pushing.
5. Build, test, then work through the list above.

### The x86_64 cross-compiler on Apple Silicon

fpcupdeluxe's Cross tab (x86_64 / darwin) fails with FPC 3.2.2 on an
Apple Silicon host. Built by hand from `~/fpcupdeluxe/fpcsrc` it works,
with three fixes. Redo them if fpcupdeluxe rebuilds FPC.

1. The cross-compiler must emulate x86's 80-bit `Extended` (an arm64 host
   has none), or it stops with `genmath.inc(919,7) Fatal: Internal error
   2014051001`: build it with `-dFPC_SOFT_FPUX80`.
2. That needs the unit `sfpux80` for the host, which the darwin RTL
   Makefile in 3.2.2 does not build (the Linux one does). Compile it into
   both host RTL folders:

   ```sh
   cd ~/fpcupdeluxe/fpcsrc
   PP=~/fpcupdeluxe/fpc/bin/aarch64-darwin/ppca64
   CFG=~/fpcupdeluxe/fpc/bin/aarch64-darwin/fpc.cfg
   for d in rtl/units/aarch64-darwin ~/fpcupdeluxe/fpc/units/aarch64-darwin/rtl; do
     $PP -n @$CFG -Fu$d -FU$d rtl/inc/sfpux80.pp
   done
   ```
3. Apple's assembler rejects the x86_64 `RawThunk` in
   `packages/rtl-objpas/src/inc/rtti.pp` (`non-private labels cannot
   appear between .cfi_startproc / .cfi_endproc pairs`, for the global
   `RawThunkEnd` label). Leave raw thunks out on x86_64-darwin: change
   the `{$elseif defined(cpux86_64)}` before the x86_64 `RawThunk` to
   `{$elseif defined(cpux86_64) and not defined(darwin)}`.
   `AllocateRawThunk` then returns nil, as on platforms without thunks;
   btt-workbench and the LCL do not use the `Rtti` unit. (The original
   is kept as `rtti.pp.orig`.)

Then build, and move the results to fpcupdeluxe's layout (`make
crossinstall` uses FPC's standard `lib/fpc/3.2.2/` one):

```sh
cd ~/fpcupdeluxe/fpcsrc
export PATH=~/fpcupdeluxe/fpc/bin/aarch64-darwin:/usr/bin:/bin:/usr/sbin:/sbin
make crossall crossinstall CPU_TARGET=x86_64 OS_TARGET=darwin \
  PP=~/fpcupdeluxe/fpc/bin/aarch64-darwin/ppca64 \
  INSTALL_PREFIX=~/fpcupdeluxe/fpc \
  OPT="-dFPC_SOFT_FPUX80 -XR/Library/Developer/CommandLineTools/SDKs/MacOSX.sdk -Fu$HOME/fpcupdeluxe/fpc/units/aarch64-darwin/rtl"
cd ~/fpcupdeluxe/fpc
cp lib/fpc/3.2.2/ppcrossx64 bin/aarch64-darwin/ppcx64
mv lib/fpc/3.2.2/units/x86_64-darwin units/
```

Check: `fpc.sh -Px86_64 -iTPTO` prints `x86_64 darwin`, and a program
built with `fpc.sh -Px86_64` runs under `arch -x86_64`. Lazarus compiles
the LCL for x86_64 the first time `build.sh --universal` runs. Note that
`SizeOf(Extended)` is 10 in the x86_64 slice and 8 in the arm64 one.

## Rules that still apply

`CLAUDE.md` holds for macOS work too. In particular: `src/core` and
`src/modules` use no LCL; every user-visible string is a
`resourcestring` (run `tools/extract-pot.sh` and commit the `.pot`);
Linux and Windows behaviour must not change (they are built and tested
on the Linux machines, so say what needs a Linux run); keep `CHANGELOG.md`
"Unreleased" current.
