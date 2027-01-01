# frozen_string_literal: true

require_relative "../test_helper"

# rubocop:disable-next Minitest/MultipleAssertions
class ConfigTest < Minitest::Test
  def test_defaults_and_auto_detection_for_rails_structure_sql
    with_temp_git_repo do |dir|
      FileUtils.mkdir_p(File.join(dir, "config"))
      FileUtils.mkdir_p(File.join(dir, "db"))
      File.write(File.join(dir, "config", "application.rb"), "module DemoShop\n  class Application; end\nend\n")
      File.write(File.join(dir, "db", "structure.sql"), "-- schema\n")
      File.write(File.join(dir, "Gemfile"), "gem \"sidekiq\"\n")

      cfg = Yardwork::Config.load(dir)

      assert_equal "demo_shop", cfg.app_name
      assert_equal "structure_sql", cfg.schema_format
      assert_predicate cfg, :preserve_schema_on_migrate?
      assert_predicate cfg, :redis_enabled?
      assert_equal "demo_shop_development", cfg.dev_database
      assert_equal "demo_shop_test", cfg.test_database
      assert_equal 4002, cfg.ports_for_slot(2)[:rails]
      assert_equal 54_402, cfg.ports_for_slot(2)[:postgres]
      assert_equal 6402, cfg.ports_for_slot(2)[:redis]
    end
  end

  def test_deep_merges_local_yml_over_worktree_yml
    with_temp_git_repo do |dir|
      FileUtils.mkdir_p(File.join(dir, "config"))
      FileUtils.mkdir_p(File.join(dir, ".worktree"))
      File.write(
        File.join(dir, "config", "worktree.yml"),
        "app_name: sample_app\nports:\n  rails: 4100\n  custom:\n    vite: 3100\nredis:\n  enabled: false\n"
      )
      File.write(File.join(dir, ".worktree", "local.yml"), "ports:\n  rails: 4500\n")

      cfg = Yardwork::Config.load(dir)

      assert_equal "sample_app", cfg.app_name
      assert_equal 4500, cfg.rails_port_base
      assert_equal 3100, cfg.custom_ports["vite"]
      assert_equal 3103, cfg.ports_for_slot(3)[:custom]["vite"]
      refute_predicate cfg, :redis_enabled?
      assert_nil cfg.ports_for_slot(1)[:redis]
    end
  end

  def test_golden_dir_honors_env_override
    with_temp_git_repo do |dir|
      with_env("WORKTREE_GOLDEN_HOME" => "/tmp/custom-golden", "YARDWORK_GOLDEN_HOME" => nil) do
        cfg = Yardwork::Config.load(dir)

        assert_equal "/tmp/custom-golden/#{cfg.app_name}/golden-pg", cfg.golden_dir
      end
    end
  end

  def test_raises_config_error_on_invalid_yaml_or_types
    with_temp_git_repo do |dir|
      FileUtils.mkdir_p(File.join(dir, "config"))
      File.write(File.join(dir, "config", "worktree.yml"), "ports:\n  rails: not_an_int\n")

      err = assert_raises(Yardwork::ConfigError) { Yardwork::Config.load(dir) }
      assert_equal 64, err.exit_code
    end
  end

  def test_validates_shared_port_range_and_nested_collections
    with_temp_git_repo do |dir|
      FileUtils.mkdir_p(File.join(dir, "config"))
      File.write(File.join(dir, "config", "worktree.yml"), "postgres:\n  shared_port: 99999\n")

      assert_raises(Yardwork::ConfigError) { Yardwork::Config.load(dir) }

      File.write(File.join(dir, "config", "worktree.yml"), "hooks:\n  after_up: not_an_array\n")

      assert_raises(Yardwork::ConfigError) { Yardwork::Config.load(dir) }
    end
  end

  def test_golden_dir_raises_prerequisite_error_without_home_or_overrides
    with_temp_git_repo do |dir|
      with_env("YARDWORK_GOLDEN_HOME" => nil, "WORKTREE_GOLDEN_HOME" => nil, "XDG_DATA_HOME" => nil, "HOME" => nil) do
        cfg = Yardwork::Config.load(dir)

        assert_raises(Yardwork::PrerequisiteError) { cfg.golden_dir }
      end
    end
  end
end
