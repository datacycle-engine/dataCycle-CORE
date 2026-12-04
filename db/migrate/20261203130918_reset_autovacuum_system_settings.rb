# frozen_string_literal: true

# Redmine #53771: 20201103120727 set these four with ALTER SYSTEM. That writes postgresql.auto.conf, and
# a dump/restore upgrade lost the file on most instances. datacycle-docker's postgres service now sets
# both scale factors as startup parameters, which outrank the file; the reset takes out its thresholds of
# 100 rows as well, so every instance runs on the same settings. ALTER SYSTEM refuses to run in a transaction.
class ResetAutovacuumSystemSettings < ActiveRecord::Migration[8.1]
  disable_ddl_transaction!

  SETTINGS = [
    'autovacuum_vacuum_scale_factor',
    'autovacuum_vacuum_threshold',
    'autovacuum_analyze_scale_factor',
    'autovacuum_analyze_threshold'
  ].freeze

  def up
    SETTINGS.each { |setting| execute "ALTER SYSTEM RESET #{setting}" }
    execute 'SELECT pg_reload_conf()'
  end

  # The 2020 values stay out: "How to write a migration" in guides/overview.md rules out setting them with ALTER SYSTEM.
  def down
  end
end
