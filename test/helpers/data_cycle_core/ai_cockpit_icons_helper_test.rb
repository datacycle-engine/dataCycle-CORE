# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  class AiCockpitIconsHelperTest < ActionView::TestCase
    include DataCycleCore::AiCockpitIconsHelper

    def svg(icon)
      Nokogiri::HTML5.fragment(icon).at_css('svg')
    end

    # @return [Array<String, nil>] the opacity of each <path> right below the <svg> or a group of it
    def opacities(node)
      node.element_children.select { |child| child.name == 'path' }.pluck('opacity')
    end

    test "an icon is an SVG hidden from assistive technology, in the size asked for, drawn as the demo's Phosphor icons" do
      check = svg(ai_cockpit_icon(:check, size: 14, class: 'ac-chip__check'))

      assert_equal(['14', '14', 'true', 'ac-chip__check', '0 0 256 256', 'currentColor'], ['width', 'height', 'aria-hidden', 'class', 'viewBox', 'fill'].map { |name| check[name] })
      assert check.at_css('path')['d'].start_with?('m205.66 85.66l-96 96')
    end

    test 'a duotone icon draws its tint, which duotone: false leaves out, and the plane nods apart from its runway' do
      assert_equal(['0.2', nil], opacities(svg(ai_cockpit_icon(:calendar))))
      assert_equal([nil], opacities(svg(ai_cockpit_icon(:calendar, duotone: false))))

      plane = svg(ai_cockpit_icon(:plane_takeoff, size: 22))

      assert_equal [nil], opacities(plane)
      assert_equal(['0.2', nil], opacities(plane.at_css('g.ac-plane')))
    end

    test 'the icons the demo left to Lucide keep their lines' do
      mail = svg(ai_cockpit_icon(:mail, stroke_width: 2.2))

      assert_equal(['0 0 24 24', 'none', 'currentColor', '2.2'], ['viewBox', 'fill', 'stroke', 'stroke-width'].map { |name| mail[name] })
    end
  end
end
