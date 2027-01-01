# frozen_string_literal: true

module Yardwork
  module CLI
    module Commands
      class Dump < Base
        def run
          parser = OptionParser.new do |opts|
            opts.banner = "Usage: yardwork dump"
          end
          return Errors::EXIT_OK if parse_options!(parser)

          env = worktree_env_file.read
          pg_port = parse_port(env["WORKTREE_PG_PORT"])
          raise GuardError, "Worktree is not initialized. Run `yardwork up` first." unless pg_port

          dumper = SchemaDumper.new(repo: repo, config: config, toolchain: toolchain)
          path = dumper.dump!(pg_port: pg_port)
          if path
            print_line("Schema dumped to #{path}")
          else
            print_line("Verified scratch schema load (no Rails app detected; nothing dumped).")
          end
          Errors::EXIT_OK
        end
      end
    end
  end
end
