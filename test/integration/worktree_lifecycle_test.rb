# frozen_string_literal: true

require_relative "../test_helper"

# rubocop:disable-next Minitest/MultipleAssertions
class WorktreeLifecycleIntegrationTest < Minitest::Test
  def setup
    @toolchain = Yardwork::Toolchain.new(repo_root: Dir.pwd)
    skip "PostgreSQL binaries not available" unless @toolchain.pg_tool("initdb") && @toolchain.pg_tool("pg_ctl")
    skip "redis-server not available" unless @toolchain.redis_server
  end

  def test_full_parallel_worktree_lifecycle
    with_temp_git_repo do |main_dir|
      golden_home = File.join(File.dirname(main_dir), "golden-home-#{Process.pid}")
      base_port = find_free_port_base
      rails_base = 4200 + (Process.pid % 500)
      pg_base = base_port.between?(5400, 5500) ? 55_100 : 54_800 + (Process.pid % 400)
      redis_base = 6700 + (Process.pid % 400)

      write_test_config(main_dir, rails_base: rails_base, pg_base: pg_base, redis_base: redis_base)
      run_git!(main_dir, "add", "config/worktree.yml")
      run_git!(main_dir, "commit", "-m", "Add worktree config")

      wt1_path = nil
      wt2_path = nil
      orphan_redis = nil

      with_env("WORKTREE_GOLDEN_HOME" => golden_home, "YARDWORK_GOLDEN_HOME" => nil) do
        repo = Yardwork::GitRepo.new(main_dir)
        wt1_path = repo.sibling_path_for("feat-alpha")
        wt2_path = repo.sibling_path_for("feat-beta")

        assert_doctor_and_golden(main_dir)

        repo.add_worktree(path: wt1_path, branch: "feat-alpha")
        repo.add_worktree(path: wt2_path, branch: "feat-beta")

        results = run_concurrent_up(wt1_path, wt2_path)

        assert_distinct_slots_and_ports(wt1_path, wt2_path, results, pg_base: pg_base, redis_base: redis_base)
        assert_status_list_env_and_exec(wt1_path, main_dir)

        orphan_redis = assert_prune_handles_stale_lock_and_orphan(repo, main_dir, redis_base + 50)
        assert_safe_down_and_remove(wt1_path, wt2_path)
      ensure
        cleanup_worktrees(main_dir, [wt1_path, wt2_path])
        orphan_redis&.stop!
        FileUtils.rm_rf(golden_home)
      end
    end
  end

  private

  def write_test_config(main_dir, rails_base:, pg_base:, redis_base:)
    FileUtils.mkdir_p(File.join(main_dir, "config"))
    yaml = <<~YAML
      app_name: yw_int_test
      base_branch: main
      ports:
        rails: #{rails_base}
        postgres: #{pg_base}
        redis: #{redis_base}
        custom:
          vite: #{rails_base + 1000}
      postgres:
        shared_port: 5432
        main_checkout_test_cluster: false
      redis:
        enabled: true
    YAML
    File.write(File.join(main_dir, "config", "worktree.yml"), yaml)
  end

  def assert_doctor_and_golden(main_dir)
    code, out, err = run_cli("doctor", "--json", cwd: main_dir)

    assert_equal 0, code, "doctor failed: #{err}\n#{out}"
    report = JSON.parse(out)

    assert report["ok"]

    code, out, err = run_cli("golden", "--from-schema", cwd: main_dir)

    assert_equal 0, code, "golden failed: #{err}\n#{out}"
    assert_includes out, "source: schema"
  end

  def run_concurrent_up(wt1_path, wt2_path)
    threads = [wt1_path, wt2_path].map do |wt|
      Thread.new { run_cli("up", cwd: wt) }
    end
    threads.map(&:value)
  end

  def assert_distinct_slots_and_ports(wt1_path, wt2_path, results, pg_base:, redis_base:)
    results.each do |code, out, err|
      assert_equal 0, code, "concurrent up failed: #{err}\n#{out}"
    end

    e1 = Yardwork::EnvFile.new(File.join(wt1_path, ".worktree", "env")).read
    e2 = Yardwork::EnvFile.new(File.join(wt2_path, ".worktree", "env")).read

    slots = [e1["WORKTREE_SLOT"].to_i, e2["WORKTREE_SLOT"].to_i].sort

    assert_equal [1, 2], slots

    pg_ports = [e1["WORKTREE_PG_PORT"].to_i, e2["WORKTREE_PG_PORT"].to_i].sort

    assert_equal [pg_base + 1, pg_base + 2], pg_ports
    refute_includes pg_ports, 5432

    redis_ports = [e1["WORKTREE_REDIS_PORT"].to_i, e2["WORKTREE_REDIS_PORT"].to_i].sort

    assert_equal [redis_base + 1, redis_base + 2], redis_ports

    assert_nil e1["DATABASE_URL"]
    assert_nil e2["DATABASE_URL"]
  end

  def assert_status_list_env_and_exec(wt1_path, main_dir)
    code, out, _err = run_cli("status", "--json", cwd: wt1_path)

    assert_equal 0, code
    st = JSON.parse(out)

    assert_equal "running", st.dig("postgres", "state")
    assert_equal "running", st.dig("redis", "state")

    code, out, _err = run_cli("list", "--json", cwd: main_dir)

    assert_equal 0, code
    listed = JSON.parse(out)

    assert_equal 3, listed["worktrees"].length

    %w[sh fish json].each do |fmt|
      code, out, _err = run_cli("env", "--format", fmt, cwd: wt1_path)

      assert_equal 0, code
      assert_includes out, "WORKTREE_PG_PORT"
    end

    code, _out, _err = run_cli("exec", "--lock", "--", "ruby", "-e", "exit(0)", cwd: wt1_path)

    assert_equal 0, code
  end

  def assert_prune_handles_stale_lock_and_orphan(repo, main_dir, orphan_port)
    lock_dir = File.join(repo.common_dir, Yardwork::SlotAllocator::LOCK_DIRNAME)
    FileUtils.mkdir_p(lock_dir)
    old = Time.now - 300
    File.utime(old, old, lock_dir)

    orphan_dir = repo.sibling_path_for("deleted-orphan")
    redis_state = File.join(orphan_dir, ".worktree", "redis")
    redis = Yardwork::Adapters::Redis.new(state_dir: redis_state, port: orphan_port, toolchain: @toolchain)
    redis.start!

    assert_predicate redis, :running?

    code, out, err = run_cli("prune", cwd: main_dir)

    assert_equal 0, code, "prune failed: #{err}\n#{out}"
    refute_path_exists lock_dir
    refute_predicate redis, :running?
    FileUtils.rm_rf(orphan_dir)
    redis
  end

  def assert_safe_down_and_remove(wt1_path, wt2_path)
    File.write(File.join(wt1_path, "dirty.txt"), "uncommitted\n")
    code, _out, err = run_cli("down", "--remove", cwd: wt1_path)

    assert_equal 3, code
    assert_includes err, "uncommitted"

    [wt1_path, wt2_path].each do |wt|
      code, out, err = run_cli("down", "--remove", "--force", cwd: wt)

      assert_equal 0, code, "down --remove --force failed: #{err}\n#{out}"
      refute_path_exists wt
    end
  end

  def cleanup_worktrees(main_dir, paths)
    repo = Yardwork::GitRepo.new(main_dir)
    paths.compact.each do |wt|
      next unless File.exist?(wt)

      run_cli("down", "--remove", "--force", cwd: wt)
      repo.remove_worktree(wt, force: true) if File.exist?(wt)
    rescue StandardError
      nil
    end
    repo.prune_worktrees
  end
end
