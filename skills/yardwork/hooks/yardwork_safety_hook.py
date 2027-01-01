#!/usr/bin/env python3
"""PreToolUse safety hook for Yardwork.

Blocks three categories of risky shell commands without false positives on
quoted strings or unrelated tools:
  1. Secret-leaking process or full-environment dumps.
  2. Destructive dropdb / psql DROP DATABASE commands targeting port 5432.
  3. Raw rm / mv / trash operations on active worktree or .worktree/pg paths.

Supports both Claude Code (tool_input.command) and Antigravity
(toolCall.args.CommandLine) hook payload formats. Always exits 0 with `{}`
on malformed JSON or unrelated tools so sessions are never wedged.
"""

from __future__ import annotations

import json
import os
import re
import sys
from typing import Dict, List, Optional, Tuple

ASSIGNMENT_RE = re.compile(r"^[A-Za-z_][A-Za-z0-9_]*=(.*)$", re.DOTALL)
PROC_SECRET_RE = re.compile(r"/proc/(?:\d+|self|thread-self)/(?:environ|cmdline)(?:\b|$)")
DROP_DB_SQL_RE = re.compile(r"\bDROP\s+DATABASE\b", re.IGNORECASE)
URI_PORT_RE = re.compile(r"^postgres(?:ql)?://[^/\s]*:(\d+)(?:/|\?|$)", re.IGNORECASE)
URI_HOST_RE = re.compile(r"^postgres(?:ql)?://(?:[^@/\s]*@)?([^:/?\s]+)", re.IGNORECASE)
PG_URI_RE = re.compile(r"^postgres(?:ql)?://", re.IGNORECASE)

PS_VALUE_FLAGS = {
    "-o",
    "-O",
    "-p",
    "-u",
    "-U",
    "-g",
    "-G",
    "-t",
    "-C",
    "-s",
    "-M",
    "-n",
    "-N",
    "--pid",
    "--ppid",
    "--user",
    "--User",
    "--group",
    "--Group",
    "--tty",
    "--format",
    "--sort",
    "--cols",
    "--columns",
    "--lines",
    "--width",
}
PS_FORBIDDEN_FIELDS = {"command", "cmd", "args", "env", "environ"}

WRAPPER_COMMANDS = {"sudo", "command", "builtin", "exec", "nohup", "time", "nice"}
SAFE_MESSAGE_COMMANDS = {"echo", "printf"}
SHELL_INTERPRETERS = {"sh", "bash", "zsh", "dash", "ksh"}
LOCAL_HOSTS = {"", "localhost", "127.0.0.1", "::1"}

# Ruby/Python/Node patterns that allow single-key lookups but block full env dumps.
RUBY_ENV_TOKEN_RE = re.compile(r"\bENV\b")
RUBY_SAFE_ENV_RE = re.compile(
    r"\bENV\s*(?:\[|\.\s*(?:fetch|key\?|has_key\?|include\?|member\?|values_at)\s*[\(\s'\"]|\.\s*\[\s*)"
)
PY_ENVIRON_RE = re.compile(r"\b(?:os\s*\.\s*environ|environ)\b")
PY_SAFE_ENVIRON_RE = re.compile(r"\b(?:os\s*\.\s*environ|environ)\s*(?:\[|\.\s*(?:get|setdefault)\s*\()")
PY_IN_ENVIRON_RE = re.compile(r"\bin\s+(?:os\s*\.\s*environ|environ)\b")
NODE_ENV_RE = re.compile(r"\bprocess\s*\.\s*env\b")
NODE_SAFE_ENV_RE = re.compile(r"\bprocess\s*\.\s*env\s*(?:\.|\[)")

WORKTREE_STATE_NAMES = {".worktree", ".worktree/pg"}


