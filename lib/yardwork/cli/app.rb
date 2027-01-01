# frozen_string_literal: true

require_relative "commands/base"
require_relative "commands/doctor"
require_relative "commands/init"
require_relative "commands/golden"
require_relative "commands/golden_migrate"
require_relative "commands/new"
require_relative "commands/up"
require_relative "commands/migrate"
require_relative "commands/dump"
require_relative "commands/status"
require_relative "commands/list"
require_relative "commands/exec"
require_relative "commands/env"
require_relative "commands/prune"
require_relative "commands/down"
require_relative "commands/install_skill"

module Yardwork
  module CLI
    class App
      COMMANDS = {
        "doctor" => Commands::Doctor,
        "init" => Commands::Init,
        "golden" => Commands::Golden,
        "golden-migrate" => Commands::GoldenMigrate,
        "new" => Commands::New,
        "up" => Commands::Up,
        "migrate" => Commands::Migrate,
        "dump" => Commands::Dump,
        "status" => Commands::Status,
        "list" => Commands::List,
        "exec" => Commands::Exec,
        "env" => Commands::Env,
        "prune" => Commands::Prune,
        "down" => Commands::Down,
        "install-skill" => Commands::InstallSkill
      }.freeze

      def initialize(argv, stdout: $stdout, stderr: $stderr, cwd: Dir.pwd)
        @argv = argv.dup
        @stdout = stdout
        @stderr = stderr
        @cwd = cwd
      end

      def run
        cmd_name = @argv.shift
        return print_help(Errors::EXIT_OK) if cmd_name.nil? || %w[-h --help help].include?(cmd_name)
        return print_version if %w[-v --version version].include?(cmd_name)

        klass = COMMANDS[cmd_name]
        raise UsageError, "Unknown command '#{cmd_name}'. Run `yardwork --help` for usage." unless klass

        klass.new(@argv, stdout: @stdout, stderr: @stderr, cwd: @cwd).run
      rescue Yardwork::Error => e
        @stderr.puts("yardwork: #{e.message}")
        e.exit_code
      rescue Interrupt
        @stderr.puts("yardwork: interrupted")
        130
      rescue Errno::EPIPE
        Errors::EXIT_OK
      rescue StandardError => e
        if ENV["YARDWORK_DEBUG"] == "1"
          @stderr.puts("yardwork: #{e.class}: #{e.message}\n#{Array(e.backtrace).join("\n")}")
        else
          @stderr.puts("yardwork: #{e.message} (set YARDWORK_DEBUG=1 for backtrace)")
        end
        Errors::EXIT_ERROR
      end

      private

      def print_version
        @stdout.puts("yardwork #{Yardwork::VERSION}")
        Errors::EXIT_OK
      end

      def print_help(exit_code)
        @stdout.puts(help_text)
        exit_code
      end

      def help_text
        <<~HELP
          Usage: yardwork <command> [options]

          Commands:
            doctor [--json]                              Check environment prerequisites
            init [--force]                               Write config/worktree.yml and update .gitignore
            golden [--from-schema]                       Build or refresh the stopped golden PG cluster
            golden-migrate [--base REF] [--allow-diverged]
                                                         Migrate a cloned golden cluster with scratch Redis
            new <branch> [base]                          Create sibling worktree and bring it up
            up                                           Allocate slot, clone golden, start PG & Redis
            migrate                                      Run migrations on worktree dev & test DBs
            dump                                         Dump schema from a clean scratch database
            status [--json]                              Show current worktree slot, ports, and PIDs
            list [--json]                                List all worktrees with status & system limits
            exec [--lock] -- <cmd...>                    Run command with .worktree/env loaded
            env [--format sh|fish|json]                  Print shell exports for the current worktree
            prune                                        Stop orphaned PG/Redis & clear stale locks
            down [--remove [--force]]                    Stop services and tear down worktree state
            install-skill [--agent ...] [--with-hooks] [--force]
                                                         Install AI agent skill & optional safety hooks

          Options:
            -h, --help                                   Show this help message
            -v, --version                                Show Yardwork version
        HELP
      end
    end
  end
end
