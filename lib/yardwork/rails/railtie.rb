# frozen_string_literal: true

require_relative "worktree_env"
require_relative "shared_database_guard"
require_relative "structure_sql_cleaner"

module Yardwork
  module Rails
    class Railtie < ::Rails::Railtie
      config.before_configuration do
        WorktreeEnv.boot!(root: ::Rails.root.to_s) if ::Rails.root
      end

      initializer "yardwork.shared_database_guard" do
        ActiveSupport.on_load(:active_record) do
          SharedDatabaseGuard.install!(root: ::Rails.root&.to_s)
        end
      end

      rake_tasks do
        root = ::Rails.root&.to_s
        SharedDatabaseGuard.install!(root: root)

        if root && WorktreeEnv.load_config(root).dig("guards", "clean_structure_sql") == true
          enhance_schema_dump = lambda do
            next unless ::Rake::Task.task_defined?("db:schema:dump")

            ::Rake::Task["db:schema:dump"].enhance do
              StructureSqlCleaner.clean_file!(File.join(root, "db", "structure.sql"))
            end
          end

          if ::Rake::Task.task_defined?("db:schema:dump")
            enhance_schema_dump.call
          elsif defined?(::ActiveRecord::Tasks::DatabaseTasks)
            ::ActiveRecord::Tasks::DatabaseTasks.singleton_class.prepend(
              Module.new do
                define_method(:dump_schema) do |db_config, *args|
                  result = super(db_config, *args)
                  StructureSqlCleaner.clean_file!(File.join(root, "db", "structure.sql"))
                  result
                end
              end
            )
          end
        end
      end
    end
  end
end
