# frozen_string_literal: true

require "English"

module Yardwork
  module CLI
    module Commands
      class Exec < Base
        def run
          use_lock = false
          cmd = extract_command_with_flags do |flag|
            case flag
            when "--lock" then use_lock = true
            when "-h", "--help"
              print_line("Usage: yardwork exec [--lock] -- <command...>")
              return Errors::EXIT_OK
            else
              raise UsageError, "Unknown option '#{flag}'. Usage: yardwork exec [--lock] -- <command...>"
            end
          end

          raise UsageError, "Usage: yardwork exec [--lock] -- <command...>" if cmd.empty?

          env = toolchain.augmented_env(worktree_env_file.read)
          if use_lock
            LockRunner.for_worktree(repo.root).run(cmd, env: env, chdir: repo.root)
          else
            system(env, *cmd, chdir: repo.root)
            $CHILD_STATUS ? $CHILD_STATUS.exitstatus || 1 : 1
          end
        end

        private

        def extract_command_with_flags
          args = @argv.dup
          while !args.empty? && args.first.start_with?("-")
            token = args.shift
            break if token == "--"

            yield token
          end
          args
        end
      end
    end
  end
end
