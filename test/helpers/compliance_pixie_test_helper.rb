# frozen_string_literal: true

module DataCycleCore
  # Shared stand-ins of the compliancePixie route tests: the template opt-in, the ability and the
  # check service. What is under test is how a request resolves and which guards refuse it, never
  # the service, so every refusal can also be pinned as "the service was not called".
  module CompliancePixieTestHelper
    # Opts in the +opted_in+ [template name, key] pairs (default: the test class's OPTED_IN) the way
    # a template would and grants the :compliance_pixie ability for every key path from the root
    # except the +denied+ ones (e.g. 'additional_information[description]'), for the duration of
    # the block. Every service construction is recorded in @service_calls; +result+ is what the
    # stubbed service answers, or the real service runs when +result+ is nil.
    def with_compliance(opted_in: self.class::OPTED_IN, denied: [], result: { state: 'clean' }, &)
      feature = DataCycleCore::Feature::CompliancePixie
      @service_calls = []
      allowed = ->(owner, key) { opted_in.include?([owner&.template_name, key]) }
      service = Struct.new(:result) { def call = result }.new(result)
      calls = @service_calls

      feature.stub(:allowed_attribute_key?, allowed) do
        feature.stub(:allowed_attribute_keys, ->(owner = nil) { opted_in.filter_map { |template, key| key if template == owner&.template_name } }) do
          feature.stub(:user_can_check?, lambda { |owner, key, _user, root: owner, attribute_key: key|
            root.present? && allowed.call(owner, key) && denied.none? { |path| path.attribute_path_from_key == attribute_key.attribute_path_from_key }
          }) do
            original = feature::CheckService.method(:new)
            feature::CheckService.stub(:new, lambda { |**kwargs|
              calls << kwargs
              result.nil? ? original.call(**kwargs) : service
            }, &)
          end
        end
      end
    end

    # Hides an attribute of +content+ (default @content) the way a role's path rule does: asked
    # about the root with the key path from it, as the detail page asks
    # (additional_information[0][description]).
    def with_hidden_path(path, content: @content, &)
      original = DataCycleCore::DataAttributeOptions.method(:new)
      options = lambda do |**args|
        opts = original.call(**args)
        opts.define_singleton_method(:attribute_allowed?) { false } if args[:content]&.id == content.id && args[:key].to_s.attribute_path_from_key == path
        opts
      end

      DataCycleCore::DataAttributeOptions.stub(:new, options, &)
    end
  end
end
