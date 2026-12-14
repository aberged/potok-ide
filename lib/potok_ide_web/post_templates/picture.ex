defmodule PotokIdeWeb.PostTemplates.Picture do
  @moduledoc """
  The address of a chat file used as a picture or a video in a description.

  `/files/:id` asks for a session and membership, and a description is seen by
  more people than that: non-members of a public group, and everyone reading
  it inside an app's sandboxed frame, which sends no session. So the address is
  signed instead, and whoever got it from a description sees that one picture
  or video (the path stays `/pictures/`).

  A request that does carry a session is checked against the attachment's
  group as well (`AttachmentController.picture/2`), so a member who left loses
  a private picture even with its address. A guest or a sandboxed frame sends
  no session and keeps the signed address as the proof; that copy remains a
  bearer capability until its value or attachment is deleted.

  A document an app keeps (`AppFiles.prepare_document/4`, a site's minutes)
  has such an address too, and it is downloaded, never shown in place.

  The signature comes from `secret_key_base`, so changing that key breaks every
  address stored in a description.
  """

  use PotokIdeWeb, :verified_routes

  alias PotokIde.Social.ValueAttachment
  alias PotokIdeWeb.Endpoint

  @salt "description picture"

  @doc """
  A full address, not a path: FeedCreator only lets through addresses on the
  web, so a description saved there keeps the picture.
  """
  def address(%ValueAttachment{id: id}) do
    url(~p"/pictures/#{Phoenix.Token.sign(Endpoint, @salt, id)}")
  end

  @doc "The id of the file an address' token stands for."
  def verify(token), do: Phoenix.Token.verify(Endpoint, @salt, token, max_age: :infinity)
end
