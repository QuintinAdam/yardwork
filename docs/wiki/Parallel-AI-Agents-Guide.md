# Parallel AI Agents Guide

Modern coding workflows frequently run multiple AI coding agents (Claude Code, Antigravity, Codex,
Cursor) in parallel against separate Git worktrees — or even multiple subagents inside the same
worktree. Yardwork ships first-class agent skills, preflight scripts, locking, and safety hooks to
keep those runs isolated and safe.

## 1. Install the Bundled Skill & Safety Hooks

From your repository root:

```bash
yardwork install-skill --agent all --with-hooks
```

Or target a specific agent:

```bash
yardwork install-skill --agent claude --with-hooks
yardwork install-skill --agent antigravity --with-hooks
yardwork install-skill --agent codex
yardwork install-skill --agent cursor
```

What gets installed:

| Agent | Skill / Rules Location | Hook Config (with `--with-hooks`) |
| --- | --- | --- |
| Claude Code | `.claude/skills/yardwork/` (`SKILL.md`, `scripts/`, `hooks/`) | Merged into `.claude/settings.json` |
| Antigravity | `.agents/skills/yardwork/` (`SKILL.md`, `scripts/`, `hooks/`) | Merged into `.agents/hooks.json` |
| Codex | `.agents/skills/yardwork/` + `.agents/YARDWORK.md` | — |
| Cursor | `.cursor/rules/yardwork.mdc` | — |

The hook merger is idempotent: re-running `install-skill --with-hooks` preserves your existing
settings and skips duplicate hook entries.

## 2. What the Safety Hook (`yardwork_safety_hook.py`) Blocks

The bundled Python `PreToolUse` hook supports both Claude Code (`tool_input.command`) and
Antigravity (`toolCall.args.CommandLine`) payload formats. It fails open (`{}`) on malformed JSON
or unrelated tools so sessions are never wedged.

It blocks three categories of dangerous commands:

1. **Secret-leaking process or full-environment dumps:**
   - `ps aux`, `ps -ef`, `ps e`, `ps -o command/cmd/args/env`
   - `pgrep -fl`, `pgrep -a`, `pgrep --list-full`
   - bare `env`, bare `printenv`, bare `export` / `export -p`
   - `/proc/<pid>/environ`, `/proc/<pid>/cmdline`
   - inline dumps like `ruby -e 'p ENV'`, `python3 -c 'print(os.environ)'`,
     `node -e 'console.log(process.env)'`
   - *(Single-key lookups such as `printenv PORT`, `ENV["PORT"]`, and `os.environ.get("PORT")` remain allowed.)*
2. **Destructive drops against shared PostgreSQL port `5432`:**
   - `dropdb` targeting local port `5432` (default or explicit)
   - `psql -c "DROP DATABASE ..."` targeting local port `5432`
   - *(Overridable deliberately with `ALLOW_SHARED_DB_DROP=1`, or by targeting an isolated slot port such as `-p 54401`.)*
3. **Raw filesystem deletion/moves of active worktrees:**
   - `rm`, `mv`, or `trash` targeting `.worktree`, `.worktree/pg`, or linked Git worktree roots
     (detected via their `.git` gitdir file pointing to `/worktrees/`).
   - Forces safe teardown through `bin/worktree down --remove`.

## 3. Preflight Script for Autonomous Sessions

Agents can invoke the bundled preflight script from anywhere in a repository:

```bash
.claude/skills/yardwork/scripts/ensure-worktree-ready.sh
# or
.agents/skills/yardwork/scripts/ensure-worktree-ready.sh
```

The script verifies `.worktree/env` and checks PostgreSQL readiness via `pg_isready`. If the
worktree is not yet provisioned or stopped, it invokes `bin/worktree up` (or `yardwork up`) and
prints `status`.

- If the script exits with **`2`** (missing golden cluster), build the golden cluster once from the
  main checkout (`bin/worktree golden` or `bin/worktree golden --from-schema`).

## 4. Serializing Concurrent Subagents (`exec --lock`)

Two *different* worktrees run completely in parallel with zero blocking because each owns its own
PostgreSQL cluster, Redis server, and port slot.

When two commands run **inside the same worktree** (for example, parallel subagents running tests
or migrations against one branch), wrap them with `--lock`:

```bash
bin/worktree exec --lock -- bundle exec rails test test/models/order_test.rb
```

`Yardwork::LockRunner` uses Ruby's built-in `File#flock` on a per-worktree lockfile, so commands
inside the same worktree serialize cleanly without stalling any other worktree.

## 5. Safe AI Agent Workflow Checklist

1. **Provision first:** Run `ensure-worktree-ready.sh` or `bin/worktree up` before running tests or
   migrations in a linked worktree.
2. **Run targeted tests:** Use `bin/worktree exec -- bundle exec rails test <file>` (or add `--lock`
   when sharing a worktree).
3. **Dump schema cleanly:** Use `bin/worktree dump` rather than hand-editing `db/structure.sql`.
4. **Never inspect secrets:** Use `bin/worktree status`, `bin/worktree list`, `ps -o pid,etime -p <pid>`,
   `pgrep postgres`, or `lsof -i :54401` instead of `ps aux` or bare `env`.
5. **Tear down safely:** Always finish with `bin/worktree down --remove` — never `rm -rf`.
6. **Sandbox external APIs:** Combine `ports.custom.fake_llm` with `env.overrides` and
   `env.switches.REAL_LLM` — see the
   [`rails-ai-sandbox` template](https://github.com/QuintinAdam/yardwork/tree/main/templates/rails-ai-sandbox).
