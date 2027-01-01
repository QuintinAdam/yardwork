# frozen_string_literal: true

require_relative "boot"

require "rails/all"

Bundler.require(*Rails.groups)

module RailsStructureSidekiq
  class Application < Rails::Application
    config.load_defaults 8.0
    config.active_record.schema_format = :sql
  end
end
