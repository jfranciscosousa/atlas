defmodule Atlas.RichText.Collab.PresenceTest do
  use ExUnit.Case, async: true

  alias Atlas.RichText.Collab.Presence

  @user %{
    id: "9f1c1d2e-0000-4000-8000-000000000001",
    display_name: "Ann",
    email: "ann@example.com"
  }

  test "accounts can use every colour in the presence palette" do
    accounts = [@user.id | Enum.map(1..200, &"user-#{&1}")]
    colors = MapSet.new(accounts, &Presence.color/1)
    assert colors == MapSet.new(Presence.palette())
  end

  test "the identity holds the name and colour, and nothing that names the account" do
    identity = Presence.identity(@user)
    assert %{"name" => "Ann", "color" => color, "key" => key} = identity
    assert color == Presence.color(@user.id)
    assert Map.keys(identity) |> Enum.sort() == ["color", "key", "name"]
    refute key =~ @user.id
    refute inspect(identity) =~ "example.com"
  end

  test "an account keeps its presence key and colour after a name change" do
    %{"key" => key, "color" => color} = Presence.identity(@user)

    assert %{"key" => ^key, "color" => ^color, "name" => "Anne"} =
             Presence.identity(%{@user | display_name: "Anne"})
  end

  test "accounts with the same name have different presence keys" do
    other = %{@user | id: "9f1c1d2e-0000-4000-8000-000000000002"}
    refute Presence.identity(other)["key"] == Presence.identity(@user)["key"]
  end

  test "a long or blank name is cut or replaced" do
    assert %{"name" => name} =
             Presence.identity(%{@user | display_name: String.duplicate("é", 90)})

    assert String.length(name) == 40
    assert %{"name" => "Someone"} = Presence.identity(%{@user | display_name: "   "})
  end

  test "a state holds the cursor only when there is one" do
    assert Presence.state(@user, nil) |> Map.keys() == ["user"]
    assert %{"cursor" => %{"a" => 1}} = Presence.state(@user, %{"a" => 1})
  end

  test "a channel may send 20 frames in a second, then a new second starts" do
    {window, accepted} =
      Enum.reduce(1..25, {{0, 0}, 0}, fn _, {window, accepted} ->
        case Presence.take(window, 500) do
          {:ok, window} -> {window, accepted + 1}
          :limit -> {window, accepted}
        end
      end)

    assert accepted == 20
    assert :limit = Presence.take(window, 999)
    assert {:ok, reopened} = Presence.take(window, 1_000)

    full =
      Enum.reduce(1..19, reopened, fn _, window ->
        assert {:ok, next} = Presence.take(window, 1_000)
        next
      end)

    assert :limit = Presence.take(full, 1_999)
  end
end
