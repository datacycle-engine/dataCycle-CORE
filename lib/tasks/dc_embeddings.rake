# frozen_string_literal: true

require 'rake_helpers/db_helper'

namespace :dc do
  namespace :embeddings do
    desc 'create one partial HNSW index per vector space (external system and length) in the embeddings table (#49844)'
    task create_vector_indexes: :environment do
      spaces = DataCycleCore::Embedding.indexable_spaces

      if spaces.blank?
        puts 'No indexable embeddings found, nothing to do.'
        next
      end

      puts "Creating HNSW indexes for #{spaces.size} vector space(s)..."
      tmp = Time.zone.now

      # Building over already populated data is both faster and better connected than letting an
      # index grow row by row, so a bulk backfill should run BEFORE this task.
      DbHelper.without_statement_timeout do
        names = DataCycleCore::Embedding.create_vector_indexes!

        puts "  #{names.join(', ')} (#{(Time.zone.now - tmp).round(1)} s)"
      end

      invalid = DataCycleCore::Embedding.invalid_vector_indexes
      puts "WARNING: invalid index(es) left behind: #{invalid.join(', ')}" if invalid.present?
    rescue DataCycleCore::Embedding::IterativeScanDisabled => e
      abort "Refused: #{e.message}"
    end
  end
end
