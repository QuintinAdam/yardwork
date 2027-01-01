# frozen_string_literal: true

require "open3"

module Yardwork
  class ProcessManager
    AGENT_PATTERNS = %w[claude codex antigravity cursor].freeze
    ORPHAN_COMMANDS = %w[postgres postmaster redis-server].freeze

    attr_reader :toolchain

    def initialize(toolchain: nil)
      @toolchain = toolchain || Toolchain.new(repo_root: nil)
    end

    def processes_in_directory(root_dir)
      target = GitRepo.canonical(root_dir)
      entries = discover_cwd_entries
      matched = entries.select do |entry|
        cwd = GitRepo.canonical(entry[:cwd])
        cwd == target || cwd.start_with?("#{target}/")
      end

      excluded = protected_pids(entries)
      matched.reject { |entry| excluded.include?(entry[:pid]) }
    end

    def live_agents_in(root_dir)
      processes_in_directory(root_dir).select { |entry| agent_command?(entry[:command]) }
    end

    def stop_processes_in(root_dir, timeout: 5)
      targets = processes_in_directory(root_dir)
      stop_pids(targets.map { |e| e[:pid] }, timeout: timeout)
    end

    def stop_pids(pids, timeout: 5)
      alive = pids.uniq.select { |pid| process_alive?(pid) }
      return [] if alive.empty?

      signal_pids(alive, "TERM")
      wait_for_exit(alive, timeout: timeout)

      remaining = alive.select { |pid| process_alive?(pid) }
      unless remaining.empty?
        signal_pids(remaining, "KILL")
        wait_for_exit(remaining, timeout: 2)
      end

      alive.reject { |pid| process_alive?(pid) }
    end

    def orphaned_service_processes(repo)
      active_roots = repo.worktree_list.map { |wt| GitRepo.canonical(wt.path) }
      prefix = "#{GitRepo.canonical(repo.main_root)}-"
      entries = discover_service_file_entries

      orphans = {}
      entries.each do |entry|
        next unless ORPHAN_COMMANDS.any? { |name| entry[:command].downcase.include?(name) }

        matched_root = extract_deleted_worktree_path(entry[:path], prefix, active_roots)
        next unless matched_root

        orphans[entry[:pid]] ||= { pid: entry[:pid], command: entry[:command], path: matched_root }
      end
      orphans.values
    end

    def self.process_cwd(pid, toolchain: nil)
      return linux_proc_cwd(pid) if linux?

      tc = toolchain || Toolchain.new(repo_root: nil)
      return nil unless tc.lsof_path

      out, _err, status = Open3.capture3(tc.lsof_path, "-a", "-p", pid.to_s, "-d", "cwd", "-Fn", chdir: "/")
      return nil unless status.success?

      line = out.each_line.find { |l| l.start_with?("n") }
      line ? line[1..].strip : nil
    rescue Errno::ENOENT
      nil
    end

    def self.linux?
      RbConfig::CONFIG["host_os"].to_s.include?("linux")
    end

    def self.linux_proc_cwd(pid)
      File.readlink("/proc/#{pid}/cwd")
    rescue Errno::ENOENT, Errno::EACCES
      nil
    end

    def agent_command?(command)
      normalized = File.basename(command.to_s).downcase
      AGENT_PATTERNS.any? { |pattern| normalized.include?(pattern) }
    end

    private

    def discover_cwd_entries
      if self.class.linux?
        discover_linux_cwds
      else
        discover_lsof_cwds
      end
    end

    def discover_lsof_cwds
      return [] unless @toolchain.lsof_path

      out, _err, status = Open3.capture3(@toolchain.lsof_path, "+c", "0", "-d", "cwd", "-Fpcn", chdir: "/")
      return [] unless status.success? || !out.empty?

      parse_lsof_pcn(out)
    rescue Errno::ENOENT
      []
    end

    def discover_linux_cwds
      entries = []
      Dir.glob("/proc/[0-9]*").each do |dir|
        pid = File.basename(dir).to_i
        cwd = self.class.linux_proc_cwd(pid)
        next unless cwd

        comm = File.read(File.join(dir, "comm")).strip
        entries << { pid: pid, command: comm, cwd: cwd }
      rescue Errno::ENOENT, Errno::EACCES
        next
      end
      entries
    end

    def discover_service_file_entries
      if self.class.linux?
        discover_linux_service_files
      else
        discover_lsof_service_files
      end
    end

    def discover_lsof_service_files
      return [] unless @toolchain.lsof_path

      args = ["+c", "0", "-nP", "-c", "postgres", "-c", "postmaster", "-c", "redis-server", "-Fpcn"]
      out, _err, _status = Open3.capture3(@toolchain.lsof_path, *args, chdir: "/")
      parse_lsof_pcn(out, path_key: :path)
    rescue Errno::ENOENT
      []
    end

    def discover_linux_service_files
      entries = []
      Dir.glob("/proc/[0-9]*").each do |dir|
        pid = File.basename(dir).to_i
        comm = File.read(File.join(dir, "comm")).strip
        next unless ORPHAN_COMMANDS.any? { |name| comm.downcase.include?(name) }

        cwd = self.class.linux_proc_cwd(pid)
        entries << { pid: pid, command: comm, path: cwd } if cwd
        Dir.glob(File.join(dir, "fd", "*")).each do |fd|
          target = File.readlink(fd)
          entries << { pid: pid, command: comm, path: target }
        rescue Errno::ENOENT, Errno::EACCES
          next
        end
      rescue Errno::ENOENT, Errno::EACCES
        next
      end
      entries
    end

    def parse_lsof_pcn(output, path_key: :cwd)
      entries = []
      pid = nil
      command = nil

      output.each_line do |raw|
        line = raw.chomp
        next if line.empty?

        case line[0]
        when "p"
          pid = line[1..].to_i
          command = nil
        when "c"
          command = line[1..]
        when "n"
          entries << { pid: pid, command: command.to_s, path_key => line[1..] } if pid
        end
      end
      entries
    end

    def extract_deleted_worktree_path(path, prefix, active_roots)
      return nil unless path&.start_with?(prefix)

      remainder = path.delete_prefix(prefix)
      segment, rest = remainder.split("/", 2)
      return nil if segment.nil? || segment.empty? || rest.nil?
      return nil unless rest.match?(%r{\A\.worktree/(?:pg|redis)(?:/|\z)|\.worktree/(?:postgres|redis)\.log\z})

      candidate = "#{prefix}#{segment}"
      return nil if active_roots.include?(candidate)
      # Both linked worktrees (.git file) and standalone sibling repos (.git dir) are alive.
      return nil if File.directory?(candidate) && File.exist?(File.join(candidate, ".git"))

      candidate
    end

    def protected_pids(entries)
      pids = Set.new([Process.pid])
      parent_map = read_parent_pid_map

      cursor = Process.pid
      while cursor && cursor > 1
        pids.add(cursor)
        parent = parent_map[cursor]
        break if parent.nil? || pids.include?(parent)

        cursor = parent
      end

      # Exclude direct siblings sharing our process group (pipeline peers such as `yardwork down | tail`)
      my_pgrp = safe_getpgrp
      if my_pgrp
        entries.each do |entry|
          pids.add(entry[:pid]) if process_group_of(entry[:pid]) == my_pgrp
        end
      end

      pids
    end

    def read_parent_pid_map
      if self.class.linux?
        linux_parent_pid_map
      else
        bsd_parent_pid_map
      end
    end

    def bsd_parent_pid_map
      out, _err, status = Open3.capture3("ps", "-axo", "pid=,ppid=", chdir: "/")
      return {} unless status.success?

      out.each_line.with_object({}) do |line, map|
        parts = line.split
        map[parts[0].to_i] = parts[1].to_i if parts.length == 2
      end
    rescue Errno::ENOENT
      {}
    end

    def linux_parent_pid_map
      Dir.glob("/proc/[0-9]*/status").each_with_object({}) do |status_file, map|
        pid = status_file.split("/")[2].to_i
        ppid_line = File.foreach(status_file).find { |l| l.start_with?("PPid:") }
        map[pid] = ppid_line.split[1].to_i if ppid_line
      rescue Errno::ENOENT, Errno::EACCES
        next
      end
    end

    def safe_getpgrp
      Process.getpgrp
    rescue StandardError
      nil
    end

    def process_group_of(pid)
      Process.getpgid(pid)
    rescue Errno::ESRCH, Errno::EPERM
      nil
    end

    def signal_pids(pids, sig)
      pids.each do |pid|
        Process.kill(sig, pid)
      rescue Errno::ESRCH, Errno::EPERM
        nil
      end
    end

    def wait_for_exit(pids, timeout:)
      deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + timeout
      loop do
        break if pids.none? { |pid| process_alive?(pid) }
        break if Process.clock_gettime(Process::CLOCK_MONOTONIC) >= deadline

        sleep(0.1)
      end
    end

    def process_alive?(pid)
      Process.kill(0, pid)
      true
    rescue Errno::ESRCH
      false
    rescue Errno::EPERM
      true
    end
  end
end
