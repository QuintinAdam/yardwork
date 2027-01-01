# frozen_string_literal: true

require "json"

module Yardwork
  module CLI
    module Commands
      class List < Base
        def run
          json_output = false
          parser = OptionParser.new do |opts|
            opts.banner = "Usage: yardwork list [--json]"
            opts.on("--json", "Output JSON listing") { json_output = true }
          end
          parse_options!(parser)

          report = collect_list
          if json_output
            print_json(report)
          else
            render_text(report)
          end
          Errors::EXIT_OK
        end

        private

        def collect_list
          golden = GoldenCluster.new(repo: repo, config: config, toolchain: toolchain)
          pm = ProcessManager.new(toolchain: toolchain)
          orphans = pm.orphaned_service_processes(repo)
          {
            worktrees: repo.worktree_list.map { |wt| summarize_worktree(wt) },
            golden: { dir: golden.dir, exists: golden.exists?, built_at: golden.metadata["built_at"] },
            system_limits: SystemLimits.snapshot,
            orphans: orphans
          }
        end

        def summarize_worktree(worktree)
          env_path = File.join(worktree.path, ".worktree", "env")
          env = File.file?(env_path) ? EnvFile.new(env_path).read : {}
          pg_port = env["WORKTREE_PG_PORT"]&.to_i
          redis_port = env["WORKTREE_REDIS_PORT"]&.to_i

          {
            path: worktree.path,
            branch: worktree.branch || (worktree.detached ? "detached" : nil),
            main: GitRepo.canonical(worktree.path) == repo.main_root,
            slot: env["WORKTREE_SLOT"]&.to_i,
            initialized: !env.empty?,
            postgres: pg_status_for(worktree.path, pg_port),
            redis: redis_status_for(worktree.path, redis_port)
          }
        end

        def pg_status_for(wt_path, pg_port)
          return nil unless pg_port

          data_dir = File.join(wt_path, ".worktree", "pg")
          Adapters::Postgres.new(data_dir: data_dir, port: pg_port, config: config, toolchain: toolchain).status
        end

        def redis_status_for(wt_path, redis_port)
          return nil unless redis_port

          state_dir = File.join(wt_path, ".worktree", "redis")
          Adapters::Redis.new(state_dir: state_dir, port: redis_port, toolchain: toolchain).status
        end

        def render_text(report)
          report[:worktrees].each do |wt|
            slot_label = wt[:slot].nil? ? "-" : wt[:slot].to_s
            pg_label = wt[:postgres] ? "#{wt[:postgres][:state]}:#{wt[:postgres][:port]}" : "-"
            redis_label = wt[:redis] ? "#{wt[:redis][:state]}:#{wt[:redis][:port]}" : "-"
            print_line("slot=#{slot_label} branch=#{wt[:branch]} pg=#{pg_label} redis=#{redis_label} path=#{wt[:path]}")
          end
          print_line("Orphans: #{report[:orphans].length} | Golden: #{report[:golden][:built_at] || "missing"}")
        end
      end
    end
  end
end
