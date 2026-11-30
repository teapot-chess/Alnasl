defmodule Alnasl.Repo.Migrations.AddMissingToGames do
  use Ecto.Migration

  # Pieces of the starting position the board never showed, followed as if
  # they stood there (`Alnasl.Games.missing/1`): JSON, `nil` for none. It
  # outlives the box's memory and the game itself, until the arbiter says
  # what it was.
  def change do
    alter table(:games) do
      add :missing, :text
    end
  end
end
