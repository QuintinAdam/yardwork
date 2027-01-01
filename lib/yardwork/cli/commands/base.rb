# frozen_string_literal: true

require "optparse"

module Yardwork
  module CLI
    module Commands
      class Base
        def initialize(argv, stdout: $stdout, stderr: $stderr, cwd: Dir.pwd)
          @argv = argv.dup
          @stdout = stdout
          @stderr = stderr
          @cwd = cwd
        end

        def run
          raise NotImplementedError, "#{self.class}#run must be implemented."
        end

        protected

        def repo
          @repo ||= GitRepo.new(@cwd)
        end

        def config
          @config ||= Config.load(repo.main_root)
        end

        def toolchain
          @toolchain ||= Toolchain.new(repo_root: repo.root, config: config)
        end

        def worktree_env_file
          EnvFile.new(repo.env_file_path)
        end

        def postgres_adapter(port:)
          Adapters::Postgres.new(
            data_dir: File.join(repo.worktree_state_dir, "pg"),
            port: port,
            config: config,
            toolchain: toolchain,
            log_path: File.join(repo.worktree_state_dir, "postgres.log")
          )
        end

        def redis_adapter(port:)
          Adapters::Redis.new(
            state_dir: File.join(repo.worktree_state_dir, "redis"),
            port: port,
            toolchain: toolchain
          )
        end

        def parse_options!(parser)
          parser.parse!(@argv)
        rescue OptionParser::ParseError => e
          raise UsageError, e.message
        end

        def print_line(text = "")
          @stdout.puts(text)
        rescue Errno::EPIPE
          nil
        end

        def print_error(text)
          @stderr.puts(text)
        rescue Errno::EPIPE
          nil
        end

        def print_json(data)
          print_line(JSON.pretty_generate(data))
        end

        def run_hooks!(hook_list, env: {})
          hook_list.each do |cmd|
            full_env = toolchain.augmented_env(env)
            _out, err, status = Open3.capture3(full_env, cmd, chdir: repo.root)
            next if status.success?

            raise Error, "Hook failed (#{cmd}): #{err.strip}"
          end
        end

        def run_rails_migrate!(env)
          return unless config.rails_app?

          with_preserved_schema do
            migrate_env = toolchain.augmented_env(env)
            cmd = %w[bundle exec rails db:migrate]
            _out, err, status = Open3.capture3(migrate_env, *cmd, chdir: repo.root)
            raise Error, "Development migrate failed: #{err.strip}" unless status.success?

            test_env = migrate_env.merge("RAILS_ENV" => "test")
            _out, err, status = Open3.capture3(test_env, *cmd, chdir: repo.root)
            raise Error, "Test migrate failed: #{err.strip}" unless status.success?
          end
        end

        def with_preserved_schema
          saved = config.preserve_schema_on_migrate? ? snapshot_files(tracked_schema_files) : nil
          yield
        ensure
          restore_files(saved) if saved
        end

        def tracked_schema_files
          %w[db/schema.rb db/structure.sql]
            .map { |rel| File.join(repo.root, rel) }
            .select { |path| File.file?(path) }
        end

        def snapshot_files(paths)
          paths.to_h { |path| [path, File.binread(path)] }
        end

        def restore_files(snapshot)
          snapshot.each { |path, bytes| File.binwrite(path, bytes) }
        end
      end
    end
  end
end
