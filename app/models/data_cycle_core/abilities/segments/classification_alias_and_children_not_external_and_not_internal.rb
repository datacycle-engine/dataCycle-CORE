# frozen_string_literal: true

module DataCycleCore
  module Abilities
    module Segments
      # The subject is DataCycleCore::Concept; the class name outlived the model because it is the
      # value host projects write in their own role definitions - data-cycle-oewein, -thermostar,
      # -vtg and oew-content-db each carry
      # `permit_user(role, :destroy, :ClassificationAliasAndChildrenNotExternalAndNotInternal)` in
      # app/extensions/permissions/roles/admin.rb. PermissionsList#segment resolves that symbol
      # through Segments.const_get, so a rename raises NameError while the permission list is
      # built, and no upgrade step reaches those lines: dc:upgrade rewrites config/**/*.yml and
      # leaves hand-written ruby alone.
      class ClassificationAliasAndChildrenNotExternalAndNotInternal < Base
        attr_reader :subject

        def initialize
          @subject = DataCycleCore::Concept
        end

        # true when neither the concept nor anything its destroy takes along - its whole subtree
        # since Redmine #52535 (Concept#linked_subtree), not only its children - is imported or
        # internal: an import would bring an imported concept back under a new id, and code finds an
        # internal one by its name.
        #
        # @param concept [DataCycleCore::Concept]
        # @return [Boolean]
        def include?(concept, *_args)
          concept.external_system_id.nil? && !concept.internal && concept.linked_subtree.where('concepts.internal OR concepts.external_system_id IS NOT NULL').none?
        end

        def to_proc
          ->(*args) { include?(*args) }
        end
      end
    end
  end
end
