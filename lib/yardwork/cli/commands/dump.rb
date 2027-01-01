# frozen_string_literal: true

module Yardwork
  module CLI
    module Commands
      class Dump < Base
        def run
          parser = OptionParser.new do |opts|
            opts.banner = "Usage: yardwork dump"
          end
          parse_options!(parser)

          env = worktree_env_file.read
          pg_port = env["WORKTREE_PG_PORT"]
          raise GuardError, "Worktree is not initialized. Run `yardwork up` first." unless pg_port

          dumper = SchemaDumper.new(repo: repo, config: config, toolchain: toolchain)
          path = dumper.dump!(pg_port: pg_port.to_i)
          print_line("Schema dumped to #{path}")
          Errors::EXIT_OK
        end
      end
    end
  end
end
