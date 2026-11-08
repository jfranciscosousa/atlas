defmodule Atlas.Documents do
  @moduledoc "Server-held state of the documents that people edit together."
  use Ash.Domain,
    otp_app: :atlas,
    extensions: [AshTypescript.Rpc, AshAi]

  typescript_rpc do
    resource Atlas.Documents.Doc do
      rpc_action :list_checkpoints, :list_checkpoints
      rpc_action :read_checkpoint, :read_checkpoint
      rpc_action :restore_checkpoint, :restore_checkpoint
    end
  end

  tools do
    tool :edit_blocks, Atlas.Documents.Doc, :edit_blocks,
      description: Atlas.Mcp.Guide.edit_blocks()

    tool :read_blocks, Atlas.Documents.Doc, :read_blocks,
      description: Atlas.Mcp.Guide.read_blocks()

    tool :list_checkpoints, Atlas.Documents.Doc, :list_checkpoints,
      description: Atlas.Mcp.Guide.list_checkpoints()

    tool :read_checkpoint, Atlas.Documents.Doc, :read_checkpoint,
      description: Atlas.Mcp.Guide.read_checkpoint()

    tool :restore_checkpoint, Atlas.Documents.Doc, :restore_checkpoint,
      description: Atlas.Mcp.Guide.restore_checkpoint()

    tool :get_many, Atlas.Documents.Doc, :get_many, description: Atlas.Mcp.Guide.get_many()

    tool :read_blocks_many, Atlas.Documents.Doc, :read_blocks_many,
      description: Atlas.Mcp.Guide.read_blocks_many()

    tool :edit_blocks_many, Atlas.Documents.Doc, :edit_blocks_many,
      description: Atlas.Mcp.Guide.edit_blocks_many()
  end

  resources do
    resource Atlas.Documents.Doc
    resource Atlas.Documents.Checkpoint
  end
end
