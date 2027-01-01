# Troubleshooting and FAQ

## Exit Codes

Every Yardwork CLI command returns a deterministic exit code:

| Code | Error Class | Meaning & Typical Fix |
| --- | --- | --- |
| `0` | — | Success. |
| `1` | `Yardwork::Error` | General runtime failure — check the error message and `.worktree/` service logs. |
| `2` | `Yardwork::PrerequisiteError` | Missing prerequisite (no golden cluster, missing PostgreSQL binaries or `lsof`/`ss`). Run `yardwork doctor` and `yardwork golden`. |
| `3` | `Yardwork::GuardError` | Safety guard refusal (uninitialized worktree, dirty tree on `--remove`, live agent in CWD, main checkout removal, shared DB drop). |
| `4` | `Yardwork::ResourceError` | Resource exhaustion or lock timeout (macOS `kern.sysv.shmmni`, port lock contention). |
| `64` | `Yardwork::UsageError` / `Yardwork::ConfigError` | Invalid CLI usage or malformed `config/worktree.yml` / `.worktree/local.yml`. |

---

## Common Issues

### `Refusing to boot uninitialized linked Git worktree` (Exit `3`)

`Yardwork::Rails::WorktreeEnv` blocks booting a linked worktree in `development` or `test` when no
`.worktree/env` exists, preventing accidental writes to the shared PostgreSQL server on port `5432`.

**Fix:** Run `bin/worktree up` from inside the worktree.

**Deliberate escape hatches:**
- Set `WORKTREE_SHARED_DB=1` for a single command to use the shared server intentionally.
- Set an explicit `DATABASE_URL=postgres://...` to point at any external database.

---

### `Refused to drop/purge PostgreSQL database on shared local server (port 5432)` (Exit `1` in Rake / `3` in CLI)

`SharedDatabaseGuard` intercepted a `drop` or `purge` targeting local port `5432`.

**Fix:** Run the command through `bin/worktree exec -- ...` so it targets your isolated worktree
cluster (`54400+N`). If you truly intend to drop a database on port `5432`, pass
`ALLOW_SHARED_DB_DROP=1`.

---

### Golden cluster not found (Exit `2`)

New worktrees clone from a stopped golden cluster at `~/.local/share/<app_name>/golden-pg`.

**Fix:** From your main checkout, run:

```bash
bin/worktree golden               # read-only pg_dump from local shared server
# or
bin/worktree golden --from-schema # fresh cluster from db/schema.rb or db/structure.sql
```

---

### macOS `kern.sysv.shmmni` / `could not create shared memory segment` (Exit `4`)

Older macOS defaults cap SysV shared memory segments (`kern.sysv.shmmni` = `32`), which limits how
many PostgreSQL clusters can run concurrently (each cluster consumes segments depending on PG
version and configuration).

**Diagnose:**

```bash
yardwork doctor
sysctl kern.sysv.shmmni kern.sysv.shmmax kern.sysv.shmall
```

**Fix:**
1. Stop unused worktrees (`yardwork down`) or clean orphans (`yardwork prune`).
2. Or raise macOS SysV limits if you regularly run many parallel clusters (check `yardwork doctor`
   output for current values).

---

### Stale `yardwork-ports.lock` or orphaned PostgreSQL/Redis processes

If a process was force-killed with `SIGKILL`, a lock directory or background cluster may remain.

**Fix:**

```bash
yardwork prune
```

`prune` stops orphaned PostgreSQL/Redis processes, clears stale locks (dead PID or older than
2 minutes), and lists any leftover scratch databases on port `5432`.

---

### `bin/worktree down --remove` refuses because of dirty files or live agent (Exit `3`)

By design, Yardwork refuses to delete a worktree with uncommitted changes or another active session
(including live AI coding agents) whose CWD is inside that directory.

**Fix:**
- Commit or stash changes and close any other terminal/agent inside the worktree.
- Use `bin/worktree down --remove --force` only when you are certain you want to discard
  uncommitted work.

---

### `db/structure.sql` keeps showing noisy diffs across branches

**Fix:** Enable schema preservation and cleaning in `config/worktree.yml`:

```yaml
schema_format: structure_sql
preserve_schema_on_migrate: true
guards:
  clean_structure_sql: true
```

Use `bin/worktree migrate` for daily development and `bin/worktree dump` when intentionally
regenerating `db/structure.sql` from a clean scratch database.

---

### Port slot conflict or unexpected `bin_dir`

If your machine has multiple PostgreSQL versions installed (e.g., Homebrew PG 16, 17, and 18), pin
the version in gitignored `.worktree/local.yml`:

```yaml
postgres:
  bin_dir: /opt/homebrew/opt/postgresql@17/bin
```

---

## FAQ

**Does Yardwork touch or modify my shared PostgreSQL server on port `5432`?**
No. `yardwork golden` uses a read-only `pg_dump` (or `--from-schema` never connects to port `5432`
at all). `SharedDatabaseGuard` and `yardwork_safety_hook.py` actively block destructive drops on
port `5432`.

**Can I run Yardwork without Rails?**
Yes. `exe/yardwork` and `lib/yardwork/**` require only the Ruby standard library (`>= 3.2`). Use
`yardwork init` to scaffold `config/worktree.yml` and `.gitignore`.

**Does Yardwork support Linux ext4 without Btrfs/XFS?**
Yes. `cp --reflink=auto -a` automatically falls back to a normal copy on ext4 or tmpfs. You lose
instant CoW cloning speed and zero-delta disk usage, while keeping full port, cluster, and guard
isolation.

**Why does Yardwork never write `DATABASE_URL` into `.worktree/env`?**
So an explicit `DATABASE_URL=...` passed on the command line always wins cleanly without needing to
edit or delete `.worktree/env`.

**How do I inspect what ports and services a worktree is using without leaking secrets?**
Run `yardwork status` (or `yardwork status --json`) inside the worktree, or `yardwork list` from
anywhere in the repository.
