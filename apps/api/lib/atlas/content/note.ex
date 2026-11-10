defmodule Atlas.Content.Note do
  @moduledoc """
  A free-form campaign document: a plot, a guide, a handout, anything that fits no other kind.

  Any member creates a note and owns it. The visibility says who reads it:

    * `:only_me` - the owner alone. Not even the GM reads a player's note at this level.
    * `:me_and_gm` - the owner and the GM. A new note starts here.
    * `:character` - the owner, the GM, and the player of the linked character. The player edits
      the body.
    * `:everyone` - every member reads and edits the body.

  The owner or the GM changes the visibility and may link a character. The GM never reads a
  player's `:only_me` note. Archiving removes a note from the default list only: whoever read it
  before still reads it.

  A note may belong to a session (a session note). Only the GM creates one or links a note to a
  session, and only a note that the GM owns. The lists leave session notes out unless they ask for
  one session or for all session notes. The visibility rules do not change.
  """
  use Ash.Resource,
    otp_app: :atlas,
    domain: Atlas.Content,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    extensions: [AshTypescript.Resource, Atlas.RichText]

  alias Atlas.Content.Checks.ActorIsCampaignMember

  postgres do
    table "notes"
    repo Atlas.Repo

    custom_indexes do
      index [:campaign_id, :updated_at, :id]
      index [:session_id]
    end
  end

  typescript do
    type_name "Note"
  end

  rich_text do
    section(:body)
  end

  actions do
    defaults [:read]

    read :list do
      argument :campaign_id, :uuid, allow_nil?: false
      argument :archived, :boolean, default: false, allow_nil?: false
      # The notes of one session. Without it, the list leaves session notes out.
      argument :session_id, :uuid
      # Adds the notes of every session to a list that is not limited to one session.
      argument :include_session_notes, :boolean, default: false, allow_nil?: false

      filter expr(
               campaign_id == ^arg(:campaign_id) and not is_nil(archived_at) == ^arg(:archived) and
                 ((not is_nil(^arg(:session_id)) and session_id == ^arg(:session_id)) or
                    (is_nil(^arg(:session_id)) and
                       (^arg(:include_session_notes) or is_nil(session_id))))
             )

      prepare build(sort: [updated_at: :desc, id: :desc])
    end

    create :create do
      primary? true
      accept [:campaign_id, :title, :visibility, :character_id, :session_id]
      change relate_actor(:owner)
      validate Atlas.Content.Note.CheckCharacter
      validate Atlas.Content.Note.CheckSession
    end

    update :rename do
      accept [:title]
    end

    # Notes are archived, never deleted. An archived note keeps its ID and its readers.
    update :archive do
      require_atomic? false
      change set_attribute(:archived_at, &DateTime.utc_now/0)
    end

    update :restore do
      change set_attribute(:archived_at, nil)
    end

    update :set_visibility do
      require_atomic? false
      accept [:visibility, :character_id]
      validate Atlas.Content.Note.CheckCharacter
    end

    # Links the note to a session, moves it to another, or frees it with a `nil` session.
    update :set_session do
      require_atomic? false
      accept [:session_id]
      validate Atlas.Content.Note.CheckSession
    end

    # Plain text for a language model, as the actor may read it. Used by the MCP tools.
    action :describe, :map do
      argument :id, :uuid, allow_nil?: false

      run {Atlas.Mcp.Describe,
           fields: [
             :id,
             :title,
             :visibility,
             :character_name,
             :session_id,
             :session_number,
             :archived_at
           ],
           load: [:character_name, :session_number],
           sections: [:body]}
    end
  end

  # The owner and the GM see and manage a note, except the GM never reads a player's `:only_me`
  # note. The player of the linked character reads it at `:character`, and every member reads it
  # at `:everyone`; both edit its body, unless the note is archived. Everyone else gets not found.
  policies do
    policy always() do
      forbid_unless actor_present()
      authorize_if always()
    end

    policy action_type(:create) do
      authorize_if ActorIsCampaignMember
    end

    policy action_type(:read) do
      authorize_if expr(owner_id == ^actor(:id))
      authorize_if expr(visibility != :only_me and exists(campaign, gm_id == ^actor(:id)))
      authorize_if expr(visibility == :character and exists(character, user_id == ^actor(:id)))

      authorize_if expr(
                     visibility == :everyone and
                       exists(campaign.characters, user_id == ^actor(:id))
                   )
    end

    policy action(:describe) do
      authorize_if always()
    end

    policy action([:rename, :archive, :restore, :set_visibility, :set_session]) do
      authorize_if expr(owner_id == ^actor(:id))
      authorize_if expr(visibility != :only_me and exists(campaign, gm_id == ^actor(:id)))
    end

    policy action(:save_body) do
      authorize_if expr(owner_id == ^actor(:id))
      authorize_if expr(visibility != :only_me and exists(campaign, gm_id == ^actor(:id)))

      authorize_if expr(
                     visibility == :character and is_nil(archived_at) and
                       exists(character, user_id == ^actor(:id))
                   )

      authorize_if expr(
                     visibility == :everyone and is_nil(archived_at) and
                       exists(campaign.characters, user_id == ^actor(:id))
                   )
    end
  end

  attributes do
    uuid_primary_key :id

    attribute :title, :string do
      allow_nil? false
      public? true
      constraints min_length: 1, max_length: 200, trim?: true
    end

    attribute :archived_at, :utc_datetime_usec, public?: true

    attribute :visibility, :atom do
      allow_nil? false
      default :me_and_gm
      public? true
      constraints one_of: [:only_me, :me_and_gm, :character, :everyone]
    end

    create_timestamp :inserted_at
    update_timestamp :updated_at
  end

  relationships do
    belongs_to :campaign, Atlas.Campaigns.Campaign do
      allow_nil? false
      attribute_writable? true
      public? true
    end

    belongs_to :character, Atlas.Campaigns.Character do
      attribute_writable? true
      public? true
    end

    # A session note belongs to one session and stays out of the lists of notes.
    belongs_to :session, Atlas.Campaigns.Session do
      attribute_writable? true
      public? true
    end

    belongs_to :owner, Atlas.Accounts.User do
      allow_nil? false
      attribute_writable? false
    end
  end

  calculations do
    calculate :session_number, :integer, expr(session.number), public?: true
    calculate :is_owner, :boolean, expr(owner_id == ^actor(:id)), public?: true
    calculate :owner_name, :string, expr(owner.display_name), public?: true
    calculate :character_name, :string, expr(character.name), public?: true
  end
end
