# frozen_string_literal: true

require_relative "../test_helper"

# rubocop:disable-next Minitest/MultipleAssertions
class PostgresGuardTest < Minitest::Test
  def test_drop_all_databases_refuses_shared_port_and_missing_pid
    with_temp_git_repo do |dir|
      cfg = Yardwork::Config.load(dir)
      tc = Yardwork::Toolchain.new(repo_root: dir, config: cfg)
      data_dir = File.join(dir, ".worktree", "pg")
      FileUtils.mkdir_p(data_dir)

      pg = Yardwork::Adapters::Postgres.new(data_dir: data_dir, port: 54_499, config: cfg, toolchain: tc)

      # Missing postmaster.pid -> GuardError (exit code 3)
      err = assert_raises(Yardwork::GuardError) { pg.drop_all_databases! }
      assert_equal 3, err.exit_code

      # postmaster.pid pointing at shared port 5432 -> GuardError (exit code 3)
      File.write(File.join(data_dir, "postmaster.pid"), "12345\n#{data_dir}\n1700000000\n5432\n")
      err = assert_raises(Yardwork::GuardError) { pg.drop_all_databases! }
      assert_equal 3, err.exit_code
    end
  end

  def test_set_port_updates_postgresql_conf_without_sed
    Dir.mktmpdir("yardwork-pgconf-") do |dir|
      conf = File.join(dir, "postgresql.conf")
      File.write(conf, "listen_addresses = '127.0.0.1'\n#port = 5432\nmax_connections = 60\n")

      Yardwork::Adapters::Postgres.set_port(dir, 54_412)
      updated = File.read(conf)

      assert_includes updated, "port = 54412"
      refute_includes updated, "#port = 5432"
    end
  end

  def test_pid_rejects_zero_and_corrupt_values
    with_temp_git_repo do |dir|
      cfg = Yardwork::Config.load(dir)
      tc = Yardwork::Toolchain.new(repo_root: dir, config: cfg)
      data_dir = File.join(dir, ".worktree", "pg")
      FileUtils.mkdir_p(data_dir)
      pg = Yardwork::Adapters::Postgres.new(data_dir: data_dir, port: 54_499, config: cfg, toolchain: tc)

      File.write(File.join(data_dir, "postmaster.pid"), "0\n#{data_dir}\n1700000000\n54499\n")

      assert_nil pg.pid
      refute_predicate pg, :running?

      File.write(File.join(data_dir, "postmaster.pid"), "not-a-pid\n")

      assert_nil pg.pid
    end
  end

  def test_write_throwaway_config_preserves_initdb_defaults
    with_temp_git_repo do |dir|
      cfg = Yardwork::Config.load(dir)
      tc = Yardwork::Toolchain.new(repo_root: dir, config: cfg)
      data_dir = File.join(dir, ".worktree", "pg")
      FileUtils.mkdir_p(data_dir)
      File.write(File.join(data_dir, "postgresql.conf"), "default_text_search_config = 'pg_catalog.english'\n")

      pg = Yardwork::Adapters::Postgres.new(data_dir: data_dir, port: 54_421, config: cfg, toolchain: tc)
      pg.send(:write_throwaway_config!, data_dir, 54_421, { "work_mem" => "16MB" })
      conf = File.read(File.join(data_dir, "postgresql.conf"))

      assert_includes conf, "default_text_search_config = 'pg_catalog.english'"
      assert_includes conf, "port = 54421"
      assert_includes conf, "work_mem = 16MB"
      assert_includes conf, "unix_socket_directories = ''"
    end
  end

  def test_write_throwaway_config_locks_loopback_and_port
    with_temp_git_repo do |dir|
      cfg = Yardwork::Config.load(dir)
      tc = Yardwork::Toolchain.new(repo_root: dir, config: cfg)
      data_dir = File.join(dir, ".worktree", "pg")
      FileUtils.mkdir_p(data_dir)
      File.write(File.join(data_dir, "postgresql.conf"), "")

      pg = Yardwork::Adapters::Postgres.new(data_dir: data_dir, port: 54_421, config: cfg, toolchain: tc)
      pg.send(:write_throwaway_config!, data_dir, 54_421, { "listen_addresses" => "'*'", "port" => 5432 })
      conf = File.read(File.join(data_dir, "postgresql.conf"))

      assert_includes conf, "listen_addresses = '127.0.0.1'"
      assert_includes conf, "port = 54421"
    end
  end
end
