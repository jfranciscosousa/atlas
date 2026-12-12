defmodule Atlas.Mcp.Skills do
  @moduledoc """
  Exports active skills as private, single-file Agent Skills. The Ash read policy
  decides who can see each skill, including when a client already knows its URI.
  """

  alias Atlas.Content.Skill
  alias Atlas.RichText.Markdown

  require Ash.Query

  @page_size 50
  @uri_pattern ~r|\Askill://([0-9a-f-]{36})/[a-z0-9-]+/SKILL\.md\z|
  @cache %{"resultType" => "complete", "ttlMs" => 0, "cacheScope" => "private"}

  def list(actor, params) do
    with {:ok, cursor} <- decode_cursor(Map.fetch(params, "cursor")),
         {:ok, skills} <-
           active_skills(actor)
           |> after_cursor(cursor)
           |> Ash.Query.sort(id: :asc)
           |> Ash.Query.limit(@page_size + 1)
           |> Ash.read(actor: actor, authorize?: true) do
      {page, remaining} = Enum.split(skills, @page_size)
      result = Map.put(@cache, "skills", Enum.map(page, &entry/1))

      case remaining do
        [] -> {:ok, result}
        [_ | _] -> {:ok, Map.put(result, "nextCursor", Base.url_encode64(List.last(page).id))}
      end
    end
  end

  def get(actor, params) do
    with {:ok, skill} <- fetch(actor, params) do
      {:ok, Map.put(@cache, "skill", entry(skill))}
    end
  end

  def read(actor, params) do
    with {:ok, skill} <- fetch(actor, params) do
      {uri, _frontmatter, text} = file(skill)
      content = %{"uri" => uri, "mimeType" => "text/markdown", "text" => text}
      {:ok, Map.put(@cache, "contents", [content])}
    end
  end

  defp decode_cursor(:error), do: {:ok, nil}

  defp decode_cursor({:ok, cursor}) when is_binary(cursor) do
    with {:ok, decoded} <- Base.url_decode64(cursor), {:ok, id} <- Ecto.UUID.cast(decoded) do
      {:ok, id}
    else
      _ -> {:error, :invalid_cursor}
    end
  end

  defp decode_cursor(_), do: {:error, :invalid_cursor}

  defp after_cursor(query, nil), do: query
  defp after_cursor(query, cursor), do: Ash.Query.filter(query, id > ^cursor)

  defp fetch(actor, %{"uri" => uri}) when is_binary(uri) do
    with [_, id] <- Regex.run(@uri_pattern, uri),
         {:ok, id} <- Ecto.UUID.cast(id),
         {:ok, %Skill{} = skill} <-
           active_skills(actor)
           |> Ash.Query.filter(id == ^id)
           |> Ash.read_one(actor: actor, authorize?: true),
         ^uri <- uri(skill) do
      {:ok, skill}
    else
      {:error, error} -> {:error, error}
      _ -> {:error, :not_found}
    end
  end

  defp fetch(_actor, _params), do: {:error, :invalid_uri}

  defp active_skills(actor) do
    Skill
    |> Ash.Query.for_read(:read, %{}, actor: actor)
    |> Ash.Query.filter(is_nil(archived_at))
  end

  defp entry(skill) do
    {uri, frontmatter, text} = file(skill)
    digest = :sha256 |> :crypto.hash(text) |> Base.encode16(case: :lower)

    %{
      "uri" => uri,
      "frontmatter" => frontmatter,
      "resources" => [%{"uri" => uri, "digest" => "sha256:" <> digest, "size" => byte_size(text)}]
    }
  end

  defp file(skill) do
    frontmatter = %{
      "name" => name(skill),
      "description" => description(skill),
      "metadata" => %{"atlas-name" => skill.name}
    }

    text = Ymlr.document!(frontmatter) <> "---\n\n" <> Markdown.render(skill.body_json) <> "\n"
    {uri(skill), frontmatter, text}
  end

  defp name(skill), do: skill.mcp_slug <> "-" <> String.replace(skill.id, "-", "")
  defp uri(skill), do: "skill://#{skill.id}/#{name(skill)}/SKILL.md"
  defp description(%Skill{description: "", name: name}), do: "Atlas skill: " <> name
  defp description(skill), do: skill.description
end
