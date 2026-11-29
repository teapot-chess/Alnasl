defmodule Alnasl.Repo.Migrations.PlacementSetAside do
  use Ecto.Migration

  # One hall plays one tournament, or one group of them (`Alnasl.HallPlay`).
  # The others it once played are not deleted, they are set aside there:
  # when, and why (`set_aside_note`: "new", "declined", "replaced",
  # "upgrade"). Both empty is a tournament in play, as every row was.
  def change do
    alter table(:tournament_placements) do
      add :set_aside_at, :utc_datetime
      add :set_aside_note, :string
    end
  end
end
