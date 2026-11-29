defmodule Alnasl.Repo.Migrations.AddStartChosenToGames do
  use Ecto.Migration

  # A game that starts somewhere else than the starting position: did the
  # arbiter choose that ("Start from this position", "Set position", a PGN
  # with a FEN), or did the box take it from the board? Only the second may
  # be put back by itself (`Alnasl.Games.repair_start/1`). Every game before
  # this column is "not chosen".
  def change do
    alter table(:games) do
      add :start_chosen, :boolean, default: false, null: false
    end
  end
end
