# frozen_string_literal: true

require "pathname"
require "rails/generators"

module Yardwork
  module Generators
    class InstallGenerator < ::Rails::Generators::Base
      source_root File.expand_path("templates", __dir__)

      desc "Installs Yardwork configuration, binstub, gitignore entry, and optional Rails boot hook."

      class_option :with_skill, type: :boolean, default: false,
                                desc: "Install bundled AI agent skill pack"
      class_option :with_hooks, type: :boolean, default: false,
                                desc: "Install PreToolUse safety hooks alongside --with-skill"
      class_option :agent, type: :string, default: "all",
                           desc: "Target AI agent for --with-skill (all, claude, antigravity, codex, cursor)"
      class_option :skip_boot, type: :boolean, default: false,
                               desc: "Skip injecting require 'yardwork/rails/boot' into config/boot.rb"
      class_option :binstub, type: :string, default: "bin/worktree",
                             desc: "Destination path for the Yardwork binstub"

      def create_worktree_config
        template "worktree.yml.tt", "config/worktree.yml"
      end

      def create_binstub
        binstub_path = options[:binstub]
        template "bin_worktree.tt", binstub_path
        chmod binstub_path, 0o755
      end

      def update_gitignore
        gitignore_path = File.join(destination_root, ".gitignore")
        entry = ".worktree/"

        if File.file?(gitignore_path)
          content = File.read(gitignore_path)
          return if content.lines.any? { |line| %w[.worktree .worktree/].include?(line.strip) }

          prefix = content.empty? || content.end_with?("\n") ? "" : "\n"
          append_to_file ".gitignore", "#{prefix}#{entry}\n"
        else
          create_file ".gitignore", "#{entry}\n"
        end
      end

      def inject_boot_require
        return if options[:skip_boot]

        boot_path = File.join(destination_root, "config", "boot.rb")
        return unless File.file?(boot_path)

        content = File.read(boot_path)
        boot_line = 'require "yardwork/rails/boot"'
        return if content.include?(boot_line) || content.include?("require 'yardwork/rails/boot'")

        if content.include?("Bundler.require")
          inject_into_file "config/boot.rb", "#{boot_line}\n", before: /Bundler\.require/
        elsif content.match?(%r{require\s+["']bundler/setup["']})
          inject_into_file "config/boot.rb", "\n#{boot_line}\n", after: %r{require\s+["']bundler/setup["'].*\n?}
        else
          prefix = content.empty? || content.end_with?("\n") ? "" : "\n"
          append_to_file "config/boot.rb", "#{prefix}#{boot_line}\n"
        end
      end

      def install_agent_skill
        return unless options[:with_skill]

        report = Yardwork::SkillInstaller.install(
          destination_root,
          agent: options[:agent],
          with_hooks: options[:with_hooks]
        )
        Array(report[:installed]).each { |path| say_status :skill, path, :green }
        Array(report[:hooks_updated]).each { |path| say_status :hooks, path, :green }
      end

      def print_next_steps
        say ""
        say "Yardwork installed for #{app_name}!", :green
        say ""
        say "Next steps:"
        say "  1. Wire config/database.yml (explicit DATABASE_URL wins; falls back on main checkout):"
        say "       development:"
        say "         url: <%= ENV[\"DATABASE_URL\"] || ENV.fetch(\"DEV_DATABASE_URL\", " \
            "\"postgres://127.0.0.1:5432/#{app_name}_development\") %>"
        say "       test:"
        say "         url: <%= ENV[\"DATABASE_URL\"] || ENV.fetch(\"TEST_DATABASE_URL\", " \
            "\"postgres://127.0.0.1:5432/#{app_name}_test\") %>"
        say ""
        say "  2. Verify prerequisites and build your golden cluster:"
        say "       #{options[:binstub]} doctor && #{options[:binstub]} golden"
        say ""
      end

      private

      def app_name
        @app_name ||= detect_app_name
      end

      def schema_format
        @schema_format ||=
          File.file?(File.join(destination_root, "db", "structure.sql")) ? "structure_sql" : "schema_rb"
      end

      def preserve_schema_on_migrate?
        schema_format == "structure_sql"
      end

      def redis_enabled
        @redis_enabled ||= gemfile_matches?(/^\s*gem\s+["'](?:redis|sidekiq)["']/)
      end

      def pg_bin_dir
        @pg_bin_dir ||= detect_pg_bin_dir
      end

      def max_locks_per_transaction
        @max_locks_per_transaction ||= gemfile_matches?(/^\s*gem\s+["'](?:ros-)?apartment["']/) ? 1024 : 256
      end

      def gemfile_relative_path
        root_path = Pathname.new(destination_root).expand_path
        binstub_dir = Pathname.new(options[:binstub].to_s).expand_path(root_path).dirname
        gemfile_path = root_path.join("Gemfile")
        gemfile_path.relative_path_from(binstub_dir).to_s
      end

      def detect_app_name
        app_rb = File.join(destination_root, "config", "application.rb")
        if File.file?(app_rb)
          match = File.read(app_rb).match(/^\s*module\s+([A-Z][A-Za-z0-9_]*)/)
          return sanitize_name(underscore(match[1])) if match
        end

        if defined?(::Rails.application) && ::Rails.application
          parent_name = ::Rails.application.class.module_parent_name
          return sanitize_name(underscore(parent_name)) if parent_name && !parent_name.empty?
        end

        sanitize_name(File.basename(destination_root))
      end

      def detect_pg_bin_dir
        if defined?(Yardwork::Toolchain)
          detected = Yardwork::Toolchain.new(repo_root: destination_root).pg_bin_dir
          return detected if detected && !detected.empty?
        end

        "auto"
      rescue StandardError
        "auto"
      end

      def gemfile_matches?(pattern)
        gemfile_path = File.join(destination_root, "Gemfile")
        return false unless File.file?(gemfile_path)

        File.read(gemfile_path).match?(pattern)
      end

      def underscore(name)
        name.to_s
            .gsub(/([A-Z]+)([A-Z][a-z])/, '\1_\2')
            .gsub(/([a-z\d])([A-Z])/, '\1_\2')
            .tr("-", "_")
            .downcase
      end

      def sanitize_name(name)
        cleaned = name.to_s.downcase.gsub(/[^a-z0-9_]+/, "_").gsub(/\A_+|_+\z/, "")
        cleaned.empty? ? "app" : cleaned
      end
    end
  end
end
