---
name: yardwork
description: Provision, test, migrate, dump schema, and safely tear down isolated Git worktrees backed by Copy-on-Write PostgreSQL clusters and isolated Redis instances using Yardwork. Use when working in a linked Git worktree, setting up parallel dev/test databases, running concurrent test suites, dumping schema without corrupting shared DBs, or removing a worktree.
---

# Yardwork

Yardwork gives each Git worktree a deterministic port slot, a Copy-on-Write (CoW) cloned PostgreSQL cluster, an optional isolated Redis instance, and strict guards against mutating or leaking state from the shared PostgreSQL server on port `5432`.

## When to Trigger

Use this skill whenever you need to:
- Provision or verify a linked Git worktree before running servers, migrations, or tests.
- Run parallel test suites or Rake tasks across multiple worktrees or concurrent subagents.
- Run database migrations or regenerate `db/structure.sql` / `db/schema.rb` safely.
- Inspect worktree status, ports, or orphaned processes.
- Shut down and remove a finished Git worktree.

## Quick Provisioning

Run the bundled preflight script from anywhere inside the repository:

```bash
.claude/skills/yardwork/scripts/ensure-worktree-ready.sh
```

(Or `.agents/skills/yardwork/scripts/ensure-worktree-ready.sh` depending on where the skill is installed.)

The script checks `.worktree/env` and PostgreSQL readiness via `pg_isready`, invokes `bin/worktree up` (or `yardwork up`) when needed, and prints `status` on success.

- **Exit code `2` (missing golden cluster):** Build the golden cluster once from the main checkout before retrying:
  ```bash
  bin/worktree golden
  # or, if no shared DB dump is available:
  bin/worktree golden --from-schema
  ```

## Deterministic Port Slots

Every port in a URL or log identifies the owning worktree:

| Slot | Checkout | Rails | PostgreSQL | Redis |
| --- | --- | --- | --- | --- |
| `0` | Main checkout | `4000` | `54400` (optional test-only) | `6400` |
| `N` (`1..N`) | Linked worktree | `4000+N` | `54400+N` | `6400+N` |

Custom ports configured under `ports.custom` follow the same `base + N` offset.

## Running Targeted Tests & Commands

Run commands inside the worktree's isolated environment using `exec`:

```bash
bin/worktree exec -- bundle exec rails test test/models/user_test.rb
```

When **multiple subagents share the same worktree**, pass `--lock` to serialize database-touching commands with a built-in `File#flock`:

```bash
bin/worktree exec --lock -- bundle exec rails test test/models/user_test.rb
```

Prefer targeted test files/lines over full-suite runs while iterating.

## Safe Migrations & Scratch-DB Schema Dumps

- **Apply migrations to the worktree's isolated DBs:**
  ```bash
  bin/worktree migrate
  ```
- **Regenerate schema from a clean scratch DB (committed base schema + branch migrations):**
  ```bash
  bin/worktree dump
  ```
- **Keep the golden cluster current after merging schema changes on the base branch:**
  ```bash
  bin/worktree golden-migrate
  ```

Never run `dropdb`, `psql -c "DROP DATABASE ..."`, or `rails db:drop` against the shared PostgreSQL server on port `5432` unless the user explicitly opts in with `ALLOW_SHARED_DB_DROP=1`.

## Safe Teardown Rules

Always tear down through Yardwork:

```bash
bin/worktree down --remove
```

- **NEVER** run `rm -rf`, `mv`, or `trash` on a worktree directory or on `.worktree` / `.worktree/pg`.
- **Leave the worktree intact** if another active session or AI agent has its CWD inside it. Yardwork refuses unsafe removals by default (exit code `3`).
- Use `bin/worktree prune` to clean up orphaned background processes and stale locks.

## Process & Environment Hygiene

Never run commands that dump full process command lines or shell environments, because they can leak secrets into transcripts:

- **Forbidden:** `ps aux`, `ps -ef`, `ps e`, `ps -o command/cmd/args/env`, `pgrep -fl`, `pgrep -a`, bare `env`, bare `printenv`, bare `export` / `export -p`, bare `set`, `declare -p` / `-x`, `compgen -e` / `-v`, `top`, `htop`, `/proc/<pid>/environ`, `/proc/<pid>/cmdline`, and inline `ruby -e 'p ENV'`, `python3 -c 'print(os.environ)'`, `node -e 'console.log(process.env)'`.
- **Safe alternatives:**
  - `bin/worktree status` / `bin/worktree list`
  - `ps -o pid,etime -p <pid>`
  - `pgrep postgres`
  - `printenv PORT`
  - `env FOO=1 <command>`
  - `ruby -e 'puts ENV["PORT"]'`
  - `lsof -i :54401`

## Command Quick Reference

| Command | Purpose |
| --- | --- |
| `bin/worktree doctor` | Check Git, Postgres binaries, CoW strategy, Redis, and OS limits |
| `bin/worktree golden` | Build or refresh the stopped golden PostgreSQL cluster |
| `bin/worktree new <branch> [base]` | Create a sibling worktree and provision it |
| `bin/worktree up` | Allocate slot, clone golden cluster, start services, migrate |
| `bin/worktree exec [--lock] -- <cmd>` | Execute a command with `.worktree/env` (optionally locked) |
| `bin/worktree migrate` | Migrate the worktree's dev and test databases |
| `bin/worktree dump` | Dump schema cleanly from a scratch database |
| `bin/worktree status` | Show slot, ports, service state, and PIDs |
| `bin/worktree list` | List all worktrees and their isolation status |
| `bin/worktree prune` | Clean up orphaned processes and stale locks |
| `bin/worktree down [--remove]` | Stop services, remove `.worktree/`, and optionally remove worktree |
