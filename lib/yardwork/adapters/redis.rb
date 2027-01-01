# frozen_string_literal: true

require "fileutils"
require "open3"
require "socket"

module Yardwork
  module Adapters
    class Redis < Base
      attr_reader :state_dir, :port, :toolchain

      def initialize(state_dir:, port:, toolchain:)
        super()
        @state_dir = state_dir
        @port = port.to_i
        @toolchain = toolchain
      end

      def name
        :redis
      end

      def pid_file
        File.join(@state_dir, "redis.pid")
      end

      def log_file
        File.join(@state_dir, "redis.log")
      end

      def start! # rubocop:disable Naming/PredicateMethod
        redis_bin = @toolchain.redis_server!
        return true if running? && ready?

        FileUtils.mkdir_p(@state_dir)
        args = [
          redis_bin,
          "--bind", "127.0.0.1",
          "--port", @port.to_s,
          "--save", "",
          "--appendonly", "no",
          "--daemonize", "yes",
          "--pidfile", pid_file,
          "--logfile", log_file,
          "--dir", @state_dir
        ]
        _out, err, status = Open3.capture3(*args)
        raise Error, "Failed to start redis-server on port #{@port}: #{err.strip}" unless status.success?

        wait_until_ready!
        true
      end

      def stop!
        p = pid
        return false unless p && process_alive?(p) && redis_process?(p)

        Process.kill("TERM", p)
        wait_for_exit(p, timeout: 5)
        if process_alive?(p)
          Process.kill("KILL", p)
          wait_for_exit(p, timeout: 2)
        end
        FileUtils.rm_f(pid_file)
        true
      rescue Errno::ESRCH
        FileUtils.rm_f(pid_file)
        false
      end

      def running?
        p = pid
        return false unless p&.positive?

        process_alive?(p)
      end

      def ready?
        return false unless running?

        socket = Socket.tcp("127.0.0.1", @port, connect_timeout: 0.2)
        socket.write("PING\r\n")
        response = socket.readpartial(64)
        response.include?("+PONG")
      rescue StandardError
        false
      ensure
        socket&.close
      end

      def pid
        return nil unless File.file?(pid_file)

        raw = File.read(pid_file).strip
        return nil unless raw.match?(/\A\d+\z/)

        value = raw.to_i
        value.positive? ? value : nil
      rescue Errno::ENOENT
        nil
      end

      def url
        "redis://127.0.0.1:#{@port}/0"
      end

      def status
        {
          adapter: "redis",
          state: running? && ready? ? "running" : "stopped",
          port: @port,
          pid: running? ? pid : nil,
          url: url
        }
      end

      def env
        {
          "WORKTREE_REDIS_PORT" => @port.to_s,
          "REDIS_URL" => url
        }
      end

      private

      def wait_until_ready!(timeout: 15)
        deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + timeout
        until ready?
          if Process.clock_gettime(Process::CLOCK_MONOTONIC) >= deadline
            tail = tail_log
            suffix = tail.empty? ? "" : "\n#{tail}"
            raise Error, "Redis on port #{@port} failed to become ready.#{suffix}"
          end

          sleep(0.05)
        end
      end

      def tail_log(max_lines: 20)
        return "" unless File.file?(log_file)

        File.readlines(log_file).last(max_lines).join.strip
      rescue Errno::ENOENT, Errno::EACCES
        ""
      end

      def redis_process?(target_pid)
        comm = process_comm(target_pid)
        return true if comm.nil? || comm.empty?

        comm.downcase.include?("redis")
      end

      def process_comm(target_pid)
        if ProcessManager.linux?
          path = "/proc/#{target_pid}/comm"
          return File.read(path).strip if File.file?(path)
        end
        out, _err, status = Open3.capture3("ps", "-p", target_pid.to_s, "-o", "comm=")
        status.success? ? out.strip : nil
      rescue Errno::ENOENT, Errno::EACCES
        nil
      end

      def wait_for_exit(target_pid, timeout:)
        deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + timeout
        while process_alive?(target_pid)
          break if Process.clock_gettime(Process::CLOCK_MONOTONIC) >= deadline

          sleep(0.05)
        end
      end

      def process_alive?(target_pid)
        Process.kill(0, target_pid)
        true
      rescue Errno::ESRCH
        false
      rescue Errno::EPERM
        true
      end
    end
  end
end
