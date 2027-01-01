# frozen_string_literal: true

require "fileutils"
require "json"
require "pathname"
require "securerandom"
require_relative "errors"

module Yardwork
  class SkillInstaller
    SUPPORTED_AGENTS = %w[claude codex antigravity cursor all].freeze
    ALL_TARGETS = %w[claude codex antigravity cursor].freeze
    BUNDLED_DIR = File.expand_path("../../skills/yardwork", __dir__).freeze
    HOOK_MARKER = "yardwork_safety_hook.py"

    SKILL_ENTRIES = [
      "SKILL.md",
      "scripts/ensure-worktree-ready.sh",
      "hooks/yardwork_safety_hook.py"
    ].freeze

    def self.install(target_root, agent: "all", with_hooks: false, force: false)
      new(target_root, agent: agent, with_hooks: with_hooks, force: force).install
    end

    def initialize(target_root, agent: "all", with_hooks: false, force: false)
      @target_root = canonicalize_root(target_root)
      @agent = validate_agent(agent)
      @with_hooks = with_hooks
      @force = force
      @report = {
        target_root: @target_root,
        agents: expanded_agents,
        installed: [],
        skipped: [],
        hooks_updated: []
      }
    end

    def install
      @report[:agents].each do |target_agent|
        install_agent(target_agent)
      end
      dedupe_report!
      @report
    end

    private

    def canonicalize_root(target_root)
      path = target_root.to_s
      raise Yardwork::UsageError, "Target root directory cannot be blank." if path.empty?
      raise Yardwork::UsageError, "Target root directory does not exist: #{path}" unless File.directory?(path)

      File.realpath(path)
    end

    def validate_agent(agent)
      normalized = agent.to_s.strip.downcase
      unless SUPPORTED_AGENTS.include?(normalized)
        raise Yardwork::UsageError,
              "Unknown agent #{agent.inspect}. Supported agents: #{SUPPORTED_AGENTS.join(", ")}."
      end

      normalized
    end

    def expanded_agents
      @agent == "all" ? ALL_TARGETS.dup : [@agent]
    end

    def install_agent(target_agent)
      case target_agent
      when "claude"
        install_claude
      when "antigravity"
        install_antigravity
      when "codex"
        install_codex
      when "cursor"
        install_cursor
      end
    end

    def install_claude
      copy_skill_bundle(File.join(@target_root, ".claude", "skills", "yardwork"))
      return unless @with_hooks

      merge_hook_settings(
        template_path("claude-settings.json"),
        File.join(@target_root, ".claude", "settings.json")
      )
    end

    def install_antigravity
      copy_skill_bundle(File.join(@target_root, ".agents", "skills", "yardwork"))
      return unless @with_hooks

      merge_hook_settings(
        template_path("antigravity-hooks.json"),
        File.join(@target_root, ".agents", "hooks.json")
      )
    end

    def install_codex
      copy_skill_bundle(File.join(@target_root, ".agents", "skills", "yardwork"))
      copy_file(
        template_path("codex-instructions.md"),
        File.join(@target_root, ".agents", "YARDWORK.md")
      )
    end

    def install_cursor
      copy_file(
        template_path("cursor-rules.mdc"),
        File.join(@target_root, ".cursor", "rules", "yardwork.mdc")
      )
    end

    def copy_skill_bundle(dest_dir)
      SKILL_ENTRIES.each do |entry|
        copy_file(
          File.join(BUNDLED_DIR, entry),
          File.join(dest_dir, entry)
        )
      end
    end

    def template_path(filename)
      File.join(BUNDLED_DIR, "templates", filename)
    end

    def copy_file(src, dest)
      raise Yardwork::PrerequisiteError, "Bundled skill asset missing: #{src}" unless File.file?(src)

      rel = relative_path(dest)
      src_mode = File.stat(src).mode & 0o777
      src_bytes = File.binread(src)

      if File.file?(dest)
        dest_bytes = File.binread(dest)
        if dest_bytes == src_bytes
          File.chmod(src_mode, dest) if (File.stat(dest).mode & 0o777) != src_mode
          @report[:skipped] << rel
          return
        end

        unless @force
          @report[:skipped] << rel
          return
        end
      end

      FileUtils.mkdir_p(File.dirname(dest))
      atomic_write(dest, src_bytes, mode: src_mode)
      @report[:installed] << rel
    end

    def merge_hook_settings(template_file, dest_file)
      template_data = JSON.parse(File.read(template_file))
      existing_data = read_json_object(dest_file)
      rel = relative_path(dest_file)

      changed = merge_hooks_hash!(existing_data, template_data.fetch("hooks", {}))
      unless changed
        @report[:skipped] << rel
        return
      end

      FileUtils.mkdir_p(File.dirname(dest_file))
      atomic_write(dest_file, "#{JSON.pretty_generate(existing_data)}\n")
      @report[:hooks_updated] << rel
    end

    def atomic_write(dest, bytes, mode: nil)
      tmp_path = "#{dest}.tmp.#{Process.pid}.#{SecureRandom.hex(4)}"
      File.binwrite(tmp_path, bytes)
      File.chmod(mode, tmp_path) if mode
      File.rename(tmp_path, dest)
    ensure
      FileUtils.rm_f(tmp_path) if tmp_path && File.exist?(tmp_path)
    end

    def read_json_object(path)
      return {} unless File.file?(path)

      content = File.read(path)
      return {} if content.strip.empty?

      parsed = JSON.parse(content)
      unless parsed.is_a?(Hash)
        raise Yardwork::ConfigError, "Expected JSON object in #{relative_path(path)}, got #{parsed.class}."
      end

      parsed
    rescue JSON::ParserError => e
      raise Yardwork::ConfigError, "Invalid JSON in #{relative_path(path)}: #{e.message}"
    end

    def merge_hooks_hash!(target_data, incoming_hooks)
      target_hooks = target_data["hooks"]
      if target_hooks.nil?
        target_hooks = {}
      elsif !target_hooks.is_a?(Hash)
        raise Yardwork::ConfigError, "Expected 'hooks' to be a JSON object."
      end

      changed = false
      incoming_hooks.each do |event_name, entries|
        raw_list = target_hooks[event_name]
        if !raw_list.nil? && !raw_list.is_a?(Array)
          raise Yardwork::ConfigError, "Expected 'hooks.#{event_name}' to be a JSON array, got #{raw_list.class}."
        end

        event_list = raw_list ? raw_list.dup : []
        entries.each do |entry|
          next if hook_entry_present?(event_list, entry)

          event_list << entry
          changed = true
        end
        target_hooks[event_name] = event_list
      end

      target_data["hooks"] = target_hooks if changed
      changed
    end

    def hook_entry_present?(event_list, candidate)
      candidate_matcher = candidate["matcher"]
      event_list.any? do |existing|
        next false unless existing.is_a?(Hash)
        next false unless existing["matcher"] == candidate_matcher

        hooks = Array(existing["hooks"])
        hooks.any? { |hook| hook.is_a?(Hash) && hook["command"].to_s.include?(HOOK_MARKER) }
      end
    end

    def relative_path(path)
      Pathname.new(path).relative_path_from(Pathname.new(@target_root)).to_s
    end

    def dedupe_report!
      @report[:installed].uniq!
      @report[:skipped].uniq!
      @report[:hooks_updated].uniq!
    end
  end
end
