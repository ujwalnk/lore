#!/usr/bin/env bash
# update_project.sh - apply a zip of AI-made changes on top of this project.
#
#   ./update_project.sh <zip> [--dry-run] [--force]
#
#   --dry-run, -n   show what would happen; nothing is written, deleted or committed
#   --force, -f     skip the uncommitted-changes check (needed when there is no terminal)
#
# Paths in the zip are relative to the project root (the folder this script lives in). Files in the
# zip are copied in, overwriting files with the same path; missing folders are created.
# Deletes: the zip carries .deleted_files.ls at its root, one project-relative file path per line
# (blank lines and lines starting with '#' are ignored). Only the listed files are deleted - never
# folders, never anything else that is merely missing from the zip. The list itself is not copied.
# Git: if the repo has uncommitted changes you are asked to stop, check in first, or override.
# Safety: files ending in .stub or containing "<redacted>" are refused, so a redacted copy can
# never overwrite a real file. Works with bash 3.2 (macOS default).
set -euo pipefail

ICON_SUCCESS="🟩 "; ICON_WARNING="🟧 "; ICON_ERROR="🟥 "
DELETED_LIST=".deleted_files.ls"
die() { echo "${ICON_ERROR}Error: $*" >&2; exit 1; }

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$ROOT"

ZIP=""; DRY=0; FORCE=0
for a in "$@"; do
  case "$a" in
    -n|--dry-run) DRY=1 ;;
    -f|--force) FORCE=1 ;;
    -h|--help) sed -n '2,/^set -euo/p' "$0" | sed '$d' | sed 's/^# \{0,1\}//'; exit 0 ;;
    -*) die "unknown option '$a'" ;;
    *) [ -z "$ZIP" ] || die "only one zip can be given"; ZIP="$a" ;;
  esac
done
[ -n "$ZIP" ] || die "usage: ./update_project.sh <zip> [--dry-run] [--force]"
[ -f "$ZIP" ] || die "zip not found: $ZIP"
command -v unzip >/dev/null || die "unzip is not installed"

echo "Project : $ROOT"
echo "Zip     : $ZIP"
[ "$DRY" -eq 0 ] || echo "Mode    : dry run (nothing is written, deleted or committed)"

# Refuse zips that could write outside the project.
if unzip -Z1 "$ZIP" | grep -Eq '^/|(^|/)\.\.(/|$)'; then
  die "the zip contains absolute or '..' paths - refusing to extract it"
fi

TMP="$(mktemp -d "${TMPDIR:-/tmp}/update_project.XXXXXX")"
DIRTY="$(mktemp)"
trap 'rm -rf "$TMP" "$DIRTY"' EXIT
unzip -q "$ZIP" -d "$TMP"
rm -rf "$TMP/__MACOSX"

