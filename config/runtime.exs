import Config

# config/runtime.exs is executed for all environments, including
# during releases. It is executed after compilation and before the
# system starts, so it is typically used to load production configuration
# and secrets from environment variables or elsewhere. Do not define
# any compile-time configuration in here, as it won't be applied.
# The block below contains prod specific runtime configuration.

# ## Using releases
#
# If you use `mix release`, you need to explicitly enable the server
# by passing the PHX_SERVER=true when you start it:
#
#     PHX_SERVER=true bin/potok_ide start
#
# Alternatively, you can use `mix phx.gen.release` to generate a `bin/server`
# script that automatically sets the env var above.
if System.get_env("PHX_SERVER") do
  config :potok_ide, PotokIdeWeb.Endpoint, server: true
end

config :potok_ide, PotokIdeWeb.Endpoint,
  http: [port: String.to_integer(System.get_env("PORT", "4000"))]

bootstrap_account_email =
  case System.get_env("BOOTSTRAP_ACCOUNT_EMAIL") do
    value when is_binary(value) ->
      trimmed_value = String.trim(value)

      if trimmed_value != "" do
        trimmed_value
      end

    _value ->
      nil
  end

bootstrap_account_password =
  case System.get_env("BOOTSTRAP_ACCOUNT_PASSWORD") do
    value when is_binary(value) ->
      if String.trim(value) != "" do
        value
      end

    _value ->
      nil
  end

config :potok_ide, :bootstrap_account,
  email: bootstrap_account_email,
  password: bootstrap_account_password

parse_env_list = fn
  nil ->
    nil

  value ->
    value
    |> String.split(~r/[\r\n,]+/, trim: true)
    |> Enum.map(&String.trim/1)
    |> Enum.reject(&(&1 == ""))
end

# What Potok costs on Fly (`/troskovi`): a read-only token
# (`fly tokens create readonly <org>`), the apps whose machines count (this
# one by default), the organization of Fly's metrics and the database's plan.
# Operators, by the emails of their accounts, copy Fly's invoices there.
if config_env() != :test do
  config :potok_ide, PotokIde.HostingCosts,
    token: System.get_env("FLY_COSTS_TOKEN"),
    apps:
      parse_env_list.(System.get_env("FLY_COSTS_APPS")) ||
        List.wrap(System.get_env("FLY_APP_NAME")),
    org: System.get_env("FLY_COSTS_ORG") || "personal",
    postgres_plan: System.get_env("FLY_COSTS_POSTGRES_PLAN") || "basic"

  config :potok_ide, :operator_emails, parse_env_list.(System.get_env("OPERATOR_EMAILS")) || []
end

android_app_links = Application.get_env(:potok_ide, :android_app_links, [])

android_app_links =
  android_app_links
  |> Keyword.put(
    :package_name,
    System.get_env("ANDROID_APP_LINK_PACKAGE") ||
      Keyword.get(android_app_links, :package_name, "rs.potok.ide")
  )
  |> then(fn config ->
    case parse_env_list.(System.get_env("ANDROID_APP_LINK_SHA256_CERT_FINGERPRINTS")) do
      nil -> config
      fingerprints -> Keyword.put(config, :sha256_cert_fingerprints, fingerprints)
    end
  end)

config :potok_ide, :android_app_links, android_app_links

ios_app_links = Application.get_env(:potok_ide, :ios_app_links, [])

ios_app_links =
  ios_app_links
  |> Keyword.put(
    :bundle_id,
    System.get_env("IOS_APP_LINK_BUNDLE_ID") ||
      Keyword.get(ios_app_links, :bundle_id, "rs.potok.ide")
  )
  |> then(fn config ->
    case System.get_env("IOS_APP_LINK_APP_ID") do
      value when is_binary(value) and value != "" ->
        Keyword.put(config, :app_id, String.trim(value))

      _value ->
        config
    end
  end)
  |> then(fn config ->
    case System.get_env("IOS_APP_LINK_TEAM_ID") do
      value when is_binary(value) and value != "" ->
        Keyword.put(config, :team_id, String.trim(value))

      _value ->
        config
    end
  end)
  |> then(fn config ->
    case parse_env_list.(System.get_env("IOS_APP_LINK_PATHS")) do
      nil -> config
      paths -> Keyword.put(config, :paths, paths)
    end
  end)

config :potok_ide, :ios_app_links, ios_app_links

