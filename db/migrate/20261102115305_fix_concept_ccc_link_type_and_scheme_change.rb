# frozen_string_literal: true

# Redmine #52535: collected_concept_contents (CCC) has to follow a scheme change and reach the
# contents classified through a mapping in a moved subtree, and its link_type must not depend on uuids.
#
# - link_type: the non-transitive ROW_NUMBER windows partition by relation (#40974 put it only into
#   the DISTINCT ON and the index) and no longer by scheme, which made the deepest concept of every
#   scheme on a path direct once a set-based scheme change had left one path in two schemes
#   (concept_graph_move_test.rb). The final DISTINCT ON breaks ties by precedence - direct,
#   then visible, then related, then broader - instead of picking one. The transitive generators
#   ranked the concepts of a scheme along a path by comparing their paths, i.e. their roots' uuids;
#   they read the type from the link into the node (link_types [i] leads from full_path_ids [i] to
#   [i + 1]), which leaves the window without a use. The thing-based generator drops the
#   concept_paths join it sorted by; the concept-based one keeps it for its WHERE, and its CTE goes
#   MATERIALIZED, since only the window kept PostgreSQL from pushing the outer concept filter into
#   it (transitive_classification_path_test.rb).
# - Scheme change: a moved concept kept its old concept_scheme_id in CCC, and a root moving into
#   another scheme without a new parent changed no transitive path. One statement-level trigger per
#   mode regenerates the CCC of every concept whose concept_scheme_id changed - regenerated rather
#   than rewritten, because `hidden` follows the new scheme's hidden_mappings.
# - generate_collected_concept_content_relations_trigger_3 also regenerates the contents classified
#   through a mapping out of the moved subtree, and runs once per statement for the paths whose ids
#   changed: a move rewrites the concept_paths row of every concept in the subtree, and once per row
#   it regenerated the contents below each of them - a content k levels below the moved concept k
#   times - while a rename, which changes only full_path_names, regenerated them for nothing.
# - These statement triggers find the changed rows with EXCEPT rather than by joining their old and
#   new transition tables, whose join PL/pgSQL plans once per session for the first call's row counts
#   (concept_graph_move_test.rb). The non-transitive scheme trigger, which fires on every UPDATE of
#   concepts, stops there when no scheme changed and only then reads collected_concept_contents.
#
# CCC of existing data is rebuilt by DestroyOrphanedConcepts in db/data_migrate.
class FixConceptCccLinkTypeAndSchemeChange < ActiveRecord::Migration[8.1]
  def up
    execute ccc_generator_functions
    execute non_transitive_trigger_functions
    execute scheme_change_triggers

    # created enabled, so the mode decides which of them stays on - as in 20260907120000
    DataCycleCore::Feature::TransitiveClassificationPath.update_triggers(false)
  end

  def down
    execute <<~SQL.squish
      DROP TRIGGER IF EXISTS concepts_update_ccc_scheme_trigger ON concepts;
      DROP TRIGGER IF EXISTS concepts_update_transitive_ccc_scheme_trigger ON concepts;
      DROP FUNCTION IF EXISTS public.concepts_update_ccc_scheme_trigger_function();
      DROP FUNCTION IF EXISTS public.concepts_update_transitive_ccc_scheme_trigger_function();
    SQL

    execute previous_ccc_generator_functions
    execute previous_non_transitive_trigger_functions

    DataCycleCore::Feature::TransitiveClassificationPath.update_triggers(false)
  end

  private

  def ccc_generator_functions
    <<~SQL.squish
      CREATE OR REPLACE FUNCTION public.generate_collected_concept_content_relations(content_ids uuid[]) RETURNS void LANGUAGE plpgsql AS $function$
      BEGIN
      IF array_length(content_ids, 1) > 0 THEN
        WITH direct_concept_content_relations AS (
          SELECT DISTINCT ON (concept_contents.content_data_id, concept_contents.relation, c2.id)
            concept_contents.content_data_id "thing_id",
            c2.id "concept_id",
            c2.concept_scheme_id "concept_scheme_id",
            FALSE "hidden",
            concept_contents.relation,
            ROW_NUMBER() OVER (
              PARTITION BY concept_contents.content_data_id, concept_contents.relation, concept_contents.concept_id
              ORDER BY ARRAY_REVERSE(cp.full_path_ids) DESC
            ) AS "row_number"
          FROM concept_contents
            JOIN concept_paths ON concept_paths.id = concept_contents.concept_id
            JOIN concepts c2 ON c2.id = ANY (concept_paths.full_path_ids)
            JOIN concept_paths cp ON cp.id = c2.id
          WHERE concept_contents.content_data_id = ANY (content_ids)
          ORDER BY concept_contents.content_data_id, concept_contents.relation, c2.id, "row_number"
        ), related_concept_content_relations AS (
          SELECT DISTINCT ON (concept_contents.content_data_id, concept_contents.relation, c2.id)
            concept_contents.content_data_id "thing_id",
            c2.id "concept_id",
            c2.concept_scheme_id "concept_scheme_id",
            COALESCE(cs2.hidden_mappings, FALSE) "hidden",
            concept_contents.relation,
            ROW_NUMBER() OVER (
              PARTITION BY concept_contents.content_data_id, concept_contents.relation, concept_links.parent_id
              ORDER BY ARRAY_REVERSE(cp.full_path_ids) DESC
            ) AS "row_number"
          FROM concept_contents
            JOIN concept_links ON concept_links.child_id = concept_contents.concept_id
              AND concept_links.link_type = 'related'
            JOIN concept_paths ON concept_links.parent_id = concept_paths.id
            JOIN concepts c2 ON c2.id = ANY (concept_paths.full_path_ids)
            LEFT OUTER JOIN concept_schemes cs2 ON cs2.id = c2.concept_scheme_id
            JOIN concept_paths cp ON cp.id = c2.id
          WHERE concept_contents.content_data_id = ANY (content_ids)
          ORDER BY concept_contents.content_data_id, concept_contents.relation, c2.id, "row_number"
        ), full_concept_content_relations AS (
          SELECT *, CASE WHEN direct_concept_content_relations.row_number > 1 THEN 'broader' ELSE 'direct' END AS "link_type"
          FROM direct_concept_content_relations
          UNION
          SELECT *, CASE WHEN related_concept_content_relations.row_number > 1 THEN 'broader' ELSE 'related' END AS "link_type"
          FROM related_concept_content_relations
        ), new_collected_concept_contents AS (
          SELECT DISTINCT ON (full_concept_content_relations.thing_id, full_concept_content_relations.relation, full_concept_content_relations.concept_id)
            full_concept_content_relations.thing_id,
            full_concept_content_relations.concept_id,
            full_concept_content_relations.concept_scheme_id,
            full_concept_content_relations.relation,
            full_concept_content_relations.link_type,
            full_concept_content_relations.hidden
          FROM full_concept_content_relations
          ORDER BY full_concept_content_relations.thing_id,
            full_concept_content_relations.relation,
            full_concept_content_relations.concept_id,
            full_concept_content_relations.hidden ASC,
            CASE full_concept_content_relations.link_type WHEN 'direct' THEN 0 WHEN 'related' THEN 1 ELSE 2 END ASC
        ), deleted_collected_concept_contents AS (
          DELETE FROM collected_concept_contents
          WHERE collected_concept_contents.thing_id = ANY (content_ids)
            AND NOT EXISTS (
              SELECT 1
              FROM new_collected_concept_contents
              WHERE new_collected_concept_contents.thing_id = collected_concept_contents.thing_id
                AND new_collected_concept_contents.relation = collected_concept_contents.relation
                AND new_collected_concept_contents.concept_id = collected_concept_contents.concept_id
            )
        )
        INSERT INTO collected_concept_contents (thing_id, concept_id, concept_scheme_id, link_type, hidden, relation)
        SELECT new_collected_concept_contents.thing_id,
          new_collected_concept_contents.concept_id,
          new_collected_concept_contents.concept_scheme_id,
          new_collected_concept_contents.link_type,
          new_collected_concept_contents.hidden,
          new_collected_concept_contents.relation
        FROM new_collected_concept_contents
        ON CONFLICT (thing_id, relation, concept_id) DO UPDATE
        SET concept_scheme_id = EXCLUDED.concept_scheme_id, link_type = EXCLUDED.link_type, hidden = EXCLUDED.hidden
        WHERE collected_concept_contents.concept_scheme_id IS DISTINCT FROM EXCLUDED.concept_scheme_id
          OR collected_concept_contents.link_type IS DISTINCT FROM EXCLUDED.link_type
          OR collected_concept_contents.hidden IS DISTINCT FROM EXCLUDED.hidden;
      END IF;
      END; $function$;

      CREATE OR REPLACE FUNCTION public.generate_collected_concept_content_relations_transitive(thing_ids uuid[]) RETURNS void LANGUAGE plpgsql AS $function$
      BEGIN
      IF array_length(thing_ids, 1) > 0 THEN
        WITH full_concept_content_relations AS (
          SELECT DISTINCT ON (concept_contents.content_data_id, concept_contents.relation, c2.id)
            concept_contents.content_data_id "thing_id",
            c2.id "concept_id",
            c2.concept_scheme_id "concept_scheme_id",
            concept_contents.concept_id = c2.id "direct",
            c2.id = ANY (concept_paths_transitive.mapped_ids) AND COALESCE(cs2.hidden_mappings, FALSE) "hidden",
            concept_contents.concept_id <> c2.id
              AND concept_paths_transitive.link_types [ARRAY_POSITION(concept_paths_transitive.full_path_ids, c2.id) - 1] = 'related' "related",
            concept_contents.relation
          FROM concept_contents
            JOIN concept_paths_transitive ON concept_paths_transitive.concept_id = concept_contents.concept_id
            JOIN concepts c2 ON c2.id = ANY (concept_paths_transitive.full_path_ids)
            LEFT OUTER JOIN concept_schemes cs2 ON cs2.id = c2.concept_scheme_id
          WHERE concept_contents.content_data_id = ANY (thing_ids)
          ORDER BY concept_contents.content_data_id, concept_contents.relation, c2.id, "direct" DESC, "hidden" ASC, "related" DESC
        ), new_collected_concept_contents AS (
          SELECT full_concept_content_relations.thing_id,
            full_concept_content_relations.concept_id,
            full_concept_content_relations.concept_scheme_id,
            CASE WHEN full_concept_content_relations.direct THEN 'direct' WHEN full_concept_content_relations.related THEN 'related' ELSE 'broader' END AS "link_type",
            full_concept_content_relations.hidden,
            full_concept_content_relations.relation
          FROM full_concept_content_relations
        ), deleted_collected_concept_contents AS (
          DELETE FROM collected_concept_contents
          WHERE collected_concept_contents.thing_id = ANY (thing_ids)
            AND NOT EXISTS (
              SELECT 1
              FROM new_collected_concept_contents
              WHERE new_collected_concept_contents.thing_id = collected_concept_contents.thing_id
                AND new_collected_concept_contents.relation = collected_concept_contents.relation
                AND new_collected_concept_contents.concept_id = collected_concept_contents.concept_id
            )
        )
        INSERT INTO collected_concept_contents (thing_id, concept_id, concept_scheme_id, link_type, hidden, relation)
        SELECT new_collected_concept_contents.thing_id,
          new_collected_concept_contents.concept_id,
          new_collected_concept_contents.concept_scheme_id,
          new_collected_concept_contents.link_type,
          new_collected_concept_contents.hidden,
          new_collected_concept_contents.relation
        FROM new_collected_concept_contents
        ON CONFLICT (thing_id, relation, concept_id) DO UPDATE
        SET concept_scheme_id = EXCLUDED.concept_scheme_id, link_type = EXCLUDED.link_type, hidden = EXCLUDED.hidden
        WHERE collected_concept_contents.concept_scheme_id IS DISTINCT FROM EXCLUDED.concept_scheme_id
          OR collected_concept_contents.link_type IS DISTINCT FROM EXCLUDED.link_type
          OR collected_concept_contents.hidden IS DISTINCT FROM EXCLUDED.hidden;
      END IF;
      END; $function$;

      CREATE OR REPLACE FUNCTION public.generate_ccc_from_concept_ids_transitive(concept_ids uuid[]) RETURNS void LANGUAGE plpgsql AS $function$
      BEGIN
      IF array_length(concept_ids, 1) > 0 THEN
        WITH full_concept_content_relations AS MATERIALIZED (
          SELECT DISTINCT ON (concept_contents.content_data_id, concept_contents.relation, c2.id)
            concept_contents.content_data_id "thing_id",
            c2.id "concept_id",
            c2.concept_scheme_id "concept_scheme_id",
            concept_contents.concept_id = c2.id "direct",
            c2.id = ANY (concept_paths_transitive.mapped_ids) AND COALESCE(cs2.hidden_mappings, FALSE) "hidden",
            concept_contents.concept_id <> c2.id
              AND concept_paths_transitive.link_types [ARRAY_POSITION(concept_paths_transitive.full_path_ids, c2.id) - 1] = 'related' "related",
            concept_contents.relation
          FROM concept_contents
            JOIN concept_paths_transitive ON concept_paths_transitive.concept_id = concept_contents.concept_id
            JOIN concepts c2 ON c2.id = ANY (concept_paths_transitive.full_path_ids)
            LEFT OUTER JOIN concept_schemes cs2 ON cs2.id = c2.concept_scheme_id
            JOIN concept_paths cp ON cp.id = c2.id
          WHERE cp.full_path_ids && concept_ids
          ORDER BY concept_contents.content_data_id, concept_contents.relation, c2.id, "direct" DESC, "hidden" ASC, "related" DESC
        ), new_collected_concept_contents AS (
          SELECT full_concept_content_relations.thing_id,
            full_concept_content_relations.concept_id,
            full_concept_content_relations.concept_scheme_id,
            CASE WHEN full_concept_content_relations.direct THEN 'direct' WHEN full_concept_content_relations.related THEN 'related' ELSE 'broader' END AS "link_type",
            full_concept_content_relations.hidden,
            full_concept_content_relations.relation
          FROM full_concept_content_relations
          WHERE full_concept_content_relations.concept_id = ANY (concept_ids)
        ), deleted_collected_concept_contents AS (
          DELETE FROM collected_concept_contents
          WHERE collected_concept_contents.concept_id = ANY (concept_ids)
            AND NOT EXISTS (
              SELECT 1
              FROM new_collected_concept_contents
              WHERE new_collected_concept_contents.thing_id = collected_concept_contents.thing_id
                AND new_collected_concept_contents.relation = collected_concept_contents.relation
                AND new_collected_concept_contents.concept_id = collected_concept_contents.concept_id
            )
        )
        INSERT INTO collected_concept_contents (thing_id, concept_id, concept_scheme_id, link_type, hidden, relation)
        SELECT new_collected_concept_contents.thing_id,
          new_collected_concept_contents.concept_id,
          new_collected_concept_contents.concept_scheme_id,
          new_collected_concept_contents.link_type,
          new_collected_concept_contents.hidden,
          new_collected_concept_contents.relation
        FROM new_collected_concept_contents
        ON CONFLICT (thing_id, relation, concept_id) DO UPDATE
        SET concept_scheme_id = EXCLUDED.concept_scheme_id, link_type = EXCLUDED.link_type, hidden = EXCLUDED.hidden
        WHERE collected_concept_contents.concept_scheme_id IS DISTINCT FROM EXCLUDED.concept_scheme_id
          OR collected_concept_contents.link_type IS DISTINCT FROM EXCLUDED.link_type
          OR collected_concept_contents.hidden IS DISTINCT FROM EXCLUDED.hidden;
      END IF;
      END; $function$;
    SQL
  end

  # CREATE OR REPLACE TRIGGER takes SHARE ROW EXCLUSIVE on concept_paths. DROP TRIGGER would hold
  # ACCESS EXCLUSIVE until the migration commits, and every read of concept_paths would queue behind it.
  def non_transitive_trigger_functions
    <<~SQL.squish
      CREATE OR REPLACE FUNCTION public.generate_collected_concept_content_relations_trigger_3() RETURNS trigger LANGUAGE plpgsql AS $function$
      DECLARE moved_ids uuid[];
      BEGIN
      SELECT ARRAY_AGG(moved_paths.id) INTO moved_ids
      FROM (
        SELECT new_concept_paths.id, new_concept_paths.full_path_ids FROM new_concept_paths
        EXCEPT
        SELECT old_concept_paths.id, old_concept_paths.full_path_ids FROM old_concept_paths
      ) "moved_paths";

      IF moved_ids IS NULL THEN
        RETURN NULL;
      END IF;

      PERFORM generate_collected_concept_content_relations (ARRAY_AGG(relevant_content_ids.content_data_id))
      FROM (
        SELECT concept_contents.content_data_id
        FROM concept_paths
          INNER JOIN concept_contents ON concept_contents.concept_id = concept_paths.id
        WHERE concept_paths.full_path_ids && moved_ids
        UNION
        SELECT concept_contents.content_data_id
        FROM concept_paths
          INNER JOIN concept_links ON concept_links.parent_id = concept_paths.id
            AND concept_links.link_type = 'related'
          INNER JOIN concept_contents ON concept_contents.concept_id = concept_links.child_id
        WHERE concept_paths.full_path_ids && moved_ids
      ) "relevant_content_ids";
      RETURN NULL;
      END; $function$;

      CREATE OR REPLACE TRIGGER update_collected_concept_content_relations_trigger AFTER UPDATE ON concept_paths
        REFERENCING OLD TABLE AS old_concept_paths NEW TABLE AS new_concept_paths
        FOR EACH STATEMENT EXECUTE FUNCTION generate_collected_concept_content_relations_trigger_3();
    SQL
  end

  def scheme_change_triggers
    <<~SQL.squish
      CREATE OR REPLACE FUNCTION public.concepts_update_ccc_scheme_trigger_function() RETURNS trigger LANGUAGE plpgsql AS $function$
      DECLARE changed_ids uuid[];
      BEGIN
      SELECT ARRAY_AGG(changed_concepts.id) INTO changed_ids
      FROM (
        SELECT new_concepts.id, new_concepts.concept_scheme_id FROM new_concepts
        EXCEPT
        SELECT old_concepts.id, old_concepts.concept_scheme_id FROM old_concepts
      ) "changed_concepts";

      IF changed_ids IS NULL THEN
        RETURN NULL;
      END IF;

      PERFORM generate_collected_concept_content_relations (ARRAY_AGG(affected_things.thing_id))
      FROM (
        SELECT DISTINCT collected_concept_contents.thing_id
        FROM collected_concept_contents
        WHERE collected_concept_contents.concept_id = ANY (changed_ids)
      ) "affected_things";
      RETURN NULL;
      END; $function$;

      CREATE OR REPLACE FUNCTION public.concepts_update_transitive_ccc_scheme_trigger_function() RETURNS trigger LANGUAGE plpgsql AS $function$
      BEGIN
      PERFORM generate_ccc_from_concept_ids_transitive (ARRAY_AGG(changed_concepts.id))
      FROM (
        SELECT new_concepts.id, new_concepts.concept_scheme_id FROM new_concepts
        EXCEPT
        SELECT old_concepts.id, old_concepts.concept_scheme_id FROM old_concepts
      ) "changed_concepts";
      RETURN NULL;
      END; $function$;

      DROP TRIGGER IF EXISTS concepts_update_ccc_scheme_trigger ON concepts;
      CREATE TRIGGER concepts_update_ccc_scheme_trigger AFTER UPDATE ON concepts
        REFERENCING OLD TABLE AS old_concepts NEW TABLE AS new_concepts
        FOR EACH STATEMENT EXECUTE FUNCTION concepts_update_ccc_scheme_trigger_function();

      DROP TRIGGER IF EXISTS concepts_update_transitive_ccc_scheme_trigger ON concepts;
      CREATE TRIGGER concepts_update_transitive_ccc_scheme_trigger AFTER UPDATE ON concepts
        REFERENCING OLD TABLE AS old_concepts NEW TABLE AS new_concepts
        FOR EACH STATEMENT EXECUTE FUNCTION concepts_update_transitive_ccc_scheme_trigger_function();
    SQL
  end

  # The bodies 20260907120000 created.
  def previous_ccc_generator_functions
    <<~SQL.squish
      CREATE OR REPLACE FUNCTION public.generate_collected_concept_content_relations(content_ids uuid[]) RETURNS void LANGUAGE plpgsql AS $function$
      BEGIN
      IF array_length(content_ids, 1) > 0 THEN
        WITH direct_concept_content_relations AS (
          SELECT DISTINCT ON ( concept_contents.content_data_id, concept_contents.relation, c2.id ) concept_contents.content_data_id "thing_id", c2.id "concept_id", c2.concept_scheme_id "concept_scheme_id", FALSE "hidden", concept_contents.relation, ROW_NUMBER() over ( PARTITION by concept_contents.content_data_id, concept_contents.concept_id, c2.concept_scheme_id
        ORDER BY ARRAY_REVERSE(cp.full_path_ids) DESC ) AS "row_number"
        FROM concept_contents
        JOIN concept_paths ON concept_paths.id = concept_contents.concept_id
        JOIN concepts c2 ON c2.id = ANY (concept_paths.full_path_ids)
        JOIN concept_paths cp ON cp.id = c2.id
        WHERE concept_contents.content_data_id = ANY (content_ids)
        ORDER BY concept_contents.content_data_id, concept_contents.relation, c2.id, "row_number" ), related_concept_content_relations AS (
          SELECT DISTINCT ON ( concept_contents.content_data_id, concept_contents.relation, c2.id ) concept_contents.content_data_id "thing_id", c2.id "concept_id", c2.concept_scheme_id "concept_scheme_id", COALESCE(cs2.hidden_mappings, FALSE) "hidden", concept_contents.relation, ROW_NUMBER() over ( PARTITION by concept_contents.content_data_id, concept_links.parent_id, c2.concept_scheme_id
        ORDER BY ARRAY_REVERSE(cp.full_path_ids) DESC ) AS "row_number"
        FROM concept_contents
        JOIN concept_links ON concept_links.child_id = concept_contents.concept_id
        AND concept_links.link_type = 'related'
        JOIN concept_paths ON concept_links.parent_id = concept_paths.id
        JOIN concepts c2 ON c2.id = ANY (concept_paths.full_path_ids)
        LEFT OUTER JOIN concept_schemes cs2 ON cs2.id = c2.concept_scheme_id
        JOIN concept_paths cp ON cp.id = c2.id
        WHERE concept_contents.content_data_id = ANY (content_ids)
        ORDER BY concept_contents.content_data_id, concept_contents.relation, c2.id, "row_number" ), full_concept_content_relations AS (
        SELECT *, CASE WHEN direct_concept_content_relations.row_number > 1 THEN 'broader' ELSE 'direct' END AS "link_type"
        FROM direct_concept_content_relations
        UNION
        SELECT *, CASE WHEN related_concept_content_relations.row_number > 1 THEN 'broader' ELSE 'related' END AS "link_type"
        FROM related_concept_content_relations ), new_collected_concept_contents AS (
        SELECT DISTINCT ON ( full_concept_content_relations.thing_id, full_concept_content_relations.relation, full_concept_content_relations.concept_id ) full_concept_content_relations.thing_id, full_concept_content_relations.concept_id, full_concept_content_relations.concept_scheme_id, full_concept_content_relations.relation, full_concept_content_relations.link_type, full_concept_content_relations.hidden
        FROM full_concept_content_relations
        ORDER BY full_concept_content_relations.thing_id, full_concept_content_relations.relation, full_concept_content_relations.concept_id, full_concept_content_relations.hidden ASC ), deleted_collected_concept_contents AS (
        DELETE FROM collected_concept_contents
        WHERE collected_concept_contents.thing_id = ANY(content_ids)
          AND NOT EXISTS (
          SELECT 1
          FROM new_collected_concept_contents
          WHERE new_collected_concept_contents.thing_id = collected_concept_contents.thing_id
          AND new_collected_concept_contents.relation = collected_concept_contents.relation
      AND new_collected_concept_contents.concept_id = collected_concept_contents.concept_id ) )
      INSERT INTO collected_concept_contents ( thing_id, concept_id, concept_scheme_id, link_type, hidden, relation )
      SELECT new_collected_concept_contents.thing_id, new_collected_concept_contents.concept_id, new_collected_concept_contents.concept_scheme_id, new_collected_concept_contents.link_type, new_collected_concept_contents.hidden, new_collected_concept_contents.relation
      FROM new_collected_concept_contents
      ON CONFLICT (thing_id, relation, concept_id)
      DO UPDATE
      SET concept_scheme_id = EXCLUDED.concept_scheme_id, link_type = EXCLUDED.link_type, hidden = EXCLUDED.hidden
      WHERE collected_concept_contents.concept_scheme_id IS DISTINCT
      FROM EXCLUDED.concept_scheme_id
      OR collected_concept_contents.link_type IS DISTINCT
      FROM EXCLUDED.link_type
      OR collected_concept_contents.hidden IS DISTINCT
      FROM EXCLUDED.hidden;
      END IF;
      END; $function$;

      CREATE OR REPLACE FUNCTION public.generate_collected_concept_content_relations_transitive(thing_ids uuid[]) RETURNS void LANGUAGE plpgsql AS $function$
      BEGIN
      IF array_length(thing_ids, 1) > 0 THEN
        WITH full_concept_content_relations AS (
        SELECT DISTINCT ON ( concept_contents.content_data_id, concept_contents.relation, c2.id ) concept_contents.content_data_id "thing_id", c2.id "concept_id", c2.concept_scheme_id "concept_scheme_id", concept_contents.concept_id = c2.id "direct", c2.id = ANY (concept_paths_transitive.mapped_ids)
          AND COALESCE(cs2.hidden_mappings, FALSE) "hidden", concept_contents.relation, ROW_NUMBER() over ( PARTITION by concept_contents.content_data_id, concept_paths_transitive.id, c2.concept_scheme_id
        ORDER BY ARRAY_REVERSE(cp.full_path_ids) DESC ) AS "row_number"
        FROM concept_contents
        JOIN concept_paths_transitive ON concept_paths_transitive.concept_id = concept_contents.concept_id
        JOIN concepts c2 ON c2.id = ANY ( concept_paths_transitive.full_path_ids )
        LEFT OUTER JOIN concept_schemes cs2 ON cs2.id = c2.concept_scheme_id
        JOIN concept_paths cp ON cp.id = c2.id
        WHERE concept_contents.content_data_id = ANY (thing_ids)
        ORDER BY concept_contents.content_data_id, concept_contents.relation, c2.id, "direct" DESC, "hidden" ASC, "row_number" ), new_collected_concept_contents AS (
        SELECT full_concept_content_relations.thing_id, full_concept_content_relations.concept_id, full_concept_content_relations.concept_scheme_id, CASE WHEN full_concept_content_relations.direct THEN 'direct' WHEN full_concept_content_relations.row_number > 1 THEN 'broader' ELSE 'related' END AS "link_type", full_concept_content_relations.hidden, full_concept_content_relations.relation
        FROM full_concept_content_relations ), deleted_collected_concept_contents AS (
        DELETE FROM collected_concept_contents
        WHERE collected_concept_contents.thing_id = ANY(thing_ids)
          AND NOT EXISTS (
          SELECT 1
          FROM new_collected_concept_contents
          WHERE new_collected_concept_contents.thing_id = collected_concept_contents.thing_id
          AND new_collected_concept_contents.relation = collected_concept_contents.relation
      AND new_collected_concept_contents.concept_id = collected_concept_contents.concept_id ) )
      INSERT INTO collected_concept_contents ( thing_id, concept_id, concept_scheme_id, link_type, hidden, relation )
      SELECT new_collected_concept_contents.thing_id, new_collected_concept_contents.concept_id, new_collected_concept_contents.concept_scheme_id, new_collected_concept_contents.link_type, new_collected_concept_contents.hidden, new_collected_concept_contents.relation
      FROM new_collected_concept_contents
      ON CONFLICT (thing_id, relation, concept_id)
      DO UPDATE
      SET concept_scheme_id = EXCLUDED.concept_scheme_id, link_type = EXCLUDED.link_type, hidden = EXCLUDED.hidden
      WHERE collected_concept_contents.concept_scheme_id IS DISTINCT
      FROM EXCLUDED.concept_scheme_id
      OR collected_concept_contents.link_type IS DISTINCT
      FROM EXCLUDED.link_type
      OR collected_concept_contents.hidden IS DISTINCT
      FROM EXCLUDED.hidden;
      END IF;
      END; $function$;

      CREATE OR REPLACE FUNCTION public.generate_ccc_from_concept_ids_transitive(concept_ids uuid[]) RETURNS void LANGUAGE plpgsql AS $function$
      BEGIN
      IF array_length(concept_ids, 1) > 0 THEN
        WITH full_concept_content_relations AS (
        SELECT DISTINCT ON ( concept_contents.content_data_id, concept_contents.relation, c2.id ) concept_contents.content_data_id "thing_id", c2.id "concept_id", c2.concept_scheme_id "concept_scheme_id", concept_contents.concept_id = c2.id "direct", c2.id = ANY (concept_paths_transitive.mapped_ids)
          AND COALESCE(cs2.hidden_mappings, FALSE) "hidden", concept_contents.relation, ROW_NUMBER() over ( PARTITION by concept_contents.content_data_id, concept_paths_transitive.id, c2.concept_scheme_id
        ORDER BY ARRAY_REVERSE(cp.full_path_ids) DESC ) AS "row_number"
        FROM concept_contents
        JOIN concept_paths_transitive ON concept_paths_transitive.concept_id = concept_contents.concept_id
        JOIN concepts c2 ON c2.id = ANY ( concept_paths_transitive.full_path_ids )
        LEFT OUTER JOIN concept_schemes cs2 ON cs2.id = c2.concept_scheme_id
        JOIN concept_paths cp ON cp.id = c2.id
        WHERE cp.full_path_ids && concept_ids
        ORDER BY concept_contents.content_data_id, concept_contents.relation, c2.id, "direct" DESC, "hidden" ASC, "row_number" ), new_collected_concept_contents AS (
        SELECT full_concept_content_relations.thing_id, full_concept_content_relations.concept_id, full_concept_content_relations.concept_scheme_id, CASE WHEN full_concept_content_relations.direct THEN 'direct' WHEN full_concept_content_relations.row_number > 1 THEN 'broader' ELSE 'related' END AS "link_type", full_concept_content_relations.hidden, full_concept_content_relations.relation
        FROM full_concept_content_relations
        WHERE full_concept_content_relations.concept_id = ANY(concept_ids) ), deleted_collected_concept_contents AS (
        DELETE FROM collected_concept_contents
        WHERE collected_concept_contents.concept_id = ANY(concept_ids)
          AND NOT EXISTS (
          SELECT 1
          FROM new_collected_concept_contents
          WHERE new_collected_concept_contents.thing_id = collected_concept_contents.thing_id
          AND new_collected_concept_contents.relation = collected_concept_contents.relation
      AND new_collected_concept_contents.concept_id = collected_concept_contents.concept_id ) )
      INSERT INTO collected_concept_contents ( thing_id, concept_id, concept_scheme_id, link_type, hidden, relation )
      SELECT new_collected_concept_contents.thing_id, new_collected_concept_contents.concept_id, new_collected_concept_contents.concept_scheme_id, new_collected_concept_contents.link_type, new_collected_concept_contents.hidden, new_collected_concept_contents.relation
      FROM new_collected_concept_contents
      ON CONFLICT (thing_id, relation, concept_id)
      DO UPDATE
      SET concept_scheme_id = EXCLUDED.concept_scheme_id, link_type = EXCLUDED.link_type, hidden = EXCLUDED.hidden
      WHERE collected_concept_contents.concept_scheme_id IS DISTINCT
      FROM EXCLUDED.concept_scheme_id
      OR collected_concept_contents.link_type IS DISTINCT
      FROM EXCLUDED.link_type
      OR collected_concept_contents.hidden IS DISTINCT
      FROM EXCLUDED.hidden;
      END IF;
      END; $function$;
    SQL
  end

  def previous_non_transitive_trigger_functions
    <<~SQL.squish
      CREATE OR REPLACE FUNCTION public.generate_collected_concept_content_relations_trigger_3() RETURNS trigger LANGUAGE plpgsql AS $function$
      BEGIN
      PERFORM generate_collected_concept_content_relations (ARRAY_AGG(content_data_id))
        FROM (
        SELECT DISTINCT concept_contents.content_data_id
        FROM concept_paths
        INNER JOIN concept_contents ON concept_contents.concept_id = concept_paths.id
      WHERE concept_paths.full_path_ids && ARRAY[NEW.id]::uuid[]) "relevant_content_ids";
      RETURN NEW;
      END; $function$;

      DROP TRIGGER IF EXISTS update_collected_concept_content_relations_trigger ON concept_paths;
      CREATE TRIGGER update_collected_concept_content_relations_trigger AFTER UPDATE ON concept_paths
        FOR EACH ROW EXECUTE FUNCTION generate_collected_concept_content_relations_trigger_3();
    SQL
  end
end
