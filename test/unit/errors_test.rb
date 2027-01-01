# frozen_string_literal: true

require_relative "../test_helper"

# rubocop:disable-next Minitest/MultipleAssertions
class ErrorsTest < Minitest::Test
  def test_exit_codes
    assert_equal 0, Yardwork::Errors::EXIT_OK
    assert_equal 1, Yardwork::Error.new("boom").exit_code
    assert_equal 2, Yardwork::PrerequisiteError.new("missing").exit_code
    assert_equal 3, Yardwork::GuardError.new("blocked").exit_code
    assert_equal 4, Yardwork::ResourceError.new("full").exit_code
    assert_equal 64, Yardwork::UsageError.new("bad").exit_code
    assert_equal 64, Yardwork::ConfigError.new("yaml").exit_code
  end
end
