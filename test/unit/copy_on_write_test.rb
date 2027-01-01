# frozen_string_literal: true

require_relative "../test_helper"

class CopyOnWriteTest < Minitest::Test
  def test_clones_directory_tree_and_returns_strategy
    Dir.mktmpdir("yardwork-cow-") do |raw|
      base = File.realpath(raw)
      src = File.join(base, "src")
      dest = File.join(base, "dest")
      FileUtils.mkdir_p(File.join(src, "nested"))
      File.write(File.join(src, "nested", "data.txt"), "hello cow")

      strategy = Yardwork::CopyOnWrite.clone(src, dest)

      assert_includes %i[apfs_clonefile apfs_cp linux_reflink copy], strategy
      assert_equal "hello cow", File.read(File.join(dest, "nested", "data.txt"))

      # Mutating clone must not mutate source
      File.write(File.join(dest, "nested", "data.txt"), "mutated")

      assert_equal "hello cow", File.read(File.join(src, "nested", "data.txt"))
    end
  end

  def test_ruby_copy_fallback
    Dir.mktmpdir("yardwork-cow-fallback-") do |raw|
      base = File.realpath(raw)
      src = File.join(base, "src")
      dest = File.join(base, "dest")
      FileUtils.mkdir_p(src)
      File.write(File.join(src, "a.txt"), "alpha")

      strategy = Yardwork::CopyOnWrite.clone(src, dest, forced_strategy: :copy)

      assert_equal :copy, strategy
      assert_equal "alpha", File.read(File.join(dest, "a.txt"))
    end
  end

  def test_rejects_destination_inside_source
    Dir.mktmpdir("yardwork-cow-nested-") do |raw|
      base = File.realpath(raw)
      src = File.join(base, "src")
      FileUtils.mkdir_p(src)

      assert_raises(ArgumentError) do
        Yardwork::CopyOnWrite.clone(src, File.join(src, "child"))
      end
      assert_raises(ArgumentError) do
        Yardwork::CopyOnWrite.clone(src, base)
      end
    end
  end
end
