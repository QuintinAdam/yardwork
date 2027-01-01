# Rails + Sidekiq + Redis (`structure.sql`) Starter Template

Yardwork configuration for a Rails 7 or 8 application using PostgreSQL with `db/structure.sql`, Redis, and Sidekiq background workers.

## Files Included

| File | Destination |
| --- | --- |
| `config/worktree.yml` | `config/worktree.yml` |
| `config/database.yml.snippet` | Merge into `config/database.yml` |
| `Procfile.dev` | `Procfile.dev` |

## Setup

1. Install Yardwork in your Rails app (or copy these files directly):

   ```bash
   bundle add yardwork --group development,test
   bin/rails generate yardwork:install
   ```

2. Copy `config/worktree.yml` and update `app_name`, `dev_database`, and `test_database` (default: `my_app`).
3. Merge `config/database.yml.snippet` into `config/database.yml`.
4. Copy `Procfile.dev` so Puma binds to `${PORT:-4000}` and Sidekiq connects to the worktree-isolated `REDIS_URL`.
5. Ensure your Sidekiq initializer reads `ENV.fetch("REDIS_URL", "redis://127.0.0.1:6379/0")`:

   ```ruby
   Sidekiq.configure_server do |config|
     config.redis = { url: ENV.fetch("REDIS_URL", "redis://127.0.0.1:6379/0") }
   end

   Sidekiq.configure_client do |config|
     config.redis = { url: ENV.fetch("REDIS_URL", "redis://127.0.0.1:6379/0") }
   end
   ```

6. Verify prerequisites and build the stopped golden cluster:

   ```bash
   yardwork doctor
   yardwork golden --from-schema
   ```

7. Create a parallel worktree and start both Puma and Sidekiq:

   ```bash
   yardwork new feat/background-job
   cd ../my_app-feat-background-job
   yardwork exec -- bin/dev
   ```

## Why This Configuration Works

- `redis.enabled: true` provisions a dedicated Redis server per worktree on port `6400 + SLOT` and exports `WORKTREE_REDIS_PORT` and `REDIS_URL` (`redis://127.0.0.1:<port>/0`).
- `schema_format: structure_sql`, `preserve_schema_on_migrate: true`, and `guards.clean_structure_sql: true` prevent noisy `db/structure.sql` diffs across concurrent branches.
- Run `yardwork migrate` to apply migrations inside your worktree's dev & test DBs without rewriting the committed `db/structure.sql`.
- When you intentionally want to update the committed `db/structure.sql`, run `yardwork dump` (dumps from a clean scratch database containing base schema + branch migrations, then applies `StructureSqlCleaner`).
- Run `yardwork golden-migrate` after pulling new migrations on `main` to advance the golden cluster using a scratch Redis instance, re-freeze it, and swap atomically.
- If you do not have a `config/sidekiq.yml`, remove `-C config/sidekiq.yml` from `Procfile.dev`.
