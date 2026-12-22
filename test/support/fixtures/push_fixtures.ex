defmodule PotokIde.PushFixtures do
  @moduledoc """
  Native push devices and an FCM stub for tests: every push request goes to
  the test process as `{:firebase_send_request, options}`, and `sent_message/0`
  reads the message it would have sent, in the device's language.
  """

  import ExUnit.Assertions, only: [assert_receive: 1]

  alias PotokIde.Accounts

  @doc """
  Sends every FCM request to the test process as
  `{:firebase_send_request, options}` instead of the network. The
  configuration is put back when the test ends.
  """
  def configure_firebase do
    test_pid = self()
    original = Application.get_env(:potok_ide, PotokIde.PushNotifications, [])

    ExUnit.Callbacks.on_exit(fn ->
      Application.put_env(:potok_ide, PotokIde.PushNotifications, original)
    end)

    Application.put_env(
      :potok_ide,
      PotokIde.PushNotifications,
      firebase_project_id: "potok-test",
      firebase_client_email: "notif-test@potok-test.iam.gserviceaccount.com",
      firebase_private_key: test_private_key(),
      request_fun: fn options ->
        case options[:url] do
          "https://oauth2.googleapis.com/token" ->
            {:ok, %Req.Response{status: 200, body: %{"access_token" => "test-access-token"}}}

          "https://fcm.googleapis.com/v1/projects/potok-test/messages:send" ->
            send(test_pid, {:firebase_send_request, options})
            {:ok, %Req.Response{status: 200, body: %{"name" => "projects/potok-test/messages/1"}}}
        end
      end
    )
  end

  @doc "The next FCM message sent to a device, as the app receives it."
  def sent_message do
    assert_receive {:firebase_send_request, request}
    request[:json].message
  end

  @doc "An FCM device of `account` in `locale` (nil: the language it saved)."
  def device!(account, locale, platform \\ :android) do
    {:ok, subscription} =
      Accounts.upsert_push_subscription(account, %{
        subscription_type: :fcm,
        device_platform: platform,
        device_token: "fcm-notif-#{System.unique_integer([:positive])}",
        user_agent: "ExUnit",
        locale: locale
      })

    subscription
  end

  # Made once: generating an RSA key takes long enough to notice in every test.
  defp test_private_key do
    case :persistent_term.get({__MODULE__, :private_key}, nil) do
      nil ->
        key =
          {:rsa, 2048, 65_537}
          |> :public_key.generate_key()
          |> then(&[:public_key.pem_entry_encode(:RSAPrivateKey, &1)])
          |> :public_key.pem_encode()
          |> IO.iodata_to_binary()

        :persistent_term.put({__MODULE__, :private_key}, key)
        key

      key ->
        key
    end
  end
end
