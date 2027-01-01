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
end
