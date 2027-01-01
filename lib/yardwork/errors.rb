# frozen_string_literal: true

module Yardwork
  module Errors
    EXIT_OK = 0
    EXIT_ERROR = 1
    EXIT_PREREQUISITE = 2
    EXIT_GUARD = 3
    EXIT_RESOURCE = 4
    EXIT_USAGE = 64
  end

  class Error < StandardError
    def exit_code
      Errors::EXIT_ERROR
    end
  end

  class PrerequisiteError < Error
    def exit_code
      Errors::EXIT_PREREQUISITE
    end
  end

  class GuardError < Error
    def exit_code
      Errors::EXIT_GUARD
    end
  end

  class ResourceError < Error
    def exit_code
      Errors::EXIT_RESOURCE
    end
  end

  class UsageError < Error
    def exit_code
      Errors::EXIT_USAGE
    end
  end

  class ConfigError < Error
    def exit_code
      Errors::EXIT_USAGE
    end
  end
end
