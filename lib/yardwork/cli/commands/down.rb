# frozen_string_literal: true

require "fileutils"

module Yardwork
  module CLI
    module Commands
      class Down < Base
        def run
          remove_worktree = false
          force = false
          parser = OptionParser.new do |opts|
            opts.banner = "Usage: yardwork down [--remove [--force]]"
            opts.on("--remove", "Also remove the git worktree directory") { remove_worktree = true }
            opts.on("--force", "Bypass dirty worktree check when removing") { force = true }
          end
          return Errors::EXIT_OK if parse_options!(parser)

          prev_pipe = Signal.trap("PIPE", "IGNORE")
          teardown!(remove_worktree: remove_worktree, force: force)
          Errors::EXIT_OK
        ensure
          Signal.trap("PIPE", prev_pipe) if prev_pipe
        end

        private

        def teardown!(remove_worktree:, force:)
          pm = ProcessManager.new(toolchain: toolchain)
          guard_removal!(pm, force: force) if remove_worktree

          env = worktree_env_file.read
          run_hooks!(config.before_down_hooks, env: env) unless config.before_down_hooks.empty?

          stop_worktree_services!(pm, env, stop_cwd_processes: remove_worktree)
          FileUtils.rm_rf(repo.worktree_state_dir)
          print_line("Stopped services and removed #{repo.worktree_state_dir}")

          return unless remove_worktree

          repo.remove_worktree(repo.root, force: force)
          print_line("Removed git worktree #{repo.root}")
        end

        def guard_removal!(process_manager, force:)
          raise GuardError, "Refusing to remove the main checkout." if repo.main?

          agents = process_manager.live_agents_in(repo.root)
          unless agents.empty?
            names = agents.map { |a| "#{a[:command]}(#{a[:pid]})" }.join(", ")
            raise GuardError, "Refusing to remove worktree while AI agent process is active: #{names}."
          end

          return if force || !repo.dirty?

          raise GuardError, "Worktree has uncommitted changes. Commit/stash them or pass --force."
        end

        def stop_worktree_services!(process_manager, env, stop_cwd_processes:)
          pg_port = parse_port(env["WORKTREE_PG_PORT"])
          redis_port = parse_port(env["WORKTREE_REDIS_PORT"])

          if pg_port
            pg = postgres_adapter(port: pg_port)
            if pg.running?
              pg.drop_all_databases!
              unless pg.stop! || !pg.running?
                raise Error, "Failed to stop PostgreSQL on port #{pg_port}; leaving #{repo.worktree_state_dir} intact."
              end
            end
          end

          redis_adapter(port: redis_port).stop! if redis_port
          # Only stop arbitrary CWD processes when removing the worktree (after live_agents_in passed).
          process_manager.stop_processes_in(repo.root) if stop_cwd_processes
        end
      end
    end
  end
end
