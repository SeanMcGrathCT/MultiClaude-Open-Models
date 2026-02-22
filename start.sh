#!/usr/bin/env bash
# HydraTeams launcher — starts proxy + multiclaude with correct env
# Usage:
#   ./start.sh                          # use .hydra.env config
#   ./start.sh https://github.com/u/r  # also init a repo
#   HYDRA_MODEL=llama3.2 ./start.sh    # override any config value inline

set -e

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# ── Colours ───────────────────────────────────────────────────
GREEN='\033[0;32m'; YELLOW='\033[1;33m'; RED='\033[0;31m'; CYAN='\033[0;36m'; NC='\033[0m'
log()   { echo -e "${GREEN}[hydra]${NC} $1"; }
warn()  { echo -e "${YELLOW}[hydra]${NC} $1"; }
error() { echo -e "${RED}[hydra]${NC} $1"; exit 1; }
info()  { echo -e "${CYAN}[hydra]${NC} $1"; }

# ── Load config ───────────────────────────────────────────────
if [ -f "$SCRIPT_DIR/.hydra.env" ]; then
  set -a; source "$SCRIPT_DIR/.hydra.env"; set +a
  log "Loaded config from .hydra.env"
elif [ -f "$SCRIPT_DIR/.hydra.env.example" ]; then
  warn "No .hydra.env found — using defaults. Run setup.sh or copy .hydra.env.example."
fi

# ── Apply defaults ────────────────────────────────────────────
PORT="${HYDRA_PORT:-3456}"
PROVIDER="${HYDRA_PROVIDER:-ollama}"
MODEL="${HYDRA_MODEL:-qwen3-coder-next:cloud}"
SPOOF="${HYDRA_SPOOF:-claude-sonnet-4-5-20250929}"
PASSTHROUGH="${HYDRA_PASSTHROUGH:-lead}"
GITHUB_REPO="${1:-${MULTICLAUDE_REPO:-}}"

# ── Preflight checks ──────────────────────────────────────────
command -v node >/dev/null    || error "Node.js not found. Install: https://nodejs.org"
command -v ollama >/dev/null  || error "Ollama not found. Install: curl -fsSL https://ollama.com/install.sh | sh"

export PATH="$PATH:$HOME/go/bin"
if ! command -v multiclaude >/dev/null 2>&1; then
  warn "multiclaude not found. Install: go install github.com/dlorenc/multiclaude/cmd/multiclaude@latest"
  MULTICLAUDE_AVAILABLE=false
else
  MULTICLAUDE_AVAILABLE=true
fi

# ── Build proxy if needed ─────────────────────────────────────
if [ ! -f "$SCRIPT_DIR/dist/index.js" ]; then
  log "Building HydraProxy..."
  cd "$SCRIPT_DIR" && npm install && npm run build
  log "Build complete."
fi

# ── Stop any existing proxy on this port ──────────────────────
EXISTING_PID=$(lsof -ti:"$PORT" 2>/dev/null || true)
if [ -n "$EXISTING_PID" ]; then
  warn "Stopping existing process on port $PORT (PID $EXISTING_PID)..."
  kill "$EXISTING_PID" 2>/dev/null || true
  sleep 1
fi

# ── Build proxy args ──────────────────────────────────────────
PROXY_ARGS="--provider $PROVIDER --model $MODEL --port $PORT --spoof $SPOOF --passthrough $PASSTHROUGH"
[ -n "${HYDRA_TARGET_URL:-}" ] && PROXY_ARGS="$PROXY_ARGS --target-url $HYDRA_TARGET_URL"

# ── Start proxy ───────────────────────────────────────────────
mkdir -p "$SCRIPT_DIR/logs"
log "Starting HydraProxy: $PROVIDER/$MODEL → port $PORT"

nohup node "$SCRIPT_DIR/dist/index.js" $PROXY_ARGS \
  > "$SCRIPT_DIR/logs/proxy.log" 2>&1 &
PROXY_PID=$!
echo "$PROXY_PID" > "$SCRIPT_DIR/logs/proxy.pid"

# ── Wait for proxy to be healthy ──────────────────────────────
info "Waiting for proxy to be ready..."
for i in $(seq 1 15); do
  if curl -s "http://localhost:$PORT/health" >/dev/null 2>&1; then
    log "Proxy is up. (PID $PROXY_PID)"
    break
  fi
  sleep 1
  if [ "$i" -eq 15 ]; then
    error "Proxy failed to start after 15s. Check logs/proxy.log:\n$(cat $SCRIPT_DIR/logs/proxy.log)"
  fi
done

# ── Set env for multiclaude ───────────────────────────────────
export ANTHROPIC_BASE_URL="http://localhost:$PORT"
log "ANTHROPIC_BASE_URL=$ANTHROPIC_BASE_URL"

# ── Launch multiclaude ────────────────────────────────────────
if [ "$MULTICLAUDE_AVAILABLE" = true ]; then
  # Stop stale daemon if running without the right env
  if multiclaude daemon status 2>/dev/null | grep -q "running"; then
    warn "Stopping existing multiclaude daemon (may not have correct env)..."
    multiclaude daemon stop 2>/dev/null || true
    sleep 1
  fi

  log "Starting multiclaude daemon..."
  multiclaude daemon start

  if [ -n "$GITHUB_REPO" ]; then
    REPO_NAME=$(basename "$GITHUB_REPO" .git)
    if multiclaude repo list 2>/dev/null | grep -q "$REPO_NAME"; then
      log "Repo $REPO_NAME already initialized."
    else
      log "Initializing repo: $GITHUB_REPO"
      multiclaude repo init "$GITHUB_REPO"
    fi
    TMUX_SESSION="mc-$REPO_NAME"
  else
    warn "No GitHub repo specified. Pass as argument or set MULTICLAUDE_REPO in .hydra.env"
    warn "  ./start.sh https://github.com/you/your-repo"
    TMUX_SESSION=""
  fi
else
  warn "multiclaude not available — skipping. Proxy is running, use manually:"
  warn "  ANTHROPIC_BASE_URL=http://localhost:$PORT claude"
fi

# ── Summary ───────────────────────────────────────────────────
echo ""
echo -e "${GREEN}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${NC}"
echo -e "${GREEN}  HydraTeams running${NC}"
echo -e "${GREEN}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${NC}"
echo -e "  Proxy:   http://localhost:$PORT  (PID $PROXY_PID)"
echo -e "  Model:   $PROVIDER/$MODEL"
echo -e "  Logs:    $SCRIPT_DIR/logs/proxy.log"
[ -n "$TMUX_SESSION" ] && echo -e "  Attach:  tmux attach -t $TMUX_SESSION"
echo -e ""
echo -e "  To stop: ./stop.sh"
echo -e "${GREEN}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${NC}"
