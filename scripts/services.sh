#!/bin/bash
set -euo pipefail

PROJECT_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PYTHON_BIN="$(command -v "${PYTHON_BIN:-python3}")"
PID_DIR="$PROJECT_ROOT/.services"
mkdir -p "$PID_DIR"

BACKEND_PORT=8080
HTTP_PORT=8081
PROTO_PORT="${DREL_PROTO_PORT:-8083}"

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
CYAN='\033[0;36m'
NC='\033[0m'

log()  { echo -e "${CYAN}[services]${NC} $*"; }
ok()   { echo -e "${GREEN}[OK]${NC} $*"; }
warn() { echo -e "${YELLOW}[WARN]${NC} $*"; }
fail() { echo -e "${RED}[FAIL]${NC} $*"; }

_port_pid() {
    lsof -ti ":$1" -sTCP:LISTEN 2>/dev/null || true
}

_is_alive() {
    local pid="$1"
    kill -0 "$pid" 2>/dev/null
}

_http_status() {
    local url="$1"
    local status
    status=$(curl -s -o /dev/null -w "%{http_code}" "$url" 2>/dev/null) || status="000"
    printf "%s" "$status"
}

_status_in() {
    local status="$1"
    local expected="$2"
    [[ " $expected " == *" $status "* ]]
}

_wait_for_http_status() {
    local url="$1"
    local expected="$2"
    local timeout="${3:-10}"
    local status="000"

    for _ in $(seq 1 "$timeout"); do
        status=$(_http_status "$url")
        if _status_in "$status" "$expected"; then
            printf "%s" "$status"
            return 0
        fi
        sleep 1
    done

    printf "%s" "$status"
    return 1
}

_xml_escape() {
    "$PYTHON_BIN" -c 'import html, sys; print(html.escape(sys.stdin.read(), quote=True))'
}

_launchctl_domain() {
    printf "gui/%s" "$UID"
}

_launchctl_label() {
    printf "com.webbridgekit.local.%s" "$1"
}

_launchctl_plist() {
    printf "%s/%s.plist" "$PID_DIR" "$1"
}

_bootout_service() {
    local name="$1"
    local label
    local plist
    label=$(_launchctl_label "$name")
    plist=$(_launchctl_plist "$name")

    launchctl bootout "$(_launchctl_domain)/$label" >/dev/null 2>&1 || true
    if [ -f "$plist" ]; then
        launchctl bootout "$(_launchctl_domain)" "$plist" >/dev/null 2>&1 || true
    fi
}

_launch_service() {
    local name="$1"
    local script="$2"
    local stdout="$3"
    local stderr="$4"
    local label
    local plist
    local escaped_script
    label=$(_launchctl_label "$name")
    plist=$(_launchctl_plist "$name")
    escaped_script=$(printf "%s" "$script" | _xml_escape)

    _bootout_service "$name"

    cat > "$plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key>
    <string>$label</string>
    <key>ProgramArguments</key>
    <array>
        <string>/bin/bash</string>
        <string>-lc</string>
        <string>$escaped_script</string>
    </array>
    <key>RunAtLoad</key>
    <true/>
    <key>StandardOutPath</key>
    <string>$stdout</string>
    <key>StandardErrorPath</key>
    <string>$stderr</string>
</dict>
</plist>
EOF

    launchctl bootstrap "$(_launchctl_domain)" "$plist"
}

start_backend() {
    local pid
    local binary="$PROJECT_ROOT/Server/native/dist/drel-selfhosted-local"
    pid=$(_port_pid "$BACKEND_PORT")
    if [ -n "$pid" ]; then
        local status_code
        status_code=$(_http_status "http://localhost:$BACKEND_PORT/health")
        if _status_in "$status_code" "200 204"; then
            ok "Backend already running on :$BACKEND_PORT (PID $pid, /health -> $status_code)"
            return 0
        fi
        fail "Backend port :$BACKEND_PORT is occupied (PID $pid), but /health -> $status_code"
        return 1
    fi

    log "Building and starting the Go server on :$BACKEND_PORT ..."
    mkdir -p "$PROJECT_ROOT/Server/native/dist"
    (cd "$PROJECT_ROOT/Server/native" && go build -trimpath -o "$binary" .)

    _launch_service "backend" \
        "DREL_LISTEN_ADDR=127.0.0.1:$BACKEND_PORT DREL_ALLOW_HTTP=1 DREL_SELF_HOSTED_PUBLIC_BASE_URL='http://127.0.0.1:$BACKEND_PORT' DREL_DATA_DIR='$PROJECT_ROOT/.data' ADMIN_API_KEY=test-admin-key exec '$binary'" \
        "$PID_DIR/backend.log" \
        "$PID_DIR/backend.log"

    pid=$(_port_pid "$BACKEND_PORT")
    local status_code
    if status_code=$(_wait_for_http_status "http://localhost:$BACKEND_PORT/health" "200 204" 10); then
        pid=$(_port_pid "$BACKEND_PORT")
        echo "$pid" > "$PID_DIR/backend.pid"
        ok "Backend running on :$BACKEND_PORT (PID $pid, /health -> $status_code)"
    else
        fail "Backend failed health check (/health -> $status_code). See $PID_DIR/backend.log"
        tail -5 "$PID_DIR/backend.log"
        return 1
    fi
}

