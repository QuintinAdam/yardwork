# frozen_string_literal: true

require_relative "../test_helper"

# rubocop:disable-next Minitest/MultipleAssertions
class DoctorTest < Minitest::Test
  def test_rails_wiring_checks_warn_when_missing
    with_temp_git_repo do |dir|
      FileUtils.mkdir_p(File.join(dir, "config"))
      File.write(File.join(dir, "config", "application.rb"), "module DemoApp\nend\n")
      File.write(File.join(dir, "config", "boot.rb"), "require \"bundler/setup\"\n")
      File.write(File.join(dir, "config", "database.yml"), "development:\n  adapter: postgresql\n")

      repo = Yardwork::GitRepo.new(dir)
      config = Yardwork::Config.load(dir)
      report = Yardwork::Doctor.new(repo: repo, config: config).run

      boot_check = report[:checks].find { |c| c[:name] == "rails_boot" }
      db_check = report[:checks].find { |c| c[:name] == "database_yml" }

      assert_equal "warn", boot_check[:status]
      assert_includes boot_check[:detail], "yardwork:install"
      assert_equal "warn", db_check[:status]
      assert_includes db_check[:detail], "DEV_DATABASE_URL"
      assert_includes db_check[:detail], "TEST_DATABASE_URL"
    end
  end

  def test_rails_wiring_checks_pass_when_configured
    with_temp_git_repo do |dir|
      FileUtils.mkdir_p(File.join(dir, "config"))
      File.write(File.join(dir, "config", "application.rb"), "module DemoApp\nend\n")
      File.write(File.join(dir, "config", "boot.rb"), "require \"yardwork/rails/boot\"\n")
      db_yml = <<~YAML
        development:
          url: <%= ENV["DEV_DATABASE_URL"] %>
        test:
          url: <%= ENV["TEST_DATABASE_URL"] %>
      YAML
      File.write(File.join(dir, "config", "database.yml"), db_yml)

      repo = Yardwork::GitRepo.new(dir)
      config = Yardwork::Config.load(dir)
      report = Yardwork::Doctor.new(repo: repo, config: config).run

      boot_check = report[:checks].find { |c| c[:name] == "rails_boot" }
      db_check = report[:checks].find { |c| c[:name] == "database_yml" }

      assert_equal "ok", boot_check[:status]
      assert_equal "ok", db_check[:status]
    end
  end

  def test_rails_wiring_checks_ignore_commented_lines
    with_temp_git_repo do |dir|
      FileUtils.mkdir_p(File.join(dir, "config"))
      File.write(File.join(dir, "config", "application.rb"), "module DemoApp\nend\n")
      File.write(File.join(dir, "config", "boot.rb"), "# require \"yardwork/rails/boot\"\n")
      File.write(File.join(dir, "config", "database.yml"), "# DEV_DATABASE_URL\n# TEST_DATABASE_URL\n")

      repo = Yardwork::GitRepo.new(dir)
      config = Yardwork::Config.load(dir)
      report = Yardwork::Doctor.new(repo: repo, config: config).run

      assert_equal "warn", report[:checks].find { |c| c[:name] == "rails_boot" }[:status]
      assert_equal "warn", report[:checks].find { |c| c[:name] == "database_yml" }[:status]
    end
  end
end
