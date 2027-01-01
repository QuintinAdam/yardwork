## Summary

<!-- Briefly describe what changed and why. -->

## Related Issue

<!-- Link an issue if applicable, e.g. Fixes #12. -->

## Verification

- [ ] `bundle exec rake test:unit` passes
- [ ] `bundle exec rake test:rails` passes
- [ ] `bundle exec rake test:integration` passes (with real PostgreSQL & Redis)
- [ ] `bundle exec rubocop` reports zero offenses

## Checklist

- [ ] Zero new mandatory runtime gem dependencies (core & CLI remain stdlib-only, Ruby `>= 3.2`)
- [ ] Clean-room: no proprietary references, tokens, or personal host paths
- [ ] Zero secret leaks: no `ps aux`, `pgrep -fl`, bare `env`, `printenv`, `export -p`, or `/proc/*/environ`
- [ ] Paths canonicalized with `File.realpath` (safe for macOS `/tmp -> /private/tmp`)
- [ ] Temporary PostgreSQL/Redis processes and dirs cleaned up in `ensure`; port `5432` never touched
- [ ] Docs updated (`README.md`, `docs/wiki/`, `CHANGELOG.md`) if CLI commands, config keys, or exit codes changed
