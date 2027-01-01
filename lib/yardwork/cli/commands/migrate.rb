# frozen_string_literal: true

require "open3"

module Yardwork
  module CLI
    module Commands
      class Migrate < Base
        def run
          parser = OptionParser.new do |opts|
            opts.banner = "Usage: yardwork migrate"
          end
          parse_options!(parser)

          env = worktree_env_file.read
          raise GuardError, "Worktree is not initialized. Run `yardwork up` first." if env.empty?

          schema_files = tracked_schema_files
          saved = snapshot_files(schema_files) if config.preserve_schema_on_migrate?

          begin
            run_rails_migrate!(env)
          ensure
            restore_files(saved) if saved
          end

          print_line("Migrations complete.")
          Errors::EXIT_OK
        end

        private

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