def parse_payload(raw: str) -> Tuple[Optional[str], Optional[str]]:
    """Return (dialect, command) or (None, None) when irrelevant/unparseable."""
    if not raw or not raw.strip():
        return None, None
    try:
        data = json.loads(raw)
    except (json.JSONDecodeError, ValueError):
        return None, None
    if not isinstance(data, dict):
        return None, None

    tool_input = data.get("tool_input")
    if isinstance(tool_input, dict) and "command" in tool_input:
        tool_name = data.get("tool_name")
        if tool_name is not None and tool_name != "Bash":
            return None, None
        cmd = tool_input.get("command")
        if isinstance(cmd, str):
            return "claude", cmd
        return None, None

    tool_call = data.get("toolCall")
    if isinstance(tool_call, dict):
        args = tool_call.get("args")
        if isinstance(args, dict) and "CommandLine" in args:
            name = tool_call.get("name")
            if name is not None and name != "run_command":
                return None, None
            cmd = args.get("CommandLine")
            if isinstance(cmd, str):
                return "antigravity", cmd
            return None, None

    return None, None


def format_deny(dialect: str, reason: str) -> str:
    if dialect == "antigravity":
        return json.dumps({"decision": "block", "reason": reason})
    return json.dumps(
        {
            "hookSpecificOutput": {
                "hookEventName": "PreToolUse",
                "permissionDecision": "deny",
                "permissionDecisionReason": reason,
            }
        }
    )


def extract_substitutions(command: str) -> List[str]:
    """Extract command strings from $(...) and `...` outside single quotes."""
    subs: List[str] = []
    i = 0
    n = len(command)
    in_single = False
    in_double = False

    while i < n:
        ch = command[i]
        if in_single:
            if ch == "'":
                in_single = False
            i += 1
            continue

        if ch == "\\" and i + 1 < n:
            i += 2
            continue

        if ch == "'" and not in_double:
            in_single = True
            i += 1
            continue

        if ch == '"':
            in_double = not in_double
            i += 1
            continue

        if ch == "$" and i + 1 < n and command[i + 1] == "(":
            start = i + 2
            if start < n and command[start] == "(":
                # Arithmetic expansion $((...)), skip.
                i += 2
                continue
            depth = 1
            j = start
            sub_single = False
            sub_double = False
            while j < n and depth > 0:
                sc = command[j]
                if sub_single:
                    if sc == "'":
                        sub_single = False
                elif sc == "\\" and j + 1 < n:
                    j += 1
                elif sc == "'" and not sub_double:
                    sub_single = True
                elif sc == '"':
                    sub_double = not sub_double
                elif not sub_double:
                    if sc == "(":
                        depth += 1
                    elif sc == ")":
                        depth -= 1
                j += 1
            if depth == 0:
                subs.append(command[start : j - 1])
                i = j
                continue

        if ch == "`":
            start = i + 1
            j = start
            while j < n:
                if command[j] == "\\" and j + 1 < n:
                    j += 2
                    continue
                if command[j] == "`":
                    break
                j += 1
            if j < n:
                subs.append(command[start:j])
                i = j + 1
                continue

        i += 1

    return subs


