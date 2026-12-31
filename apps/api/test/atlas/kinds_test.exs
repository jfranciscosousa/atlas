defmodule Atlas.KindsTest do
  use ExUnit.Case, async: true

  alias Atlas.Kinds

  test "the sections of every kind equal the sections its resource declares" do
    for kind <- Kinds.kinds() do
      resource = Kinds.resource(kind)

      assert Enum.sort(Kinds.sections(kind)) == Enum.sort(Atlas.RichText.sections(resource)),
             "#{kind} and #{inspect(resource)} disagree on sections"
    end
  end

  test "a name from a client never becomes a new atom" do
    assert Kinds.fetch("note") == {:ok, :note}

    unknown = "no_such_kind_#{System.unique_integer([:positive])}"
    assert Kinds.fetch(unknown) == :error
    assert_raise ArgumentError, fn -> String.to_existing_atom(unknown) end

    assert Kinds.fetch(nil) == :error
    assert Kinds.fetch(:no_such_kind) == :error
  end
end
