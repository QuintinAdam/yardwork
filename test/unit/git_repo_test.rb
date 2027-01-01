# frozen_string_literal: true

require_relative "../test_helper"

# rubocop:disable-next Minitest/MultipleAssertions
class GitRepoTest < Minitest::Test
  def test_canonicalizes_paths_and_detects_main_vs_linked_worktree
    with_temp_git_repo do |main_dir|
      repo = Yardwork::GitRepo.new(main_dir)

      assert_predicate repo, :main?
      refute_predicate repo, :linked?
      assert_equal "main", repo.current_branch
      assert_equal File.realpath(main_dir), repo.root

      wt_path = repo.sibling_path_for("feat/login")
      begin
        created = repo.add_worktree(path: wt_path, branch: "feat/login")
        wt_repo = Yardwork::GitRepo.new(created)

        assert_predicate wt_repo, :linked?
        refute_predicate wt_repo, :main?
        assert_equal repo.common_dir, wt_repo.common_dir
        assert_equal repo.main_root, wt_repo.main_root
        assert_equal "feat/login", wt_repo.current_branch
        assert_equal 2, wt_repo.worktree_list.length
      ensure
        repo.remove_worktree(wt_path, force: true) if File.exist?(wt_path)
      end
    end
  end
end
