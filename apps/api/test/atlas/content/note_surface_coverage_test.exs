defmodule Atlas.Content.NoteSurfaceCoverageTest do
  @moduledoc """
  Every public path on `Note` needs a player-view test.

  A note is hidden from the members that its visibility excludes. A player must never reach a note
  that the player may not read, through any path. This test fails when a path is exposed and not
  registered below.

  To fix a failure, write the player-view test: read as a player and assert the path returns no
  note that the player may not read. Then add the path here with the name of that test. Name a
  real test; a false name defeats the purpose.
  """
  use ExUnit.Case, async: true

  alias Atlas.Content.Note

  @not_gm "note_rpc_test.exs: someone who is not the GM cannot create, list, read, rename, or save"
  @hidden "note_rpc_test.exs: a player's hidden note is read by its owner and the GM, not by other players"
  @archived "note_rpc_test.exs: an archived note leaves the default list, and its readers still read it"
  @session_list "session_note_test.exs: a session note that the GM shares is still out of the lists"
  @session_write "session_note_test.exs: a player cannot create a session note or link a note to a session"
  @session_move "session_note_test.exs: a player cannot move or free a session note"
  @relationships_test "session_note_test.exs: the relationships of a note follow the access to the note"
  @mcp_session "session_note_test.exs: MCP and the app list and read session notes the same way"
  @mcp_app "mcp_tools_test.exs: MCP and the app show a character note the same way"

  @rpc_actions %{
    list_notes: @session_list,
    get_note: @hidden,
    create_note: @session_write,
    rename_note: @not_gm,
    archive_note: @archived,
    restore_note: @archived,
    set_note_visibility: @hidden,
    set_note_session: @session_move
  }

  @mcp_tools %{
    list_notes: @mcp_session,
    get_note: @mcp_app,
    create_note:
      "session_note_test.exs: only the GM creates a session note or links one through MCP",
    rename_note: @mcp_app,
    archive_note: @mcp_app,
    restore_note: @mcp_app,
    set_note_visibility: @mcp_app,
    set_note_session:
      "session_note_test.exs: MCP refuses session changes by players and changes to player-owned notes"
  }

  @relationships %{
    campaign: @relationships_test,
    character: @relationships_test,
    session: @relationships_test
  }

  @aggregates %{}

  test "every exposed RPC action on Note has a player-view test" do
    assert_covered(:rpc_actions, exposed_rpc_actions(), @rpc_actions)
  end

  test "every MCP tool on Note has a player-view test" do
    assert_covered(:mcp_tools, exposed_mcp_tools(), @mcp_tools)
  end

  test "every exposed aggregate on Note has a player-view test" do
    assert_covered(:aggregates, exposed_aggregates(), @aggregates)
  end

  test "every exposed relationship on Note has a player-view test" do
    assert_covered(:relationships, exposed_relationships(), @relationships)
  end

  defp assert_covered(kind, exposed, registered) do
    uncovered = exposed -- Map.keys(registered)
    stale = Map.keys(registered) -- exposed

    assert uncovered == [],
           """
           New #{kind} on Note have no player-view test: #{inspect(uncovered)}.

           Write a test that reads as a player and asserts the path returns no note that the
           player may not read. Then add the path to @#{kind} in this file with the name of that
           test.
           """

    assert stale == [],
           """
           @#{kind} names paths that Note no longer exposes: #{inspect(stale)}.
           Remove them from this file.
           """
  end

  defp exposed_rpc_actions do
    Atlas.Content
    |> AshTypescript.Rpc.Info.typescript_rpc()
    |> Enum.find(&(&1.resource == Note))
    |> case do
      nil -> []
      config -> config.rpc_actions |> Enum.map(& &1.name) |> Enum.sort()
    end
  end

  defp exposed_mcp_tools do
    Atlas.Content
    |> Spark.Dsl.Extension.get_entities([:tools])
    |> Enum.filter(&(&1.resource == Note))
    |> Enum.map(& &1.name)
    |> Enum.sort()
  end

  defp exposed_aggregates do
    Note |> Ash.Resource.Info.public_aggregates() |> Enum.map(& &1.name) |> Enum.sort()
  end

  defp exposed_relationships do
    Note |> Ash.Resource.Info.public_relationships() |> Enum.map(& &1.name) |> Enum.sort()
  end
end
