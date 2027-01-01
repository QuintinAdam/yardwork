# frozen_string_literal: true

module Yardwork
  module CLI
    module Commands
      class InstallSkill < Base
        def run
          agent = "all"
          with_hooks = false
          force = false
          parser = OptionParser.new do |opts|
            opts.banner = "Usage: yardwork install-skill [--agent NAME] [--with-hooks] [--force]"
            opts.on("--agent NAME", "Target agent (all, claude, codex, antigravity, cursor)") { |a| agent = a }
            opts.on("--with-hooks", "Also install safety hooks") { with_hooks = true }
            opts.on("--force", "Overwrite existing skill files") { force = true }
          end
          return Errors::EXIT_OK if parse_options!(parser)

          result = Yardwork::SkillInstaller.install(repo.root, agent: agent, with_hooks: with_hooks, force: force)
          agents = Array(result[:agents]).join(", ")
          parts = [
            "#{Array(result[:installed]).size} installed",
            "#{Array(result[:skipped]).size} skipped"
          ]
          hooks_updated = Array(result[:hooks_updated]).size
          parts << "#{hooks_updated} hooks updated" if with_hooks || hooks_updated.positive?
          print_line("Installed Yardwork skill for #{agents} (#{parts.join(", ")})")
          Errors::EXIT_OK
        end
      end
    end
  end
end
