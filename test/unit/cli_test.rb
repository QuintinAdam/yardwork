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

  def test_list_and_status_render_readable_tables
    with_temp_git_repo do |dir|
      run_cli("init", cwd: dir)
      env_path = File.join(dir, ".worktree", "env")
      FileUtils.mkdir_p(File.dirname(env_path))
      Yardwork::EnvFile.new(env_path).write(
        "WORKTREE_SLOT" => "1",
        "PORT" => "4001",
        "WORKTREE_PG_PORT" => "54401",
        "DEV_DATABASE_URL" => "postgresql://127.0.0.1:54401/app_development",
        "TEST_DATABASE_URL" => "postgresql://127.0.0.1:54401/app_test",
        "WORKTREE_VITE_PORT" => "3101"
      )

      code, list_out, err = run_cli("list", cwd: dir)

      assert_equal 0, code, err
      assert_includes list_out, "SLOT"
      assert_includes list_out, "BRANCH"
      assert_includes list_out, "POSTGRES"
      assert_includes list_out, "CoW:"

      code, status_out, err = run_cli("status", cwd: dir)

      assert_equal 0, code, err
      assert_includes status_out, "Rails Port: http://127.0.0.1:4001"
      assert_includes status_out, "Dev DB:"
      assert_includes status_out, "WORKTREE_VITE_PORT=3101"
      assert_includes status_out, "Env File:   .worktree/env"
    end
  end

  def test_init_force_recovers_from_broken_yaml
    with_temp_git_repo do |dir|
      FileUtils.mkdir_p(File.join(dir, "config"))
      File.write(File.join(dir, "config", "worktree.yml"), "ports:\n  rails: not_an_int\n")

      code, _out, err = run_cli("init", "--force", cwd: dir)

      assert_equal 0, code, err
      cfg = Yardwork::Config.load(dir)

      assert_equal 4000, cfg.rails_port_base
    end
  end

  def test_new_without_golden_does_not_create_orphan_worktree
    with_temp_git_repo do |dir|
      with_env("YARDWORK_GOLDEN_HOME" => File.join(dir, "missing-golden")) do
        code, _out, err = run_cli("new", "feat/missing-golden", cwd: dir)

        assert_equal 2, code
        assert_includes err, "golden"
        assert_equal 1, Yardwork::GitRepo.new(dir).worktree_list.length
      end
    end
  end

  def test_exec_respects_env_switches_and_command_help_exits_zero
    with_temp_git_repo do |dir|
      FileUtils.mkdir_p(File.join(dir, "config"))
      File.write(
        File.join(dir, "config", "worktree.yml"),
        "env:\n  switches:\n    REAL_LLM:\n      - OPENAI_API_KEY\n"
      )
      env_path = File.join(dir, ".worktree", "env")
      FileUtils.mkdir_p(File.dirname(env_path))
      Yardwork::EnvFile.new(env_path).write("WORKTREE_SLOT" => "1", "OPENAI_API_KEY" => "sandbox-key")

      marker = File.join(dir, "captured_key.txt")
      with_env("REAL_LLM" => "1", "OPENAI_API_KEY" => "real-key") do
        code, _out, err = run_cli(
          "exec", "--", "ruby", "-e", 'File.write(ARGV[0], ENV["OPENAI_API_KEY"])', marker, cwd: dir
        )

        assert_equal 0, code, err
        assert_equal "real-key", File.read(marker)
      end

      code, out, _err = run_cli("doctor", "--help", cwd: dir)

      assert_equal 0, code
      assert_includes out, "Usage: yardwork doctor"
    end
  end

  def test_exec_keeps_worktree_redis_url_when_shell_has_localhost_redis_url
    with_temp_git_repo do |dir|
      env_path = File.join(dir, ".worktree", "env")
      FileUtils.mkdir_p(File.dirname(env_path))
      Yardwork::EnvFile.new(env_path).write(
        "WORKTREE_SLOT" => "2", "REDIS_URL" => "redis://127.0.0.1:6402/0"
      )
      marker = File.join(dir, "redis_url.txt")

      with_env("REDIS_URL" => "redis://127.0.0.1:6379/0") do
        code, _out, err = run_cli(
          "exec", "--", "ruby", "-e", 'File.write(ARGV[0], ENV["REDIS_URL"])', marker, cwd: dir
        )

        assert_equal 0, code, err
        assert_equal "redis://127.0.0.1:6402/0", File.read(marker)
      end
    end
  end
end
