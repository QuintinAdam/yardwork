# frozen_string_literal: true

require_relative "../test_helper"

# rubocop:disable-next Minitest/MultipleAssertions
class RedisAdapterTest < Minitest::Test
  def test_pid_rejects_zero_and_corrupt_values
    Dir.mktmpdir("yardwork-redis-") do |dir|
      tc = Yardwork::Toolchain.new(repo_root: dir)
      redis = Yardwork::Adapters::Redis.new(state_dir: dir, port: 6499, toolchain: tc)

      File.write(redis.pid_file, "0\n")

      assert_nil redis.pid
      refute_predicate redis, :running?

      File.write(redis.pid_file, "corrupt\n")

      assert_nil redis.pid
      refute_predicate redis, :running?
    end
  end

  def test_env_and_url_use_loopback_port
    Dir.mktmpdir("yardwork-redis-env-") do |dir|
      tc = Yardwork::Toolchain.new(repo_root: dir)
      redis = Yardwork::Adapters::Redis.new(state_dir: dir, port: 6407, toolchain: tc)

      assert_equal "redis://127.0.0.1:6407/0", redis.url
      assert_equal({ "WORKTREE_REDIS_PORT" => "6407", "REDIS_URL" => "redis://127.0.0.1:6407/0" }, redis.env)
    end
  end
end
