# frozen_string_literal: true

# [#52319] Core's translate feature and datacycle-connector-legacy's DeepL endpoint are gone, and
# datacycle-feature-translate holds the one copy of both. A project's configs are moved onto the gem's
# names, so what remains is installing the gem - until then dc:features:validate names translate and
# its endpoint.
class TranslateFeatureUpgradeHelper
  RENAMES = {
    # :endpoint: of :translate: in features.yml
    /\bDataCycleCore::Generic::DeeplTranslate::Endpoint\b/ => 'Datacycle::Feature::Translate::Provider::Deepl::Endpoint',
    # the subject of a translate_feature_api permission; the lookahead spares Feature::TranslatedDataLink
    /\bDataCycleCore::Feature::Translate(?![\w:])/ => 'Datacycle::Feature::Translate::Base'
  }.freeze

  # What ruby still names, since this step does not rewrite it, and what a config can, since
  # connector-legacy's DeeplTranslate::DummyEndpoint has no counterpart in the gem.
  REMOVED_NAMES = Regexp.union(*RENAMES.keys, /\bDataCycleCore::Generic::DeeplTranslate::DummyEndpoint\b/)

  class << self
    # @param root [Pathname] the project root
    # @return [Array<Pathname>] the configs moved onto the gem's names
    def rename_configs(root)
      root.glob('config/**/*.yml').select do |path|
        content = path.read
        moved = RENAMES.reduce(content) { |text, (old, new)| text.gsub(old, new) }
        next false if content == moved

        path.write(moved)
        true
      end
    end

    # Hand-written code is named rather than rewritten: oew-content-db calls
    # DataCycleCore::Feature::Translate.translate_text from a job, which raises NameError the next time
    # it runs, while DataCycleCore::Feature['Translate'] answers with the gem's class.
    #
    # @param root [Pathname] the project root
    # @return [Array<Pathname>] the files that still name a removed class
    def stale_files(root)
      root.glob('{app,config,lib,db}/**/*.{rb,rake,erb,yml}').select { |path| path.read.match?(REMOVED_NAMES) }
    end
  end
end
