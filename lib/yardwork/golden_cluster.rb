# frozen_string_literal: true

require "fileutils"
require "json"
require "open3"
require "socket"
require "time"

module Yardwork
  class GoldenCluster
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
      staging = "#{dir}.new"
      backup = "#{dir}.old"
      scratch_dump = "#{dir}.dump"
      FileUtils.rm_rf(staging)
      FileUtils.rm_rf(scratch_dump)
      FileUtils.mkdir_p(File.dirname(dir))

      port = find_ephemeral_port
      pg = Adapters::Postgres.new(data_dir: staging, port: port, config: @config, toolchain: @toolchain,
                                  log_path: "#{staging}.log")
      begin
        pg.initdb!
        pg.start!
        populate_cluster(pg, from_schema: from_schema, scratch_dump: scratch_dump)
        pg.vacuum_freeze!
        pg.stop!
        write_metadata(staging, source: from_schema ? "schema" : "shared_dump")
        atomic_swap!(staging, backup)
      rescue StandardError
        pg.stop! if pg.running?
        FileUtils.rm_rf(staging)
        raise
      ensure
        FileUtils.rm_rf(scratch_dump)
        FileUtils.rm_f("#{staging}.log")
      end

      { golden_dir: dir, source: from_schema ? "schema" : "shared_dump", built_at: metadata["built_at"] }
    end

    def migrate(base_ref: nil, allow_diverged: false)
      raise PrerequisiteError, "No golden cluster found at #{dir}. Run `yardwork golden` first." unless exists?

      check_divergence!(base_ref) unless allow_diverged
      staging = "#{dir}.new"
      backup = "#{dir}.old"
      redis_dir = "#{dir}.redis"
      FileUtils.rm_rf(staging)
      FileUtils.rm_rf(redis_dir)

      CopyOnWrite.clone(dir, staging)
      pg_port = find_ephemeral_port
      redis_port = find_ephemeral_port
      pg = Adapters::Postgres.new(data_dir: staging, port: pg_port, config: @config, toolchain: @toolchain,
                                  log_path: "#{staging}.log")
      redis = if @config.redis_enabled?
                Adapters::Redis.new(state_dir: redis_dir, port: redis_port, toolchain: @toolchain)
              end

      begin
        redis&.start!
        pg.start!
        run_migrations_against(pg_port, redis_port: redis ? redis_port : nil)
        pg.vacuum_freeze!
        pg.stop!
        redis&.stop!
        write_metadata(staging, source: "golden_migrate")
        atomic_swap!(staging, backup)
      rescue StandardError
        pg.stop! if pg.running?
        redis&.stop!
        FileUtils.rm_rf(staging)
        raise
      ensure
        FileUtils.rm_rf(redis_dir)
        FileUtils.rm_f("#{staging}.log")
      end

      { golden_dir: dir, base_ref: base_ref || @config.base_branch, migrated_at: metadata["built_at"] }
    end

    private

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
      run_cmd!(pg_restore, "-h", "127.0.0.1", "-p", cluster.port.to_s, "-d", dev_db, "-j", "4", "--no-owner", db_dump)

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
        run_cmd!(psql, "-h", "127.0.0.1", "-p", port.to_s, "-v", "ON_ERROR_STOP=1", "-f", structure_sql, db_name)
      elsif File.file?(schema_rb) && @config.rails_app?
        target_env = db_name == @config.test_database ? "test" : "development"
        env = rails_db_env(port, redis_port: nil).merge(
          "RAILS_ENV" => target_env,
          "DATABASE_URL" => EnvFile.postgres_url(port, db_name)
        )
        run_cmd!(env, "bundle", "exec", "rails", "db:schema:load", chdir: @repo.root)
      end
    end

    def run_migrations_against(pg_port, redis_port:)
      return unless @config.rails_app?

      env = rails_db_env(pg_port, redis_port: redis_port)
      run_cmd!(env, "bundle", "exec", "rails", "db:migrate", chdir: @repo.root)
      test_env = env.merge("RAILS_ENV" => "test")
      run_cmd!(test_env, "bundle", "exec", "rails", "db:migrate", chdir: @repo.root)
    end

    def rails_db_env(pg_port, redis_port:)
      env = @toolchain.augmented_env(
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
      return unless head_sha && base_sha

      merge_base = @repo.merge_base("HEAD", target)
      return if merge_base == base_sha

      raise GuardError,
            "Current HEAD has diverged from #{target}. " \
            "Rebase or pass --allow-diverged to run golden-migrate anyway."
    end

    def write_metadata(target_dir, source:)
      meta = {
        "app_name" => @config.app_name,
        "source" => source,
        "commit" => @repo.head_sha,
        "built_at" => Time.now.utc.iso8601
      }
      File.write(File.join(target_dir, META_FILENAME), JSON.pretty_generate(meta))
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
      server = TCPServer.new("127.0.0.1", 0)
      port = server.addr[1]
      server.close
      port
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
