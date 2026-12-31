#!/usr/bin/env bash
# make_context.sh - build project_context.zip: only the files an AI needs to understand this project.
#
#   ./make_context.sh          build the zip in the project root
#   ./make_context.sh --list   show what would go in, build nothing
#
# When the zip is built, its absolute path is copied to the clipboard with pbcopy (macOS), so you
# can paste it straight into the upload dialog. Without pbcopy the path is just printed.
#
# CLAUDE.md line 1 holds "<!-- sync-timestamp: N (...) -->": the order stamp that update zips are
# checked against. It is shown in PROJECT_TREE.txt; keep CLAUDE.md in INCLUDE_FILES.
#
# Never included: secrets, env files, keys, caches, build output, .git.
# Config files that hold secrets go in STUB_FILES: they are added as "<name>.stub" with every
# secret value replaced by "<redacted>". Your real files are never touched.
# Works with bash 3.2 (macOS default). Needs: zip, perl.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$ROOT"
OUT="project_context.zip"

LIST_ONLY=0
case "${1:-}" in
  --list|-l) LIST_ONLY=1 ;;
  "") ;;
  *) echo "Usage: $0 [--list]" >&2; exit 1 ;;
esac

# ===== PROJECT PROFILE - the only part that changes between projects =====
INCLUDE_DIRS=(lib assets test android/app/src/main/kotlin android/app/src/main/res)
INCLUDE_FILES=(pubspec.yaml pubspec.lock analysis_options.yaml CLAUDE.md README.md .gitignore android/app/build.gradle.kts android/app/src/main/AndroidManifest.xml)
# Files that contain secret values. Sent as redacted "<name>.stub" copies, e.g. (config/app.toml)
STUB_FILES=()
# Extra regex (grep -E) for values that must never leave this machine. Leave "" if none.
EXTRA_LEAK_PATTERN=""
# ===== END PROFILE =====

EXCLUDE_DIRS=(.git .dart_tool build node_modules __pycache__ .pytest_cache .venv venv .idea .gradle Pods)
EXCLUDE_NAMES=('.DS_Store' '.env*' '*.pem' '*.key' '*.p12' '*.pfx' '*.jks' '*.keystore' '*.mobileprovision'
  'id_rsa*' 'google-services.json' 'GoogleService-Info.plist' 'key.properties' '*.log' '*.pyc'
  '*.sqlite' '*.sqlite3' 'project_context.zip' 'update*.zip')

command -v zip >/dev/null 2>&1 || { echo "'zip' is not installed" >&2; exit 1; }
command -v perl >/dev/null 2>&1 || { echo "'perl' is not installed" >&2; exit 1; }

STAGE="$(mktemp -d)"
LIST="$(mktemp)"
trap 'rm -rf "$STAGE" "$LIST"' EXIT

# The sync timestamp N from line "<!-- sync-timestamp: N (...) -->" of a file (empty if none).
read_stamp() {
  [ -f "$1" ] || return 0
  sed -n 's/^<!-- sync-timestamp:[[:space:]]*\([0-9][0-9]*\).*-->[[:space:]]*$/\1/p' "$1" | head -n 1 || true
}

is_stub() {
  local f="$1" s
  for s in ${STUB_FILES[@]+"${STUB_FILES[@]}"}; do
    [ "$f" = "$s" ] && return 0
  done
  return 1
}

# Replace the value of any key whose name looks secret (KEY=v, key: v, "key": "v") with "<redacted>".
redact() {
  perl -pe 's/^(\s*["\x27]?[\w.-]*(?:secret|password|passwd|token|api_?key|private_?key|credential|crypto|salt|dsn)[\w.-]*["\x27]?\s*[=:]\s*).*?(,?)\s*$/$1"<redacted>"$2\n/i' "$1"
}

# 1. Collect files (secret-looking names and noise are filtered out).
find_args=()
for n in "${EXCLUDE_NAMES[@]}"; do find_args+=(-not -name "$n"); done
for d in "${EXCLUDE_DIRS[@]}"; do find_args+=(-not -path "*/$d/*"); done

for d in ${INCLUDE_DIRS[@]+"${INCLUDE_DIRS[@]}"}; do
  if [ -d "$d" ]; then
    find "$d" -type f "${find_args[@]}" | sort | while IFS= read -r f; do
      is_stub "$f" || echo "$f"
    done >>"$LIST"
  else
    echo "skipping (not found): $d" >&2
  fi
done
for f in ${INCLUDE_FILES[@]+"${INCLUDE_FILES[@]}"}; do
  if [ -f "$f" ]; then
    is_stub "$f" || echo "$f" >>"$LIST"
  else
    echo "skipping (not found): $f" >&2
  fi
