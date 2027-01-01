# Contributing to Yardwork

Thank you for your interest in contributing to **Yardwork**. Every pull request helps keep parallel
Git worktree isolation fast, safe, and dependency-free for Rails developers and AI coding agents.

## Non-Negotiable Principles

Before proposing a change, please make sure it respects Yardwork's core guarantees:

1. **Zero mandatory runtime dependencies:** `lib/yardwork/**` and `exe/yardwork` use only the
   Ruby standard library (`>= 3.2`). Rails integration (`Railtie`, `InstallGenerator`) activates only
   when Rails is loaded.
2. **100% clean-room & zero secret leaks:** Never commit proprietary names, internal domains,
   tokens, or personal host paths. Never run or embed commands that expose process command lines or
   full environments (`ps aux`, `ps -ef`, `pgrep -fl`, bare `env`, `printenv`, `export -p`,
   `/proc/*/environ`).
3. **Path canonicalization:** Always canonicalize filesystem paths with `File.realpath` so macOS
   `/tmp -> /private/tmp` symlinks behave identically to Linux.
4. **Never touch shared PostgreSQL port `5432` in tests:** Automated tests must allocate ephemeral
   ports, stop temporary PostgreSQL/Redis processes, and remove temporary directories inside `ensure`
   blocks.
5. **Explicit escape hatches:** Safety guards should fail closed with deterministic exit codes
   (`0`, `1`, `2`, `3`, `4`, `64`) while preserving documented environment overrides
   (`ALLOW_SHARED_DB_DROP=1`, `WORKTREE_SHARED_DB=1`, or explicit `DATABASE_URL`).

## Local Development Setup

### Prerequisites

- Ruby `>= 3.2` and Bundler
- Git with `git worktree` support
- PostgreSQL `16`, `17`, or `18` binaries (`initdb`, `pg_ctl`, `pg_dump`, `pg_isready`, `psql`)
- Redis (`redis-server`, `redis-cli`) for full integration tests
- Python `3.9+` for running the `yardwork_safety_hook.py` unit tests

### Install & Verify

```bash
git clone https://github.com/QuintinAdam/yardwork.git
cd yardwork
bundle install

# Check your local environment
bundle exec exe/yardwork doctor

# Run unit, Rails, and real PostgreSQL/Redis integration tests
bundle exec rake test:unit
bundle exec rake test:rails
bundle exec rake test:integration

# Full suite + RuboCop
bundle exec rake
```

To run only a single test file:

```bash
bundle exec ruby -Ilib:test test/unit/slot_allocator_test.rb
```

## Contributing a Service Adapter

New adapters (such as MySQL/MariaDB, SQLite/Litestream, or Docker Compose services) implement the
[`Yardwork::Adapters::Base`](docs/ARCHITECTURE.md#6-adapter-contract-yardworkadaptersbase) contract:

- `name` — short symbol/string identifier (e.g. `:mysql`).
- `enabled?` — whether the adapter participates in the current checkout.
- `start!` — starts the isolated service inside the worktree's state directory.
- `stop!` — cleanly stops only the worktree's own instance.
- `ready?` — returns `true` when the service accepts connections.
- `status` — returns a structured hash (`state`, `port`, `pid`, `url`, etc.).
- `env` — returns environment variables to export into `.worktree/env`.

See [`docs/ROADMAP.md`](docs/ROADMAP.md#good-first-issues) for scoped starter issues and open an
[Adapter Request](.github/ISSUE_TEMPLATE/adapter_request.yml) issue to coordinate before large PRs.

## Pull Request Checklist

- [ ] Targets Ruby `>= 3.2` with zero new mandatory runtime gem dependencies.
- [ ] Follows repository style (`frozen_string_literal: true`, double quotes, `bundle exec rubocop` clean).
- [ ] Uses `File.realpath` for path comparisons and cleans up temp dirs/processes in `ensure`.
- [ ] Never calls `ps aux`, `pgrep -fl`, bare `env`, `printenv`, `export -p`, or `/proc/*/environ`.
- [ ] Adds or updates unit/integration tests covering the change.
- [ ] Updates `docs/wiki/`, `README.md`, or `CHANGELOG.md` when CLI flags, config keys, or exit codes change.

## Code of Conduct

This project follows the [Contributor Covenant Code of Conduct](CODE_OF_CONDUCT.md).
