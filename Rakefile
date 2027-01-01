# frozen_string_literal: true

require "rake/testtask"
require "rubocop/rake_task"

Rake::TestTask.new("test:unit") do |t|
  t.libs << "test" << "lib"
  t.pattern = "test/unit/**/*_test.rb"
  t.warning = false
end

Rake::TestTask.new("test:integration") do |t|
  t.libs << "test" << "lib"
  t.pattern = "test/integration/**/*_test.rb"
  t.warning = false
end

Rake::TestTask.new("test:rails") do |t|
  t.libs << "test" << "lib"
  t.pattern = "test/rails/**/*_test.rb"
  t.warning = false
end

Rake::TestTask.new(:test) do |t|
  t.libs << "test" << "lib"
  t.pattern = "test/**/*_test.rb"
  t.warning = false
end

RuboCop::RakeTask.new(:rubocop)

task default: %i[test rubocop]