start_http() {
    local pid
    pid=$(_port_pid "$HTTP_PORT")
    if [ -n "$pid" ]; then
        ok "Test HTTP server already running on :$HTTP_PORT (PID $pid)"
        return 0
    fi

    log "Starting test HTTP server on :$HTTP_PORT ..."
    cd "$PROJECT_ROOT"
    _launch_service "http" "exec \"$PYTHON_BIN\" - <<'PY'
import http.server, socketserver, os
os.chdir('$PROJECT_ROOT')
class Handler(http.server.SimpleHTTPRequestHandler):
    def end_headers(self):
        self.send_header('Access-Control-Allow-Origin', '*')
        self.send_header('Cache-Control', 'no-cache, no-store, must-revalidate')
        super().end_headers()
class ReusableTCPServer(socketserver.TCPServer):
    allow_reuse_address = True
ReusableTCPServer(('', $HTTP_PORT), Handler).serve_forever()
PY
" "$PID_DIR/http.log" "$PID_DIR/http.log"

    pid=$(_port_pid "$HTTP_PORT")
    local status_code
    if status_code=$(_wait_for_http_status "http://localhost:$HTTP_PORT/" "200" 10); then
        pid=$(_port_pid "$HTTP_PORT")
        echo "$pid" > "$PID_DIR/http.pid"
        ok "Test HTTP server running on :$HTTP_PORT (PID $pid, / -> $status_code)"
    else
        fail "Test HTTP server failed health check (/ -> $status_code). See $PID_DIR/http.log"
        tail -5 "$PID_DIR/http.log"
        return 1
    fi
}

start_prototype() {
    local pid
    pid=$(_port_pid "$PROTO_PORT")
    if [ -n "$pid" ]; then
        ok "Prototype server already running on :$PROTO_PORT (PID $pid)"
        return 0
    fi

    log "Starting prototype HTML server on :$PROTO_PORT ..."
    cd "$PROJECT_ROOT/docs/prototype"
    _launch_service "prototype" "exec \"$PYTHON_BIN\" - <<'PY'
import http.server, socketserver, os
os.chdir('$PROJECT_ROOT/docs/prototype')
class Handler(http.server.SimpleHTTPRequestHandler):
    def end_headers(self):
        self.send_header('Access-Control-Allow-Origin', '*')
        super().end_headers()
class ReusableTCPServer(socketserver.TCPServer):
    allow_reuse_address = True
ReusableTCPServer(('', $PROTO_PORT), Handler).serve_forever()
PY
" "$PID_DIR/prototype.log" "$PID_DIR/prototype.log"

    pid=$(_port_pid "$PROTO_PORT")
    local status_code
    if status_code=$(_wait_for_http_status "http://localhost:$PROTO_PORT/index.html" "200" 10); then
        pid=$(_port_pid "$PROTO_PORT")
        echo "$pid" > "$PID_DIR/prototype.pid"
        ok "Prototype server running on :$PROTO_PORT (PID $pid, /index.html -> $status_code)"
    else
        fail "Prototype server failed health check (/index.html -> $status_code). See $PID_DIR/prototype.log"
        tail -5 "$PID_DIR/prototype.log"
        return 1
    fi
}

start_all() {
    log "Starting all services ..."
    start_backend
    start_http
    start_prototype
    echo ""
    status
}

stop_service() {
    local name="$1" port="$2" pidfile="$PID_DIR/$3.pid"
    local pid
    _bootout_service "$3"
    pid=$(_port_pid "$port")
    if [ -n "$pid" ]; then
        log "Stopping $name (PID $pid, port $port) ..."
        kill "$pid" 2>/dev/null || true
        sleep 1
        pid=$(_port_pid "$port")
        if [ -n "$pid" ]; then
            kill -9 "$pid" 2>/dev/null || true
        fi
        ok "$name stopped"
    else
        warn "$name not running"
    fi
    rm -f "$pidfile"
}

stop_all() {
    log "Stopping all services ..."
    stop_service "Prototype" "$PROTO_PORT" "prototype"
    stop_service "Test HTTP" "$HTTP_PORT" "http"
    stop_service "Backend" "$BACKEND_PORT" "backend"
    ok "All services stopped"
}