web_push_vapid_subject = System.get_env("WEB_PUSH_VAPID_SUBJECT")
web_push_vapid_public_key = System.get_env("WEB_PUSH_VAPID_PUBLIC_KEY")
web_push_vapid_private_key = System.get_env("WEB_PUSH_VAPID_PRIVATE_KEY")
firebase_service_account_json = System.get_env("FIREBASE_SERVICE_ACCOUNT_JSON")
firebase_project_id = System.get_env("FIREBASE_PROJECT_ID")
firebase_client_email = System.get_env("FIREBASE_CLIENT_EMAIL")
firebase_private_key = System.get_env("FIREBASE_PRIVATE_KEY")

if Enum.all?(
     [web_push_vapid_subject, web_push_vapid_public_key, web_push_vapid_private_key],
     &(is_binary(&1) and String.trim(&1) != "")
   ) do
  config :potok_ide, PotokIde.PushNotifications,
    vapid_subject: web_push_vapid_subject,
    vapid_public_key: web_push_vapid_public_key,
    vapid_private_key: web_push_vapid_private_key
end

if (is_binary(firebase_service_account_json) and String.trim(firebase_service_account_json) != "") or
     Enum.all?([firebase_project_id, firebase_client_email, firebase_private_key], fn
       value when is_binary(value) -> String.trim(value) != ""
       _value -> false
     end) do
  firebase_push_config =
    [
      firebase_service_account_json: firebase_service_account_json,
      firebase_project_id: firebase_project_id,
      firebase_client_email: firebase_client_email,
      firebase_private_key: firebase_private_key,
      firebase_channel_id: System.get_env("FIREBASE_CHANNEL_ID") || "potok-default"
    ]
    |> then(fn config ->
      case System.get_env("FIREBASE_TOKEN_URL") do
        value when is_binary(value) ->
          if String.trim(value) != "" do
            Keyword.put(config, :firebase_token_url, value)
          else
            config
          end

        _value ->
          config
      end
    end)

  config :potok_ide, PotokIde.PushNotifications, firebase_push_config
end

# Attached files go to an S3-compatible bucket when one is configured.
# `fly storage create` (Tigris) sets BUCKET_NAME, AWS_ACCESS_KEY_ID,
# AWS_SECRET_ACCESS_KEY, AWS_ENDPOINT_URL_S3 and AWS_REGION as app secrets.
if config_env() != :test do
  case System.get_env("BUCKET_NAME") do
    bucket when is_binary(bucket) and bucket != "" ->
      config :potok_ide, PotokIde.Storage,
        adapter: PotokIde.Storage.S3,
        bucket: bucket,
        endpoint: System.get_env("AWS_ENDPOINT_URL_S3") || "https://fly.storage.tigris.dev",
        region: System.get_env("AWS_REGION") || "auto",
        access_key_id:
          System.get_env("AWS_ACCESS_KEY_ID") ||
            raise("environment variable AWS_ACCESS_KEY_ID is missing"),
        secret_access_key:
          System.get_env("AWS_SECRET_ACCESS_KEY") ||
            raise("environment variable AWS_SECRET_ACCESS_KEY is missing"),
        virtual_host: System.get_env("S3_VIRTUAL_HOST") in ~w(true 1)

    _bucket ->
      :ok
  end

  attachment_limits =
    [
      max_file_size:
        with value when is_binary(value) <- System.get_env("ATTACHMENT_MAX_FILE_SIZE_MB"),
             {megabytes, ""} when megabytes > 0 <- Integer.parse(String.trim(value)) do
          megabytes * 1_000_000
        else
          _ -> nil
        end,
      max_files:
        with value when is_binary(value) <- System.get_env("ATTACHMENT_MAX_FILES"),
             {count, ""} when count > 0 <- Integer.parse(String.trim(value)) do
          count
        else
          _ -> nil
        end
    ]
    |> Enum.reject(fn {_key, value} -> is_nil(value) end)

  if attachment_limits != [] do
    config :potok_ide, PotokIde.Storage, attachment_limits
  end
end

# In development the metrics port opens only when asked for.
if config_env() == :dev and System.get_env("METRICS_PORT") do
  config :potok_ide, :metrics_port, String.to_integer(System.get_env("METRICS_PORT"))
end

