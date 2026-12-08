defmodule Atlas.Images.Uploads do
  @moduledoc """
  Accepts an image. Authorization comes first, so an unauthorized caller never costs
  image-processing time or storage.
  """

  alias Atlas.Images.{Image, Processor}

  @spec upload_image(Atlas.Accounts.User.t(), Path.t()) ::
          {:ok, Image.t()}
          | {:error, :not_found | :storage_failed | :record_failed | Processor.error()}
  def upload_image(actor, path) do
    with true <- Ash.can?({Image, :create}, actor) || {:error, :not_found},
         :ok <- check_size(path),
         {:ok, bytes} <- read(path),
         {:ok, processed} <- Processor.process(bytes) do
      store(actor, processed)
    end
  end

  defp read(path) do
    case File.read(path) do
      {:ok, bytes} -> {:ok, bytes}
      {:error, _} -> {:error, :unreadable}
    end
  end

  defp store(actor, processed) do
    key = "images/#{Ecto.UUID.generate()}.webp"

    case Atlas.Storage.put(key, processed.webp, "image/webp") do
      :ok -> create_record(actor, key, processed)
      {:error, _} -> {:error, :storage_failed}
    end
  end

  defp create_record(actor, key, processed) do
    attrs = %{
      storage_key: key,
      byte_size: byte_size(processed.webp),
      width: processed.width,
      height: processed.height,
      animated: processed.animated?
    }

    case Ash.create(Image, attrs, actor: actor) do
      {:ok, image} ->
        {:ok, image}

      {:error, _} ->
        Atlas.Storage.delete(key)
        {:error, :record_failed}
    end
  end

  def result(image) do
    %{
      id: image.id,
      width: image.width,
      height: image.height,
      animated: image.animated,
      block: %{type: "image", props: %{url: "atlas-image:#{image.id}"}}
    }
  end

  defp check_size(path) do
    case File.stat(path) do
      {:ok, %{size: 0}} ->
        {:error, :unsupported_type}

      {:ok, %{size: size}} ->
        if size <= Processor.max_bytes(), do: :ok, else: {:error, :too_large}

      _ ->
        {:error, :unreadable}
    end
  end
end
