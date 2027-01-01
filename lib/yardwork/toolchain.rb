# frozen_string_literal: true

require "open3"

module Yardwork
  class Toolchain
    PG_VERSIONS = [18, 17, 16, 15, 14].freeze
    PG_SEARCH_DIRS = [
      *PG_VERSIONS.map { |v| "/opt/homebrew/opt/postgresql@#{v}/bin" },
      *PG_VERSIONS.map { |v| "/usr/local/opt/postgresql@#{v}/bin" },
      *PG_VERSIONS.map { |v| "/usr/lib/postgresql/#{v}/bin" },
      "/nix/var/nix/profiles/default/bin"
    ].freeze

    attr_reader :repo_root, :config

    def initialize(repo_root:, config: nil)
      @repo_root = repo_root
      @config = config
    end

    def pg_bin_dir
      @pg_bin_dir ||= detect_pg_bin_dir
    end

    def pg_tool(name)
      dir = pg_bin_dir
      return nil unless dir

      candidate = File.join(dir, name)
      File.executable?(candidate) ? candidate : nil
    end

    def pg_tool!(name)
      path = pg_tool(name)
      return path if path

      raise PrerequisiteError,
            "PostgreSQL tool '#{name}' not found (dir: #{pg_bin_dir || "none"}). " \
            "Install PostgreSQL 14–18 or set WORKTREE_PG_BIN."
    end

    def pg_version
      pg_ctl = pg_tool("pg_ctl")
      return nil unless pg_ctl

      out, _err, status = Open3.capture3(pg_ctl, "--version")
      return nil unless status.success?

      out.strip
    rescue Errno::ENOENT
      nil
    end

    def redis_server
      find_in_path("redis-server")
    end

    def redis_server!
      redis_server || raise(PrerequisiteError, "redis-server not found in PATH.")
    end

    def redis_cli
      find_in_path("redis-cli")
    end

    def lsof_path
      find_in_path("lsof")
    end

    def ss_path
      find_in_path("ss")
    end

    def git_path
      find_in_path("git")
    end

    def version_manager_bins
      return [] unless version_file?

      home = ENV.fetch("HOME", "")
      candidates = [
        File.join(home, ".local", "share", "mise", "shims"),
        File.join(home, ".rbenv", "shims"),
        File.join(home, ".asdf", "shims")
      ]
      candidates.select { |dir| File.directory?(dir) }
    end

    def augmented_env(base_env = {})
      parts = []
      parts << pg_bin_dir if pg_bin_dir
      parts.concat(version_manager_bins)
      parts << ENV.fetch("PATH", "")
      env = base_env.transform_keys(&:to_s)
      env["PATH"] = parts.reject(&:empty?).uniq.join(File::PATH_SEPARATOR)
      env
    end

    private

    def detect_pg_bin_dir
      env_override = ENV.fetch("WORKTREE_PG_BIN", nil)
      return env_override if valid_pg_bin_dir?(env_override)

      cfg_dir = @config&.postgres_bin_dir
      return cfg_dir if cfg_dir && cfg_dir != "auto" && valid_pg_bin_dir?(cfg_dir)

      # Prefer an active complete PostgreSQL toolchain in PATH before scanning system directories.
      pg_ctl = find_in_path("pg_ctl")
      path_dir = pg_ctl ? File.dirname(pg_ctl) : nil
      return path_dir if valid_pg_bin_dir?(path_dir)

      nix_profile = File.join(ENV.fetch("HOME", ""), ".nix-profile", "bin")
      search = [*PG_SEARCH_DIRS, nix_profile]
      search.find { |dir| valid_pg_bin_dir?(dir) }
    end

    def valid_pg_bin_dir?(dir)
      return false if dir.nil? || dir.empty?

      File.directory?(dir) && File.executable?(File.join(dir, "pg_ctl")) && File.executable?(File.join(dir, "initdb"))
    end

    def version_file?
      return false unless @repo_root

      %w[.tool-versions .ruby-version mise.toml .mise.toml].any? { |f| File.file?(File.join(@repo_root, f)) }
    end

    def find_in_path(executable)
      ENV.fetch("PATH", "").split(File::PATH_SEPARATOR).each do |dir|
        next if dir.empty?

        candidate = File.join(dir, executable)
        return candidate if File.file?(candidate) && File.executable?(candidate)
      end
      nil
    end
  end
end