done

STUBBED=()
for s in ${STUB_FILES[@]+"${STUB_FILES[@]}"}; do
  if [ -f "$s" ]; then STUBBED+=("$s"); else echo "skipping stub (not found): $s" >&2; fi
done

if [ "$LIST_ONLY" -eq 1 ]; then
  sort "$LIST"
  for s in ${STUBBED[@]+"${STUBBED[@]}"}; do echo "$s.stub  (redacted copy of $s)"; done
  exit 0
fi

if [ ! -s "$LIST" ] && [ "${#STUBBED[@]}" -eq 0 ]; then
  echo "nothing to archive" >&2
  exit 1
fi

# 2. Copy into a staging folder, keeping paths.
while IFS= read -r f; do
  mkdir -p "$STAGE/$(dirname "$f")"
  cp -p "$f" "$STAGE/$f"
done <"$LIST"

# 3. Add redacted stubs of the secret-bearing files.
for s in ${STUBBED[@]+"${STUBBED[@]}"}; do
  mkdir -p "$STAGE/$(dirname "$s")"
  redact "$s" >"$STAGE/$s.stub"
  echo "$s.stub" >>"$LIST"
done

# 4. Safety net: refuse to zip if anything that looks like a real secret slipped in.
LEAK_RE='-----BEGIN [A-Z ]*PRIVATE KEY-----|AKIA[0-9A-Z]{16}|gAAAAA|0x4AAAA|(^|[^A-Za-z0-9])sk-[A-Za-z0-9_-]{20,}|ghp_[A-Za-z0-9]{30,}|xox[abp]-[0-9A-Za-z-]{10,}|AIza[0-9A-Za-z_-]{35}'
if [ -n "$EXTRA_LEAK_PATTERN" ]; then LEAK_RE="$LEAK_RE|$EXTRA_LEAK_PATTERN"; fi
rc=0
LEAKS="$(grep -rIlE -e "$LEAK_RE" "$STAGE")" || rc=$?
# grep exits 1 for "no match" (good) and 2+ for a real error (the check did not run: stop).
if [ "$rc" -gt 1 ]; then echo "Secret check failed to run (grep error $rc); not creating $OUT." >&2; exit 1; fi
if [ -n "$LEAKS" ]; then
  echo "Refusing to create $OUT: possible secret found in:" >&2
  echo "$LEAKS" | sed "s|$STAGE/||" >&2
  echo "Mask the value (or add the file to STUB_FILES) and run again." >&2
  exit 1
fi

# 5. A tree file shows the structure at a glance and which commit the zip was built from.
SYNC_TS="$(read_stamp "$ROOT/CLAUDE.md")"
{
  echo "# Built: $(date '+%Y-%m-%d %H:%M')"
  echo "# Sync timestamp (CLAUDE.md): ${SYNC_TS:-none yet}"
  if command -v git >/dev/null 2>&1 && git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
    DIRTY=""; [ -n "$(git status --short)" ] && DIRTY=" (uncommitted changes present)"
    echo "# Git commit: $(git rev-parse --short HEAD 2>/dev/null || echo none)$DIRTY"
  fi
  if [ "${#STUBBED[@]}" -gt 0 ]; then
    echo "# Redacted stubs (real files are not included): ${STUBBED[*]}"
  fi
  sort "$LIST"
} >"$STAGE/PROJECT_TREE.txt"

# 6. Zip. Remove the old archive first: zip would otherwise update it and keep stale files.
rm -f "$ROOT/$OUT"
(cd "$STAGE" && zip -qr "$ROOT/$OUT" .)

echo "Created $ROOT/$OUT ($(($(wc -l <"$LIST") + 1)) files, $(du -h "$ROOT/$OUT" | cut -f1))"
if [ "${#STUBBED[@]}" -gt 0 ]; then
  echo "Redacted stubs included: ${STUBBED[*]}"
  echo "Open them once and check no secret remains before you upload the zip."
fi
echo "Tip: add $OUT to .gitignore so it never shows up as an uncommitted change."

# 7. Put the zip's path on the clipboard (macOS pbcopy).
if command -v pbcopy >/dev/null 2>&1; then
  printf '%s' "$ROOT/$OUT" | pbcopy
  echo "Path copied to the clipboard: $ROOT/$OUT"
else
  echo "pbcopy not found - path not copied: $ROOT/$OUT"
fi
if [ -z "$SYNC_TS" ]; then
  echo "Note: CLAUDE.md has no sync-timestamp line yet; the first update zip will add one."
fi
