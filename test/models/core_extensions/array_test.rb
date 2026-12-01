# frozen_string_literal: true

require 'test_helper'

class ArrayTest < ActiveSupport::TestCase
  test 'attribute_key_from_path builds a bracketed key from plain names' do
    assert_equal('description', ['description'].attribute_key_from_path)
    assert_equal('address[description]', ['address', 'description'].attribute_key_from_path)
    assert_equal(['address', 'description'], 'address[description]'.attribute_path_from_key)
    assert_equal('', [].attribute_key_from_path)
  end
end
