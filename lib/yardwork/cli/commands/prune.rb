# frozen_string_literal: true

require "open3"

module Yardwork
  module CLI
    module Commands
      class Prune < Base
        def run
          parser = OptionParser.new do |opts|
            opts.banner = "Usage: yardwork prune"
          end
          return Errors::EXIT_OK if parse_options!(parser)

          allocator = SlotAllocator.new(repo: repo, config: config, toolchain: toolchain)
          cleared_lock = allocator.clear_stale_lock!
          print_line("Cleared stale port allocation lock at #{allocator.lock_path}") if cleared_lock

          pm = ProcessManager.new(toolchain: toolchain)
          orphans = pm.orphaned_service_processes(repo)
          if orphans.empty?
            print_line("No orphaned PostgreSQL or Redis processes found.")
          else
            pids = orphans.map { |entry| entry[:pid] }
            pm.stop_pids(pids)
            orphans.each do |entry|
              print_line("Stopped orphaned #{entry[:command]} (pid #{entry[:pid]}, path #{entry[:path]})")
            end
          end

          repo.prune_worktrees
          report_scratch_shared_dbs
          Errors::EXIT_OK
        end

        private

        def report_scratch_shared_dbs
          psql = toolchain.pg_tool("psql")
          return unless psql

          sql = "SELECT datname FROM pg_database WHERE datistemplate = false AND datname <> 'postgres';"
          out, err, status = Open3.capture3(psql, "-h", "127.0.0.1", "-p", config.shared_port.to_s, "-Atc", sql,
                                            "postgres")
          unless status.success?
            detail = err.strip
            suffix = detail.empty? ? "" : " (#{detail})"
            print_error("yardwork: warning: could not inspect shared PostgreSQL on port #{config.shared_port}#{suffix}")
            return
          end

          permanent = config.permanent_shared_databases
          scratch = out.lines.map(&:strip).reject(&:empty?) - permanent
          return if scratch.empty?

          print_line("Scratch databases on shared port #{config.shared_port} (not auto-dropped): #{scratch.join(", ")}")
        end
      end
    end
  end
end
