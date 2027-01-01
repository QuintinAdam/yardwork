# Yardwork Worktree Instructions

This repository uses **Yardwork** to isolate parallel Git worktrees with deterministic ports and Copy-on-Write PostgreSQL clusters.

- **Provision before testing or booting:** run `.agents/skills/yardwork/scripts/ensure-worktree-ready.sh`. If it exits `2`, ask the user to run `bin/worktree golden` (or `bin/worktree golden --from-schema`).
- **Port slots:** main checkout uses slot `0` (`4000` / `54400` / `6400`); linked worktrees use slots `1..N` (`4000+N` / `54400+N` / `6400+N`).
- **Run targeted tests safely:** use `bin/worktree exec --lock -- bundle exec rails test <file>` whenever multiple agents share a worktree.
- **Migrations & schema dumps:** use `bin/worktree migrate` and `bin/worktree dump` (scratch DB). Never drop databases on the shared port `5432` server without `ALLOW_SHARED_DB_DROP=1`.
- **Safe teardown:** always use `bin/worktree down --remove`. Never run `rm -rf`, `mv`, or `trash` on a worktree directory or `.worktree/pg`.
- **No secret leaks:** never run `ps aux`, `ps -ef`, `pgrep -fl`, bare `env`/`printenv`/`export -p`, or read `/proc/*/environ`. Use `bin/worktree status` or targeted `printenv <VAR>` instead.
