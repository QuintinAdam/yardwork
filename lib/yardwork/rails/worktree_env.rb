# frozen_string_literal: true

require "open3"
require "uri"
require "yaml"

module Yardwork
  module Rails
    module WorktreeEnv # rubocop:disable Metrics/ModuleLength
      LINE_PATTERN = /\A(?:export\s+)?([A-Za-z_][A-Za-z0-9_]*)=(.*)\z/
      FORBIDDEN_KEYS = %w[DATABASE_URL].freeze
      DATABASE_URL_OVERRIDES = %w[DEV_DATABASE_URL TEST_DATABASE_URL].freeze
      MAIN_TEST_KEYS = %w[TEST_DATABASE_URL WORKTREE_PG_PORT].freeze
      LOCALHOST_HOSTS = %w[127.0.0.1 localhost ::1].freeze
      TEST_TASK_PATTERN = /\A(?:test|spec|db:test)(?::|\z)/
      TEST_FILE_PATTERN = /(?:_test|_spec)\.rb\z/
      TEST_COMMANDS = %w[rspec minitest].freeze
      DEFAULT_PG_BIN_DIRS = [
        *[18, 17, 16, 15, 14].map { |v| "/opt/homebrew/opt/postgresql@#{v}/bin" },
        *[18, 17, 16, 15, 14].map { |v| "/usr/local/opt/postgresql@#{v}/bin" },
        *[18, 17, 16, 15, 14].map { |v| "/usr/lib/postgresql/#{v}/bin" },
        "/nix/var/nix/profiles/default/bin"
      ].freeze

      module_function

      def boot!(root: nil, env: ENV, argv: ARGV, on_refusal: nil, cluster_ready: nil, cluster_starter: nil, # rubocop:disable Naming/PredicateMethod
                force: false)
        resolved_root = resolve_root(root || env["YARDWORK_ROOT"] || Dir.pwd)
        return false if skip_already_booted?(resolved_root, env, force)

        config = load_config(resolved_root)
        env_path = File.join(resolved_root, ".worktree", "env")
        if refuse_uninitialized_worktree?(resolved_root, config, env_path, env)
          refuse!(resolved_root, on_refusal)
          return false
        end

        skipped_keys = compute_skipped_keys(config, env)
        maybe_start_main_test_cluster(
          resolved_root, config, env, argv, skipped_keys,
          cluster_ready: cluster_ready, cluster_starter: cluster_starter
        )
        apply_env_file(env_path, env, skipped_keys) if File.file?(env_path)
        apply_defaults(config, env, skipped_keys)
        mark_booted(resolved_root, env)
        true
      end

      def reset! = (@booted_roots = Set.new)

      def resolve_root(start_dir)
        canonical = canonical_path(start_dir)
        current = canonical
        loop do
          return current if root_marker?(current)

          parent = File.dirname(current)
          return canonical if parent == current

          current = parent
        end
      end

      def canonical_path(path)
        expanded = File.expand_path(path.to_s)
        File.exist?(expanded) ? File.realpath(expanded) : expanded
      rescue Errno::ENOENT, Errno::EACCES
        File.expand_path(path.to_s)
      end

      def root_marker?(dir)
        File.exist?(File.join(dir, "config", "worktree.yml")) || File.exist?(File.join(dir, ".git"))
      end

      def main_checkout?(root) = File.directory?(File.join(root, ".git"))

      def linked_worktree?(root)
        git_marker = File.join(root, ".git")
        return false unless File.file?(git_marker)

        first_line = File.foreach(git_marker).first&.strip.to_s
        first_line.start_with?("gitdir:") && first_line.include?("/worktrees/")
      rescue Errno::ENOENT, Errno::EACCES
        false
      end

      def load_config(root)
        base = load_yaml_hash(File.join(root, "config", "worktree.yml"))
        local = load_yaml_hash(File.join(root, ".worktree", "local.yml"))
        deep_merge(base, local)
      end

      def load_yaml_hash(path)
        return {} unless File.file?(path)

        parsed = YAML.safe_load_file(path, permitted_classes: [], aliases: true)
        parsed.is_a?(Hash) ? stringify_keys(parsed) : {}
      rescue Psych::Exception, Errno::ENOENT
        {}
      end

      def parse_env_file(path, env: ENV)
        File.file?(path) ? parse_env_content(File.read(path), env: env) : {}
      end

      def parse_env_content(content, env: ENV)
        result = {}
        lookup = env.to_h
        content.each_line do |raw_line|
          line = raw_line.strip
          next if line.empty? || line.start_with?("#")

          match = LINE_PATTERN.match(line)
          result[match[1]] = unquote_and_expand(match[2], lookup.merge(result)) if match
        end
        result
      end

      def unquote_and_expand(raw, lookup)
        return raw[1..-2] if raw.start_with?("'") && raw.end_with?("'") && raw.length >= 2
        return expand_double_quoted(raw[1..-2], lookup) if raw.start_with?('"') && raw.end_with?('"') && raw.length >= 2

        expand_vars(raw, lookup)
      end

      def expand_double_quoted(inner, lookup)
        placeholder_map = {}
        protected_inner = inner.gsub(/\\([\\"$`])/) do |match|
          char = Regexp.last_match(1)
          if char == "$"
            token = "\x00YD_ESC_DOLLAR_#{placeholder_map.size}\x00"
            placeholder_map[token] = "$"
            token
          else
            match == '\\"' ? '"' : char
          end
        end
        expanded = expand_vars(protected_inner, lookup)
        placeholder_map.each { |token, val| expanded = expanded.gsub(token, val) }
        expanded
      end

      def expand_vars(str, lookup)
        str.gsub(/(?<!\\)\$\{([A-Za-z_][A-Za-z0-9_]*)\}|(?<!\\)\$([A-Za-z_][A-Za-z0-9_]*)/) do
          lookup.fetch(Regexp.last_match(1) || Regexp.last_match(2), "").to_s
        end
      end

      def localhost_url?(value)
        return false unless present?(value)

        uri = URI.parse(value.to_s)
        return false unless uri.scheme && uri.host

        LOCALHOST_HOSTS.include?(uri.host.downcase.delete_prefix("[").delete_suffix("]"))
      rescue URI::InvalidURIError
        false
      end

      def test_run?(env: ENV, argv: ARGV)
        env["RAILS_ENV"] == "test" ||
          TEST_COMMANDS.include?(File.basename($PROGRAM_NAME.to_s)) ||
          Array(argv).any? { |arg| test_arg?(arg.to_s) } ||
          rake_test_task?
      end

      def test_arg?(arg)
        TEST_COMMANDS.include?(File.basename(arg)) || arg.match?(TEST_FILE_PATTERN) || arg.match?(TEST_TASK_PATTERN)
      end

      def rake_test_task?
        return false unless defined?(::Rake) && ::Rake.respond_to?(:application) &&
                            ::Rake.application.respond_to?(:top_level_tasks)

        Array(::Rake.application.top_level_tasks).any? { |task| task.to_s.match?(TEST_TASK_PATTERN) }
      end

      def refuse_uninitialized_worktree?(root, config, env_path, env)
        require_isolation = config.dig("guards", "require_isolation_in_worktrees")
        require_isolation = true if require_isolation.nil?
        return false unless require_isolation && linked_worktree?(root) && isolated_env_name?(env)
        return false if File.file?(env_path) || env["WORKTREE_SHARED_DB"] == "1"

        %w[DATABASE_URL DEV_DATABASE_URL TEST_DATABASE_URL].none? { |k| present?(env[k]) }
      end

      def isolated_env_name?(env)
        env_name = env["RAILS_ENV"] || env["RACK_ENV"]
        return %w[development test].include?(env_name) if env_name

        # Avoid blocking informational CLI commands such as `rails -v` or `rake -T`.
        !info_only_invocation?(ARGV)
      end

      def info_only_invocation?(argv)
        args = Array(argv).map(&:to_s)
        return false if args.empty?

        args.all? { |a| %w[-v --version -h --help -T --tasks].include?(a) }
      end

      def refuse!(root, on_refusal)
        message = <<~MSG.strip
          [yardwork] Refusing to boot uninitialized linked Git worktree at #{root}.
          Run `bin/worktree up` to provision an isolated PostgreSQL/Redis environment.
          Escape hatches: set WORKTREE_SHARED_DB=1 or an explicit DATABASE_URL.
        MSG
        return on_refusal.call(message) if on_refusal

        warn message
        exit 3
      end

      def compute_skipped_keys(config, env)
        skipped = Set.new
        # Explicit DATABASE_URL always wins over .worktree/env's DEV/TEST_DATABASE_URL.
        DATABASE_URL_OVERRIDES.each { |k| skipped << k } if present?(env["DATABASE_URL"])
        switches = config.dig("env", "switches")
        overrides = config.dig("env", "overrides")
        collect_switch_skips(skipped, switches, env)
        collect_localhost_url_skips(skipped, switches, overrides, env)
        skipped
      end

      def collect_switch_skips(skipped, switches, env)
        return unless switches.is_a?(Hash)

        switches.each do |switch_key, target_keys|
          Array(target_keys).each { |k| skipped << k.to_s } if env[switch_key.to_s] == "1"
        end
      end

      def collect_localhost_url_skips(skipped, switches, overrides, env)
        candidates = Set.new
        overrides.each_key { |k| candidates << k.to_s } if overrides.is_a?(Hash)
        switches.values.flatten.each { |k| candidates << k.to_s } if switches.is_a?(Hash)
        candidates.each do |key|
          skipped << key if key.end_with?("_URL") && !FORBIDDEN_KEYS.include?(key) && localhost_url?(env[key])
        end
      end

      def maybe_start_main_test_cluster(root, config, env, argv, skipped_keys, cluster_ready:, cluster_starter:)
        return unless should_auto_start_main_test_cluster?(root, config, env, argv)

        port = main_test_port(config, env)
        return if cluster_ready ? cluster_ready.call(port) : pg_ready?(port, config)
        return if cluster_starter ? cluster_starter.call(root) : run_worktree_up(root)

        warn "[yardwork] Failed to auto-start main checkout test cluster on port #{port}; " \
             "skipping #{MAIN_TEST_KEYS.join(", ")}."
        MAIN_TEST_KEYS.each { |k| skipped_keys << k }
      end

      def should_auto_start_main_test_cluster?(root, config, env, argv)
        main_checkout?(root) && main_test_cluster_enabled?(config) &&
          env["WORKTREE_SHARED_DB"] != "1" && !present?(env["DATABASE_URL"]) && test_run?(env: env, argv: argv)
      end

      def main_test_cluster_enabled?(config)
        pg_flag = config.dig("postgres", "main_checkout_test_cluster")
        return pg_flag == true unless pg_flag.nil?

        guard_flag = config.dig("guards", "main_checkout_test_cluster")
        guard_flag.nil? || guard_flag == true
      end

      def main_test_port(config, env)
        return env["WORKTREE_PG_PORT"].to_i if present?(env["WORKTREE_PG_PORT"])

        (config.dig("ports", "postgres") || 54_400).to_i
      end

      def pg_ready?(port, config)
        pg_isready = find_pg_isready(config)
        return false unless pg_isready

        Open3.capture3(pg_isready, "-h", "127.0.0.1", "-p", port.to_s, "-q").last.success?
      rescue Errno::ENOENT
        false
      end

      def find_pg_isready(config)
        cfg_dir = config.dig("postgres", "bin_dir")
        if cfg_dir && cfg_dir != "auto"
          candidate = File.join(cfg_dir, "pg_isready")
          return candidate if File.executable?(candidate)
        end

        find_in_path("pg_isready") ||
          DEFAULT_PG_BIN_DIRS.map { |d| File.join(d, "pg_isready") }.find { |c| File.executable?(c) }
      end

      def run_worktree_up(root)
        binstub = File.join(root, "bin", "worktree")
        cmd = File.executable?(binstub) ? binstub : find_in_path("yardwork")
        cmd ? Open3.capture3(cmd, "up", chdir: root).last.success? : false
      rescue Errno::ENOENT
        false
      end

      def apply_env_file(env_path, env, skipped_keys)
        parse_env_file(env_path, env: env).each do |key, value|
          env[key] = value unless FORBIDDEN_KEYS.include?(key) || skipped_keys.include?(key)
        end
      end

      def apply_defaults(config, env, skipped_keys)
        defaults = config.dig("env", "defaults")
        return unless defaults.is_a?(Hash)

        defaults.each do |key, value|
          k = key.to_s
          env[k] = value.to_s if env[k].nil? && !FORBIDDEN_KEYS.include?(k) && !skipped_keys.include?(k)
        end
      end

      def skip_already_booted?(root, env, force)
        !force && env.equal?(ENV) && (@booted_roots ||= Set.new).include?(root)
      end

      def mark_booted(root, env)
        (@booted_roots ||= Set.new) << root if env.equal?(ENV)
      end

      def present?(value) = !value.nil? && !value.empty?

      def find_in_path(executable)
        ENV.fetch("PATH", "").split(File::PATH_SEPARATOR).each do |dir|
          candidate = File.join(dir, executable)
          return candidate if !dir.empty? && File.file?(candidate) && File.executable?(candidate)
        end
        nil
      end

      def deep_merge(base, override)
        base.dup.tap do |result|
          override.each do |key, value|
            result[key] = result[key].is_a?(Hash) && value.is_a?(Hash) ? deep_merge(result[key], value) : value
          end
        end
      end

      def stringify_keys(obj)
        case obj
        when Hash then obj.each_with_object({}) { |(k, v), h| h[k.to_s] = stringify_keys(v) }
        when Array then obj.map { |v| stringify_keys(v) }
        else obj
        end
      end
    end
  end
end
