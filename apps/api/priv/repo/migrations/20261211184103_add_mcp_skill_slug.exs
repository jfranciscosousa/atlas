defmodule Atlas.Repo.Migrations.AddMcpSkillSlug do
  @moduledoc false

  use Ecto.Migration

  def up do
    alter table(:skills) do
      add :mcp_slug, :text
    end

    flush()

    execute("""
    UPDATE skills
    SET mcp_slug = COALESCE(
      NULLIF(trim(both '-' from left(lower(regexp_replace(name COLLATE "C", '[^a-zA-Z0-9]+', '-', 'g')), 31)), ''),
      'skill'
    )
    """)

    alter table(:skills) do
      modify :mcp_slug, :text, null: false
    end
  end

  def down do
    alter table(:skills) do
      remove :mcp_slug
    end
  end
end
