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
import shlex
import sys
from typing import Dict, List, Optional, Tuple
from urllib.parse import parse_qs, urlparse

ASSIGNMENT_RE = re.compile(r"^[A-Za-z_][A-Za-z0-9_]*=(.*)$", re.DOTALL)
PROC_SECRET_RE = re.compile(r"/proc/(?:\d+|self|thread-self)/(?:environ|cmdline)(?:\b|$)")
SQL_COMMENT_RE = re.compile(r"/\*.*?\*/|--[^\n]*", re.DOTALL)
DROP_DB_SQL_RE = re.compile(r"\bDROP\s+DATABASE\b", re.IGNORECASE)
PG_URI_RE = re.compile(r"^postgres(?:ql)?://", re.IGNORECASE)
CONNINFO_KV_RE = re.compile(r"\b(host|hostaddr|port)\s*=\s*([^\s'\"]+|'[^']*'|\"[^\"]*\")", re.IGNORECASE)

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
WRAPPER_VALUE_FLAGS = {
    "sudo": {"-u", "-g", "-C", "-D", "-h", "-p", "-r", "-t", "-U", "--user", "--group", "--chdir", "--host", "--prompt", "--role", "--type", "--other-user"},
    "nice": {"-n", "--adjustment"},
    "time": {"-f", "-o", "--format", "--output"},
}
SAFE_MESSAGE_COMMANDS = {"echo", "printf"}
SHELL_INTERPRETERS = {"sh", "bash", "zsh", "dash", "ksh"}
LOCAL_HOSTS = {"", "localhost", "127.0.0.1", "0.0.0.0", "::1"}

# Ruby/Python/Node/Perl/Awk patterns that allow single-key lookups but block full env dumps.
RUBY_ENV_TOKEN_RE = re.compile(r"\bENV\b")
RUBY_SAFE_ENV_RE = re.compile(
    r"\bENV\s*(?:\[|\.\s*(?:fetch|key\?|has_key\?|include\?|member\?|values_at)\s*[\(\s'\"]|\.\s*\[\s*)"
)
PY_ENVIRON_RE = re.compile(r"\b(?:os\s*\.\s*environ|environ)\b")
PY_SAFE_ENVIRON_RE = re.compile(r"\b(?:os\s*\.\s*environ|environ)\s*(?:\[|\.\s*(?:get|setdefault)\s*\()")
PY_IN_ENVIRON_RE = re.compile(r"\bin\s+(?:os\s*\.\s*environ|environ)\b")
NODE_ENV_RE = re.compile(r"\bprocess\s*\.\s*env\b")
NODE_SAFE_ENV_RE = re.compile(r"\bprocess\s*\.\s*env\s*(?:\.|\[)")
PERL_ENV_RE = re.compile(r"%ENV\b|\\ENV\b|values\s*%ENV|keys\s*%ENV")
AWK_ENVIRON_RE = re.compile(r"\bENVIRON\b")
AWK_SAFE_ENVIRON_RE = re.compile(r"\bENVIRON\s*\[")
BACKTICK_CMD_RE = re.compile(r"`([^`]+)`")
SHUTIL_RMTREE_RE = re.compile(r"\bshutil\s*\.\s*rmtree\s*\(\s*(['\"])([^'\"]+)\1")

WORKTREE_STATE_NAMES = {".worktree", ".worktree/pg", ".worktree/redis", ".worktree/env"}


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


def strip_redirections(tokens: List[str]) -> Tuple[List[str], List[str], List[str]]:
    """Return (command_tokens, redirected_paths, here_strings)."""
    cmd_tokens: List[str] = []
    redir_paths: List[str] = []
    here_strings: List[str] = []
    i = 0
    while i < len(tokens):
        tok = tokens[i]
        if tok == "<<<":
            if i + 1 < len(tokens):
                here_strings.append(tokens[i + 1])
                i += 2
                continue
            i += 1
            continue
        if tok in ("<", "<<", ">", ">>", "<&", ">&"):
            if i + 1 < len(tokens):
                redir_paths.append(tokens[i + 1])
                i += 2
                continue
            i += 1
            continue
        cmd_tokens.append(tok)
        i += 1
    return cmd_tokens, redir_paths, here_strings


