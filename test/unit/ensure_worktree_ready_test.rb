# frozen_string_literal: true

require_relative "../test_helper"

class EnsureWorktreeReadyTest < Minitest::Test
  SCRIPT_PATH = File.expand_path("../../skills/yardwork/scripts/ensure-worktree-ready.sh", __dir__)

  def test_reads_worktree_pg_port_and_skips_up_when_ready
    with_temp_git_repo do |dir|
      bin_dir = File.join(dir, "bin")
      stub_dir = File.join(dir, "stubs")
      FileUtils.mkdir_p([bin_dir, stub_dir, File.join(dir, ".worktree")])

      up_marker = File.join(dir, "up_called")
      write_exe(File.join(bin_dir, "worktree"), <<~SH)
        #!/usr/bin/env bash
        if [[ "$1" == "up" ]]; then touch "#{up_marker}"; fi
        echo "status:$1"
      SH
      write_exe(File.join(stub_dir, "pg_isready"), <<~SH)
        #!/usr/bin/env bash
        [[ "$*" == *"-p 54407"* ]]
      SH
      File.write(File.join(dir, ".worktree", "env"), "export WORKTREE_PG_PORT=\"54407\"\n")

      env = { "PATH" => "#{stub_dir}:#{ENV.fetch("PATH", "")}" }
      out, err, status = Open3.capture3(env, SCRIPT_PATH, chdir: dir)

      assert_predicate status, :success?, err
      assert_includes out, "status:status"
      refute_path_exists up_marker
    end
  end

  private

  def write_exe(path, content)
    File.write(path, content)
    FileUtils.chmod(0o755, path)
  end
end
