defmodule Alnasl.Repo.Migrations.AddOfficialToGames do
  use Ecto.Migration

  # The result the arbiter entered in the pairing program for this game's
  # pairing, as entered ("1-0", "0-1FF", ...), while it closes the game on
  # the box (`Alnasl.Games.close_official/2`); `nil` when it does not.
  def change do
    alter table(:games) do
      add :official, :string
    end
  end
end
