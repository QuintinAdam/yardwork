# frozen_string_literal: true

require "fileutils"
require "json"
require "open3"
require "securerandom"
require "socket"
require "time"
require "tmpdir"

module Yardwork
  class GoldenCluster # rubocop:disable Metrics/ClassLength
    META_FILENAME = ".yardwork-golden.json"

    attr_reader :repo, :config, :toolchain

    def initialize(repo:, config:, toolchain: nil)
      @repo = repo
      @config = config
      @toolchain = toolchain || Toolchain.new(repo_root: repo.root, config: config)
    end

    def dir
      @config.golden_dir
    end

    def exists?
      File.file?(File.join(dir, "PG_VERSION"))
    end

    def metadata
      path = File.join(dir, META_FILENAME)
      return {} unless File.file?(path)

      JSON.parse(File.read(path))
    rescue JSON::ParserError
      {}
    end

    def build(from_schema: false)
      with_golden_lock { build_locked(from_schema: from_schema) }
    end

    def migrate(base_ref: nil, allow_diverged: false)
      with_golden_lock { migrate_locked(base_ref: base_ref, allow_diverged: allow_diverged) }
    end

    private

    def build_locked(from_schema:)
      staging, backup, scratch_dump = staging_paths("dump")
      FileUtils.mkdir_p(File.dirname(dir))
      pg = build_pg_adapter(staging, find_ephemeral_port)
      begin
        pg.initdb!
        pg.start!
        populate_cluster(pg, from_schema: from_schema, scratch_dump: scratch_dump)
        finalize_staging!(pg, staging, backup, source: from_schema ? "schema" : "shared_dump")
      rescue Exception # rubocop:disable Lint/RescueException
        cleanup_staging_postgres(pg, staging)
        raise
      ensure
        FileUtils.rm_rf(scratch_dump)
        FileUtils.rm_f("#{staging}.log")
      end
      { golden_dir: dir, source: from_schema ? "schema" : "shared_dump", built_at: metadata["built_at"] }
    end

    def migrate_locked(base_ref:, allow_diverged:)
      raise PrerequisiteError, "No golden cluster found at #{dir}. Run `yardwork golden` first." unless exists?

      check_divergence!(base_ref) unless allow_diverged
      staging, backup, redis_dir = staging_paths("redis")
      original_meta = metadata
      pg = nil
      redis = nil
      begin
        CopyOnWrite.clone(dir, staging)
        pg_port, redis_port = find_ephemeral_ports(@config.redis_enabled? ? 2 : 1)
        pg = build_pg_adapter(staging, pg_port)
        redis = build_redis_adapter(redis_dir, redis_port)
        redis&.start!
        pg.start!
        run_migrations_against(pg_port, redis_port: redis ? redis_port : nil)
        finalize_staging!(pg, staging, backup, source: original_meta["source"] || "golden_migrate", migrated: true,
                                               redis: redis)
      rescue Exception # rubocop:disable Lint/RescueException
        pg ? cleanup_staging_postgres(pg, staging) : FileUtils.rm_rf(staging)
        redis&.stop!
        raise
      ensure
        FileUtils.rm_rf(redis_dir)
        FileUtils.rm_f("#{staging}.log")
      end
      { golden_dir: dir, base_ref: base_ref || @config.base_branch, migrated_at: metadata["migrated_at"] }
    end

    def staging_paths(extra)
      tag = "#{Process.pid}-#{SecureRandom.hex(4)}"
      ["#{dir}.new.#{tag}", "#{dir}.old.#{tag}", "#{dir}.#{extra}.#{tag}"]
    end

    def build_pg_adapter(data_dir, port)
      Adapters::Postgres.new(data_dir: data_dir, port: port, config: @config, toolchain: @toolchain,
                             log_path: "#{data_dir}.log")
    end

    def build_redis_adapter(state_dir, port)
      return nil unless @config.redis_enabled?

      Adapters::Redis.new(state_dir: state_dir, port: port, toolchain: @toolchain)
    end

    def finalize_staging!(cluster, staging, backup, source:, migrated: false, redis: nil)
      cluster.vacuum_freeze!
      raise Error, "Failed to stop staging golden PostgreSQL cleanly." unless cluster.stop!

      redis&.stop!
      write_metadata(staging, source: source, migrated: migrated)
      atomic_swap!(staging, backup)
    end

    def populate_cluster(cluster, from_schema:, scratch_dump:)
      if from_schema
        populate_from_schema(cluster)
      else
        populate_from_shared_dump(cluster, scratch_dump)
      end
    end

    def populate_from_schema(cluster)
      [@config.dev_database, @config.test_database].uniq.each do |db|
        cluster.create_database!(db) unless cluster.database_exists?(db)
        load_schema_if_present(cluster.port, db)
      end
    end

    def populate_from_shared_dump(cluster, scratch_dump)
      shared_port = @config.shared_port
      pg_dump = @toolchain.pg_tool!("pg_dump")
      pg_restore = @toolchain.pg_tool!("pg_restore")

      dev_db = @config.dev_database
      db_dump = File.join(scratch_dump, dev_db)
      FileUtils.mkdir_p(scratch_dump)
      dump_shared_database!(pg_dump, shared_port, dev_db, db_dump)
      cluster.create_database!(dev_db) unless cluster.database_exists?(dev_db)
      run_cmd!(
        pg_restore, "-h", "127.0.0.1", "-p", cluster.port.to_s, "-d", dev_db,
        "-j", "4", "--no-owner", "--no-acl", db_dump
      )

      test_db = @config.test_database
      return if test_db == dev_db

      cluster.create_database!(test_db) unless cluster.database_exists?(test_db)
      load_schema_if_present(cluster.port, test_db)
    end

    def dump_shared_database!(pg_dump, shared_port, db_name, dest)
      run_cmd!(pg_dump, "-h", "127.0.0.1", "-p", shared_port.to_s, "-Fd", "-j", "4", "-Z", "0", "-f", dest, db_name)
    rescue Error => e
      raise PrerequisiteError,
            "Could not dump '#{db_name}' from shared PostgreSQL on port #{shared_port}. " \
            "Start your local PostgreSQL server, or run 'yardwork golden --from-schema' to build " \
            "a fresh golden cluster from schema. (#{e.message})"
    end

    def load_schema_if_present(port, db_name)
      structure_sql = File.join(@repo.root, "db", "structure.sql")
      schema_rb = File.join(@repo.root, "db", "schema.rb")

      if @config.schema_format == "structure_sql" && File.file?(structure_sql)
        psql = @toolchain.pg_tool!("psql")
        sql_path = cleaned_structure_sql_temp(structure_sql)
        begin
          run_cmd!(psql, "-h", "127.0.0.1", "-p", port.to_s, "-v", "ON_ERROR_STOP=1", "-f", sql_path, db_name)
        ensure
          FileUtils.rm_f(sql_path) if sql_path != structure_sql
        end
      elsif File.file?(schema_rb) && @config.rails_app?
        target_env = db_name == @config.test_database ? "test" : "development"
        db_url = EnvFile.postgres_url(port, db_name)
        env = rails_db_env(port, redis_port: nil).merge(
          "RAILS_ENV" => target_env,
          "DATABASE_URL" => db_url,
          "DEV_DATABASE_URL" => db_url,
          "TEST_DATABASE_URL" => db_url
        )
        run_cmd!(env, "bundle", "exec", "rails", "db:schema:load", chdir: @repo.root)
      end
    end

    def cleaned_structure_sql_temp(structure_sql)
      return structure_sql unless defined?(Yardwork::Rails::StructureSqlCleaner)

      original = File.read(structure_sql)
      cleaned = Yardwork::Rails::StructureSqlCleaner.clean(original)
      return structure_sql if cleaned == original

      tmp_path = File.join(Dir.tmpdir, "yardwork-structure-#{Process.pid}-#{SecureRandom.hex(4)}.sql")
      File.write(tmp_path, cleaned)
      tmp_path
    end

    def run_migrations_against(pg_port, redis_port:)
      return unless @config.rails_app?

      with_preserved_schema do
        env = rails_db_env(pg_port, redis_port: redis_port)
        run_cmd!(env, "bundle", "exec", "rails", "db:migrate", chdir: @repo.root)
        test_env = env.merge("RAILS_ENV" => "test")
        run_cmd!(test_env, "bundle", "exec", "rails", "db:migrate", chdir: @repo.root)
      end
    end

    def with_preserved_schema
      saved = if @config.preserve_schema_on_migrate?
                %w[db/schema.rb db/structure.sql]
                  .map { |rel| File.join(@repo.root, rel) }
                  .select { |path| File.file?(path) }
                  .to_h { |path| [path, File.binread(path)] }
              end
      yield
    ensure
      saved&.each do |path, bytes|
        File.binwrite(path, bytes) unless File.exist?(path) && File.binread(path) == bytes
      end
    end

    def rails_db_env(pg_port, redis_port:)
      env = @toolchain.augmented_env(
        "DATABASE_URL" => nil,
        "WORKTREE_PG_PORT" => pg_port.to_s,
        "DEV_DATABASE_URL" => EnvFile.postgres_url(pg_port, @config.dev_database),
        "TEST_DATABASE_URL" => EnvFile.postgres_url(pg_port, @config.test_database),
        "PGGSSENCMODE" => "disable"
      )
      env["REDIS_URL"] = "redis://127.0.0.1:#{redis_port}/0" if redis_port
      env
    end

    def check_divergence!(base_ref)
      target = base_ref || @config.base_branch
      head_sha = @repo.rev_parse("HEAD")
      base_sha = @repo.rev_parse(target)
      raise UsageError, "Base ref '#{target}' not found in repository." unless base_sha
      return unless head_sha

      merge_base = @repo.merge_base("HEAD", target)
      return if merge_base == base_sha

      raise GuardError,
            "Current HEAD has diverged from #{target}. " \
            "Rebase or pass --allow-diverged to run golden-migrate anyway."
    end

    def write_metadata(target_dir, source:, migrated: false)
      now = Time.now.utc.iso8601
      existing = migrated ? metadata : {}
      pg_ver_file = File.join(target_dir, "PG_VERSION")
      meta = {
        "app_name" => @config.app_name,
        "source" => source,
        "schema_format" => @config.schema_format,
        "pg_version" => File.file?(pg_ver_file) ? File.read(pg_ver_file).strip : nil,
        "commit" => @repo.head_sha,
        "built_at" => existing["built_at"] || now
      }
      meta["migrated_at"] = now if migrated
      File.write(File.join(target_dir, META_FILENAME), JSON.pretty_generate(meta.compact))
    end

    def with_golden_lock
      lock_file = "#{dir}.lock"
      FileUtils.mkdir_p(File.dirname(dir))
      File.open(lock_file, File::RDWR | File::CREAT, 0o600) do |file|
        unless file.flock(File::LOCK_EX | File::LOCK_NB)
          raise ResourceError, "Another golden cluster operation is already running (#{lock_file})."
        end

        begin
          yield
        ensure
          file.flock(File::LOCK_UN)
        end
      end
    end

    def cleanup_staging_postgres(cluster, staging)
      cluster.stop! if cluster.running?
      if cluster.running?
        warn "[yardwork] Staging PostgreSQL at #{staging} is still running; leaving directory in place."
        return
      end

      FileUtils.rm_rf(staging)
    end

    def atomic_swap!(staging, backup)
      FileUtils.rm_rf(backup)
      File.rename(dir, backup) if File.exist?(dir)
      File.rename(staging, dir)
      FileUtils.rm_rf(backup)
    rescue StandardError
      File.rename(backup, dir) if !File.exist?(dir) && File.exist?(backup)
      raise
    end

    def find_ephemeral_port
      find_ephemeral_ports(1).first
    end

    def find_ephemeral_ports(count)
      servers = Array.new(count) { TCPServer.new("127.0.0.1", 0) }
      servers.map { |s| s.addr[1] }
    ensure
      servers&.each(&:close)
    end

    def run_cmd!(*args)
      opts = args.last.is_a?(Hash) ? args.pop : {}
      env = args.first.is_a?(Hash) ? args.shift : {}
      out, err, status = Open3.capture3(env, *args, **opts)
      return out if status.success?

      detail = err.strip.empty? ? out.strip : err.strip
      raise Error, "Golden cluster step failed (#{File.basename(args.first)}): #{detail}"
    end
  end
end
