defmodule Atlas.Images do
  use Ash.Domain,
    otp_app: :atlas,
    extensions: [AshTypescript.Rpc, AshAi]

  typescript_rpc do
    resource Atlas.Images.Image do
      rpc_action :get_image_url, :signed_url
    end
  end

  tools do
    tool :begin_image_upload, Atlas.Images.Image, :begin_upload,
      description: Atlas.Mcp.Guide.begin_image_upload()

    tool :get_image_upload, Atlas.Images.Image, :get_upload,
      description:
        "Check the upload_id from begin_image_upload. When status is ready, use its block with edit_blocks. After a lost transfer response, check status before you retry."

    tool :upload_image, Atlas.Images.Image, :upload_from_url,
      description:
        "Import an image that is already public at an HTTP(S) URL. For any local, attached, private, or generated file use begin_image_upload instead. Never publish a file to use this tool. Returns the Atlas image block."
  end

  resources do
    resource Atlas.Images.Image
  end
end
