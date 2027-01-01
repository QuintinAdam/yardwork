# Yardwork Implementation Plan

## Wave 0 — Bootstrap (Complete)
- Initialize the `yardwork` repository (`main`).
- Scaffolding: `yardwork.gemspec`, `Gemfile`, `Rakefile`, `.rubocop.yml`, `.gitignore`,
  `.editorconfig`, `.gitattributes`, `.lycheeignore`, `lib/yardwork.rb`, `lib/yardwork/version.rb`.
- Documentation: `docs/ARCHITECTURE.md`, `docs/PLAN.md`.

## Wave 1 — Parallel Core Build (Tracks 1, 2, 3)

### Track 1 — Core Ruby Library, Adapters & CLI Engine
- `exe/yardwork`
- Core modules: `errors`, `config`, `git_repo`, `toolchain`, `copy_on_write`, `system_limits`,
  `slot_allocator`, `env_file`, `process_manager`, `lock_runner`, `golden_cluster`, `schema_dumper`,
  `doctor`.
- Adapters: `base`, `postgres`, `redis`.
- CLI: `app` + 15 subcommand classes.
- Unit tests + real PostgreSQL 18 / Redis integration tests (concurrent `new`, `golden --from-schema`,
  `up`, `status --json`, `list --json`, `exec --lock`, `prune`, `down --remove`).

### Track 2 — Rails Railtie, Boot Loader, Generator, Guards & Dummy Apps
- `lib/yardwork/rails/{boot,worktree_env,railtie,shared_database_guard,structure_sql_cleaner}.rb`.
- `lib/generators/yardwork/install/` generator & templates.
- Dummy apps: `rails8_solid`, `rails_structure_sidekiq`, `rails_multitenant`.
- Rails integration tests verifying precedence, switches, guards, cleaner, and generator.

### Track 3 — AI Agent Skill Pack, Hooks & Installer
- `lib/yardwork/skill_installer.rb`.
- `skills/yardwork/SKILL.md`.
- `skills/yardwork/scripts/ensure-worktree-ready.sh`.
- `skills/yardwork/hooks/yardwork_safety_hook.py`.
- Agent templates: Claude Code, Antigravity, Codex, Cursor.
- Unit tests for `SkillInstaller` and `yardwork_safety_hook.py`.

### Gate 1
- Run `bundle exec rake test` and `bundle exec rubocop` (0 failures, 0 errors, 0 skips, 0 offenses).
- Verify zero leftover test PostgreSQL/Redis processes.

## Wave 2 — Parallel Polish (Tracks 4, 5, 6)

### Track 4 — Starter Templates & Roadmap
- `templates/{rails8-solid-stack,rails-sidekiq-redis,rails-multi-tenant,rails-ai-sandbox,ci-github-actions}/`.
- `docs/ROADMAP.md` with curated Good First Issues.

### Track 5 — Visual Assets, Diagrams, Screenshots & Demo Video/GIF
- `docs/hero-banner.png` & `docs/og-card.png`.
- `docs/diagrams/{architecture,slot-allocation}.svg`.
- `docs/screenshots/{rails-install,worktree-list,worktree-status,shared-db-guard}.png`.
- `docs/promo/{demo.mp4,preview.gif}` (30s 1080p promo + README preview GIF).

### Track 6 — README, Wiki, Static Guide Hub & GitHub Automation
- `README.md`, `docs/wiki/*`, `docs/guide/index.html`.
- `LICENSE`, `CONTRIBUTING.md`, `CODE_OF_CONDUCT.md`, `SECURITY.md`, `CHANGELOG.md`, `CITATION.cff`.
- `.github/{CODEOWNERS,dependabot.yml,release.yml,PULL_REQUEST_TEMPLATE.md,ISSUE_TEMPLATE/*}`.
- `.github/workflows/{ci,codeql,scorecard,links,wiki-sync,pages,release}.yml`.

## Wave 3 — Dogfood Verification, Benchmarks & Final Audit
- Full test suite + RuboCop.
- Fresh-install dogfood test in a temporary Rails 8 app with real concurrent worktrees and timing
  benchmarks recorded in `README.md` and `docs/guide/index.html`.
- Clean-room grep audit, YAML/link validation, `gem build yardwork.gemspec`.
- Clean git commits on `main`.
