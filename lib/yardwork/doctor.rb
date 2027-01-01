# frozen_string_literal: true

module Yardwork
  class Doctor
    Check = Struct.new(:name, :status, :detail, :required, keyword_init: true) do
      def to_h
        { name: name, status: status, detail: detail, required: required }
      end
    end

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
      if ver && dir
        Check.new(name: "postgres", status: "ok", detail: "#{ver} (#{dir})", required: true)
      else
        Check.new(name: "postgres", status: "fail", detail: "PostgreSQL binaries not found", required: true)
      end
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

      status = info[:free] > 2 ? "ok" : "warn"
      Check.new(name: "sysv_shm", status: status, detail: "#{info[:used]}/#{info[:max]} used (#{info[:free]} free)",
                required: false)
    end

    def check_fds
      info = SystemLimits.fd_status
      unless info[:available]
        return Check.new(name: "open_files", status: "skip", detail: "not applicable on this OS",
                         required: false)
      end

      Check.new(name: "open_files", status: "ok", detail: "#{info[:used]}/#{info[:max]} used", required: false)
    end

    def check_golden
      golden = GoldenCluster.new(repo: @repo, config: @config, toolchain: @toolchain)
      if golden.exists?
        built = golden.metadata["built_at"] || "unknown"
        Check.new(name: "golden_cluster", status: "ok", detail: "#{golden.dir} (built #{built})", required: false)
      else
        Check.new(name: "golden_cluster", status: "warn", detail: "missing at #{golden.dir} — run `yardwork golden`",
                  required: false)
      end
    end
  end
end
