# Security Policy

## Supported Versions

| Version | Supported |
| --- | --- |
| `0.1.x` | Yes |
| `< 0.1.0` | No |

## Security Model

Yardwork operates locally on developer and CI machines with three core safety boundaries:

1. **No secret or command-line leakage:** Yardwork never invokes `ps aux`, `pgrep -fl`, bare `env`,
   `printenv`, `export -p`, or `/proc/*/environ`, and never prints full environments or process
   command lines in CLI output, logs, or agent skills.
2. **Loopback-only isolated services:** Worktree PostgreSQL and Redis instances bind to local
   loopback (`127.0.0.1`) and UNIX sockets inside each worktree's `.worktree/` directory.
3. **Fail-closed database & teardown guards:**
   - `SharedDatabaseGuard` blocks `drop` and `purge` against the local shared PostgreSQL server
     (port `5432`) unless `ALLOW_SHARED_DB_DROP=1` is explicitly set.
   - `WorktreeEnv` refuses to boot uninitialized linked worktrees in `development`/`test` without
     `.worktree/env`, `DATABASE_URL`, or `WORKTREE_SHARED_DB=1`.
   - `ProcessManager` matches processes strictly by CWD (never argv patterns or `pkill -f`) and
     refuses unsafe teardown when another session or live agent occupies the worktree.
   - The bundled `yardwork_safety_hook.py` blocks secret-leaking commands, port `5432` drops, and
     raw `rm -rf`/`mv`/`trash` targeting active worktree paths.

Note that Yardwork is designed for local development and CI environments. Do not expose worktree
PostgreSQL or Redis clusters directly to untrusted networks.

## Reporting a Vulnerability

Please **do not** open a public GitHub issue for security vulnerabilities.

Instead, report vulnerabilities privately through
[GitHub Security Advisories](https://github.com/QuintinAdam/yardwork/security/advisories/new).

Include:

- Yardwork version (`yardwork --version`)
- Ruby version, OS, and filesystem (e.g., macOS APFS, Ubuntu ext4/Btrfs)
- Minimal steps to reproduce the issue and expected vs. actual behavior
- Impact assessment (e.g., unintended shared-DB mutation, secret disclosure, symlink escape)

We aim to acknowledge reports within **3 business days** and publish a fix and advisory promptly
after verification.
