# Multi-Tenant Rails (Schema-per-Tenant) Starter Template

Yardwork configuration for PostgreSQL schema-per-tenant SaaS applications (such as `apartment` / `ros-apartment`, custom `SET search_path` routers, or tenant-scoped `acts_as_tenant` setups with many schemas).

## Files Included

| File | Destination |
| --- | --- |
| `config/worktree.yml` | `config/worktree.yml` |
| `config/database.yml.snippet` | Merge into `config/database.yml` |

## Setup

1. Install Yardwork in your Rails app (or copy these files directly):

   ```bash
   bundle add yardwork --group development,test
   bin/rails generate yardwork:install
   ```

2. Copy `config/worktree.yml` and update `app_name`, `dev_database`, and `test_database` (default: `saas_app`).
3. Merge `config/database.yml.snippet` into `config/database.yml`.
4. Verify prerequisites and build the golden cluster:

   ```bash
   yardwork doctor
   yardwork golden --from-schema
   ```

   If your golden database already has tenant schemas seeded locally and you prefer cloning them directly (read-only `pg_dump`), omit `--from-schema`.

5. Spin up an isolated worktree:

   ```bash
   yardwork new feat/tenant-billing
   ```

## Why These PostgreSQL Limits Matter

Schema-per-tenant workloads multiply table counts by tenant count. During `pg_dump`, tenant creation, schema migrations, and parallel test runs, PostgreSQL can quickly exhaust its default lock table (`max_locks_per_transaction = 64`) or connection pool.

This template raises:

- `max_locks_per_transaction: 1024` — prevents `ERROR: out of shared memory / HINT: You might need to increase max_locks_per_transaction` when dropping, migrating, or dumping dozens of tenant schemas in one transaction.
- `max_connections: 80` — gives headroom for parallel test workers, background job workers, and schema-switching middleware.
- `shared_buffers: 256MB` — reduces disk churn across repeated catalog lookups on multi-schema databases.

> **Note:** On macOS, check `yardwork doctor` for `kern.sysv.shmmni` limits if you run many parallel multi-tenant clusters simultaneously.

## Parallel Worker Lock Safety & `exec --lock`

Even though each worktree has its own isolated PostgreSQL cluster, two commands running **inside the same worktree** (for example, an AI coding agent and a human running `migrate` or full-suite tests concurrently) can contend on tenant DDL locks, `db/structure.sql`, or shared test fixtures.

Use `yardwork exec --lock` to serialize heavyweight commands per worktree using Yardwork's built-in Ruby `File#flock` wrapper:

```bash
# Serialize tenant migrations inside this worktree
yardwork exec --lock -- bin/rails db:migrate

# Serialize parallel RSpec/Minitest runs that recreate tenant schemas
yardwork exec --lock -- bundle exec rspec

# Dump structure.sql cleanly without racing another command
yardwork dump
```

Because each worktree owns a distinct lockfile, two *different* worktrees still execute completely in parallel with zero cross-worktree blocking.

## Clean `structure.sql` Tips

- `preserve_schema_on_migrate: true` and `guards.clean_structure_sql: true` keep branch diffs focused on real schema changes.
- Remember to run `yardwork golden-migrate` after landing tenant migrations on `main` so new worktrees start with every tenant schema up to date.
