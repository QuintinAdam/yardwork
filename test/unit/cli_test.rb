# frozen_string_literal: true

require_relative "../test_helper"

# rubocop:disable-next Minitest/MultipleAssertions
class CLITest < Minitest::Test
  def test_help_and_version_and_unknown_command
    with_temp_git_repo do |dir|
      code, out, _err = run_cli("--help", cwd: dir)

      assert_equal 0, code
      assert_includes out, "Usage: yardwork"

      code, out, _err = run_cli("--version", cwd: dir)

      assert_equal 0, code
      assert_includes out, Yardwork::VERSION

      code, _out, err = run_cli("nonexistent", cwd: dir)

      assert_equal 64, code
      assert_includes err, "Unknown command"
    end
  end

  def test_init_writes_config_and_gitignore_and_refuses_overwrite_without_force
    with_temp_git_repo do |dir|
      code, _out, _err = run_cli("init", cwd: dir)

      assert_equal 0, code
      assert File.file?(File.join(dir, "config", "worktree.yml"))
      assert_includes File.read(File.join(dir, ".gitignore")), ".worktree/"

      code, _out, _err = run_cli("init", cwd: dir)

      assert_equal 3, code

      code, _out, _err = run_cli("init", "--force", cwd: dir)

      assert_equal 0, code
    end
  end

  def test_down_remove_refuses_main_checkout
    with_temp_git_repo do |dir|
      code, _out, err = run_cli("down", "--remove", "--force", cwd: dir)

      assert_equal 3, code
      assert_includes err, "main checkout"
    end
  end

  def test_install_skill_command_wires_skill_installer
    with_temp_git_repo do |dir|
      code, out, err = run_cli("install-skill", "--agent", "claude", "--with-hooks", cwd: dir)

      assert_equal 0, code, err
      assert_includes out, "Installed Yardwork skill for claude"
      assert File.file?(File.join(dir, ".claude", "skills", "yardwork", "SKILL.md"))
      assert File.file?(File.join(dir, ".claude", "settings.json"))
    end
  end
end
