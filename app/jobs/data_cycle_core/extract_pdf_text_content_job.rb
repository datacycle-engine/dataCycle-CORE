# frozen_string_literal: true

require 'pdf-reader'

module DataCycleCore
  class ExtractPdfTextContentJob < UniqueApplicationJob
    discard_on PDF::Reader::MalformedPDFError
    queue_with_priority 12
    limits_concurrency key: ->(*args) { args[0] }

    def perform(id)
      asset = DataCycleCore::Asset.find_by(id:)

      return if asset.nil? || asset.file_size.blank? || asset.file_size.zero?

      reader = PDF::Reader.new(asset.file.service.path_for(asset.file.key))
      content = reader.pages.filter_map { |page| page_text(page) }.join(' ')

      return if content.blank?

      metadata = asset.metadata || {}
      metadata['content'] = content

      asset.update!(metadata:)

      # TODO: Trigger update for thing computed/default_values
    end

    private

    # pdf-reader (2.16.0) leaves an indirect reference in a stream's /DecodeParms unresolved
    # (`/DecodeParms [12 0 R]`, which the PDF spec allows) and raises NoMethodError on
    # PDF::Reader::Reference for that page. A retry would read the same file, so the page is left
    # out rather than failing the job, and the other pages are still indexed.
    # @param page [PDF::Reader::Page]
    # @return [String, nil] nil for a page pdf-reader cannot decode
    def page_text(page)
      page.text.delete("\u0000")
    rescue NoMethodError => e
      raise unless e.receiver.is_a?(PDF::Reader::Reference)

      nil
    end
  end
end
