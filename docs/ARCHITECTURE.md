# Yardwork Architecture Specification

Yardwork isolates parallel Git worktrees for Rails applications and AI coding agents. Each worktree
receives a deterministic port slot, a Copy-on-Write (CoW) cloned PostgreSQL cluster with its own
checkpointer, an optional isolated Redis instance, automatic Rails boot wiring, and safety guards
against accidental drops or stalls on the shared local PostgreSQL server.

## 1. Design Principles

1. **Zero mandatory runtime dependencies:** Core library and standalone CLI (`exe/yardwork`) use
   only the Ruby standard library (`>= 3.2`). Rails integration (`Railtie`, `InstallGenerator`)
   activates only when Rails is loaded.
2. **Instant, near-zero-disk CoW isolation:** Worktree clusters are cloned from a stopped,
   frozen, and analyzed golden cluster:
   - macOS APFS: `clonefile(2)` via Ruby `Fiddle` (single syscall), falling back to `/bin/cp -c -R`.
   - Linux Btrfs/XFS: `cp --reflink=auto -a`, safely falling back to a normal copy on ext4/tmpfs.
3. **Deterministic port slots:** Slot `N` maps to predictable offsets so any port in a log or URL
   identifies the owning worktree:
   - Main checkout: Slot `0` (optional private test-only PG cluster; dev stays on shared server).
   - Linked worktrees: lowest free Slot `1..N`.
   - Defaults: Rails `4000+N`, PostgreSQL `54400+N`, Redis `6400+N`, plus any user-defined
     `ports.custom` base ports.
4. **Atomic locking & path canonicalization:** Slot allocation holds an atomic `Dir.mkdir` lock at
   `<git-common-dir>/yardwork-ports.lock`. All paths are canonicalized with `File.realpath` so
   macOS `/tmp -> /private/tmp` symlinks never break CWD matching or `git worktree list` lookups.
5. **Safe, zero-leak teardown:** Processes are matched strictly by CWD (never argv patterns or
   `pkill -f`), excluding self, ancestors, pipeline peers (`bin/worktree down | tail`), and live
   AI coding agents. Yardwork never prints process command lines or full shell environments.
6. **Explicit escape hatches:** Every guard can be overridden deliberately by environment variable
   (`ALLOW_SHARED_DB_DROP=1`, `WORKTREE_SHARED_DB=1`, or explicit `DATABASE_URL`).

## 2. Gem & Repository Layout

```text
yardwork/
├── exe/yardwork                        # Standalone CLI executable (no Rails boot required)
├── lib/
│   ├── yardwork.rb                     # Autoload entry point + conditional Railtie require
│   ├── yardwork/
│   │   ├── version.rb
│   │   ├── errors.rb                   # Typed errors mapped to deterministic exit codes
│   │   ├── config.rb                   # Loads config/worktree.yml + .worktree/local.yml + defaults
│   │   ├── git_repo.rb                 # Main/linked detection, git-common-dir, worktree list
│   │   ├── toolchain.rb                # Auto-detect PG 16/17/18, Redis, mise/rbenv/asdf PATH
│   │   ├── copy_on_write.rb            # APFS clonefile(2) / cp -cR / Linux cp --reflink=auto
│   │   ├── system_limits.rb            # macOS kern.sysv.shmmni & open-FD diagnostics
│   │   ├── slot_allocator.rb           # Atomic mkdir lock + listening/claimed port check
│   │   ├── env_file.rb                 # Read/write/refresh .worktree/env (never DATABASE_URL)
│   │   ├── process_manager.rb          # CWD-scoped safe teardown & orphan detection
│   │   ├── lock_runner.rb              # Built-in Ruby File#flock wrapper (`exec --lock`)
│   │   ├── golden_cluster.rb           # Build (shared dump or --from-schema) & golden-migrate
│   │   ├── schema_dumper.rb            # Clean scratch-DB structure.sql / schema.rb dump
│   │   ├── doctor.rb                   # Preflight diagnostics
│   │   ├── skill_installer.rb          # Install SKILL.md + hooks into repos
│   │   ├── adapters/
│   │   │   ├── base.rb                 # Adapter interface (start/stop/ready?/status/env)
│   │   │   ├── postgres.rb             # First-class CoW PostgreSQL cluster adapter
│   │   │   └── redis.rb                # First-class isolated Redis adapter
│   │   ├── rails/
│   │   │   ├── boot.rb                 # Early require target for config/boot.rb
│   │   │   ├── worktree_env.rb         # Pure-stdlib .worktree/env loader + isolation guard
│   │   │   ├── railtie.rb              # Wires SharedDatabaseGuard & StructureSqlCleaner
│   │   │   ├── shared_database_guard.rb
│   │   │   └── structure_sql_cleaner.rb
│   │   └── cli/
│   │       ├── app.rb                  # Subcommand router & error->exit-code mapper
│   │       └── commands/               # One focused class per subcommand
├── lib/generators/yardwork/install/    # `rails g yardwork:install`
├── skills/yardwork/                    # Installable AI agent skill, preflight & safety hook
├── templates/                          # Copy-paste Rails/CI integration recipes
├── test/                               # Unit, real PG/Redis integration, Rails & dummy apps
├── docs/                               # Architecture, plan, roadmap, wiki, guide, media
└── .github/                            # CI (macOS + Ubuntu), CodeQL, Scorecard, Pages, release
```

