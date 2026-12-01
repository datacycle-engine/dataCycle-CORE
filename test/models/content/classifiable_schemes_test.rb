# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  # Content::Extensions::ClassifiableSchemes: which concept schemes a user may classify a content on
  # and through which attribute. Core owns this because nothing in it is specific to the
  # content_classifier gem that first needed it -- both Feature::AnnotationPixie and the gem's
  # endpoints answer from here.
  class ClassifiableSchemesTest < DataCycleCore::TestCases::ActiveSupportTestCase
    before(:all) do
      @current_user = DataCycleCore::User.find_by(email: 'admin@datacycle.at')
    end

    setup do
      @content = DataCycleCore::TestPreparations.create_content(template_name: 'Bild', data_hash: { name: 'ClassifiableSchemes' })
    end

    PIXIE_VISIBILITIES = DataCycleCore::Content::Extensions::ClassifiableSchemes::PIXIE_VISIBILITIES

    # A content classified on the schemes a project marked visible for it, and nothing else.
    def visible_scheme_names(pixie = 'classification_pixie')
      DataCycleCore::ConceptScheme
        .visible(PIXIE_VISIBILITIES.fetch(pixie))
        .order(:name)
        .pluck(:name)
    end

    def allowed_scheme_ids(content, pixie)
      content.allowed_properties_for_user(@current_user, pixie:).pluck('concept_scheme_id')
    end

    test 'it answers only visible concept schemes, in name order' do
      names = @content.allowed_properties_for_user(@current_user).pluck('concept_scheme_name')

      assert_predicate names, :present?
      assert_empty names.difference(visible_scheme_names), 'expected no scheme the project did not mark visible'
      assert_equal visible_scheme_names.intersection(names), names, 'expected scheme name order'
    end

    test 'every answer names a scheme and the attribute it is classified through' do
      @content.allowed_properties_for_user(@current_user).each do |property|
        assert_predicate property['concept_scheme_id'], :present?
        assert_predicate property['concept_scheme_name'], :present?
        assert_predicate property['property_key'], :present?
      end
    end

    test 'it answers nothing without a user' do
      assert_empty @content.allowed_properties_for_user(nil)
    end

    # The universal fallback the gem's test stand-in used to miss: a scheme with no dedicated
    # attribute is still classifiable through the shared one.
    test 'a scheme without a dedicated attribute resolves to universal_classifications' do
      properties = @content.allowed_properties_for_user(@current_user)
      universal = DataCycleCore::Content::Extensions::ClassifiableSchemes::UNIVERSAL_PROPERTY_NAME

      assert_includes @content.property_names, universal
      assert_predicate properties.select { |property| property['property_key'] == universal }, :present?,
                       'expected at least one visible scheme to fall back to the shared attribute'
    end

    test 'every answered property_key is one the user may actually write' do
      @content.allowed_properties_for_user(@current_user).each do |property|
        assert DataCycleCore::Feature::Base.attribute_editable?(@content, property['property_key'], @current_user),
               "expected #{property['property_key']} to be editable"
      end
    end

    # #53645: data_type follows the template, so no pixie offers Inhaltstypen, not even through
    # universal_classifications, where a pick would give the content a second Inhaltstyp.
    test 'a scheme whose attribute follows the template is offered to no pixie' do
      scheme = DataCycleCore::ConceptScheme.find_by(name: 'Inhaltstypen')
      scheme.update_columns(visibility: scheme.visibility | PIXIE_VISIBILITIES.values)

      PIXIE_VISIBILITIES.each_key do |pixie|
        assert_includes visible_scheme_names(pixie), scheme.name
        assert_not_includes allowed_scheme_ids(@content, pixie), scheme.id, "expected #{pixie} not to offer Inhaltstypen"
      end
    end

    # A user who may write no classification attribute is offered no scheme, rather than a scheme
    # whose editor then refuses the write.
    test 'a user who may write nothing is offered nothing' do
      @content.define_singleton_method(:classifiable_attribute?) { |_property_name, _user| false }

      assert_empty @content.allowed_properties_for_user(@current_user)
    end

    test 'the resolution is memoized per user' do
      calls = 0
      counting = lambda { |*|
        calls += 1
        []
      }

      @content.stub(:resolve_allowed_properties_for_user, counting) do
        @content.allowed_properties_for_user(@current_user)
        @content.allowed_properties_for_user(@current_user)
      end

      assert_equal 1, calls
    end

    test 'the resolution is memoized per pixie' do
      visibilities = []
      recording = lambda { |_user, visibility|
        visibilities << visibility
        []
      }

      @content.stub(:resolve_allowed_properties_for_user, recording) do
        @content.allowed_properties_for_user(@current_user, pixie: 'classification_pixie')
        @content.allowed_properties_for_user(@current_user, pixie: 'annotation_pixie')
        @content.allowed_properties_for_user(@current_user, pixie: 'annotation_pixie')
      end

      assert_equal ['content_classifier', 'annotation_pixie'], visibilities
    end

    # #47879: the concept scheme form offers one checkbox per pixie under its "Inhaltswerkzeuge" tab,
    # so a scheme ticked for one of them is offered by that one alone.
    test 'each pixie is offered only the schemes marked visible for it' do
      scheme = DataCycleCore::ConceptScheme.find(allowed_scheme_ids(@content, 'classification_pixie').first)
      scheme.update_columns(visibility: (scheme.visibility - ['content_classifier']) | ['annotation_pixie'])
      content = DataCycleCore::Thing.find(@content.id)

      assert_includes allowed_scheme_ids(content, 'annotation_pixie'), scheme.id
      assert_not_includes allowed_scheme_ids(content, 'classification_pixie'), scheme.id
      # the test data ticks both visibilities on every default scheme, so only a scheme set apart
      # like this one tells which pixie a call naming none answers for
      assert_not_includes content.allowed_properties_for_user(@current_user).pluck('concept_scheme_id'), scheme.id
    end

    # The pixie name arrives as a request parameter of the classifier's shared classify endpoint, so
    # naming a pixie that is not available on this content must not unlock its schemes there.
    test 'a pixie that is not available on the content is offered nothing' do
      article = DataCycleCore::TestPreparations.create_content(template_name: 'Artikel', data_hash: { name: 'ClassifiableSchemes' })

      assert_not DataCycleCore::Feature['AnnotationPixie'].allowed?(article)
      assert_empty article.allowed_properties_for_user(@current_user, pixie: 'annotation_pixie')
      assert_predicate article.allowed_properties_for_user(@current_user, pixie: 'classification_pixie'), :present?
    end

    test 'it answers the classificationPixie when no pixie is named' do
      expected = allowed_scheme_ids(@content, 'classification_pixie')

      assert_equal expected, @content.allowed_properties_for_user(@current_user).pluck('concept_scheme_id')
      assert_equal expected, allowed_scheme_ids(@content, nil)
    end

    # The name arrives as a request parameter of the classifier's shared classify endpoint, so a
    # name no pixie answers to must not fall back to any scheme set.
    test 'a pixie it does not know is offered nothing' do
      assert_empty @content.allowed_properties_for_user(@current_user, pixie: 'unknown_pixie')
      assert_empty @content.allowed_properties_for_user(@current_user, pixie: '')
    end

    test 'every pixie reads a visibility the concept scheme form offers under content tools' do
      assert_equal DataCycleCore::ConceptScheme::VISIBILITY_GROUPS[:content_tools].sort, PIXIE_VISIBILITIES.values.sort
      assert_empty PIXIE_VISIBILITIES.values.difference(DataCycleCore.classification_visibilities)
    end
  end
end
