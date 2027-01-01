# frozen_string_literal: true

require "fileutils"
require "open3"

module Yardwork
  module Adapters
    class Postgres < Base
      DEFAULT_CONFIG = {
        "max_connections" => 60,
        "shared_buffers" => "128MB",
        "max_wal_size" => "4GB",
        "max_locks_per_transaction" => 256
      }.freeze

      attr_reader :data_dir, :port, :log_path, :config, :toolchain

      def initialize(data_dir:, port:, config:, toolchain:, log_path: nil)
        super()
        @data_dir = data_dir
        @port = port.to_i
        @config = config
        @toolchain = toolchain
        @log_path = log_path || File.join(File.dirname(data_dir), "postgres.log")
      end

      def name
        :postgres
      end

      def initialized?
        File.file?(File.join(@data_dir, "PG_VERSION"))
      end

      def initdb!
        FileUtils.mkdir_p(File.dirname(@data_dir))
        initdb = @toolchain.pg_tool!("initdb")
        run_cmd!(initdb, "-D", @data_dir, "--auth=trust", "--encoding=UTF8")
        write_throwaway_config!(@data_dir, @port, @config.postgres_config)
      end

      # rubocop:disable Naming/PredicateMethod
      def start!(check_limits: true)
        raise PrerequisiteError, "PostgreSQL data directory missing: #{@data_dir}" unless initialized?

        existing_port = postmaster_port
        if running? && ready_on?(existing_port || @port)
          return true if existing_port.nil? || existing_port == @port

          raise Error,
                "PostgreSQL in #{@data_dir} is already running on port #{existing_port} (requested #{@port}). " \
                "Stop it first with `yardwork down`."
        end

        SystemLimits.check_shm_capacity! if check_limits
        self.class.set_port(@data_dir, @port)

        FileUtils.mkdir_p(File.dirname(@log_path))
        pg_ctl = @toolchain.pg_tool!("pg_ctl")
        run_cmd!(pg_ctl, "-D", @data_dir, "-l", @log_path, "-w", "-t", "60", "start", log_tail: @log_path)
        wait_until_ready!
        true
      end

      def stop!
        return false unless initialized? && pid_file_exists?

        pg_ctl = @toolchain.pg_tool!("pg_ctl")
        _out, _err, status = Open3.capture3(pg_ctl, "-D", @data_dir, "-m", "fast", "-w", "-t", "30", "stop")
        status.success?
      end
      # rubocop:enable Naming/PredicateMethod

      def running?
        p = pid
        return false unless p&.positive?

        Process.kill(0, p)
        true
      rescue Errno::ESRCH
        false
      rescue Errno::EPERM
        true
      end

      def ready?
        ready_on?(@port)
      end

      def pid
        return nil unless pid_file_exists?

        first_line = File.foreach(pid_file_path).first
        raw = first_line&.strip
        return nil unless raw&.match?(/\A\d+\z/)

        value = raw.to_i
        value.positive? ? value : nil
      rescue Errno::ENOENT
        nil
      end

      def postmaster_port
        self.class.read_postmaster_port(@data_dir)
      end

      def status
        {
          adapter: "postgres",
          state: running? && ready? ? "running" : "stopped",
          port: @port,
          pid: running? ? pid : nil,
          data_dir: @data_dir,
          url: EnvFile.postgres_url(@port, @config.dev_database)
        }
      end

      def env
        {
          "WORKTREE_PG_PORT" => @port.to_s,
          "DEV_DATABASE_URL" => EnvFile.postgres_url(@port, @config.dev_database),
          "TEST_DATABASE_URL" => EnvFile.postgres_url(@port, @config.test_database)
        }
      end

      def create_database!(db_name)
        createdb = @toolchain.pg_tool!("createdb")
        run_cmd!(createdb, "-h", "127.0.0.1", "-p", @port.to_s, db_name)
      end

      def database_exists?(db_name)
        sql = "SELECT 1 FROM pg_database WHERE datname = '#{escape_sql(db_name)}'"
        out = query_scalar(sql)
        out == "1"
      end

      def drop_all_databases!
        actual_port = self.class.read_postmaster_port(@data_dir)
        verify_safe_drop_data_dir!
        verify_safe_drop_port!(actual_port, @config.shared_port)

        list_user_databases(actual_port).each do |db_name|
          terminate_connections(actual_port, db_name)
          dropdb = @toolchain.pg_tool!("dropdb")
          run_cmd!(dropdb, "--if-exists", "-h", "127.0.0.1", "-p", actual_port.to_s, db_name)
        end
      end

      def vacuum_freeze!
        vacuumdb = @toolchain.pg_tool!("vacuumdb")
        run_cmd!(vacuumdb, "-h", "127.0.0.1", "-p", @port.to_s, "--all", "--freeze", "--analyze")
      end

      def self.read_postmaster_port(data_dir)
        pid_file = File.join(data_dir, "postmaster.pid")
        return nil unless File.file?(pid_file)

        lines = File.readlines(pid_file)
        raw = lines[3]&.strip
        return nil unless raw&.match?(/\A\d+\z/)

        raw.to_i
      rescue Errno::ENOENT
        nil
      end

      def self.set_port(data_dir, port)
        conf_path = File.join(data_dir, "postgresql.conf")
        raise PrerequisiteError, "Missing postgresql.conf in #{data_dir}." unless File.file?(conf_path)

        content = File.read(conf_path)
        updated = if content.match?(/^\s*#?\s*port\s*=/)
                    content.gsub(/^\s*#?\s*port\s*=.*$/, "port = #{port}")
                  else
                    "#{content.rstrip}\nport = #{port}\n"
                  end
        File.write(conf_path, updated)
      end

      private

      def ready_on?(target_port)
        pg_isready = @toolchain.pg_tool("pg_isready")
        return false unless pg_isready

        _out, _err, status = Open3.capture3(pg_isready, "-h", "127.0.0.1", "-p", target_port.to_s, "-q")
        status.success?
      rescue Errno::ENOENT
        false
      end

      def verify_safe_drop_data_dir!
        return unless pid_file_exists?

        pid_data_dir = File.readlines(pid_file_path)[1]&.strip
        return if pid_data_dir.nil? || pid_data_dir.empty?
        return if GitRepo.canonical(pid_data_dir) == GitRepo.canonical(@data_dir)

        raise GuardError,
              "Refusing to drop databases: postmaster.pid data dir '#{pid_data_dir}' " \
              "does not match '#{@data_dir}'."
      rescue Errno::ENOENT
        nil
      end

      def verify_safe_drop_port!(actual_port, shared_port)
        if actual_port.nil? || !actual_port.is_a?(Integer) || actual_port <= 0
          raise GuardError, "Refusing to drop databases: postmaster.pid port is missing or invalid."
        end

        if actual_port == shared_port
          raise GuardError,
                "Refusing to drop databases on shared PostgreSQL port #{shared_port}! " \
                "Only isolated worktree clusters may be wiped."
        end

        return if actual_port == @port

        raise GuardError,
              "Refusing to drop databases: postmaster.pid port #{actual_port} does not match expected port #{@port}."
      end

      def write_throwaway_config!(data_dir, port, pg_cfg)
        merged = DEFAULT_CONFIG.merge(pg_cfg || {})
        conf_path = File.join(data_dir, "postgresql.conf")
        existing = File.file?(conf_path) ? File.read(conf_path) : ""
        # Keep loopback-only isolation settings locked down even if postgres.config sets them.
        overrides = merged.merge(
          "listen_addresses" => "'127.0.0.1'",
          "port" => port,
          "unix_socket_directories" => "''",
          "fsync" => "off",
          "synchronous_commit" => "off",
          "full_page_writes" => "off",
          "wal_level" => "minimal",
          "max_wal_senders" => 0
        )
        lines = overrides.map { |key, value| "#{key} = #{value}" }
        block = "\n# Yardwork isolated cluster overrides\n#{lines.join("\n")}\n"
        # Append overrides so initdb defaults (default_text_search_config, timezone, lc_*) stay intact.
        File.write(conf_path, "#{existing.rstrip}#{block}")
      end

      def pid_file_path
        File.join(@data_dir, "postmaster.pid")
      end

      def pid_file_exists?
        File.file?(pid_file_path)
      end

      def wait_until_ready!(timeout: 30)
        deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + timeout
        until ready?
          if Process.clock_gettime(Process::CLOCK_MONOTONIC) >= deadline
            tail = tail_log(@log_path)
            suffix = tail.empty? ? "" : "\n#{tail}"
            raise Error, "PostgreSQL on port #{@port} failed to become ready.#{suffix}"
          end

          sleep(0.1)
        end
      end

      def list_user_databases(target_port)
        psql = @toolchain.pg_tool!("psql")
        sql = "SELECT datname FROM pg_database WHERE datistemplate = false AND datname <> 'postgres';"
        out, _err, status = Open3.capture3(psql, "-h", "127.0.0.1", "-p", target_port.to_s, "-Atc", sql, "postgres")
        return [] unless status.success?

        out.lines.map(&:strip).reject(&:empty?)
      end

      def terminate_connections(target_port, db_name)
        psql = @toolchain.pg_tool!("psql")
        sql = <<~SQL
          SELECT pg_terminate_backend(pid)
          FROM pg_stat_activity
          WHERE datname = '#{escape_sql(db_name)}' AND pid <> pg_backend_pid();
        SQL
        Open3.capture3(psql, "-h", "127.0.0.1", "-p", target_port.to_s, "-Atc", sql, "postgres")
      end

      def query_scalar(sql)
        psql = @toolchain.pg_tool!("psql")
        out, _err, status = Open3.capture3(psql, "-h", "127.0.0.1", "-p", @port.to_s, "-Atc", sql, "postgres")
        status.success? ? out.strip : nil
      end

      def escape_sql(value)
        value.to_s.gsub("'", "''")
      end

      def run_cmd!(*args, log_tail: nil)
        out, err, status = Open3.capture3(*args)
        return out if status.success?

        detail = err.strip.empty? ? out.strip : err.strip
        tail = log_tail ? tail_log(log_tail) : ""
        extra = tail.empty? ? "" : "\n#{tail}"
        raise Error, "Command failed (#{File.basename(args.first)}): #{detail}#{extra}"
      end

      def tail_log(path, max_lines: 20)
        return "" unless path && File.file?(path)

        File.readlines(path).last(max_lines).join.strip
      rescue Errno::ENOENT, Errno::EACCES
        ""
      end
    end
  end
end
