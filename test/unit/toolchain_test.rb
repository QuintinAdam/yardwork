# frozen_string_literal: true

require_relative "../test_helper"

class ToolchainTest < Minitest::Test
  def test_honors_worktree_pg_bin_override
    Dir.mktmpdir("yardwork-tc-") do |dir|
      fake_bin = File.join(dir, "pg-bin")
      FileUtils.mkdir_p(fake_bin)
      %w[pg_ctl initdb].each do |tool|
        path = File.join(fake_bin, tool)
        File.write(path, "#!/bin/sh\necho ok\n")
        FileUtils.chmod(0o755, path)
      end

      with_env("WORKTREE_PG_BIN" => fake_bin) do
        tc = Yardwork::Toolchain.new(repo_root: dir)

        assert_equal fake_bin, tc.pg_bin_dir
        assert_equal File.join(fake_bin, "pg_ctl"), tc.pg_tool("pg_ctl")
      end
    end
  end

  def test_does_not_mix_binaries_across_directories
    Dir.mktmpdir("yardwork-tc-nomix-") do |dir|
      fake_bin = File.join(dir, "pg-bin")
      FileUtils.mkdir_p(fake_bin)
      %w[pg_ctl initdb].each do |tool|
        path = File.join(fake_bin, tool)
        File.write(path, "#!/bin/sh\necho ok\n")
        FileUtils.chmod(0o755, path)
      end

      with_env("WORKTREE_PG_BIN" => fake_bin) do
        tc = Yardwork::Toolchain.new(repo_root: dir)

        assert_nil tc.pg_tool("psql")
      end
    end
  end

  def test_recognizes_mise_toml_for_version_manager_bins
    Dir.mktmpdir("yardwork-tc-mise-") do |dir|
      File.write(File.join(dir, "mise.toml"), "[tools]\nruby = \"3.3\"\n")
      tc = Yardwork::Toolchain.new(repo_root: dir)

      assert tc.send(:version_file?)
    end
  end
end
