# frozen_string_literal: true

require_relative "yardwork/version"

module Yardwork
  autoload :Errors, "yardwork/errors"
  autoload :Error, "yardwork/errors"
  autoload :PrerequisiteError, "yardwork/errors"
  autoload :GuardError, "yardwork/errors"
  autoload :ResourceError, "yardwork/errors"
  autoload :UsageError, "yardwork/errors"
  autoload :ConfigError, "yardwork/errors"

  autoload :Config, "yardwork/config"
  autoload :GitRepo, "yardwork/git_repo"
  autoload :Toolchain, "yardwork/toolchain"
  autoload :CopyOnWrite, "yardwork/copy_on_write"
  autoload :SystemLimits, "yardwork/system_limits"
  autoload :SlotAllocator, "yardwork/slot_allocator"
  autoload :EnvFile, "yardwork/env_file"
  autoload :ProcessManager, "yardwork/process_manager"
  autoload :LockRunner, "yardwork/lock_runner"
  autoload :GoldenCluster, "yardwork/golden_cluster"
  autoload :SchemaDumper, "yardwork/schema_dumper"
  autoload :Doctor, "yardwork/doctor"
  autoload :SkillInstaller, "yardwork/skill_installer"

  module Adapters
    autoload :Base, "yardwork/adapters/base"
    autoload :Postgres, "yardwork/adapters/postgres"
    autoload :Redis, "yardwork/adapters/redis"
  end

  module Rails
    autoload :WorktreeEnv, "yardwork/rails/worktree_env"
    autoload :SharedDatabaseGuard, "yardwork/rails/shared_database_guard"
    autoload :StructureSqlCleaner, "yardwork/rails/structure_sql_cleaner"
  end

  module CLI
    autoload :App, "yardwork/cli/app"
  end

  def self.root
    File.expand_path("..", __dir__)
  end
end

require "yardwork/rails/railtie" if defined?(Rails::Railtie)
