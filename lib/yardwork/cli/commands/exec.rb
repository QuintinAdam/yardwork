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

          loaded_env = filter_env_for_switches(worktree_env_file.read)
          if loaded_env.empty? && repo.linked? && config.guard?("require_isolation_in_worktrees") &&
             ENV["WORKTREE_SHARED_DB"] != "1" && ENV["DATABASE_URL"].to_s.empty?
            raise GuardError,
                  "Worktree is not initialized. Run `bin/worktree up` first " \
                  "(or set WORKTREE_SHARED_DB=1 / DATABASE_URL)."
          end

          env = toolchain.augmented_env(loaded_env)
          env["PATH"] = loaded_env["PATH"] if loaded_env["PATH"] && !loaded_env["PATH"].empty?
          if use_lock
            LockRunner.for_worktree(repo.root).run(cmd, env: env, chdir: repo.root)
          else
            system(env, *cmd, chdir: repo.root)
            LockRunner.status_exit_code($CHILD_STATUS)
          end
        end

        private

        def filter_env_for_switches(values)
          skipped = Set.new
          config.env_switches.each do |switch_key, target_keys|
            Array(target_keys).each { |k| skipped << k.to_s } if ENV[switch_key.to_s] == "1"
          end
          values.each_with_object({}) do |(key, value), acc|
            next if skipped.include?(key)
            next if key.end_with?("_URL") && Rails::WorktreeEnv.localhost_url?(ENV.fetch(key, nil))

            acc[key] = value
          end
        end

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