# Drop one wrapper folder (e.g. "myproject/lib/..." -> "lib/...") but leave a real top-level
# folder such as lib/ alone.
SRC="$TMP"
TOP=()
for e in "$TMP"/* "$TMP"/.[!.]*; do [ -e "$e" ] && TOP+=("$e"); done
if [ "${#TOP[@]}" -eq 1 ] && [ -d "${TOP[0]}" ]; then
  name="$(basename "${TOP[0]}")"
  wrapper=0
  if [ "$name" = "$(basename "$ROOT")" ]; then
    wrapper=1
  elif [ ! -e "$ROOT/$name" ]; then
    for m in pubspec.yaml pyproject.toml package.json requirements.txt lib src; do
      [ -e "${TOP[0]}/$m" ] && wrapper=1
    done
  fi
  [ "$wrapper" -eq 0 ] || SRC="${TOP[0]}"
fi

# ---------------------------------------------------------------------------
# 0. Git check: warn about uncommitted work before touching anything
# ---------------------------------------------------------------------------
git_check() {
  command -v git >/dev/null 2>&1 || return 0
  if ! git -C "$ROOT" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
    echo "${ICON_WARNING}Not a git repository - skipping the uncommitted-changes check."
    return 0
  fi
  # Stray zips (the context zip, the update zip) do not count as work.
  git -C "$ROOT" status --short | grep -vE '^\?\? .*\.zip$' >"$DIRTY" || true
  [ -s "$DIRTY" ] || { echo "${ICON_SUCCESS}Git is clean."; return 0; }

  echo "${ICON_WARNING}You have uncommitted changes in git:"
  head -n 15 "$DIRTY" | sed 's/^/    /'
  [ "$(wc -l <"$DIRTY")" -le 15 ] || echo "    ... and $(($(wc -l <"$DIRTY") - 15)) more"

  # The real danger: files in the zip that would overwrite uncommitted edits.
  local clash=0 rel
  while IFS= read -r -d '' f; do
    rel="${f#$SRC/}"
    if cut -c4- "$DIRTY" | grep -qxF "$rel"; then
      [ "$clash" -eq 1 ] || echo "${ICON_ERROR}This zip would overwrite files that have uncommitted changes:"
      echo "    $rel"; clash=1
    fi
  done < <(find "$SRC" -type f -not -name '.DS_Store' -print0)

  [ "$DRY" -eq 0 ] || { echo "(dry run: no prompt)"; return 0; }
  [ "$FORCE" -eq 0 ] || { echo "${ICON_WARNING}--force given: continuing anyway."; return 0; }
  [ -t 0 ] || die "uncommitted changes and no terminal to ask you. Commit first, or re-run with --force."

  local ans msg
  while true; do
    printf 'What now?  [s] stop   [c] check in everything first   [o] override and continue   (default s): '
    read -r ans || ans="s"
    case "$ans" in
      ""|s|S) echo "Stopped. Nothing was changed."; exit 1 ;;
      c|C)
        printf 'Commit message [checkpoint before update]: '
        read -r msg || msg=""
        [ -n "$msg" ] || msg="checkpoint before update"
        git -C "$ROOT" add -A -- . ':(exclude)project_context.zip' \
          && git -C "$ROOT" commit -q -m "$msg" \
          || die "check-in failed. Nothing was changed."
        echo "${ICON_SUCCESS}Checked in."; return 0 ;;
      o|O) echo "${ICON_WARNING}Overriding: continuing with uncommitted changes."; return 0 ;;
      *) echo "Please answer s, c or o." ;;
    esac
  done
}
git_check

# ---------------------------------------------------------------------------
# 1. Copy / overwrite
# ---------------------------------------------------------------------------
new=0; updated=0; same=0; refused=0
while IFS= read -r -d '' src; do
  rel="${src#$SRC/}"
  [ "$rel" != "$DELETED_LIST" ] || continue
  case "$rel" in
    *.stub) echo "${ICON_ERROR}refused  $rel (a .stub file is a redacted copy, never applied)"; refused=$((refused + 1)); continue ;;
  esac
  if grep -qI '<redacted>' "$src" 2>/dev/null; then
    echo "${ICON_ERROR}refused  $rel (contains <redacted> - it would overwrite real values)"; refused=$((refused + 1)); continue
  fi
  dst="$ROOT/$rel"
  if [ ! -e "$dst" ]; then
    echo "${ICON_SUCCESS}new      $rel"; new=$((new + 1))
  elif cmp -s "$src" "$dst"; then
    same=$((same + 1))
    if [ -x "$src" ] && [ ! -x "$dst" ]; then
      echo "${ICON_SUCCESS}chmod +x $rel"
      [ "$DRY" -eq 1 ] || chmod +x "$dst"
    fi
    continue
  else
    echo "${ICON_WARNING}updated  $rel"; updated=$((updated + 1))
  fi
  if [ "$DRY" -eq 0 ]; then
    [ ! -d "$dst" ] || die "'$rel' is a folder in the project but a file in the zip"
    mkdir -p "$(dirname "$dst")"
    cp "$src" "$dst"
    [ ! -x "$src" ] || chmod +x "$dst"
  fi
done < <(find "$SRC" -type f -not -path '*/__MACOSX/*' -not -name '.DS_Store' -print0 | sort -z)

# ---------------------------------------------------------------------------
# 2. Delete the files listed in .deleted_files.ls
# ---------------------------------------------------------------------------
deleted=0; gone=0; skipped=0
if [ -f "$SRC/$DELETED_LIST" ]; then
  while IFS= read -r line || [ -n "$line" ]; do
    line="$(printf '%s' "$line" | sed 's/\r$//; s/^[[:space:]]*//; s/[[:space:]]*$//')"
    case "$line" in ''|'#'*) continue ;; esac
    rel="${line#./}"
    case "$rel" in
      /*|..|../*|*/..|*/../*) echo "${ICON_ERROR}skipped  $line (not a path inside the project)"; skipped=$((skipped + 1)); continue ;;
    esac
    dst="$ROOT/$rel"
    if [ -e "$SRC/$rel" ]; then
      echo "${ICON_WARNING}skipped  $rel (listed as deleted, but the zip also contains it)"; skipped=$((skipped + 1))
    elif [ -d "$dst" ] && [ ! -L "$dst" ]; then
      echo "${ICON_WARNING}skipped  $rel (is a folder - only files are deleted)"; skipped=$((skipped + 1))
    elif [ -e "$dst" ] || [ -L "$dst" ]; then
      echo "${ICON_WARNING}deleted  $rel"; deleted=$((deleted + 1))
      [ "$DRY" -eq 1 ] || rm -f "$dst"
    else
      echo "         already gone: $rel"; gone=$((gone + 1))
    fi
  done < "$SRC/$DELETED_LIST"
else
  echo "${ICON_WARNING}no $DELETED_LIST in the zip - nothing deleted"
fi

echo "Done    : $new new, $updated updated, $same unchanged, $deleted deleted ($gone already gone, $skipped skipped), $refused refused."
[ "$DRY" -eq 1 ] || echo "Review with 'git status' / 'git diff', then commit. Deleted files show up as deletions in git."