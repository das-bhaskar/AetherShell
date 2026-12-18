#!/bin/bash
# AetherShell launcher for macOS and Linux. Started by Start_Mac.command and
# Start_Linux.sh; Windows uses launch.ps1, which follows the same steps.
#
# Starts the Python vision worker and the Java hub, waits until the hub has
# printed both tunnel addresses (ngrok over plain HTTP for the DS, cloudflared
# over HTTPS for iOS), then writes CONNECTION_INFO.txt. Ctrl+C stops
# everything this script started, and nothing else.
#
# Two layouts are supported:
#   release mode - hub/backend/ holds hub.jar and vision_engine (release download)
#   source mode  - a git clone: builds target/hub.jar and creates hub/venv as needed
#
# Must stay compatible with bash 3.2, which is what macOS ships.
#
# Environment overrides:
#   AETHERSHELL_TUNNEL_TIMEOUT  seconds to wait for both tunnels (default 90)
#   AETHERSHELL_NO_OPEN=1       do not open CONNECTION_INFO.txt on macOS

set -u

HUB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TUNNEL_TIMEOUT="${AETHERSHELL_TUNNEL_TIMEOUT:-90}"
TAB="$(printf '\t')"

say()  { printf '%s\n' "$*"; }
step() { printf '[%s] %s\n' "$1" "$2"; }
die() {
    printf '\nERROR: %s\n' "$1" >&2
    shift
    for line in "$@"; do printf '       %s\n' "$line" >&2; done
    exit 1
}

# --- Layout -----------------------------------------------------------------
if [ -f "$HUB_DIR/backend/hub.jar" ]; then
    MODE=release
    RUN_DIR="$HUB_DIR/backend"
    JAR="$RUN_DIR/hub.jar"
    WORKER_MARK="$RUN_DIR/vision_engine"
elif [ -f "$HUB_DIR/pom.xml" ]; then
    MODE=source
    RUN_DIR="$HUB_DIR"
    JAR="$HUB_DIR/target/hub.jar"
    WORKER_MARK="$HUB_DIR/app.py"
else
    die "Cannot find the AetherShell hub next to this launcher." \
        "Expected backend/hub.jar (release download) or pom.xml (git clone) in:" \
        "$HUB_DIR"
fi

LOG_DIR="$RUN_DIR/logs"
HUB_LOG="$LOG_DIR/hub.log"
WORKER_LOG="$LOG_DIR/worker.log"
SETUP_LOG="$LOG_DIR/setup.log"
PID_FILE="$LOG_DIR/aethershell.pids"
INFO_FILE="$HUB_DIR/CONNECTION_INFO.txt"
mkdir -p "$LOG_DIR" || die "Cannot create the log directory $LOG_DIR"

# --- Process helpers (only ever applied to processes this script started) ---
alive() { kill -0 "$1" 2>/dev/null; }

# All processes below the given PID, from a single ps snapshot (ps can take a
# while on a busy machine, so it is run once rather than once per process).
descendants() {
    ps -A -o pid= -o ppid= | awk -v root="$1" '
        { parent[$1] = $2 }
        END {
            for (p in parent) {
                q = parent[p]; n = 0
                while (q != root && (q in parent) && n++ < 64) q = parent[q]
                if (q == root) print p
            }
        }'
}

command_of() { ps -o command= -p "$1" 2>/dev/null; }

# True while the PID is still a direct child of this script. A PID the system
# has reused for another program cannot pass this test.
our_child() { [ -n "$1" ] && [ "$(ps -o ppid= -p "$1" 2>/dev/null | tr -d ' ')" = "$$" ]; }

# Prints the given PIDs once each, in order.
unique() { printf '%s\n' "$@" | awk 'NF && !seen[$0]++' | tr '\n' ' ' | sed 's/ $//'; }

