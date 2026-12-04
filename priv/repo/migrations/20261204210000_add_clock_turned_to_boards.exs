defmodule Alnasl.Repo.Migrations.AddClockTurnedToBoards do
  use Ecto.Migration

  # Which half of this board's clock is White's, as the clock itself last
  # showed it (`Alnasl.Session`, "Which half of the clock is White's"):
  # true when its "white" half is Black's, `nil` while it has not said. It
  # outlives the game, the round and the box restarting.
  def change do
    alter table(:boards) do
      add :clock_turned, :boolean
    end
  end
end