## 3. CLI Command Matrix

| Command | Summary |
| --- | --- |
| `doctor [--json]` | Checks Git, Postgres binaries, CoW strategy, Redis, `lsof`/`ss`, SysV SHM & FDs, golden cluster. |
| `init [--force]` | Writes `config/worktree.yml` and adds `.worktree/` to `.gitignore` for non-Rails repos. |
| `golden [--from-schema]` | Builds/refreshes the stopped golden cluster (read-only `pg_dump` or fresh schema). |
| `golden-migrate [--base REF] [--allow-diverged]` | Migrates a clone of golden with scratch Redis, re-freezes, swaps atomically. |
| `new <branch> [base]` | Adds sibling worktree (`--no-track` for new branches) and runs `up`. |
| `up` | Allocates/reuses slot, writes `.worktree/env`, clones golden, starts PG & Redis, copies configured files, runs `after_up` hooks, migrates DBs. |
| `migrate` | Runs migrations on worktree dev & test DBs (optionally keeping committed schema untouched). |
| `dump` | Dumps schema from a scratch DB (committed schema + branch migrations), cleans if enabled. |
| `status [--json]` | Shows slot, ports, DB/Redis URLs, PIDs, custom ports, and CoW strategy. |
| `list [--json]` | Lists every worktree's branch, slot, services, golden timestamp, FD/SHM & orphan count. |
| `exec [--lock] -- <cmd...>` | Runs command with `.worktree/env` (optional `File#flock` serialization). |
| `env [--format sh\|fish\|json]` | Prints shell-eval-safe exports for the current worktree. |
| `prune` | Stops orphaned PG/Redis processes, clears stale locks (dead PID or >2m), lists scratch DBs on 5432. |
| `down [--remove [--force]]` | Runs `before_down`, drops private DBs, stops PG & Redis, removes `.worktree/`, and on `--remove` stops non-agent CWD processes and removes git worktree. |
| `install-skill [--agent ...] [--with-hooks] [--force]` | Installs bundled AI agent skill & optional safety hooks. |

## 4. Exit Codes

| Code | Error Class | Meaning |
| --- | --- | --- |
| `0` | — | Success |
| `1` | `Yardwork::Error` | General runtime failure |
| `2` | `Yardwork::PrerequisiteError` | Missing prerequisite (no golden cluster, missing PG/`lsof`) |
| `3` | `Yardwork::GuardError` | Safety guard refusal (dirty worktree, live agent, main removal, uninitialized worktree) |
| `4` | `Yardwork::ResourceError` | Resource exhaustion or lock timeout (macOS `kern.sysv.shmmni`, port lock) |
| `64` | `Yardwork::UsageError` / `Yardwork::ConfigError` | Invalid CLI usage or bad YAML configuration |

