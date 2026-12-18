#!/usr/bin/env bash
# Release this machine's Inkwell: bump the version, package, install into /Applications, and relaunch.
# Usage: scripts/release.sh [VERSION | --bump patch|minor|major] [--no-install] [--force-quit]
#   VERSION       explicit marketing version (e.g. 0.2.0)
#   --bump KIND   patch (default), minor, or major
#   --no-install  package only (build/dist/Inkwell.zip); leave /Applications alone
#   --force-quit  terminate Inkwell even if it refuses to quit (may drop unsaved text)
# Env: INKWELL_APP_DEST overrides the install target (default /Applications/Inkwell.app).
set -euo pipefail
cd "$(dirname "$0")/.."

PROJECT=project.yml
APP_DEST="${INKWELL_APP_DEST:-/Applications/Inkwell.app}"
ZIP=build/dist/Inkwell.zip

usage() { sed -n '2,8p' "$0" | sed 's/^# \{0,1\}//'; }

MODE=patch VERSION="" INSTALL=1 FORCE_QUIT=0
while [[ $# -gt 0 ]]; do
  case "$1" in
    --bump) MODE="${2:-}"; shift ;;
    --no-install) INSTALL=0 ;;
    --force-quit) FORCE_QUIT=1 ;;
    -h|--help) usage; exit 0 ;;
    -*) echo "release: unknown option $1" >&2; usage >&2; exit 2 ;;
    *) [[ -n "$VERSION" ]] && { echo "release: version given twice" >&2; exit 2; }; VERSION="$1" ;;
  esac
  shift
done

cur_version="$(sed -n 's/^ *CFBundleShortVersionString: *"\([^"]*\)".*/\1/p' "$PROJECT")"
cur_build="$(sed -n 's/^ *CFBundleVersion: *"\([^"]*\)".*/\1/p' "$PROJECT")"
[[ -n "$cur_version" && -n "$cur_build" ]] || { echo "release: could not read version/build from $PROJECT" >&2; exit 1; }

DEC='(0|[1-9][0-9]*)'

bump_version() { # version kind → bumped version
  local v="$1" kind="$2" major minor patch
  IFS=. read -r major minor patch <<<"$v"
  [[ "$major" =~ ^$DEC$ && "$minor" =~ ^$DEC$ && "$patch" =~ ^$DEC$ ]] || return 1
  case "$kind" in
    patch) patch=$((patch + 1)) ;;
    minor) minor=$((minor + 1)); patch=0 ;;
    major) major=$((major + 1)); minor=0; patch=0 ;;
    *) return 1 ;;
  esac
  echo "$major.$minor.$patch"
}

if [[ -n "$VERSION" ]]; then
  [[ "$VERSION" =~ ^$DEC\.$DEC\.$DEC$ ]] || { echo "release: '$VERSION' is not X.Y.Z (decimal, no leading zeros)" >&2; exit 2; }
  new_version="$VERSION"
else
  new_version="$(bump_version "$cur_version" "$MODE")" || { echo "release: unknown --bump '$MODE' (use patch, minor, or major)" >&2; exit 2; }
fi
new_build=$((cur_build + 1))

