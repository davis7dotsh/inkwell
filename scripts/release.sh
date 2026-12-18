#!/usr/bin/env bash
# Release this machine's Inkwell: bump the version, package, install into /Applications, and relaunch.
# Usage: scripts/release.sh [VERSION | --bump patch|minor|major] [--no-install]
#   VERSION       explicit marketing version (e.g. 0.2.0)
#   --bump KIND   patch (default), minor, or major
#   --no-install  package only (build/dist/Inkwell.zip); leave /Applications alone
# Env: INKWELL_APP_DEST overrides the install target (default /Applications/Inkwell.app).
set -euo pipefail
cd "$(dirname "$0")/.."

PROJECT=project.yml
APP_DEST="${INKWELL_APP_DEST:-/Applications/Inkwell.app}"
ZIP=build/dist/Inkwell.zip

usage() { sed -n '2,7p' "$0" | sed 's/^# \{0,1\}//'; }

MODE=patch VERSION="" INSTALL=1
while [[ $# -gt 0 ]]; do
  case "$1" in
    --bump) MODE="${2:-}"; shift ;;
    --no-install) INSTALL=0 ;;
    -h|--help) usage; exit 0 ;;
    -*) echo "release: unknown option $1" >&2; usage >&2; exit 2 ;;
    *) [[ -n "$VERSION" ]] && { echo "release: version given twice" >&2; exit 2; }; VERSION="$1" ;;
  esac
  shift
done

cur_version="$(sed -n 's/^ *CFBundleShortVersionString: *"\([^"]*\)".*/\1/p' "$PROJECT")"
cur_build="$(sed -n 's/^ *CFBundleVersion: *"\([^"]*\)".*/\1/p' "$PROJECT")"
[[ -n "$cur_version" && -n "$cur_build" ]] || { echo "release: could not read version/build from $PROJECT" >&2; exit 1; }

bump_version() { # version kind → bumped version
  local v="$1" kind="$2" major minor patch
  IFS=. read -r major minor patch <<<"$v"
  [[ "$major" =~ ^[0-9]+$ && "$minor" =~ ^[0-9]+$ && "$patch" =~ ^[0-9]+$ ]] || return 1
  case "$kind" in
    patch) patch=$((patch + 1)) ;;
    minor) minor=$((minor + 1)); patch=0 ;;
    major) major=$((major + 1)); minor=0; patch=0 ;;
    *) return 1 ;;
  esac
  echo "$major.$minor.$patch"
}

if [[ -n "$VERSION" ]]; then
  [[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "release: '$VERSION' is not X.Y.Z" >&2; exit 2; }
  new_version="$VERSION"
else
  new_version="$(bump_version "$cur_version" "$MODE")" || { echo "release: unknown --bump '$MODE' (use patch, minor, or major)" >&2; exit 2; }
fi
new_build=$((cur_build + 1))

ORIG="$(mktemp "${TMPDIR:-/tmp}/inkwell-project.XXXXXX")"
STAGE=""
BUILT=0
cleanup() {
  local status=$?
  if [[ $status -ne 0 && $BUILT == 0 && -f "$ORIG" ]]; then
    cp "$ORIG" "$PROJECT"
    echo "release: build failed, restored $PROJECT ($cur_version build $cur_build)" >&2
  fi
  rm -f "$ORIG"
  [[ -n "$STAGE" ]] && rm -rf "$STAGE"
  exit $status
}
trap cleanup EXIT

cp "$PROJECT" "$ORIG"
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
  # Graceful Apple-event quit first (runs the app's own quit handling); TERM/KILL as fallback.
  osascript -e "tell application \"$APP_DEST\" to quit" >/dev/null 2>&1 || true
  for _ in $(seq 1 60); do [[ -z "$(app_pids)" ]] && break; sleep 0.1; done
  pids="$(app_pids)"
  [[ -n "$pids" ]] && kill -TERM $pids 2>/dev/null || true
  for _ in $(seq 1 20); do [[ -z "$(app_pids)" ]] && break; sleep 0.1; done
  pids="$(app_pids)"
  if [[ -n "$pids" ]]; then
    kill -KILL $pids 2>/dev/null || true
    for _ in $(seq 1 20); do [[ -z "$(app_pids)" ]] && break; sleep 0.1; done
  fi
  [[ -z "$(app_pids)" ]] || { echo "release: could not quit Inkwell (pid $(app_pids | tr '\n' ' ')); not installing" >&2; exit 1; }
fi

BACKUP="$STAGE/Inkwell.previous.app"
[[ -e "$APP_DEST" ]] && mv "$APP_DEST" "$BACKUP"
if ! mv "$NEW" "$APP_DEST"; then
  echo "release: could not move app into $APP_DEST, restoring previous copy" >&2
  [[ -e "$BACKUP" ]] && mv "$BACKUP" "$APP_DEST"
  exit 1
fi

open "$APP_DEST"
launched=0
for _ in $(seq 1 50); do [[ -n "$(app_pids)" ]] && { launched=1; break; }; sleep 0.1; done
if [[ $launched == 0 ]]; then
  echo "release: Inkwell did not relaunch; restoring previous copy" >&2
  rm -rf "$APP_DEST"
  [[ -e "$BACKUP" ]] && mv "$BACKUP" "$APP_DEST"
  exit 1
fi

echo "release: installed Inkwell $new_version ($new_build) at $APP_DEST and relaunched it"
