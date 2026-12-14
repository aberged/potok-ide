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

  test "does not connect to an endpoint it refuses" do
    assert Endpoint.request(
             url: "http://127.0.0.1/latest/meta-data",
             body: "",
             headers: [],
             resolver: resolver([@public])
           ) == {:error, :invalid_endpoint}
  end
end
