defmodule Alnasl.Repo.Migrations.AddLichessOffToTournaments do
  use Ecto.Migration

  # The switch on Setup, Lichess broadcast was one switch for every
  # tournament. Where it was off, it is off for each tournament now, and the
  # one switch of the whole box (Delivery) is as if never touched: nothing
  # is sent that was not sent before, and each can be switched on by itself.
  def up do
    alter table(:tournaments) do
      add :lichess_off, :boolean, default: false, null: false
    end

    execute("""
    UPDATE tournaments SET lichess_off = 1
    WHERE EXISTS (SELECT 1 FROM settings WHERE key = 'dest_lichess_enabled' AND value = 'false')
    """)

    execute("DELETE FROM settings WHERE key = 'dest_lichess_enabled' AND value = 'false'")
  end

  def down do
    alter table(:tournaments) do
      remove :lichess_off
    end
  end
end
