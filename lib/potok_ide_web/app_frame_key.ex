defmodule PotokIdeWeb.AppFrameKey do
  @moduledoc """
  The key an app's frame shows the page it stands in, so that the page knows
  the document it put there itself from any other that may come to stand in the
  same frame (`Components.app_frame/1`, `app_bridge.js`).

  It is worked out and kept nowhere: the same for one viewer, group, app and the
  app's code, also after the page connects again, as a new one would be a new
  document and load the app anew. Its two parts, `<place>.<document>`, tell the
  app's place from its code. The hook sends the key along with every call, so
  the server knows a document whose code has since been changed, and trusts it
  with no more than anyone's app (`GroupLive.Show.AppApi`). A key opens nothing
  by itself: what an app may do, the server asks of the viewer every time.
  """

  @salt "app frame"

  @type viewer :: {:profile, integer()} | {:guest, String.t() | nil}

  @doc "The key for `viewer` at the app `app_id` (`AppApi.app_id/1`) of the group, with the code `html`."
  @spec sign(viewer(), integer(), String.t(), String.t()) :: String.t()
  def sign({kind, who}, group_id, app_id, html) when kind in [:profile, :guest] do
    place = "#{kind}|#{who}|#{group_id}|#{app_id}"

    mac(place) <> "." <> mac([place, "|", :crypto.hash(:sha256, html)])
  end

  defp mac(data) do
    PotokIdeWeb.Endpoint.config(:secret_key_base)
    |> Plug.Crypto.KeyGenerator.generate(@salt, cache: Plug.Crypto.Keys)
    |> then(&:crypto.mac(:hmac, :sha256, &1, data))
    |> binary_part(0, 18)
    |> Base.url_encode64(padding: false)
  end
end
