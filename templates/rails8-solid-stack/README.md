# Rails 8 Solid Stack Starter Template

Minimal Yardwork configuration for a Rails 8 application using PostgreSQL, `db/schema.rb`, and the Solid Trifecta (Solid Queue, Solid Cache, Solid Cable) with **no Redis**.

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

2. Replace `config/worktree.yml` with the template in this directory and update `app_name`, `dev_database`, and `test_database` (default: `my_app`).
3. Merge `config/database.yml.snippet` into `config/database.yml` so `primary`, `cache`, `queue`, and `cable` under `development` read `ENV["DEV_DATABASE_URL"]` and `primary` under `test` reads `ENV["TEST_DATABASE_URL"]` (with `ENV["DATABASE_URL"]` taking precedence in both environments).
4. Copy `Procfile.dev` (binds Puma to `${PORT:-4000}` and runs `bin/jobs` for Solid Queue).
5. Verify prerequisites and build the stopped golden cluster:

   ```bash
   yardwork doctor
   yardwork golden --from-schema
   ```

6. Create a parallel worktree and start the app:

   ```bash
   yardwork new feat/example
   cd ../my_app-feat-example
   yardwork exec -- bin/dev
   ```

## Why This Configuration Works

- `redis.enabled: false` skips Redis port allocation and startup completely.
- `schema_format: schema_rb` and `preserve_schema_on_migrate: false` follow standard Rails `db/schema.rb` workflows.
- Solid Queue, Solid Cache, and Solid Cable inherit the isolated PostgreSQL cluster URL (`DEV_DATABASE_URL`), so background jobs, cached fragments, and Action Cable broadcasts never collide across parallel worktrees.
- `main_checkout_test_cluster: true` keeps `development` on the shared local server in Slot `0` while running `test` on a private Copy-on-Write cluster.
- When you finish a branch, run `yardwork down --remove` to stop CWD-scoped processes and clean up the worktree.

## Notes

- To point at a shared database temporarily, pass `WORKTREE_SHARED_DB=1` or an explicit `DATABASE_URL`.
- Add machine-local overrides (such as a custom `postgres.bin_dir`) to gitignored `.worktree/local.yml`.