def split_commands(command: str) -> List[List[str]]:
    """Split a shell command string into tokenized simple commands."""
    commands: List[List[str]] = []
    tokens: List[str] = []
    buf: List[str] = []
    in_token = False
    in_single = False
    in_double = False
    i = 0
    n = len(command)

    def flush_token() -> None:
        nonlocal in_token
        if in_token:
            tokens.append("".join(buf))
            buf.clear()
            in_token = False

    def flush_command() -> None:
        flush_token()
        if tokens:
            commands.append(list(tokens))
            tokens.clear()

    while i < n:
        ch = command[i]

        if in_single:
            if ch == "'":
                in_single = False
            else:
                buf.append(ch)
            i += 1
            continue

        if in_double:
            if ch == "\\" and i + 1 < n:
                nxt = command[i + 1]
                if nxt in ('"', "\\", "$", "`", "\n"):
                    if nxt != "\n":
                        buf.append(nxt)
                else:
                    buf.append(ch)
                    buf.append(nxt)
                i += 2
                continue
            if ch == '"':
                in_double = False
            else:
                buf.append(ch)
            i += 1
            continue

        if ch == "\\" and i + 1 < n:
            if command[i + 1] != "\n":
                buf.append(command[i + 1])
                in_token = True
            i += 2
            continue

        if ch == "'":
            in_single = True
            in_token = True
            i += 1
            continue

        if ch == '"':
            in_double = True
            in_token = True
            i += 1
            continue

        if ch == "#" and not in_token:
            while i < n and command[i] != "\n":
                i += 1
            continue

        if ch in (" ", "\t", "\r"):
            flush_token()
            i += 1
            continue

        if ch in (";", "\n"):
            flush_command()
            i += 1
            continue

        if ch in ("|", "&"):
            # Keep redirections like 2>&1 or >&2 attached/skipped cleanly.
            if ch == "&" and i + 1 < n and command[i + 1] == ">":
                flush_token()
                i += 2
                continue
            if ch == "&" and in_token and buf and buf[-1] == ">":
                buf.append(ch)
                i += 1
                continue
            if i + 1 < n and command[i + 1] == ch:
                flush_command()
                i += 2
                continue
            flush_command()
            i += 1
            continue

        if ch in ("(", ")"):
            flush_command()
            i += 1
            continue

        if ch in ("<", ">"):
            # Separate redirection operator so the target path is its own token.
            if not (in_token and "".join(buf).isdigit()):
                flush_token()
            else:
                buf.clear()
                in_token = False
            if i + 1 < n and command[i + 1] == ch:
                tokens.append(ch + ch)
                i += 2
            elif i + 1 < n and command[i + 1] == "&":
                tokens.append(ch + "&")
                i += 2
            else:
                tokens.append(ch)
                i += 1
            continue

        buf.append(ch)
        in_token = True
        i += 1

    flush_command()
    return commands


def strip_redirections(tokens: List[str]) -> Tuple[List[str], List[str]]:
    """Return (command_tokens, redirected_paths)."""
    cmd_tokens: List[str] = []
    redir_paths: List[str] = []
    i = 0
    while i < len(tokens):
        tok = tokens[i]
        if tok in ("<", "<<", ">", ">>", "<&", ">&"):
            if i + 1 < len(tokens):
                redir_paths.append(tokens[i + 1])
                i += 2
                continue
            i += 1
            continue
        cmd_tokens.append(tok)
        i += 1
    return cmd_tokens, redir_paths


def check_ps(args: List[str]) -> Optional[str]:
    i = 0
    while i < len(args):
        tok = args[i]
        if tok == "--":
            break
        if tok in PS_VALUE_FLAGS:
            if tok in ("-o", "-O", "--format") and i + 1 < len(args):
                fields = {
                    part.split("=", 1)[0].strip().lower()
                    for part in re.split(r"[,\s]+", args[i + 1])
                    if part.strip()
                }
                if fields & PS_FORBIDDEN_FIELDS:
                    return (
                        "Blocked secret-leaking command (`ps -o command/cmd/args/env`). "
                        "Use `ps -o pid,etime -p <pid>` or `bin/worktree status` instead."
                    )
            i += 2
            continue

        if tok.startswith("--format="):
            fmt = tok.split("=", 1)[1]
            fields = {
                part.split("=", 1)[0].strip().lower()
                for part in re.split(r"[,\s]+", fmt)
                if part.strip()
            }
            if fields & PS_FORBIDDEN_FIELDS:
                return (
                    "Blocked secret-leaking command (`ps --format`). "
                    "Use `ps -o pid,etime -p <pid>` or `bin/worktree status` instead."
                )
            i += 1
            continue

        if tok.startswith("-o") and len(tok) > 2:
            fmt = tok[2:]
            fields = {
                part.split("=", 1)[0].strip().lower()
                for part in re.split(r"[,\s]+", fmt)
                if part.strip()
            }
            if fields & PS_FORBIDDEN_FIELDS:
                return (
                    "Blocked secret-leaking command (`ps -o command/cmd/args/env`). "
                    "Use `ps -o pid,etime -p <pid>` or `bin/worktree status` instead."
                )
            i += 1
            continue

        if tok.startswith("-") and not tok.startswith("--"):
            flags = tok[1:]
            if "f" in flags or "F" in flags or ("a" in flags and "x" in flags):
                return (
                    "Blocked secret-leaking command (`ps -ef` / full listing). "
                    "Use `ps -o pid,etime -p <pid>` or `bin/worktree status` instead."
                )
            i += 1
            continue

        if not tok.startswith("-"):
            # BSD-style option bundle (e.g., aux, ax, e, eww).
            if all(ch.isalpha() for ch in tok):
                if "e" in tok or ("a" in tok and "x" in tok) or ("u" in tok and "x" in tok):
                    return (
                        "Blocked secret-leaking command (`ps aux` / `ps e`). "
                        "Use `ps -o pid,etime -p <pid>` or `bin/worktree status` instead."
                    )
        i += 1
    return None


