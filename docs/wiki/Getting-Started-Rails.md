# Getting Started (Rails)

This guide takes a Rails application from a single checkout sharing PostgreSQL port `5432` to
isolated parallel Git worktrees with dedicated PostgreSQL clusters, optional isolated Redis, and
automatic safety guards.

## Prerequisites

- Ruby `>= 3.2` and Bundler
- Git with `git worktree` support
- PostgreSQL `16`, `17`, or `18` CLI binaries (`initdb`, `pg_ctl`, `pg_dump`, `pg_isready`, `psql`)
- Redis (`redis-server`, `redis-cli`) if your app uses Redis or Sidekiq
- `lsof` (macOS/Linux) or `ss` (Linux) for port-listening checks

Verify your environment after installing the gem:

```bash
bundle exec yardwork doctor
```

## 1. Install the Gem & Run the Generator

Add Yardwork to your `development,test` group and run the Rails install generator:

```bash
bundle add yardwork --group development,test
bin/rails generate yardwork:install
```

The generator creates:

- `config/worktree.yml` — repo-shared configuration (committed to Git).
- `bin/worktree` — executable binstub that invokes Yardwork with zero Rails boot overhead.
- Boot hook in `config/boot.rb` — adds `require "yardwork/rails/boot"` before `Bundler.require`.
- `.gitignore` entry for `.worktree/` (local cluster state, logs, env, and machine overrides).

## 2. Wire `config/database.yml`

Point `development` and `test` at `DEV_DATABASE_URL` and `TEST_DATABASE_URL` so Yardwork's
`.worktree/env` routes each worktree to its private PostgreSQL port (`54400 + SLOT`) while leaving
`DATABASE_URL` free as an explicit user override:

```yaml
default: &default
  adapter: postgresql
  encoding: unicode
  pool: <%= ENV.fetch("RAILS_MAX_THREADS", 5) %>

development:
  <<: *default
  url: <%= ENV.fetch("DEV_DATABASE_URL", "postgres://127.0.0.1:5432/my_app_development") %>

test:
  <<: *default
  url: <%= ENV.fetch("TEST_DATABASE_URL", "postgres://127.0.0.1:5432/my_app_test") %>
```

If you use **Rails 8 Solid Stack** (`Solid Queue`, `Solid Cache`, `Solid Cable`), point their
`url` entries to `DEV_DATABASE_URL` / `TEST_DATABASE_URL` as well — see the
[`rails8-solid-stack` template](https://github.com/QuintinAdam/yardwork/tree/main/templates/rails8-solid-stack).

If you use **Redis / Sidekiq**, read `ENV.fetch("REDIS_URL", "redis://127.0.0.1:6379/0")` — see the
[`rails-sidekiq-redis` template](https://github.com/QuintinAdam/yardwork/tree/main/templates/rails-sidekiq-redis).

## 3. Build the Golden Cluster (One-Time Setup)

From your **main checkout**, create the stopped, frozen, and analyzed golden PostgreSQL cluster:

```bash
# Option A: Clone from an existing local dev database via read-only pg_dump
bin/worktree golden

# Option B: Initialize fresh from db/schema.rb or db/structure.sql (no shared DB needed)
bin/worktree golden --from-schema
```

By default the golden cluster lives at `~/.local/share/<app_name>/golden-pg` (honoring
`XDG_DATA_HOME` or `YARDWORK_GOLDEN_HOME`).

## 4. Create Your First Parallel Worktree

```bash
bin/worktree new feat/billing
```

Under the hood, `new` creates a sibling Git worktree (using `--no-track` for new branches) and
runs `bin/worktree up`, which:

1. Allocates the lowest free port slot (`1..N`) under an atomic lock.
2. Writes `.worktree/env` (never writing `DATABASE_URL`).
3. Clones the golden PostgreSQL cluster via Copy-on-Write (`clonefile(2)` or `cp --reflink=auto`).
4. Starts isolated PostgreSQL (`54400+N`) and, if enabled, Redis (`6400+N`).
5. Copies files listed in `copy_files` and executes `hooks.after_up`.
6. Runs pending migrations on the worktree's dev and test databases.

Enter the worktree and inspect it:

```bash
cd ../my_app-feat-billing
bin/worktree status
```

## 5. Run Servers, Tests & Migrations

```bash
# Run targeted tests inside the worktree's isolated env
bin/worktree exec -- bundle exec rails test test/models/invoice_test.rb

# Run the dev server on the worktree's deterministic port (4000+N)
bin/worktree exec -- bin/dev

# Apply branch migrations without clobbering committed schema (when preserve_schema_on_migrate: true)
bin/worktree migrate

# Dump clean schema from a scratch DB (committed base schema + branch migrations)
bin/worktree dump
```

## 6. Clean Teardown

When the branch is merged or no longer needed:

```bash
bin/worktree down --remove
```

This runs `hooks.before_down`, stops CWD-scoped processes, drops private databases, stops the
isolated PostgreSQL cluster, removes `.worktree/`, and removes the Git worktree cleanly.

## Standalone (Non-Rails) Usage

Yardwork also works for any Git repository using PostgreSQL and/or Redis:

```bash
gem install yardwork
yardwork init
yardwork doctor
yardwork golden --from-schema
yardwork new feat/worker
```

To export variables into your interactive shell:

```bash
eval "$(yardwork env --format sh)"      # bash / zsh
yardwork env --format fish | source     # fish
yardwork env --format json              # scripts / editors
```

## Next Steps

- Learn the internals in [How CoW Isolation Works](How-CoW-Isolation-Works.md).
- Set up AI coding agents in [Parallel AI Agents Guide](Parallel-AI-Agents-Guide.md).
- Tune ports, custom services, and hooks in [Configuration and Custom Services](Configuration-and-Custom-Services.md).
