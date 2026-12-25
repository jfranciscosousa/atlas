defmodule AtlasWeb.SessionNoteTest do
  use AtlasWeb.ConnCase, async: true

  import AtlasWeb.RpcHelpers
  import AtlasWeb.McpHelpers, only: [token_for: 1]

  @fields ["id", "title", "visibility", "sessionId", "sessionNumber", "isOwner"]

  setup %{conn: conn} do
    conn = put_req_header(conn, "accept", "application/json")
    gm = register(conn, "gm@session-note.example.com")

    assert %{"success" => true, "data" => %{"id" => campaign_id}} =
             rpc(gm, "create_campaign", %{input: %{name: "The Sunken Keep"}, fields: ["id"]})

    assert %{"success" => true, "data" => %{"token" => token}} =
             rpc(gm, "create_invitation", %{input: %{campaignId: campaign_id}, fields: ["token"]})

    ann = register(conn, "ann@session-note.example.com")

    assert %{"success" => true} =
             rpc(ann, "join_campaign", %{input: %{token: token}, fields: ["id"]})

    other = register(conn, "other@session-note.example.com")
    session_id = create_session(gm, campaign_id)

    {:ok, gm: gm, ann: ann, other: other, campaign_id: campaign_id, session_id: session_id}
  end

  defp create_session(who, campaign_id) do
    assert %{"success" => true, "data" => %{"id" => id}} =
             rpc(who, "create_session", %{input: %{campaignId: campaign_id}, fields: ["id"]})

    id
  end

  defp create(who, ctx, input \\ %{}) do
    rpc(who, "create_note", %{
      input: Map.merge(%{campaignId: ctx.campaign_id, title: "Ambush"}, input),
      fields: @fields
    })
  end

  defp list(who, ctx, input \\ %{}) do
    rpc(who, "list_notes", %{
      input: Map.merge(%{campaignId: ctx.campaign_id}, input),
      fields: @fields
    })["data"]
  end

  defp ids(notes), do: Enum.map(notes, & &1["id"])

  defp readable?(who, id),
    do: rpc(who, "get_note", %{getBy: %{id: id}, fields: @fields})["success"]

  defp set_session(who, id, session_id),
    do:
      rpc(who, "set_note_session", %{
        identity: id,
        input: %{sessionId: session_id},
        fields: @fields
      })

  defp set_visibility(who, id, visibility),
    do:
      rpc(who, "set_note_visibility", %{
        identity: id,
        input: %{visibility: visibility},
        fields: @fields
      })

  test "the GM creates a session note, private to the GM by default", ctx do
    assert %{
             "success" => true,
             "data" => %{
               "id" => id,
               "visibility" => "me_and_gm",
               "sessionId" => session_id,
               "sessionNumber" => 1
             }
           } = create(ctx.gm, ctx, %{sessionId: ctx.session_id})

    assert session_id == ctx.session_id
    refute readable?(ctx.ann, id)
    refute readable?(ctx.other, id)
    assert [%{"id" => ^id}] = list(ctx.gm, ctx, %{sessionId: ctx.session_id})
    assert [] = list(ctx.ann, ctx, %{sessionId: ctx.session_id})
  end

  test "the lists leave session notes out unless they ask for them", ctx do
    %{"data" => %{"id" => free}} = create(ctx.gm, ctx, %{title: "Free"})
    %{"data" => %{"id" => linked}} = create(ctx.gm, ctx, %{sessionId: ctx.session_id})

    other_session = create_session(ctx.gm, ctx.campaign_id)
    %{"data" => %{"id" => elsewhere}} = create(ctx.gm, ctx, %{sessionId: other_session})

    assert [^free] = ids(list(ctx.gm, ctx))
    assert [^free] = ids(list(ctx.gm, ctx, %{archived: false}))
    assert [^linked] = ids(list(ctx.gm, ctx, %{sessionId: ctx.session_id}))
    assert [^elsewhere] = ids(list(ctx.gm, ctx, %{sessionId: other_session}))

    assert Enum.sort([free, linked, elsewhere]) ==
             ctx.gm |> list(ctx, %{includeSessionNotes: true}) |> ids() |> Enum.sort()
  end

  test "a session note that the GM shares is still out of the lists", ctx do
    %{"data" => %{"id" => id}} = create(ctx.gm, ctx, %{sessionId: ctx.session_id})
    assert %{"success" => true} = set_visibility(ctx.gm, id, "everyone")

    assert [] = list(ctx.ann, ctx)
    assert [%{"id" => ^id}] = list(ctx.ann, ctx, %{sessionId: ctx.session_id})
    assert [%{"id" => ^id}] = list(ctx.ann, ctx, %{includeSessionNotes: true})
    assert readable?(ctx.ann, id)
    refute readable?(ctx.other, id)
    assert [] = list(ctx.other, ctx, %{includeSessionNotes: true})
  end

  test "an archived session note follows the archive filter of its session list", ctx do
    %{"data" => %{"id" => id}} = create(ctx.gm, ctx, %{sessionId: ctx.session_id})
    assert %{"success" => true} = rpc(ctx.gm, "archive_note", %{identity: id, fields: ["id"]})

    assert [] = list(ctx.gm, ctx, %{sessionId: ctx.session_id})
    assert [%{"id" => ^id}] = list(ctx.gm, ctx, %{sessionId: ctx.session_id, archived: true})
  end

  test "a player cannot create a session note or link a note to a session", ctx do
    assert %{"success" => false} = create(ctx.ann, ctx, %{sessionId: ctx.session_id})

    %{"data" => %{"id" => mine}} = create(ctx.ann, ctx, %{title: "Mine"})
    assert %{"success" => false} = set_session(ctx.ann, mine, ctx.session_id)

    # The GM does not take a player's note into a session either.
    assert %{"success" => false} = set_session(ctx.gm, mine, ctx.session_id)
    assert [%{"id" => ^mine}] = list(ctx.ann, ctx)
  end

  test "a session of another campaign is refused", ctx do
    assert %{"success" => true, "data" => %{"id" => foreign_campaign}} =
             rpc(ctx.gm, "create_campaign", %{input: %{name: "Elsewhere"}, fields: ["id"]})

    foreign_session = create_session(ctx.gm, foreign_campaign)

    assert %{"success" => false} = create(ctx.gm, ctx, %{sessionId: foreign_session})
    assert %{"success" => false} = create(ctx.gm, ctx, %{sessionId: Ecto.UUID.generate()})

    %{"data" => %{"id" => id}} = create(ctx.gm, ctx)
    assert %{"success" => false} = set_session(ctx.gm, id, foreign_session)
    assert [%{"id" => ^id}] = list(ctx.gm, ctx)
  end

  test "the GM moves a note to another session and frees it", ctx do
    %{"data" => %{"id" => id}} = create(ctx.gm, ctx, %{sessionId: ctx.session_id})
    second = create_session(ctx.gm, ctx.campaign_id)

    assert %{"success" => true, "data" => %{"sessionId" => ^second, "sessionNumber" => 2}} =
             set_session(ctx.gm, id, second)

    assert [] = list(ctx.gm, ctx, %{sessionId: ctx.session_id})
    assert [%{"id" => ^id}] = list(ctx.gm, ctx, %{sessionId: second})

    assert %{"success" => true, "data" => %{"sessionId" => nil, "sessionNumber" => nil}} =
             set_session(ctx.gm, id, nil)

    assert [%{"id" => ^id}] = list(ctx.gm, ctx)
  end

  test "a player cannot move or free a session note", ctx do
    %{"data" => %{"id" => id}} = create(ctx.gm, ctx, %{sessionId: ctx.session_id})
    assert %{"success" => true} = set_visibility(ctx.gm, id, "everyone")

    assert %{"success" => false} = set_session(ctx.ann, id, nil)
    assert %{"success" => false} = set_session(ctx.other, id, nil)
    assert [%{"id" => ^id}] = list(ctx.gm, ctx, %{sessionId: ctx.session_id})
  end

  test "the relationships of a note follow the access to the note", ctx do
    fields = ["id", %{session: ["id", "number"]}, %{campaign: ["id"]}, %{character: ["id"]}]
    %{"data" => %{"id" => id}} = create(ctx.gm, ctx, %{sessionId: ctx.session_id})
    read = fn who -> rpc(who, "get_note", %{getBy: %{id: id}, fields: fields}) end

    assert %{"success" => true, "data" => %{"session" => %{"number" => 1}}} = read.(ctx.gm)
    assert %{"success" => false} = read.(ctx.ann)
    assert %{"success" => false} = read.(ctx.other)

    assert %{"success" => true} = set_visibility(ctx.gm, id, "everyone")
    assert %{"success" => true, "data" => %{"session" => %{"number" => 1}}} = read.(ctx.ann)
    assert %{"success" => false} = read.(ctx.other)
  end

  describe "MCP" do
    setup ctx do
      gm =
        Atlas.Accounts.User
        |> Ash.read!(authorize?: false)
        |> Enum.find(&(to_string(&1.email) == "gm@session-note.example.com"))

      ann =
        Atlas.Accounts.User
        |> Ash.read!(authorize?: false)
        |> Enum.find(&(to_string(&1.email) == "ann@session-note.example.com"))

      {:ok,
       Map.merge(ctx, %{
         gm_token: token_for(gm),
         ann_token: token_for(ann),
         gm_user: gm,
         ann_user: ann
       })}
    end

    test "MCP advertises a required, nullable session UUID", ctx do
      response =
        build_conn()
        |> put_req_header("authorization", "Bearer " <> ctx.gm_token)
        |> put_req_header("accept", "application/json, text/event-stream")
        |> post("/mcp", %{jsonrpc: "2.0", id: 1, method: "tools/list"})
        |> json_response(200)

      tool = Enum.find(response["result"]["tools"], &(&1["name"] == "set_note_session"))
      input = tool["inputSchema"]["properties"]["input"]
      assert "session_id" in input["required"]
      assert %{"anyOf" => alternatives} = input["properties"]["session_id"]
      assert %{"type" => "null"} in alternatives
      assert %{"type" => "string", "format" => "uuid"} in alternatives
    end

    test "MCP attaches, moves and detaches a private note without changing its text", ctx do
      %{"data" => %{"id" => id}} = create(ctx.gm, ctx, %{visibility: "only_me"})

      AtlasWeb.McpHelpers.ok!(ctx.gm_token, "edit_blocks", %{
        input: %{
          kind: "note",
          id: id,
          section: "body",
          operations: [%{op: "insert", blocks: [%{type: "paragraph", content: "GM secret"}]}]
        }
      })

      original = Ash.get!(Atlas.Content.Note, id, actor: ctx.gm_user)
      second = create_session(ctx.gm, ctx.campaign_id)

      for session_id <- [ctx.session_id, second, nil, nil] do
        response =
          build_conn()
          |> put_req_header("authorization", "Bearer " <> ctx.gm_token)
          |> put_req_header("accept", "application/json, text/event-stream")
          |> put_req_header("content-type", "application/json")
          |> post(
            "/mcp",
            Jason.encode!(%{
              jsonrpc: "2.0",
              id: 1,
              method: "tools/call",
              params: %{
                name: "set_note_session",
                arguments: %{id: id, input: %{session_id: session_id}}
              }
            })
          )
          |> json_response(200)

        assert %{"isError" => false, "content" => [%{"text" => text}]} = response["result"]
        result = Jason.decode!(text)

        assert result["session_id"] == session_id
        assert result["visibility"] == "only_me"

        stored = Ash.get!(Atlas.Content.Note, id, actor: ctx.gm_user)
        assert stored.session_id == session_id

        for field <- [
              :body_json,
              :body_revision,
              :body_schema_version,
              :visibility,
              :title,
              :owner_id
            ] do
          assert Map.fetch!(stored, field) == Map.fetch!(original, field)
        end

        read = AtlasWeb.McpHelpers.ok!(ctx.gm_token, "get_note", %{input: %{id: id}})
        assert read["session_id"] == session_id

        assert %{"success" => true, "data" => %{"sessionId" => ^session_id}} =
                 rpc(ctx.gm, "get_note", %{getBy: %{id: id}, fields: @fields})

        assert [%{"id" => ^id}] =
                 list(ctx.gm, ctx, if(session_id, do: %{sessionId: session_id}, else: %{}))

        assert {true, _} =
                 AtlasWeb.McpHelpers.call(ctx.ann_token, "get_note", %{input: %{id: id}})

        refute readable?(ctx.ann, id)
        assert [] = list(ctx.ann, ctx, %{includeSessionNotes: true})

        assert [] =
                 AtlasWeb.McpHelpers.ok!(ctx.ann_token, "list_notes", %{
                   input: %{campaign_id: ctx.campaign_id, include_session_notes: true}
                 })
      end
    end

    test "MCP refuses session changes by players and changes to player-owned notes", ctx do
      %{"data" => %{"id" => private}} =
        create(ctx.gm, ctx, %{sessionId: ctx.session_id, visibility: "only_me"})

      %{"data" => %{"id" => shared}} =
        create(ctx.gm, ctx, %{sessionId: ctx.session_id, visibility: "everyone"})

      %{"data" => %{"id" => player_note}} = create(ctx.ann, ctx)
      second = create_session(ctx.gm, ctx.campaign_id)

      for id <- [private, shared, player_note], session_id <- [second, nil] do
        assert {true, _} =
                 AtlasWeb.McpHelpers.call(ctx.ann_token, "set_note_session", %{
                   id: id,
                   input: %{session_id: session_id}
                 })
      end

      for session_id <- [second, nil] do
        assert {true, _} =
                 AtlasWeb.McpHelpers.call(ctx.gm_token, "set_note_session", %{
                   id: player_note,
                   input: %{session_id: session_id}
                 })
      end

      assert Ash.get!(Atlas.Content.Note, private, actor: ctx.gm_user).session_id ==
               ctx.session_id

      assert Ash.get!(Atlas.Content.Note, shared, actor: ctx.gm_user).session_id == ctx.session_id
      assert Ash.get!(Atlas.Content.Note, player_note, actor: ctx.ann_user).session_id == nil
    end

    test "MCP rejects omitted session input instead of reporting an unchanged success", ctx do
      %{"data" => %{"id" => id}} = create(ctx.gm, ctx, %{sessionId: ctx.session_id})

      for arguments <- [%{id: id}, %{id: id, input: %{}}] do
        assert {true, _} = AtlasWeb.McpHelpers.call(ctx.gm_token, "set_note_session", arguments)
      end

      assert %{"success" => false} =
               rpc(ctx.gm, "set_note_session", %{
                 identity: id,
                 input: %{},
                 fields: @fields
               })

      assert Ash.get!(Atlas.Content.Note, id, actor: ctx.gm_user).session_id == ctx.session_id
    end

    test "MCP and the app list and read session notes the same way", ctx do
      %{"data" => %{"id" => linked}} = create(ctx.gm, ctx, %{sessionId: ctx.session_id})
      %{"data" => %{"id" => free}} = create(ctx.gm, ctx, %{title: "Free"})
      assert %{"success" => true} = set_visibility(ctx.gm, linked, "everyone")

      for {who, token} <- [{ctx.gm, ctx.gm_token}, {ctx.ann, ctx.ann_token}] do
        for {app_input, mcp_input} <- [
              {%{}, %{}},
              {%{sessionId: ctx.session_id}, %{session_id: ctx.session_id}},
              {%{includeSessionNotes: true}, %{include_session_notes: true}}
            ] do
          app = who |> list(ctx, app_input) |> ids() |> Enum.sort()

          mcp =
            token
            |> AtlasWeb.McpHelpers.ok!("list_notes", %{
              input: Map.merge(%{campaign_id: ctx.campaign_id}, mcp_input)
            })
            |> ids()
            |> Enum.sort()

          assert app == mcp
        end
      end

      assert %{"session_id" => session_id, "session_number" => 1} =
               AtlasWeb.McpHelpers.ok!(ctx.ann_token, "get_note", %{input: %{id: linked}})

      assert session_id == ctx.session_id

      # A player gets not found for the free note, which is private to the GM.
      assert {true, _} =
               AtlasWeb.McpHelpers.call(ctx.ann_token, "get_note", %{input: %{id: free}})
    end

    test "only the GM creates a session note or links one through MCP", ctx do
      assert {true, _} =
               AtlasWeb.McpHelpers.call(ctx.ann_token, "create_note", %{
                 input: %{campaign_id: ctx.campaign_id, title: "x", session_id: ctx.session_id}
               })

      note =
        AtlasWeb.McpHelpers.ok!(ctx.gm_token, "create_note", %{
          input: %{campaign_id: ctx.campaign_id, title: "Ambush", session_id: ctx.session_id}
        })

      assert note["session_id"] == ctx.session_id

      # A player who may read the note still cannot change its session.
      assert %{"success" => true} = set_visibility(ctx.gm, note["id"], "everyone")

      assert {true, _} =
               AtlasWeb.McpHelpers.call(ctx.ann_token, "set_note_session", %{
                 id: note["id"],
                 input: %{session_id: nil}
               })

      # A freed note comes back without a session.
      freed =
        AtlasWeb.McpHelpers.ok!(ctx.gm_token, "set_note_session", %{
          id: note["id"],
          input: %{session_id: nil}
        })

      refute freed["session_id"]

      assert [%{"id" => id}] =
               AtlasWeb.McpHelpers.ok!(ctx.gm_token, "list_notes", %{
                 input: %{campaign_id: ctx.campaign_id}
               })

      assert id == note["id"]
    end
  end
end