if config_env() == :prod do
  present? = fn
    value when is_binary(value) -> String.trim(value) != ""
    _ -> false
  end

  database_url =
    System.get_env("DATABASE_URL") ||
      raise """
      environment variable DATABASE_URL is missing.
      For example: ecto://USER:PASS@HOST/DATABASE
      """

  maybe_ipv6 = if System.get_env("ECTO_IPV6") in ~w(true 1), do: [:inet6], else: []

  env_integer = fn name, default ->
    value = System.get_env(name)
    if present?.(value), do: String.to_integer(String.trim(value)), else: default
  end

  config :potok_ide, PotokIde.Repo,
    # ssl: true,
    url: database_url,
    pool_size: String.to_integer(System.get_env("POOL_SIZE") || "10"),
    # For machines with several cores, consider starting multiple pools of `pool_size`
    # pool_count: 4,
    # Fly Managed Postgres has PgBouncer in front of the database. In its
    # transaction mode, which lets many machines share the database's few
    # connections, the next statement may run on another server connection,
    # so none is prepared under a name; connections are renewed every 9-10
    # minutes, staggered, before the pooler drops them (docs.fly.io/mpg).
    # Both work in session mode too. Migrations go past the pooler
    # (`rel/overlays/bin/migrate`).
    prepare: :unnamed,
    max_lifetime: 540_000..600_000,
    # A Managed Postgres Developer cluster pauses after 15 minutes with no
    # client and wakes in 15 to 25 seconds, so a connection opened after an
    # outage may wait longer than Postgrex's 15 seconds. While the app runs it
    # holds connections, and the cluster stays awake.
    connect_timeout: 30_000,
    # JIT compiled queries cost more than they saved here (`TurnOffJit`). Those
    # settings live on the cluster, and a new one refuses to change them ("MPG
    # system roles cannot be modified"), so each connection asks for it off.
    # A pooled plan (Basic and up) rejects an unknown startup parameter: drop
    # this line if the app moves behind PgBouncer again.
    parameters: [jit: "off"],
    # How long a query waits for a free connection before the pool gives up on
    # it: once every wait of `queue_interval` is over `queue_target`, waits over
    # twice the target fail. Ecto's 50 ms / 1 s suit a database that is the
    # bottleneck. Here the shared CPU is: when it runs short, every query waits
    # in the run queue, and failing at 100 ms turned a wave of 300 people
    # entering one group within a minute into 240 500s and 480 crashed pages,
    # whose retries did the same work again. With 1 s / 5 s all 300 got in,
    # slower, with no errors (load_test on Fly's CPU baseline, 2026-11-28).
    queue_target: env_integer.("DB_QUEUE_TARGET_MS", 1000),
    queue_interval: env_integer.("DB_QUEUE_INTERVAL_MS", 5000),
    socket_options: maybe_ipv6

  # The secret key base is used to sign/encrypt cookies and other secrets.
  # A default value is used in config/dev.exs and config/test.exs but you
  # want to use a different value for prod and you most likely don't want
  # to check this value into version control, so we use an environment
  # variable instead.
  secret_key_base =
    System.get_env("SECRET_KEY_BASE") ||
      raise """
      environment variable SECRET_KEY_BASE is missing.
      You can generate one by calling: mix phx.gen.secret
      """

  host = System.get_env("PHX_HOST") || "example.com"

  config :potok_ide, :canonical_host, host

  config :potok_ide, :dns_cluster_query, System.get_env("DNS_CLUSTER_QUERY")

  # Metrics in Prometheus' text format on a port of their own, which Fly reads
  # over its private network (`[metrics]` in fly.toml) and no outside address
  # leads to (PotokIde.Application).
  config :potok_ide, :metrics_port, String.to_integer(System.get_env("METRICS_PORT") || "9091")

  # Fly's proxy names the client in `Fly-Client-IP`; elsewhere a client could
  # send that header itself, so it is only read on Fly.
  config :potok_ide,
         :client_ip_header,
         if(System.get_env("FLY_APP_NAME"), do: "fly-client-ip")

  config :potok_ide, PotokIdeWeb.Endpoint,
    url: [host: host, port: 443, scheme: "https"],
    http: [
      # Enable IPv6 and bind on all interfaces.
      # Set it to  {0, 0, 0, 0, 0, 0, 0, 1} for local network only access.
      # See the documentation on https://hexdocs.pm/bandit/Bandit.html#t:options/0
      # for details about using IPv6 vs IPv4 and loopback vs public addresses.
      ip: {0, 0, 0, 0, 0, 0, 0, 0}
    ],
    secret_key_base: secret_key_base

  # ## SSL Support
  #
  # To get SSL working, you will need to add the `https` key
  # to your endpoint configuration:
  #
  #     config :potok_ide, PotokIdeWeb.Endpoint,
  #       https: [
  #         ...,
  #         port: 443,
  #         cipher_suite: :strong,
  #         keyfile: System.get_env("SOME_APP_SSL_KEY_PATH"),
  #         certfile: System.get_env("SOME_APP_SSL_CERT_PATH")
  #       ]
  #
  # The `cipher_suite` is set to `:strong` to support only the
  # latest and more secure SSL ciphers. This means old browsers
  # and clients may not be supported. You can set it to
  # `:compatible` for wider support.
  #
  # `:keyfile` and `:certfile` expect an absolute path to the key
  # and cert in disk or a relative path inside priv, for example
  # "priv/ssl/server.key". For all supported SSL configuration
  # options, see https://hexdocs.pm/plug/Plug.SSL.html#configure/1
  #
  # We also recommend setting `force_ssl` in your config/prod.exs,
  # ensuring no data is ever sent via http, always redirecting to https:
  #
  #     config :potok_ide, PotokIdeWeb.Endpoint,
  #       force_ssl: [hsts: true]
  #
  # Check `Plug.SSL` for all available options in `force_ssl`.

  # ## Configuring the mailer
  #
  mailer_from_email =
    System.get_env("MAILER_FROM_EMAIL") ||
      raise "environment variable MAILER_FROM_EMAIL is missing"

  mailer_from_name = System.get_env("MAILER_FROM_NAME") || "Potok"

  mailer_adapter =
    System.get_env("MAILER_ADAPTER")
    |> case do
      nil -> "mailgun"
      value -> String.downcase(String.trim(value))
    end

  mailer_config =
    case mailer_adapter do
      "gmail" ->
        gmail_access_token = System.get_env("GMAIL_API_ACCESS_TOKEN")
        gmail_client_id = System.get_env("GMAIL_CLIENT_ID")
        gmail_client_secret = System.get_env("GMAIL_CLIENT_SECRET")
        gmail_refresh_token = System.get_env("GMAIL_REFRESH_TOKEN")

        [
          adapter: Swoosh.Adapters.Gmail,
          from_email: mailer_from_email,
          from_name: mailer_from_name
        ]
        |> then(fn config ->
          config =
            config
            |> then(fn config ->
              if present?.(gmail_access_token),
                do: Keyword.put(config, :access_token, gmail_access_token),
                else: config
            end)
            |> then(fn config ->
              if present?.(gmail_client_id),
                do: Keyword.put(config, :client_id, gmail_client_id),
                else: config
            end)
            |> then(fn config ->
              if present?.(gmail_client_secret),
                do: Keyword.put(config, :client_secret, gmail_client_secret),
                else: config
            end)
            |> then(fn config ->
              if present?.(gmail_refresh_token),
                do: Keyword.put(config, :refresh_token, gmail_refresh_token),
                else: config
            end)

          if present?.(gmail_access_token) or
               Enum.all?([gmail_client_id, gmail_client_secret], present?) do
            config
          else
            raise """
            Gmail mailer configuration is incomplete.
            Set GMAIL_API_ACCESS_TOKEN, or set all of GMAIL_CLIENT_ID,
            and GMAIL_CLIENT_SECRET. GMAIL_REFRESH_TOKEN is only required
            until one has been persisted in the database.
            """
          end
        end)
        |> then(fn config ->
          case System.get_env("GMAIL_TOKEN_URL") do
            nil -> config
            "" -> config
            token_url -> Keyword.put(config, :token_url, token_url)
          end
        end)

      "mailgun" ->
        mailgun_api_key =
          System.get_env("MAILGUN_API_KEY") ||
            raise "environment variable MAILGUN_API_KEY is missing"

        mailgun_domain =
          System.get_env("MAILGUN_DOMAIN") ||
            raise "environment variable MAILGUN_DOMAIN is missing"

        [
          adapter: Swoosh.Adapters.Mailgun,
          api_key: mailgun_api_key,
          domain: mailgun_domain,
          from_email: mailer_from_email,
          from_name: mailer_from_name
        ]
        |> then(fn config ->
          case System.get_env("MAILGUN_BASE_URL") do
            nil -> config
            "" -> config
            base_url -> Keyword.put(config, :base_url, base_url)
          end
        end)

      other ->
        raise "MAILER_ADAPTER must be one of: gmail, mailgun. Got: #{inspect(other)}"
    end

  config :potok_ide, PotokIde.Mailer, mailer_config
end
