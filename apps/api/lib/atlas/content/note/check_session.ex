defmodule Atlas.Content.Note.CheckSession do
  @moduledoc """
  A session note links to a session of its own campaign. Only the GM links a note, and only a
  note that the GM owns. A player's note never moves into a session, where its owner could not
  find it in the lists. Moving or clearing the link also requires the GM who owns the note.
  """
  use Ash.Resource.Validation

  alias Atlas.Campaigns.{Campaign, Session}

  @impl true
  def validate(changeset, _opts, %{actor: actor}) do
    session_id = Ash.Changeset.get_attribute(changeset, :session_id)
    campaign_id = Ash.Changeset.get_attribute(changeset, :campaign_id)
    # A note that is being created belongs to the actor.
    owner_id = changeset.data.owner_id || actor.id

    cond do
      changeset.action.name == :set_session and
        not Map.has_key?(changeset.params, "session_id") and
          not Map.has_key?(changeset.params, :session_id) ->
        {:error, field: :session_id, message: "Give a session ID, or null to free the note."}

      changeset.action.name == :set_session and
          (owner_id != actor.id or not gm?(actor, campaign_id)) ->
        {:error,
         field: :session_id, message: "Only the GM changes the session of their own note."}

      is_nil(session_id) ->
        :ok

      owner_id != actor.id ->
        {:error, field: :session_id, message: "Only the GM links their own note to a session."}

      linkable?(actor, session_id, campaign_id) ->
        :ok

      true ->
        {:error, field: :session_id, message: "Choose a session of this campaign."}
    end
  end

  defp gm?(actor, campaign_id) do
    case Ash.get(Campaign, campaign_id, actor: actor) do
      {:ok, %Campaign{gm_id: gm_id}} -> gm_id == actor.id
      _ -> false
    end
  end

  defp linkable?(actor, session_id, campaign_id) do
    with {:ok, %Session{campaign_id: ^campaign_id}} <-
           Ash.get(Session, session_id, actor: actor),
         {:ok, %Campaign{gm_id: gm_id}} <- Ash.get(Campaign, campaign_id, actor: actor) do
      gm_id == actor.id
    else
      _ -> false
    end
  end
end
