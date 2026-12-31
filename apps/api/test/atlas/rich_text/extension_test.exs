defmodule Atlas.RichText.ExtensionTest do
  use Atlas.DataCase, async: true

  import Atlas.Fixtures

  alias Atlas.Campaigns.Campaign

  setup do
    gm = user()
    %{gm: gm, campaign: campaign(gm)}
  end

  test "a GM saves each section with its own JSON, schema version and revision", ctx do
    description = [paragraph("The keep")]
    rewards = [paragraph("Silver key")]

    saved =
      save_section!(Campaign, ctx.campaign.id, :description, description, ctx.gm, revision: 0)

    assert %{
             description_json: ^description,
             description_schema_version: 1,
             description_revision: 1
           } = saved

    assert saved.progress_rewards_revision == 0

    assert %{
             description_json: ^description,
             description_revision: 1,
             progress_rewards_json: ^rewards,
             progress_rewards_schema_version: 1,
             progress_rewards_revision: 1
           } =
             save_section!(Campaign, ctx.campaign.id, :progress_rewards, rewards, ctx.gm,
               revision: 0
             )
  end

  test "saving a section cannot overwrite the campaign name or set stored fields directly", ctx do
    params = %{json: [paragraph("The keep")], schema_version: 1, expected_revision: 0}

    for action <- [:save_description, :save_progress_rewards],
        {field, value} <- [
          name: "Renamed",
          description_json: [],
          description_schema_version: 2,
          description_revision: 99,
          progress_rewards_json: [],
          progress_rewards_schema_version: 2,
          progress_rewards_revision: 99
        ] do
      assert {:error, %Ash.Error.Invalid{}} =
               Ash.update(ctx.campaign, Map.put(params, field, value),
                 action: action,
                 actor: ctx.gm
               )
    end
  end

  test "a section cannot overwrite an existing attribute" do
    error =
      assert_raise Spark.Error.DslError, fn ->
        Code.compile_string("""
        defmodule Atlas.RichText.ExtensionTest.Clash do
          use Ash.Resource, domain: nil, extensions: [Atlas.RichText]

          attributes do
            uuid_primary_key :id
            attribute :notes_revision, :integer, public?: true
          end

          rich_text do
            section :notes
          end
        end
        """)
      end

    assert error.path == [:rich_text, :section, :notes]
  end
end
