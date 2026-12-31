defmodule Atlas.RichText.DocumentTest do
  use ExUnit.Case, async: true

  alias Atlas.RichText.Document
  import Atlas.Fixtures, only: [paragraph: 1]

  @image_id "0b0c7f0e-8d1d-4a43-9f5f-3f7d1f1e2a11"

  defp cast(value), do: Ash.Type.cast_input(Document, value, [])

  defp image do
    %{
      "id" => "i",
      "type" => "image",
      "props" => %{"url" => "atlas-image:#{@image_id}", "caption" => nil},
      "children" => []
    }
  end

  test "accepts blocks with nesting, links, styles, tables and images" do
    doc = [
      paragraph("hello"),
      %{
        "id" => "h",
        "type" => "heading",
        "props" => %{"level" => 2},
        "content" => [
          %{
            "type" => "link",
            "href" => "https://example.com",
            "content" => [%{"type" => "text", "text" => "x", "styles" => %{"bold" => true}}]
          }
        ],
        "children" => [paragraph("child")]
      },
      %{
        "id" => "t",
        "type" => "table",
        "props" => %{},
        "content" => %{
          "type" => "tableContent",
          "rows" => [%{"cells" => [[%{"type" => "text", "text" => "a", "styles" => %{}}]]}]
        },
        "children" => []
      },
      image()
    ]

    assert {:ok, ^doc} = cast(doc)
  end

  test "finds the stored image ID inside nested blocks" do
    assert Document.image_ids([%{paragraph("Parent") | "children" => [image()]}]) == [@image_id]
  end

  test "rejects structure the editor never produces" do
    bad = [
      {"not a list", %{"id" => "a"}},
      {"unknown block key", [Map.put(paragraph("x"), "html", "<b>")]},
      {"javascript link",
       [
         %{
           paragraph("x")
           | "content" => [%{"type" => "link", "href" => "javascript:alert(1)", "content" => []}]
         }
       ]},
      {"non-scalar props", [%{paragraph("x") | "props" => %{"a" => %{"b" => 1}}}]},
      {"unknown style",
       [
         %{
           paragraph("x")
           | "content" => [%{"type" => "text", "text" => "x", "styles" => %{"x" => true}}]
         }
       ]},
      {"url image",
       [%{"id" => "i", "type" => "image", "props" => %{"url" => "https://evil/x.png"}}]},
      {"mention", [%{paragraph("x") | "content" => [%{"type" => "mention", "props" => %{}}]}]}
    ]

    for {label, doc} <- bad do
      assert {:error, _} = cast(doc), label
    end
  end

  test "a style error identifies the nested inline text and suggests allowed styles" do
    nested = %{
      paragraph("outer")
      | "children" => [
          %{
            paragraph("inner")
            | "content" => [
                %{"type" => "text", "text" => "a", "styles" => %{}},
                %{"type" => "text", "text" => "b", "styles" => %{"shiny" => true}}
              ]
          }
        ]
    }

    assert {:error, message} = cast([paragraph("fine"), nested])

    for value <- ["blocks[1].children[0].content[1]", "shiny", "bold", "italic"] do
      assert message =~ value
    end
  end

  test "a block type error identifies the block and suggests allowed types" do
    assert {:error, message} = cast([%{paragraph("x") | "type" => "video"}])

    for value <- ["blocks[0]", "video", "paragraph", "heading"] do
      assert message =~ value
    end
  end

  test "rejects blocks nested beyond the allowed depth" do
    deep = Enum.reduce(1..9, paragraph("leaf"), &%{paragraph("n#{&1}") | "children" => [&2]})
    assert {:error, _} = cast([deep])
  end

  test "rejects a section larger than the storage limit" do
    big = [paragraph(String.duplicate("a", 1_000_001))]
    assert {:error, _} = cast(big)
  end

  describe "mentions" do
    @entry_id "0b0c7f0e-8d1d-4a43-9f5f-3f7d1f1e2a11"

    defp mention(props),
      do: [
        %{
          "id" => "p",
          "type" => "paragraph",
          "props" => %{},
          "content" => [%{"type" => "mention", "props" => props}],
          "children" => []
        }
      ]

    test "accepts a character, session or note by ID" do
      for kind <- ~w(character session note) do
        assert {:ok, _} = cast(mention(%{"kind" => kind, "id" => @entry_id}))
      end
    end

    test "rejects other kinds, bad IDs, a stored name and extra keys" do
      for props <- [
            %{"kind" => "campaign", "id" => @entry_id},
            %{"kind" => "note", "id" => "not-a-uuid"},
            %{"kind" => "note", "id" => ""},
            %{"kind" => "note"},
            %{"kind" => "note", "id" => @entry_id, "name" => "Secret"}
          ] do
        assert {:error, _} = cast(mention(props)), inspect(props)
      end
    end
  end
end
