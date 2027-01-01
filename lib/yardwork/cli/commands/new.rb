# frozen_string_literal: true

module Yardwork
  module CLI
    module Commands
      class New < Base
        def run
          parser = OptionParser.new do |opts|
            opts.banner = "Usage: yardwork new <branch> [base]"
          end
          parse_options!(parser)

          branch = @argv.shift
          base = @argv.shift
          raise UsageError, "Usage: yardwork new <branch> [base]" if branch.nil? || branch.empty?

          dest = repo.sibling_path_for(branch)
          created = repo.add_worktree(path: dest, branch: branch, base: base)
          print_line("Created worktree #{created} on branch '#{branch}'")

          Up.new([], stdout: @stdout, stderr: @stderr, cwd: created).run
        end
      end
    end
  end
end
