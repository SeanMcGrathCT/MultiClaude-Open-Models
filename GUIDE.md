# MultiClaude-Open-Models: Full Guide

> Step-by-step instructions for running multiclaude agent teams on open models via Ollama.

---

## Table of Contents

1. [How It Works](#how-it-works)
2. [First-Time Setup](#first-time-setup)
3. [Daily Launch](#daily-launch)
4. [The Lead Marker](#the-lead-marker)
5. [Ollama Models](#ollama-models)
6. [Role-Based Model Assignment](#role-based-model-assignment)
7. [Multi-Proxy Setup](#multi-proxy-setup)
8. [Using multiclaude](#using-multiclaude)
9. [Using Without multiclaude](#using-without-multiclaude)
10. [Other Providers](#other-providers)
11. [Proxy Reference](#proxy-reference)
12. [Troubleshooting](#troubleshooting)

---

## How It Works

Claude Code Agent Teams spawns teammates as separate Claude Code processes. Each process calls the Anthropic Messages API to communicate with its LLM. The proxy intercepts those calls and reroutes them.

The key insight from [HydraTeams](https://github.com/Pickle-Pixel/HydraTeams): the proxy only replaces the **LLM brain**. The agentic body — all 15+ Claude Code tools, file access, bash, git, coordination — is unchanged. A teammate powered by Qwen3 still has full Read, Write, Edit, Bash, Glob, Grep, and Git capability.

### Why Ollama works natively

Earlier versions of HydraTeams translated requests through the OpenAI Chat Completions format to reach Ollama. This worked but introduced an unnecessary translation layer. Ollama implements the Anthropic Messages API natively at `/v1/messages`, which means the proxy can skip translation entirely — just swap the model name, set a dummy auth token, and pipe bytes straight through. Ollama's own implementation handles streaming and tool calling without any re-encoding on our side.

### Routing logic

Every incoming request is inspected for the `<!-- hydra:lead -->` marker in its system prompt:

- **Marker present** → request is from the lead agent → forwarded directly to Anthropic
- **No marker** → request is from a worker → forwarded to Ollama (or configured provider)

This is how supervisor, merge-queue, and workspace agents use real Claude while workers use open models — all through the same proxy, on the same port.

---

## First-Time Setup

Run once on each new machine:

```bash
git clone https://github.com/SeanMcGrathCT/MultiClaude-Open-Models.git
cd MultiClaude-Open-Models
./setup.sh
```

This installs: Node.js, Ollama, Go, tmux, GitHub CLI, multiclaude. Skips anything already present. Works on macOS (via Homebrew) and Ubuntu/Debian.

After setup, authenticate with external services:

```bash
# Ollama cloud (needed for cloud models like qwen3-coder-next:cloud)
ollama signin

# GitHub (needed for multiclaude PR workflow)
gh auth login
```

Then create your local config:

```bash
cp .hydra.env.example .hydra.env
```

Edit `.hydra.env` — at minimum, set your repo:

```bash
MULTICLAUDE_REPO=https://github.com/you/your-project
HYDRA_MODEL=qwen3-coder-next:cloud
```

---

## Daily Launch

```bash
./start.sh
```

Or with an explicit repo (overrides `.hydra.env`):

```bash
./start.sh https://github.com/you/your-project
```

What this does, in order:

1. Loads `.hydra.env`
2. Kills any existing proxy on the configured port
3. Builds the proxy if `dist/` is missing
4. Starts the proxy in the background, waits for it to pass a health check
5. Exports `ANTHROPIC_BASE_URL=http://localhost:PORT` in the same shell
6. Stops any stale multiclaude daemon (important — it may have the wrong env)
7. Starts a fresh multiclaude daemon, which inherits the env var
8. Initialises the GitHub repo in multiclaude if not already done

**The daemon must be started in the same shell where `ANTHROPIC_BASE_URL` is set.** The daemon inherits env at launch time. `./start.sh` handles this automatically.

To stop everything:

```bash
./stop.sh
```

---

## The Lead Marker

Add this to your project's `CLAUDE.md`:

```markdown
<!-- hydra:lead -->
```

The proxy reads the system prompt of every request. Requests containing this marker are passed through to real Anthropic. Requests without it are routed to your configured model.

In multiclaude, the supervisor, merge-queue, and workspace agents already have this marker in their system prompts (configured in `~/.multiclaude/prompts/`). Workers do not. So:

- Supervisor → real Claude
- Merge queue → real Claude
- Your workspace → real Claude
- Workers → Ollama

You don't need to touch the marker after initial setup. It's already wired in.

---

## Ollama Models

### Ollama Cloud (recommended)

Requires an Ollama account and `ollama signin`. Models run on Ollama's datacenter infrastructure — faster than local, access to larger models.

```bash
# Pull the cloud routing config (small)
ollama run qwen3-coder-next:cloud "hello"

# Then use in proxy:
HYDRA_MODEL=qwen3-coder-next:cloud
```

Plans: Free (light use), Pro ($20/mo, day-to-day agentic work), Max ($100/mo, heavy sustained use).

### Local models

No cloud dependency after the initial pull. Requires sufficient RAM/VRAM.

```bash
ollama pull qwen2.5-coder:7b    # 4.7GB, 8GB RAM
ollama pull qwen2.5-coder:32b   # 20GB, 24GB RAM
ollama pull llama3.1:8b          # 5GB, 8GB RAM
```

### Direct cloud API (no local daemon)

For headless servers without a local Ollama install:

```bash
# Get API key from ollama.com/settings/keys, then:
OLLAMA_API_KEY=your_key
HYDRA_TARGET_URL=https://ollama.com/v1/messages
```

---

## Role-Based Model Assignment

Different agent roles have different requirements. The default setup routes everything through one proxy, but you can run multiple proxies to give each role the right model.

### Default: single proxy

All traffic goes through port 3456. The marker determines whether it hits real Claude or Ollama.

```
supervisor   → real Claude (passthrough)
merge-queue  → real Claude (passthrough)
workspace    → real Claude (passthrough)
all workers  → Ollama qwen3-coder-next:cloud
```

This is what `./start.sh` configures. Good starting point.

### Routing logic for role assignment

The `--passthrough` flag and `--spoof` flag work together to enable routing:

- `--spoof claude-haiku-4-5-20251001` makes the proxy advertise itself as Haiku
- `--spoof claude-sonnet-4-5-20250929` makes it advertise as Sonnet
- `--spoof claude-opus-4-6` makes it advertise as Opus

Claude Code's task system can use the spoofed model name to select which proxy (and therefore which model) a spawned agent uses. This is how you assign different models to different worker types.

### Assigning models by task type

**Cheap and fast** — Simple tasks like updating docs, fixing typos, adding comments:

```bash
node dist/index.js \
  --provider ollama \
  --model qwen2.5-coder:7b \
  --port 3457 \
  --spoof claude-haiku-4-5-20251001 \
  --passthrough lead
```

**Strong and capable** — Complex refactoring, new features, architecture changes:

```bash
node dist/index.js \
  --provider ollama \
  --model qwen3-coder-next:cloud \
  --port 3458 \
  --spoof claude-sonnet-4-5-20250929 \
  --passthrough lead
```

**Alternative perspective for review** — A different provider catches different bugs:

```bash
node dist/index.js \
  --provider openai \
  --model gpt-4o \
  --port 3459 \
  --spoof claude-opus-4-6 \
  --passthrough lead
```

Spawn workers against specific proxies:

```bash
# Simple task → cheap model
ANTHROPIC_BASE_URL=http://localhost:3457 \
  multiclaude worker create "update the contributing guide"

# Complex task → strong model
ANTHROPIC_BASE_URL=http://localhost:3458 \
  multiclaude worker create "implement OAuth2 login flow"

# Code review → different provider
ANTHROPIC_BASE_URL=http://localhost:3459 \
  multiclaude review https://github.com/you/repo/pull/5
```

### Recommended model assignments

| Role | Model | Port | Spoof | Why |
|---|---|---|---|---|
| Supervisor | Real Claude | — | — | Orchestration quality matters most |
| Merge Queue | Real Claude | — | — | PR validation needs reliable judgement |
| Workspace | Real Claude | — | — | Your direct interface |
| Simple workers | `qwen2.5-coder:7b` | 3457 | haiku | Fast, cheap, good for small tasks |
| Complex workers | `qwen3-coder-next:cloud` | 3458 | sonnet | Best open model tool calling |
| Local-only workers | `qwen2.5-coder:32b` | 3458 | sonnet | No cloud dependency, strong quality |
| Reviewers | `gpt-4o` or second Ollama | 3459 | opus | Different model = different bugs caught |

### Model capability guide

| Model | RAM | Tool Calling | Best For |
|---|---|---|---|
| `qwen3-coder-next:cloud` | Cloud | Excellent | Agentic coding, purpose-built |
| `qwen3-coder-next` | ~48GB | Excellent | Same, fully local |
| `qwen2.5-coder:32b` | 24GB | Very good | Best local-only option |
| `qwen2.5-coder:7b` | 8GB | Good | Fast simple tasks |
| `llama3.1:8b` | 8GB | Moderate | General fallback |
| `mistral-nemo` | 8GB | Good | General tasks |
| `phi3` | 4GB | Weak | Avoid for agentic use |
| `codellama` | varies | None | Avoid |
| `llama2` | varies | None | Avoid |

---

## Multi-Proxy Setup

To run multiple proxies simultaneously, start each in its own terminal:

```bash
# Terminal 1 — fast workers
node dist/index.js --provider ollama --model qwen2.5-coder:7b --port 3457 --spoof claude-haiku-4-5-20251001 --passthrough lead

# Terminal 2 — strong workers
node dist/index.js --provider ollama --model qwen3-coder-next:cloud --port 3458 --spoof claude-sonnet-4-5-20250929 --passthrough lead

# Terminal 3 — review agents
node dist/index.js --provider openai --model gpt-4o --port 3459 --spoof claude-opus-4-6 --passthrough lead
```

Then start multiclaude **without** `ANTHROPIC_BASE_URL` set at the daemon level (so you control the env per worker spawn):

```bash
multiclaude daemon start
multiclaude repo init https://github.com/you/repo
```

Spawn workers with explicit env:

```bash
ANTHROPIC_BASE_URL=http://localhost:3457 multiclaude worker create "simple task"
ANTHROPIC_BASE_URL=http://localhost:3458 multiclaude worker create "complex task"
```

---

## Using multiclaude

### Core commands

```bash
# Check everything is running
multiclaude status

# Spawn a worker
multiclaude worker create "your task description"

# List active workers
multiclaude worker list

# Attach to tmux session to watch agents work
tmux attach -t mc-your-repo-name

# Navigate tmux windows: Ctrl+b n (next), Ctrl+b p (prev), Ctrl+b d (detach)

# Check messages between agents
multiclaude message list

# View logs for a specific agent
multiclaude logs supervisor
multiclaude logs jolly-otter   # (worker names are random animal names)

# Stop everything
multiclaude stop-all --yes
```

### The multiclaude agent lifecycle

1. You run `multiclaude worker create "task"`
2. multiclaude creates a git worktree and tmux window for the worker
3. Worker Claude Code starts, receives the task
4. Worker reads the codebase, implements the task, runs tests
5. Worker creates a branch, commits, opens a PR with `multiclaude` label
6. Worker signals completion: `multiclaude agent complete`
7. Merge queue checks CI, merges if tests pass
8. Supervisor monitors progress, nudges stuck workers

### Writing good worker tasks

Be specific. Workers do better with clear acceptance criteria:

```bash
# Too vague
multiclaude worker create "improve the API"

# Better
multiclaude worker create "add rate limiting to POST /api/messages — max 10 requests per minute per user, return 429 with Retry-After header"
```

### ROADMAP.md

Create a `ROADMAP.md` in your project repo. multiclaude's supervisor reads it to check if tasks are in scope. Workers also reference it to avoid scope creep:

```markdown
# Roadmap

## P0 (now)
- Add input validation to all API endpoints
- Fix authentication bug in /api/login

## P1 (next)
- Add rate limiting
- Improve error messages

## Out of scope
- UI redesign
- Database migration
```

---

## Using Without multiclaude

You can use the proxy with any Claude Code session — multiclaude is optional.

```bash
# Start proxy
node dist/index.js --provider ollama --model qwen3-coder-next:cloud --passthrough lead

# Launch a teammate manually
ANTHROPIC_BASE_URL=http://localhost:3456 claude
```

This gives you a Claude Code session powered by Ollama. All tools work. Give it tasks directly in the chat interface.

---

## Other Providers

### OpenAI API

```bash
export OPENAI_API_KEY=sk-...

node dist/index.js \
  --provider openai \
  --model gpt-4o \
  --passthrough lead
```

### ChatGPT Plus (zero API cost)

```bash
codex --login   # one-time auth

node dist/index.js \
  --provider chatgpt \
  --model gpt-5.3-codex \
  --passthrough lead
```

---

## Proxy Reference

### Health check

```bash
curl http://localhost:3456/health
# {"status":"ok","targetModel":"qwen3-coder-next:cloud",...}
```

### CLI flags

| Flag | Env Var | Default | Description |
|---|---|---|---|
| `--provider` | `HYDRA_TARGET_PROVIDER` | `openai` | `ollama`, `openai`, `chatgpt` |
| `--model` | `HYDRA_TARGET_MODEL` | (required) | Model name |
| `--port` | `HYDRA_PROXY_PORT` | `3456` | Listen port |
| `--spoof` | `HYDRA_SPOOF_MODEL` | `claude-sonnet-4-5-20250929` | Model name reported to Claude Code |
| `--passthrough` | `HYDRA_PASSTHROUGH` | (none) | `lead`, `*`, or model names |
| `--target-url` | `HYDRA_TARGET_URL` | (auto) | Override endpoint URL |

### Auth environment variables

| Variable | Used When | Description |
|---|---|---|
| `ANTHROPIC_API_KEY` | Always | Lead passthrough to Anthropic |
| `OPENAI_API_KEY` | `--provider openai` | OpenAI API key |
| `OLLAMA_API_KEY` | `--provider ollama` + direct cloud | Ollama cloud API key |

---

## Troubleshooting

### `fetch failed` from proxy

Node.js tried IPv6 (`::1`) for `localhost` and Ollama only listens on IPv4. The proxy uses `127.0.0.1` directly to avoid this — if you see it with a custom `--target-url`, use `http://127.0.0.1:...` not `http://localhost:...`.

### Workers use real Claude instead of Ollama

The multiclaude daemon was started before `ANTHROPIC_BASE_URL` was exported. The daemon inherits env at launch time. Use `./start.sh` which handles ordering, or:

```bash
multiclaude stop-all --yes
export ANTHROPIC_BASE_URL=http://localhost:3456
multiclaude daemon start
```

### Worker is stuck, not doing anything

Attach to the tmux session and check the worker window:

```bash
tmux attach -t mc-your-repo
# Ctrl+b n to cycle through windows
```

If the bypass permissions prompt is showing, the daemon started without `--dangerously-skip-permissions`. multiclaude handles this automatically — it usually means the worker needs to be restarted:

```bash
multiclaude agent restart worker-name --force
```

### Tool calling broken — model outputs text instead of using tools

The model doesn't support structured function calling well enough. Switch to a model from the recommended list. `qwen3-coder-next:cloud` is the most reliable.

### `fetch failed` 500 error from teammate session

Check the proxy is actually running:

```bash
curl http://localhost:3456/health
```

If not, the proxy stopped or wasn't started. Run `./start.sh` again.

### Nested session error

```
Claude Code cannot be launched inside another Claude Code session.
```

You can't run `claude` inside an existing Claude Code session. Always launch teammate sessions from a plain terminal, or let multiclaude handle it (it spawns from the daemon, not from inside Claude Code).

### Checking proxy routing in real time

Watch the proxy terminal while requests come in:

```
[LEAD ] 15:21:12 → qwen3-coder-next:cloud (1 msgs, 21 tools)  ← routed to Ollama
[WARM ] 15:21:13 → qwen3-coder-next:cloud (1 msgs, 0 tools)   ← warmup request
```

`LEAD` means "not identified as a teammate by the marker". `WARM` is Claude Code's non-streaming warmup request at startup.

If you expect a passthrough but see it routing to Ollama, check `<!-- hydra:lead -->` is in the CLAUDE.md being loaded for that session.
