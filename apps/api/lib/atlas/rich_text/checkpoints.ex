defmodule Atlas.RichText.Checkpoints do
  @moduledoc """
  Saved versions of a rich-text section.

  A checkpoint copies the section JSON at one revision. The server makes one after 30 seconds
  without edits, or every 5 minutes while people keep editing. A restore writes an old
  checkpoint back through the section's `save_*` action, so it raises the revision and keeps
  the history. Only a person who may write the section may list, read or restore its history.
  """
  require Ash.Query
  require Logger

  alias Atlas.Audience
  alias Atlas.Documents.{Checkpoint, Doc}
  alias Atlas.Mcp.{BlockView, Describe, Records}
  alias Atlas.RichText
  alias Atlas.RichText.{Collab, PlainText}

  @idle_seconds 30
  @editing_seconds 300
  @preview_length 200

  # The web app compares a history error with this exact text. See `isForbidden` in the web app.
  @forbidden "is not a section that exists and that you may change"

  @doc "The error text for a person who may not change the section, or a section that is missing."
  def forbidden_message, do: @forbidden

  @doc "Seconds without an edit before a checkpoint."
  def idle_seconds, do: @idle_seconds

  @doc "Seconds of editing between checkpoints."
  def editing_seconds, do: @editing_seconds

  @doc """
  Lists the checkpoints of one section, newest first, as the actor. Only an actor who may write
  the section may read its history.
  """
  @spec list(struct(), map()) :: {:ok, map()} | {:error, String.t()}
  def list(actor, args) do
    with {:ok, target} <- target(args),
         {:ok, record} <- editable(target, actor) do
      checkpoints = read_checkpoints(target, Map.get(args, :limit) || 50)
      labels = labels(Describe.campaign_id(record), Enum.map(checkpoints, & &1.json), actor)

      {:ok,
       %{
         revision: revision(record, target.section),
         checkpoints: Enum.map(checkpoints, &summary(&1, labels))
       }}
    end
  end

  @doc """
  Reads the blocks of one checkpoint as the actor. Only an actor who may write the section may
  read its history.
  """
  @spec read(struct(), map()) :: {:ok, map()} | {:error, String.t()}
  def read(actor, args) do
    with {:ok, target} <- target(args),
         {:ok, record} <- editable(target, actor),
         {:ok, checkpoint} <- find_checkpoint(target, args.checkpoint_id) do
      labels = labels(Describe.campaign_id(record), [checkpoint.json], actor)

      {:ok,
       %{
         id: checkpoint.id,
         revision: checkpoint.revision,
         inserted_at: checkpoint.inserted_at,
         blocks: BlockView.render(checkpoint.json, labels),
         audience: Audience.of_record(record, target.section)
       }}
    end
  end

  @doc """
  Restores one checkpoint as a new revision, as the actor. The version before the restore is
  saved as a checkpoint first, so a restore never loses text. Only an actor who may write the
  section may restore it.
  """
  @spec restore(struct(), map()) :: {:ok, map()} | {:error, String.t()}
  def restore(actor, args) do
    with {:ok, target} <- target(args) do
      result =
        Collab.with_lock(target, fn ->
          with {:ok, record} <- Collab.fetch_editable(target, actor),
               :ok <- current?(target, record, Map.get(args, :expected_revision)),
               {:ok, checkpoint} <- find_checkpoint(target, args.checkpoint_id),
               {:ok, _} <- create_locked(target, record, DateTime.utc_now()),
               {:ok, saved} <- save(record, target.section, checkpoint, actor) do
            mark_restored(target, saved)

            {:ok,
             %{
               saved: true,
               revision: revision(saved, target.section),
               audience: Audience.of_record(record, target.section)
             }}
          end
        end)

      case result do
        {:ok, restored} ->
          Phoenix.PubSub.broadcast(Atlas.PubSub, Collab.topic(target), :collab_reset)
          schedule(target)
          {:ok, restored}

        {:error, :stale} ->
          {:error, "the section changed since you read it: list the checkpoints again"}

        {:error, {:rejected, message}} when is_binary(message) ->
          {:error, message}

        {:error, message} when is_binary(message) ->
          {:error, message}

        _ ->
          {:error, forbidden()}
      end
    end
  end

  @doc """
  Copies the section JSON into a checkpoint when its revision is new and its JSON differs from
  the newest checkpoint. Returns `:none` when there is nothing to save.
  """
  @spec create(Collab.t()) :: {:ok, struct() | :none} | {:error, term()}
  def create(target) do
    Collab.with_lock(target, fn ->
      case fetch_record(target) do
        {:ok, record} -> create_locked(target, record, DateTime.utc_now())
        :none -> {:ok, :none}
      end
    end)
  end

  @doc """
  Creates a checkpoint when one is due: after 30 seconds without edits, or every 5 minutes of
  editing. Returns `:created` only when a checkpoint row was inserted; `:none` when the text
  equals the newest checkpoint. Returns `{:wait, seconds}` when the section still has changes but neither rule is due.
  """
  @spec sweep(Collab.t(), DateTime.t()) ::
          {:ok, :created | :none | {:wait, pos_integer()}} | {:error, term()}
  def sweep(target, now \\ DateTime.utc_now()) do
    Collab.with_lock(target, fn ->
      case get_doc(target) do
        nil ->
          {:ok, :none}

        doc ->
          case fetch_record(target) do
            {:ok, record} ->
              revision = revision(record, target.section)

              cond do
                revision <= doc.checkpointed_revision ->
                  {:ok, :none}

                idle?(doc, now) or editing?(doc, now) ->
                  case create_locked(target, record, now) do
                    {:ok, %Checkpoint{}} -> {:ok, :created}
                    other -> other
                  end

                true ->
                  {:ok, {:wait, wait_seconds(doc, now)}}
              end

            :none ->
              {:ok, :none}
          end
      end
    end)
  end

  @doc "Schedules the next checkpoint check for a section."
  @spec schedule(Collab.t(), pos_integer()) :: :ok
  def schedule(target, delay \\ @idle_seconds) do
    args = %{
      kind: target.kind,
      id: target.id,
      section: Atom.to_string(target.section)
    }

    job =
      args
      |> Atlas.Documents.CheckpointJob.new(
        schedule_in: delay,
        unique: [
          period: @idle_seconds,
          keys: [:kind, :id, :section],
          states: [:available, :scheduled]
        ]
      )

    # A save must never fail because the scheduler did.
    case Oban.insert(job) do
      {:ok, _job} ->
        :ok

      {:error, reason} ->
        Logger.warning(
          "Could not schedule a checkpoint for #{target.kind}:#{target.id}:#{target.section}: " <>
            inspect(reason)
        )

        :ok
    end
  end

  defp target(args) do
    case Collab.parse("#{args.kind}:#{args.id}:#{args.section}") do
      {:ok, target} -> {:ok, target}
      :error -> {:error, "has no such section"}
    end
  end

  defp editable(target, actor) do
    case Collab.fetch_editable(target, actor) do
      {:ok, record} -> {:ok, record}
      {:error, :forbidden} -> {:error, forbidden()}
    end
  end

  defp forbidden, do: @forbidden

  defp current?(_target, _record, nil), do: :ok

  defp current?(target, record, expected) do
    if revision(record, target.section) == expected,
      do: :ok,
      else: {:error, :stale}
  end

  defp read_checkpoints(target, limit) do
    Checkpoint
    |> Ash.Query.filter(
      kind == ^target.kind and record_id == ^target.id and
        section == ^Atom.to_string(target.section)
    )
    |> Ash.Query.sort(revision: :desc)
    |> Ash.Query.limit(limit)
    |> Ash.read!(authorize?: false)
  end

  defp find_checkpoint(target, id) do
    checkpoint =
      Checkpoint
      |> Ash.Query.filter(
        kind == ^target.kind and record_id == ^target.id and
          section == ^Atom.to_string(target.section) and id == ^id
      )
      |> Ash.read_one!(authorize?: false)

    case checkpoint do
      nil -> {:error, "has no such checkpoint"}
      %Checkpoint{} = checkpoint -> {:ok, checkpoint}
    end
  end

  defp summary(checkpoint, labels) do
    %{
      id: checkpoint.id,
      revision: checkpoint.revision,
      inserted_at: checkpoint.inserted_at,
      preview: preview(checkpoint.json, labels)
    }
  end

  defp preview(blocks, labels) do
    blocks
    |> PlainText.render(labels: labels, links: false, at: false, images: true)
    |> String.slice(0, @preview_length)
  end

  defp labels(campaign_id, documents, actor) do
    [{campaign_id, documents}]
    |> Records.labels(actor)
    |> Map.get(campaign_id, %{})
  end

  defp fetch_record(target) do
    case Ash.get(target.resource, target.id, authorize?: false, not_found_error?: false) do
      {:ok, %_{} = record} ->
        if Collab.kind_matches?(target, record), do: {:ok, record}, else: :none

      _ ->
        :none
    end
  end

  defp get_doc(target) do
    Doc
    |> Ash.Query.filter(
      kind == ^target.kind and record_id == ^target.id and
        section == ^Atom.to_string(target.section)
    )
    |> Ash.read_one!(authorize?: false)
  end

  defp create_locked(target, record, now) do
    revision = revision(record, target.section)
    doc = get_doc(target)

    cond do
      revision <= 0 ->
        {:ok, :none}

      doc && revision <= doc.checkpointed_revision ->
        {:ok, :none}

      same_as_newest?(target, json(record, target.section)) ->
        # The text did not change since the newest checkpoint. Advance the marks, store no copy.
        if doc, do: mark_checkpointed(doc, revision, now)
        {:ok, :none}

      true ->
        checkpoint =
          Ash.create!(
            Checkpoint,
            %{
              kind: target.kind,
              record_id: target.id,
              section: Atom.to_string(target.section),
              revision: revision,
              schema_version: schema_version(record, target.section),
              json: json(record, target.section)
            },
            action: :put,
            authorize?: false
          )

        if doc, do: mark_checkpointed(doc, revision, now)
        {:ok, checkpoint}
    end
  end

  # Only the newest checkpoint counts, so A, B, A keeps three checkpoints.
  defp same_as_newest?(target, json) do
    case read_checkpoints(target, 1) do
      [%Checkpoint{json: newest}] -> newest == json
      [] -> false
    end
  end

  # The restored text already sits in history, so the sweep must not store a copy of it.
  defp mark_restored(target, saved) do
    case get_doc(target) do
      nil -> :ok
      doc -> mark_checkpointed(doc, revision(saved, target.section), DateTime.utc_now())
    end
  end

  defp mark_checkpointed(doc, revision, now) do
    doc
    |> Ash.Changeset.for_update(
      :checkpointed,
      %{checkpointed_revision: revision, checkpointed_at: now},
      authorize?: false
    )
    |> Ash.update!(return_notifications?: true)
  end

  defp save(record, section, checkpoint, actor) do
    result =
      record
      |> Ash.Changeset.for_update(
        RichText.save_action(section),
        %{
          json: checkpoint.json,
          schema_version: checkpoint.schema_version,
          expected_revision: revision(record, section)
        },
        actor: actor
      )
      |> Ash.update()

    case result do
      {:ok, saved} -> {:ok, saved}
      {:error, %Ash.Error.Forbidden{}} -> {:error, :forbidden}
      {:error, error} -> {:error, {:rejected, error_text(error)}}
    end
  end

  defp revision(record, section),
    do: Map.fetch!(record, RichText.revision_attribute(section))

  defp schema_version(record, section),
    do: Map.fetch!(record, RichText.schema_version_attribute(section))

  defp json(record, section),
    do: Map.fetch!(record, RichText.json_attribute(section))

  defp idle?(doc, now), do: DateTime.diff(now, doc.edited_at, :second) >= @idle_seconds

  defp editing?(doc, now) do
    DateTime.diff(now, doc.checkpointed_at || doc.edited_at, :second) >= @editing_seconds
  end

  defp wait_seconds(doc, now) do
    idle_at = DateTime.add(doc.edited_at, @idle_seconds, :second)
    editing_at = DateTime.add(doc.checkpointed_at || doc.edited_at, @editing_seconds, :second)
    next = Enum.min([idle_at, editing_at], DateTime)
    max(DateTime.diff(next, now, :second), 1)
  end

  # Ash error messages carry the document and a stack trace. Only the validation texts go out.
  defp error_text(%{errors: errors}) when is_list(errors) do
    errors
    |> Enum.map(&Map.get(&1, :message))
    |> Enum.filter(&is_binary/1)
    |> case do
      [] -> "the document is not valid"
      messages -> Enum.join(messages, "; ")
    end
  end

  defp error_text(_), do: "the document is not valid"
end
