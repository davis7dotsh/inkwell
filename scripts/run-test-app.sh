#!/usr/bin/env bash
# Launch an isolated, automation-enabled instance (fresh temp notes/state/defaults) and wait for its server.
# Usage: scripts/run-test-app.sh [--build] [--app PATH] [--notes DIR] [--port N] [--register]
#   --build     build first (DERIVED=build/dd-test, includes the web bundle unless SKIP_WEB=1)
#   --app       app bundle to run (default: $DERIVED/Build/Products/Debug/Inkwell.app)
#   --notes     use this notes folder instead of a fresh temp one
#   --register  register the bundle with LaunchServices (so `open inkwell://…` reaches it)
#   --exclusive also quit every other running Inkwell (deeplinks then have exactly one target)
set -euo pipefail
cd "$(dirname "$0")/.."
DERIVED="${DERIVED:-build/dd-test}"
PORT="${INKWELL_AUTOMATION_PORT:-47823}"
APP="" NOTES="" BUILD=0 REGISTER=0 EXCLUSIVE=0
while [[ $# -gt 0 ]]; do
  case "$1" in
    --build) BUILD=1 ;;
    --app) APP="$2"; shift ;;
    --notes) NOTES="$2"; shift ;;
    --port) PORT="$2"; shift ;;
    --register) REGISTER=1 ;;
    --exclusive) EXCLUSIVE=1 ;;
    *) echo "unknown option $1" >&2; exit 2 ;;
  esac
  shift
done
APP="${APP:-$DERIVED/Build/Products/Debug/Inkwell.app}"
[[ $BUILD == 1 ]] && DERIVED="$DERIVED" scripts/build.sh
[[ -x "$APP/Contents/MacOS/Inkwell" ]] || { echo "no app at $APP (use --build)" >&2; exit 1; }
APP="$(cd "$APP" && pwd)"

# One test instance per port: stop whatever holds this port plus the instance we started on it before.
# --exclusive also stops every other Inkwell (so `open inkwell://…` has a single target).
is_our_pid() {
  local comm bundle bid
  comm="$(ps -p "$1" -o comm= 2>/dev/null || true)"
  [[ "$comm" == */Contents/MacOS/Inkwell || "$comm" == */Contents/MacOS/BasicNotes ]] || return 1
  bundle="${comm%/Contents/MacOS/*}"
  bid="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$bundle/Contents/Info.plist" 2>/dev/null || true)"
  [[ "$bid" == "sh.davis7.inkwell" || "$bid" == "sh.davis7.basicnotes" ]]
}
PIDDIR=/tmp/inkwell-test-pids; mkdir -p "$PIDDIR"
raw_victims="$(lsof -ti "tcp:$PORT" -sTCP:LISTEN 2>/dev/null || true) $(cat "$PIDDIR/$PORT.pid" 2>/dev/null || true)"
[[ $EXCLUSIVE == 1 ]] && raw_victims="$raw_victims $(pgrep -x Inkwell 2>/dev/null || true)"
victims=""
for pid in $raw_victims; do if is_our_pid "$pid"; then victims="$victims $pid"; fi; done
for pid in $victims; do kill "$pid" 2>/dev/null || true; done
for _ in $(seq 1 30); do alive=0; for pid in $victims; do kill -0 "$pid" 2>/dev/null && alive=1; done; [[ $alive == 0 ]] && break; sleep 0.1; done
for pid in $victims; do if is_our_pid "$pid"; then kill -9 "$pid" 2>/dev/null || true; fi; done
for _ in $(seq 1 10); do alive=0; for pid in $victims; do kill -0 "$pid" 2>/dev/null && alive=1; done; [[ $alive == 0 ]] && break; sleep 0.1; done
rm -f "$PIDDIR/$PORT.pid"
if holder="$(lsof -ti "tcp:$PORT" -sTCP:LISTEN 2>/dev/null | head -n1)" && [[ -n "$holder" ]]; then
  echo "port $PORT is still in use by pid $holder ($(ps -p "$holder" -o comm= 2>/dev/null || echo unknown)); pick another --port" >&2
  exit 1
fi

ROOT="$(mktemp -d /tmp/inkwell-test.XXXXXX)"
NOTES="${NOTES:-$ROOT/notes}"
mkdir -p "$NOTES" "$ROOT/state"
SUITE="inkwell-test.${ROOT##*.}"
if [[ $REGISTER == 1 ]]; then
  # Make this bundle the only registered handler for inkwell:// (other dev builds get unregistered;
  # LaunchServices re-registers them whenever they're launched/rebuilt).
  LSR=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
  "$LSR" -dump 2>/dev/null | sed -n 's/^path: *\(.*Inkwell\.app\) (0x.*/\1/p' | sort -u | while read -r other; do
    bid="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$other/Contents/Info.plist" 2>/dev/null || true)"
    [[ "$other" != "$APP" && "$other" != /Applications/* && ( ! -e "$other" || "$bid" == "sh.davis7.inkwell" ) ]] && "$LSR" -u "$other" 2>/dev/null || true
  done
  "$LSR" -f "$APP"
fi

INKWELL_AUTOMATION=1 INKWELL_AUTOMATION_PORT="$PORT" INKWELL_NOTES_DIR="$NOTES" INKWELL_STATE_DIR="$ROOT/state" INKWELL_DEFAULTS_SUITE="$SUITE" \
  nohup "$APP/Contents/MacOS/Inkwell" >"$ROOT/app.log" 2>&1 &
PID=$!
disown "$PID" 2>/dev/null || true
echo "$PID" > "$PIDDIR/$PORT.pid"

INKWELL_AUTOMATION_PORT="$PORT" "$(dirname "$0")/inkwell" wait 20 || { echo "app log:"; tail -20 "$ROOT/app.log"; exit 1; }
served_pid="$(INKWELL_AUTOMATION_PORT="$PORT" "$(dirname "$0")/inkwell" state 2>/dev/null | jq -r '.app.pid // empty' 2>/dev/null || true)"
if [[ "$served_pid" != "$PID" ]]; then
  echo "port $PORT answered for pid ${served_pid:-unknown}, expected $PID (app log below):" >&2
  tail -20 "$ROOT/app.log" >&2
  kill "$PID" 2>/dev/null || true
  exit 1
fi
others=""
for pid in $(pgrep -x Inkwell 2>/dev/null | grep -vx "$PID" || true); do if is_our_pid "$pid"; then others="$others $pid"; fi; done
[[ -n "${others// /}" ]] && echo "note: other Inkwell running (pids$others) — deeplinks may go there; use --exclusive" >&2
cat <<INFO
pid       $PID
port      $PORT
notes     $NOTES
state     $ROOT/state
defaults  $SUITE
log       $ROOT/app.log
INFO
