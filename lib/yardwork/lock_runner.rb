# frozen_string_literal: true

require "English"
require "fileutils"

module Yardwork
  class LockRunner
    DEFAULT_LOCK_FILE = "exec.lock"

    def initialize(lock_path)
      @lock_path = lock_path
    end

    def self.for_worktree(worktree_root)
      new(File.join(worktree_root, ".worktree", DEFAULT_LOCK_FILE))
    end

    def with_lock
      FileUtils.mkdir_p(File.dirname(@lock_path))
      File.open(@lock_path, File::RDWR | File::CREAT, 0o600) do |file|
        file.flock(File::LOCK_EX)
        begin
          yield
        ensure
          file.flock(File::LOCK_UN)
        end
      end
    end

    def self.status_exit_code(status)
      return 1 unless status
      return status.exitstatus if status.exitstatus
      return 128 + status.termsig if status.termsig

      1
    end

    def run(command, env: {}, chdir: nil)
      raise UsageError, "No command given to exec." if command.nil? || command.empty?

      with_lock do
        options = chdir ? { chdir: chdir } : {}
        system(env, *command, **options)
        self.class.status_exit_code($CHILD_STATUS)
      end
    end
  end
end
