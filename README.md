# MultiClaude-Open-Models

> Run multiclaude agent teams powered by open models via Ollama — locally or in the cloud.

This project merges two excellent open-source tools:

- **[HydraTeams](https://github.com/Pickle-Pixel/HydraTeams)** by [@Pickle-Pixel](https://github.com/Pickle-Pixel) — a translation proxy that makes Claude Code Agent Teams model-agnostic
- **[multiclaude](https://github.com/dlorenc/multiclaude)** by [@dlorenc](https://github.com/dlorenc) — a repo-centric orchestrator that runs parallel Claude Code agents via tmux + GitHub PRs

The addition here is straightforward: wire them together with native Ollama support so that multiclaude's worker agents run on open models (Qwen3-Coder-Next, Llama, Mistral, etc.) while the supervisor and orchestration layer stay on real Claude.

---

## What This Is Not

Not a new framework. Not a rewrite of either project. The proxy is ~600 lines. multiclaude is unchanged. This is plumbing — a launcher script, a config file, and one meaningful proxy improvement — that connects two existing tools and gets open models working as proper coding agents.

---

## The Proxy Improvement: Native Ollama API

The original HydraTeams Ollama provider translated requests through the OpenAI Chat Completions format:

```
Claude Code → Anthropic format → proxy → OpenAI format → Ollama /v1/chat/completions
                                                        ← OpenAI SSE ←
              Anthropic SSE ←──────────────────────────
```

Ollama actually implements the Anthropic Messages API natively at `/v1/messages`. So the translation was unnecessary — and a potential source of tool-calling bugs. This fork removes it:

```
Claude Code → Anthropic format → proxy (swap model + auth token) → Ollama /v1/messages
                                                                  ← Anthropic SSE ←
              Anthropic SSE ←──────────────────────────────────────
```

The proxy now just replaces the model name (spoofed Claude → real Ollama model) and sets `x-api-key: ollama`, then pipes bytes straight through. No format translation. No SSE re-encoding. Ollama's own implementation handles tool calling natively, which is more reliable than a hand-rolled translation layer.

---

## How It Works

```
┌──────────────────────────────────────┐
│  multiclaude supervisor              │  Real Claude (passthrough)
│  multiclaude merge-queue             │  Detected by <!-- hydra:lead --> marker
│  multiclaude workspace               │  Routes directly to Anthropic
└──────────────────┬───────────────────┘
                   │ spawns workers with
                   │ ANTHROPIC_BASE_URL=http://localhost:3456
                   ▼
┌──────────────────────────────────────┐
│  multiclaude worker agents           │  Full Claude Code — all 15+ tools
│  (one per task, isolated worktree)   │  Read, Write, Edit, Bash, Git, gh
│  Think they're calling Claude        │  Create branches, commit, open PRs
└──────────────────┬───────────────────┘
                   │ POST /v1/messages
                   ▼
┌──────────────────────────────────────┐
│  HydraProxy  :3456                   │
│                                      │
│  <!-- hydra:lead --> in system prompt │  → passthrough to real Anthropic
│  No marker (worker agents)           │  → Ollama /v1/messages (native)
└──────────────────┬───────────────────┘
                   │
                   ▼
┌──────────────────────────────────────┐
│  Ollama                              │  Local daemon or cloud
│  qwen3-coder-next:cloud              │  256k context, native tool calling
│  (or any tool-capable model)         │  80B params / 3B active (MoE)
└──────────────────────────────────────┘
```

multiclaude's CI-as-arbiter model applies unchanged: workers create PRs, CI validates, passing PRs merge. The only difference is the LLM brain powering each worker.

---

## Quick Start

### Prerequisites

- macOS or Linux
- Claude Code CLI (`claude`)
- Anthropic API key or Claude subscription
- GitHub account (multiclaude uses PRs for coordination)

### 1. Clone and run setup

```bash
git clone https://github.com/SeanMcGrathCT/MultiClaude-Open-Models.git
cd MultiClaude-Open-Models
./setup.sh
```

`setup.sh` installs: Node.js, Ollama, Go, tmux, GitHub CLI, multiclaude. Skips anything already installed.

### 2. Authenticate

```bash
ollama signin      # Ollama cloud account (ollama.com)
gh auth login      # GitHub CLI
```

### 3. Configure

```bash
cp .hydra.env.example .hydra.env
nano .hydra.env    # set MULTICLAUDE_REPO and optionally OLLAMA_API_KEY
```

Minimum config:

```bash
HYDRA_MODEL=qwen3-coder-next:cloud
MULTICLAUDE_REPO=https://github.com/you/your-project
```

### 4. Launch

```bash
./start.sh
# or with explicit repo:
./start.sh https://github.com/you/your-project
```

This starts the proxy, waits for it to be healthy, exports `ANTHROPIC_BASE_URL`, starts the multiclaude daemon with the correct environment, and initialises the repo.

### 5. Spawn a worker

```bash
multiclaude worker create "add input validation to the login form"
tmux attach -t mc-your-project
```

The worker runs as a full Claude Code agent, powered by Ollama, creating a branch and PR when done.

---

## Role-Based Model Assignment

Different roles in a multiclaude team have different requirements. You can run multiple proxies on different ports and assign each role to the most appropriate model.

### Default single-proxy setup

```
supervisor   → real Claude (passthrough via hydra:lead marker)
merge-queue  → real Claude (passthrough)
workspace    → real Claude (passthrough)
workers      → Ollama qwen3-coder-next:cloud
```

This is what `./start.sh` gives you out of the box.

### Multi-proxy setup (advanced)

Run one proxy per model, then route specific agent types to specific proxies.

**Terminal 1 — Fast model for simple workers**
```bash
node dist/index.js \
  --provider ollama \
  --model qwen2.5-coder:7b \
  --port 3457 \
  --spoof claude-haiku-4-5-20251001 \
  --passthrough lead
```

**Terminal 2 — Strong model for complex workers**
```bash
node dist/index.js \
  --provider ollama \
  --model qwen3-coder-next:cloud \
  --port 3458 \
  --spoof claude-sonnet-4-5-20250929 \
  --passthrough lead
```

**Terminal 3 — Different provider for code review**
```bash
node dist/index.js \
  --provider openai \
  --model gpt-4o \
  --port 3459 \
  --spoof claude-opus-4-6 \
  --passthrough lead
```

Workers are then spawned against specific proxies:

```bash
# Simple task → cheap fast model
ANTHROPIC_BASE_URL=http://localhost:3457 multiclaude worker create "update README"

# Complex task → strong model
ANTHROPIC_BASE_URL=http://localhost:3458 multiclaude worker create "refactor auth middleware"

# Review task → different provider
ANTHROPIC_BASE_URL=http://localhost:3459 multiclaude review https://github.com/you/repo/pull/12
```

### Recommended model assignments by role

| Role | Recommended Model | Why |
|---|---|---|
| Supervisor | Real Claude (passthrough) | Orchestration quality matters most here |
| Merge Queue | Real Claude (passthrough) | PR validation needs reliable judgement |
| Workspace | Real Claude (passthrough) | This is your direct interface |
| Worker (complex) | `qwen3-coder-next:cloud` | Best open-model tool calling, 256k context |
| Worker (simple) | `qwen2.5-coder:7b` | Fast and cheap for small tasks |
| Worker (local/private) | `qwen2.5-coder:32b` | Strong quality, no cloud dependency |
| Reviewer | `gpt-4o` or second Ollama model | Different model = different perspective, catches more bugs |

### Which Ollama models support tool calling?

Tool calling is non-negotiable for Claude Code agent loops. Models that work:

| Model | Size | Tool Calling | Notes |
|---|---|---|---|
| `qwen3-coder-next:cloud` | Cloud | Excellent | Purpose-built for agentic coding, 256k context |
| `qwen3-coder-next` | 52GB | Excellent | Same, local (needs ~48GB RAM) |
| `qwen2.5-coder:32b` | 20GB | Very good | Best fully local option |
| `qwen2.5-coder:7b` | 4.7GB | Good | Fast, 8GB RAM, good enough for simple tasks |
| `llama3.1:8b` | 5GB | Moderate | Reasonable fallback |
| `mistral-nemo` | 7.1GB | Good | Solid general-purpose |

Avoid: `phi3`, `codellama`, `llama2`, `tinyllama` — weak or no tool calling support.

---

## Configuration Reference

### `.hydra.env`

```bash
# Proxy
HYDRA_PORT=3456
HYDRA_PROVIDER=ollama
HYDRA_MODEL=qwen3-coder-next:cloud
HYDRA_SPOOF=claude-sonnet-4-5-20250929
HYDRA_PASSTHROUGH=lead

# Ollama
OLLAMA_API_KEY=           # leave blank for local daemon
HYDRA_TARGET_URL=         # leave blank for default (127.0.0.1:11434)

# multiclaude
MULTICLAUDE_REPO=https://github.com/you/your-repo
```

### Proxy CLI flags

| Flag | Default | Description |
|---|---|---|
| `--provider` | `openai` | `ollama`, `openai`, `chatgpt` |
| `--model` | (required) | Ollama model name or OpenAI model |
| `--port` | `3456` | Proxy listen port |
| `--spoof` | `claude-sonnet-4-5-20250929` | Model name shown to Claude Code |
| `--passthrough` | (none) | `lead` — pass requests with `<!-- hydra:lead -->` to real Anthropic |
| `--target-url` | (auto) | Override default endpoint URL |

### Environment variables for auth

| Variable | Provider | Description |
|---|---|---|
| `OPENAI_API_KEY` | openai | OpenAI API key |
| `OLLAMA_API_KEY` | ollama | Direct Ollama cloud API key (not needed if using local daemon) |
| `ANTHROPIC_API_KEY` | passthrough | Used when relaying lead requests to Anthropic |

---

## Scripts

| Script | Description |
|---|---|
| `./setup.sh` | One-time machine setup — installs all dependencies |
| `./start.sh [repo-url]` | Start proxy + multiclaude daemon with correct env |
| `./stop.sh` | Stop proxy and multiclaude |

---

## The `<!-- hydra:lead -->` Marker

Add this HTML comment anywhere in your project's `CLAUDE.md`:

```markdown
<!-- hydra:lead -->
```

The proxy reads the system prompt of every incoming request. Requests containing this marker are passed through to real Anthropic. Requests without it (workers) go to Ollama.

multiclaude's supervisor, merge-queue, and workspace prompts already have this marker added in this repo's config at `~/.multiclaude/prompts/`.

---

## Credits

This project would not exist without:

**[HydraTeams](https://github.com/Pickle-Pixel/HydraTeams)** — [@Pickle-Pixel](https://github.com/Pickle-Pixel)
The core proxy architecture, API translation layer, passthrough routing, and the insight that Claude Code teammates only need their LLM brain swapped — not the entire agentic body. All the hard proxy work is theirs.

**[multiclaude](https://github.com/dlorenc/multiclaude)** — [@dlorenc](https://github.com/dlorenc)
The tmux-based multi-agent orchestration, git worktree isolation, PR-as-coordination-mechanism, and the Brownian ratchet philosophy. The supervisor, merge-queue, worker agent architecture is entirely their design.

**[Ollama](https://ollama.com)**
For implementing the Anthropic Messages API natively, which is what makes the simplified proxy approach possible.

---

## License

The proxy code is MIT licensed, consistent with the original [HydraTeams](https://github.com/Pickle-Pixel/HydraTeams) license. multiclaude is a separate binary installed independently under its own license.
