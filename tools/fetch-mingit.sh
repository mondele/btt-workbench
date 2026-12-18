#!/usr/bin/env bash
# Unpack MinGit (Git for Windows' minimal, no-install git) for the Windows
# packages, and print the folder it is in. The zip is downloaded once into
# ~/.cache/btt-workbench and checked against the SHA-256 that Git for
# Windows published with the release.
#
#   tools/fetch-mingit.sh <empty folder>    -> <folder> holds cmd/git.exe ...
#
# Workbench looks for git\cmd\git.exe beside its program (WBGit.BundledGit)
# before git on the PATH, so BTT-Writer's older Git for Windows (2.33, too
# old for git merge-tree --write-tree) is not used and not changed.
#
# To move to a newer MinGit: take the version and the MinGit-*-64-bit.zip
# hash from https://github.com/git-for-windows/git/releases and test the
# Windows build with it (TestCore with BTW_GIT pointing at it) first.

set -euo pipefail

MINGIT_VERSION=2.56.1.2
MINGIT_TAG=v2.56.1.windows.2
MINGIT_SHA256=e9a9cad9be796c049d2bf709aadb728d85615011675b8e0c67548bda66f30d28

DEST="${1:?usage: tools/fetch-mingit.sh <empty folder>}"
ZIP_NAME="MinGit-$MINGIT_VERSION-64-bit.zip"
URL="https://github.com/git-for-windows/git/releases/download/$MINGIT_TAG/$ZIP_NAME"
CACHE="${XDG_CACHE_HOME:-$HOME/.cache}/btt-workbench"
ZIP="$CACHE/$ZIP_NAME"

command -v unzip >/dev/null || { echo "error: unzip not found" >&2; exit 1; }
mkdir -p "$CACHE"
if [[ ! -f "$ZIP" ]] || ! echo "$MINGIT_SHA256  $ZIP" | sha256sum -c --status; then
  echo "Downloading $ZIP_NAME..." >&2
  curl -fsSL --retry 3 -o "$ZIP.part" "$URL"
  echo "$MINGIT_SHA256  $ZIP.part" | sha256sum -c --status ||
    { rm -f "$ZIP.part"; echo "error: $ZIP_NAME does not match its published SHA-256" >&2; exit 1; }
  mv "$ZIP.part" "$ZIP"
fi

mkdir -p "$DEST"
unzip -q -o "$ZIP" -d "$DEST"
[[ -f "$DEST/cmd/git.exe" ]] || { echo "error: no cmd/git.exe in $ZIP_NAME" >&2; exit 1; }

# Git is GPLv2: say what this is and where its source is.
cat > "$DEST/README-BTT-Workbench.txt" <<EOF
This folder is MinGit $MINGIT_VERSION, the minimal Git for Windows, as
published at
  $URL
(SHA-256 $MINGIT_SHA256), unchanged. BTT Workbench runs git from here;
nothing is added to the PATH, and any other Git on this computer (such as
the one BTT-Writer installs) is left as it is.

Git is free software under the GNU General Public License, version 2: see
LICENSE.txt in this folder. Its source code, and the source of the other
components MinGit includes, is at
  https://github.com/git-for-windows/git/tree/$MINGIT_TAG
  https://github.com/git-for-windows/build-extra
EOF
echo "$DEST"
