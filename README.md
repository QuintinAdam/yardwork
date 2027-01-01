<p align="center">
  <img src="docs/hero-banner.png" alt="Yardwork — Isolated PostgreSQL &amp; Redis for Parallel Git Worktrees" width="100%">
</p>

<h1 align="center">Yardwork</h1>

<p align="center">
  <strong><em>Isolated PostgreSQL &amp; Redis for Parallel Git Worktrees.</em></strong>
</p>

<p align="center">
  <a href="https://rubygems.org/gems/yardwork"><img alt="RubyGems" src="https://img.shields.io/gem/v/yardwork?style=flat-square&color=10b981"></a>
  <a href="https://github.com/QuintinAdam/yardwork/actions/workflows/ci.yml"><img alt="CI" src="https://github.com/QuintinAdam/yardwork/actions/workflows/ci.yml/badge.svg"></a>
  <a href="https://github.com/QuintinAdam/yardwork/actions/workflows/codeql.yml"><img alt="CodeQL" src="https://github.com/QuintinAdam/yardwork/actions/workflows/codeql.yml/badge.svg"></a>
  <a href="https://securityscorecards.dev/viewer/?uri=github.com/QuintinAdam/yardwork"><img alt="OpenSSF Scorecard" src="https://api.securityscorecards.dev/projects/github.com/QuintinAdam/yardwork/badge"></a>
  <a href="https://github.com/QuintinAdam/yardwork/actions/workflows/pages.yml"><img alt="Pages" src="https://github.com/QuintinAdam/yardwork/actions/workflows/pages.yml/badge.svg"></a>
  <img alt="Ruby >= 3.2" src="https://img.shields.io/badge/Ruby-%3E%3D%203.2-10b981?style=flat-square">
  <img alt="Zero Runtime Deps" src="https://img.shields.io/badge/runtime_deps-0-f59e0b?style=flat-square">
  <a href="LICENSE"><img alt="MIT License" src="https://img.shields.io/badge/license-MIT-06b6d4?style=flat-square"></a>
</p>

<p align="center">
  <strong>Docker-level PostgreSQL, Redis, and port isolation for parallel Git worktrees — without
  Docker, without slow container rebuilds, and with zero production footprint.</strong><br>
  Give every branch or AI coding agent its own deterministic port slot, instant Copy-on-Write cloned
  PostgreSQL cluster (APFS <code>clonefile(2)</code> / Linux <code>cp --reflink=auto</code>),
  optional Redis instance, fail-closed safety guards, and installable agent skills.
</p>

<p align="center">
  <a href="https://quintinadam.github.io/yardwork/"><strong>Guide Hub</strong></a> ·
  <a href="docs/wiki/Home.md"><strong>Wiki</strong></a> ·
  <a href="#2-minute-quick-start"><strong>Quick Start</strong></a> ·
  <a href="#cli-command-reference"><strong>Commands</strong></a> ·
  <a href="#parallel-ai-agents"><strong>AI Agents</strong></a> ·
  <a href="#benchmarks"><strong>Benchmarks</strong></a> ·
  <a href="#roadmap--good-first-issues"><strong>Roadmap</strong></a>
</p>

---

## Promo Walkthrough

<p align="center">
  <a href="docs/promo/demo.mp4">
    <img src="docs/promo/preview.gif" alt="Yardwork Walkthrough — CoW Golden Cluster, Parallel Worktrees, Isolated Ports, and Shared-DB Guard" width="760">
  </a>
  <br>
  <sub><b>Yardwork CLI &amp; Parallel Worktree Demo</b> · <a href="docs/promo/demo.mp4">Watch full <code>demo.mp4</code></a></sub>
</p>

## Screenshot Gallery

