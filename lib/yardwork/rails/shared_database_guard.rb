# frozen_string_literal: true

require_relative "../errors"
require_relative "worktree_env"

module Yardwork
  module Rails
    module SharedDatabaseGuard
      DEFAULT_SHARED_PORT = 5432
      LOCAL_HOSTS = ["", "localhost", "127.0.0.1", "::1"].freeze

      module PrependedMethods
        def drop(configuration, *arguments)
          resolver = respond_to?(:resolve_configuration, true) ? method(:resolve_configuration) : nil
          SharedDatabaseGuard.check!("drop", configuration, resolver: resolver)
          super
        end

        def purge(configuration)
          resolver = respond_to?(:resolve_configuration, true) ? method(:resolve_configuration) : nil
          SharedDatabaseGuard.check!("purge", configuration, resolver: resolver)
          super
        end
      end

      class << self
        attr_reader :configured_root

        def install!(root: nil, target: nil) # rubocop:disable Naming/PredicateMethod
          @configured_root = WorktreeEnv.resolve_root(root || ENV["YARDWORK_ROOT"] || Dir.pwd)
          database_tasks = target || resolve_database_tasks
          return false unless database_tasks

          singleton = database_tasks.singleton_class
          return false if singleton.ancestors.include?(PrependedMethods)

          singleton.prepend(PrependedMethods)
          true
        end

        def check!(action, configuration, root: @configured_root, env: ENV, resolver: nil)
          config = normalize_config(configuration, resolver: resolver)
          settings = guard_settings(root)
          return unless blocked_with_settings?(action, config, root, env, settings)

          raise GuardError, build_message(action, config, settings[:shared_port])
        end

        def blocked?(action, config, root: @configured_root, env: ENV)
          settings = guard_settings(root)
          blocked_with_settings?(action, config, root, env, settings)
        end

        private

        def blocked_with_settings?(action, config, root, env, settings)
          return false unless settings[:block_shared_db_drop]
          return false if env["ALLOW_SHARED_DB_DROP"] == "1"
          return false unless postgres_adapter?(config[:adapter])
          return false unless local_host?(config[:host])

          effective_port = effective_port(config[:port], settings[:shared_port])
          return false unless effective_port == settings[:shared_port]
          return false if allowed_main_test_purge?(action, config[:database], root, settings)

          true
        end

        def resolve_database_tasks
          return nil unless defined?(::ActiveRecord::Tasks::DatabaseTasks)

          ::ActiveRecord::Tasks::DatabaseTasks
        end

        def guard_settings(root)
          yaml = root ? WorktreeEnv.load_config(root) : {}
          guards = yaml["guards"].is_a?(Hash) ? yaml["guards"] : {}
          pg = yaml["postgres"].is_a?(Hash) ? yaml["postgres"] : {}

          {
            shared_port: (pg["shared_port"] || DEFAULT_SHARED_PORT).to_i,
            test_database: pg["test_database"],
            block_shared_db_drop: guards.fetch("block_shared_db_drop", true) != false,
            allow_main_test_purge: guards.fetch("allow_main_test_purge", true) != false
          }
        end

        def allowed_main_test_purge?(action, database, root, settings)
          return false unless settings[:allow_main_test_purge]
          return false unless action.to_s == "purge"
          return false if root.nil? || !WorktreeEnv.main_checkout?(root)
          return false if settings[:test_database].nil? || settings[:test_database].empty?

          database.to_s == settings[:test_database].to_s
        end

        def postgres_adapter?(adapter)
          adapter.to_s.downcase.start_with?("postg")
        end

        def local_host?(host)
          return true if host.nil?

          normalized = host.to_s.strip.downcase.delete_prefix("[").delete_suffix("]")
          LOCAL_HOSTS.include?(normalized) || normalized.start_with?("/")
        end

        def effective_port(port, shared_port)
          return shared_port if port.nil? || port.to_s.empty?

          port.to_i
        end

        def normalize_config(configuration, resolver:)
          raw = if configuration.respond_to?(:configuration_hash)
                  configuration.configuration_hash
                elsif configuration.is_a?(Hash)
                  resolve_hash_config(configuration, resolver)
                elsif resolver
                  resolved = resolver.call(configuration)
                  resolved.respond_to?(:configuration_hash) ? resolved.configuration_hash : resolved
                else
                  {}
                end

          symbolize_hash(raw)
        end

        def resolve_hash_config(configuration, resolver)
          has_url = configuration.key?(:url) || configuration.key?("url")
          return configuration unless resolver && has_url

          resolved = resolver.call(configuration)
          resolved.respond_to?(:configuration_hash) ? resolved.configuration_hash : configuration
        rescue StandardError
          configuration
        end

        def symbolize_hash(hash)
          return {} unless hash.is_a?(Hash)

          hash.each_with_object({}) { |(k, v), acc| acc[k.to_sym] = v }
        end

        def build_message(action, config, shared_port)
          db = config[:database] || "(unknown)"
          port = effective_port(config[:port], shared_port)
          <<~MSG.strip
            [yardwork] Refused to #{action} PostgreSQL database '#{db}' on shared local server (port #{port}).
            Provision an isolated worktree cluster with `bin/worktree up`.
            To override deliberately, set ALLOW_SHARED_DB_DROP=1.
          MSG
        end
      end
    end
  end
end
