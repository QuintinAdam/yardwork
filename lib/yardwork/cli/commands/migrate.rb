# frozen_string_literal: true

module Yardwork
  module CLI
    module Commands
      class Migrate < Base
        def run
          parser = OptionParser.new do |opts|
            opts.banner = "Usage: yardwork migrate"
          end
          return Errors::EXIT_OK if parse_options!(parser)

          env = worktree_env_file.read
          raise GuardError, "Worktree is not initialized. Run `yardwork up` first." if env.empty?

          run_rails_migrate!(env)
          print_line("Migrations complete.")
          Errors::EXIT_OK
        end
      end
    end
  end
end
