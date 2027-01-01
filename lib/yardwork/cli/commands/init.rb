# frozen_string_literal: true

require "fileutils"
require "yaml"

module Yardwork
  module CLI
    module Commands
      class Init < Base
        def run
          force = false
          parser = OptionParser.new do |opts|
            opts.banner = "Usage: yardwork init [--force]"
            opts.on("--force", "Overwrite existing config/worktree.yml") { force = true }
          end
          return Errors::EXIT_OK if parse_options!(parser)

          config_path = File.join(repo.root, "config", "worktree.yml")
          if File.file?(config_path) && !force
            raise GuardError, "#{config_path} already exists. Pass --force to overwrite."
          end

          if repo.linked?
            print_error("yardwork: warning: running `init` inside a linked worktree (#{repo.root}); " \
                        "normally run from main checkout (#{repo.main_root}).")
          end

          FileUtils.mkdir_p(File.dirname(config_path))
          yaml = YAML.dump(Config.defaults_for(repo.root))
          File.write(config_path, yaml)
          ensure_gitignore_entry!
          print_line("Wrote #{config_path}")
          Errors::EXIT_OK
        end

        private

        def ensure_gitignore_entry!
          gitignore = File.join(repo.root, ".gitignore")
          existing = File.file?(gitignore) ? File.read(gitignore) : ""
          return if existing.lines.any? { |line| %w[.worktree .worktree/].include?(line.strip) }

          separator = existing.empty? || existing.end_with?("\n") ? "" : "\n"
          File.write(gitignore, "#{existing}#{separator}.worktree/\n")
          print_line("Added .worktree/ to #{gitignore}")
        end
      end
    end
  end
end