def parse_ps_fields(fmt: str) -> set[str]:
    return {
        part.split("=", 1)[0].strip().lower()
        for part in re.split(r"[,\s]+", fmt.lstrip("="))
        if part.strip()
    }


def check_ps(args: List[str]) -> Optional[str]:
    i = 0
    has_a = False
    has_x = False
    while i < len(args):
        tok = args[i]
        if tok == "--":
            break
        if tok in PS_VALUE_FLAGS:
            if tok in ("-o", "-O", "--format") and i + 1 < len(args):
                if parse_ps_fields(args[i + 1]) & PS_FORBIDDEN_FIELDS:
                    return (
                        "Blocked secret-leaking command (`ps -o command/cmd/args/env`). "
                        "Use `ps -o pid,etime -p <pid>` or `bin/worktree status` instead."
                    )
            i += 2
            continue

        if tok.startswith("--format="):
            if parse_ps_fields(tok.split("=", 1)[1]) & PS_FORBIDDEN_FIELDS:
                return (
                    "Blocked secret-leaking command (`ps --format`). "
                    "Use `ps -o pid,etime -p <pid>` or `bin/worktree status` instead."
                )
            i += 1
            continue

        if tok.startswith("-") and not tok.startswith("--"):
            flags = tok[1:]
            # Handle combined flags ending in -o / -O, such as `-eo pid,command` or `-Ao pid,args`.
            if "o" in flags or "O" in flags:
                o_pos = flags.find("o") if "o" in flags else flags.find("O")
                prefix = flags[:o_pos]
                inline_fmt = flags[o_pos + 1 :]
                if "f" in prefix or "F" in prefix or ("a" in prefix and "x" in prefix):
                    return (
                        "Blocked secret-leaking command (`ps -ef` / full listing). "
                        "Use `ps -o pid,etime -p <pid>` or `bin/worktree status` instead."
                    )
                if "a" in prefix:
                    has_a = True
                if "x" in prefix:
                    has_x = True
                if inline_fmt:
                    if parse_ps_fields(inline_fmt) & PS_FORBIDDEN_FIELDS:
                        return (
                            "Blocked secret-leaking command (`ps -o command/cmd/args/env`). "
                            "Use `ps -o pid,etime -p <pid>` or `bin/worktree status` instead."
                        )
                    i += 1
                elif i + 1 < len(args):
                    if parse_ps_fields(args[i + 1]) & PS_FORBIDDEN_FIELDS:
                        return (
                            "Blocked secret-leaking command (`ps -o command/cmd/args/env`). "
                            "Use `ps -o pid,etime -p <pid>` or `bin/worktree status` instead."
                        )
                    i += 2
                else:
                    i += 1
                continue

            if "f" in flags or "F" in flags:
                return (
                    "Blocked secret-leaking command (`ps -ef` / full listing). "
                    "Use `ps -o pid,etime -p <pid>` or `bin/worktree status` instead."
                )
            if "a" in flags:
                has_a = True
            if "x" in flags:
                has_x = True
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
                if "a" in tok:
                    has_a = True
                if "x" in tok:
                    has_x = True
        i += 1

    if has_a and has_x:
        return (
            "Blocked secret-leaking command (`ps -a -x` / full listing). "
            "Use `ps -o pid,etime -p <pid>` or `bin/worktree status` instead."
        )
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


