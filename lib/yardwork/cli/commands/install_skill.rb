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
          parse_options!(parser)

          result = Yardwork::SkillInstaller.install(repo.root, agent: agent, with_hooks: with_hooks, force: force)
          agents = Array(result[:agents]).join(", ")
          print_line(
            "Installed Yardwork skill for #{agents} " \
            "(#{Array(result[:installed]).size} installed, #{Array(result[:skipped]).size} skipped)"
          )
          Errors::EXIT_OK
        rescue LoadError
          raise PrerequisiteError, "Yardwork::SkillInstaller is not available in this installation."
        end
      end
    end
  end
end
