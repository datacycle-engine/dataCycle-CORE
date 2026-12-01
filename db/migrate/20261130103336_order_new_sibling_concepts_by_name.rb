# frozen_string_literal: true

# Redmine #53764: update_concepts_order_a numbers siblings by order_a, then updated_at. The new
# concepts of one bulk import (ConceptScheme#upsert_all_external_concepts) that carry no order_a tie
# on both - order_a NULL, updated_at the transaction's NOW() - so the sort left their order to chance,
# and two runs of the same import could order them differently. They now follow internal_name, then
# external_key and id. updated_at stays ahead of those three: Pathable#move_after gives the moved
# concept its new predecessor's order_a and relies on its newer updated_at to sort it after that one.
class OrderNewSiblingConceptsByName < ActiveRecord::Migration[8.1]
  def up
    execute order_a_function
  end

  def down
    execute previous_order_a_function
  end

  private

  def order_a_function
    <<~SQL.squish
      CREATE OR REPLACE FUNCTION public.update_concepts_order_a(concept_scheme_ids uuid[]) RETURNS void LANGUAGE plpgsql AS $function$
      BEGIN
        IF array_length(concept_scheme_ids, 1) > 0 THEN
          UPDATE concepts
          SET order_a = w.order_a
          FROM (
            WITH RECURSIVE paths (id, updated_at, full_order_a, concept_scheme_id) AS (
              SELECT c.id, c.updated_at,
                ARRAY [(ROW_NUMBER() OVER (PARTITION BY c.concept_scheme_id ORDER BY c.order_a ASC, c.updated_at ASC, c.internal_name ASC, c.external_key ASC, c.id ASC))],
                c.concept_scheme_id
              FROM concept_links cl
              JOIN concepts c ON c.id = cl.child_id
              WHERE cl.link_type = 'broader'
                AND cl.parent_id IS NULL
                AND c.concept_scheme_id = ANY (concept_scheme_ids)
              UNION
              SELECT cl.child_id, c.updated_at,
                paths.full_order_a || (ROW_NUMBER() OVER (PARTITION BY c.concept_scheme_id ORDER BY paths.full_order_a || c.order_a::BIGINT ASC, c.updated_at ASC, c.internal_name ASC, c.external_key ASC, c.id ASC)),
                c.concept_scheme_id
              FROM concept_links cl
              JOIN paths ON paths.id = cl.parent_id
              JOIN concepts c ON c.id = cl.child_id
              WHERE cl.link_type = 'broader'
            )
            SELECT paths.id,
              (ROW_NUMBER() OVER (PARTITION BY cs.id ORDER BY paths.full_order_a ASC, paths.updated_at ASC)) AS order_a
            FROM paths
            JOIN concept_schemes cs ON cs.id = paths.concept_scheme_id
          ) w
          WHERE w.id = concepts.id
            AND concepts.order_a IS DISTINCT FROM w.order_a;
        END IF;
      END; $function$;
    SQL
  end

  def previous_order_a_function
    <<~SQL.squish
      CREATE OR REPLACE FUNCTION public.update_concepts_order_a(concept_scheme_ids uuid[]) RETURNS void LANGUAGE plpgsql AS $function$
      BEGIN
        IF array_length(concept_scheme_ids, 1) > 0 THEN
          UPDATE concepts
          SET order_a = w.order_a
          FROM (
            WITH RECURSIVE paths (id, updated_at, full_order_a, concept_scheme_id) AS (
              SELECT c.id, c.updated_at,
                ARRAY [(ROW_NUMBER() OVER (PARTITION BY c.concept_scheme_id ORDER BY c.order_a ASC, c.updated_at ASC))],
                c.concept_scheme_id
              FROM concept_links cl
              JOIN concepts c ON c.id = cl.child_id
              WHERE cl.link_type = 'broader'
                AND cl.parent_id IS NULL
                AND c.concept_scheme_id = ANY (concept_scheme_ids)
              UNION
              SELECT cl.child_id, c.updated_at,
                paths.full_order_a || (ROW_NUMBER() OVER (PARTITION BY c.concept_scheme_id ORDER BY paths.full_order_a || c.order_a::BIGINT ASC, c.updated_at ASC)),
                c.concept_scheme_id
              FROM concept_links cl
              JOIN paths ON paths.id = cl.parent_id
              JOIN concepts c ON c.id = cl.child_id
              WHERE cl.link_type = 'broader'
            )
            SELECT paths.id,
              (ROW_NUMBER() OVER (PARTITION BY cs.id ORDER BY paths.full_order_a ASC, paths.updated_at ASC)) AS order_a
            FROM paths
            JOIN concept_schemes cs ON cs.id = paths.concept_scheme_id
          ) w
          WHERE w.id = concepts.id
            AND concepts.order_a IS DISTINCT FROM w.order_a;
        END IF;
      END; $function$;
    SQL
  end
end