## 5. Configuration Schema (`config/worktree.yml`)

User-local overrides live in gitignored `.worktree/local.yml` and are deep-merged on top of
`config/worktree.yml`.

```yaml
app_name: my_app
base_branch: main
schema_format: schema_rb          # schema_rb | structure_sql (auto-detected)
preserve_schema_on_migrate: false # default true for structure_sql

ports:
  rails: 4000
  postgres: 54400
  redis: 6400
  custom: {}                      # e.g. vite: 3100, fake_llm: 4700

postgres:
  bin_dir: auto
  shared_port: 5432
  golden_dir: auto                # defaults to ~/.local/share/<app_name>/golden-pg
  dev_database: my_app_development
  test_database: my_app_test
  permanent_shared_databases:
    - my_app_development
    - my_app_test
  main_checkout_test_cluster: true
  config:
    max_connections: 60
    shared_buffers: 128MB
    max_wal_size: 4GB
    max_locks_per_transaction: 256

redis:
  enabled: auto

guards:
  require_isolation_in_worktrees: true
  block_shared_db_drop: true
  allow_main_test_purge: true
  clean_structure_sql: false

env:
  defaults: {}
  overrides:
    PGGSSENCMODE: "disable"
  switches: {}

copy_files: []

hooks:
  after_up: []
  before_down: []
```

## 6. Adapter Contract (`Yardwork::Adapters::Base`)

Future adapters (MySQL, SQLite/Litestream, Docker Compose services) implement:

- `name` — short symbol/string identifier (e.g. `:postgres`, `:redis`).
- `enabled?` — whether the adapter participates in the current checkout.
- `start!` — ensures the service is running in the worktree's isolated state dir.
- `stop!` — cleanly stops only the worktree's own instance.
- `ready?` — returns boolean indicating readiness to accept connections.
- `status` — returns structured hash (`state`, `port`, `pid`, `url`, etc.).
- `env` — returns hash of environment variables to export into `.worktree/env`.

## 7. Rails Boot Precedence & Guards

1. `config/boot.rb` requires `yardwork/rails/boot` before `Bundler.require`.
2. `Yardwork::Rails::WorktreeEnv` (pure stdlib) loads `.worktree/env`:
   - `.worktree/env` overrides stale inherited shell values.
   - `DATABASE_URL` is **never** written to `.worktree/env`, so explicit `DATABASE_URL=...` wins.
   - `env.defaults` apply only when `ENV[key].nil?`.
   - `env.switches` let explicit opt-in flags (e.g., `REAL_LLM=1`) skip matching override keys.
3. Uninitialized linked worktrees refuse to boot in `development`/`test` unless `.worktree/env`
   exists, `DATABASE_URL` is set, or `WORKTREE_SHARED_DB=1` is passed.
4. `Yardwork::Rails::SharedDatabaseGuard` prepends onto
   `ActiveRecord::Tasks::DatabaseTasks.singleton_class` to block `drop` and `purge` against the
   local shared PostgreSQL server (port `5432`) unless `ALLOW_SHARED_DB_DROP=1` (with an explicit
   opt-in exception for the main checkout purging its own test database).

## 8. Clean-Room & Security Boundaries

- Zero proprietary shop names, domains, internal env vars, or tokens.
- No process command line (`ps aux`, `pgrep -fl`) or full environment (`env`, `printenv`, `export -p`)
  listings anywhere in code, CLI output, or agent skills.
- Bundled `yardwork_safety_hook.py` blocks secret-leaking commands, destructive shared-DB drops on
  port `5432`, and raw `rm -rf`/`mv`/`trash` of active worktree directories.
