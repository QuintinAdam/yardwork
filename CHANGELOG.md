# Changelog

All notable changes to **Yardwork** are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and this project
adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [0.1.2] - 2027-01-02

### Fixed

- **Scratch-DB isolation & `DATABASE_URL` precedence:** `SchemaDumper` now points `DATABASE_URL`,
  `DEV_DATABASE_URL`, and `TEST_DATABASE_URL` at the scratch DB (with ≤63-byte unique names),
  `WorktreeEnv` skips `DEV_DATABASE_URL`/`TEST_DATABASE_URL` when explicit `DATABASE_URL` is set,
  and `GoldenCluster#rails_db_env` / `CLI::Commands::Base#run_rails_migrate!` clear caller
  `DATABASE_URL` so `up`, `new`, `migrate`, and `golden-migrate` always target the isolated cluster.
- **Process isolation in `prune` & `down`:** `ProcessManager` now restricts orphan detection to
  deleted `.worktree/(pg|redis)` paths (never killing standalone sibling repos with `.git`
  directories), and plain `yardwork down` leaves peer editors, shells, and agents running (CWD
  termination runs only on `--remove` after `live_agents_in` passes).
- **Locking & port ownership:** `SlotAllocator` removed trap-unsafe signal handlers, added dead-PID
  stale-lock recovery with atomic rename and owner-checked release, and verifies live Postgres/Redis
  ownership when `lsof`/`ss` are unavailable.
- **Golden cluster, adapters, CoW & env handling:** Added golden operation locking and
  `Interrupt`/clone cleanup, preserved `initdb` defaults while locking loopback/port, added log
  tailing on startup failure, switched Linux CoW to `cp --reflink=always` with overlap protection,
  expanded `$VAR` in `.worktree/env` (mode `0600`), fixed standalone `init` missing `require "yaml"`,
  and fixed `ensure-worktree-ready.sh` to read `WORKTREE_PG_PORT`.
- **Generator, `doctor`, `toolchain` & CLI:** `InstallGenerator` defaults `bin_dir: auto`, prints
  fallback `database.yml` URLs, and supports `--with-hooks`; `doctor` checks all 9 PostgreSQL
  binaries and golden `PG_VERSION` drift; `toolchain` prefers complete `PATH` PG installs; and CLI
  commands handle `--help` cleanly.

### Security

- **`SharedDatabaseGuard` hardening:** Added `URI.parse` fallback for unresolved `:url` hashes,
  libpq `hostaddr` precedence, `PGPORT` support, and `127.0.0.0/8` / `0.0.0.0` coverage.
- **`yardwork_safety_hook.py` bypass fixes:** Closed IPv6 `[::1]`, `--dbname=`, libpq conninfo,
  `PGHOSTADDR`, `psql` pipe/heredoc/`-f`/comment, `env -S`, `sudo`/`nice` flag, `ps -eo`/`-a -x`,
  `perl`/`awk`, `.worktree/env|redis`, `mv` destination, `find -delete`, and `shutil.rmtree`
  bypasses while fixing quoted-backtick, `awk` filename, and `find -prune` false positives.

### Changed

- **Docs, CI & tests:** Reordered `README.md` Quick Start (`config/database.yml` before
  `bin/worktree new`), fixed relative `.md` links in `docs/wiki/` (stripped on GitHub Wiki sync),
  synced `actions/checkout@v7` in CI templates, and expanded unit, Rails, and safety-hook test
  coverage to 103 runs (1,249 assertions).

## [0.1.1] - 2027-01-02

### Fixed

- **`GoldenCluster` `schema.rb` loading:** Pass explicit `RAILS_ENV` and `DATABASE_URL` when running
  `rails db:schema:load`, ensuring `test_database` is populated instead of loading into
  `dev_database` twice.
- **Shared-dump resilience:** `yardwork golden` now dumps `dev_database` from port `5432` (raising
  an actionable `PrerequisiteError` pointing to `yardwork golden --from-schema` on failure) and
  populates `test_database` from schema instead of requiring `*_test` on the shared server.
- **Schema preservation on `up`:** Moved `with_preserved_schema` into `CLI::Commands::Base` so both
  `yardwork up` and `yardwork migrate` leave committed `db/structure.sql` / `db/schema.rb` clean
  when `preserve_schema_on_migrate: true`.

### Added

- **Rails wiring checks in `yardwork doctor`:** Reports `rails_boot` (`config/boot.rb`) and
  `database_yml` (`DEV_DATABASE_URL` / `TEST_DATABASE_URL`) status with exact remediation hints.
