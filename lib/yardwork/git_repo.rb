# frozen_string_literal: true

require "open3"
require "pathname"

module Yardwork
  class GitRepo
    Worktree = Struct.new(:path, :head, :branch, :bare, :detached, :prunable, keyword_init: true)

    attr_reader :root, :common_dir, :git_dir, :main_root

    def initialize(start_dir = Dir.pwd)
      start = canonical(start_dir)
      @root = canonical(run_git!(start, "rev-parse", "--show-toplevel"))
      raw_git_dir = run_git!(@root, "rev-parse", "--git-dir")
      raw_common_dir = run_git!(@root, "rev-parse", "--git-common-dir")
      @git_dir = canonical(File.expand_path(raw_git_dir, @root))
      @common_dir = canonical(File.expand_path(raw_common_dir, @root))
      @main_root = resolve_main_root
    end

    def main?
      @root == @main_root
    end

    def linked?
      !main?
    end

    def current_branch
      out = run_git(@root, "symbolic-ref", "--quiet", "--short", "HEAD")
      out && !out.empty? ? out : nil
    end

    def head_sha
      run_git(@root, "rev-parse", "--short", "HEAD")
    end

    def dirty?
      out = run_git(@root, "status", "--porcelain")
      !out.nil? && !out.empty?
    end

    def worktree_list
      out = run_git!(@root, "worktree", "list", "--porcelain")
      parse_worktree_list(out)
    end

    def branch_exists?(name)
      _out, _err, status = Open3.capture3("git", "-C", @root, "show-ref", "--verify", "--quiet", "refs/heads/#{name}")
      status.success?
    end

    def add_worktree(path:, branch:, base: nil)
      parent = File.dirname(File.expand_path(path))
      dest = File.join(canonical(parent), File.basename(path))

      if branch_exists?(branch)
        run_git!(@root, "worktree", "add", dest, branch)
      elsif base
        run_git!(@root, "worktree", "add", "--no-track", "-b", branch, dest, base)
      else
        run_git!(@root, "worktree", "add", "--no-track", "-b", branch, dest)
      end

      canonical(dest)
    end

    def remove_worktree(path, force: false)
      args = %w[worktree remove]
      args << "--force" if force
      args << path
      run_git!(@main_root, *args)
    end

    def prune_worktrees
      run_git(@main_root, "worktree", "prune")
    end

    def changed_files(base_ref:, target_ref: "HEAD")
      out = run_git(@root, "diff", "--name-only", "#{base_ref}...#{target_ref}")
      return [] if out.nil? || out.empty?

      out.lines.map(&:strip).reject(&:empty?)
    end

    def merge_base(ref_a, ref_b)
      run_git(@root, "merge-base", ref_a, ref_b)
    end

    def rev_parse(ref)
      run_git(@root, "rev-parse", ref)
    end

    def sibling_path_for(branch)
      slug = branch.to_s.downcase.gsub(/[^a-z0-9._-]+/, "-").gsub(/\A-+|-+\z/, "")
      slug = "worktree" if slug.empty?
      File.join(File.dirname(@main_root), "#{File.basename(@main_root)}-#{slug}")
    end

    def worktree_state_dir
      File.join(@root, ".worktree")
    end

    def env_file_path
      File.join(worktree_state_dir, "env")
    end

    def self.canonical(path)
      expanded = File.expand_path(path)
      File.realpath(expanded)
    rescue Errno::ENOENT, Errno::EACCES, Errno::ELOOP
      expanded
    end

    def canonical(path)
      self.class.canonical(path)
    end

    private

    def resolve_main_root
      listed = worktree_list
      non_bare = listed.find { |wt| !wt.bare }
      return canonical(non_bare.path) if non_bare

      File.basename(@common_dir) == ".git" ? canonical(File.dirname(@common_dir)) : @root
    end

    def parse_worktree_list(output)
      entries = []
      current = {}

      output.each_line do |raw|
        line = raw.strip
        if line.empty?
          entries << build_worktree_entry(current) unless current.empty?
          current = {}
        else
          apply_worktree_line(current, line)
        end
      end
      entries << build_worktree_entry(current) unless current.empty?
      entries
    end

    def apply_worktree_line(current, line)
      key, value = line.split(" ", 2)
      case key
      when "worktree" then current[:path] = canonical(value)
      when "HEAD" then current[:head] = value
      when "branch" then current[:branch] = value&.sub(%r{\Arefs/heads/}, "")
      when "bare" then current[:bare] = true
      when "detached" then current[:detached] = true
      when "prunable" then current[:prunable] = true
      end
    end

    def build_worktree_entry(data)
      Worktree.new(
        path: data[:path],
        head: data[:head],
        branch: data[:branch],
        bare: data.fetch(:bare, false),
        detached: data.fetch(:detached, false),
        prunable: data.fetch(:prunable, false)
      )
    end

    def run_git(dir, *)
      out, _err, status = Open3.capture3("git", "-C", dir, *)
      status.success? ? out.strip : nil
    rescue Errno::ENOENT
      raise PrerequisiteError, "git executable not found in PATH."
    end

    def run_git!(dir, *args)
      out, err, status = Open3.capture3("git", "-C", dir, *args)
      return out.strip if status.success?

      message = err.strip.empty? ? out.strip : err.strip
      raise Error, "git #{args.join(" ")} failed: #{message}"
    rescue Errno::ENOENT
      raise PrerequisiteError, "git executable not found in PATH."
    end
  end
end
