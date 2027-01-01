# frozen_string_literal: true

require "open3"
require "securerandom"

module Yardwork
  class SchemaDumper
    MAX_PG_IDENTIFIER = 63

    attr_reader :repo, :config, :toolchain

    def initialize(repo:, config:, toolchain: nil)
      @repo = repo
      @config = config
      @toolchain = toolchain || Toolchain.new(repo_root: repo.root, config: config)
    end

    def dump!(pg_port:)
      scratch_db = build_scratch_db_name
      createdb = @toolchain.pg_tool!("createdb")
      dropdb = @toolchain.pg_tool!("dropdb")

      begin
        run_cmd!(createdb, "-h", "127.0.0.1", "-p", pg_port.to_s, scratch_db)
        dump_into_repo!(pg_port, scratch_db)
      ensure
        Open3.capture3(dropdb, "--if-exists", "-h", "127.0.0.1", "-p", pg_port.to_s, scratch_db)
      end

      @config.rails_app? ? schema_path : nil
    end

    def schema_path
      if @config.schema_format == "structure_sql"
        File.join(@repo.root, "db", "structure.sql")
      else
        File.join(@repo.root, "db", "schema.rb")
      end
    end

    private

    def dump_into_repo!(pg_port, scratch_db)
      if @config.schema_format == "structure_sql"
        load_structure_sql(pg_port, scratch_db)
        run_rails_if_available(pg_port, scratch_db, "db:migrate", "db:schema:dump")
        clean_structure_sql!
      else
        run_rails_if_available(pg_port, scratch_db, "db:schema:load", "db:migrate", "db:schema:dump")
      end
    end

    def load_structure_sql(pg_port, scratch_db)
      return unless File.file?(schema_path)

      psql = @toolchain.pg_tool!("psql")
      run_cmd!(psql, "-h", "127.0.0.1", "-p", pg_port.to_s, "-v", "ON_ERROR_STOP=1", "-f", schema_path, scratch_db)
    end

    def build_scratch_db_name
      suffix = "_dump_#{Process.pid}_#{Time.now.to_i}_#{SecureRandom.hex(2)}"
      max_prefix = [MAX_PG_IDENTIFIER - suffix.length, 1].max
      prefix = Config.sanitize_name(@config.app_name)[0, max_prefix].sub(/_+\z/, "")
      prefix = "app" if prefix.empty?
      "#{prefix}#{suffix}"
    end

    def run_rails_if_available(pg_port, scratch_db, *tasks)
      return unless @config.rails_app?

      scratch_url = EnvFile.postgres_url(pg_port, scratch_db)
      env = @toolchain.augmented_env(
        "DATABASE_URL" => scratch_url,
        "DEV_DATABASE_URL" => scratch_url,
        "TEST_DATABASE_URL" => scratch_url,
        "PGGSSENCMODE" => "disable"
      )
      run_cmd!(env, "bundle", "exec", "rails", *tasks, chdir: @repo.root)
    end

    def clean_structure_sql!
      return unless @config.guard?("clean_structure_sql") && File.file?(schema_path)
      return unless defined?(Yardwork::Rails::StructureSqlCleaner)

      cleaned = Yardwork::Rails::StructureSqlCleaner.clean(File.read(schema_path))
      File.write(schema_path, cleaned)
    end

    def run_cmd!(*args)
      opts = args.last.is_a?(Hash) ? args.pop : {}
      env = args.first.is_a?(Hash) ? args.shift : {}
      out, err, status = Open3.capture3(env, *args, **opts)
      return out if status.success?

      detail = err.strip.empty? ? out.strip : err.strip
      raise Error, "Schema dump failed (#{File.basename(args.first)}): #{detail}"
    end
  end
end
