#!/usr/bin/env bash
# Stop HydraProxy and multiclaude

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
GREEN='\033[0;32m'; YELLOW='\033[1;33m'; NC='\033[0m'
log()  { echo -e "${GREEN}[hydra]${NC} $1"; }
warn() { echo -e "${YELLOW}[hydra]${NC} $1"; }

export PATH="$PATH:$HOME/go/bin"

# Stop multiclaude
if command -v multiclaude >/dev/null 2>&1; then
  if multiclaude daemon status 2>/dev/null | grep -q "running"; then
    log "Stopping multiclaude..."
    multiclaude stop-all --yes 2>/dev/null || true
  fi
fi

# Stop proxy
PID_FILE="$SCRIPT_DIR/logs/proxy.pid"
if [ -f "$PID_FILE" ]; then
  PID=$(cat "$PID_FILE")
  if kill -0 "$PID" 2>/dev/null; then
    log "Stopping HydraProxy (PID $PID)..."
    kill "$PID"
    rm "$PID_FILE"
  else
    warn "Proxy PID $PID not running."
    rm "$PID_FILE"
  fi
else
  # Fallback: kill by port
  PORT="${HYDRA_PORT:-3456}"
  EXISTING=$(lsof -ti:"$PORT" 2>/dev/null || true)
  if [ -n "$EXISTING" ]; then
    log "Stopping proxy on port $PORT..."
    kill "$EXISTING" 2>/dev/null || true
  else
    warn "No proxy found running."
  fi
fi

log "Done."
