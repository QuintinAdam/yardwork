# frozen_string_literal: true

require "active_record"
require "fileutils"
require "minitest/autorun"
require "tmpdir"
require "yaml"
require "yardwork/rails/shared_database_guard"

class SharedDatabaseGuardTest < Minitest::Test
  MAIN_TEST_CONFIG = {
    "postgres" => { "test_database" => "sample_test" },
    "guards" => { "allow_main_test_purge" => true }
  }.freeze

  def with_temp_root(main_checkout: false, config: {})
    dir = File.realpath(Dir.mktmpdir("yardwork-guard-test"))
    if main_checkout
      FileUtils.mkdir_p(File.join(dir, ".git"))
    else
      File.write(File.join(dir, ".git"), "gitdir: /some/repo/.git/worktrees/feature\n")
    end

    unless config.empty?
      FileUtils.mkdir_p(File.join(dir, "config"))
      File.write(File.join(dir, "config", "worktree.yml"), YAML.dump(config))
    end

    yield dir
  ensure
    FileUtils.rm_rf(dir) if dir
  end

  def pg_config(host:, port: 5432, database: "sample_development", adapter: "postgresql")
    { adapter: adapter, host: host, port: port, database: database }
  end

  def test_blocks_drop_and_purge_on_local_shared_port
    with_temp_root do |root|
      [nil, "", "localhost", "127.0.0.1", "::1", "/tmp"].each do |host|
        %w[drop purge].each do |action|
          err = assert_raises(Yardwork::GuardError) do
            Yardwork::Rails::SharedDatabaseGuard.check!(action, pg_config(host: host), root: root, env: {})
          end

          assert_includes err.message, "ALLOW_SHARED_DB_DROP=1"
        end
      end
    end
  end

  def test_allows_isolated_port_remote_host_and_non_postgres
    with_temp_root do |root|
      allowed = [
        ["drop", pg_config(host: "127.0.0.1", port: 54_401)],
        ["purge", pg_config(host: "localhost", port: 54_401)],
        ["drop", pg_config(host: "db.internal.example", port: 5432)],
        ["drop", pg_config(adapter: "sqlite3", host: "127.0.0.1", port: 5432)]
      ]
      results = allowed.map { |action, cfg| Yardwork::Rails::SharedDatabaseGuard.check!(action, cfg, root: root, env: {}) }

      assert_equal [nil, nil, nil, nil], results
    end
  end

  def test_allows_explicit_override_env_var
    with_temp_root do |root|
      assert_nil Yardwork::Rails::SharedDatabaseGuard.check!(
        "drop", pg_config(host: "localhost"), root: root, env: { "ALLOW_SHARED_DB_DROP" => "1" }
      )
    end
  end

  def test_allows_main_checkout_purge_of_test_db_only
    with_temp_root(main_checkout: true, config: MAIN_TEST_CONFIG) do |main_root|
      assert_nil Yardwork::Rails::SharedDatabaseGuard.check!(
        "purge", pg_config(host: "127.0.0.1", database: "sample_test"), root: main_root, env: {}
      )
      assert_raises(Yardwork::GuardError) do
        Yardwork::Rails::SharedDatabaseGuard.check!(
          "drop", pg_config(host: "127.0.0.1", database: "sample_test"), root: main_root, env: {}
        )
      end
      assert_raises(Yardwork::GuardError) do
        Yardwork::Rails::SharedDatabaseGuard.check!(
          "purge", pg_config(host: "127.0.0.1", database: "sample_development"), root: main_root, env: {}
        )
      end
    end
  end

  def test_blocks_linked_worktree_purge_of_shared_test_db
    with_temp_root(main_checkout: false, config: MAIN_TEST_CONFIG) do |linked_root|
      assert_raises(Yardwork::GuardError) do
        Yardwork::Rails::SharedDatabaseGuard.check!(
          "purge", pg_config(host: "127.0.0.1", database: "sample_test"), root: linked_root, env: {}
        )
      end
    end
  end

  def build_stub_tasks(calls)
    Module.new do
      define_singleton_method(:resolve_configuration) { |cfg| Struct.new(:configuration_hash).new(cfg) }
      define_singleton_method(:drop) { |cfg, *_args| calls << [:drop, cfg[:port]] }
      define_singleton_method(:purge) { |cfg| calls << [:purge, cfg[:port]] }
    end
  end

  def test_prepends_idempotently_onto_database_tasks
    with_temp_root do |root|
      stub_tasks = build_stub_tasks([])

      assert Yardwork::Rails::SharedDatabaseGuard.install!(root: root, target: stub_tasks)
      refute Yardwork::Rails::SharedDatabaseGuard.install!(root: root, target: stub_tasks)
    end
  end

  def test_prepended_guard_blocks_shared_and_allows_isolated_calls
    calls = []
    stub_tasks = build_stub_tasks(calls)

    with_temp_root do |root|
      Yardwork::Rails::SharedDatabaseGuard.install!(root: root, target: stub_tasks)
      assert_raises(Yardwork::GuardError) { stub_tasks.drop(pg_config(host: "127.0.0.1")) }
      assert_raises(Yardwork::GuardError) { stub_tasks.purge(pg_config(host: nil, port: nil)) }
      stub_tasks.drop(pg_config(host: "127.0.0.1", port: 54_402))
      stub_tasks.purge(pg_config(host: "127.0.0.1", port: 54_402))

      assert_equal [[:drop, 54_402], [:purge, 54_402]], calls
    end
  end

  def test_install_onto_active_record_database_tasks_singleton_class
    with_temp_root do |root|
      Yardwork::Rails::SharedDatabaseGuard.install!(root: root)

      assert_includes ActiveRecord::Tasks::DatabaseTasks.singleton_class.ancestors,
                      Yardwork::Rails::SharedDatabaseGuard::PrependedMethods
      assert_raises(Yardwork::GuardError) do
        ActiveRecord::Tasks::DatabaseTasks.drop(pg_config(host: "localhost"))
      end
    end
  end

  # rubocop:disable-next Minitest/MultipleAssertions
  def test_blocks_unresolved_url_hash_and_hostaddr_and_loopback_range
    with_temp_root do |root|
      assert_raises(Yardwork::GuardError) do
        Yardwork::Rails::SharedDatabaseGuard.check!(
          "drop", { url: "postgresql://127.0.0.1:5432/app_dev" }, root: root, env: {}, resolver: nil
        )
      end
      assert_raises(Yardwork::GuardError) do
        Yardwork::Rails::SharedDatabaseGuard.check!(
          "drop", pg_config(host: "db.remote.example").merge(hostaddr: "127.0.0.1"), root: root, env: {}
        )
      end
      assert_raises(Yardwork::GuardError) do
        Yardwork::Rails::SharedDatabaseGuard.check!(
          "drop", pg_config(host: "127.0.0.2"), root: root, env: {}
        )
      end
      assert_raises(Yardwork::GuardError) do
        Yardwork::Rails::SharedDatabaseGuard.check!(
          "drop", pg_config(host: "127.0.0.1", port: nil), root: root, env: { "PGPORT" => "5432" }
        )
      end
    end
  end

  # rubocop:disable-next Minitest/MultipleAssertions
  def test_blocks_unresolved_url_with_empty_port_and_honors_remote_hostaddr
    with_temp_root do |root|
      assert_raises(Yardwork::GuardError) do
        Yardwork::Rails::SharedDatabaseGuard.check!(
          "drop", { url: "postgres://127.0.0.1:5432/my%20db?port=", port: nil }, root: root, env: {}, resolver: nil
        )
      end
      assert_nil Yardwork::Rails::SharedDatabaseGuard.check!(
        "drop", pg_config(host: "localhost").merge(hostaddr: "203.0.113.10"), root: root, env: {}
      )
      err = assert_raises(Yardwork::GuardError) do
        Yardwork::Rails::SharedDatabaseGuard.check!(
          "drop", pg_config(host: "127.0.0.1", port: nil), root: root, env: { "PGPORT" => "5432" }
        )
      end

      assert_includes err.message, "(port 5432)"
    end
  end

  def test_defaults_test_database_name_on_main_checkout_when_omitted
    with_temp_root(main_checkout: true, config: { "app_name" => "demo_app" }) do |main_root|
      assert_nil Yardwork::Rails::SharedDatabaseGuard.check!(
        "purge", pg_config(host: "127.0.0.1", database: "demo_app_test"), root: main_root, env: {}
      )
    end
  end
end
