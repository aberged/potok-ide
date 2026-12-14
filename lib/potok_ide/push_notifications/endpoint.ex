defmodule PotokIde.PushNotifications.Endpoint do
  @moduledoc """
  Sends a push request only to a public HTTPS endpoint.

  A push endpoint is registered by an account, so it is untrusted input: it
  must not make Potok's server connect to loopback, a private network, cloud
  metadata or another local service. The hostname is resolved before the
  request, every answer must be public, and the connection is pinned to the
  checked address. Redirects are not followed and both the response headers
  and body are bounded.

  The same rules as `PotokIde.LinkPreviews.HTTP`, but for a POST. The request
  itself must be HTTPS and must not follow a redirect; its response is read
  only far enough to learn the push service's status. The options are the ones
  `Req.post/1` reads: Web Push passes `:body` and `:headers`, FCM passes `:json`
  or `:form` with a bearer `:auth`.
  """

  alias PotokIde.LinkPreviews.HTTP

  @max_body_bytes 64 * 1024
  @max_header_bytes 64 * 1024
  @connect_timeout 3_000
  @receive_timeout 5_000

  @doc """
  `{:ok, %{uri: uri, address: address}}` for an endpoint Potok may contact, or
  `{:error, :invalid_endpoint}`. `:resolver` may replace DNS lookup in tests.
  """
  def validate(endpoint, opts \\ [])

  def validate(endpoint, opts) when is_binary(endpoint) do
    with {:ok, uri} <- parse_url(endpoint),
         {:ok, addresses} <- resolve(uri.host, opts),
         true <- addresses != [] and Enum.all?(addresses, &HTTP.public_address?/1) do
      {:ok, %{uri: uri, address: first_ipv4(addresses)}}
    else
      _invalid -> {:error, :invalid_endpoint}
    end
  end

  def validate(_endpoint, _opts), do: {:error, :invalid_endpoint}

  @doc """
  Runs a request whose options `Req.post/1` would accept: `:url`, and the
  request built by `PotokIde.PushNotifications.request_options/3` (`:body`
  with `:headers`) or by FCM (`:json` or `:form`, with `:auth`).
  """
  def request(opts) when is_list(opts) do
    endpoint = Keyword.fetch!(opts, :url)

    with {:ok, headers, body} <- request_parts(opts),
         {:ok, %{uri: uri, address: address}} <- validate(endpoint, opts),
         {:ok, conn} <- connect(uri, address),
         {:ok, conn, ref} <- request_on(conn, uri, headers, body) do
      response =
        receive_response(conn, ref, deadline(), %{
          status: nil,
          headers: [],
          header_bytes: 0,
          body: [],
          size: 0
        })

      Mint.HTTP.close(conn)
      response
    end
  end

  @doc """
  The headers and body that `opts` ask for, read as `Req.post/1` reads them:
  `:json` and `:form` are encoded with their content type, `:auth` becomes an
  `authorization` header, and `:body` with `:headers` is sent as it is.
  """
  def request_parts(opts) when is_list(opts) do
    with {:ok, auth} <- auth_header(opts) do
      headers = request_headers(opts) ++ auth

      cond do
        Keyword.has_key?(opts, :json) ->
          {:ok, [{"content-type", "application/json"} | headers],
           Jason.encode!(Keyword.fetch!(opts, :json))}

        Keyword.has_key?(opts, :form) ->
          {:ok, [{"content-type", "application/x-www-form-urlencoded"} | headers],
           URI.encode_query(Keyword.fetch!(opts, :form))}

        Keyword.has_key?(opts, :body) ->
          {:ok, headers, IO.iodata_to_binary(Keyword.fetch!(opts, :body))}

        true ->
          {:error, :invalid_request}
      end
    end
  end

  def request_parts(_opts), do: {:error, :invalid_request}

  defp auth_header(opts) do
    case Keyword.get(opts, :auth) do
      nil -> {:ok, []}
      {:bearer, token} when is_binary(token) -> {:ok, [{"authorization", "Bearer " <> token}]}
      _other -> {:error, :invalid_request}
    end
  end

  defp request_headers(opts) do
    case Keyword.get(opts, :headers) do
      nil -> []
      headers when is_map(headers) -> Enum.to_list(headers)
      headers when is_list(headers) -> Enum.map(headers, &header/1)
    end
  end

  defp header({name, value}), do: {to_string(name), to_string(value)}

  defp parse_url(endpoint) do
    case URI.new(endpoint) do
      {:ok, %URI{scheme: "https", host: host, port: port, userinfo: nil} = uri}
      when is_binary(host) and host != "" and port in [nil, 443] ->
        {:ok, uri}

      _uri ->
        {:error, :invalid_endpoint}
    end
  end

  defp resolve(host, opts) do
    charlist = String.to_charlist(host)

    case :inet.parse_address(charlist) do
      {:ok, address} ->
        {:ok, [address]}

      {:error, _not_an_ip} ->
        resolver = Keyword.get(opts, :resolver)
        resolve_host(resolver, host)
    end
  end

  defp resolve_host(resolver, host) when is_function(resolver, 1), do: normalize(resolver.(host))
  defp resolve_host(_resolver, host), do: normalize(HTTP.dns_lookup(host))

  defp normalize({:ok, [_ | _] = addresses}), do: {:ok, addresses}
  defp normalize(_none), do: {:error, :invalid_endpoint}

  defp first_ipv4(addresses), do: Enum.find(addresses, &(tuple_size(&1) == 4)) || hd(addresses)

  defp connect(uri, address) do
    Mint.HTTP.connect(:https, address, 443,
      hostname: uri.host,
      mode: :passive,
      protocols: [:http1],
      transport_opts: [timeout: @connect_timeout]
    )
  end

  defp request_on(conn, uri, headers, body) do
    target = (uri.path || "/") <> if(uri.query, do: "?" <> uri.query, else: "")

    case Mint.HTTP.request(conn, "POST", target, headers, body) do
      {:ok, conn, ref} ->
        {:ok, conn, ref}

      {:error, conn, error} ->
        Mint.HTTP.close(conn)
        {:error, error}
    end
  end

  defp receive_response(conn, ref, deadline, acc) do
    timeout = max(deadline - System.monotonic_time(:millisecond), 0)

    case Mint.HTTP.recv(conn, 0, timeout) do
      {:ok, conn, responses} ->
        case Enum.reduce_while(responses, {:cont, acc}, &collect(&1, &2, ref)) do
          {:cont, acc} -> receive_response(conn, ref, deadline, acc)
          {:done, acc} -> to_response(acc)
          {:error, error} -> {:error, error}
        end

      {:error, _conn, error, _responses} ->
        {:error, error}
    end
  end

  defp collect({:status, ref, status}, {:cont, acc}, ref),
    do: {:cont, {:cont, %{acc | status: status}}}

  defp collect({:headers, ref, headers}, {:cont, acc}, ref) do
    header_bytes =
      acc.header_bytes + Enum.sum(Enum.map(headers, fn {k, v} -> byte_size(k) + byte_size(v) end))

    if header_bytes > @max_header_bytes do
      {:halt, {:error, :response_too_large}}
    else
      {:cont, {:cont, %{acc | headers: acc.headers ++ headers, header_bytes: header_bytes}}}
    end
  end

  defp collect({:data, ref, data}, {:cont, acc}, ref) do
    acc = %{acc | body: [acc.body, data], size: acc.size + byte_size(data)}

    if acc.size >= @max_body_bytes,
      do: {:halt, {:done, acc}},
      else: {:cont, {:cont, acc}}
  end

  defp collect({:done, ref}, {:cont, acc}, ref), do: {:halt, {:done, acc}}
  defp collect({:error, ref, error}, _result, ref), do: {:halt, {:error, error}}
  defp collect(_response, result, _ref), do: {:cont, result}

  defp to_response(%{status: status} = acc) when is_integer(status) do
    {:ok,
     Req.Response.new(
       status: status,
       headers: acc.headers,
       body: IO.iodata_to_binary(acc.body)
     )}
  end

  defp to_response(_acc), do: {:error, :invalid_response}

  defp deadline, do: System.monotonic_time(:millisecond) + @receive_timeout
end
