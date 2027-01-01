# frozen_string_literal: true

require "fileutils"
require "minitest/autorun"
require "pathname"
require "rails/generators"
require "tmpdir"
require "yaml"
require "yardwork"
require "generators/yardwork/install/install_generator"

class InstallGeneratorTest < Minitest::Test
  DUMMY_APPS_DIR = File.expand_path("../dummy_apps", __dir__)

  def with_dummy_copy(name)
    dir = File.realpath(Dir.mktmpdir("yardwork-gen-#{name}"))
    FileUtils.cp_r(File.join(DUMMY_APPS_DIR, name, "."), dir)
    yield dir
  ensure
    FileUtils.rm_rf(dir) if dir
  end

  def run_generator(dest, args = [])
    capture_io do
      Yardwork::Generators::InstallGenerator.start(args, destination_root: dest)
    end
  end

  def config_summary(dest)
    cfg = YAML.safe_load_file(File.join(dest, "config", "worktree.yml"))
    {
      app_name: cfg["app_name"],
      schema_format: cfg["schema_format"],
      preserve_schema_on_migrate: cfg["preserve_schema_on_migrate"],
      redis_enabled: cfg.dig("redis", "enabled"),
      max_locks_per_transaction: cfg.dig("postgres", "config", "max_locks_per_transaction")
    }
  end

  def test_install_on_rails8_solid
    with_dummy_copy("rails8_solid") do |dest|
      run_generator(dest)

      expected = {
        app_name: "rails8_solid",
        schema_format: "schema_rb",
        preserve_schema_on_migrate: false,
        redis_enabled: false,
        max_locks_per_transaction: 256
      }

      assert_equal expected, config_summary(dest)
      assert_predicate Pathname.new(File.join(dest, "bin", "worktree")), :executable?
    end
  end

  def test_install_wires_gitignore_and_boot
    with_dummy_copy("rails8_solid") do |dest|
      run_generator(dest)

      assert_includes File.read(File.join(dest, ".gitignore")), ".worktree/"
      assert_includes File.read(File.join(dest, "config", "boot.rb")), 'require "yardwork/rails/boot"'
    end
  end

  def test_install_on_rails_structure_sidekiq
    with_dummy_copy("rails_structure_sidekiq") do |dest|
      run_generator(dest)

      expected = {
        app_name: "rails_structure_sidekiq",
        schema_format: "structure_sql",
        preserve_schema_on_migrate: true,
        redis_enabled: true,
        max_locks_per_transaction: 256
      }

      assert_equal expected, config_summary(dest)
      assert_predicate Pathname.new(File.join(dest, "bin", "worktree")), :executable?
    end
  end

  def test_install_on_rails_multitenant
    with_dummy_copy("rails_multitenant") do |dest|
      run_generator(dest)

      expected = {
        app_name: "rails_multitenant",
        schema_format: "structure_sql",
        preserve_schema_on_migrate: true,
        redis_enabled: false,
        max_locks_per_transaction: 1024
      }

      assert_equal expected, config_summary(dest)
      assert_predicate Pathname.new(File.join(dest, "bin", "worktree")), :executable?
    end
  end

  def test_second_run_is_idempotent_for_boot_and_gitignore
    with_dummy_copy("rails8_solid") do |dest|
      run_generator(dest)
      run_generator(dest, ["--force"])

      gitignore_count = File.read(File.join(dest, ".gitignore")).lines.map(&:strip).count(".worktree/")
      boot_count = File.read(File.join(dest, "config", "boot.rb")).scan('require "yardwork/rails/boot"').length

      assert_equal [1, 1], [gitignore_count, boot_count]
    end
  end

  # rubocop:disable-next Minitest/MultipleAssertions
  def test_defaults_bin_dir_to_auto_and_handles_single_quoted_bundler_and_binstub_path
    with_dummy_copy("rails8_solid") do |dest|
      File.write(File.join(dest, "config", "boot.rb"), "require 'bundler/setup'\n")
      _out, _err = run_generator(dest, ["--binstub", "./bin/worktree"])
      cfg = YAML.safe_load_file(File.join(dest, "config", "worktree.yml"))
      binstub = File.read(File.join(dest, "bin", "worktree"))

      assert_equal "auto", cfg.dig("postgres", "bin_dir")
      assert_includes File.read(File.join(dest, "config", "boot.rb")), 'require "yardwork/rails/boot"'
      assert_includes binstub, "../Gemfile"
      refute_includes binstub, "../../Gemfile"
    end
  end
end
