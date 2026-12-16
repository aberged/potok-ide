defmodule PotokIdeWeb.AppFrameKey do
  @moduledoc """
  The key an app's frame shows the page it stands in, so that the page knows
  the document it put there itself from any other that may come to stand in the
  same frame (`Components.app_frame/1`, `app_bridge.js`).

  It is worked out and kept nowhere: the same for one viewer, group and app,
  also after the page connects again, as a new one would be a new document and
  load the app anew. It opens nothing by itself. What an app may do, the server
  asks of the viewer with every call (`GroupLive.Show.AppApi`).
  """

  @salt "app frame"

  @type viewer :: {:profile, integer()} | {:guest, String.t() | nil}

  @doc "The key for `viewer` at the app `app_id` (`AppApi.app_id/1`) of the group."
  @spec sign(viewer(), integer(), String.t()) :: String.t()
  def sign({kind, who}, group_id, app_id) when kind in [:profile, :guest] do
    PotokIdeWeb.Endpoint.config(:secret_key_base)
    |> Plug.Crypto.KeyGenerator.generate(@salt, cache: Plug.Crypto.Keys)
    |> then(&:crypto.mac(:hmac, :sha256, &1, "#{kind}|#{who}|#{group_id}|#{app_id}"))
    |> binary_part(0, 18)
    |> Base.url_encode64(padding: false)
  end
end
