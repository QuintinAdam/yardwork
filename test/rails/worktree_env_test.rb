# frozen_string_literal: true

require "fileutils"
require "minitest/autorun"
require "tmpdir"
require "yaml"
require "yardwork/rails/worktree_env"

class WorktreeEnvTest < Minitest::Test
  def with_temp_root
    dir = File.realpath(Dir.mktmpdir("yardwork-env-test"))
    yield dir
  ensure
    FileUtils.rm_rf(dir) if dir
  end

  def write_file(root, rel_path, content)
    full = File.join(root, rel_path)
    FileUtils.mkdir_p(File.dirname(full))
    File.write(full, content)
  end

  def write_yaml(root, rel_path, hash)
    write_file(root, rel_path, YAML.dump(hash))
  end

  def make_main_checkout(root)
    FileUtils.mkdir_p(File.join(root, ".git"))
  end

  def make_linked_worktree(root)
    write_file(root, ".git", "gitdir: /some/repo/.git/worktrees/feature\n")
  end

  def test_env_file_overrides_stale_shell_values_and_expands_vars
    with_temp_root do |root|
      make_linked_worktree(root)
      write_file(root, ".worktree/env", <<~ENV_FILE)
        # generated
        export WORKTREE_SLOT="2"
        export WORKTREE_PG_PORT="54402"
        export DEV_DATABASE_URL="postgres://127.0.0.1:${WORKTREE_PG_PORT}/app_dev"
        export LITERAL_DOLLAR='value-$WORKTREE_SLOT'
        export ESCAPED_DOLLAR="price=\\$10"
      ENV_FILE

      env = { "WORKTREE_SLOT" => "1", "DEV_DATABASE_URL" => "postgres://127.0.0.1:54401/app_dev" }
      Yardwork::Rails::WorktreeEnv.boot!(root: root, env: env, argv: [])

      expected = {
        "WORKTREE_SLOT" => "2",
        "WORKTREE_PG_PORT" => "54402",
        "DEV_DATABASE_URL" => "postgres://127.0.0.1:54402/app_dev",
        "LITERAL_DOLLAR" => "value-$WORKTREE_SLOT",
        "ESCAPED_DOLLAR" => "price=$10"
      }

      assert_equal expected, env
    end
  end

  def test_database_url_is_never_set_or_overwritten
    with_temp_root do |root|
      make_linked_worktree(root)
      write_file(root, ".worktree/env", <<~ENV_FILE)
        export DATABASE_URL="postgres://127.0.0.1:54402/bad"
        export WORKTREE_SLOT="2"
      ENV_FILE

      env_without_db_url = {}
      Yardwork::Rails::WorktreeEnv.boot!(root: root, env: env_without_db_url, argv: [])

      assert_equal({ "WORKTREE_SLOT" => "2" }, env_without_db_url)

      explicit = "postgres://custom-host:5433/explicit_db"
      env_with_db_url = { "DATABASE_URL" => explicit }
      Yardwork::Rails::WorktreeEnv.boot!(root: root, env: env_with_db_url, argv: [])

      assert_equal explicit, env_with_db_url["DATABASE_URL"]
    end
  end

  def test_defaults_only_apply_when_unset_and_local_yml_deep_merges
    with_temp_root do |root|
      make_main_checkout(root)
      write_yaml(root, "config/worktree.yml",
                 "env" => { "defaults" => { "RAILS_MAX_THREADS" => "5", "FEATURE_FLAG" => "off" } })
      write_yaml(root, ".worktree/local.yml",
                 "env" => { "defaults" => { "FEATURE_FLAG" => "on", "LOCAL_ONLY" => "yes" } })

      env = { "RAILS_MAX_THREADS" => "12" }
      Yardwork::Rails::WorktreeEnv.boot!(root: root, env: env, argv: [])

      assert_equal({ "RAILS_MAX_THREADS" => "12", "FEATURE_FLAG" => "on", "LOCAL_ONLY" => "yes" }, env)
    end
  end

  def test_switches_skip_configured_override_keys
    with_temp_root do |root|
      make_linked_worktree(root)
      write_yaml(root, "config/worktree.yml",
                 "env" => { "switches" => { "REAL_LLM" => %w[LLM_API_URL LLM_API_KEY] } })
      write_file(root, ".worktree/env", <<~ENV_FILE)
        export WORKTREE_SLOT="3"
        export LLM_API_URL="http://127.0.0.1:4703"
        export LLM_API_KEY="fake-key"
      ENV_FILE

      env = { "REAL_LLM" => "1", "LLM_API_URL" => "https://api.example.com" }
      Yardwork::Rails::WorktreeEnv.boot!(root: root, env: env, argv: [])

      assert_equal(
        { "REAL_LLM" => "1", "LLM_API_URL" => "https://api.example.com", "WORKTREE_SLOT" => "3" },
        env
      )
    end
  end

  def test_localhost_url_override_in_shell_is_preserved
    with_temp_root do |root|
      make_linked_worktree(root)
      write_yaml(root, "config/worktree.yml",
                 "env" => { "overrides" => { "LOCAL_API_URL" => "http://127.0.0.1:4700" } })
      write_file(root, ".worktree/env", <<~ENV_FILE)
        export LOCAL_API_URL="http://127.0.0.1:4701"
        export DEV_DATABASE_URL="postgres://127.0.0.1:54401/app_dev"
      ENV_FILE

      %w[http://127.0.0.1:9999 http://localhost:9999 http://[::1]:9999].each do |shell_url|
        env = { "LOCAL_API_URL" => shell_url, "DEV_DATABASE_URL" => "postgres://127.0.0.1:54499/stale" }
        Yardwork::Rails::WorktreeEnv.boot!(root: root, env: env, argv: [])

        assert_equal({ "LOCAL_API_URL" => shell_url, "DEV_DATABASE_URL" => "postgres://127.0.0.1:54401/app_dev" }, env)
      end
    end
  end

  def test_uninitialized_linked_worktree_guard_refuses
    with_temp_root do |root|
      make_linked_worktree(root)
      refused_message = nil
      result = Yardwork::Rails::WorktreeEnv.boot!(
        root: root, env: { "RAILS_ENV" => "development" }, argv: [], on_refusal: ->(msg) { refused_message = msg }
      )

      refute result
      assert_includes refused_message, "bin/worktree up"
    end
  end

  def test_uninitialized_linked_worktree_honors_escape_hatches
    with_temp_root do |root|
      make_linked_worktree(root)
      never_refuse = ->(_) { flunk "Should not refuse with escape hatch" }
      envs = [
        { "RAILS_ENV" => "test", "WORKTREE_SHARED_DB" => "1" },
        { "RAILS_ENV" => "development", "DATABASE_URL" => "postgres://localhost/custom" },
        { "RAILS_ENV" => "production" }
      ]
      results = envs.map do |env|
        Yardwork::Rails::WorktreeEnv.boot!(root: root, env: env, argv: [], on_refusal: never_refuse)
      end

      assert_equal [true, true, true], results
    end
  end

  def test_main_checkout_detection_and_root_walk_up
    with_temp_root do |root|
      make_main_checkout(root)
      nested = File.join(root, "app", "models")
      FileUtils.mkdir_p(nested)

      assert Yardwork::Rails::WorktreeEnv.main_checkout?(root)
      refute Yardwork::Rails::WorktreeEnv.linked_worktree?(root)
      assert_equal root, Yardwork::Rails::WorktreeEnv.resolve_root(nested)
    end
  end

  def test_main_checkout_test_cluster_autostart_succeeds
    with_temp_root do |root|
      make_main_checkout(root)
      write_yaml(root, "config/worktree.yml",
                 "postgres" => { "main_checkout_test_cluster" => true }, "ports" => { "postgres" => 54_400 })
      write_file(root, ".worktree/env", <<~ENV_FILE)
        export WORKTREE_SLOT="0"
        export WORKTREE_PG_PORT="54400"
        export TEST_DATABASE_URL="postgres://127.0.0.1:54400/app_test"
      ENV_FILE

      started = []
      env = { "RAILS_ENV" => "test" }
      Yardwork::Rails::WorktreeEnv.boot!(
        root: root, env: env, argv: ["test/models/user_test.rb"],
        cluster_ready: ->(_) { false }, cluster_starter: ->(r) { (started << r) && true }
      )

      assert_equal [root], started
      assert_equal(
        { "RAILS_ENV" => "test", "WORKTREE_SLOT" => "0", "WORKTREE_PG_PORT" => "54400",
          "TEST_DATABASE_URL" => "postgres://127.0.0.1:54400/app_test" },
        env
      )
    end
  end

  def test_main_checkout_test_cluster_autostart_failure_skips_test_keys
    with_temp_root do |root|
      make_main_checkout(root)
      write_yaml(root, "config/worktree.yml",
                 "postgres" => { "main_checkout_test_cluster" => true }, "ports" => { "postgres" => 54_400 })
      write_file(root, ".worktree/env", <<~ENV_FILE)
        export WORKTREE_SLOT="0"
        export WORKTREE_PG_PORT="54400"
        export TEST_DATABASE_URL="postgres://127.0.0.1:54400/app_test"
      ENV_FILE

      failed_env = { "RAILS_ENV" => "test" }
      capture_io do
        Yardwork::Rails::WorktreeEnv.boot!(
          root: root, env: failed_env, argv: ["rspec"],
          cluster_ready: ->(_) { false }, cluster_starter: ->(_) { false }
        )
      end

      assert_equal({ "RAILS_ENV" => "test", "WORKTREE_SLOT" => "0" }, failed_env)
    end
  end

  # rubocop:disable-next Minitest/MultipleAssertions
  def test_explicit_database_url_skips_dev_and_test_database_urls
    with_temp_root do |root|
      make_linked_worktree(root)
      write_file(root, ".worktree/env", <<~ENV_FILE)
        export WORKTREE_SLOT="1"
        export DEV_DATABASE_URL="postgres://127.0.0.1:54401/live_dev"
        export TEST_DATABASE_URL="postgres://127.0.0.1:54401/live_test"
      ENV_FILE

      env = { "DATABASE_URL" => "postgres://127.0.0.1:54401/scratch_dump" }
      Yardwork::Rails::WorktreeEnv.boot!(root: root, env: env, argv: [])

      assert_equal "postgres://127.0.0.1:54401/scratch_dump", env["DATABASE_URL"]
      assert_nil env["DEV_DATABASE_URL"]
      assert_nil env["TEST_DATABASE_URL"]
      assert_equal "1", env["WORKTREE_SLOT"]
    end
  end

  def test_escaped_dollar_var_is_not_expanded_and_separate_git_dir_is_not_linked
    with_temp_root do |root|
      write_file(root, ".git", "gitdir: /some/separate/gitdir\n")

      refute Yardwork::Rails::WorktreeEnv.linked_worktree?(root)

      write_file(root, ".worktree/env", <<~ENV_FILE)
        export WORKTREE_SLOT="2"
        export LITERAL_REF="\\$WORKTREE_SLOT"
        export ESC_BACKSLASH="\\\\$WORKTREE_SLOT"
      ENV_FILE

      env = {}
      Yardwork::Rails::WorktreeEnv.boot!(root: root, env: env, argv: [])

      assert_equal "$WORKTREE_SLOT", env["LITERAL_REF"]
      assert_equal '\\2', env["ESC_BACKSLASH"]
    end
  end

  def test_test_run_detects_rspec_program_name
    orig = $PROGRAM_NAME
    $PROGRAM_NAME = "/opt/bundle/bin/rspec"

    assert Yardwork::Rails::WorktreeEnv.test_run?(env: {}, argv: [])
  ensure
    $PROGRAM_NAME = orig
  end
end