<table>
  <tr>
    <td align="center" width="50%">
      <img src="docs/screenshots/rails-install.png" alt="Yardwork Rails Install Generator" width="460"><br>
      <sub><b>Rails Install Generator</b> · <code>bin/rails g yardwork:install</code></sub>
    </td>
    <td align="center" width="50%">
      <img src="docs/screenshots/worktree-list.png" alt="Yardwork Worktree List" width="460"><br>
      <sub><b>Parallel Worktree Fleet</b> · <code>bin/worktree list</code></sub>
    </td>
  </tr>
  <tr>
    <td align="center" width="50%">
      <img src="docs/screenshots/worktree-status.png" alt="Yardwork Worktree Status" width="460"><br>
      <sub><b>Slot &amp; Service Status</b> · <code>bin/worktree status</code></sub>
    </td>
    <td align="center" width="50%">
      <img src="docs/screenshots/shared-db-guard.png" alt="Yardwork Shared Database Guard" width="460"><br>
      <sub><b>Shared-DB Guard</b> · Blocks destructive drops on port <code>5432</code></sub>
    </td>
  </tr>
</table>

---

## Why Yardwork Exists

Git worktrees make running multiple feature branches — or multiple AI coding agents — side by side
effortless. Everything *around* Git breaks immediately:

1. **Port collisions:** Every branch wants Rails on `:3000` (or `:4000`), Vite on `:3036`, or mock
   servers on the same port.
2. **Shared Redis clobbering:** Parallel Sidekiq workers, Action Cable broadcasts, and cache keys
   silently overwrite each other on `127.0.0.1:6379`.
3. **PostgreSQL `:5432` checkpointer deadlocks:** Running `CREATE DATABASE`, `DROP DATABASE`, or
   heavy migrations concurrently against a single local PostgreSQL server serializes behind its
   shared checkpointer and catalog locks — stalling or crashing unrelated branches.
4. **Accidental shared-DB drops &amp; noisy teardown:** One unguarded `rails db:drop` in a linked
   worktree wipes your main checkout, while raw `rm -rf` or `pkill -f` kills live sessions in
   other worktrees.

Yardwork fixes all four with a single pure-stdlib Ruby tool:

- **Instant CoW clusters:** Clones a stopped, frozen golden PostgreSQL cluster via macOS APFS
  `clonefile(2)` (falling back to `/bin/cp -c -R`) or Linux `cp --reflink=auto -a` (safe copy
  fallback on ext4/tmpfs).
- **Deterministic port slots:** Slot `N` maps predictably to Rails `4000+N`, PostgreSQL `54400+N`,
  Redis `6400+N`, and any `ports.custom` base port (`base+N`).
- **Fail-closed safety guards:** Blocks uninitialized linked-worktree boots, port `5432`
  `drop`/`purge` calls, secret-leaking commands, and unsafe teardowns.
- **Zero-leak CWD-scoped cleanup:** Processes are matched strictly by CWD (never argv patterns or
  `pkill -f`), protecting self, ancestors, pipeline peers, and live AI coding agents.

### Before vs. After Yardwork

| Pain Point | Shared Local PostgreSQL (`:5432`) | With Yardwork |
| --- | --- | --- |
| Port collisions | Every branch fights over `:4000` / `:6379` | Deterministic slots: `4000+N`, `54400+N`, `6400+N` |
| Parallel migrations & tests | Deadlocks behind one `:5432` checkpointer | Dedicated CoW-cloned cluster & checkpointer per worktree |
| Spinning up a new branch DB | Full `pg_dump`/restore or slow Docker compose | ~1.5s golden cluster; ~seconds per parallel worktree clone |
| Accidental `rails db:drop` | Wipes main checkout's shared dev DB | Blocked by `SharedDatabaseGuard` (`ALLOW_SHARED_DB_DROP=1` escape hatch) |
| Worktree cleanup | Orphaned servers or `pkill -f` hitting peers | CWD-scoped `down --remove` (refuses dirty trees & active agents) |

### Safe for Any Existing Rails 7 / 8 App

- **Zero production footprint:** Add to `group :development, :test` — never loaded in production.
- **Zero mandatory runtime gem dependencies:** Pure Ruby stdlib (`>= 3.2`) works even outside Rails.
- **Main checkout stays untouched:** Slot `0` keeps your existing shared dev DB intact; only tests get an optional private cluster.
- **Explicit escape hatches everywhere:** Override with `DATABASE_URL=...`, `WORKTREE_SHARED_DB=1`, or `ALLOW_SHARED_DB_DROP=1`.