def check_inline_env_dump(cmd: str, args: List[str], exported_env: Dict[str, str], depth: int) -> Optional[str]:
    i = 0
    while i < len(args):
        tok = args[i]
        if tok == "--":
            break
        code: Optional[str] = None
        if cmd in ("ruby", "perl") and tok in ("-e", "-E") and i + 1 < len(args):
            code = args[i + 1]
            i += 2
        elif cmd in ("ruby", "perl") and tok.startswith("-e") and len(tok) > 2:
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
        elif cmd == "awk":
            if tok in ("-F", "-v", "-f", "--field-separator", "--assign", "--file") and i + 1 < len(args):
                if tok in ("-f", "--file"):
                    # External awk script file; skip positional filename inspection.
                    return None
                i += 2
                continue
            if not tok.startswith("-"):
                code = tok
                # Only inspect the first positional program argument, not input filenames.
                i = len(args)
            else:
                i += 1
                continue
        else:
            i += 1
            continue

        if not code:
            continue

        if cmd in ("ruby", "perl"):
            stripped_code = re.sub(r"\"(?:\\.|[^\"\\])*\"|'(?:\\.|[^'\\])*'", "", code)
            for backtick_cmd in BACKTICK_CMD_RE.findall(stripped_code):
                reason = inspect_command(backtick_cmd, exported_env, depth + 1)
                if reason:
                    return reason

        if cmd == "ruby":
            if RUBY_ENV_TOKEN_RE.search(code):
                cleaned = RUBY_SAFE_ENV_RE.sub("", code)
                if RUBY_ENV_TOKEN_RE.search(cleaned):
                    return (
                        "Blocked inline Ruby dump of `ENV`. "
                        "Read specific keys instead, e.g. `ENV[\"PORT\"]`."
                    )
        elif cmd == "perl":
            if PERL_ENV_RE.search(code):
                return "Blocked inline Perl dump of `%ENV`. Read specific keys instead, e.g. `$ENV{PORT}`."
        elif cmd == "awk":
            if AWK_ENVIRON_RE.search(code):
                cleaned = AWK_SAFE_ENVIRON_RE.sub("", code)
                if AWK_ENVIRON_RE.search(cleaned):
                    return "Blocked `awk` dump of `ENVIRON`. Read specific keys instead, e.g. `ENVIRON[\"PORT\"]`."
        elif cmd in ("python", "python3"):
            for match in SHUTIL_RMTREE_RE.finditer(code):
                if is_protected_worktree_path(match.group(2)):
                    return (
                        f"Blocked `shutil.rmtree` on protected worktree path `{match.group(2)}`. "
                        "Use `bin/worktree down --remove` to tear down worktrees safely."
                    )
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


def apply_pg_uri(uri_str: str, host: str, port_str: str) -> Tuple[str, str]:
    try:
        parsed = urlparse(uri_str)
    except ValueError:
        return host, port_str
    query = parse_qs(parsed.query)
    if "hostaddr" in query and query["hostaddr"]:
        host = query["hostaddr"][0]
    elif "host" in query and query["host"]:
        host = query["host"][0]
    elif parsed.hostname:
        host = parsed.hostname
    if "port" in query and query["port"]:
        port_str = query["port"][0]
    elif parsed.port is not None:
        port_str = str(parsed.port)
    return host, port_str


def apply_pg_conninfo(conninfo: str, host: str, port_str: str) -> Tuple[str, str]:
    hostaddr = ""
    for key, raw_val in CONNINFO_KV_RE.findall(conninfo):
        val = raw_val.strip("'\"")
        k = key.lower()
        if k == "hostaddr":
            hostaddr = val
        elif k == "host":
            host = val
        elif k == "port":
            port_str = val
    return (hostaddr or host), port_str


def configured_shared_pg_port() -> int:
    cfg_path = os.path.join(os.getcwd(), "config", "worktree.yml")
    if not os.path.isfile(cfg_path):
        return 5432
    try:
        with open(cfg_path, "r", encoding="utf-8", errors="ignore") as handle:
            in_postgres = False
            for line in handle:
                if re.match(r"^postgres\s*:", line):
                    in_postgres = True
                elif re.match(r"^[A-Za-z_]", line):
                    in_postgres = False
                elif in_postgres:
                    m = re.match(r"^\s+shared_port\s*:\s*(\d+)", line)
                    if m:
                        return int(m.group(1))
    except (OSError, ValueError):
        return 5432
    return 5432