- **Unit tests:** Added `test/unit/golden_cluster_test.rb`, `test/unit/doctor_test.rb`, and CLI
  table formatting coverage in `test/unit/cli_test.rb`.

### Changed

- **Readable `list` & `status` terminal output:** Aligned `SLOT / BRANCH / RAILS / POSTGRES /
  REDIS / PATH` table with `~`-shortened paths, SysV SHM & CoW summary, full DB/Redis URLs, custom
  ports, and `.worktree/env` display.
- **Documentation & discovery:** Added Before vs. After comparison table, Rails 7/8 safety
  checklist, and drop-in AI coding agent install prompt to `README.md`, plus updated the GitHub
  repository description.

## [0.1.0] - 2027-01-01

Initial public release of Yardwork — a zero-runtime-dependency parallel Git worktree manager with
Copy-on-Write PostgreSQL clusters, isolated Redis instances, Rails boot guards, and AI coding
agent integration.

### Added

- **Core Library & Standalone CLI (`exe/yardwork`)** — pure Ruby standard library (`>= 3.2`) with
  zero mandatory runtime gem dependencies and deterministic exit codes (`0`, `1`, `2`, `3`, `4`,
  `64`).
- **CLI Commands:** `doctor`, `init`, `golden`, `golden-migrate`, `new`, `up`, `migrate`, `dump`,
  `status`, `list`, `exec`, `env`, `prune`, `down`, and `install-skill`.
- **Copy-on-Write PostgreSQL Isolation (`Yardwork::CopyOnWrite`, `Yardwork::Adapters::Postgres`)**
  — macOS APFS `clonefile(2)` via Ruby `Fiddle` (with `/bin/cp -c -R` fallback) and Linux Btrfs/XFS
  `cp --reflink=auto -a` (with safe copy fallback on ext4/tmpfs).
- **Golden Cluster Lifecycle (`Yardwork::GoldenCluster`, `Yardwork::SchemaDumper`)** — build from
  a read-only `pg_dump` or `--from-schema`, migrate atomically with scratch Redis via
  `golden-migrate`, and dump clean schema files from scratch databases via `dump`.
- **Isolated Redis Adapter (`Yardwork::Adapters::Redis`)** — optional per-worktree Redis instance
  with auto-detection from `Gemfile` (`redis` / `sidekiq`) and deterministic port `6400 + N`.
- **Deterministic Port Slot Allocator (`Yardwork::SlotAllocator`)** — atomic `Dir.mkdir` locking at
  `<git-common-dir>/yardwork-ports.lock`, listening/claimed port checks, Slot `0` for main checkout,
  Slot `1..N` for linked worktrees, and `ports.custom` base-port offsets.
- **Rails Integration & Safety Guards (`Yardwork::Rails`)** — `yardwork/rails/boot` early boot
  loader, pure-stdlib `WorktreeEnv` (never writes `DATABASE_URL` into `.worktree/env`),
  `SharedDatabaseGuard` blocking `drop`/`purge` on local port `5432`, `StructureSqlCleaner`,
  `Railtie`, and `rails g yardwork:install`.
- **CWD-Scoped Safe Teardown (`Yardwork::ProcessManager`)** — strictly CWD-matched process stop and
  orphan cleanup that protects self, ancestors, pipeline peers, and live AI coding agents without
  reading argv or environment dumps.
- **Per-Worktree Command Locking (`Yardwork::LockRunner`)** — built-in Ruby `File#flock` wrapper
  via `yardwork exec --lock -- <cmd...>`.
- **Diagnostics & System Limits (`Yardwork::Doctor`, `Yardwork::Toolchain`, `Yardwork::SystemLimits`)**
  — auto-detects PostgreSQL `16`/`17`/`18`, Redis, `mise`/`rbenv`/`asdf` paths, CoW support,
  `lsof`/`ss`, and macOS `kern.sysv.shmmni` / open-FD limits.
- **AI Agent Skill Pack & Safety Hook (`skills/yardwork/`, `Yardwork::SkillInstaller`)** —
  installable `SKILL.md`, `ensure-worktree-ready.sh`, and `yardwork_safety_hook.py` supporting
  Claude Code, Antigravity, Codex, and Cursor.
- **Starter Templates (`templates/`)** — `rails8-solid-stack`, `rails-sidekiq-redis`,
  `rails-multi-tenant`, `rails-ai-sandbox`, and `ci-github-actions`.
- **Documentation & Automation** — flagship `README.md`, `docs/wiki/`, static Guide Hub at
  `docs/guide/index.html`, architecture SVGs, CI (macOS + Ubuntu), CodeQL, OpenSSF Scorecard,
  lychee link checks, Wiki sync, Pages deploy, and release workflows.