def check_pgrep(args: List[str]) -> Optional[str]:
    has_l = False
    has_f = False
    for tok in args:
        if tok == "--":
            break
        if tok == "--list-full":
            return (
                "Blocked secret-leaking command (`pgrep --list-full`). "
                "Use `pgrep <name>` without `-fl` or `-a`."
            )
        if tok.startswith("-") and not tok.startswith("--"):
            flags = tok[1:]
            if "a" in flags:
                return (
                    "Blocked secret-leaking command (`pgrep -a`). "
                    "Use `pgrep <name>` without `-fl` or `-a`."
                )
            if "l" in flags:
                has_l = True
            if "f" in flags:
                has_f = True
    if has_l and has_f:
        return (
            "Blocked secret-leaking command (`pgrep -fl`). "
            "Use `pgrep <name>` without `-fl` or `-a`."
        )
    return None


def check_inline_env_dump(cmd: str, args: List[str]) -> Optional[str]:
    i = 0
    while i < len(args):
        tok = args[i]
        if tok == "--":
            break
        code: Optional[str] = None
        if cmd == "ruby" and tok in ("-e", "-E") and i + 1 < len(args):
            code = args[i + 1]
            i += 2
        elif cmd == "ruby" and tok.startswith("-e") and len(tok) > 2:
            code = tok[2:]
            i += 1
        elif cmd in ("python", "python3") and tok == "-c" and i + 1 < len(args):
            code = args[i + 1]
            i += 2
        elif cmd in ("python", "python3") and tok.startswith("-c") and len(tok) > 2:
            code = tok[2:]
            i += 1
        elif cmd == "node" and tok in ("-e", "--eval", "-p", "--print") and i + 1 < len(args):
            code = args[i + 1]
            i += 2
        elif cmd == "node" and tok.startswith("--eval="):
            code = tok.split("=", 1)[1]
            i += 1
        else:
            i += 1
            continue

        if not code:
            continue

        if cmd == "ruby":
            if RUBY_ENV_TOKEN_RE.search(code):
                cleaned = RUBY_SAFE_ENV_RE.sub("", code)
                if RUBY_ENV_TOKEN_RE.search(cleaned):
                    return (
                        "Blocked inline Ruby dump of `ENV`. "
                        "Read specific keys instead, e.g. `ENV[\"PORT\"]`."
                    )
        elif cmd in ("python", "python3"):
            if PY_ENVIRON_RE.search(code):
                cleaned = PY_SAFE_ENVIRON_RE.sub("", code)
                cleaned = PY_IN_ENVIRON_RE.sub("", cleaned)
                if PY_ENVIRON_RE.search(cleaned):
                    return (
                        "Blocked inline Python dump of `os.environ`. "
                        "Read specific keys instead, e.g. `os.environ.get(\"PORT\")`."
                    )
        elif cmd == "node":
            if NODE_ENV_RE.search(code):
                cleaned = NODE_SAFE_ENV_RE.sub("", code)
                if NODE_ENV_RE.search(cleaned):
                    return (
                        "Blocked inline Node dump of `process.env`. "
                        "Read specific keys instead, e.g. `process.env.PORT`."
                    )
    return None