PSQL_IGNORED_VALUE_FLAGS = {
    "-c",
    "--command",
    "-f",
    "--file",
    "-U",
    "--username",
    "-v",
    "--variable",
    "--set",
    "-o",
    "--output",
    "-L",
    "--log-file",
    "-P",
    "--pset",
    "-F",
    "--field-separator",
    "-R",
    "--record-separator",
    "-T",
    "--table-attr",
}


def parse_pg_target(args: List[str], env_vars: Dict[str, str]) -> Tuple[str, int]:
    """Return (host, port) inferred from CLI flags, connection URI, conninfo, or env."""
    host = env_vars.get("PGHOST", "")
    hostaddr = env_vars.get("PGHOSTADDR", "")
    port_str = env_vars.get("PGPORT", "")

    i = 0
    while i < len(args):
        tok = args[i]
        if tok == "--":
            i += 1
            continue
        if tok in PSQL_IGNORED_VALUE_FLAGS and i + 1 < len(args):
            i += 2
            continue
        if tok.startswith(("--command=", "--file=", "--username=", "--variable=", "--set=", "--output=")):
            i += 1
            continue
        if tok.startswith(("-c", "-f", "-U", "-v", "-o")) and len(tok) > 2:
            i += 1
            continue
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
                host, port_str = apply_pg_uri(val, host, port_str)
            elif "=" in val:
                host, port_str = apply_pg_conninfo(val, host, port_str)
            i += 2
            continue
        if tok.startswith("--dbname="):
            val = tok.split("=", 1)[1]
            if PG_URI_RE.match(val):
                host, port_str = apply_pg_uri(val, host, port_str)
            elif "=" in val:
                host, port_str = apply_pg_conninfo(val, host, port_str)
            i += 1
            continue
        if PG_URI_RE.match(tok):
            host, port_str = apply_pg_uri(tok, host, port_str)
        elif "=" in tok and CONNINFO_KV_RE.search(tok):
            host, port_str = apply_pg_conninfo(tok, host, port_str)
        i += 1

    try:
        port = int(port_str) if port_str else 5432
    except ValueError:
        port = 5432
    # libpq gives PGHOSTADDR precedence over -h / PGHOST when set.
    effective_host = hostaddr or host
    return effective_host.lower().strip("[]"), port


def is_local_shared_pg(host: str, port: int) -> bool:
    if port != configured_shared_pg_port():
        return False
    return host in LOCAL_HOSTS or host.startswith("/") or bool(re.match(r"^127\.\d{1,3}\.\d{1,3}\.\d{1,3}$", host))


def strip_sql_comments_outside_quotes(sql: str) -> str:
    """Remove /*...*/ and --... comments without stripping literals inside single quotes."""
    out: List[str] = []
    i = 0
    n = len(sql)
    while i < n:
        ch = sql[i]
        if ch == "'":
            out.append("'")
            i += 1
            while i < n:
                out.append(sql[i])
                if sql[i] == "'":
                    if i + 1 < n and sql[i + 1] == "'":
                        out.append("'")
                        i += 2
                        continue
                    i += 1
                    break
                i += 1
            continue
        if ch == "-" and i + 1 < n and sql[i + 1] == "-":
            while i < n and sql[i] != "\n":
                i += 1
            out.append(" ")
            continue
        if ch == "/" and i + 1 < n and sql[i + 1] == "*":
            i += 2
            while i + 1 < n and not (sql[i] == "*" and sql[i + 1] == "/"):
                i += 1
            i += 2
            out.append(" ")
            continue
        out.append(ch)
        i += 1
    return "".join(out)


def sql_contains_drop_db(sql: str) -> bool:
    stripped = strip_sql_comments_outside_quotes(sql)
    return bool(DROP_DB_SQL_RE.search(stripped))


def check_dropdb(args: List[str], env_vars: Dict[str, str]) -> Optional[str]:
    if "--help" in args or "--version" in args or "-V" in args:
        return None
    if env_vars.get("ALLOW_SHARED_DB_DROP") == "1":
        return None
    host, port = parse_pg_target(args, env_vars)
    if is_local_shared_pg(host, port):
        return (
            f"Blocked destructive `dropdb` against the shared PostgreSQL server (port {port}). "
            "Target your worktree port (e.g. `-p 54401`) or set `ALLOW_SHARED_DB_DROP=1` explicitly."
        )
    return None


