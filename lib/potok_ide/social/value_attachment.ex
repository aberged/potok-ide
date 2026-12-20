defmodule PotokIde.Social.ValueAttachment do
  @moduledoc """
  A file attached to a chat value. The bytes live in `PotokIde.Storage` under
  `storage_key`; the row keeps what the browser reported about the file.
  """

  use Ecto.Schema

  import Ecto.Changeset
  import Ecto.Query, only: [dynamic: 2]

  @max_filename_length 255
  @fallback_content_type "application/octet-stream"
  @content_type_format ~r{\A[\w.+-]+/[\w.+-]+\z}
  # Raster images, audio and video are the only files shown in place: the
  # browser plays them with its own viewer and they cannot run scripts.
  @image_types ~w(image/png image/jpeg image/gif image/webp image/avif)
  @video_types ~w(video/mp4 video/webm video/ogg video/quicktime)
  @audio_types ~w(audio/mpeg audio/mp3 audio/mp4 audio/x-m4a audio/aac audio/ogg audio/opus
                  audio/wav audio/x-wav audio/wave audio/webm audio/flac audio/x-flac)

  # What a file is to someone looking for it (`kind/1`). The lists are
  # disjoint; `text/csv` is a table, other `text/*` a document.
  @sheet_types ~w(text/csv application/vnd.ms-excel
                  application/vnd.openxmlformats-officedocument.spreadsheetml.sheet
                  application/vnd.oasis.opendocument.spreadsheet)
  @archive_types ~w(application/zip application/gzip application/x-7z-compressed
                    application/x-rar-compressed application/x-tar application/vnd.rar)
  @document_types ~w(application/pdf application/rtf application/msword
                     application/vnd.openxmlformats-officedocument.wordprocessingml.document
                     application/vnd.oasis.opendocument.text application/vnd.ms-powerpoint
                     application/vnd.openxmlformats-officedocument.presentationml.presentation
                     application/vnd.oasis.opendocument.presentation)
  @kinds [:image, :video, :audio, :document, :sheet, :archive, :other]

  schema "value_attachments" do
    field :storage_key, :string
    field :filename, :string
    field :content_type, :string
    field :byte_size, :integer
    # The name as the files tab's search compares it (`potok_fold/1`), kept by
    # Postgres.
    field :filename_folded, :string, load_in_query: false, writable: :never
    # The tags the viewing profile sees (`PotokIde.Tags.put_tags/3`): the
    # public ones and its own private ones.
    field :tags, {:array, :any}, virtual: true, default: []

    belongs_to :value, PotokIde.Social.Value
    belongs_to :group, PotokIde.Social.Group
    belongs_to :profile, PotokIde.Social.Profile

    timestamps(type: :utc_datetime, updated_at: false)
  end

  @doc """
  `value_id`, `group_id`, `profile_id` and `storage_key` are set on the struct
  by the caller, never cast. A browser sends "" as the type of a file it does
  not know, which is cleaned below rather than taken for a missing one.
  """
  def changeset(attachment, attrs) do
    attachment
    |> cast(attrs, [:filename, :content_type, :byte_size], empty_values: [])
    |> update_change(:filename, &clean_filename/1)
    |> update_change(:content_type, &clean_content_type/1)
    |> validate_required([:filename, :content_type, :byte_size, :storage_key])
    |> validate_number(:byte_size, greater_than_or_equal_to: 0)
    |> check_constraint(:byte_size, name: :value_attachments_byte_size_check)
    |> unique_constraint(:storage_key)
  end

  @doc """
  The file name without path separators, control characters or bidi
  overrides (which can disguise `evil.exe` as `exe.pdf`), cut to 255
  characters. Downloads use it as the suggested name.
  """
  def clean_filename(name) when is_binary(name) do
    name
    |> PotokIde.UTF8.replace_invalid()
    |> String.replace(~r/[\p{Cc}\x{202A}-\x{202E}\x{2066}-\x{2069}\/\\]/u, "_")
    |> String.trim()
    |> String.slice(0, @max_filename_length)
    |> case do
      "" -> "file"
      cleaned -> cleaned
    end
  end

  def clean_filename(_name), do: "file"

  @doc """
  A lowercase `type/subtype` without parameters, or `application/octet-stream`
  when the browser sent nothing usable.
  """
  def clean_content_type(type) when is_binary(type) do
    type =
      type
      |> String.split(";", parts: 2)
      |> hd()
      |> String.trim()
      |> String.downcase()

    if Regex.match?(@content_type_format, type), do: type, else: @fallback_content_type
  end

  def clean_content_type(_type), do: @fallback_content_type

  def image?(%__MODULE__{content_type: type}), do: type in @image_types
  def image?(type) when is_binary(type), do: type in @image_types
  def image?(_), do: false

  @doc "The picture types Potok shows in place."
  def image_types, do: @image_types

  @doc "The video types Potok plays in place."
  def video_types, do: @video_types

  @doc "The audio types Potok plays in place."
  def audio_types, do: @audio_types

  @doc "How the app previews the file: `:image`, `:video`, `:audio`, or `nil` (download only)."
  def media_kind(%__MODULE__{content_type: type}), do: media_kind(type)
  def media_kind(type) when type in @image_types, do: :image
  def media_kind(type) when type in @video_types, do: :video
  def media_kind(type) when type in @audio_types, do: :audio
  def media_kind(_type), do: nil

  def previewable?(attachment), do: media_kind(attachment) != nil

  @doc """
  What the file is to someone looking for it, by its type: `:image`,
  `:video`, `:audio`, `:document`, `:sheet`, `:archive` or `:other`. The Files
  tab narrows by it (`kind_condition/1`) and the file's icon shows it.
  """
  def kind(%__MODULE__{content_type: type}), do: kind(type)
  def kind("image/" <> _subtype), do: :image
  def kind("video/" <> _subtype), do: :video
  def kind("audio/" <> _subtype), do: :audio
  def kind(type) when type in @sheet_types, do: :sheet
  def kind(type) when type in @archive_types, do: :archive
  def kind(type) when type in @document_types, do: :document
  def kind("text/" <> _subtype), do: :document
  def kind(_type), do: :other

  def kinds, do: @kinds

  @doc """
  The types of a document (`kind/1` gives `:document`) that are never text:
  PDF, texts of Word or LibreOffice, presentations. An app keeps them among
  its own files (`AppFiles.prepare_document/4`), and they are only downloaded.
  """
  def document_types, do: @document_types

  @doc "The kind a client names (`\"image\"`), nil for any other text."
  def parse_kind(param) when is_binary(param),
    do: Enum.find(@kinds, &(Atom.to_string(&1) == param))

  def parse_kind(_param), do: nil

  @doc """
  `kind/1` as a condition on a query whose first binding is the attachment:
  the same rule, so a list of one kind holds the files with its icon.
  """
  def kind_condition(:image), do: dynamic([a], like(a.content_type, "image/%"))
  def kind_condition(:video), do: dynamic([a], like(a.content_type, "video/%"))
  def kind_condition(:audio), do: dynamic([a], like(a.content_type, "audio/%"))
  def kind_condition(:sheet), do: dynamic([a], a.content_type in ^@sheet_types)
  def kind_condition(:archive), do: dynamic([a], a.content_type in ^@archive_types)

  def kind_condition(:document) do
    dynamic(
      [a],
      a.content_type in ^@document_types or
        (like(a.content_type, "text/%") and a.content_type not in ^@sheet_types)
    )
  end

  def kind_condition(:other) do
    Enum.reduce(@kinds -- [:other], dynamic([], true), fn kind, condition ->
      dynamic([a], ^condition and not (^kind_condition(kind)))
    end)
  end
end
