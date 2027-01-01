# frozen_string_literal: true

require_relative "../test_helper"

# rubocop:disable-next Minitest/MultipleAssertions
class LockRunnerTest < Minitest::Test
  def test_serializes_concurrent_execution
    Dir.mktmpdir("yardwork-lock-") do |dir|
      runner = Yardwork::LockRunner.for_worktree(dir)
      events = []
      mutex = Mutex.new

      threads = 2.times.map do |idx|
        Thread.new do
          runner.with_lock do
            mutex.synchronize { events << "enter-#{idx}" }
            sleep(0.05)
            mutex.synchronize { events << "exit-#{idx}" }
          end
        end
      end
      threads.each(&:join)

      assert_equal 4, events.length
      assert events[0].start_with?("enter-")
      assert events[1].start_with?("exit-")
      assert events[2].start_with?("enter-")
      assert events[3].start_with?("exit-")
    end
  end

  def test_runs_command_and_returns_exit_status
    Dir.mktmpdir("yardwork-lock-cmd-") do |dir|
      runner = Yardwork::LockRunner.for_worktree(dir)

      assert_equal 0, runner.run(%w[ruby -e exit(0)])
      assert_equal 7, runner.run(%w[ruby -e exit(7)])
    end
  end
end