def parse_pg_target(args: List[str], env_vars: Dict[str, str]) -> Tuple[str, int]:
    """Return (host, port) inferred from CLI flags, connection URI, or env."""
    host = env_vars.get("PGHOST", "")
    port_str = env_vars.get("PGPORT", "")

    i = 0
    while i < len(args):
        tok = args[i]
        if tok == "--":
            break
        if tok in ("-p", "--port") and i + 1 < len(args):
            port_str = args[i + 1]
            i += 2
            continue
        if tok.startswith("--port="):
            port_str = tok.split("=", 1)[1]
            i += 1
            continue
        if tok.startswith("-p") and len(tok) > 2 and tok[2:].isdigit():
            port_str = tok[2:]
            i += 1
            continue
        if tok in ("-h", "--host") and i + 1 < len(args):
            host = args[i + 1]
            i += 2
            continue
        if tok.startswith("--host="):
            host = tok.split("=", 1)[1]
            i += 1
            continue
        if tok in ("-d", "--dbname") and i + 1 < len(args):
            val = args[i + 1]
            if PG_URI_RE.match(val):
                m_host = URI_HOST_RE.match(val)
                m_port = URI_PORT_RE.match(val)
                if m_host:
                    host = m_host.group(1)
                if m_port:
                    port_str = m_port.group(1)
            i += 2
            continue
        if PG_URI_RE.match(tok):
            m_host = URI_HOST_RE.match(tok)
            m_port = URI_PORT_RE.match(tok)
            if m_host:
                host = m_host.group(1)
            if m_port:
                port_str = m_port.group(1)
        i += 1

    try:
        port = int(port_str) if port_str else 5432
    except ValueError:
        port = 5432
    return host.lower(), port


def is_local_shared_pg(host: str, port: int) -> bool:
    if port != 5432:
        return False
    return host in LOCAL_HOSTS or host.startswith("/")


def check_dropdb(args: List[str], env_vars: Dict[str, str]) -> Optional[str]:
    if "--help" in args or "--version" in args or "-V" in args:
        return None
    if env_vars.get("ALLOW_SHARED_DB_DROP") == "1":
        return None
    host, port = parse_pg_target(args, env_vars)
    if is_local_shared_pg(host, port):
        return (
            "Blocked destructive `dropdb` against the shared PostgreSQL server (port 5432). "
            "Target your worktree port (e.g. `-p 54401`) or set `ALLOW_SHARED_DB_DROP=1` explicitly."
        )
    return None


def check_psql(args: List[str], env_vars: Dict[str, str]) -> Optional[str]:
    if "--help" in args or "--version" in args or "-V" in args:
        return None
    if env_vars.get("ALLOW_SHARED_DB_DROP") == "1":
        return None

    sql_fragments: List[str] = []
    i = 0
    while i < len(args):
        tok = args[i]
        if tok == "--":
            break
        if tok in ("-c", "--command") and i + 1 < len(args):
            sql_fragments.append(args[i + 1])
            i += 2
            continue
        if tok.startswith("--command="):
            sql_fragments.append(tok.split("=", 1)[1])
            i += 1
            continue
        if tok.startswith("-c") and len(tok) > 2:
            sql_fragments.append(tok[2:])
            i += 1
            continue
        i += 1

    if not any(DROP_DB_SQL_RE.search(sql) for sql in sql_fragments):
        return None

    host, port = parse_pg_target(args, env_vars)
    if is_local_shared_pg(host, port):
        return (
            "Blocked destructive `DROP DATABASE` against the shared PostgreSQL server (port 5432). "
            "Target your worktree port (e.g. `-p 54401`) or set `ALLOW_SHARED_DB_DROP=1` explicitly."
        )
    return None


def normalize_path_token(path: str) -> str:
    cleaned = path.strip()
    while cleaned.startswith("./"):
        cleaned = cleaned[2:]
    cleaned = cleaned.rstrip("/")
    return cleaned


