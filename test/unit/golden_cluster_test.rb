# frozen_string_literal: true

require_relative "../test_helper"

# rubocop:disable-next Minitest/MultipleAssertions
class GoldenClusterTest < Minitest::Test
  def test_load_schema_passes_target_rails_env_and_database_url
    with_temp_git_repo do |dir|
      FileUtils.mkdir_p(File.join(dir, "config"))
      FileUtils.mkdir_p(File.join(dir, "db"))
      File.write(File.join(dir, "config", "application.rb"), "module DemoApp\nend\n")
      File.write(File.join(dir, "db", "schema.rb"), "ActiveRecord::Schema.define {}\n")

      repo = Yardwork::GitRepo.new(dir)
      config = Yardwork::Config.load(dir)
      golden = Yardwork::GoldenCluster.new(repo: repo, config: config)

      calls = []
      golden.define_singleton_method(:run_cmd!) do |*args|
        calls << args
        ""
      end

      golden.send(:load_schema_if_present, 54_999, config.test_database)

      assert_equal 1, calls.length
      env, *cmd = calls.first

      assert_equal "test", env["RAILS_ENV"]
      assert_equal Yardwork::EnvFile.postgres_url(54_999, config.test_database), env["DATABASE_URL"]
      assert_equal %w[bundle exec rails db:schema:load], cmd[0..3]
    end
  end

  def test_shared_dump_failure_raises_prerequisite_error_with_guidance
    with_temp_git_repo do |dir|
      repo = Yardwork::GitRepo.new(dir)
      config = Yardwork::Config.load(dir)
      golden = Yardwork::GoldenCluster.new(repo: repo, config: config)

      golden.define_singleton_method(:run_cmd!) do |*_args|
        raise Yardwork::Error, "pg_dump: connection refused"
      end

      err = assert_raises(Yardwork::PrerequisiteError) do
        golden.send(:dump_shared_database!, "pg_dump", 5432, "demo_development", File.join(dir, "dump"))
      end

      assert_equal 2, err.exit_code
      assert_includes err.message, "golden --from-schema"
      assert_includes err.message, "5432"
    end
  end

  def test_check_divergence_raises_usage_error_for_missing_base_ref
    with_temp_git_repo do |dir|
      repo = Yardwork::GitRepo.new(dir)
      config = Yardwork::Config.load(dir)
      golden = Yardwork::GoldenCluster.new(repo: repo, config: config)

      err = assert_raises(Yardwork::UsageError) do
        golden.send(:check_divergence!, "does-not-exist-ref")
      end

      assert_includes err.message, "does-not-exist-ref"
    end
  end
end
