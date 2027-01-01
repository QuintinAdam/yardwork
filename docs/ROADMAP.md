# Yardwork Roadmap

Yardwork keeps its core dependency-free (Ruby standard library only, `>= 3.2`) and evolves around
three themes: **rock-solid isolation**, **pluggable service adapters**, and **great DX for humans
and AI coding agents**.

Issues labeled `good first issue` are self-contained and intentionally scoped to a single adapter,
command enhancement, template, or integration.

---

## v0.2 — Diagnostics, Shell DX & Ecosystem Adapters

Focus: make day-to-day usage smoother across more stacks, shells, and editors while preserving the
zero-runtime-dependency core.

- **`yardwork doctor --fix` remediation hints** — interactive and non-interactive (`--yes`) guided
  fixes for missing directories, stale locks, low macOS `kern.sysv.shmmni`, and missing `.gitignore`
  entries.
- **Shell completion scripts** — tab completion for Bash, Zsh, and Fish covering subcommands,
  flags, active branch names, and worktree slots.
- **First community adapters** — expand `Yardwork::Adapters` beyond PostgreSQL and Redis via the
  stable `Yardwork::Adapters::Base` contract:
  - MySQL / MariaDB (`Yardwork::Adapters::Mysql`)
  - SQLite / Litestream (`Yardwork::Adapters::Sqlite`)
- **Kamal & Thruster integration** — documented starter template and deployment checklist showing
  how local Yardwork slots coexist cleanly with Kamal dev/prod configs and Thruster.
- **Structured event logging hook** — opt-in JSONL / OpenTelemetry-compatible lifecycle events
  (`slot.allocated`, `golden.cloned`, `service.started`, `worktree.removed`) without adding hard
  runtime gem dependencies.

## v0.3 — Multi-Service & Editor Integration

Focus: richer local topologies and cross-platform reach.

- **Docker Compose service adapter** — project-name-scoped isolated services (Meilisearch, MinIO,
  Mailpit, OpenSearch, etc.) implementing `Yardwork::Adapters::Base`.
- **Windows WSL2 support & guide** — verified path canonicalization, `ss`/`lsof` detection, ext4
  copy fallback benchmarks, and troubleshooting documentation for WSL2 Ubuntu.
- **Editor status bar integrations** — lightweight VS Code and JetBrains plugins reading
  `yardwork status --json` to display active slot, ports, and one-click `up`/`down` actions.
- **Adapter plugin discovery** — allow projects to register custom local adapters from
  `config/worktree.yml` without modifying Yardwork itself.
- **Enhanced `yardwork list` diagnostics** — per-worktree disk delta estimates (CoW-aware on APFS
  and Btrfs) and age-based stale worktree hints.

## v1.0 — Stable Contract & Long-Term Support

Focus: commit to long-term compatibility for teams and agent harnesses.

- **Frozen `config/worktree.yml` v1 schema** with formal JSON Schema publication and strict
  deprecation windows.
- **Stable CLI & JSON output contract** across `--json` commands (`doctor`, `status`, `list`,
  `env --format json`) and documented exit codes (`0`, `1`, `2`, `3`, `4`, `64`).
- **Frozen `Yardwork::Adapters::Base` API** with shared adapter conformance test suite that
  third-party adapter gems can run directly.
- **Multi-OS CI matrix** covering macOS APFS (Apple Silicon), Ubuntu Btrfs/ext4, and WSL2 across
  supported Ruby (`>= 3.2`) and PostgreSQL (`16`, `17`, `18`) versions.
- **Signed gem releases & SBOM attestation** automated via GitHub Actions.

---

## Good First Issues

