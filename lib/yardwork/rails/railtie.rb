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

        if root && WorktreeEnv.load_config(root).dig("guards", "clean_structure_sql") == true &&
           ::Rake::Task.task_defined?("db:schema:dump")
          ::Rake::Task["db:schema:dump"].enhance do
            structure_path = File.join(root, "db", "structure.sql")
            StructureSqlCleaner.clean_file!(structure_path)
          end
        end
      end
    end
  end
end
