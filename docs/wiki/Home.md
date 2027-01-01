# Yardwork Wiki

Welcome to the **Yardwork** documentation — practical guides for isolating parallel Git worktrees
with Copy-on-Write PostgreSQL clusters, isolated Redis instances, Rails boot guards, and AI coding
agent workflows.

> [!NOTE]
> Yardwork's core library and standalone CLI (`exe/yardwork`) have **zero mandatory runtime gem
> dependencies** (Ruby `>= 3.2` standard library only). Rails integration activates only when Rails
> is loaded.

---

## Pages

- **[Getting Started (Rails)](Getting-Started-Rails.md)** — Install the gem, run
  `bin/rails g yardwork:install`, wire `config/database.yml`, build the golden cluster, and launch
  your first parallel worktree in two minutes.
- **[How CoW Isolation Works](How-CoW-Isolation-Works.md)** — APFS `clonefile(2)` vs. Linux
  `cp --reflink=always` (falling back to `:copy` when unsupported), the stopped golden cluster
  lifecycle, `golden-migrate`, atomic slot allocation, `File.realpath` canonicalization, and
  CWD-scoped safe teardown.
- **[Parallel AI Agents Guide](Parallel-AI-Agents-Guide.md)** — Installing `SKILL.md` and
  `yardwork_safety_hook.py` for Claude Code, Antigravity, Codex, and Cursor; `exec --lock`
  serialization; preflight scripts; and process/environment hygiene rules.
- **[Configuration and Custom Services](Configuration-and-Custom-Services.md)** — Complete reference
  for `config/worktree.yml`, gitignored `.worktree/local.yml`, `ports.custom`, `env.defaults` /
  `overrides` / `switches`, `copy_files`, `hooks`, and the `Yardwork::Adapters::Base` contract.
- **[Troubleshooting and FAQ](Troubleshooting-and-FAQ.md)** — Fixing exit codes (`1`, `2`, `3`, `4`,
  `64`), macOS `kern.sysv.shmmni` exhaustion, stale locks, missing `lsof`/`pg_isready`, `structure.sql`
  diffs, and common workflow questions.

---

## At a Glance

| Aspect | Value |
| --- | --- |
| Minimum Ruby | `>= 3.2` |
| Runtime gem dependencies | `0` (stdlib only) |
| Supported databases | PostgreSQL `14`–`18` (first-class) + Redis (optional) |
| CoW strategies | macOS APFS `clonefile(2)` / `/bin/cp -c -R`, Linux Btrfs/XFS `cp --reflink=always -a` |
| Default port scheme | Rails `4000+N`, PostgreSQL `54400+N`, Redis `6400+N`, custom `base+N` |
| Protected shared port | PostgreSQL `5432` (`SharedDatabaseGuard` + `yardwork_safety_hook.py`) |
| License | MIT |

## Related Links

- [Static Guide Hub & Interactive Slot Calculator](https://quintinadam.github.io/yardwork/)
- [GitHub Repository](https://github.com/QuintinAdam/yardwork)
- [Architecture Specification](https://github.com/QuintinAdam/yardwork/blob/main/docs/ARCHITECTURE.md)
- [Roadmap & Good First Issues](https://github.com/QuintinAdam/yardwork/blob/main/docs/ROADMAP.md)
