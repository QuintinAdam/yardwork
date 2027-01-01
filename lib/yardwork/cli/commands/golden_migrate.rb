# frozen_string_literal: true

module Yardwork
  module CLI
    module Commands
      class GoldenMigrate < Base
        def run
          base_ref = nil
          allow_diverged = false
          parser = OptionParser.new do |opts|
            opts.banner = "Usage: yardwork golden-migrate [--base REF] [--allow-diverged]"
            opts.on("--base REF", "Reference branch to check divergence against") { |ref| base_ref = ref }
            opts.on("--allow-diverged", "Allow migrating when HEAD has diverged from base") { allow_diverged = true }
          end
          return Errors::EXIT_OK if parse_options!(parser)

          golden = GoldenCluster.new(repo: repo, config: config, toolchain: toolchain)
          result = golden.migrate(base_ref: base_ref, allow_diverged: allow_diverged)
          print_line("Golden cluster migrated at #{result[:golden_dir]}")
          Errors::EXIT_OK
        end
      end
    end
  end
end
