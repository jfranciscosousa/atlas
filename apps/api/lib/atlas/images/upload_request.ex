defmodule Atlas.Images.UploadRequest do
  @moduledoc false
  use Ecto.Schema

  @primary_key {:id, :binary_id, autogenerate: true}
  schema "image_uploads" do
    field :grant_id, :binary_id
    field :request_id, :binary_id
    field :target, :string
    field :expires_at, :utc_datetime
    field :lease_id, :binary_id
    field :lease_expires_at, :utc_datetime
    field :failure, :string
    field :image_id, :binary_id
  end
end
