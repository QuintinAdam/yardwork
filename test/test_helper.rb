# frozen_string_literal: true

$LOAD_PATH.unshift File.expand_path("../lib", __dir__)

require "fileutils"
require "json"
require "minitest/autorun"
require "open3"
require "socket"
require "stringio"
require "tmpdir"
require "yardwork"

module YardworkTestHelpers
  def with_temp_git_repo(branch: "main")
    raw_dir = Dir.mktmpdir("yardwork-test-")
    dir = File.realpath(raw_dir)
    run_git!(dir, "init", "-b", branch)
    run_git!(dir, "config", "user.email", "test@example.com")
    run_git!(dir, "config", "user.name", "Yardwork Test")
    run_git!(dir, "config", "gc.auto", "0")
    run_git!(dir, "config", "maintenance.auto", "false")
    File.write(File.join(dir, "README.md"), "# Test repo\n")
    run_git!(dir, "add", "README.md")
    run_git!(dir, "commit", "-m", "Initial commit")
    yield dir
  ensure
    FileUtils.rm_rf(raw_dir) if raw_dir
  end

  def with_env(overrides)
    saved = {}
    overrides.each do |key, value|
      saved[key] = ENV.key?(key) ? ENV[key] : :__unset__
      if value.nil?
        ENV.delete(key)
      else
        ENV[key] = value
      end
    end
    yield
  ensure
    saved.each do |key, value|
      if value == :__unset__
        ENV.delete(key)
      else
        ENV[key] = value
      end
    end
  end

  def run_git!(dir, *args)
    out, err, status = Open3.capture3("git", "-C", dir, *args)
    raise "git #{args.join(" ")} failed: #{err}\n#{out}" unless status.success?

    out.strip
  end

  def run_cli(*args, cwd:)
    stdout = StringIO.new
    stderr = StringIO.new
    code = Yardwork::CLI::App.new(args, stdout: stdout, stderr: stderr, cwd: cwd).run
    [code, stdout.string, stderr.string]
  end

  def find_free_port_base
    # Return a high base port unlikely to conflict with anything or 5432
    server = TCPServer.new("127.0.0.1", 0)
    base = server.addr[1]
    server.close
    base > 40_000 ? base - 20_000 : base
  end
end

Minitest::Test.include(YardworkTestHelpers)
