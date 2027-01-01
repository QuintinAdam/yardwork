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
          return Errors::EXIT_OK if parse_options!(parser)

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
          pg_port = parse_port(env["WORKTREE_PG_PORT"])
          redis_port = parse_port(env["WORKTREE_REDIS_PORT"])

          {
            path: worktree.path,
            branch: worktree.branch || (worktree.detached ? "detached" : nil),
            main: GitRepo.canonical(worktree.path) == repo.main_root,
            slot: parse_slot(env["WORKTREE_SLOT"]),
            rails_port: parse_port(env["PORT"]),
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
          rows = report[:worktrees].map { |wt| format_row(wt) }
          headers = %w[SLOT BRANCH RAILS POSTGRES REDIS PATH]
          widths = headers.each_with_index.map do |header, idx|
            [header.length, *rows.map { |row| row[idx].length }].max
          end

          print_table_row(headers, widths)
          print_table_row(widths.map { |w| "-" * w }, widths)
          rows.each { |row| print_table_row(row, widths) }
          print_line("")
          print_line(summary_line(report))
        end

        def format_row(worktree)
          slot_label = worktree[:slot].nil? ? "-" : worktree[:slot].to_s
          rails_label = rails_port_label(worktree)
          pg_label = worktree[:postgres] ? "#{worktree[:postgres][:state]}:#{worktree[:postgres][:port]}" : "-"
          redis_label = worktree[:redis] ? "#{worktree[:redis][:state]}:#{worktree[:redis][:port]}" : "-"
          [slot_label, worktree[:branch] || "-", rails_label, pg_label, redis_label, shorten_home(worktree[:path])]
        end

        def rails_port_label(worktree)
          return worktree[:rails_port].to_s if worktree[:rails_port]

          "-"
        end

        def print_table_row(cols, widths)
          padded = cols.each_with_index.map do |col, idx|
            idx == cols.length - 1 ? col : col.ljust(widths[idx])
          end
          print_line(padded.join("  "))
        end

        def shorten_home(path)
          home = ENV.fetch("HOME", "")
          return path if home.empty? || !path.start_with?("#{home}/")

          "~#{path.delete_prefix(home)}"
        end

        def summary_line(report)
          parts = ["Orphans: #{report[:orphans].length}"]
          shm = report.dig(:system_limits, :shm)
          parts << "SysV SHM: #{shm[:used]}/#{shm[:max]} used (#{shm[:free]} free)" if shm && shm[:available]
          parts << "CoW: #{CopyOnWrite.strategy}"
          parts << "Golden: #{report[:golden][:built_at] || "missing"}"
          parts.join(" | ")
        end
      end
    end
  end
end
