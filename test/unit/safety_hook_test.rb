# frozen_string_literal: true

require "json"
require "minitest/autorun"
require "open3"

class SafetyHookTest < Minitest::Test
  HOOK_PATH = File.expand_path("../../skills/yardwork/hooks/yardwork_safety_hook.py", __dir__)

  DENIED_COMMANDS = [
    "ps aux",
    "ps -ef",
    "ps e",
    "ps -o pid,command -p 123",
    "ps -o cmd -p 123",
    "ps -o args -p 123",
    "ps -o env -p 123",
    "pgrep -fl postgres",
    "pgrep -a postgres",
    "env",
    "printenv",
    "export -p",
    "export",
    "set",
    "declare -p",
    "declare -x",
    "compgen -e",
    "compgen -v",
    "top",
    "htop",
    "ruby -e 'p ENV'",
    "python3 -c 'print(os.environ)'",
    "node -e 'console.log(process.env)'",
    "cat /proc/1/environ",
    "cat /proc/self/cmdline",
    "dropdb mydb",
    "dropdb -h 127.0.0.1 -p 5432 mydb",
    "dropdb \"postgresql://user:pass@[::1]:5432/mydb\"",
    "psql \"postgresql://user:pass@[::1]:5432/postgres\" -c \"DROP DATABASE foo\"",
    "PGHOST=remote psql --dbname=postgresql://127.0.0.1:5432/postgres -c \"DROP DATABASE foo\"",
    "PGHOST=remote psql \"host=127.0.0.1 port=5432\" -c \"DROP DATABASE foo\"",
    "psql \"postgresql://user@remote:5432/postgres?hostaddr=127.0.0.1\" -c \"DROP DATABASE foo\"",
    "echo \"DROP DATABASE foo\" | psql -h 127.0.0.1 -p 5432",
    "psql \"postgresql://localhost:5432/postgres\" <<< \"DROP DATABASE foo;\"",
    "psql -p 5432 -- -c \"DROP DATABASE foo\"",
    "psql -c \"DROP /*c*/ DATABASE foo\"",
    "psql -c \"DROP DATABASE foo\"",
    "psql -h localhost -p 5432 -c \"DROP DATABASE IF EXISTS foo\"",
    "env -S \"dropdb mydb\" echo ok",
    "env -S \"ps aux\" true",
    "env -S \"rm -rf\" .worktree/pg",
    "env -S \"ps\" aux",
    "env --split-string=\"rm -rf\" .worktree/pg",
    "psql -c \"DROP DATABASE foo; -- host=example.com\"",
    "psql -c \"DROP DATABASE foo; /* port=54401 */\"",
    "psql -v port=54401 -c \"DROP DATABASE foo;\"",
    "PGHOSTADDR=127.0.0.1 psql -h remote.db -c \"DROP DATABASE foo;\"",
    "echo \"DROP DATABASE foo;\" |& psql",
    "echo \"DROP DATABASE foo;\" | (psql)",
    "psql -c \"SELECT '--'; DROP DATABASE foo;\"",
    "ps -o=command",
    "sudo -u root ps aux",
    "sudo -u postgres dropdb mydb",
    "nice -n 10 ps aux",
    "ps -eo pid,command",
    "ps -Ao pid,args",
    "ps -a -x",
    "ps -o pid,comm -a -x",
    "perl -e 'print %ENV'",
    "awk 'BEGIN { for (k in ENVIRON) print k }'",
    "ruby -e 'puts `ps aux`'",
    "rm -rf .worktree",
    "rm -rf .worktree/pg",
    "rm -rf .worktree/env",
    "rm -rf .worktree/redis",
    "mv .worktree /tmp/backup",
    "mv /tmp/x .worktree",
    "find .worktree -delete",
    "python3 -c \"import shutil; shutil.rmtree('.worktree')\"",
    "trash .worktree/pg",
    "echo ok && ps aux",
    "echo $(printenv)"
  ].freeze

  ALLOWED_COMMANDS = [
    "ps -o pid,etime -p 123",
    "pgrep postgres",
    "printenv PATH",
    "env FOO=1 echo hi",
    "export FOO=1",
    "set -euo pipefail",
    "ruby -e 'puts ENV[\"PORT\"]'",
    "python3 -c 'import os; print(os.environ.get(\"PORT\"))'",
    "node -e 'console.log(process.env.PORT)'",
    "dropdb -h 127.0.0.1 -p 54401 mydb",
    "ALLOW_SHARED_DB_DROP=1 dropdb mydb",
    "ALLOW_SHARED_DB_DROP=1 psql -c \"DROP DATABASE foo\"",
    "psql -h 127.0.0.1 -p 54401 -c \"DROP DATABASE foo\"",
    "rm -rf tmp/cache",
    "rm -rf .worktree/tmp",
    "git commit -m \"DROP DATABASE docs\" && psql -h 127.0.0.1 -p 5432 -c \"SELECT 1\"",
    "echo \"note: DROP DATABASE\" | psql -p 5432 -c \"SELECT 1;\"",
    "psql -p 54401 -c \"DROP DATABASE foo; /* port=5432 */\"",
    "env -S \"PGPORT=54401\" dropdb mydb",
    "awk '{print $1}' ENVIRON.txt",
    "ruby -e 'puts \"never run `rm -rf .worktree/pg`\"'",
    "ruby -e 'puts \"hint: `ps aux`\"'",
    "find . -path \"./.worktree\" -prune -o -name \"*.tmp\" -delete",
    "echo \"never run ps aux\"",
    "echo \"never inspect /proc/1/environ\"",
    "git commit -m \"avoid ps aux and dropdb mydb\"",
    "lsof -i :54401"
  ].freeze

  def run_claude_hook(command, tool_name: "Bash")
    payload = JSON.generate({ tool_name: tool_name, tool_input: { command: command } })
    run_raw_hook(payload)
  end

  def run_antigravity_hook(command, name: "run_command")
    payload = JSON.generate({ toolCall: { name: name, args: { CommandLine: command } } })
    run_raw_hook(payload)
  end

  def run_raw_hook(payload)
    stdout, stderr, status = Open3.capture3("python3", HOOK_PATH, stdin_data: payload)

    assert_predicate status, :success?, "hook exited non-zero: stderr=#{stderr}"
    JSON.parse(stdout)
  end

  def test_denies_forbidden_commands_for_claude
    DENIED_COMMANDS.each do |cmd|
      result = run_claude_hook(cmd)

      assert_equal "deny", result.dig("hookSpecificOutput", "permissionDecision"),
                   "Expected Claude hook to deny: #{cmd.inspect}, got #{result.inspect}"
      assert_equal "PreToolUse", result.dig("hookSpecificOutput", "hookEventName")
      refute_empty result.dig("hookSpecificOutput", "permissionDecisionReason").to_s
    end
  end

  def test_denies_forbidden_commands_for_antigravity
    DENIED_COMMANDS.each do |cmd|
      result = run_antigravity_hook(cmd)

      assert_equal "block", result["decision"],
                   "Expected Antigravity hook to block: #{cmd.inspect}, got #{result.inspect}"
      refute_empty result["reason"].to_s
    end
  end

  def test_allows_safe_commands_for_both_formats
    ALLOWED_COMMANDS.each do |cmd|
      assert_empty run_claude_hook(cmd), "Expected Claude hook to allow: #{cmd.inspect}"
      assert_empty run_antigravity_hook(cmd), "Expected Antigravity hook to allow: #{cmd.inspect}"
    end
  end

  def test_allows_malformed_json
    assert_empty run_raw_hook("{not valid json")
    assert_empty run_raw_hook("")
    assert_empty run_raw_hook(JSON.generate(%w[not a dict]))
  end

  def test_allows_unrelated_tools
    assert_empty run_claude_hook("ps aux", tool_name: "Read")
    assert_empty run_antigravity_hook("ps aux", name: "read_file")
  end
end