# Ask the given processes to stop, wait up to 5 seconds, then force any that remain.
stop_pids() {
    [ $# -eq 0 ] && return 0
    kill -TERM "$@" 2>/dev/null
    local tries=0 pid left
    while [ $tries -lt 50 ]; do
        left=""
        for pid in "$@"; do alive "$pid" && left="$left $pid"; done
        [ -z "$left" ] && return 0
        sleep 0.1
        tries=$((tries + 1))
    done
    kill -KILL $left 2>/dev/null
    return 0
}

record_pid() {
    grep -q "^$1$TAB" "$PID_FILE" 2>/dev/null && return 0
    printf '%s\t%s\n' "$1" "$2" >> "$PID_FILE"
}

# Record the hub's tunnel processes under their exact command line, so they can
# be stopped even if the hub exits first, and so a later run never mistakes an
# unrelated ngrok or cloudflared for one of ours.
record_tunnels() {
    local pid cmd
    while IFS="$TAB" read -r pid cmd; do
        case "$cmd" in
            *cloudflared*tunnel*--url*http://localhost:8443*|*ngrok*http*8080*--scheme*http*) record_pid "$pid" "$cmd" ;;
        esac
    done <<EOF
$(ps -A -o pid= -o ppid= -o command= | awk -v root="$HUB_PID" '
    {
        line = $0
        sub(/^ *[0-9]+ +[0-9]+ /, "", line)
        parent[$1] = $2; command[$1] = line
    }
    END {
        for (p in parent) {
            q = parent[p]; n = 0
            while (q != root && (q in parent) && n++ < 64) q = parent[q]
            if (q == root) printf "%s\t%s\n", p, command[p]
        }
    }')
EOF
}

# Processes from an earlier run of this launcher that did not shut down (for
# example the terminal window was closed). Only PIDs written to the PID file
# by this launcher are considered, and only if the process is still running
# the same program, so a reused PID is never touched.
stop_leftovers() {
    [ -f "$PID_FILE" ] || return 0
    local pid mark cmd found=""
    while IFS="$TAB" read -r pid mark; do
        [ -n "$pid" ] && [ -n "$mark" ] || continue
        cmd="$(command_of "$pid")" || continue
        case "$cmd" in
            *"$mark"*) found="$found $(descendants "$pid") $pid" ;;
        esac
    done < "$PID_FILE"
    found="$(unique $found)"
    if [ -n "$found" ]; then
        step "0/4" "Stopping processes left over from a previous AetherShell run: $found"
        stop_pids $found
    fi
    rm -f "$PID_FILE"
}

HUB_PID=""
WORKER_PID=""
CLEANED=0
cleanup() {
    [ "$CLEANED" = 1 ] && return
    CLEANED=1
    trap '' INT TERM
    local pids="" pid mark cmd
    for pid in $HUB_PID $WORKER_PID; do
        our_child "$pid" && pids="$pids $(descendants "$pid") $pid"
    done
    # Tunnels recorded earlier, in case the hub already exited and they were orphaned.
    if [ -f "$PID_FILE" ]; then
        while IFS="$TAB" read -r pid mark; do
            [ -n "$pid" ] && [ -n "$mark" ] || continue
            cmd="$(command_of "$pid")" || continue
            case "$cmd" in *"$mark"*) pids="$pids $pid" ;; esac
        done < "$PID_FILE"
    fi
    pids="$(unique $pids)"
    if [ -n "$pids" ]; then
        say ""
        say "Stopping AetherShell..."
        stop_pids $pids
    fi
    rm -f "$PID_FILE"
}
trap cleanup EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM

# Succeeds if something on this machine accepts connections on the port.
port_in_use() { (exec 3<>"/dev/tcp/127.0.0.1/$1") 2>/dev/null; }

port_owner() {
    command -v lsof >/dev/null 2>&1 || return 0
    lsof -nP -iTCP:"$1" -sTCP:LISTEN 2>/dev/null | awk 'NR > 1 { printf "%s (PID %s)\n", $1, $2; exit }'
}

# --- Start --------------------------------------------------------------------
[ -t 1 ] && clear 2>/dev/null
say "------------------------------------------------"
say "        AETHERSHELL HUB SYSTEM STARTUP          "
say "------------------------------------------------"
say "Mode: $MODE ($RUN_DIR)"

stop_leftovers

