defmodule Atlas.Content do
  use Ash.Domain,
    otp_app: :atlas,
    extensions: [AshTypescript.Rpc, AshAi]

  typescript_rpc do
    resource Atlas.Search.Request do
      rpc_action :search, :search
    end

    resource Atlas.Content.Note do
      rpc_action :list_notes, :list
      rpc_action :get_note, :read, get_by: [:id]
      rpc_action :create_note, :create
      rpc_action :rename_note, :rename
      rpc_action :archive_note, :archive
      rpc_action :restore_note, :restore
      rpc_action :set_note_visibility, :set_visibility
      rpc_action :set_note_session, :set_session
    end

    resource Atlas.Content.Skill do
      rpc_action :list_skills, :list
      rpc_action :get_skill, :read, get_by: [:id]
      rpc_action :create_skill, :create
      rpc_action :update_skill, :update
      rpc_action :archive_skill, :archive
      rpc_action :restore_skill, :restore
    end

    resource Atlas.Content.Entry do
      rpc_action :list_entries, :list
      rpc_action :get_entry, :read, get_by: [:id]
      rpc_action :create_entry, :create
      rpc_action :rename_entry, :rename
      rpc_action :set_entry_hidden, :set_hidden
      rpc_action :archive_entry, :archive
      rpc_action :restore_entry, :restore
    end
  end

  tools do
    tool :search, Atlas.Search.Request, :search,
      description: """
      Search the names and readable text of the kinds below. Omit campaign_id to search all campaigns you may read, or set it to narrow the search.
      Matching ignores case, accents and punctuation. It accepts one edit for query words of
      4–7 characters and two for longer words. Every query word must match the title together
      with one section. Exact matches rank first. Hidden entries and sections are never searched.
      Mentions use only names you may read; images use their name and caption, not image pixels.
      Each hit includes kind, id, title, archived, campaign_id, campaign_name and matching sections with
      block ids and snippets, and the audience of each matching section. A player_log hit also has session_id.
      Verify snippets with read_blocks_many. To trace connections, pass selected kind/id pairs to get_many
      with graph: true. For possible incoming mentions, search the current name and verify the target ID. #{Atlas.Mcp.Guide.audience_reminder()} kinds filters entry types
      (#{Enum.join(Atlas.Kinds.names(), ", ")}). limit defaults to 20, at most 50.
      offset skips that many hits of the ranked list, to read the next page.
      more is true when hits remain after limit and offset. Archived notes and world entries are searched like the others: archived is true for them. Set the archived argument to true to find only archived notes and world entries, or to false to find only active ones. Archived skills are excluded.
      A skill hit has no campaign_id and no campaign_name: skills are global and private to you.
      """

    tool :create_note, Atlas.Content.Note, :create,
      description:
        "Create an empty note in a campaign. It starts visible to you and the GM. Use edit_blocks for the body. Give session_id to make it a session note: a note of one session, kept out of the lists of notes. Only the GM may."

    tool :rename_note, Atlas.Content.Note, :rename, description: "Change the title of a note."

    tool :archive_note, Atlas.Content.Note, :archive,
      description: "Archive a note. Notes are never deleted."

    tool :restore_note, Atlas.Content.Note, :restore, description: "Restore an archived note."

    tool :set_note_visibility, Atlas.Content.Note, :set_visibility,
      description:
        "Set who reads a note: only_me (the owner alone), me_and_gm (the owner and the GM), character (also the player of the linked character, give character_id), or everyone (every member). A wider level publishes the body to more people at once: read the body first, and widen it only when the user asked you to."

    tool :set_note_session, Atlas.Content.Note, :set_session,
      description:
        "Make a note a session note of one session (give session_id), move it to another session, or free it (session_id null). You must include session_id; omitting it is an error. A session note stays out of the lists of notes. Only the GM may, and only for a note that the GM owns. Its visibility does not change."

    tool :list_notes, Atlas.Content.Note, :list,
      select: [:id, :title, :visibility, :session_id],
      load: [:character_name, :session_number],
      description:
        "List the active notes of a campaign that you can read, who may read each, and the linked character. Session notes are left out. Set session_id to list the notes of one session, or include_session_notes to list them with the others."

    tool :get_note, Atlas.Content.Note, :describe,
      description:
        "Read a note: its title, state, session (session_id, session_number) and body as blocks (see edit_blocks), with the revision and the audience of the body (body_audience). #{Atlas.Mcp.Guide.audience_reminder()}"

    tool :list_skills, Atlas.Content.Skill, :list,
      select: [:id, :name, :description],
      description: Atlas.Mcp.Guide.list_skills()

    tool :get_skill, Atlas.Content.Skill, :describe, description: Atlas.Mcp.Guide.get_skill()

    tool :create_skill, Atlas.Content.Skill, :create,
      description:
        "Create a skill: a procedure that the GM's agents follow. Give a name and a description that says when to use it. It starts with an empty body: write it with edit_blocks (kind skill, section body). Only a GM may."

    tool :update_skill, Atlas.Content.Skill, :update,
      description:
        "Change the name or the description of a skill. The description must say when to use the skill."

    tool :archive_skill, Atlas.Content.Skill, :archive,
      description: "Archive a skill. Agents stop seeing it. Skills are never deleted."

    tool :restore_skill, Atlas.Content.Skill, :restore, description: "Restore an archived skill."

    tool :list_entries, Atlas.Content.Entry, :list,
      select: [:id, :kind, :name, :hidden, :inserted_at, :edited_at],
      load: [:last_session_number],
      description: Atlas.Mcp.Guide.list_entries()

    tool :get_entry, Atlas.Content.Entry, :describe, description: Atlas.Mcp.Guide.get_entry()

    tool :create_entry, Atlas.Content.Entry, :create, description: Atlas.Mcp.Guide.create_entry()

    tool :rename_entry, Atlas.Content.Entry, :rename,
      description: "Rename an entry. Only the GM may."

    tool :set_entry_hidden, Atlas.Content.Entry, :set_hidden,
      description:
        "Show an entry to the players (hidden false) or hide it from them (hidden true). Only the GM may. A hidden entry is invisible to players everywhere: lists, search and mentions. #{Atlas.Mcp.Guide.show_warning()}"

    tool :archive_entry, Atlas.Content.Entry, :archive,
      description: "Archive an entry. Entries are never deleted. Only the GM may."

    tool :restore_entry, Atlas.Content.Entry, :restore,
      description: "Restore an archived entry. Only the GM may."

    tool :set_entries_hidden, Atlas.Content.Entry, :set_hidden_many,
      description: Atlas.Mcp.Guide.set_entries_hidden()

    tool :archive_entries, Atlas.Content.Entry, :archive_many,
      description: Atlas.Mcp.Guide.archive_entries()

    tool :restore_entries, Atlas.Content.Entry, :restore_many,
      description: Atlas.Mcp.Guide.restore_entries()
  end

  resources do
    resource Atlas.Search.Request
    resource Atlas.Content.Note
    resource Atlas.Content.Skill
    resource Atlas.Content.Entry
  end
end
