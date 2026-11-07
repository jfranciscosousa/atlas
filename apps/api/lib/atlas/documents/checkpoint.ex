defmodule Atlas.Documents.Checkpoint do
  @moduledoc """
  One saved version of a rich-text section: the section JSON at one revision.

  Only `Atlas.RichText.Checkpoints` reads or writes this row, after it has checked the actor
  against the parent's policies. The policy below denies every other caller.
  """
  use Ash.Resource,
    otp_app: :atlas,
    domain: Atlas.Documents,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  alias Atlas.RichText.Document

  postgres do
    table "rich_text_checkpoints"
    repo Atlas.Repo
  end

  actions do
    defaults [:read]

    create :put do
      primary? true
      accept [:kind, :record_id, :section, :revision, :schema_version, :json]
    end
  end

  policies do
    policy action_type([:read, :create]) do
      forbid_if always()
    end
  end

  attributes do
    uuid_primary_key :id

    attribute :kind, :string, allow_nil?: false, public?: true
    attribute :record_id, :uuid, allow_nil?: false, public?: true
    attribute :section, :string, allow_nil?: false, public?: true
    attribute :revision, :integer, allow_nil?: false, public?: true
    attribute :schema_version, :integer, allow_nil?: false, public?: true
    attribute :json, Document, allow_nil?: false, public?: true

    create_timestamp :inserted_at
  end

  identities do
    identity :checkpoint, [:kind, :record_id, :section, :revision]
  end
end
