# frozen_string_literal: true

require "json"
require "minitest/autorun"
require "tmpdir"
require "yardwork/skill_installer"

class SkillInstallerTest < Minitest::Test
  def setup
    @tmpdir = File.realpath(Dir.mktmpdir("yardwork-skill-test"))
  end

  def teardown
    FileUtils.remove_entry(@tmpdir) if @tmpdir && File.directory?(@tmpdir)
  end

  def test_installs_claude_skill_bundle
    report = Yardwork::SkillInstaller.install(@tmpdir, agent: "claude")

    expected = [
      ".claude/skills/yardwork/SKILL.md",
      ".claude/skills/yardwork/scripts/ensure-worktree-ready.sh",
      ".claude/skills/yardwork/hooks/yardwork_safety_hook.py"
    ]

    assert_equal ["claude"], report[:agents]
    assert_equal expected.sort, report[:installed].sort
    assert_empty report[:hooks_updated]
  end

  def test_preserves_executable_bits_on_scripts_and_hooks
    Yardwork::SkillInstaller.install(@tmpdir, agent: "claude")
    script_path = File.join(@tmpdir, ".claude/skills/yardwork/scripts/ensure-worktree-ready.sh")
    hook_path = File.join(@tmpdir, ".claude/skills/yardwork/hooks/yardwork_safety_hook.py")

    assert_predicate File.stat(script_path), :executable?
    assert_predicate File.stat(hook_path), :executable?
    refute_path_exists File.join(@tmpdir, ".claude/settings.json")
  end

  def test_claude_with_hooks_preserves_existing_settings
    settings_path = write_existing_claude_settings
    report = Yardwork::SkillInstaller.install(@tmpdir, agent: "claude", with_hooks: true)
    merged = JSON.parse(File.read(settings_path))

    assert_includes report[:hooks_updated], ".claude/settings.json"
    assert_equal({ "allow" => ["Read"] }, merged["permissions"])
    matchers = merged.dig("hooks", "PreToolUse").map { |entry| entry["matcher"] }

    assert_equal %w[Write Bash], matchers
  end

  def test_claude_with_hooks_is_idempotent
    settings_path = write_existing_claude_settings
    Yardwork::SkillInstaller.install(@tmpdir, agent: "claude", with_hooks: true)
    second_report = Yardwork::SkillInstaller.install(@tmpdir, agent: "claude", with_hooks: true)

    assert_empty second_report[:installed]
    assert_empty second_report[:hooks_updated]
    assert_equal 2, JSON.parse(File.read(settings_path)).dig("hooks", "PreToolUse").size
  end

  def test_installs_antigravity_with_hooks
    report = Yardwork::SkillInstaller.install(@tmpdir, agent: "antigravity", with_hooks: true)
    entry = JSON.parse(File.read(File.join(@tmpdir, ".agents/hooks.json"))).dig("hooks", "PreToolUse", 0)

    assert_includes report[:hooks_updated], ".agents/hooks.json"
    assert_equal "run_command", entry["matcher"]
    assert_includes entry.dig("hooks", 0, "command"), "yardwork_safety_hook.py"
  end

  def test_installs_codex_without_clobbering_agents_md
    agents_md = File.join(@tmpdir, "AGENTS.md")
    File.write(agents_md, "# Custom project instructions\n")

    report = Yardwork::SkillInstaller.install(@tmpdir, agent: "codex")

    assert_includes report[:installed], ".agents/YARDWORK.md"
    assert_equal "# Custom project instructions\n", File.read(agents_md)
    assert_path_exists File.join(@tmpdir, ".agents/skills/yardwork/SKILL.md")
  end

  def test_installs_cursor_rule
    report = Yardwork::SkillInstaller.install(@tmpdir, agent: "cursor")
    content = File.read(File.join(@tmpdir, ".cursor/rules/yardwork.mdc"))

    assert_equal [".cursor/rules/yardwork.mdc"], report[:installed]
    assert_match(/^---\ndescription: /, content)
    assert_includes content, "alwaysApply: false"
  end

  def test_installs_all_agents
    report = Yardwork::SkillInstaller.install(@tmpdir, agent: "all", with_hooks: true)

    assert_equal %w[claude codex antigravity cursor], report[:agents]
    assert_equal %w[.claude/settings.json .agents/hooks.json].sort, report[:hooks_updated].sort
    assert_path_exists File.join(@tmpdir, ".cursor/rules/yardwork.mdc")
  end

  def test_install_all_is_idempotent
    Yardwork::SkillInstaller.install(@tmpdir, agent: "all", with_hooks: true)
    second = Yardwork::SkillInstaller.install(@tmpdir, agent: "all", with_hooks: true)

    assert_empty second[:installed]
    assert_empty second[:hooks_updated]
    assert_equal second[:skipped].uniq, second[:skipped]
  end

  def test_skips_modified_file_without_force
    Yardwork::SkillInstaller.install(@tmpdir, agent: "cursor")
    rule_path = File.join(@tmpdir, ".cursor/rules/yardwork.mdc")
    File.write(rule_path, "# customized\n")

    report = Yardwork::SkillInstaller.install(@tmpdir, agent: "cursor", force: false)

    assert_empty report[:installed]
    assert_includes report[:skipped], ".cursor/rules/yardwork.mdc"
    assert_equal "# customized\n", File.read(rule_path)
  end

  def test_overwrites_modified_file_with_force
    Yardwork::SkillInstaller.install(@tmpdir, agent: "cursor")
    rule_path = File.join(@tmpdir, ".cursor/rules/yardwork.mdc")
    File.write(rule_path, "# customized\n")

    report = Yardwork::SkillInstaller.install(@tmpdir, agent: "cursor", force: true)

    assert_includes report[:installed], ".cursor/rules/yardwork.mdc"
    assert_includes File.read(rule_path), "alwaysApply: false"
  end

  def test_raises_usage_error_for_invalid_agent
    error = assert_raises(Yardwork::UsageError) do
      Yardwork::SkillInstaller.install(@tmpdir, agent: "unknown-agent")
    end

    assert_match(/Unknown agent/, error.message)
    assert_equal Yardwork::Errors::EXIT_USAGE, error.exit_code
  end

  def test_raises_config_error_for_non_array_hook_entry
    settings_path = File.join(@tmpdir, ".claude", "settings.json")
    FileUtils.mkdir_p(File.dirname(settings_path))
    File.write(settings_path, JSON.generate("hooks" => { "PreToolUse" => "bad" }))

    assert_raises(Yardwork::ConfigError) do
      Yardwork::SkillInstaller.install(@tmpdir, agent: "claude", with_hooks: true)
    end
  end

  private

  def write_existing_claude_settings
    settings_path = File.join(@tmpdir, ".claude/settings.json")
    FileUtils.mkdir_p(File.dirname(settings_path))
    existing = {
      "permissions" => { "allow" => ["Read"] },
      "hooks" => {
        "PreToolUse" => [
          {
            "matcher" => "Write",
            "hooks" => [{ "type" => "command", "command" => "echo write" }]
          }
        ]
      }
    }
    File.write(settings_path, JSON.pretty_generate(existing))
    settings_path
  end
end
