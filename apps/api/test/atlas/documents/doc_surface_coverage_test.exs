defmodule Atlas.Documents.DocSurfaceCoverageTest do
  @moduledoc """
  Every public path on `Doc` needs a player-view test.

  `Doc` holds the live state of a section. A player must never reach the state or the history
  of a section that they may not write. This test fails when a path is exposed and not
  registered below.

  To fix a failure, write the player-view test: read as a player and assert the path returns
  nothing of a hidden section. Then add the path here with the name of that test.
  """
  use ExUnit.Case, async: true

  alias Atlas.Documents.Doc

  @rpc_actions %{
    list_checkpoints:
      "checkpoint_rpc_test.exs: a player cannot list, read or restore the history of a section they cannot edit",
    read_checkpoint:
      "checkpoint_rpc_test.exs: a player cannot list, read or restore the history of a section they cannot edit",
    restore_checkpoint:
      "checkpoint_rpc_test.exs: a player cannot list, read or restore the history of a section they cannot edit"
  }

  @mcp_tools %{
    edit_blocks: "mcp_tools_test.exs: a writer who is not the GM cannot edit the section",
    read_blocks: "mcp_tools_test.exs: read_blocks follows the read rules of the section",
    list_checkpoints:
      "mcp_checkpoints_test.exs: a player never sees or restores the history of a section they cannot edit",
    read_checkpoint:
      "mcp_checkpoints_test.exs: a player never sees or restores the history of a section they cannot edit",
    restore_checkpoint:
      "mcp_checkpoints_test.exs: a player never sees or restores the history of a section they cannot edit",
    get_many:
      "mcp_batch_test.exs: a player gets the same as the single tools, and never a hidden record; graph omits restricted targets and secret sections",
    read_blocks_many:
      "mcp_batch_test.exs: a player reads what read_blocks gives, and nothing of a hidden entry",
    edit_blocks_many: "mcp_batch_test.exs: a player cannot reach a hidden entry"
  }

  @relationships %{}
  @aggregates %{}

  test "every exposed RPC action on Doc has a player-view test" do
    assert_covered(:rpc_actions, exposed_rpc_actions(), @rpc_actions)
  end

  test "every MCP tool on Doc has a player-view test" do
    assert_covered(:mcp_tools, exposed_mcp_tools(), @mcp_tools)
  end

  test "every exposed aggregate on Doc has a player-view test" do
    assert_covered(:aggregates, exposed_aggregates(), @aggregates)
  end

  test "every exposed relationship on Doc has a player-view test" do
    assert_covered(:relationships, exposed_relationships(), @relationships)
  end

  defp assert_covered(kind, exposed, registered) do
    uncovered = exposed -- Map.keys(registered)
    stale = Map.keys(registered) -- exposed

    assert uncovered == [],
           """
           New #{kind} on Doc have no player-view test: #{inspect(uncovered)}.

           Write a test that reads as a player and asserts the path returns nothing of a
           hidden section. Then add the path to @#{kind} in this file with the name of that
           test.
           """

    assert stale == [],
           """
           @#{kind} names paths that Doc no longer exposes: #{inspect(stale)}.
           Remove them from this file.
           """
  end

  defp exposed_rpc_actions do
    Atlas.Documents
    |> AshTypescript.Rpc.Info.typescript_rpc()
    |> Enum.find(&(&1.resource == Doc))
    |> case do
      nil -> []
      config -> config.rpc_actions |> Enum.map(& &1.name) |> Enum.sort()
    end
  end

  defp exposed_mcp_tools do
    Atlas.Documents
    |> Spark.Dsl.Extension.get_entities([:tools])
    |> Enum.filter(&(&1.resource == Doc))
    |> Enum.map(& &1.name)
    |> Enum.sort()
  end

  defp exposed_aggregates do
    Doc |> Ash.Resource.Info.public_aggregates() |> Enum.map(& &1.name) |> Enum.sort()
  end

  defp exposed_relationships do
    Doc |> Ash.Resource.Info.public_relationships() |> Enum.map(& &1.name) |> Enum.sort()
  end
end