def check_psql(
    args: List[str],
    env_vars: Dict[str, str],
    here_strings: Optional[List[str]] = None,
    piped_sql: bool = False,
) -> Optional[str]:
    if "--help" in args or "--version" in args or "-V" in args:
        return None
    if env_vars.get("ALLOW_SHARED_DB_DROP") == "1":
        return None

    sql_fragments: List[str] = list(here_strings or [])
    sql_files: List[str] = []
    i = 0
    while i < len(args):
        tok = args[i]
        if tok == "--":
            i += 1
            continue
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
        if tok in ("-f", "--file") and i + 1 < len(args):
            sql_files.append(args[i + 1])
            i += 2
            continue
        if tok.startswith("--file="):
            sql_files.append(tok.split("=", 1)[1])
            i += 1
            continue
        i += 1

    for path in sql_files:
        if path != "-" and os.path.isfile(path):
            try:
                with open(path, "r", encoding="utf-8", errors="ignore") as handle:
                    sql_fragments.append(handle.read(65536))
            except OSError:
                continue

    has_explicit_command = False
    for i, tok in enumerate(args):
        if tok in ("-c", "--command") or tok.startswith("--command=") or (tok.startswith("-c") and len(tok) > 2):
            has_explicit_command = True
            break

    reads_stdin_file = "-" in sql_files
    use_piped_sql = piped_sql and (not has_explicit_command or reads_stdin_file)
    has_drop_sql = use_piped_sql or any(sql_contains_drop_db(sql) for sql in sql_fragments)
    if not has_drop_sql:
        return None

    host, port = parse_pg_target(args, env_vars)
    if is_local_shared_pg(host, port):
        return (
            f"Blocked destructive `DROP DATABASE` against the shared PostgreSQL server (port {port}). "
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
    if any(norm.endswith(f"/{name}") for name in WORKTREE_STATE_NAMES):
        return True
    if norm.startswith((".worktree/pg/", ".worktree/redis/")) or "/.worktree/pg/" in norm or "/.worktree/redis/" in norm:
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
    if cmd == "find":
        if "-delete" in args:
            # Only inspect leading root path arguments before the first flag/expression token.
            roots: List[str] = []
            for tok in args:
                if tok.startswith("-") or tok in ("!", "(", ")"):
                    break
                roots.append(tok)
            has_worktree_prune = "-prune" in args and any(".worktree" in tok for tok in args)
            for target in roots:
                if has_worktree_prune and normalize_path_token(target) in ("", "."):
                    continue
                if is_protected_worktree_path(target):
                    return (
                        f"Blocked `find -delete` on protected worktree path `{target}`. "
                        "Use `bin/worktree down --remove` to tear down worktrees safely."
                    )
        return None

    positional: List[str] = []
    after_double_dash = False
    for tok in args:
        if not after_double_dash and tok == "--":
            after_double_dash = True
            continue
        if not after_double_dash and tok.startswith("-") and tok != "-":
            continue
        positional.append(tok)

    # Check both source and destination for `mv` (e.g. `mv /tmp/x .worktree`).
    for target in positional:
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
    piped_sql: bool = False,
) -> Optional[str]:
    if depth > 4 or not tokens:
        return None

    cmd_tokens, redir_paths, here_strings = strip_redirections(tokens)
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
        value_flags = WRAPPER_VALUE_FLAGS.get(cmd, set())
        next_idx = 0
        while next_idx < len(args) and args[next_idx].startswith("-"):
            tok = args[next_idx]
            if tok == "--":
                next_idx += 1
                break
            if tok in value_flags and next_idx + 1 < len(args):
                next_idx += 2
                continue
            next_idx += 1
        return inspect_simple_command(args[next_idx:], local_env, depth + 1, piped_sql=piped_sql)

    # Unwrap `env` when used to invoke a command; block bare `env` dumps.
    if cmd == "env":
        expanded_args = list(args)
        env_idx = 0
        while env_idx < len(expanded_args):
            tok = expanded_args[env_idx]
            if tok == "--":
                env_idx += 1
                break
            if tok in ("-S", "--split-string") and env_idx + 1 < len(expanded_args):
                payload = expanded_args[env_idx + 1]
                try:
                    split_tokens = shlex.split(payload)
                except ValueError:
                    split_tokens = payload.split()
                expanded_args = expanded_args[:env_idx] + split_tokens + expanded_args[env_idx + 2 :]
                continue
            if tok.startswith("--split-string=") or (tok.startswith("-S") and len(tok) > 2):
                payload = tok.split("=", 1)[1] if tok.startswith("--split-string=") else tok[2:]
                try:
                    split_tokens = shlex.split(payload)
                except ValueError:
                    split_tokens = payload.split()
                expanded_args = expanded_args[:env_idx] + split_tokens + expanded_args[env_idx + 1 :]
                continue
            if tok in ("-u", "--unset", "-C", "--chdir"):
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
        if env_idx >= len(expanded_args):
            return (
                "Blocked bare `env` dump. Use `printenv <VAR>` for a single variable "
                "or `env VAR=1 <command>` to scope an override."
            )
        return inspect_simple_command(expanded_args[env_idx:], local_env, depth + 1, piped_sql=piped_sql)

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
    if cmd in ("ruby", "perl", "python", "python3", "node", "awk"):
        return check_inline_env_dump(cmd, args, local_env, depth)
    if cmd == "dropdb":
        return check_dropdb(args, local_env)
    if cmd == "psql":
        return check_psql(args, local_env, here_strings=here_strings, piped_sql=piped_sql)
    if cmd in ("rm", "rmdir", "mv", "trash", "find"):
        return check_destructive_fs(cmd, args)

    return None


