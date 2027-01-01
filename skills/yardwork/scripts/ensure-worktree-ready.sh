#!/usr/bin/env bash
set -euo pipefail

resolve_repo_root() {
  local git_root=""
  if git_root="$(git rev-parse --show-toplevel 2>/dev/null)" && [[ -n "$git_root" ]]; then
    (cd "$git_root" && pwd -P)
    return 0
  fi

  local script_dir=""
  script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
  (cd "$script_dir/../../../.." && pwd -P)
}

find_pg_isready() {
  if command -v pg_isready >/dev/null 2>&1; then
    command -v pg_isready
    return 0
  fi

  local candidate=""
  for candidate in \
    /opt/homebrew/opt/postgresql@18/bin/pg_isready \
    /opt/homebrew/opt/postgresql@17/bin/pg_isready \
    /opt/homebrew/opt/postgresql@16/bin/pg_isready \
    /opt/homebrew/opt/postgresql@15/bin/pg_isready \
    /opt/homebrew/opt/postgresql@14/bin/pg_isready \
    /usr/local/opt/postgresql@18/bin/pg_isready \
    /usr/local/opt/postgresql@17/bin/pg_isready \
    /usr/local/opt/postgresql@16/bin/pg_isready \
    /usr/local/opt/postgresql@15/bin/pg_isready \
    /usr/local/opt/postgresql@14/bin/pg_isready \
    /usr/lib/postgresql/18/bin/pg_isready \
    /usr/lib/postgresql/17/bin/pg_isready \
    /usr/lib/postgresql/16/bin/pg_isready \
    /usr/lib/postgresql/15/bin/pg_isready \
    /usr/lib/postgresql/14/bin/pg_isready \
    /nix/var/nix/profiles/default/bin/pg_isready \
    "$HOME/.nix-profile/bin/pg_isready"; do
    if [[ -x "$candidate" ]]; then
      printf '%s' "$candidate"
      return 0
    fi
  done

  return 1
}

read_env_value() {
  local env_file="$1"
  local target_key="$2"
  local line=""
  local key=""
  local value=""

  [[ -f "$env_file" ]] || return 1

  while IFS= read -r line || [[ -n "$line" ]]; do
    line="${line#export }"
    [[ "$line" =~ ^[[:space:]]*# ]] && continue
    [[ "$line" != *=* ]] && continue

    key="${line%%=*}"
    key="${key#"${key%%[![:space:]]*}"}"
    key="${key%"${key##*[![:space:]]}"}"
    [[ "$key" == "$target_key" ]] || continue

    value="${line#*=}"
    value="${value#\"}"
    value="${value%\"}"
    value="${value#\'}"
    value="${value%\'}"
    printf '%s' "$value"
    return 0
  done <"$env_file"

  return 1
}

REPO_ROOT="$(resolve_repo_root)"
cd "$REPO_ROOT"

if [[ -x "$REPO_ROOT/bin/worktree" ]]; then
  WORKTREE_CLI="$REPO_ROOT/bin/worktree"
elif command -v yardwork >/dev/null 2>&1; then
  WORKTREE_CLI="yardwork"
else
  echo "Error: neither $REPO_ROOT/bin/worktree nor 'yardwork' was found on PATH." >&2
  echo "Install Yardwork or run 'bundle exec rails generate yardwork:install' first." >&2
  exit 2
fi

ENV_FILE="$REPO_ROOT/.worktree/env"
needs_up=1

if [[ -f "$ENV_FILE" ]]; then
  pg_port="$(read_env_value "$ENV_FILE" "WORKTREE_PG_PORT" || read_env_value "$ENV_FILE" "PGPORT" || true)"
  pg_host="$(read_env_value "$ENV_FILE" "PGHOST" || true)"
  [[ -n "$pg_host" ]] || pg_host="127.0.0.1"
  pg_isready_bin="$(find_pg_isready || true)"

  if [[ -n "$pg_port" && -n "$pg_isready_bin" ]]; then
    if "$pg_isready_bin" -h "$pg_host" -p "$pg_port" >/dev/null 2>&1; then
      needs_up=0
    fi
  fi
fi

if [[ "$needs_up" -eq 1 ]]; then
  up_status=0
  "$WORKTREE_CLI" up || up_status=$?
  if [[ "$up_status" -eq 2 ]]; then
    echo "" >&2
    echo "Yardwork prerequisite missing (exit 2)." >&2
    echo "If the golden PostgreSQL cluster has not been built yet, run:" >&2
    echo "  $WORKTREE_CLI golden" >&2
    echo "Or initialize a fresh cluster from schema:" >&2
    echo "  $WORKTREE_CLI golden --from-schema" >&2
    exit 2
  elif [[ "$up_status" -ne 0 ]]; then
    exit "$up_status"
  fi
fi

"$WORKTREE_CLI" status
