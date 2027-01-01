# frozen_string_literal: true

require_relative "../test_helper"

class SlotAllocatorTest < Minitest::Test
  def test_assigns_slot_zero_to_main_and_lowest_free_slots_to_linked_worktrees
    with_temp_git_repo do |main_dir|
      write_slot_config(main_dir)
      repo = Yardwork::GitRepo.new(main_dir)
      cfg = Yardwork::Config.load(main_dir)

      assert_equal 0, Yardwork::SlotAllocator.new(repo: repo, config: cfg).allocate_for_current[:slot]
      verify_linked_slot_allocation(repo, cfg)
    end
  end

  def test_clears_stale_lock_directory
    with_temp_git_repo do |main_dir|
      repo = Yardwork::GitRepo.new(main_dir)
      cfg = Yardwork::Config.load(main_dir)
      allocator = Yardwork::SlotAllocator.new(repo: repo, config: cfg)
      FileUtils.mkdir_p(allocator.lock_path)
      old_time = Time.now - 300
      File.utime(old_time, old_time, allocator.lock_path)

      assert_predicate allocator, :stale_lock?
      assert allocator.clear_stale_lock!
      refute_path_exists allocator.lock_path
    end
  end

  def test_treats_dead_pid_lock_as_stale_and_recovers
    with_temp_git_repo do |main_dir|
      repo = Yardwork::GitRepo.new(main_dir)
      cfg = Yardwork::Config.load(main_dir)
      allocator = Yardwork::SlotAllocator.new(repo: repo, config: cfg)
      FileUtils.mkdir_p(allocator.lock_path)
      File.write(File.join(allocator.lock_path, "pid"), "99999999\n")

      assert_predicate allocator, :stale_lock?
      entered = false
      allocator.with_lock { entered = true }

      assert entered
      refute_path_exists allocator.lock_path
    end
  end

  private

  def write_slot_config(main_dir)
    FileUtils.mkdir_p(File.join(main_dir, "config"))
    rails_base = 14_000 + (Process.pid % 1000)
    pg_base = 55_000 + (Process.pid % 1000)
    redis_base = 16_000 + (Process.pid % 1000)
    yaml = "ports:\n  rails: #{rails_base}\n  postgres: #{pg_base}\n  redis: #{redis_base}\nredis:\n  enabled: false\n"
    File.write(File.join(main_dir, "config", "worktree.yml"), yaml)
  end

  def verify_linked_slot_allocation(repo, cfg)
    wt1 = repo.sibling_path_for("slot-one")
    wt2 = repo.sibling_path_for("slot-two")
    repo.add_worktree(path: wt1, branch: "slot-one")
    repo.add_worktree(path: wt2, branch: "slot-two")

    r1 = Yardwork::GitRepo.new(wt1)
    a1 = Yardwork::SlotAllocator.new(repo: r1, config: cfg)
    alloc1 = a1.with_lock { a1.allocate_for_current }

    assert_equal 1, alloc1[:slot]
    Yardwork::EnvFile.new(r1.env_file_path).write(
      Yardwork::EnvFile.build_linked_env(config: cfg, slot: alloc1[:slot], ports: alloc1[:ports])
    )

    a2 = Yardwork::SlotAllocator.new(repo: Yardwork::GitRepo.new(wt2), config: cfg)

    assert_equal 2, a2.with_lock { a2.allocate_for_current }[:slot]
  ensure
    repo.remove_worktree(wt1, force: true) if wt1 && File.exist?(wt1)
    repo.remove_worktree(wt2, force: true) if wt2 && File.exist?(wt2)
  end
end
