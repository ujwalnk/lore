#!/usr/bin/env bash
# update_project.sh - apply a zip of AI-made changes on top of this project.
#
#   ./update_project.sh <zip> [--dry-run] [--force] [--keep] [--max-age SECONDS] [--allow-old]
#                      [--ignore-timestamp]
#
#   --dry-run, -n        show what would happen; nothing is written, deleted or committed
#   --force, -f          skip the uncommitted-changes check (needed when there is no terminal)
#   --keep, -k           keep the zip after a successful update (default: the zip is deleted)
#   --max-age SECONDS    refuse a zip file older than this (default 60)
#   --allow-old          skip the age check
#   --ignore-timestamp   skip the CLAUDE.md sync-timestamp check
#
# Freshness: only a zip whose file is at most 60 seconds old is applied, so an old download is
# never applied by mistake. Download the zip, then run this script right away.
# Order: line 1 of CLAUDE.md is "<!-- sync-timestamp: N (UTC date) -->". The zip's CLAUDE.md must
# carry an N strictly greater than the project's, otherwise the zip is refused (old, already
# applied, or built from an out-of-date context). Applying the zip installs its CLAUDE.md, so the
# stamp only ever moves forward and zips can never conflict.
# After a successful run the zip is deleted (unless --keep). It is kept if anything was refused.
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

START_DIR="$PWD"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$ROOT"

ZIP=""; DRY=0; FORCE=0; KEEP=0; MAX_AGE=60; ALLOW_OLD=0; IGNORE_TS=0
while [ $# -gt 0 ]; do
  case "$1" in
    -n|--dry-run) DRY=1 ;;
    -f|--force) FORCE=1 ;;
    -k|--keep) KEEP=1 ;;
    --allow-old) ALLOW_OLD=1 ;;
    --ignore-timestamp) IGNORE_TS=1 ;;
    --max-age) [ $# -ge 2 ] || die "--max-age needs a number of seconds"; MAX_AGE="$2"; shift ;;
    --max-age=*) MAX_AGE="${1#--max-age=}" ;;
    -h|--help) sed -n '2,/^set -euo/p' "$ROOT/$(basename "${BASH_SOURCE[0]}")" | sed '$d' | sed 's/^# \{0,1\}//'; exit 0 ;;
    -*) die "unknown option '$1'" ;;
    *) [ -z "$ZIP" ] || die "only one zip can be given"; ZIP="$1" ;;
  esac
  shift
done
[ -n "$ZIP" ] || die "usage: ./update_project.sh <zip> [--dry-run] [--force] [--keep] [--max-age SECONDS]"
case "$MAX_AGE" in ''|*[!0-9]*) die "--max-age must be a whole number of seconds" ;; esac
# A relative zip path is relative to where you ran the script, not to the project root.
case "$ZIP" in /*) ;; *) ZIP="$START_DIR/$ZIP" ;; esac
[ -f "$ZIP" ] || die "zip not found: $ZIP"
command -v unzip >/dev/null || die "unzip is not installed"

echo "Project : $ROOT"
echo "Zip     : $ZIP"
[ "$DRY" -eq 0 ] || echo "Mode    : dry run (nothing is written, deleted or committed)"

# ---------------------------------------------------------------------------
# Freshness: the zip file must be at most MAX_AGE seconds old (by its modification time, i.e.
# when it landed on this machine). Protects against applying a stale zip from Downloads.
# ---------------------------------------------------------------------------
file_mtime() { stat -c %Y "$1" 2>/dev/null || stat -f %m "$1"; }
age_check() {
  [ "$ALLOW_OLD" -eq 0 ] || { echo "${ICON_WARNING}--allow-old given: skipping the zip age check."; return 0; }
  local mtime now age msg
  mtime="$(file_mtime "$ZIP")" || die "cannot read the modification time of $ZIP"
  now="$(date +%s)"; age=$((now - mtime))
  if [ "$age" -le "$MAX_AGE" ]; then   # a negative age (clock skew) also passes
    echo "${ICON_SUCCESS}Zip is ${age}s old (limit ${MAX_AGE}s)."; return 0
  fi
  msg="the zip is ${age}s old; only zips up to ${MAX_AGE}s old are applied. Download it again (or use --allow-old / --max-age N)."
  if [ "$DRY" -eq 1 ]; then echo "${ICON_WARNING}Dry run: a real run would refuse this - $msg"; return 0; fi
  die "$msg"
}
age_check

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
# Order: CLAUDE.md line 1 carries "<!-- sync-timestamp: N (...) -->". The zip's N must be
# strictly greater than the project's N.
# ---------------------------------------------------------------------------
read_stamp() {
  [ -f "$1" ] || return 0
  sed -n 's/^<!-- sync-timestamp:[[:space:]]*\([0-9][0-9]*\).*-->[[:space:]]*$/\1/p' "$1" | head -n 1 || true
}
stamp_check() {
  [ "$IGNORE_TS" -eq 0 ] || { echo "${ICON_WARNING}--ignore-timestamp given: skipping the sync-timestamp check."; return 0; }
  local new old problem=""
  new="$(read_stamp "$SRC/CLAUDE.md")"; old="$(read_stamp "$ROOT/CLAUDE.md")"
  if [ -z "$new" ]; then
    problem="the zip's CLAUDE.md has no sync-timestamp line, so its order cannot be checked"
  elif [ -n "$old" ] && [ "$new" -le "$old" ]; then
    problem="the zip's sync timestamp ($new) is not newer than the project's ($old): it is an old or already-applied zip"
  fi
  if [ -z "$problem" ]; then
    if [ -z "$old" ]; then echo "${ICON_WARNING}Project CLAUDE.md has no sync timestamp yet - accepting $new as the first."
    else echo "${ICON_SUCCESS}Sync timestamp $old -> $new."; fi
    return 0
  fi
  if [ "$DRY" -eq 1 ]; then echo "${ICON_WARNING}Dry run: a real run would refuse this - $problem."; return 0; fi
  die "$problem. Ask for a fresh zip built from a fresh context (or use --ignore-timestamp)."
}
stamp_check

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
if [ "$DRY" -eq 1 ]; then
  :
elif [ "$KEEP" -eq 1 ]; then
  echo "Zip kept: $ZIP (--keep)"
elif [ "$refused" -gt 0 ] || [ "$skipped" -gt 0 ]; then
  echo "${ICON_WARNING}Zip kept because some entries were refused or skipped - check them first: $ZIP"
else
  rm -f "$ZIP"
  echo "${ICON_SUCCESS}Zip deleted: $ZIP (use --keep to keep it)"
fi
[ "$DRY" -eq 1 ] || echo "Review with 'git status' / 'git diff', then commit. Deleted files show up as deletions in git."