---

## 2-Minute Quick Start

### Rails Applications

```bash
# 1. Add Yardwork to development & test and run the generator
bundle add yardwork --group development,test
bin/rails g yardwork:install

# 2. Wire config/database.yml (explicit DATABASE_URL wins; falls back on main checkout)
#    development:
#      url: <%= ENV["DATABASE_URL"] || ENV.fetch("DEV_DATABASE_URL", "postgres://127.0.0.1:5432/my_app_development") %>
#    test:
#      url: <%= ENV["DATABASE_URL"] || ENV.fetch("TEST_DATABASE_URL", "postgres://127.0.0.1:5432/my_app_test") %>

# 3. Build the stopped golden cluster once from your main checkout
#    (read-only pg_dump from local shared DB, or pass --from-schema)
bin/worktree golden

# 4. Create a sibling worktree, allocate a slot, clone PG, start Redis & migrate
bin/worktree new feat/billing

# 5. Run commands inside the isolated worktree environment
cd ../my_app-feat-billing
bin/worktree exec -- bundle exec rails test test/models/invoice_test.rb
```

Run `bin/worktree doctor` after wiring `config/database.yml` to verify both
`config/boot.rb` and `config/database.yml`. Full walkthrough:
**[Getting Started (Rails)](docs/wiki/Getting-Started-Rails.md)**.

### Drop-In Prompt for AI Coding Agents

Want Claude Code, Antigravity, Codex, or Cursor to set this up in an existing Rails repo for you?
Paste this prompt:

```text
Add Yardwork (https://github.com/QuintinAdam/yardwork) to this Rails app in
development/test: run `bundle add yardwork --group development,test`,
`bin/rails g yardwork:install --with-skill --with-hooks --agent all`, wire
DEV_DATABASE_URL / TEST_DATABASE_URL in config/database.yml, then verify with
`bin/worktree doctor` and `bin/worktree golden --from-schema`.
```

### Standalone CLI (Non-Rails Repos)

```bash
gem install yardwork
yardwork init
yardwork doctor
yardwork golden --from-schema
yardwork new feat/worker

# Export isolated variables into your current shell
eval "$(yardwork env --format sh)"   # bash / zsh
yardwork env --format fish | source  # fish
yardwork env --format json           # scripts / editors
```

---

## CLI Command Reference

| Command | Summary |
| --- | --- |
| `doctor [--json]` | Checks Git, Postgres binaries, CoW strategy, Redis, `lsof`/`ss`, SysV SHM & FDs, and golden cluster. |
| `init [--force]` | Writes `config/worktree.yml` and adds `.worktree/` to `.gitignore` for non-Rails repos. |
| `golden [--from-schema]` | Builds or refreshes the stopped golden cluster (read-only `pg_dump` or fresh schema). |
| `golden-migrate [--base REF] [--allow-diverged]` | Migrates a clone of golden with scratch Redis, re-freezes, and swaps atomically. |
| `new <branch> [base]` | Adds a sibling worktree (`--no-track` for new branches) and runs `up`. |
| `up` | Allocates/reuses slot, writes `.worktree/env`, clones golden, starts PG & Redis, copies configured files, runs `after_up` hooks, and migrates DBs. |
| `migrate` | Runs migrations on worktree dev & test DBs (optionally keeping committed schema untouched). |
| `dump` | Dumps schema from a clean scratch DB (committed base schema + branch migrations), cleaning `structure.sql` if enabled. |
| `status [--json]` | Shows slot, ports, DB/Redis URLs, PIDs, custom ports, and active CoW strategy. |
| `list [--json]` | Lists every worktree's branch, slot, services, golden timestamp, FD/SHM & orphan count. |
| `exec [--lock] -- <cmd...>` | Runs a command with `.worktree/env` loaded (optional per-worktree `File#flock` serialization). |
| `env [--format sh\|fish\|json]` | Prints shell-eval-safe exports for the current worktree. |
| `prune` | Stops orphaned PG/Redis processes, clears stale locks (dead PID or `>2m`), and lists scratch DBs on `5432`. |
| `down [--remove [--force]]` | Runs `before_down`, drops private DBs, stops PG & Redis, removes `.worktree/`, and on `--remove` stops non-agent CWD processes and removes the Git worktree. |
| `install-skill [--agent ...] [--with-hooks] [--force]` | Installs the bundled AI agent skill & optional safety hooks (`claude`, `codex`, `antigravity`, `cursor`, `all`). |