# --- 1. Prerequisites ---------------------------------------------------------
step "1/4" "Checking prerequisites..."

command -v java >/dev/null 2>&1 || die "Java was not found." \
    "Install a Java 21 (or newer) runtime, for example Eclipse Temurin 21:" \
    "https://adoptium.net/"
JAVA_MAJOR="$(java -version 2>&1 | awk -F'"' '/version/ { print $2; exit }' | awk -F. '{ if ($1 == "1") print $2; else print $1 }')"
case "$JAVA_MAJOR" in
    ''|*[!0-9]*) die "Could not read the Java version from 'java -version'." ;;
esac
[ "$JAVA_MAJOR" -ge 21 ] || die "Java $JAVA_MAJOR is too old; the hub needs Java 21 or newer." \
    "Install Eclipse Temurin 21 from https://adoptium.net/ and make sure it comes first on PATH."

for tool in ngrok cloudflared; do
    if [ -f "$RUN_DIR/$tool" ]; then
        chmod +x "$RUN_DIR/$tool" 2>/dev/null
    elif ! command -v "$tool" >/dev/null 2>&1; then
        case "$tool" in
            ngrok) die "ngrok was not found." \
                "It provides the plain-HTTP tunnel the DS connects through." \
                "Install it from https://ngrok.com/download (macOS: brew install ngrok)," \
                "then run once: ngrok config add-authtoken <your free token>" ;;
            *) die "cloudflared was not found." \
                "It provides the HTTPS tunnel the iPhone app connects through." \
                "Install it from https://developers.cloudflare.com/cloudflare-one/connections/connect-networks/downloads/" \
                "(macOS: brew install cloudflared)" ;;
        esac
    fi
done

# ngrok refuses to open a tunnel without an authtoken, and the hub does not show
# ngrok's own error output, so check for one here. A warning, not an error:
# the token can also come from places this check does not look.
if [ -z "${NGROK_AUTHTOKEN:-}" ]; then
    if [ -f "$RUN_DIR/ngrok" ]; then NGROK_BIN="$RUN_DIR/ngrok"; else NGROK_BIN=ngrok; fi
    NGROK_CFG="$("$NGROK_BIN" config check 2>&1 | sed -n 's/^Valid configuration file at //p' | head -1)"
    if [ -z "$NGROK_CFG" ] || ! grep -qE '^[[:space:]]*authtoken:[[:space:]]*[^[:space:]]' "$NGROK_CFG" 2>/dev/null; then
        say "      WARNING: no ngrok authtoken found. The DS tunnel will not start without one."
        say "               Get a free token at https://dashboard.ngrok.com and run:"
        say "               ngrok config add-authtoken <your token>"
    fi
fi

for port in 8080 8443 5001; do
    if port_in_use "$port"; then
        owner="$(port_owner "$port")"
        die "Port $port is already in use${owner:+ by $owner}." \
            "AetherShell needs ports 8080 (DS), 8443 (iPhone) and 5001 (worker)." \
            "Stop that program and start AetherShell again. Nothing was stopped automatically."
    fi
done