if [[ "$APP_DEST" != /* ]]; then APP_DEST="$PWD/$APP_DEST"; fi

ORIG="$(mktemp "${TMPDIR:-/tmp}/inkwell-project.XXXXXX")"
STAGE=""
BUILT=0
HAVE_BACKUP=0
KEEP_STAGE=0
cleanup() {
  local status=$?
  if [[ $status -ne 0 && $BUILT == 0 && $HAVE_BACKUP == 1 && -f "$ORIG" ]]; then
    cp "$ORIG" "$PROJECT"
    echo "release: build failed, restored $PROJECT ($cur_version build $cur_build)" >&2
  fi
  rm -f "$ORIG"
  if [[ $KEEP_STAGE == 0 && -n "$STAGE" ]]; then rm -rf "$STAGE"; fi
  exit $status
}
trap cleanup EXIT

cp "$PROJECT" "$ORIG"
HAVE_BACKUP=1
echo "release: $cur_version ($cur_build) → $new_version ($new_build)"
sed -i '' "s/^\( *CFBundleShortVersionString: *\)\"[^\"]*\"/\1\"$new_version\"/" "$PROJECT"
sed -i '' "s/^\( *CFBundleVersion: *\)\"[^\"]*\"/\1\"$new_build\"/" "$PROJECT"
[[ "$(sed -n 's/^ *CFBundleShortVersionString: *"\([^"]*\)".*/\1/p' "$PROJECT")" == "$new_version" ]] || { echo "release: failed to update version in $PROJECT" >&2; exit 1; }

scripts/package.sh
BUILT=1

if [[ $INSTALL == 0 ]]; then
  echo "release: packaged $ZIP (not installed)"
  exit 0
fi

STAGE="$(mktemp -d "${TMPDIR:-/tmp}/inkwell-release.XXXXXX")"
ditto -x -k "$ZIP" "$STAGE"
NEW="$STAGE/Inkwell.app"
[[ -x "$NEW/Contents/MacOS/Inkwell" ]] || { echo "release: $ZIP has no Inkwell.app" >&2; exit 1; }
built_version="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$NEW/Contents/Info.plist" 2>/dev/null || true)"
[[ "$built_version" == "$new_version" ]] || { echo "release: built app reports version '$built_version', expected '$new_version'" >&2; exit 1; }

# Only touch the installed copy; test instances under build/ or /tmp stay alone.
app_pids() {
  local pid comm
  for pid in $(pgrep -x Inkwell 2>/dev/null || true); do
    comm="$(ps -p "$pid" -o comm= 2>/dev/null || true)"
    [[ "$comm" == "$APP_DEST/Contents/MacOS/Inkwell" ]] && echo "$pid"
  done
  return 0
}

pids="$(app_pids)"
if [[ -n "$pids" ]]; then
  echo "release: quitting running Inkwell (pid $pids)"
  # Graceful Apple-event quit first: the app refuses when it can't save or recover unsaved text.
  osascript -e "tell application \"$APP_DEST\" to quit" >/dev/null 2>&1 || true
  for _ in $(seq 1 60); do [[ -z "$(app_pids)" ]] && break; sleep 0.1; done
  if [[ -n "$(app_pids)" ]]; then
    if [[ $FORCE_QUIT == 0 ]]; then
      echo "release: Inkwell refused to quit (it may be holding unsaved text); not installing" >&2
      echo "release: resolve the note/disk issue, or rerun with --force-quit to terminate it anyway" >&2
      exit 1
    fi
    echo "release: --force-quit: terminating Inkwell (pid $(app_pids | tr '\n' ' '))"
    kill -TERM $(app_pids) 2>/dev/null || true
    for _ in $(seq 1 20); do [[ -z "$(app_pids)" ]] && break; sleep 0.1; done
    pids="$(app_pids)"
    [[ -n "$pids" ]] && kill -KILL $pids 2>/dev/null || true
    for _ in $(seq 1 20); do [[ -z "$(app_pids)" ]] && break; sleep 0.1; done
    [[ -z "$(app_pids)" ]] || { echo "release: could not quit Inkwell (pid $(app_pids | tr '\n' ' ')); not installing" >&2; exit 1; }
  fi
fi

BACKUP="$STAGE/Inkwell.previous.app"
[[ -e "$APP_DEST" ]] && mv "$APP_DEST" "$BACKUP"

restore_previous() {
  rm -rf "$APP_DEST"
  if [[ ! -e "$BACKUP" ]]; then
    echo "release: removed $APP_DEST (no previous copy to restore)" >&2
    return 0
  fi
  if mv "$BACKUP" "$APP_DEST"; then
    echo "release: restored previous Inkwell at $APP_DEST" >&2
    open -n "$APP_DEST" >/dev/null 2>&1 || true
  else
    KEEP_STAGE=1
    echo "release: could not restore previous Inkwell; backup kept at $BACKUP" >&2
  fi
}

if ! mv "$NEW" "$APP_DEST"; then
  echo "release: could not move app into $APP_DEST" >&2
  restore_previous
  exit 1
fi

if ! open -n "$APP_DEST"; then
  echo "release: open failed for $APP_DEST" >&2
  restore_previous
  exit 1
fi
launched=0
for _ in $(seq 1 50); do [[ -n "$(app_pids)" ]] && { launched=1; break; }; sleep 0.1; done
if [[ $launched == 0 ]]; then
  echo "release: Inkwell did not relaunch" >&2
  restore_previous
  exit 1
fi

echo "release: installed Inkwell $new_version ($new_build) at $APP_DEST and relaunched it"
