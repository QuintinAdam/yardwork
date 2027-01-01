# frozen_string_literal: true

require_relative "../test_helper"

# rubocop:disable-next Minitest/MultipleAssertions
class SchemaDumperTest < Minitest::Test
  def test_scratch_db_name_respects_postgres_63_byte_limit
    with_temp_git_repo do |dir|
      FileUtils.mkdir_p(File.join(dir, "config"))
      long_name = "a" * 80
      File.write(File.join(dir, "config", "worktree.yml"), "app_name: #{long_name}\n")

      repo = Yardwork::GitRepo.new(dir)
      cfg = Yardwork::Config.load(dir)
      dumper = Yardwork::SchemaDumper.new(repo: repo, config: cfg)
      name1 = dumper.send(:build_scratch_db_name)
      name2 = dumper.send(:build_scratch_db_name)

      assert_operator name1.length, :<=, 63
      refute_equal name1, name2
    end
  end

  def test_run_rails_sets_database_dev_and_test_urls_to_scratch_db
    with_temp_git_repo do |dir|
      FileUtils.mkdir_p(File.join(dir, "config"))
      File.write(File.join(dir, "config", "application.rb"), "module DemoApp\nend\n")

      repo = Yardwork::GitRepo.new(dir)
      cfg = Yardwork::Config.load(dir)
      dumper = Yardwork::SchemaDumper.new(repo: repo, config: cfg)

      calls = []
      dumper.define_singleton_method(:run_cmd!) do |*args|
        calls << args
        ""
      end

      dumper.send(:run_rails_if_available, 54_401, "demo_scratch", "db:migrate")

      assert_equal 1, calls.length
      env = calls.first.first
      expected = "postgres://127.0.0.1:54401/demo_scratch"

      assert_equal expected, env["DATABASE_URL"]
      assert_equal expected, env["DEV_DATABASE_URL"]
      assert_equal expected, env["TEST_DATABASE_URL"]
    end
  end
end