# --- 2. Setup (source mode only) -----------------------------------------------
: > "$SETUP_LOG"
if [ "$MODE" = source ]; then
    step "2/4" "Preparing the Python worker and the Java hub..."

    command -v python3 >/dev/null 2>&1 || die "python3 was not found." \
        "Install Python 3.10 or newer from https://www.python.org/downloads/"
    python3 -c 'import sys; sys.exit(0 if sys.version_info >= (3, 10) else 1)' 2>/dev/null ||
        die "$(python3 -V 2>&1) is too old; the worker needs Python 3.10 or newer."

    VENV="$HUB_DIR/venv"
    VENV_PY="$VENV/bin/python"
    if [ ! -x "$VENV_PY" ]; then
        say "      Creating the Python environment in hub/venv (first run only)..."
        python3 -m venv "$VENV" >> "$SETUP_LOG" 2>&1 || die "Could not create a Python virtual environment in $VENV" \
            "On Debian or Ubuntu, install it with: sudo apt install python3-venv" \
            "Details: $SETUP_LOG"
    fi
    REQ_STAMP="$VENV/.aethershell-requirements"
    REQ_SUM="$(cksum < "$HUB_DIR/requirements.txt")"
    if [ "$(cat "$REQ_STAMP" 2>/dev/null)" != "$REQ_SUM" ]; then
        say "      Installing Python packages from requirements.txt..."
        "$VENV_PY" -m pip install --disable-pip-version-check -r "$HUB_DIR/requirements.txt" >> "$SETUP_LOG" 2>&1 ||
            die "Installing the Python packages failed." "Details: $SETUP_LOG"
        printf '%s\n' "$REQ_SUM" > "$REQ_STAMP"
    fi

    if [ ! -f "$JAR" ] || [ -n "$(find "$HUB_DIR/src" "$HUB_DIR/pom.xml" -newer "$JAR" -print 2>/dev/null | head -1)" ]; then
        say "      Building the hub (the first build downloads dependencies)..."
        (cd "$HUB_DIR" && sh ./mvnw -B -q package -DskipTests) >> "$SETUP_LOG" 2>&1 ||
            die "Building the hub failed." "Details: $SETUP_LOG"
    fi
else
    step "2/4" "Using the prebuilt hub in backend/"
    [ -f "$RUN_DIR/vision_engine" ] || die "backend/vision_engine is missing from this release folder."
    chmod +x "$RUN_DIR/vision_engine" 2>/dev/null
fi

# --- 3. Launch ------------------------------------------------------------------
step "3/4" "Starting the vision worker and the hub..."
: > "$HUB_LOG"
: > "$WORKER_LOG"
: > "$PID_FILE"
cd "$RUN_DIR" || die "Cannot enter $RUN_DIR"

if [ "$MODE" = source ]; then
    PYTHONUNBUFFERED=1 "$VENV_PY" "$HUB_DIR/app.py" > "$WORKER_LOG" 2>&1 &
else
    "$RUN_DIR/vision_engine" > "$WORKER_LOG" 2>&1 &
fi
WORKER_PID=$!
record_pid "$WORKER_PID" "$WORKER_MARK"

java -Dstdout.encoding=UTF-8 -Dstderr.encoding=UTF-8 -jar "$JAR" > "$HUB_LOG" 2>&1 &
HUB_PID=$!
record_pid "$HUB_PID" "$JAR"