Want to contribute? Pick an item below, open an issue (or comment on an existing one) to claim it,
and follow the repository's clean-room and zero-runtime-dependency guidelines. Every adapter
implements the `Yardwork::Adapters::Base` contract documented in
[`docs/ARCHITECTURE.md`](ARCHITECTURE.md#6-adapter-contract-yardworkadaptersbase).

| # | Area / Feature | Exact Scope | Files Touched | Difficulty | Labels |
| --- | --- | --- | --- | --- | --- |
| 1 | **MySQL adapter** (`Yardwork::Adapters::Mysql`) | Implement isolated per-worktree MySQL/MariaDB instance lifecycle (`name`, `enabled?`, `start!`, `stop!`, `ready?`, `status`, `env`) using `mysqld` + `mysqladmin`, exporting `MYSQL_URL` / `WORKTREE_MYSQL_PORT` without touching port `3306`. | `lib/yardwork/adapters/mysql.rb`, `lib/yardwork/config.rb`, `lib/yardwork.rb`, `test/unit/mysql_adapter_test.rb` | Medium | `good first issue`, `adapter`, `help wanted` |
| 2 | **SQLite / Litestream adapter** | Copy-on-Write clone per-worktree SQLite database files into `.worktree/sqlite/` with optional Litestream replica config per slot; export `SQLITE_DB_PATH` / `WORKTREE_SQLITE_DIR`. | `lib/yardwork/adapters/sqlite.rb`, `lib/yardwork/config.rb`, `lib/yardwork.rb`, `test/unit/sqlite_adapter_test.rb` | Easy | `good first issue`, `adapter` |
| 3 | **Docker Compose service adapter** | Wrap `docker compose -p yardwork-<app>-slot-<N>` with port overrides derived from `ports.custom`; implement `start!`, `stop!`, `ready?`, `status`, and `env` with strict cleanup scoped to the worktree's Compose project name. | `lib/yardwork/adapters/docker_compose.rb`, `lib/yardwork/config.rb`, `lib/yardwork.rb`, `test/unit/docker_compose_adapter_test.rb` | Medium | `good first issue`, `adapter`, `docker` |
| 4 | **Kamal / Thruster integration guide & template** | Add a clean-room starter template demonstrating Rails 8 + Kamal + Thruster alongside Yardwork worktree slots (`config/worktree.yml`, `Procfile.dev`, `README.md`) and link it from the wiki/guide. | `templates/rails-kamal-thruster/README.md`, `templates/rails-kamal-thruster/config/worktree.yml`, `templates/rails-kamal-thruster/Procfile.dev` | Easy | `good first issue`, `documentation`, `templates` |
| 5 | **Fish / Zsh / Bash shell completion scripts** | Ship static completion scripts for `yardwork` subcommands, flags (`--json`, `--lock`, `--from-schema`, `--format`, `--remove`, `--force`), and branch names, plus install instructions. | `completions/yardwork.bash`, `completions/_yardwork`, `completions/yardwork.fish`, `docs/guide/index.html` (or README snippet) | Easy | `good first issue`, `dx`, `cli` |
| 6 | **VS Code / JetBrains worktree slot status bar extension** | Build a minimal companion extension (in a separate package or `contrib/` folder) polling `yardwork status --json` to show slot number, Rails/PG/Redis ports, and quick actions for `up`, `status`, and `down`. | `contrib/vscode-yardwork/` (or linked companion repo), `docs/ROADMAP.md` | Medium | `good first issue`, `editor`, `help wanted` |
| 7 | **Windows WSL2 support & docs** | Test Yardwork on WSL2 Ubuntu, document PostgreSQL/Redis package setup, filesystem placement (Linux ext4 home vs. `/mnt/c`), `ss` port detection, and known caveats with reproducible steps. | `docs/wiki/WSL2.md`, `test/unit/git_repo_test.rb` (path edge cases if needed) | Easy | `good first issue`, `documentation`, `windows` |
| 8 | **`yardwork doctor --fix` interactive remediation hints** | Add `--fix` option to `yardwork doctor` that prints exact copy-pasteable commands (and optionally runs safe ones after confirmation) for `.gitignore` entries, stale locks, missing golden dir, and macOS SysV SHM hints. | `lib/yardwork/cli/commands/doctor.rb`, `lib/yardwork/doctor.rb`, `test/unit/doctor_test.rb` | Easy | `good first issue`, `cli`, `dx` |
| 9 | **OpenTelemetry / JSON structured event log hook** | Emit optional newline-delimited JSON lifecycle events (`timestamp`, `event`, `worktree`, `slot`, `duration_ms`, `outcome`) to `YARDWORK_EVENT_LOG` (no secrets, no argv/env dumps) using Ruby stdlib `json`, with an optional OpenTelemetry span bridge guide. | `lib/yardwork/event_logger.rb`, `lib/yardwork/cli/app.rb`, `test/unit/event_logger_test.rb` | Medium | `good first issue`, `observability`, `help wanted` |

---

## Contribution Guidelines

- Keep core library and CLI dependencies strictly stdlib-only (no mandatory runtime gems).
- Never shell out to commands that leak secrets or process command lines (`ps aux`, `pgrep -fl`, bare `env`, `printenv`, `export -p`, `/proc/*/environ`).
- Canonicalize filesystem paths with `File.realpath` so macOS `/tmp -> /private/tmp` symlinks behave identically to Linux.
- Never touch port `5432` in automated tests; always stop temporary processes and remove temp directories in `ensure` blocks.
- Run `bundle exec rake test` and `bundle exec rubocop` before opening a pull request.
