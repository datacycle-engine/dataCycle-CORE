# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  module MasterData
    module Templates
      # [#51679] The one reading of what a compute depends on, shared by the pruning TemplateTransformer
      # applies on import, TemplateValidator, Content's selection of the computes to recompute and of
      # those nothing can trigger, and Utility::Compute::Base.parameter_keys.
      class ComputeParametersTest < DataCycleCore::TestCases::ActiveSupportTestCase
        def compute(parameters = nil, condition: nil)
          { 'compute' => { 'module' => 'Common', 'method' => 'copy', 'parameters' => parameters, 'condition' => condition }.compact }
        end

        def content_condition(name)
          [{ 'type' => 'content', 'name' => name, 'method' => 'not_exists?' }]
        end

        test 'a parameter names the attribute of its first path segment' do
          assert_equal('content_location', ComputeParameters.attribute_name('content_location.location'))
          assert_equal(['content_location', 'name'], ComputeParameters.attribute_names(compute(['content_location.location', 'name', 'content_location.name'])))
          assert_empty(ComputeParameters.attribute_names(compute))
          assert_empty(ComputeParameters.attribute_names(nil))
        end

        # [#51643] emptying the editorial attribute has to schedule the _generated companion that may
        # now fill it, so a content condition is as much a dependency as a parameter
        test 'a compute depends on its parameters and on the attributes its content conditions read' do
          definition = compute(['name'], condition: content_condition('description') + [{ 'type' => 'I18n', 'name' => 'locale', 'method' => 'exists?' }])

          assert_equal(['name', 'description'], ComputeParameters.dependency_names(definition))
        end

        test 'a compute without a dependency the template has cannot be triggered' do
          property_names = ['name', 'description']

          assert(ComputeParameters.without_trigger?(compute, property_names))
          assert(ComputeParameters.without_trigger?(compute([]), property_names))
          assert(ComputeParameters.without_trigger?(compute(['asset']), property_names))
          assert(ComputeParameters.without_trigger?(compute(condition: content_condition('template_name')), property_names))
          assert_not(ComputeParameters.without_trigger?(compute(['name']), property_names))
          assert_not(ComputeParameters.without_trigger?(compute(condition: content_condition('description')), property_names))
          assert_not(ComputeParameters.without_trigger?({ 'type' => 'string' }, property_names))
          assert_not(ComputeParameters.without_trigger?(nil, property_names))
        end

        test 'pruning keeps the parameters whose attribute the template has, dotted paths included' do
          definition = compute(['copyright_holder', 'name', 'content_location.location'])

          removed = ComputeParameters.prune!(definition, ['name', 'content_location'])

          assert_equal(['name', 'content_location.location'], definition.dig('compute', 'parameters'))
          assert_equal(['copyright_holder'], removed)
        end

        test 'pruning leaves an empty list where no parameter names an attribute of the template' do
          definition = compute(['asset'])

          ComputeParameters.prune!(definition, ['content_url'])

          assert_equal([], definition.dig('compute', 'parameters'))
          assert(ComputeParameters.without_trigger?(definition, ['content_url']))
        end

        test 'pruning ignores a property without a compute or without a parameter list' do
          plain = { 'type' => 'string' }
          constant = compute

          assert_equal([], ComputeParameters.prune!(plain, ['name']))
          assert_equal([], ComputeParameters.prune!(constant, ['name']))

          assert_equal({ 'type' => 'string' }, plain)
          assert_not(constant['compute'].key?('parameters'))
        end

        # a one-argument empty? would have made Object#blank? - and with it present? and presence -
        # raise on the module itself
        test 'the module stays an ordinary object for blank?' do
          assert_not_predicate(ComputeParameters, :blank?)
        end
      end
    end
  end
end