def split_pipelines(command: str) -> List[List[List[str]]]:
    """Split a shell command into pipelines of simple tokenized commands."""
    pipelines: List[List[List[str]]] = []
    current_pipeline: List[List[str]] = []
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
            current_pipeline.append(list(tokens))
            tokens.clear()

    def flush_pipeline() -> None:
        flush_command()
        if current_pipeline:
            pipelines.append(list(current_pipeline))
            current_pipeline.clear()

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
            flush_pipeline()
            i += 1
            continue
        if ch == "|" and (i + 1 >= n or command[i + 1] != "|"):
            flush_command()
            # Handle bash/zsh `|&` (pipe stdout+stderr) as a pipe, not a command separator.
            i += 2 if i + 1 < n and command[i + 1] == "&" else 1
            continue
        if ch in ("|", "&"):
            if ch == "&" and i + 1 < n and command[i + 1] == ">":
                flush_token()
                i += 2
                continue
            if ch == "&" and in_token and buf and buf[-1] == ">":
                buf.append(ch)
                i += 1
                continue
            if i + 1 < n and command[i + 1] == ch:
                flush_pipeline()
                i += 2
                continue
            flush_pipeline()
            i += 1
            continue
        if ch in ("(", ")"):
            # Keep subshell parens inside a pipeline stage so `echo DROP DATABASE | (psql)` stays linked.
            flush_token()
            i += 1
            continue
        if ch in ("<", ">"):
            if not (in_token and "".join(buf).isdigit()):
                flush_token()
            else:
                buf.clear()
                in_token = False
            if i + 1 < n and command[i + 1] == ch:
                if ch == "<" and i + 2 < n and command[i + 2] == "<":
                    tokens.append("<<<")
                    i += 3
                else:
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

    flush_pipeline()
    return pipelines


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

    for pipeline in split_pipelines(command):
        upstream_has_drop = False
        for stage_idx, tokens in enumerate(pipeline):
            piped_sql = stage_idx > 0 and upstream_has_drop
            reason = inspect_simple_command(tokens, env_state, depth, piped_sql=piped_sql)
            if reason:
                return reason
            if sql_contains_drop_db(" ".join(tokens)):
                upstream_has_drop = True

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
