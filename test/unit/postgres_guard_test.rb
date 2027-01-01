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
end
