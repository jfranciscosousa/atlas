defmodule Atlas.RichText.Mentions do
  @moduledoc """
  Names the entries that the mentions in some text point to, as one actor may read them.

  A text stores only the kind and the ID of a mention. The normal read policies decide what the
  actor may see: an entry that the actor cannot read has no name here, and the caller shows
  "Restricted entry". An archived note or world entry that the actor may read has its name.
  An entry of another campaign is restricted too, as in the editor, which lists one campaign.
  """
  require Ash.Query

  alias Atlas.Kinds
  alias Atlas.RichText.Document

  @doc "Map of `{kind, id}` to the name of the entry, for the mentions in `documents`."
  @spec labels([[map()] | nil], term(), String.t() | nil) :: %{
          {String.t(), String.t()} => String.t()
        }
  # A text with no campaign, a skill, has no entries to name.
  def labels(documents, actor, campaign_id) do
    lookup(documents, actor, campaign_id, fn _kind, _record, name -> name end)
  end

  @doc "Readable mention targets with the audience of each label."
  def targets(documents, actor, campaign_id) do
    lookup(documents, actor, campaign_id, fn kind, record, name ->
      section =
        case kind do
          "note" -> :body
          "session" -> :log
          _ -> :description
        end

      %{
        label: name,
        target_audience: Atlas.Audience.of_record(record, section),
        archived: not is_nil(Map.get(record, :archived_at))
      }
    end)
  end

  defp lookup(_documents, _actor, nil, _project), do: %{}

  defp lookup(documents, actor, campaign_id, project) do
    documents
    |> Enum.flat_map(&Document.mention_refs/1)
    |> Enum.uniq()
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Enum.flat_map(fn {kind, ids} ->
      {:ok, kind_atom} = Kinds.fetch(kind)

      kind_atom
      |> Kinds.resource()
      |> of_kind(kind_atom)
      |> Ash.Query.select(target_fields(kind_atom))
      |> Ash.Query.filter(campaign_id == ^campaign_id and id in ^ids)
      |> Ash.read!(actor: actor)
      |> Enum.map(&{{kind, &1.id}, project.(kind, &1, label(kind, &1))})
    end)
    |> Map.new()
  end

  defp target_fields(:note), do: [:title, :visibility, :archived_at]
  defp target_fields(:character), do: [:name]
  defp target_fields(:session), do: [:number, :title]
  defp target_fields(_entry), do: [:name, :kind, :hidden, :archived_at]

  # A resource that stores several kinds must not name a record under another kind.
  defp of_kind(resource, kind) do
    if Kinds.shared_resource?(resource),
      do: Ash.Query.filter(resource, kind == ^kind),
      else: Ash.Query.new(resource)
  end

  defp label("character", character), do: character.name || "Unnamed character"

  defp label("session", %{number: number, title: nil}), do: "Session #{number}"
  defp label("session", %{number: number, title: title}), do: "Session #{number}: #{title}"

  defp label("note", note), do: note.title

  defp label(_world_kind, entry), do: entry.name
end
