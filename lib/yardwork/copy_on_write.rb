# frozen_string_literal: true

require "fileutils"
require "open3"

begin
  require "fiddle" if defined?(Fiddle) || Gem::Specification.find_all_by_name("fiddle").any?
rescue LoadError
  nil
end

module Yardwork
  module CopyOnWrite
    module_function

    def strategy
      return @strategy if defined?(@strategy) && @strategy

      @strategy = detect_strategy
    end

    def reset_strategy!
      @strategy = nil
    end

    def clone(src, dest, forced_strategy: nil)
      raise ArgumentError, "Source path does not exist: #{src}" unless File.exist?(src)

      canonical_src = resolve_existing_canonical(src)
      canonical_dest = resolve_existing_canonical(dest)
      if canonical_dest == canonical_src ||
         canonical_dest.start_with?("#{canonical_src}/") ||
         canonical_src.start_with?("#{canonical_dest}/")
        raise ArgumentError, "Destination path cannot overlap with source path: #{dest}"
      end

      FileUtils.mkdir_p(File.dirname(dest))
      chosen = forced_strategy || strategy

      perform_clone(src, dest, chosen)
    end

    def resolve_existing_canonical(path)
      current = File.expand_path(path.to_s)
      suffix = []
      until File.exist?(current)
        parent = File.dirname(current)
        break if parent == current

        suffix.unshift(File.basename(current))
        current = parent
      end
      base = File.exist?(current) ? GitRepo.canonical(current) : current
      suffix.empty? ? base : File.join(base, *suffix)
    end

    def detect_strategy
      if darwin?
        return :apfs_clonefile if clonefile_function
        return :apfs_cp if File.executable?("/bin/cp")
      elsif linux?
        return :linux_reflink if cp_supports_reflink?
      end

      :copy
    end

    def darwin?
      RbConfig::CONFIG["host_os"].to_s.include?("darwin")
    end

    def linux?
      RbConfig::CONFIG["host_os"].to_s.include?("linux")
    end

    def clonefile_function
      return nil unless defined?(Fiddle)

      @clonefile_function ||= begin
        libc = Fiddle.dlopen(nil)
        addr = libc["clonefile"]
        Fiddle::Function.new(addr, [Fiddle::TYPE_VOIDP, Fiddle::TYPE_VOIDP, Fiddle::TYPE_INT], Fiddle::TYPE_INT)
      rescue Fiddle::DLError
        nil
      end
    end

    def cp_supports_reflink?
      out, _err, status = Open3.capture3("cp", "--help")
      status.success? && out.include?("--reflink")
    rescue Errno::ENOENT
      false
    end

    def perform_clone(src, dest, chosen)
      case chosen
      when :apfs_clonefile
        clone_via_syscall(src, dest) || clone_via_apfs_cp(src, dest) || clone_via_ruby_copy(src, dest)
      when :apfs_cp
        clone_via_apfs_cp(src, dest) || clone_via_ruby_copy(src, dest)
      when :linux_reflink
        clone_via_linux_reflink(src, dest) || clone_via_ruby_copy(src, dest)
      else
        clone_via_ruby_copy(src, dest)
      end
    end

    def clone_via_syscall(src, dest)
      fn = clonefile_function
      return nil unless fn

      FileUtils.rm_rf(dest)
      result = fn.call(src, dest, 0)
      result.zero? ? :apfs_clonefile : nil
    rescue StandardError
      nil
    end

    def clone_via_apfs_cp(src, dest)
      FileUtils.rm_rf(dest)
      _out, _err, status = Open3.capture3("/bin/cp", "-c", "-R", src, dest)
      return :apfs_cp if status.success?

      FileUtils.rm_rf(dest)
      nil
    rescue StandardError
      FileUtils.rm_rf(dest)
      nil
    end

    def clone_via_linux_reflink(src, dest)
      FileUtils.rm_rf(dest)
      # Use --reflink=always so ext4/tmpfs falls back to :copy instead of falsely reporting CoW.
      _out, _err, status = Open3.capture3("cp", "--reflink=always", "-a", src, dest)
      return :linux_reflink if status.success?

      FileUtils.rm_rf(dest)
      nil
    rescue StandardError
      FileUtils.rm_rf(dest)
      nil
    end

    def clone_via_ruby_copy(src, dest)
      FileUtils.rm_rf(dest)
      FileUtils.cp_r(src, dest, preserve: true)
      :copy
    end
  end
end
