defmodule Alnasl.Repo.Migrations.AddBroadcastDelayToTournaments do
  use Ecto.Migration

  def change do
    alter table(:tournaments) do
      add :broadcast_delay_seconds, :integer, default: 0, null: false
    end
  end
end