def is_protected_worktree_path(raw_path: str) -> bool:
    norm = normalize_path_token(raw_path)
    if not norm:
        return False

    if norm in WORKTREE_STATE_NAMES:
        return True
    if norm.endswith("/.worktree") or norm.endswith("/.worktree/pg"):
        return True
    if norm.startswith(".worktree/pg/") or "/.worktree/pg/" in norm:
        return True

    # Detect linked Git worktree roots on disk via their `.git` gitdir file.
    git_marker = os.path.join(raw_path, ".git")
    if os.path.isfile(git_marker):
        try:
            with open(git_marker, "r", encoding="utf-8", errors="ignore") as handle:
                first_line = handle.readline().strip()
            if first_line.startswith("gitdir:") and "/worktrees/" in first_line:
                return True
        except OSError:
            return False
    return False


def check_destructive_fs(cmd: str, args: List[str]) -> Optional[str]:
    positional: List[str] = []
    after_double_dash = False
    for tok in args:
        if not after_double_dash and tok == "--":
            after_double_dash = True
            continue
        if not after_double_dash and tok.startswith("-") and tok != "-":
            continue
        positional.append(tok)

    targets = positional[:-1] if cmd == "mv" and len(positional) >= 2 else positional
    for target in targets:
        if is_protected_worktree_path(target):
            return (
                f"Blocked raw `{cmd}` on protected worktree path `{target}`. "
                "Use `bin/worktree down --remove` to tear down worktrees safely."
            )
    return None


