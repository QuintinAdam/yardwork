# Rails AI Sandbox Starter Template

Yardwork configuration for AI-enabled Rails applications where parallel Git worktrees and autonomous coding agents run tests against a **per-worktree fake LLM HTTP server** instead of paid external APIs.

## Files Included

| File | Destination |
| --- | --- |
| `config/worktree.yml` | `config/worktree.yml` |
| `Procfile.dev` | `Procfile.dev` |

## Setup

1. Install Yardwork in your Rails app (or copy these files directly):

   ```bash
   bundle add yardwork --group development,test
   bin/rails generate yardwork:install
   ```

2. Copy `config/worktree.yml` and update `app_name`, `dev_database`, and `test_database` (default: `ai_app`).
3. Provide a lightweight stub server at `script/fake_llm_server.rb` (or swap the `fake_llm` line in `Procfile.dev` for your mock server binary, such as WireMock, Prism, or a WEBrick/Rack stub) listening on `--port`.
4. Copy `Procfile.dev`.
5. Build the golden cluster and create a worktree:

   ```bash
   yardwork doctor
   yardwork golden --from-schema
   yardwork new feat/prompt-eval
   ```

6. Start Rails and the isolated fake LLM server:

   ```bash
   cd ../ai_app-feat-prompt-eval
   yardwork exec -- bin/dev
   ```

## How Port Slot & LLM Safety Work

### Custom Port Slot (`ports.custom.fake_llm`)

Setting `ports.custom.fake_llm: 4700` assigns every worktree slot `N` a deterministic port `4700 + N` and writes `WORKTREE_FAKE_LLM_PORT` into `.worktree/env`:

| Worktree | Slot | Rails (`PORT`) | Postgres (`WORKTREE_PG_PORT`) | Fake LLM (`WORKTREE_FAKE_LLM_PORT`) |
| --- | --- | --- | --- | --- |
| Main checkout | `0` | `4000` | `54400` | `4700` |
| Worktree A | `1` | `4001` | `54401` | `4701` |
| Worktree B | `2` | `4002` | `54402` | `4702` |

### Default Sandbox Overrides (`env.overrides` + `env.defaults`)

- `env.overrides` sets `OPENAI_BASE_URL` and `ANTHROPIC_BASE_URL` to `http://127.0.0.1:$WORKTREE_FAKE_LLM_PORT` and replaces `OPENAI_API_KEY` / `ANTHROPIC_API_KEY` with dummy sandbox tokens.
- Putting the keys and base URLs in `env.overrides` (rather than `env.defaults`) ensures two important guarantees:
  1. Even if a developer's shell exports real API keys, worktrees still stay sandboxed by default.
  2. When Yardwork's Rails boot loader (`Yardwork::Rails::WorktreeEnv`) parses `.worktree/env`, `WORKTREE_FAKE_LLM_PORT` is already populated before `$WORKTREE_FAKE_LLM_PORT` is expanded.
- `env.defaults` holds non-sensitive fallback settings (`FAKE_LLM_MODE`, `LLM_REQUEST_TIMEOUT`) that only apply when unset.

### Explicit Opt-In Escape Hatch (`env.switches.REAL_LLM`)

When a human deliberately wants to hit a real provider API, pass `REAL_LLM=1`:

```bash
REAL_LLM=1 yardwork exec -- bundle exec rspec spec/integration/live_llm_spec.rb
```

Because `env.switches.REAL_LLM` lists `OPENAI_API_KEY`, `OPENAI_BASE_URL`, `ANTHROPIC_API_KEY`, and `ANTHROPIC_BASE_URL`, Yardwork skips all four overrides and lets your shell's real values pass through for that invocation.

> **Note:** For non-Rails CLI tools invoked via `yardwork exec` (where `Yardwork::Rails::WorktreeEnv` does not run), load `.worktree/env` through your shell (`eval "$(yardwork env --format sh)"`) if your tool needs `$WORKTREE_FAKE_LLM_PORT` expanded automatically.

## Combining with Yardwork's Agent Skill & Safety Hook

Install the bundled AI agent skill and safety hook so coding agents follow worktree isolation automatically:

```bash
yardwork install-skill --agent claude --with-hooks
```
