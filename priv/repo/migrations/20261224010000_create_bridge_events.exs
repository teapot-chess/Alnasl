defmodule Alnasl.Repo.Migrations.CreateBridgeEvents do
  use Ecto.Migration

  # What a bridge sent for a board whose process was not there to take it
  # (`Alnasl.Bridges.Waiting`): saved here before it is acknowledged, given to
  # the board when it is back.
  def change do
    create table(:bridge_events) do
      add :bridge_id, references(:bridges, on_delete: :delete_all), null: false
      add :board, :string, null: false
      add :seq, :integer, null: false
      add :kind, :string
      add :event, :text, null: false
      add :tries, :integer, null: false, default: 0
      add :set_aside_at, :utc_datetime
    end

    create unique_index(:bridge_events, [:bridge_id, :seq])
    create index(:bridge_events, [:bridge_id, :board, :seq])
  end
end
