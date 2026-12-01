# frozen_string_literal: true

# [#48325] Filter::Common::Schedule#schedule_search skips schedules an overlay overrides. A correlated
# NOT EXISTS over a second schedules alias cost a date-selective filter its schedule-driven plan
# (VTG copy: 25 ms -> 238 ms for one endpoint, MR !404), so the flag is precomputed per row.
#
# schedule_overridden() states the rule Utility::Virtual::Common#overlay renders: a row is shadowed
# when its thing carries the override sibling of its relation, which regexp_replace(relation, '_add$', '')
# || '_override' names for both event_schedule and event_schedule_add. An override row looks for
# event_schedule_override_override, which never exists. Triggers keep the flag current, since
# set_data_hash, DcSync, the importers and raw-SQL migrations all write schedules. The sibling update
# only sets overridden, so it fires neither trigger again, nor update_schedule_occurences_trigger.
class AddOverriddenToSchedules < ActiveRecord::Migration[8.1]
  def up
    execute <<~SQL.squish
      ALTER TABLE schedules ADD COLUMN IF NOT EXISTS overridden boolean NOT NULL DEFAULT false;

      CREATE OR REPLACE FUNCTION public.schedule_overridden(s_thing_id uuid, s_relation varchar) RETURNS boolean LANGUAGE sql STABLE AS $$
        SELECT EXISTS (
          SELECT 1
          FROM schedules
          WHERE schedules.thing_id = s_thing_id
            AND schedules.relation = regexp_replace(s_relation, '_add$', '') || '_override'
        );
      $$;

      CREATE OR REPLACE FUNCTION public.set_schedule_overridden_trigger() RETURNS TRIGGER LANGUAGE plpgsql AS $$
      BEGIN
        NEW.overridden := schedule_overridden(NEW.thing_id, NEW.relation);
        RETURN NEW;
      END;
      $$;

      CREATE OR REPLACE TRIGGER set_schedule_overridden_trigger
      BEFORE INSERT OR UPDATE OF thing_id, relation ON schedules
      FOR EACH ROW EXECUTE FUNCTION public.set_schedule_overridden_trigger();

      CREATE OR REPLACE FUNCTION public.update_overridden_schedules_trigger() RETURNS TRIGGER LANGUAGE plpgsql AS $$
      BEGIN
        IF OLD.relation ~ '_override$' OR NEW.relation ~ '_override$' THEN
          UPDATE schedules
          SET overridden = NOT overridden
          WHERE schedules.thing_id IN (OLD.thing_id, NEW.thing_id)
            AND schedules.overridden IS DISTINCT FROM schedule_overridden(schedules.thing_id, schedules.relation);
        END IF;

        RETURN NULL;
      END;
      $$;

      CREATE OR REPLACE TRIGGER update_overridden_schedules_trigger
      AFTER INSERT OR DELETE OR UPDATE OF thing_id, relation ON schedules
      FOR EACH ROW EXECUTE FUNCTION public.update_overridden_schedules_trigger();

      UPDATE schedules
      SET overridden = true
      WHERE schedules.thing_id IN (SELECT thing_id FROM schedules WHERE relation ~ '_override$')
        AND schedule_overridden(schedules.thing_id, schedules.relation);
    SQL
  end

  def down
    execute <<~SQL.squish
      DROP TRIGGER IF EXISTS update_overridden_schedules_trigger ON schedules;
      DROP TRIGGER IF EXISTS set_schedule_overridden_trigger ON schedules;
      DROP FUNCTION IF EXISTS public.update_overridden_schedules_trigger();
      DROP FUNCTION IF EXISTS public.set_schedule_overridden_trigger();
      DROP FUNCTION IF EXISTS public.schedule_overridden(uuid, varchar);
      ALTER TABLE schedules DROP COLUMN IF EXISTS overridden;
    SQL
  end
end
