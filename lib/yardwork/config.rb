# frozen_string_literal: true

require "yaml"

module Yardwork
  class Config
    DEFAULT_PORTS = {
      "rails" => 4000,
      "postgres" => 54_400,
      "redis" => 6400,
      "custom" => {}
    }.freeze

    DEFAULT_PG_CONFIG = {
      "max_connections" => 60,
      "shared_buffers" => "128MB",
      "max_wal_size" => "4GB",
      "max_locks_per_transaction" => 256
    }.freeze

    DEFAULT_GUARDS = {
      "require_isolation_in_worktrees" => true,
      "block_shared_db_drop" => true,
      "allow_main_test_purge" => true,
      "clean_structure_sql" => false
    }.freeze

    DEFAULT_ENV = {
      "defaults" => {},
      "overrides" => { "PGGSSENCMODE" => "disable" },
      "switches" => {}
    }.freeze

    attr_reader :repo_root, :data

    def self.load(repo_root)
      root = GitRepo.canonical(repo_root)
      base_path = File.join(root, "config", "worktree.yml")
      local_path = File.join(root, ".worktree", "local.yml")

      base = load_yaml_hash(base_path)
      local = load_yaml_hash(local_path)
      merged = deep_merge(defaults_for(root), deep_merge(base, local))

      validate!(merged)
      new(root, merged)
    end

    def self.default_yaml(repo_root)
      cfg = load(repo_root)
      YAML.dump(cfg.to_h)
    end

    def self.defaults_for(root)
      app = detect_app_name(root)
      schema_fmt = detect_schema_format(root)
      {
        "app_name" => app,
        "base_branch" => "main",
        "schema_format" => schema_fmt,
        "preserve_schema_on_migrate" => (schema_fmt == "structure_sql"),
        "ports" => deep_dup(DEFAULT_PORTS),
        "postgres" => {
          "bin_dir" => "auto",
          "shared_port" => 5432,
          "golden_dir" => "auto",
          "dev_database" => "#{app}_development",
          "test_database" => "#{app}_test",
          "permanent_shared_databases" => ["#{app}_development", "#{app}_test"],
          "main_checkout_test_cluster" => true,
          "config" => deep_dup(DEFAULT_PG_CONFIG)
        },
        "redis" => { "enabled" => "auto" },
        "guards" => deep_dup(DEFAULT_GUARDS),
        "env" => deep_dup(DEFAULT_ENV),
        "copy_files" => [],
        "hooks" => { "after_up" => [], "before_down" => [] }
      }
    end

    def self.detect_app_name(root)
      app_rb = File.join(root, "config", "application.rb")
      if File.file?(app_rb)
        content = File.read(app_rb)
        match = content.match(/^\s*module\s+([A-Z][A-Za-z0-9_]*)/)
        return sanitize_name(underscore(match[1])) if match
      end
      sanitize_name(File.basename(root))
    end

    def self.detect_schema_format(root)
      File.file?(File.join(root, "db", "structure.sql")) ? "structure_sql" : "schema_rb"
    end

    def self.redis_in_gemfile?(root)
      gemfile = File.join(root, "Gemfile")
      return false unless File.file?(gemfile)

      content = File.read(gemfile)
      content.match?(/^\s*gem\s+["'](?:redis|sidekiq)["']/)
    end

    def self.load_yaml_hash(path)
      return {} unless File.file?(path)

      parsed = YAML.safe_load_file(path, permitted_classes: [], aliases: true)
      return {} if parsed.nil?

      raise ConfigError, "Expected YAML mapping in #{path}, got #{parsed.class}." unless parsed.is_a?(Hash)

      stringify_keys(parsed)
    rescue Psych::SyntaxError => e
      raise ConfigError, "Invalid YAML in #{path}: #{e.message}"
    end

    def self.validate!(data)
      validate_string_keys!(data)
      validate_ports!(data["ports"])
      validate_postgres!(data["postgres"])
      validate_collections!(data)
      validate_schema_format!(data["schema_format"])
    end

    def self.validate_string_keys!(data)
      %w[app_name base_branch schema_format].each do |key|
        val = data[key]
        raise ConfigError, "'#{key}' must be a non-empty String." unless val.is_a?(String) && !val.empty?
      end
    end

    def self.validate_schema_format!(fmt)
      return if %w[schema_rb structure_sql].include?(fmt)

      raise ConfigError, "'schema_format' must be 'schema_rb' or 'structure_sql', got '#{fmt}'."
    end

    def self.validate_ports!(ports)
      raise ConfigError, "'ports' must be a mapping." unless ports.is_a?(Hash)

      %w[rails postgres redis].each do |key|
        val = ports[key]
        raise ConfigError, "'ports.#{key}' must be an Integer." unless val.is_a?(Integer) && val.between?(1, 65_535)
      end

      custom = ports["custom"]
      raise ConfigError, "'ports.custom' must be a mapping." unless custom.is_a?(Hash)

      custom.each do |name, port|
        next if port.is_a?(Integer) && port.between?(1, 65_535)

        raise ConfigError, "'ports.custom.#{name}' must be a valid port Integer."
      end
    end

    def self.validate_postgres!(pg_config)
      raise ConfigError, "'postgres' must be a mapping." unless pg_config.is_a?(Hash)
      raise ConfigError, "'postgres.shared_port' must be 1..65535." unless valid_port?(pg_config["shared_port"])

      %w[dev_database test_database].each do |key|
        val = pg_config[key]
        raise ConfigError, "'postgres.#{key}' must be a non-empty String." unless val.is_a?(String) && !val.empty?
      end
      unless pg_config["permanent_shared_databases"].is_a?(Array) &&
             pg_config["permanent_shared_databases"].all?(String)
        raise ConfigError, "'postgres.permanent_shared_databases' must be an Array of Strings."
      end
      raise ConfigError, "'postgres.config' must be a mapping." unless pg_config["config"].is_a?(Hash)
    end

    def self.valid_port?(value) = value.is_a?(Integer) && value.between?(1, 65_535)

    def self.validate_collections!(data)
      raise ConfigError, "'copy_files' must be an Array." unless data["copy_files"].is_a?(Array)

      %w[hooks guards env].each { |k| raise ConfigError, "'#{k}' must be a mapping." unless data[k].is_a?(Hash) }
      %w[after_up before_down].each do |k|
        list = data["hooks"].fetch(k, [])
        raise ConfigError, "'hooks.#{k}' must be an Array of Strings." unless list.is_a?(Array) && list.all?(String)
      end
      %w[defaults overrides switches].each do |k|
        raise ConfigError, "'env.#{k}' must be a mapping." unless data["env"].fetch(k, {}).is_a?(Hash)
      end
    end

    def self.deep_merge(base, override)
      result = deep_dup(base)
      override.each do |key, value|
        result[key] = if result[key].is_a?(Hash) && value.is_a?(Hash)
                        deep_merge(result[key], value)
                      else
                        deep_dup(value)
                      end
      end
      result
    end

    def self.deep_dup(obj)
      case obj
      when Hash then obj.transform_values { |v| deep_dup(v) }
      when Array then obj.map { |v| deep_dup(v) }
      else obj
      end
    end

    def self.stringify_keys(obj)
      case obj
      when Hash then obj.each_with_object({}) { |(k, v), h| h[k.to_s] = stringify_keys(v) }
      when Array then obj.map { |v| stringify_keys(v) }
      else obj
      end
    end

    def self.underscore(name)
      name.to_s
          .gsub(/([A-Z]+)([A-Z][a-z])/, '\1_\2')
          .gsub(/([a-z\d])([A-Z])/, '\1_\2')
          .tr("-", "_")
          .downcase
    end

    def self.sanitize_name(name)
      cleaned = name.to_s.downcase.gsub(/[^a-z0-9_]+/, "_").gsub(/\A_+|_+\z/, "")
      cleaned.empty? ? "app" : cleaned
    end

    def initialize(repo_root, data)
      @repo_root = repo_root
      @data = data
    end

    def to_h
      self.class.deep_dup(@data)
    end

    def app_name = @data["app_name"]
    def base_branch = @data["base_branch"]
    def schema_format = @data["schema_format"]
    def preserve_schema_on_migrate? = @data["preserve_schema_on_migrate"] == true

    def rails_port_base = @data["ports"]["rails"]
    def postgres_port_base = @data["ports"]["postgres"]
    def redis_port_base = @data["ports"]["redis"]
    def custom_ports = @data["ports"]["custom"]

    def postgres_bin_dir = @data["postgres"]["bin_dir"]
    def shared_port = @data["postgres"]["shared_port"]
    def dev_database = @data["postgres"]["dev_database"]
    def test_database = @data["postgres"]["test_database"]
    def permanent_shared_databases = @data["postgres"]["permanent_shared_databases"]
    def main_checkout_test_cluster? = @data["postgres"]["main_checkout_test_cluster"] == true
    def postgres_config = @data["postgres"]["config"]

    def golden_dir
      env_home = ENV["YARDWORK_GOLDEN_HOME"] || ENV.fetch("WORKTREE_GOLDEN_HOME", nil)
      return File.join(File.expand_path(env_home), app_name, "golden-pg") if env_home && !env_home.empty?

      configured = @data["postgres"]["golden_dir"]
      return File.expand_path(configured) if configured && configured != "auto"

      xdg = ENV.fetch("XDG_DATA_HOME", nil)
      home = ENV.fetch("HOME", nil) # rubocop:disable Style/EnvHome
      base = if xdg && !xdg.empty?
               xdg
             elsif home && !home.empty?
               File.join(home, ".local", "share")
             else
               raise PrerequisiteError,
                     "HOME (or XDG_DATA_HOME / YARDWORK_GOLDEN_HOME) must be set to locate the golden cluster."
             end
      File.join(base, app_name, "golden-pg")
    end

    def redis_enabled?
      raw = @data.dig("redis", "enabled")
      return raw if [true, false].include?(raw)

      self.class.redis_in_gemfile?(@repo_root)
    end

    def guard?(key) = @data["guards"][key.to_s] == true
    def env_defaults = @data["env"]["defaults"] || {}
    def env_overrides = @data["env"]["overrides"] || {}
    def env_switches = @data["env"]["switches"] || {}
    def copy_files = @data["copy_files"] || []
    def after_up_hooks = @data.dig("hooks", "after_up") || []
    def before_down_hooks = @data.dig("hooks", "before_down") || []

    def ports_for_slot(slot)
      result = {
        rails: rails_port_base + slot,
        postgres: postgres_port_base + slot,
        custom: custom_ports.transform_values { |base| base + slot }
      }
      result[:redis] = redis_port_base + slot if redis_enabled?
      result
    end

    def rails_app?
      File.file?(File.join(@repo_root, "config", "application.rb"))
    end
  end
end