status() {
    echo "╔════════════════════════════════════════════════════════════╗"
    echo "║            WebBridgeKit Services Status                   ║"
    echo "╠════════════════════════════════════════════════════════════╣"

    local all_ok=true

    # Backend
    local pid
    pid=$(_port_pid "$BACKEND_PORT")
    if [ -n "$pid" ]; then
        local status_code
        status_code=$(_http_status "http://localhost:$BACKEND_PORT/health")
        if _status_in "$status_code" "200 204"; then
            echo -e "║  ${GREEN}●${NC} Backend (Go)       http://localhost:$BACKEND_PORT  PID:$pid  /health:$status_code"
        else
            echo -e "║  ${YELLOW}●${NC} Backend (Go)       http://localhost:$BACKEND_PORT  PID:$pid  /health:$status_code"
            all_ok=false
        fi
        echo "║    Routes: /health /push /api/v1/gateway /api/v1/html-apps"
    else
        echo -e "║  ${RED}○${NC} Backend (Go)       STOPPED"
        all_ok=false
    fi

    # HTTP
    pid=$(_port_pid "$HTTP_PORT")
    if [ -n "$pid" ]; then
        echo -e "║  ${GREEN}●${NC} Test HTTP Server  http://localhost:$HTTP_PORT  PID:$pid"
        echo "║    Serves: project root + test_resources/"
    else
        echo -e "║  ${RED}○${NC} Test HTTP Server  STOPPED"
        all_ok=false
    fi

    # Prototype
    pid=$(_port_pid "$PROTO_PORT")
    if [ -n "$pid" ]; then
        echo -e "║  ${GREEN}●${NC} Prototype HTML    http://localhost:$PROTO_PORT  PID:$pid"
        echo "║    Files: index.html, v2-current-implementation.html"
    else
        echo -e "║  ${RED}○${NC} Prototype HTML    STOPPED"
        all_ok=false
    fi

    echo "╚════════════════════════════════════════════════════════════╝"

    if [ "$all_ok" = true ]; then
        echo ""
        ok "All 3 services running"
    fi
}

verify() {
    log "Verifying services ..."
    local errors=0

    # Backend health check
    local resp
    resp=$(_http_status "http://localhost:$BACKEND_PORT/health")
    if _status_in "$resp" "200 204"; then
        ok "Backend /health -> $resp"
    else
        fail "Backend /health -> $resp (expected 200/204)"
        errors=$((errors + 1))
    fi

    # HTTP server
    resp=$(_http_status "http://localhost:$HTTP_PORT/")
    if [ "$resp" = "200" ]; then
        ok "Test HTTP / -> $resp"
    else
        fail "Test HTTP / -> $resp (expected 200)"
        errors=$((errors + 1))
    fi

    # Prototype
    resp=$(_http_status "http://localhost:$PROTO_PORT/index.html")
    if [ "$resp" = "200" ]; then
        ok "Prototype /index.html -> $resp"
    else
        fail "Prototype /index.html -> $resp (expected 200)"
        errors=$((errors + 1))
    fi

    if [ "$errors" -eq 0 ]; then
        ok "All services verified!"
    else
        fail "$errors service(s) failed verification"
        return 1
    fi
}

case "${1:-status}" in
    start)   start_all ;;
    stop)    stop_all ;;
    restart) stop_all; sleep 2; start_all ;;
    status)  status ;;
    verify)  verify ;;
    backend) start_backend ;;
    http)    start_http ;;
    proto)   start_prototype ;;
    logs)
        svc="${2:-all}"
        case "$svc" in
            backend|all) echo "=== Backend Log ===" ; tail -20 "$PID_DIR/backend.log" 2>/dev/null || warn "No log" ;;
        esac
        case "$svc" in
            http|all)    echo "=== HTTP Log ==="    ; tail -20 "$PID_DIR/http.log" 2>/dev/null || warn "No log" ;;
        esac
        case "$svc" in
            proto|all)   echo "=== Prototype Log ===" ; tail -20 "$PID_DIR/prototype.log" 2>/dev/null || warn "No log" ;;
        esac
        ;;
    *)
        echo "Usage: $0 {start|stop|restart|status|verify|backend|http|proto|logs [service]}"
        echo ""
        echo "Commands:"
        echo "  start     Start all 3 services"
        echo "  stop      Stop all services"
        echo "  restart   Restart all services"
        echo "  status    Show running status (default)"
        echo "  verify    Health-check all services with curl"
        echo "  backend   Start only Go backend (:$BACKEND_PORT)"
        echo "  http      Start only test HTTP server (:$HTTP_PORT)"
        echo "  proto     Start only prototype HTML server (:$PROTO_PORT)"
        echo "  logs [svc] Show recent logs (backend|http|proto|all)"
        ;;
esac
