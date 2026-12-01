# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  class CompliancePixieTest < DataCycleCore::TestCases::ActiveSupportTestCase
    FEATURE = Feature::CompliancePixie

    class Backend
      def self.enabled? = true
      def self.dependency_check = :enabled
      def self.allowed?(*) = raise('a root ai_lector opt-in must not be required')
    end

    # Starts from core's shipped allowed: false rather than the dummy app's allowed: true, so a
    # template or field has to allow checks itself.
    def with_feature(backend: Backend, **overrides, &)
      original = DataCycleCore.features
      DataCycleCore.features = original.merge(compliance_pixie: original[:compliance_pixie].merge(enabled: true, allowed: false).deep_merge(overrides))
      FEATURE.reload
      resolver = Feature.method(:[])
      Feature.stub(:[], ->(key) { key.to_s.underscore == 'ai_lector' ? backend : resolver.call(key) }, &)
    ensure
      DataCycleCore.features = original
      FEATURE.reload
    end

    def owner(properties, config = {})
      schema = { 'properties' => properties, 'features' => { 'compliance_pixie' => config } }.with_indifferent_access
      content = Thing.new(template_name: 'Artikel')
      content.define_singleton_method(:schema) { schema }
      content
    end

    def string_property(config = { allowed: true })
      { type: 'string', features: { compliance_pixie: config } }
    end

    # The dummy app enables the feature so its routes are drawn at boot; what core ships to every
    # instance is its own features.yml.
    test 'core ships the feature disabled and disallowed' do
      defaults = YAML.safe_load_file(Engine.root.join('config/configurations/features.yml'), permitted_classes: [Symbol], aliases: true)[:compliance_pixie]

      assert_same false, defaults[:enabled]
      assert_same false, defaults[:allowed]
      assert_equal ['ai_lector'], defaults[:dependencies]
      assert_equal 'OpenRouter Compliance', defaults[:external_source]
      assert_equal 14, defaults[:result_expires_in_days]
      assert_equal 20_000, defaults[:max_text_length]
      assert_equal FEATURE, Feature['compliance_pixie']
    end

    test 'explicit field opt in is required even when the template or instance allows checks' do
      content = owner({ description: string_property, name: { type: 'string' }, number: string_property.merge(type: 'number'), denied: string_property(allowed: false) }, allowed: true)
      with_feature(allowed: true) do
        assert FEATURE.allowed_attribute_key?(content, 'description')
        assert_equal ['description'], FEATURE.allowed_attribute_keys(content)
        assert_not FEATURE.allowed_attribute_key?(content, 'name')
        assert_not FEATURE.allowed_attribute_key?(content, 'number')
        assert_not FEATURE.allowed_attribute_key?(content, 'denied')
        assert_not FEATURE.allowed_attribute_key?(content, 'unknown')
        assert_not FEATURE.allowed_attribute_key?(nil, 'description')
        assert_not FEATURE.allowed_attribute_key?(content, nil)
      end
    end

    test 'a field configuration can inherit template policy but cannot enable a disabled feature' do
      content = owner({ description: string_property(icon: 'fa-search') }, allowed: true)

      with_feature do
        assert FEATURE.allowed_attribute_key?(content, 'description')
      end
      with_feature(enabled: false) do
        assert_not FEATURE.allowed_attribute_key?(content, 'description')
        assert_not FEATURE.discovery_allowed?(content)
      end
      with_feature do
        assert_not FEATURE.allowed_attribute_key?(owner(description: string_property(icon: 'fa-search')), 'description')
      end
    end

    test 'disabled and missing backends prevent discovery and checks' do
      content = owner(description: string_property)
      Backend.stub(:enabled?, false) do
        with_feature do
          assert_not FEATURE.discovery_allowed?(content)
          assert_empty FEATURE.allowed_attribute_keys(content)
        end
      end
      with_feature(backend: nil) do
        assert_not FEATURE.discovery_allowed?(content)
        assert_not FEATURE.allowed_attribute_key?(content, 'description')
      end
    end

    test 'discovery can start at a root without eligible fields and check a separately opted in owner' do
      root = owner(name: { type: 'string' }, blocks: { type: 'embedded' })
      child = owner(description: string_property)
      with_feature do
        assert FEATURE.discovery_allowed?(root)
        assert_not FEATURE.allowed?(root)
        assert_empty FEATURE.allowed_attribute_keys(root)
        assert FEATURE.allowed?(child)
        assert FEATURE.available?(child)
        assert_equal ['description'], FEATURE.allowed_attribute_keys(child)
      end
    end

    test 'configuration keeps base precedence and isolates sibling and nested field overrides' do
      content = owner({
        description: string_property(allowed: false, external_source: 'Root Text'),
        address: { type: 'object', properties: { description: string_property(allowed: true, external_source: 'Independent Provider', result_expires_in_days: 3, max_text_length: 42) } },
        notes: string_property
      }, external_source: 'Template Text', result_expires_in_days: 7)
      with_feature do
        assert_not FEATURE.allowed_attribute_key?(content, 'description')
        assert FEATURE.allowed_attribute_key?(content, 'address[description]')
        assert_equal ['address[description]', 'notes'], FEATURE.allowed_attribute_keys(content)
        nested = FEATURE.configuration(content, 'address[description]')

        assert_equal 'Independent Provider', nested['external_source']
        assert_equal 3, nested['result_expires_in_days']
        assert_equal 42, nested['max_text_length']
        assert_equal 'Template Text', FEATURE.configuration(content, 'notes')['external_source']
        assert_equal 7, FEATURE.configuration(content, 'notes')['result_expires_in_days']
        assert_equal 'Root Text', FEATURE.configuration(content, 'description')['external_source']
        assert_not FEATURE.allowed_attribute_key?(content, 'thing[datahash][address][description]')
      end
    end

    test 'two checks retain separate localized titles prompts icons and flat configuration' do
      checks = {
        first: { icon: 'fa-search', title: 'Fallback', de: { title: 'Erste', prompt: 'Deutsch prompt' }, en: { title: 'First', prompt: 'English prompt' } },
        second: { title: 'Second', prompt: 'Independent', icon: 'fa-check' }
      }
      content = owner(description: string_property(allowed: true, checks:))
      with_feature do
        resolved = FEATURE.checks(content, 'description', :en)

        assert_equal ['first', 'second'], resolved.keys
        assert_equal 'First', resolved['first']['title']
        assert_equal 'English prompt', resolved['first']['prompt']
        assert_equal 'fa-search', resolved['first']['icon']
        assert_equal 'Independent', resolved['second']['prompt']
        assert_equal 'Second', resolved['second']['title']
        assert_equal 'fa-check', resolved['second']['icon']
        assert_equal 'Erste', FEATURE.checks(content, 'description', :de)['first']['title']
        assert_equal 'Fallback', FEATURE.configuration(content, 'description')['checks']['first']['title']
      end
    end

    test 'offered checks drop malformed entries and default title and icon, known ones keep them' do
      checks = { untitled: { prompt: 'Prompt' }, broken: 'not a check' }
      content = owner(description: string_property(allowed: true, checks:))
      with_feature do
        offered = FEATURE.offered_checks(content, 'description', :en)

        assert_equal ['untitled'], offered.keys
        assert_equal 'untitled', offered['untitled']['title']
        assert_equal 'fa-search', offered['untitled']['icon']
        assert_nil FEATURE.offered_check(content, 'description', 'broken', :en)
        assert FEATURE.known_check?(content, 'description', 'broken', :en)
        assert_not FEATURE.known_check?(content, 'description', 'missing', :en)
      end
    end

    test 'template checks replace defaults and a field can replace that map independently' do
      template_checks = { template: { prompt: 'Template prompt', title: 'Template check' } }
      field_checks = { field: { prompt: 'Field prompt', title: 'Field check' } }
      content = owner({ description: string_property, notes: string_property(allowed: true, checks: field_checks) }, checks: template_checks)
      with_feature do
        assert_equal ['template'], FEATURE.checks(content, 'description').keys
        assert_equal 'Template prompt', FEATURE.checks(content, 'description')['template']['prompt']
        assert_equal ['field'], FEATURE.checks(content, 'notes').keys
        assert_equal 'Field prompt', FEATURE.checks(content, 'notes')['field']['prompt']
      end
    end

    test 'fallback prefers text locale then UI locale then remaining available locales' do
      content = owner(description: string_property(allowed: true, checks: { custom: { de: { prompt: 'DE' }, en: { prompt: 'EN' } } }))
      with_feature do
        I18n.with_locale(:de) do
          assert_equal 'EN', FEATURE.checks(content, 'description', :en)['custom']['prompt']
          assert_equal 'DE', FEATURE.checks(content, 'description', :fr)['custom']['prompt']
          assert_equal 'DE', FEATURE.checks(content, 'description', nil)['custom']['prompt']
        end
        I18n.with_locale(:en) do
          german_only = owner(description: string_property(allowed: true, checks: { custom: { de: { prompt: 'DE' } } }))

          assert_equal 'DE', FEATURE.checks(german_only, 'description', :fr)['custom']['prompt']
        end
      end
    end

    test 'missing checks and invalid prompts stay distinct from clean provider results' do
      with_feature do
        assert_empty FEATURE.checks(owner(description: string_property(checks: nil)), 'description')
        config = { checks: { missing: { title: 'Missing' }, blank: { prompt: '' }, invalid: 'invalid' } }
        resolved = FEATURE.checks(owner(description: string_property(config)), 'description')

        assert_nil resolved['missing']['prompt']
        assert_equal '', resolved['blank']['prompt']
        assert_equal 'invalid', resolved['invalid']
      end
    end

    test 'reload picks up configuration changes without changing shared base behavior' do
      content = owner(description: string_property)
      with_feature do
        assert_equal 20_000, FEATURE.configuration(content, 'description')['max_text_length']
        DataCycleCore.features[:compliance_pixie][:max_text_length] = 73
        FEATURE.reload

        assert_equal 73, FEATURE.configuration(content, 'description')['max_text_length']
        DataCycleCore.features[:compliance_pixie][:enabled] = false
        FEATURE.reload

        assert_not FEATURE.allowed_attribute_key?(content, 'description')
      end
    end

    test 'review action uses DataAttribute and does not imply write access' do
      content = owner(description: string_property)
      ability = Ability.new(nil)
      with_feature do
        assert_not FEATURE.user_can_check?(content, 'description', ability)
        ability.can(:compliance_pixie, DataAttribute)

        assert FEATURE.user_can_check?(content, 'description', ability)
        assert_not ability.can?(:update, DataAttribute.new('description', {}, {}, content, :update))
        assert_not FEATURE.user_can_check?(content, 'unknown', ability)
        assert_not FEATURE.user_can_check?(content, 'description', nil)
      end
    end

    test 'core roles do not implicitly grant the compliance action' do
      subject = DataAttribute.new('description', string_property, {}, owner(description: string_property), :show)

      User.where.not(role_id: nil).includes(:role).find_each do |user|
        assert_not Ability.new(user).can?(:compliance_pixie, subject), "unexpected grant for #{user.role.name}"
      end
      assert_not(Abilities::PermissionsList.list.any? { |permission| permission[:actions].include?(:compliance_pixie) })
      [:de, :en].each do |locale|
        assert I18n.exists?('abilities.actions.compliance_pixie', locale)
        assert I18n.exists?('feature.compliance_pixie.title', locale)
      end
    end
  end
end