### Exit Codes

| Code | Error Class | Meaning |
| --- | --- | --- |
| `0` | — | Success |
| `1` | `Yardwork::Error` | General runtime failure |
| `2` | `Yardwork::PrerequisiteError` | Missing prerequisite (no golden cluster, missing PG or `lsof`/`ss`) |
| `3` | `Yardwork::GuardError` | Safety guard refusal (dirty worktree, live agent, main removal, uninitialized worktree, shared-DB drop) |
| `4` | `Yardwork::ResourceError` | Resource exhaustion or lock timeout (macOS `kern.sysv.shmmni`, port lock contention) |
| `64` | `Yardwork::UsageError` / `Yardwork::ConfigError` | Invalid CLI usage or malformed YAML configuration |

---

## Parallel AI Agents

Install Yardwork's bundled agent skill (`SKILL.md`), preflight script (`ensure-worktree-ready.sh`),
and `PreToolUse` safety hook (`yardwork_safety_hook.py`) across your favorite coding agents:

```bash
yardwork install-skill --agent all --with-hooks
```

- **Supported agents:** Claude Code (`.claude/skills/yardwork/` + `.claude/settings.json`),
  Antigravity (`.agents/skills/yardwork/` + `.agents/hooks.json`), Codex
  (`.agents/skills/yardwork/` + `.agents/YARDWORK.md`), and Cursor (`.cursor/rules/yardwork.mdc`).
- **Serialize concurrent subagents in the same worktree:** Use `exec --lock` (built-in Ruby
  `File#flock`) so parallel subagents never race on migrations or tests inside one checkout — while
  separate worktrees stay 100% parallel:
  ```bash
  bin/worktree exec --lock -- bundle exec rails test test/models/order_test.rb
  ```
- **Automated safety hook (`yardwork_safety_hook.py`):**
  1. Blocks secret-leaking commands (`ps aux`, `ps -ef`, `pgrep -fl`, bare `env`/`printenv`/`export -p`,
     `/proc/<pid>/environ`, inline `ENV` dumps) while keeping single-key lookups allowed.
  2. Blocks destructive `dropdb` / `psql -c "DROP DATABASE ..."` targeting local port `5432`
     (unless `ALLOW_SHARED_DB_DROP=1` is passed explicitly).
  3. Blocks raw `rm`, `mv`, or `trash` on active worktree roots and `.worktree/pg`, directing
     agents to `bin/worktree down --remove`.

Full guide: **[Parallel AI Agents Guide](docs/wiki/Parallel-AI-Agents-Guide.md)**.

---

## Architecture

### Copy-on-Write Isolation Pipeline

<p align="center">
  <img src="docs/diagrams/architecture.svg" alt="Yardwork Copy-on-Write Isolation Architecture" width="100%">
</p>

### Deterministic Port Slot Map

<p align="center">
  <img src="docs/diagrams/slot-allocation.svg" alt="Yardwork Deterministic Port Slot Map" width="100%">
</p>

Read the full technical spec in **[`docs/ARCHITECTURE.md`](docs/ARCHITECTURE.md)** and
**[How CoW Isolation Works](docs/wiki/How-CoW-Isolation-Works.md)**.

---

## Benchmarks

Measured on a fresh-install Rails 8.1.2 dogfood app (Apple Silicon macOS, Ruby 4.0.1, PostgreSQL 18.7, APFS `cp -c -R` CoW cloning; `fiddle` `clonefile(2)` is faster still on Ruby 3.2–3.4):

