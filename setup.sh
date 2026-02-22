#!/usr/bin/env bash
# HydraTeams one-time setup for a new machine
# Run this once after cloning the repo

set -e

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
GREEN='\033[0;32m'; YELLOW='\033[1;33m'; RED='\033[0;31m'; NC='\033[0m'
log()   { echo -e "${GREEN}[setup]${NC} $1"; }
warn()  { echo -e "${YELLOW}[setup]${NC} $1"; }
error() { echo -e "${RED}[setup]${NC} $1"; exit 1; }
ok()    { echo -e "${GREEN}[setup]${NC} ✓ $1"; }

echo ""
echo "  HydraTeams Setup"
echo "  ════════════════"
echo ""

# ── Detect OS ────────────────────────────────────────────────
OS="$(uname -s)"
ARCH="$(uname -m)"
log "Detected: $OS/$ARCH"

# ── Homebrew (macOS) ──────────────────────────────────────────
if [ "$OS" = "Darwin" ]; then
  if ! command -v brew >/dev/null 2>&1; then
    log "Installing Homebrew..."
    /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"
  else
    ok "Homebrew"
  fi
fi

# ── Node.js ───────────────────────────────────────────────────
if ! command -v node >/dev/null 2>&1; then
  log "Installing Node.js..."
  if [ "$OS" = "Darwin" ]; then
    brew install node
  else
    curl -fsSL https://deb.nodesource.com/setup_20.x | sudo -E bash -
    sudo apt-get install -y nodejs
  fi
else
  ok "Node.js $(node --version)"
fi

# ── Ollama ────────────────────────────────────────────────────
if ! command -v ollama >/dev/null 2>&1; then
  log "Installing Ollama..."
  curl -fsSL https://ollama.com/install.sh | sh
else
  ok "Ollama $(ollama --version 2>/dev/null | head -1)"
fi

# ── Go ────────────────────────────────────────────────────────
if ! command -v go >/dev/null 2>&1; then
  log "Installing Go..."
  if [ "$OS" = "Darwin" ]; then
    brew install go
  else
    sudo apt-get install -y golang-go
  fi
else
  ok "Go $(go version | awk '{print $3}')"
fi

# ── tmux ─────────────────────────────────────────────────────
if ! command -v tmux >/dev/null 2>&1; then
  log "Installing tmux..."
  if [ "$OS" = "Darwin" ]; then
    brew install tmux
  else
    sudo apt-get install -y tmux
  fi
else
  ok "tmux $(tmux -V)"
fi

# ── GitHub CLI ───────────────────────────────────────────────
if ! command -v gh >/dev/null 2>&1; then
  log "Installing GitHub CLI..."
  if [ "$OS" = "Darwin" ]; then
    brew install gh
  else
    curl -fsSL https://cli.github.com/packages/githubcli-archive-keyring.gpg | sudo dd of=/usr/share/keyrings/githubcli-archive-keyring.gpg
    echo "deb [arch=$(dpkg --print-architecture) signed-by=/usr/share/keyrings/githubcli-archive-keyring.gpg] https://cli.github.com/packages stable main" | sudo tee /etc/apt/sources.list.d/github-cli.list
    sudo apt-get update && sudo apt-get install -y gh
  fi
else
  ok "GitHub CLI $(gh --version | head -1)"
fi

# ── multiclaude ──────────────────────────────────────────────
export PATH="$PATH:$HOME/go/bin"
if ! command -v multiclaude >/dev/null 2>&1; then
  log "Installing multiclaude..."
  go install github.com/dlorenc/multiclaude/cmd/multiclaude@latest
  ok "multiclaude installed to $HOME/go/bin"
else
  ok "multiclaude"
fi

# Add go/bin to PATH permanently if not already there
SHELL_RC="$HOME/.zshrc"
[ -n "$BASH_VERSION" ] && SHELL_RC="$HOME/.bashrc"
if ! grep -q 'go/bin' "$SHELL_RC" 2>/dev/null; then
  echo 'export PATH="$PATH:$HOME/go/bin"' >> "$SHELL_RC"
  log "Added \$HOME/go/bin to $SHELL_RC"
fi

# ── Build HydraProxy ─────────────────────────────────────────
log "Building HydraProxy..."
cd "$SCRIPT_DIR"
npm install
npm run build
ok "HydraProxy built"

# ── Create .hydra.env ─────────────────────────────────────────
if [ ! -f "$SCRIPT_DIR/.hydra.env" ]; then
  cp "$SCRIPT_DIR/.hydra.env.example" "$SCRIPT_DIR/.hydra.env"
  log "Created .hydra.env from example — edit it to configure this machine."
else
  ok ".hydra.env already exists"
fi

# ── Auth reminders ────────────────────────────────────────────
echo ""
echo "  ════════════════════════════════════════"
echo "  Setup complete. Manual steps remaining:"
echo "  ════════════════════════════════════════"
echo ""

# Ollama auth
if ! ollama list 2>/dev/null | grep -q "cloud"; then
  echo "  1. Sign in to Ollama cloud:"
  echo "     ollama signin"
  echo ""
fi

# GitHub auth
if ! gh auth status >/dev/null 2>&1; then
  echo "  2. Authenticate with GitHub:"
  echo "     gh auth login"
  echo ""
fi

# Claude Code auth
if ! command -v claude >/dev/null 2>&1; then
  echo "  3. Install Claude Code:"
  echo "     npm install -g @anthropic-ai/claude-code"
  echo ""
fi

echo "  Then edit .hydra.env and run:"
echo "     ./start.sh https://github.com/you/your-repo"
echo ""
