# Configuration and Custom Services

Yardwork reads repository defaults from committed **`config/worktree.yml`** and deep-merges
gitignored machine-local overrides from **`.worktree/local.yml`**.

## Complete `config/worktree.yml` Reference

```yaml
app_name: my_app
base_branch: main
schema_format: schema_rb          # schema_rb | structure_sql (auto-detected)
preserve_schema_on_migrate: false # defaults to true when schema_format is structure_sql

ports:
  rails: 4000
  postgres: 54400
  redis: 6400
  custom: {}                      # e.g. vite: 3100, fake_llm: 4700

postgres:
  bin_dir: auto                   # auto | /path/to/postgresql/bin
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
  enabled: auto                   # auto (detects redis/sidekiq in Gemfile) | true | false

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

## Key Sections Explained

### `ports` and `ports.custom`

Every service port uses the deterministic formula `base + slot`:

- `ports.rails` (`4000`) -> `PORT`
- `ports.postgres` (`54400`) -> `WORKTREE_PG_PORT`
- `ports.redis` (`6400`) -> `WORKTREE_REDIS_PORT`, `REDIS_URL` (only when Redis is enabled)
- `ports.custom` -> for each `name: base`, exports `WORKTREE_<NAME>_PORT` (uppercased), set to
  `base + slot`.

Example:

```yaml
ports:
  custom:
    vite: 3100
    fake_llm: 4700
```

Slot `2` receives `WORKTREE_VITE_PORT=3102` and `WORKTREE_FAKE_LLM_PORT=4702`.

### `env.defaults`, `env.overrides`, and `env.switches`

- **`env.defaults`** — applied only when `ENV[key]` is currently `nil`. Good for non-sensitive
  defaults like timeouts or modes.
- **`env.overrides`** — written into `.worktree/env` so they override stale inherited shell values.
  `DATABASE_URL` is **never** written to `.worktree/env`, keeping explicit `DATABASE_URL=...`
  overrides intact.
- **`env.switches`** — maps an opt-in flag env var to override keys that should be skipped when the
  switch equals `"1"`:

```yaml
env:
  overrides:
    OPENAI_BASE_URL: "http://127.0.0.1:$WORKTREE_FAKE_LLM_PORT"
    OPENAI_API_KEY: "sandbox-dummy-token"
  switches:
    REAL_LLM:
      - OPENAI_BASE_URL
      - OPENAI_API_KEY
```

Running `REAL_LLM=1 yardwork exec -- bundle exec rspec` skips both overrides for that command only.

Additionally, any `*_URL` key (other than `DATABASE_URL`) pointing at a localhost host in your
shell is respected so you can temporarily redirect a single service without editing config.

### `postgres`

- `bin_dir: auto` scans `PATH`, Homebrew PostgreSQL `18`/`17`/`16` (Apple Silicon & Intel), Debian/Ubuntu
  `/usr/lib/postgresql/{18,17,16}/bin`, and Nix profiles.
- `main_checkout_test_cluster: true` keeps Slot `0` `development` on the shared local server while
  automatically running `test` commands against a private CoW cluster on port `54400`.
- `postgres.config` passes `postgresql.conf` tuning options directly to the golden and cloned
  clusters. For schema-per-tenant apps, consider raising `max_locks_per_transaction: 1024` (see the
  [`rails-multi-tenant` template](https://github.com/QuintinAdam/yardwork/tree/main/templates/rails-multi-tenant)).

### `copy_files` and `hooks`

- `copy_files` copies gitignored files (e.g., `config/master.key`, `.env.local`) from the main
  checkout into each newly provisioned worktree during `up`.
- `hooks.after_up` runs shell commands after services are started and files are copied.
- `hooks.before_down` runs shell commands before processes and databases are stopped during `down`.

```yaml
copy_files:
  - config/master.key
  - .env.local

hooks:
  after_up:
    - "bundle check || bundle install"
  before_down:
    - "echo 'Stopping worktree slot...'"
```

### Local Overrides (`.worktree/local.yml`)

Use gitignored `.worktree/local.yml` for machine-specific settings without dirtying the repo:

```yaml
postgres:
  bin_dir: /opt/homebrew/opt/postgresql@17/bin
  golden_dir: ~/custom-golden/my_app
  config:
    shared_buffers: 256MB
```

Environment variables also override paths when needed:
- `YARDWORK_GOLDEN_HOME` (or legacy `WORKTREE_GOLDEN_HOME`) — overrides golden base directory.
- `XDG_DATA_HOME` — sets default golden base directory when `YARDWORK_GOLDEN_HOME` is unset.

## Writing a Custom Service Adapter (`Yardwork::Adapters::Base`)

Every service adapter implements the same small contract defined in
`lib/yardwork/adapters/base.rb`:

| Method | Return / Behavior |
| --- | --- |
| `name` | Short symbol or string identifier (e.g. `:postgres`, `:redis`, `:mysql`). |
| `enabled?` | Boolean indicating whether the adapter participates in the current checkout. |
| `start!` | Starts the isolated service inside the worktree's `.worktree/` state directory. |
| `stop!` | Cleanly stops only this worktree's own instance. |
| `ready?` | Boolean indicating whether the service is accepting connections. |
| `status` | Structured hash (`state`, `port`, `pid`, `url`, etc.). |
| `env` | Hash of environment variables to export into `.worktree/env`. |

See [Good First Issues in `docs/ROADMAP.md`](https://github.com/QuintinAdam/yardwork/blob/main/docs/ROADMAP.md#good-first-issues)
for planned community adapters (MySQL/MariaDB, SQLite/Litestream, Docker Compose).
