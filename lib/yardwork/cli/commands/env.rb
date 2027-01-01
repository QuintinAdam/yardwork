# frozen_string_literal: true

module Yardwork
  module CLI
    module Commands
      class Env < Base
        def run
          format_name = "sh"
          parser = OptionParser.new do |opts|
            opts.banner = "Usage: yardwork env [--format sh|fish|json]"
            opts.on("--format FMT", "Output format: sh, fish, or json") { |fmt| format_name = fmt }
          end
          return Errors::EXIT_OK if parse_options!(parser)

          values = worktree_env_file.read
          raise GuardError, "Worktree is not initialized. Run `yardwork up` first." if values.empty?

          print_line(EnvFile.format(values, format_name))
          Errors::EXIT_OK
        end
      end
    end
  end
end
