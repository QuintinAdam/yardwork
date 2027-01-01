# frozen_string_literal: true

require "open3"

module Yardwork
  module SystemLimits
    module_function

    def darwin?
      RbConfig::CONFIG["host_os"].to_s.include?("darwin")
    end

    def shm_status
      return { available: false, used: nil, max: nil, free: nil } unless darwin?

      max = sysctl_int("kern.sysv.shmmni")
      used = count_ipcs_segments
      return { available: false, used: used, max: max, free: nil } if max.nil? || used.nil?

      { available: true, used: used, max: max, free: [max - used, 0].max }
    end

    def fd_status
      return { available: false, used: nil, max: nil, free: nil } unless darwin?

      used = sysctl_int("kern.num_files")
      max = sysctl_int("kern.maxfiles")
      return { available: false, used: used, max: max, free: nil } if max.nil? || used.nil?

      { available: true, used: used, max: max, free: [max - used, 0].max }
    end

    def snapshot
      {
        shm: shm_status,
        fd: fd_status
      }
    end

    def check_shm_capacity!(required: 1)
      status = shm_status
      return true unless status[:available]
      return true if status[:free] >= required

      raise ResourceError,
            "SysV shared memory segment table is full (#{status[:used]}/#{status[:max]} used). " \
            "Stop unused worktree clusters with `yardwork prune` or `yardwork down` before starting PostgreSQL."
    end

    def sysctl_int(key)
      out, _err, status = Open3.capture3("sysctl", "-n", key)
      return nil unless status.success?

      Integer(out.strip, 10)
    rescue ArgumentError, Errno::ENOENT
      nil
    end

    def count_ipcs_segments
      out, _err, status = Open3.capture3("ipcs", "-m")
      return nil unless status.success?

      out.each_line.count { |line| line.start_with?("m ") }
    rescue Errno::ENOENT
      nil
    end
  end
end
