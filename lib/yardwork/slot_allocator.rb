# frozen_string_literal: true

require "fileutils"
require "open3"
require "securerandom"
require "socket"

module Yardwork
  class SlotAllocator
    LOCK_DIRNAME = "yardwork-ports.lock"
    DEFAULT_TIMEOUT = 30
    STALE_LOCK_SECONDS = 120

    attr_reader :repo, :config, :toolchain

    def initialize(repo:, config:, toolchain: nil, timeout: DEFAULT_TIMEOUT)
      @repo = repo
      @config = config
      @toolchain = toolchain || Toolchain.new(repo_root: repo.root, config: config)
      @timeout = timeout
    end

    def lock_path
      File.join(@repo.common_dir, LOCK_DIRNAME)
    end

    def with_lock
      acquired = false
      acquire_lock!
      acquired = true
      yield
    ensure
      release_lock! if acquired
    end

    def allocate_for_current
      return { slot: 0, ports: @config.ports_for_slot(0) } if @repo.main?

      existing = current_claimed_slot
      if existing && existing >= 1
        ports = @config.ports_for_slot(existing)
        return { slot: existing, ports: ports } unless ports_conflict?(ports, ignore_root: @repo.root,
                                                                              claimed: other_claimed_ports)
      end

      claimed = other_claimed_ports
      slot = 1
      loop do
        ports = @config.ports_for_slot(slot)
        return { slot: slot, ports: ports } unless ports_conflict?(ports, ignore_root: @repo.root, claimed: claimed)

        slot += 1
        raise ResourceError, "Could not find a free port slot below 1000." if slot >= 1000
      end
    end

    def stale_lock?
      return false unless File.directory?(lock_path)

      pid = read_lock_pid
      return true if pid && !pid_alive?(pid)

      (Time.now - File.mtime(lock_path)) > STALE_LOCK_SECONDS
    rescue Errno::ENOENT
      false
    end

    def clear_stale_lock!
      return false unless stale_lock?

      reclaimed = "#{lock_path}.stale.#{Process.pid}.#{SecureRandom.hex(4)}"
      File.rename(lock_path, reclaimed)
      FileUtils.rm_rf(reclaimed)
      true
    rescue Errno::ENOENT
      false
    end

    def port_listening?(port, ignore_root: nil)
      pids = listening_pids(port)
      if pids.nil?
        tcp_port_open?(port)
      elsif pids.empty?
        false
      elsif ignore_root
        pids.any? { |pid| !pid_in_worktree?(pid, ignore_root) }
      else
        true
      end
    end

    def claimed_ports_by_worktree
      map = {}
      @repo.worktree_list.each do |wt|
        env_path = File.join(wt.path, ".worktree", "env")
        next unless File.file?(env_path)

        env = EnvFile.new(env_path).read
        map[wt.path] = extract_ports_from_env(env)
      end
      map
    end

    private

    def acquire_lock!
      deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + @timeout
      loop do
        created = false
        begin
          Dir.mkdir(lock_path)
          created = true
          File.write(File.join(lock_path, "pid"), "#{Process.pid}\n")
          return
        rescue Errno::EEXIST
          if stale_lock?
            clear_stale_lock!
            next
          end
          if expired?(deadline)
            raise ResourceError,
                  "Timed out waiting for port allocation lock at #{lock_path}. " \
                  "Run `yardwork prune` to clear stale locks."
          end

          sleep(0.05)
        rescue StandardError
          release_lock! if created
          raise
        end
      end
    end

    def release_lock!
      owner = read_lock_pid
      return if owner && owner != Process.pid

      FileUtils.rm_rf(lock_path)
    end

    def read_lock_pid
      pid_file = File.join(lock_path, "pid")
      return nil unless File.file?(pid_file)

      raw = File.read(pid_file).strip
      return nil unless raw.match?(/\A\d+\z/)

      value = raw.to_i
      value.positive? ? value : nil
    rescue Errno::ENOENT
      nil
    end

    def pid_alive?(pid)
      return false unless pid&.positive?

      Process.kill(0, pid)
      true
    rescue Errno::ESRCH
      false
    rescue Errno::EPERM
      true
    end

    def expired?(deadline)
      Process.clock_gettime(Process::CLOCK_MONOTONIC) >= deadline
    end

    def current_claimed_slot
      env_path = @repo.env_file_path
      return nil unless File.file?(env_path)

      raw = EnvFile.new(env_path).read["WORKTREE_SLOT"]
      return nil unless raw&.match?(/\A\d+\z/)

      raw.to_i
    end

    def other_claimed_ports
      ports = Set.new
      claimed_ports_by_worktree.each do |path, wt_ports|
        next if GitRepo.canonical(path) == @repo.root

        wt_ports.each { |p| ports.add(p) }
      end
      ports
    end

    def extract_ports_from_env(env)
      ports = []
      env.each do |key, val|
        next unless key == "PORT" || key.end_with?("_PORT")
        next unless val.match?(/\A\d+\z/)

        ports << val.to_i
      end
      ports.uniq
    end

    def ports_conflict?(ports, ignore_root:, claimed:)
      all_ports_for(ports).any? do |port|
        claimed.include?(port) || port_listening_for_other?(port, ports, ignore_root: ignore_root)
      end
    end

    def port_listening_for_other?(port, ports, ignore_root:)
      pids = listening_pids(port)
      if pids.nil? || pids == [-1]
        return false if ignore_root && worktree_owns_listening_port?(ignore_root, port, ports)

        tcp_port_open?(port)
      elsif pids.empty?
        false
      elsif ignore_root
        pids.any? { |pid| !pid_in_worktree?(pid, ignore_root) }
      else
        true
      end
    end

    def worktree_owns_listening_port?(worktree_root, port, ports)
      if port == ports[:postgres]
        data_dir = File.join(worktree_root, ".worktree", "pg")
        pg = Adapters::Postgres.new(data_dir: data_dir, port: port, config: @config, toolchain: @toolchain)
        return pg.running? && pg.postmaster_port == port
      end
      if ports[:redis] && port == ports[:redis]
        env_path = File.join(worktree_root, ".worktree", "env")
        return false unless File.file?(env_path) && EnvFile.new(env_path).read["WORKTREE_REDIS_PORT"] == port.to_s

        state_dir = File.join(worktree_root, ".worktree", "redis")
        redis = Adapters::Redis.new(state_dir: state_dir, port: port, toolchain: @toolchain)
        return redis.running? && redis.send(:redis_process?, redis.pid)
      end
      false
    end

    def all_ports_for(ports)
      list = [ports[:rails], ports[:postgres]]
      list << ports[:redis] if ports[:redis]
      list.concat((ports[:custom] || {}).values)
      list.compact.uniq
    end

    def listening_pids(port)
      if @toolchain.lsof_path
        listening_pids_via_lsof(port)
      elsif @toolchain.ss_path
        listening_pids_via_ss(port)
      end
    end

    def listening_pids_via_lsof(port)
      out, _err, status = Open3.capture3(@toolchain.lsof_path, "-nP", "-t", "-iTCP:#{port}", "-sTCP:LISTEN")
      return [] unless status.success?

      out.lines.map(&:strip).grep(/\A\d+\z/).map(&:to_i).uniq
    rescue Errno::ENOENT
      nil
    end

    def listening_pids_via_ss(port)
      out, _err, status = Open3.capture3(@toolchain.ss_path, "-tlnpH", "sport = :#{port}")
      return [] unless status.success?
      return [] if out.strip.empty?

      pids = out.scan(/pid=(\d+)/).flatten.map(&:to_i).uniq
      pids.empty? ? [-1] : pids
    rescue Errno::ENOENT
      nil
    end

    def pid_in_worktree?(pid, worktree_root)
      return false if pid <= 0

      cwd = ProcessManager.process_cwd(pid, toolchain: @toolchain)
      return false unless cwd

      canonical_cwd = GitRepo.canonical(cwd)
      canonical_root = GitRepo.canonical(worktree_root)
      canonical_cwd == canonical_root || canonical_cwd.start_with?("#{canonical_root}/")
    end

    def tcp_port_open?(port)
      socket = Socket.tcp("127.0.0.1", port, connect_timeout: 0.1)
      socket.close
      true
    rescue Errno::ECONNREFUSED, Errno::ETIMEDOUT, Errno::EHOSTUNREACH, SocketError
      false
    end
  end
end
