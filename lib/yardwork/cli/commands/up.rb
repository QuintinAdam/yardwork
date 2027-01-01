# frozen_string_literal: true

require "fileutils"
require "open3"

module Yardwork
  module CLI
    module Commands
      class Up < Base
        def run
          parser = OptionParser.new do |opts|
            opts.banner = "Usage: yardwork up"
          end
          parse_options!(parser)

          if repo.main?
            bring_up_main
          else
            bring_up_linked
          end
          Errors::EXIT_OK
        end

        private

        def bring_up_main
          unless config.main_checkout_test_cluster?
            print_line("Main checkout test cluster disabled in config.")
            return
          end

          allocator = SlotAllocator.new(repo: repo, config: config, toolchain: toolchain)
          allocation = allocator.with_lock { allocator.allocate_for_current }
          pg_port = allocation[:ports][:postgres]
          env_values = EnvFile.build_main_env(config: config, pg_port: pg_port)
          worktree_env_file.write(env_values)

          ensure_pg_cluster!(pg_port)
          print_line("Main checkout test cluster ready on slot 0 (postgres: #{pg_port})")
        end

        def bring_up_linked
          golden = GoldenCluster.new(repo: repo, config: config, toolchain: toolchain)
          unless golden.exists?
            raise PrerequisiteError, "No golden cluster found at #{golden.dir}. Run `yardwork golden` first."
          end

          allocation = allocate_slot!
          env_values = EnvFile.build_linked_env(config: config, slot: allocation[:slot], ports: allocation[:ports])
          worktree_env_file.write(env_values)

          ensure_pg_cluster!(allocation[:ports][:postgres])
          ensure_redis!(allocation[:ports][:redis]) if allocation[:ports][:redis]
          copy_configured_files!
          run_hooks!(config.after_up_hooks, env: env_values)
          run_rails_migrate!(env_values)

          print_summary(allocation)
        end

        def allocate_slot!
          allocator = SlotAllocator.new(repo: repo, config: config, toolchain: toolchain)
          allocator.with_lock do
            result = allocator.allocate_for_current
            env_values = EnvFile.build_linked_env(config: config, slot: result[:slot], ports: result[:ports])
            worktree_env_file.write(env_values)
            result
          end
        end

        def ensure_pg_cluster!(pg_port)
          pg = postgres_adapter(port: pg_port)
          unless pg.initialized?
            golden = GoldenCluster.new(repo: repo, config: config, toolchain: toolchain)
            raise PrerequisiteError, "No golden cluster found at #{golden.dir}." unless golden.exists?

            FileUtils.mkdir_p(repo.worktree_state_dir)
            strategy = CopyOnWrite.clone(golden.dir, pg.data_dir)
            @cow_strategy = strategy
          end
          pg.start!
        end

        def ensure_redis!(redis_port)
          redis_adapter(port: redis_port).start!
        end

        def copy_configured_files!
          config.copy_files.each do |rel_path|
            src = File.join(repo.main_root, rel_path)
            dest = File.join(repo.root, rel_path)
            next unless File.exist?(src) && !File.exist?(dest)

            FileUtils.mkdir_p(File.dirname(dest))
            FileUtils.cp_r(src, dest, preserve: true)
          end
        end

        def print_summary(allocation)
          ports = allocation[:ports]
          parts = ["slot=#{allocation[:slot]}", "pg=#{ports[:postgres]}", "rails=#{ports[:rails]}"]
          parts << "redis=#{ports[:redis]}" if ports[:redis]
          parts << "cow=#{@cow_strategy}" if @cow_strategy
          print_line("Worktree ready (#{parts.join(", ")})")
        end
      end
    end
  end
end