def inspect_simple_command(
    tokens: List[str],
    exported_env: Dict[str, str],
    depth: int = 0,
) -> Optional[str]:
    if depth > 4 or not tokens:
        return None

    cmd_tokens, redir_paths = strip_redirections(tokens)
    if not cmd_tokens:
        return None

    # Parse leading VAR=VAL assignments.
    local_env = dict(exported_env)
    idx = 0
    while idx < len(cmd_tokens):
        m = ASSIGNMENT_RE.match(cmd_tokens[idx])
        if not m:
            break
        local_env[cmd_tokens[idx].split("=", 1)[0]] = m.group(1)
        idx += 1

    if idx >= len(cmd_tokens):
        return None

    cmd_raw = cmd_tokens[idx]
    cmd = os.path.basename(cmd_raw)
    args = cmd_tokens[idx + 1 :]

    # Skip pure message printers (substitutions are inspected separately).
    if cmd in SAFE_MESSAGE_COMMANDS:
        return None

    # Check /proc/<pid>/{environ,cmdline} across arguments and redirections.
    for tok in args + redir_paths:
        if PROC_SECRET_RE.search(tok):
            return (
                "Blocked access to `/proc/<pid>/environ` or `/proc/<pid>/cmdline` "
                "to prevent leaking secrets or command-line arguments."
            )

    # Unwrap wrapper commands like sudo, command, exec, nohup, time, nice.
    if cmd in WRAPPER_COMMANDS:
        next_idx = 0
        while next_idx < len(args) and args[next_idx].startswith("-"):
            if args[next_idx] == "--":
                next_idx += 1
                break
            next_idx += 1
        return inspect_simple_command(args[next_idx:], local_env, depth + 1)

    # Unwrap `env` when used to invoke a command; block bare `env` dumps.
    if cmd == "env":
        env_idx = 0
        while env_idx < len(args):
            tok = args[env_idx]
            if tok == "--":
                env_idx += 1
                break
            if tok in ("-u", "--unset", "-C", "--chdir", "-S", "--split-string"):
                env_idx += 2
                continue
            if tok.startswith("-") and tok != "-":
                env_idx += 1
                continue
            if ASSIGNMENT_RE.match(tok):
                key, val = tok.split("=", 1)
                local_env[key] = val
                env_idx += 1
                continue
            break
        if env_idx >= len(args):
            return (
                "Blocked bare `env` dump. Use `printenv <VAR>` for a single variable "
                "or `env VAR=1 <command>` to scope an override."
            )
        return inspect_simple_command(args[env_idx:], local_env, depth + 1)

    # Recursively inspect shell `-c "..."` strings.
    if cmd in SHELL_INTERPRETERS:
        for i, tok in enumerate(args):
            if tok == "-c" and i + 1 < len(args):
                return inspect_command(args[i + 1], exported_env, depth + 1)
            if tok.startswith("-") and not tok.startswith("--") and "c" in tok[1:]:
                if i + 1 < len(args):
                    return inspect_command(args[i + 1], exported_env, depth + 1)

    if cmd == "ps":
        return check_ps(args)
    if cmd == "pgrep":
        return check_pgrep(args)
    if cmd == "printenv":
        names = [t for t in args if not t.startswith("-") and t != "--"]
        if not names:
            return "Blocked bare `printenv`. Pass a specific variable name, e.g. `printenv PORT`."
        return None
    if cmd == "export":
        has_print_flag = any(
            t in ("-p", "-f", "--print") or (t.startswith("-") and not t.startswith("--") and "p" in t[1:])
            for t in args
        )
        non_flags = [t for t in args if not t.startswith("-") and t != "--"]
        if has_print_flag or not non_flags:
            return "Blocked bare `export` / `export -p`. Export a named variable instead, e.g. `export FOO=1`."
        for item in non_flags:
            m = ASSIGNMENT_RE.match(item)
            if m:
                exported_env[item.split("=", 1)[0]] = m.group(1)
        return None
    if cmd == "set":
        if not args:
            return "Blocked bare `set` dump. Pass shell options explicitly, e.g. `set -euo pipefail`."
        return None
    if cmd in ("declare", "typeset"):
        has_p = any(t.startswith("-") and not t.startswith("--") and "p" in t[1:] for t in args)
        has_x = any(t.startswith("-") and not t.startswith("--") and "x" in t[1:] for t in args)
        has_assignment = any(ASSIGNMENT_RE.match(t) for t in args if not t.startswith("-"))
        if has_p or (has_x and not has_assignment):
            return "Blocked `declare -p` / `declare -x` dump. Avoid printing shell variables."
        return None
    if cmd == "compgen":
        for i, tok in enumerate(args):
            if tok.startswith("-") and not tok.startswith("--") and any(c in tok[1:] for c in ("e", "v")):
                return "Blocked `compgen -e` / `compgen -v` environment listing."
            if tok == "-A" and i + 1 < len(args) and args[i + 1] in ("export", "variable"):
                return "Blocked `compgen -A export/variable` environment listing."
        return None
    if cmd in ("top", "htop"):
        if any(t in ("-h", "--help", "-v", "-V", "--version") for t in args):
            return None
        return f"Blocked `{cmd}` process viewer to avoid leaking command lines."
    if cmd in ("ruby", "python", "python3", "node"):
        return check_inline_env_dump(cmd, args)
    if cmd == "dropdb":
        return check_dropdb(args, local_env)
    if cmd == "psql":
        return check_psql(args, local_env)
    if cmd in ("rm", "rmdir", "mv", "trash"):
        return check_destructive_fs(cmd, args)

    return None


def inspect_command(
    command: str,
    exported_env: Optional[Dict[str, str]] = None,
    depth: int = 0,
) -> Optional[str]:
    if depth > 4:
        return None

    env_state = dict(exported_env or {})

    for sub in extract_substitutions(command):
        reason = inspect_command(sub, env_state, depth + 1)
        if reason:
            return reason

    for tokens in split_commands(command):
        reason = inspect_simple_command(tokens, env_state, depth)
        if reason:
            return reason

    return None


def main() -> int:
    raw = sys.stdin.read()
    dialect, command = parse_payload(raw)
    if dialect is None or command is None:
        print("{}")
        return 0

    reason = inspect_command(command)
    if reason:
        print(format_deny(dialect, reason))
    else:
        print("{}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