| Scenario | Platform / Filesystem | Measured Time | Disk Delta | Notes |
| --- | --- | ---: | ---: | --- |
| `bin/worktree golden --from-schema` | macOS APFS · PG 18.7 | **1.45s** | 71 MB | Frozen & analyzed base cluster |
| Two concurrent `bin/worktree new` | macOS APFS · PG 18.7 | **5.47s** total | ~CoW blocks | Atomic slot lock; zero port collisions |
| Two parallel `bundle exec rails test` (8 workers each) | macOS APFS · PG 18.7 | **2.16s** wall | — | `0.82s` / `0.93s` per suite; verified distinct `inet_server_port()` |
| `SharedDatabaseGuard` on port `5432` | Rails 8.1.2 | **Instant** | 0 B | Refused `db:drop` (`Yardwork::GuardError`, exit `1` under Rake / exit `3` in CLI) |
| Clean `down --remove` (2 worktrees) | macOS APFS · PG 18.7 | **10.14s** total | −all state | ~5.07s each; zero orphaned processes or ports |

---

## Starter Templates

Copy-paste recipes for common Rails and CI topologies live under [`templates/`](templates/):

| Template | Stack | Highlights |
| --- | --- | --- |
| [`rails8-solid-stack`](templates/rails8-solid-stack/) | Rails 8 + Solid Queue / Cache / Cable | Redis disabled; all Solid DBs routed through isolated PostgreSQL cluster |
| [`rails-sidekiq-redis`](templates/rails-sidekiq-redis/) | Rails 7/8 + Sidekiq + Redis (`structure.sql`) | Dedicated Redis per slot + `preserve_schema_on_migrate` & `clean_structure_sql` |
| [`rails-multi-tenant`](templates/rails-multi-tenant/) | Schema-per-tenant SaaS | Tuned `max_locks_per_transaction: 1024`, `max_connections: 80`, `exec --lock` tips |
| [`rails-ai-sandbox`](templates/rails-ai-sandbox/) | AI-enabled Rails + Mock LLM server | `ports.custom.fake_llm`, `env.overrides`, and `REAL_LLM=1` switch escape hatch |
| [`ci-github-actions`](templates/ci-github-actions/) | GitHub Actions reusable workflow | Runs `doctor`, `golden --from-schema`, and parallel worktree smoke checks |

---

## Documentation

- **[Guide Hub &amp; Interactive Slot Calculator](https://quintinadam.github.io/yardwork/)** (`docs/guide/index.html`)
- **[Wiki](docs/wiki/Home.md):**
  - [Getting Started (Rails)](docs/wiki/Getting-Started-Rails.md)
  - [How CoW Isolation Works](docs/wiki/How-CoW-Isolation-Works.md)
  - [Parallel AI Agents Guide](docs/wiki/Parallel-AI-Agents-Guide.md)
  - [Configuration and Custom Services](docs/wiki/Configuration-and-Custom-Services.md)
  - [Troubleshooting and FAQ](docs/wiki/Troubleshooting-and-FAQ.md)
- **[Architecture Spec](docs/ARCHITECTURE.md)** · **[Roadmap](docs/ROADMAP.md)** · **[Changelog](CHANGELOG.md)**

---

## Roadmap &amp; Good First Issues

Upcoming milestones include `yardwork doctor --fix`, shell completions (Bash/Zsh/Fish),
community adapters implementing `Yardwork::Adapters::Base` (MySQL/MariaDB, SQLite/Litestream,
Docker Compose), Kamal/Thruster templates, WSL2 documentation, and editor status bar plugins.

Browse scoped starter tasks in **[`docs/ROADMAP.md`](docs/ROADMAP.md#good-first-issues)**.

## Contributing, Security &amp; License

- **[CONTRIBUTING.md](CONTRIBUTING.md)** — dev setup, stdlib-only core rules, adapter contract, and PR checklist.
- **[CODE_OF_CONDUCT.md](CODE_OF_CONDUCT.md)** — Contributor Covenant v2.1.
- **[SECURITY.md](SECURITY.md)** — security model and private vulnerability reporting.
- **[LICENSE](LICENSE)** — MIT License, Copyright (c) 2027 Quintin Adam.
