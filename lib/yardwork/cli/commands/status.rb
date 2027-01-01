# frozen_string_literal: true

require "json"

module Yardwork
  module CLI
    module Commands
      class Status < Base
        def run
          json_output = false
          parser = OptionParser.new do |opts|
            opts.banner = "Usage: yardwork status [--json]"
            opts.on("--json", "Output JSON status") { json_output = true }
          end
          return Errors::EXIT_OK if parse_options!(parser)

          data = collect_status
          if json_output
            print_json(data)
          else
            render_text(data)
          end
          Errors::EXIT_OK
        end

        private

        def collect_status
          env = worktree_env_file.read
          pg_port = parse_port(env["WORKTREE_PG_PORT"])
          redis_port = parse_port(env["WORKTREE_REDIS_PORT"])

          {
            worktree: repo.root,
            branch: repo.current_branch,
            main: repo.main?,
            initialized: !env.empty?,
            slot: parse_slot(env["WORKTREE_SLOT"]),
            cow_strategy: CopyOnWrite.strategy.to_s,
            ports: collect_ports(env),
            postgres: pg_port ? postgres_adapter(port: pg_port).status : nil,
            redis: redis_port ? redis_adapter(port: redis_port).status : nil,
            dev_database_url: env["DEV_DATABASE_URL"],
            test_database_url: env["TEST_DATABASE_URL"],
            redis_url: env["REDIS_URL"]
          }
        end

        def collect_ports(env)
          ports = {}
          env.each do |k, v|
            ports[k] = v.to_i if (k == "PORT" || k.end_with?("_PORT")) && v.match?(/\A\d+\z/)
          end
          ports
        end

        def render_text(data)
          print_line("Worktree:   #{data[:worktree]} (#{data[:branch] || "detached"})")
          unless data[:initialized]
            print_line("State:      uninitialized (run `yardwork up`)")
            return
          end

          print_line("Slot:       #{data[:slot]} | CoW: #{data[:cow_strategy]}")
          print_line("Rails Port: http://127.0.0.1:#{data[:ports]["PORT"]}") if data[:ports]["PORT"]
          render_service_lines(data)
          render_custom_ports(data[:ports])
          print_line("Env File:   .worktree/env")
        end

        def render_service_lines(data)
          if data[:postgres]
            pg = data[:postgres]
            print_line("Postgres:   #{pg[:state]} (port #{pg[:port]}, pid #{pg[:pid] || "-"})")
          end
          print_line("Dev DB:     #{data[:dev_database_url]}") if data[:dev_database_url]
          print_line("Test DB:    #{data[:test_database_url]}") if data[:test_database_url]
          return unless data[:redis]

          redis = data[:redis]
          url_suffix = data[:redis_url] ? ", #{data[:redis_url]}" : ""
          print_line("Redis:      #{redis[:state]} (port #{redis[:port]}, pid #{redis[:pid] || "-"}#{url_suffix})")
        end

        def render_custom_ports(ports)
          standard = %w[PORT WORKTREE_PG_PORT WORKTREE_REDIS_PORT]
          custom = ports.except(*standard)
          return if custom.empty?

          summary = custom.sort.map { |k, v| "#{k}=#{v}" }.join(", ")
          print_line("Custom:     #{summary}")
        end
      end
    end
  end
end
