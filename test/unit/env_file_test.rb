# frozen_string_literal: true

require_relative "../test_helper"

# rubocop:disable-next Minitest/MultipleAssertions
class EnvFileTest < Minitest::Test
  def test_round_trip_and_never_writes_database_url
    Dir.mktmpdir("yardwork-env-") do |dir|
      path = File.join(dir, ".worktree", "env")
      env_file = Yardwork::EnvFile.new(path)
      env_file.write(
        "WORKTREE_SLOT" => "2",
        "DATABASE_URL" => "postgres://should-never-be-written",
        "DEV_DATABASE_URL" => "postgres://127.0.0.1:54402/app_dev",
        "SPECIAL" => 'a "quoted" $value'
      )

      raw = File.read(path)

      refute_includes raw, "DATABASE_URL=\"postgres://should-never"

      parsed = env_file.read

      assert_equal "2", parsed["WORKTREE_SLOT"]
      assert_nil parsed["DATABASE_URL"]
      assert_equal 'a "quoted" $value', parsed["SPECIAL"]
    end
  end

  def test_build_linked_and_main_env_and_formats
    with_temp_git_repo do |dir|
      cfg = Yardwork::Config.load(dir)
      linked = Yardwork::EnvFile.build_linked_env(
        config: cfg,
        slot: 1,
        ports: { rails: 4001, postgres: 54_401, redis: 6401, custom: { vite: 3101 } }
      )

      assert_equal "1", linked["WORKTREE_SLOT"]
      assert_equal "4001", linked["PORT"]
      assert_equal "54401", linked["WORKTREE_PG_PORT"]
      assert_equal "6401", linked["WORKTREE_REDIS_PORT"]
      assert_equal "3101", linked["WORKTREE_VITE_PORT"]
      assert_equal "disable", linked["PGGSSENCMODE"]
      assert_nil linked["DATABASE_URL"]

      main = Yardwork::EnvFile.build_main_env(config: cfg, pg_port: 54_400)

      assert_equal %w[WORKTREE_SLOT WORKTREE_PG_PORT TEST_DATABASE_URL PGGSSENCMODE].sort, main.keys.sort

      assert_includes Yardwork::EnvFile.format(main, "sh"), 'export WORKTREE_SLOT="0"'
      assert_includes Yardwork::EnvFile.format(main, "fish"), 'set -gx WORKTREE_SLOT "0"'
      assert_equal "0", JSON.parse(Yardwork::EnvFile.format(main, "json"))["WORKTREE_SLOT"]
    end
  end

  def test_expands_known_vars_and_validates_keys_and_permissions
    with_temp_git_repo do |dir|
      FileUtils.mkdir_p(File.join(dir, "config"))
      File.write(
        File.join(dir, "config", "worktree.yml"),
        "ports:\n  custom:\n    fake_llm: 4700\nenv:\n  defaults:\n    APP_URL: \"http://127.0.0.1:$PORT\"\n  " \
        "overrides:\n    OPENAI_BASE_URL: \"http://127.0.0.1:$WORKTREE_FAKE_LLM_PORT\"\n"
      )
      cfg = Yardwork::Config.load(dir)
      linked = Yardwork::EnvFile.build_linked_env(
        config: cfg, slot: 2, ports: { rails: 4002, postgres: 54_402, custom: { fake_llm: 4702 } }
      )

      assert_equal "http://127.0.0.1:4002", linked["APP_URL"]
      assert_equal "http://127.0.0.1:4702", linked["OPENAI_BASE_URL"]

      path = File.join(dir, ".worktree", "env")
      Yardwork::EnvFile.new(path).write(linked)

      assert_equal 0o600, File.stat(path).mode & 0o777

      assert_raises(Yardwork::UsageError) { Yardwork::EnvFile.new(path).write("BAD;KEY" => "1") }
      assert_raises(Yardwork::UsageError) { Yardwork::EnvFile.new(path).write("MULTI" => "a\nb") }
      assert_equal 'set -gx CMD "echo `hi`"', Yardwork::EnvFile.format({ "CMD" => "echo `hi`" }, "fish")
      assert_equal "postgres://127.0.0.1:54402/my%20db", Yardwork::EnvFile.postgres_url(54_402, "my db")
    end
  end
end
