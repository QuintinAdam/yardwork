# frozen_string_literal: true

module Yardwork
  module CLI
    module Commands
      class Golden < Base
        def run
          from_schema = false
          parser = OptionParser.new do |opts|
            opts.banner = "Usage: yardwork golden [--from-schema]"
            opts.on("--from-schema", "Build fresh cluster from schema instead of dumping shared PG") do
              from_schema = true
            end
          end
          return Errors::EXIT_OK if parse_options!(parser)

          golden = GoldenCluster.new(repo: repo, config: config, toolchain: toolchain)
          result = golden.build(from_schema: from_schema)
          print_line("Golden cluster ready at #{result[:golden_dir]} (source: #{result[:source]})")
          Errors::EXIT_OK
        end
      end
    end
  end
end
