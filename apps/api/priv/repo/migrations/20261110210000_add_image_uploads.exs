defmodule Atlas.Repo.Migrations.AddImageUploads do
  use Ecto.Migration

  def change do
    create table(:image_uploads, primary_key: false) do
      add :id, :uuid, primary_key: true
      add :grant_id, references(:mcp_grants, type: :uuid, on_delete: :delete_all), null: false
      add :request_id, :uuid, null: false
      add :target, :text, null: false
      add :expires_at, :utc_datetime, null: false
      add :lease_id, :uuid
      add :lease_expires_at, :utc_datetime
      add :failure, :text
      add :image_id, references(:images, type: :uuid, on_delete: :nilify_all)
    end

    create unique_index(:image_uploads, [:grant_id, :request_id])
    create index(:image_uploads, [:expires_at])
  end
end
