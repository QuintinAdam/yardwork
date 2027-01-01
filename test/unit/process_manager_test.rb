# frozen_string_literal: true

require_relative "../test_helper"

# rubocop:disable-next Minitest/MultipleAssertions
class ProcessManagerTest < Minitest::Test
  def test_detects_agent_command_names
    pm = Yardwork::ProcessManager.new

    assert pm.agent_command?("claude")
    assert pm.agent_command?("/opt/bin/codex")
    assert pm.agent_command?("antigravity")
    assert pm.agent_command?("cursor")
    refute pm.agent_command?("ruby")
    refute pm.agent_command?("postgres")
  end

  def test_excludes_self_from_directory_processes
    Dir.mktmpdir("yardwork-pm-") do |raw|
      dir = File.realpath(raw)
      pm = Yardwork::ProcessManager.new
      pids = pm.processes_in_directory(dir).map { |entry| entry[:pid] }

      refute_includes pids, Process.pid
    end
  end

  def test_orphan_detection_ignores_standalone_sibling_git_repos_and_unrelated_paths
    with_temp_git_repo do |main_dir|
      sibling = "#{main_dir}-api"
      FileUtils.mkdir_p(File.join(sibling, ".git"))
      FileUtils.mkdir_p(File.join(sibling, ".worktree", "pg"))

      pm = Yardwork::ProcessManager.new
      prefix = "#{Yardwork::GitRepo.canonical(main_dir)}-"

      # Standalone sibling repo with .git directory must NEVER be flagged as orphaned.
      assert_nil pm.send(:extract_deleted_worktree_path, "#{sibling}/.worktree/pg/PG_VERSION", prefix, [main_dir])

      # Path outside .worktree/pg or .worktree/redis must NOT be flagged even if .git is absent.
      deleted_other = "#{main_dir}-deleted"

      assert_nil pm.send(:extract_deleted_worktree_path, "#{deleted_other}/tmp/cache", prefix, [main_dir])
      assert_nil pm.send(:extract_deleted_worktree_path, "#{deleted_other}/foo/bar/.worktree/postgres.log", prefix,
                         [main_dir])

      # Genuine deleted worktree PG file IS flagged.
      assert_equal deleted_other,
                   pm.send(:extract_deleted_worktree_path, "#{deleted_other}/.worktree/pg/PG_VERSION", prefix,
                           [main_dir])
    ensure
      FileUtils.rm_rf(sibling) if sibling
    end
  end
end
