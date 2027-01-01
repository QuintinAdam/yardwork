# frozen_string_literal: true

module Yardwork
  class Doctor
    Check = Struct.new(:name, :status, :detail, :required, keyword_init: true) do
      def to_h
        { name: name, status: status, detail: detail, required: required }
      end
    end

    REQUIRED_PG_TOOLS = %w[pg_ctl initdb psql createdb dropdb pg_dump pg_restore vacuumdb pg_isready].freeze

    attr_reader :repo, :config, :toolchain

    def initialize(repo:, config:, toolchain: nil)
      @repo = repo
      @config = config
      @toolchain = toolchain || Toolchain.new(repo_root: repo.root, config: config)
    end

    def run
      checks = [
        check_git,
        check_postgres,
        check_cow,
        check_redis,
        check_port_tool,
        check_shm,
        check_fds,
        check_golden
      ]
      checks.push(check_rails_boot, check_database_yml) if @config.rails_app?
      ok = checks.select(&:required).none? { |c| c.status == "fail" }
      { ok: ok, checks: checks.map(&:to_h) }
    end

    private

    def check_git
      path = @toolchain.git_path
      Check.new(name: "git", status: path ? "ok" : "fail", detail: path || "not found", required: true)
    end

    def check_postgres
      ver = @toolchain.pg_version
      dir = @toolchain.pg_bin_dir
      unless ver && dir
        return Check.new(name: "postgres", status: "fail", detail: "PostgreSQL binaries not found", required: true)
      end

      missing = REQUIRED_PG_TOOLS.reject { |tool| @toolchain.pg_tool(tool) }
      detail = missing.empty? ? "#{ver} (#{dir})" : "#{ver} (#{dir}) missing: #{missing.join(", ")}"
      Check.new(name: "postgres", status: missing.empty? ? "ok" : "fail", detail: detail, required: true)
    end

    def check_cow
      strat = CopyOnWrite.strategy
      status = %i[apfs_clonefile apfs_cp linux_reflink].include?(strat) ? "ok" : "warn"
      Check.new(name: "copy_on_write", status: status, detail: strat.to_s, required: false)
    end

    def check_redis
      unless @config.redis_enabled?
        return Check.new(name: "redis", status: "skip", detail: "disabled in config",
                         required: false)
      end

      path = @toolchain.redis_server
      Check.new(name: "redis", status: path ? "ok" : "fail", detail: path || "redis-server not found", required: true)
    end

    def check_port_tool
      tool = @toolchain.lsof_path || @toolchain.ss_path
      Check.new(name: "port_inspector", status: tool ? "ok" : "warn", detail: tool || "lsof/ss not found",
                required: false)
    end

    def check_shm
      info = SystemLimits.shm_status
      unless info[:available]
        return Check.new(name: "sysv_shm", status: "skip", detail: "not applicable on this OS",
                         required: false)
      end

      status = if info[:free] < 1
                 "fail"
               elsif info[:free] <= 2
                 "warn"
               else
                 "ok"
               end
      Check.new(name: "sysv_shm", status: status, detail: "#{info[:used]}/#{info[:max]} used (#{info[:free]} free)",
                required: false)
    end

    def check_fds
      info = SystemLimits.fd_status
      unless info[:available]
        return Check.new(name: "open_files", status: "skip", detail: "not applicable on this OS",
                         required: false)
      end

      ratio = info[:max].positive? ? info[:used].to_f / info[:max] : 0.0
      status = ratio >= 0.9 ? "warn" : "ok"
      Check.new(name: "open_files", status: status, detail: "#{info[:used]}/#{info[:max]} used", required: false)
    end

    def check_golden
      golden = GoldenCluster.new(repo: @repo, config: @config, toolchain: @toolchain)
      unless golden.exists?
        return Check.new(name: "golden_cluster", status: "warn",
                         detail: "missing at #{golden.dir} — run `yardwork golden`", required: false)
      end

      golden_ver = read_major_pg_version(File.join(golden.dir, "PG_VERSION"))
      tool_ver = read_major_pg_version_from_string(@toolchain.pg_version)
      if golden_ver && tool_ver && golden_ver != tool_ver
        return Check.new(name: "golden_cluster", status: "warn",
                         detail: "PG major mismatch (golden=#{golden_ver}, toolchain=#{tool_ver}) — " \
                                 "rebuild with `yardwork golden`",
                         required: false)
      end

      built = golden.metadata["built_at"] || "unknown"
      Check.new(name: "golden_cluster", status: "ok", detail: "#{golden.dir} (built #{built})", required: false)
    end

    def read_major_pg_version(path)
      return nil unless File.file?(path)

      File.read(path).strip[/\A\d+/]
    rescue Errno::ENOENT
      nil
    end

    def read_major_pg_version_from_string(version_string)
      version_string.to_s[/(\d+)/, 1]
    end

    def check_rails_boot
      boot_path = File.join(@repo.root, "config", "boot.rb")
      lines = active_code_lines(boot_path)
      if lines.any? { |line| line.include?("yardwork/rails/boot") }
        Check.new(name: "rails_boot", status: "ok", detail: 'config/boot.rb loads require "yardwork/rails/boot"',
                  required: false)
      else
        Check.new(name: "rails_boot", status: "warn",
                  detail: 'config/boot.rb does not require "yardwork/rails/boot" — ' \
                          "run `bin/rails g yardwork:install`",
                  required: false)
      end
    end

    def check_database_yml
      db_yml = File.join(@repo.root, "config", "database.yml")
      lines = active_code_lines(db_yml)
      missing = %w[DEV_DATABASE_URL TEST_DATABASE_URL].reject { |key| lines.any? { |line| line.include?(key) } }
      if missing.empty?
        Check.new(name: "database_yml", status: "ok",
                  detail: "config/database.yml references DEV_DATABASE_URL and TEST_DATABASE_URL", required: false)
      else
        dev_db = @config.dev_database
        test_db = @config.test_database
        Check.new(name: "database_yml", status: "warn",
                  detail: "config/database.yml missing #{missing.join(", ")} — add " \
                          "url: <%= ENV[\"DATABASE_URL\"] || ENV.fetch(\"DEV_DATABASE_URL\", " \
                          "\"postgres://127.0.0.1:#{@config.shared_port}/#{dev_db}\") %> and " \
                          "ENV.fetch(\"TEST_DATABASE_URL\", " \
                          "\"postgres://127.0.0.1:#{@config.shared_port}/#{test_db}\")",
                  required: false)
      end
    end

    def active_code_lines(path)
      return [] unless File.file?(path)

      File.readlines(path).map(&:strip).reject { |line| line.empty? || line.start_with?("#") }
    end
  end
end
