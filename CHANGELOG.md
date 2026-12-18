# Changelog

All notable changes to BTT Workbench. Versions are written as BTT-Writer
writes its own, `<release>+<build>`, where the build number is the git
commit count (see [README](README.md#building)).

Each release's section below is also its release notes on GitHub.

## Unreleased

- Windows: BTT Workbench now comes with its own git (MinGit 2.56.1), in
  the `git` folder beside the program. Merging a `.tstudio` package or a
  WACS download into an existing project needs git 2.38 or newer, and the
  Git for Windows that BTT-Writer installs is 2.33. BTT-Writer's Git and
  the PATH are not changed. The installer no longer asks for Git for
  Windows.

- When git is missing or older than 2.38, BTT Workbench says so when it
  starts, with what to do on that system (macOS: a button to install
  Apple's Command Line Tools), and `btw` says so before running a module.
  "Don't show this again" or `btw settings --hide-git-warning` stops it;
  `--show-git-warning` brings it back. `settings` also shows which git is
  used and its version.

- Fix (Windows): a download in `library-languages` or `library-sources`
  could wait for ever (seen once in seven test runs): Windows' automatic
  proxy lookup has no time limit. Workbench no longer looks up a proxy
  for this computer itself, and a download that gets no answer for five
  minutes is now reported as failed.

- Fix (Windows): merging a `.tstudio` package into an existing project
  failed with "Merge failed: git commit" and left the project as it was,
  although the merge itself had worked. Git for Windows checks files out
  with CRLF line ends; the merged manifest, written with LF, looked changed
  to git but there was nothing to commit. The same could stop an upload,
  a language change or a repair that commits loose work first.

- Fix (Windows): a git argument holding both a space and a double quote
  (a file name or setting with quotes in it) reached git split into
  several, and an empty one was dropped. Workbench now quotes every
  argument itself, by the rules Windows programs use to split them.

- Fix (Windows): git run in a folder that does not exist stopped
  Workbench with "Failed to execute ... : 267". It is now an ordinary git
  error, as on Linux and macOS.

- Fix (Windows): importing, downloading or renaming a project now and
  then failed with "Could not move ... Nothing changed." when Windows
  briefly would not let the new project folder be moved. The move is now
  retried for about a second, and if it still fails the message says why.

## 0.3.1+69 — 2026-12-16

The first three problems below were found and fixed by Claude, an AI
model by Anthropic, in a review Craig Oliver asked it to do.

- Security: a `.tstudio` package can no longer make git run commands of
  its own. The import (and its check, which runs by itself when a package
  is double-clicked) used the git settings and hooks that came inside the
  package. Now only the history is kept from a package's `.git` folder;
  its settings are replaced by git's defaults plus the translator's name
  and email and `core.autocrlf`, as BTT-Writer writes them. A package
  whose `.git` is a file instead of a folder is refused.

- Security: a `.tstudio` package holding a symbolic link, or two entries
  for the same file, is refused before anything is unpacked. A link could
  change files outside the import's work folder.

- Security (Linux): web access checks the server's certificate and name.
  Until now any certificate was accepted, so on an untrusted network the
  WACS password or saved login could be taken. A refused connection says
  why ("the server's certificate was not accepted: …").

- Security: Workbench's git commands no longer run a project's own
  fsmonitor command, hooks, credential helpers or commit signing, whatever
  its `.git/config` says. That covers projects that did not come through
  tstudio-import, such as ones imported by BTT-Writer or copied in by hand.

- projects: warns about git settings and hooks in a project that can run
  commands (fsmonitor, hooks, filter, diff and merge drivers, credential
  helpers, ssh commands, includes). BTT-Writer never sets them, and its
  own git commands would run them.

- wacs-download and tstudio-import: projects marked format version 6 are
  upgraded on the way in, as BTT-Writer Desktop's migrator does, instead
  of refused. Most of them only have an old number: BTT-Writer before
  1.6.0 marked every new project, USFM imports too, as version 6 (all 7
  Kashmiri version 6 repos on WACS were like that). In the real old
  layout, 00/ moves to front/ and the last chapter's 00.txt to that
  chapter's last chunk in en_ulb; where that would overwrite different
  text, or en_ulb is missing, the project is skipped. Versions 5 and older
  are still refused.

- projects: a version 6 project is reported as the real old layout (and
  what BTT-Writer will move) or as only an old number.

- wacs-download and tstudio-import: an upgraded project no longer says
  the copy had uncommitted changes; the upgrade is its own commit.

## 0.3.0+62 — 2026-10-30

- text-check: quote-mark checks of Workbench's own (`--skip quote-marks`
  turns them off). A book's quote style is compared with its source's,
  with how consistently the book keeps to its own: the marks used (“…”,
  „…“, «…», 「…」, "…", ''…''), sentence-ending punctuation after or before
  the closing quote, and spaces inside guillemets. Also chapters whose
  quote marks do not pair up where the source's do, and free-floating
  ‹ „ ‚ 「 」, which usfm-tools' checks leave out.

- text-check: punctuation after the closing quote (verifyUSFM's 50) is no
  longer listed for a verse whose source verse has it too; such verses
  are counted on one line. Of the Chibangwe books (pt-br sources), 861 of
  912 were like their source.

- macOS: BTT Workbench runs on Macs (Apple Silicon and Intel, macOS 11
  or later), as a disk image with the app; the command-line `btw` is
  inside it. Web access uses macOS's own networking, BTT-Writer is
  recognised as running, and double-clicking a `.tstudio` file opens it
  in the import. The app is not notarized yet: see "Read me first" in
  the disk image.

- The interface language chosen in the GUI is remembered for the next
  start (and used by btw too); before that, the language chosen in the
  Windows installer, then the system language. `--lang` still overrides.

- Installers: a `.deb` for Linux (installs to `/opt/btt-workbench`, with
  a menu entry, icon and the `.tstudio` file type) and a setup `.exe` for
  Windows (for all users or just the current one, Start menu, optional
  desktop shortcut, `.tstudio` file type and btw on the PATH, uninstaller;
  warns when Git for Windows is missing). `tools/release.sh` makes both.
  They replace `tools/install-desktop.sh`, which is gone: if you used it,
  run `rm ~/.local/share/applications/btt-workbench.desktop
  ~/.local/share/mime/packages/btt-workbench-tstudio.xml` before
  installing the `.deb`, or its old menu entry hides the new one.

- Spanish translation (`locale/es`), machine-made for testing the
  translation support; it needs review by a Spanish speaker before it is
  relied on. `btw --lang es`, or the GUI's language setting.

- tstudio-import: a package whose entries are marked as made on macOS
  (as FPC's zip code writes them there) no longer unpacks with unreadable
  files ("Permission denied" on manifest.json).

- text-check on ARM (the Android app, Apple Silicon Macs): patterns with
  a count such as `{0,11}` used the wrong count, because the regex engine
  read it from the wrong place on CPUs that need aligned memory access.

- The programs have an icon (the hammer in a blue hexagon): on Windows
  for btt-workbench.exe and btw.exe, and as the GUI's window icon.

- text-check: a verse bridge of three or more verses (`\v 23-25`) is no
  longer reported as "Verses out of order".

- text-check: 3 John 1:15 and Revelation 12:18 are no longer reported
  as "Verse numbers past the end of the chapter". Many Bibles number the
  ends of those chapters one verse further than the table usfm-tools
  uses, and verifyUSFM allows them too.

- projects: chunking and verse markers are reported per source, each
  saying what is extra, missing (missing chunks whose verses are in
  other chunks apart) and outside its chunks, or that nothing is, then
  which source the project matches. A project that matches a listed
  source and only chunks differently from en_ulb (Chimanika John follows
  pt-br_jhn_blv) is no longer reported as a problem; the en_ulb line
  says what would be lost if it were opened with en_ulb.

- cross-check, other languages: a verse or chunk two projects share is
  reported only on the project that had it later, by both projects' git
  history, with the commit that brought it in; a rewording only if the
  other text read that way first. Chimanika Mark 01-13 (Chibangwe 3 John
  13-15, pasted in October 2026) is reported on Mark alone. Compared the
  other way, the Bemba repos no longer show 10 verses "reworded to read
  like Bwile" in 2022, before Bwile had that wording. Without history on
  either side both are reported, marked as unknown order.
- projects: chunk files that no compared source has are listed with the
  commit that added each and how it begins. `--remove-extra-chunks`
  ("Remove extra chunks") deletes them on Run, with their finished marks,
  in one commit (loose work is committed first); a chunk holding verses
  no other chunk has is kept and named.

- projects: verse markers are always compared with en_ulb as well, not
  only with the source the project follows (a project following another
  source's chunking was never compared with English); reported on a line
  of its own. Each text project's report names the sources it was
  compared with, so a clean one shows en_ulb was looked at.
- projects: a `.git` folder that has lost `HEAD`, `config` or its index
  while its history is intact (as an incomplete copy leaves it; git then
  does not see a repository at all) is reported, and rebuilt on Run: HEAD
  on master, git's default config, the index from the last commit. The
  files are not touched, and nothing is kept unless `git fsck` finds the
  history whole.
- New modules **library-languages** ("Update target languages") and
  **library-sources** ("Update source list"): BTT-Writer's Update
  Languages and Update Sources, downloading catalogs several at once
  (languages about 1.5 s, sources about 30 s where BTT-Writer takes 3.5 to
  5.5 minutes), writing the rows BTT-Writer would write. They report what
  changed (languages or resources added, removed and changed, and projects
  whose language code goes), and replace BTT-Writer's index.sqlite only
  while BTT-Writer is not running, keeping the old one beside it; or write
  elsewhere (`--output`), or only report (Check).
- WACS and catalog access on Linux get past Cloudflare on
  cdn.bibletranslationtools.org, and JSON with `\u` escapes keeps its
  non-ASCII text.
- GUI: the language, book and type filters, and the WACS owner, are
  pickers: editable drop-downs that complete what is typed, list the
  matches and still take anything (each value of a comma-separated list on
  its own). The projects modules offer what the projects folder holds;
  Download from WACS offers every language in BTT-Writer's language
  database, every book and the usual types, and after Find what WACS has.
- New module **language-change** ("Change project language"): gives the
  checked projects another language code, name or text direction, so a
  language's projects agree (Udmurt projects under two names, Chimanika
  under two codes). It changes and commits each manifest and renames the
  folder for a new code; WACS is not changed.
- projects: warns about language codes that are not well-formed BCP 47
  (Scripture Burrito needs them; mxc-MZ-chimanika and udm-x-norudmurt are
  not), and notes a language's projects under several names or codes.
  `--language` also takes a first part such as `mxc`.
- cross-check: book titles that another book has (or had first) and
  chapter titles with another chapter's number are reported. Titles were
  too short for the copied-text check, and the Chimanika damage had
  changed several (Luke and Mark both "JudaBERU", Acts and John
  "Marako"). Spaces don't count, and a title another book got in the
  same session counts even after that book was put right. cross-repair
  offers every title found: a book title goes back to the last earlier
  title of its own (not another book's, not set in the same session), a
  chapter title to an earlier version with its number or gets its number
  corrected; a title with nothing to go back to is left to fix by hand.
- cross-check can also compare with other languages: `--other-languages`
  (projects of other languages in the projects folder), `--sources`
  (BTT-Writer's source texts of the same books) and `--compare-dir`
  (projects in other folders, such as a neighbouring language's repos).
  It reports verses the same as another language's, verses reworded to
  read like another language's, and chunks taken from another language.
  On the Bwile 1 Peter and 1 John repos compared with Bemba it finds the
  8 verses reworded towards the Bemba Bible in October 2026, and nothing
  else.
- cross-check and cross-repair: a language's projects are compared
  together even when they carry different codes that share their first
  part. Chimanika's Luke (`mxc-MZ-chimanika`) had been compared only with
  itself, so text pasted into it from Mark and Acts (`mxc-MZ-x-manika`)
  went unreported. A warning now names the codes, and `--language` takes
  a first part such as `mxc` and only limits what is reported.
- Tests: the test program exits with 1 on any failure (a failure count of
  256 used to wrap round to exit code 0).

## 0.2.0+26 — 2026-10-16

First release. BTT Workbench is the successor to
[BTT-Manager](https://github.com/mondele/BTT-Manager): a toolbox for
technicians supporting BTT-Writer users. Every tool (module) runs from
the command line (`btw <module>`) and from the desktop program
(`btt-workbench`).

### Downloads

| File | For |
|------|-----|
| `btt-workbench-0.2.0+26-win64.zip` | Windows 10/11, 64-bit: `btt-workbench.exe` (desktop) and `btw.exe` (command line) |
| `btt-workbench-0.2.0+26-linux-x86_64.tar.gz` | Linux, 64-bit: `btt-workbench` and `btw` |

Both need git 2.38 or newer (the BTT-Writer installer sets it up on
Windows). The Windows programs use only DLLs that come with Windows. On
Linux the desktop program needs GTK2, and WACS access needs OpenSSL 3.

### Modules

- **projects**: lists BTT-Writer projects and their problems: unreadable
  or damaged manifests, folder names that don't match, missing or damaged
  git history (`--deep-git` runs `git fsck`), unresolved conflicts,
  finished chunks with no file, chunking that doesn't match the source,
  verse markers in the wrong chunk, and language names, directions and
  codes that lag BTT-Writer's language database. Moves projects on git
  branch `main` to `master`, the only branch BTT-Writer uses.
- **tstudio-import**: imports one or more `.tstudio` packages the way
  BTT-Writer 1.6.0 does. The check reports whether each project is new,
  up to date or needs merging, and which chunks would conflict, taking
  several packages in order. On Linux, `.tstudio` files can open in BTT
  Workbench with a double-click (`tools/install-desktop.sh`).
- **ulb2reg**: converts a project from ULB to REG.
- **settings**: shows and saves where BTT-Writer's data and bundled
  source texts are; finds installs in the usual places.
- **wacs-account**: logs in to WACS and keeps only a login token, never
  the password.
- **wacs-download**: finds projects on WACS by language, book, type and
  owner, shows each repo's BIEL state (Primary, Active, Inactive), and
  downloads the chosen ones, merging into existing projects as BTT-Writer
  does.
- **wacs-upload**: uploads the chosen projects to WACS in one run, as
  BTT-Writer's Upload does, and skips or merges when WACS has newer work.
- **text-check**: the translation checks of usfm-tools' `verifyUSFM`
  (Larry Versaw), run straight on BTT-Writer chunk files: verses,
  markers, punctuation, quotes, numbers, capitals, footnotes, possible
  section titles, and verses that look untranslated compared with the
  source. Gives the same results as the current Python on all of its
  test cases, in less time and memory.
- **cross-check**: finds text copied from one book into another within a
  language, using each project's git history to tell which book had it
  first and which commit brought it in. Real parallels (Kings and
  Chronicles, the gospels) are left out.
- **cross-repair**: repairs what cross-check finds, one chunk at a time:
  a damaged chunk gets its earlier version back, and a chunk the damage
  added is removed. Chunks edited since are left alone. Each project gets
  one commit, made as the WACS user logged in (else "BTT Workbench").
  Upload afterwards with wacs-upload; the devices that sent the damage
  must delete the project and import it again.

### Desktop program

- Find, Check and Run work in the background, so the window stays
  responsive during slow WACS requests.
- **Save report…** writes a module's output to a text file, headed by
  the version, module, date and options (passwords left out).
- The version shows in the window title, in saved reports and in the
  Windows file properties.

### Known limits

- Uploading to the live WACS server has not yet been tried end to end.
- WACS access from the Windows build (through WinHTTP) has not yet been
  tested on Windows; the rest of the Windows build has.
- The interface is translatable (gettext `.po` files), but no
  translations are included yet.