# --- 4. Wait for both tunnels and the worker ------------------------------------
step "4/4" "Establishing tunnels (up to ${TUNNEL_TIMEOUT}s)..."
deadline=$(( $(date +%s) + TUNNEL_TIMEOUT ))
NGROK_HOST=""
HUB_KEY=""
CF_URL=""
WORKER_UP=""
HUB_UP=""
while :; do
    # Note the time before looking, so a slow pass still gets one last look
    # at the logs after the deadline instead of failing on stale results.
    expired=""
    [ "$(date +%s)" -ge "$deadline" ] && expired=yes

    alive "$HUB_PID" || die "The hub stopped during startup." "Its log: $HUB_LOG" "" "$(tail -n 15 "$HUB_LOG")"
    if ! alive "$WORKER_PID"; then
        # macOS stops an unsigned program downloaded from the internet before
        # it writes anything, so its log is empty; say how to allow it.
        if [ "$MODE" = release ] && [ "$(uname -s)" = Darwin ] && [ ! -s "$WORKER_LOG" ] &&
            xattr -p com.apple.quarantine "$RUN_DIR/vision_engine" >/dev/null 2>&1; then
            die "macOS blocked backend/vision_engine, which is not signed." \
                "Open System Settings > Privacy & Security, choose Open Anyway for vision_engine," \
                "then start AetherShell again and choose Open when macOS asks."
        fi
        die "The vision worker stopped during startup." "Its log: $WORKER_LOG" "" "$(tail -n 15 "$WORKER_LOG")"
    fi

    [ -n "$NGROK_HOST" ] || NGROK_HOST="$(grep -oE '^SERVER_HOST=[A-Za-z0-9.-]+\.ngrok-free\.(app|dev)' "$HUB_LOG" | head -1 | cut -d= -f2)"
    [ -n "$HUB_KEY" ] || HUB_KEY="$(grep -oE '^SERVER_KEY=[a-z0-9]+' "$HUB_LOG" | head -1 | cut -d= -f2)"
    [ -n "$CF_URL" ] || CF_URL="$(grep -oE 'https://[A-Za-z0-9-]+\.trycloudflare\.com' "$HUB_LOG" | head -1)"
    [ -n "$WORKER_UP" ] || { port_in_use 5001 && WORKER_UP=yes; }
    # The hub reports the tunnel addresses before its web server is
    # listening, so wait for both of its ports as well.
    [ -n "$HUB_UP" ] || { port_in_use 8080 && port_in_use 8443 && HUB_UP=yes; }
    record_tunnels

    [ -n "$NGROK_HOST" ] && [ -n "$HUB_KEY" ] && [ -n "$CF_URL" ] && [ -n "$WORKER_UP" ] && [ -n "$HUB_UP" ] && break

    if [ -n "$expired" ]; then
        missing=()
        [ -n "$NGROK_HOST" ] || missing+=("- ngrok (the DS tunnel) did not report an address." \
                                          "  Is the authtoken set? Run: ngrok config add-authtoken <your token>")
        [ -n "$HUB_KEY" ] || missing+=("- The hub did not print its key. Its log: $HUB_LOG")
        [ -n "$CF_URL" ] || missing+=("- cloudflared (the iPhone tunnel) did not report an address.")
        [ -n "$WORKER_UP" ] || missing+=("- The vision worker is not listening on port 5001. Its log: $WORKER_LOG")
        [ -n "$HUB_UP" ] || missing+=("- The hub is not listening on ports 8080 and 8443. Its log: $HUB_LOG")
        die "Startup did not finish within ${TUNNEL_TIMEOUT} seconds:" "${missing[@]}" "" "Hub log: $HUB_LOG" \
            "Check the network connection, or allow longer with AETHERSHELL_TUNNEL_TIMEOUT=180."
    fi
    sleep 1
done

# --- Connection details -----------------------------------------------------------
{
    say "================================================="
    say "          AETHERSHELL CONNECTION INFO            "
    say "          $(date)"
    say "================================================="
    say ""
    say "--- [ NDS CONFIGURATION ] ---"
    say "Paste these lines into config.txt on the SD card:"
    say "-------------------------------------------------"
    sed -n '/^SERVER_HOST=/,/^SERVER_KEY=/p' "$HUB_LOG" | head -3
    say "-------------------------------------------------"
    say "Or, on the DS, press SELECT and type: ${NGROK_HOST%%.*}"
    say "Then the key: $HUB_KEY"
    say ""
    say "--- [ IPHONE / IPAD LINK ] ---"
    say "URL: $CF_URL"
    say "ID:  $(printf '%s' "$CF_URL" | sed -e 's|^https://||' -e 's|\.trycloudflare\.com$||')"
    say "Key: $HUB_KEY (the QR code holds the ID and the key)"
    say ""
    say "--- [ QR CODE ] ---"
    sed -n '/\[ SCAN FOR IPHONE \]/,/^ *ID:/p' "$HUB_LOG" | sed '1d;$d'
    say ""
    say "================================================="
} > "$INFO_FILE"

[ -t 1 ] && clear 2>/dev/null
cat "$INFO_FILE"
say ""
say "------------------------------------------------"
say "        AETHERSHELL IS NOW ONLINE               "
say "------------------------------------------------"
say "  > Connection info saved to: $INFO_FILE"
say "  > Logs: $LOG_DIR"
say "  PRESS CTRL+C TO SHUT DOWN ALL SYSTEMS"
say "------------------------------------------------"

if [ "$(uname -s)" = Darwin ] && [ -t 1 ] && [ -z "${AETHERSHELL_NO_OPEN:-}" ]; then
    open "$INFO_FILE" 2>/dev/null
fi

wait "$HUB_PID"
rc=$?
say ""
say "The hub stopped (exit code $rc). Its log: $HUB_LOG"
exit "$rc"
