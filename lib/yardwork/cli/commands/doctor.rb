# frozen_string_literal: true

require "json"

module Yardwork
  module CLI
    module Commands
      class Doctor < Base
        def run
          json_output = false
          parser = OptionParser.new do |opts|
            opts.banner = "Usage: yardwork doctor [--json]"
            opts.on("--json", "Output JSON report") { json_output = true }
          end
          return Errors::EXIT_OK if parse_options!(parser)

          report = Yardwork::Doctor.new(repo: repo, config: config, toolchain: toolchain).run
          if json_output
            print_json(report)
          else
            render_text(report)
          end
          report[:ok] ? Errors::EXIT_OK : Errors::EXIT_PREREQUISITE
        end

        private

        def render_text(report)
          report[:checks].each do |check|
            label = check[:status].upcase.ljust(4)
            print_line("[#{label}] #{check[:name]}: #{check[:detail]}")
          end
        end
      end
    end
  end
end
