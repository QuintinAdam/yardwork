# Changelog

All notable changes to **Yardwork** are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and this project
adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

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
