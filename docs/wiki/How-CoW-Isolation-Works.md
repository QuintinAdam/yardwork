# How CoW Isolation Works

Traditional parallel Rails development shares one PostgreSQL server on port `5432`. When multiple
worktrees or test runners execute `CREATE DATABASE`, `DROP DATABASE`, or heavy migrations
concurrently, PostgreSQL's single **checkpointer** and shared catalog locks serialize work and can
stall or deadlock unrelated branches.

Yardwork avoids that bottleneck by giving every worktree its own **complete PostgreSQL cluster**
cloned via Copy-on-Write (CoW) in a fraction of a second with minimal incremental disk usage.

## 1. The Golden Cluster

The golden cluster is a normal PostgreSQL data directory created once, populated with your schema
(and optional seed data), frozen/analyzed, and **stopped cleanly**:

- **Location:** `~/.local/share/<app_name>/golden-pg` by default (overridable via `postgres.golden_dir`,
  `XDG_DATA_HOME`, or `YARDWORK_GOLDEN_HOME`).
- **Build modes:**
  - `yardwork golden` — performs a **read-only `pg_dump`** from your local shared server (never
    mutating port `5432`).
  - `yardwork golden --from-schema` — initializes a fresh cluster directly from `db/schema.rb` or
    `db/structure.sql` (ideal for CI or fresh machines).

Because the golden cluster is stopped, cloning it never copies dirty WAL buffers or triggers crash
recovery on startup.

## 2. Platform Copy-on-Write Strategies

`Yardwork::CopyOnWrite` selects the fastest safe strategy automatically:

| OS / Filesystem | Strategy | Notes |
| --- | --- | --- |
| macOS APFS | `clonefile(2)` via Ruby `Fiddle` | Single syscall directory clone; near-zero initial disk delta. |
| macOS APFS (fallback) | `/bin/cp -c -R` | Used if `Fiddle` `clonefile(2)` is unavailable or unsupported. |
| Linux Btrfs / XFS (reflink) | `cp --reflink=auto -a` | Instant CoW extents; falls back cleanly to standard copy on ext4/tmpfs. |

Run `yardwork doctor` to inspect which CoW strategy is active on your machine.

> [!TIP]
> On Linux, place both your golden directory and your worktrees on the same Btrfs or XFS
> filesystem so `--reflink=auto` succeeds without falling back to a full copy. On macOS, keep both
> on the same APFS volume.

## 3. Keeping Golden Current (`golden-migrate`)

After merging migrations on your base branch (default `main`), refresh the golden cluster without
rebuilding from scratch:

```bash
yardwork golden-migrate
```

`golden-migrate`:

1. Clones the current golden cluster into a temporary directory via CoW.
2. Starts the temporary PostgreSQL cluster and a scratch Redis instance (if enabled).
3. Runs migrations against the base branch schema.
4. Stops services, vacuums/freezes and analyzes, and **atomically swaps** the new cluster into
   place.

Pass `--base REF` to target a different base branch or `--allow-diverged` when working from a
branch whose migrations differ from the base ref.

## 4. Deterministic Port Slot Allocation

`Yardwork::SlotAllocator` assigns each checkout a predictable integer slot `N`:

| Checkout | Slot | Rails (`PORT`) | PostgreSQL | Redis | Custom (`ports.custom`) |
| --- | --- | --- | --- | --- | --- |
| Main checkout | `0` | `4000` | `54400` (optional test-only) | `6400` | `base + 0` |
| Linked worktree | `1..N` | `4000+N` | `54400+N` | `6400+N` | `base + N` |

Slot allocation acquires an atomic `Dir.mkdir` lock at `<git-common-dir>/yardwork-ports.lock` and
checks both claimed slot metadata and actively listening ports (`lsof` / `ss`) before assigning
the lowest free slot `1..N`.

Why atomic `Dir.mkdir`? Because `mkdir(2)` is atomic across POSIX filesystems (APFS, ext4, Btrfs,
XFS), requires zero external lock binaries, and lets parallel `yardwork new` calls race safely
without double-assigning a port.

## 5. Path Canonicalization (`File.realpath`)

On macOS, `/tmp` is a symlink to `/private/tmp` (and `/var` to `/private/var`). Comparing raw paths
from `Dir.pwd` against `git worktree list` or process CWD lookups causes subtle mismatches.

Yardwork canonicalizes paths with `File.realpath` everywhere so worktree detection, slot reuse, and
CWD-scoped teardown behave identically on macOS and Linux.

## 6. Clean Scratch-DB Schema Dumps (`dump`)

When `schema_format: structure_sql`, concurrent feature branches often pollute `db/structure.sql`
with version headers, `\restrict` tokens, or unrelated migrations.

Yardwork solves this in two layers:

1. `preserve_schema_on_migrate: true` (default for `structure_sql`) prevents `yardwork migrate`
   from overwriting the committed schema file.
2. `yardwork dump` creates a clean scratch database from the committed base schema, applies only
   the current branch's migrations, dumps the result, and runs `StructureSqlCleaner` when
   `guards.clean_structure_sql: true`.

## 7. Rails Boot Precedence & `SharedDatabaseGuard`

When `config/boot.rb` loads `yardwork/rails/boot`:

1. `.worktree/env` is loaded via pure-stdlib `Yardwork::Rails::WorktreeEnv`, overriding stale
   inherited shell variables.
2. `DATABASE_URL` is **never** written to `.worktree/env`, so an explicit `DATABASE_URL=...`
   always takes precedence.
3. `env.defaults` apply only when `ENV[key].nil?`.
4. `env.switches` let explicit opt-in flags (for example, `REAL_LLM=1`) skip matching override keys.
5. Uninitialized linked worktrees refuse to boot in `development`/`test` (exit code `3`) unless
   `.worktree/env` exists, `DATABASE_URL` is set, or `WORKTREE_SHARED_DB=1` is passed.
6. `Yardwork::Rails::SharedDatabaseGuard` prepends onto
   `ActiveRecord::Tasks::DatabaseTasks.singleton_class` to block `drop` and `purge` against the
   local shared PostgreSQL server (port `5432`) unless `ALLOW_SHARED_DB_DROP=1` is set (with an
   opt-in exception for the main checkout purging its own test database when
   `guards.allow_main_test_purge: true`).

## 8. CWD-Scoped Safe Teardown

When running `yardwork down`, `Yardwork::ProcessManager` identifies processes **strictly by CWD** —
never by broad argv regexes or `pkill -f`. It explicitly excludes:

- Yardwork itself and its ancestor processes
- Pipeline peers (e.g., `bin/worktree down | tail`)
- Live AI coding agent sessions whose CWD is inside the worktree

If another live session or dirty working tree is detected, `down --remove` refuses with exit code
`3`. Use `yardwork prune` to stop orphaned PostgreSQL/Redis processes and clear stale locks older
than 2 minutes.
