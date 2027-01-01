# frozen_string_literal: true

require_relative "lib/yardwork/version"

Gem::Specification.new do |spec|
  spec.name = "yardwork"
  spec.version = Yardwork::VERSION
  spec.authors = ["Quintin Adam"]
  spec.summary = "Parallel Git worktree isolated PostgreSQL & Redis manager for Rails and AI agents."
  spec.description = <<~DESC
    Yardwork gives every Git worktree a deterministic port slot, a Copy-on-Write cloned PostgreSQL
    cluster (APFS clonefile / Linux reflink), an optional isolated Redis instance, automatic Rails
    boot wiring, safety guards against accidental shared-database drops, and an installable AI
    agent skill pack for Claude Code, Antigravity, Codex, and Cursor.
  DESC
  spec.homepage = "https://github.com/QuintinAdam/yardwork"
  spec.license = "MIT"
  spec.required_ruby_version = ">= 3.2"

  spec.metadata = {
    "homepage_uri" => "https://quintinadam.github.io/yardwork/",
    "source_code_uri" => spec.homepage,
    "documentation_uri" => "#{spec.homepage}/wiki",
    "changelog_uri" => "#{spec.homepage}/blob/main/CHANGELOG.md",
    "bug_tracker_uri" => "#{spec.homepage}/issues",
    "rubygems_mfa_required" => "true"
  }

  spec.files = Dir.glob(
    [
      "lib/**/*",
      "exe/*",
      "skills/**/*",
      "README.md",
      "LICENSE",
      "CHANGELOG.md"
    ]
  ).select { |path| File.file?(path) }

  spec.bindir = "exe"
  spec.executables = ["yardwork"]
  spec.require_paths = ["lib"]
end
