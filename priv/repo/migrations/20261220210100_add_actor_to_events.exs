defmodule Alnasl.Repo.Migrations.AddActorToEvents do
  use Ecto.Migration

  def change do
    alter table(:events) do
      add :actor, :string
    end
  end
end
