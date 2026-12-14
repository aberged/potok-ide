defmodule PotokIde.PushNotifications.EndpointTest do
  use ExUnit.Case, async: true

  alias PotokIde.PushNotifications.Endpoint

  @public {93, 184, 215, 14}
  @private {127, 0, 0, 1}

  defp resolver(addresses), do: fn _host -> {:ok, addresses} end

  test "accepts a public HTTPS endpoint" do
    assert {:ok, %{uri: %URI{host: "push.example"}, address: @public}} =
             Endpoint.validate("https://push.example/send/1",
               resolver: resolver([@public])
             )
  end

  test "accepts a literal public address" do
    assert {:ok, %{address: @public}} =
             Endpoint.validate("https://93.184.215.14/send", resolver: resolver([@public]))
  end

  test "accepts an IPv6 literal with the public address" do
    address = {0x2606, 0x4700, 0, 0, 0, 0, 0, 0x1111}

    assert {:ok, %{address: ^address}} =
             Endpoint.validate("https://[2606:4700::1111]/send", resolver: resolver([address]))
  end

  test "refuses anything but HTTPS on the default port without user info" do
    for endpoint <- [
          "http://push.example/send",
          "https://push.example:8443/send",
          "https://user:pass@push.example/send",
          "not-a-url"
        ] do
      assert Endpoint.validate(endpoint, resolver: resolver([@public])) ==
               {:error, :invalid_endpoint}
    end
  end

  test "refuses private, loopback and mixed answers" do
    for addresses <- [
          [@private],
          [{10, 0, 0, 1}],
          [{169, 254, 169, 254}],
          [{0, 0, 0, 0, 0, 0, 0, 1}],
          [{0xFDAA, 0, 0, 0, 0, 0, 0, 1}],
          [@public, @private]
        ] do
      assert Endpoint.validate("https://push.example/send", resolver: resolver(addresses)) ==
               {:error, :invalid_endpoint}
    end
  end

  test "refuses a host whose name does not resolve" do
    assert Endpoint.validate("https://push.example/send", resolver: resolver([])) ==
             {:error, :invalid_endpoint}
  end

  test "builds the JSON body and the bearer header FCM sends" do
    assert {:ok, headers, body} =
             Endpoint.request_parts(
               url: "https://fcm.googleapis.com/v1/projects/potok-test/messages:send",
               auth: {:bearer, "test-access-token"},
               json: %{message: %{token: "device-token", data: %{kind: "message"}}}
             )

    assert {"content-type", "application/json"} in headers
    assert {"authorization", "Bearer test-access-token"} in headers

    assert Jason.decode!(body) == %{
             "message" => %{"token" => "device-token", "data" => %{"kind" => "message"}}
           }
  end

  test "builds the form of FCM's token request" do
    assert {:ok, headers, body} =
             Endpoint.request_parts(
               url: "https://oauth2.googleapis.com/token",
               form: [
                 grant_type: "urn:ietf:params:oauth:grant-type:jwt-bearer",
                 assertion: "header.claims.signature"
               ]
             )

    assert {"content-type", "application/x-www-form-urlencoded"} in headers

    assert URI.decode_query(body) == %{
             "grant_type" => "urn:ietf:params:oauth:grant-type:jwt-bearer",
             "assertion" => "header.claims.signature"
           }
  end

  test "keeps the encrypted body and the headers of a Web Push request" do
    assert {:ok, headers, body} =
             Endpoint.request_parts(
               url: "https://push.example/send/1",
               headers: [{"TTL", "60"}, {"Urgency", "high"}],
               body: "ciphertext"
             )

    assert headers == [{"TTL", "60"}, {"Urgency", "high"}]
    assert body == "ciphertext"
  end

  test "takes the headers as a map, as Web Push builds them" do
    assert {:ok, headers, _body} =
             Endpoint.request_parts(
               url: "https://push.example/send/1",
               headers: %{"TTL" => "60"},
               body: ""
             )

    assert headers == [{"TTL", "60"}]
  end

  test "refuses options without a body, a JSON or a form, or with another auth" do
    assert Endpoint.request_parts(url: "https://push.example/send") == {:error, :invalid_request}

    assert Endpoint.request_parts(
             url: "https://push.example/send",
             auth: {:basic, "user", "pass"},
             body: ""
           ) == {:error, :invalid_request}
  end

  test "an FCM-shaped request refuses a private address instead of raising" do
    assert Endpoint.request(
             url: "https://fcm.googleapis.com/v1/projects/potok-test/messages:send",
             auth: {:bearer, "test-access-token"},
             json: %{},
             resolver: resolver([@private])
           ) == {:error, :invalid_endpoint}
  end

  test "does not connect to an endpoint it refuses" do
    assert Endpoint.request(
             url: "http://127.0.0.1/latest/meta-data",
             body: "",
             headers: [],
             resolver: resolver([@public])
           ) == {:error, :invalid_endpoint}
  end
end
