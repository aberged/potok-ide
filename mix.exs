defmodule PotokIde.MixProject do
  use Mix.Project

  def project do
    [
      app: :potok_ide,
      version: "0.1.10",
      elixir: "~> 1.15",
      elixirc_paths: elixirc_paths(Mix.env()),
      start_permanent: Mix.env() == :prod,
      aliases: aliases(),
      deps: deps(),
      compilers: [:phoenix_live_view] ++ Mix.compilers(),
      listeners: [Phoenix.CodeReloader]
    ]
  end

  # Configuration for the OTP application.
  #
  # Type `mix help compile.app` for more information.
  def application do
    [
      mod: {PotokIde.Application, []},
      extra_applications: [:logger, :runtime_tools]
    ]
  end

  def cli do
    [
      preferred_envs: [precommit: :test, "potok.sr_cyrl": :test, "potok.sync_reminder": :test]
    ]
  end

  # Specifies which paths to compile per environment.
  defp elixirc_paths(:test), do: ["lib", "test/support"]
  defp elixirc_paths(_), do: ["lib"]

  # Specifies your project dependencies.
  #
  # Type `mix help deps` for examples and options.
  defp deps do
    [
      {:pbkdf2_elixir, "~> 2.0"},
      {:phoenix, "~> 1.8.19"},
      {:phoenix_ecto, "~> 4.5"},
      # The floor is a security floor: 1.21.0 fixed the upload directory that
      # every local user could read (CVE-2026-155471), 1.20.4 the multipart
      # length accounting (CVE-2026-120287), 1.18.3 and 1.19.3 nested params.
      {:plug, "~> 1.21"},
      {:ecto_sql, "~> 3.14"},
      # Security floors: 0.23.1 fixed the CPU cost of a large decimal exponent
      # (CVE-2026-139965), 2.10.3 the code execution through a forged stream
      # (CVE-2026-133555).
      {:postgrex, "~> 0.23.1"},
      {:db_connection, "~> 2.10.3"},
      {:geo_postgis, "~> 3.7"},
      {:phoenix_html, "~> 4.1"},
      {:phoenix_live_reload, "~> 1.2", only: :dev},
      # 1.1.36 fixed the quadratic upload-entry registration and the sticky
      # join parameter (CVE-2026-134907, CVE-2026-144882).
      {:phoenix_live_view, "~> 1.1.36"},
      {:lazy_html, ">= 0.1.0"},
      {:phoenix_live_dashboard, "~> 0.9.1"},
      {:esbuild, "~> 0.10", runtime: Mix.env() == :dev},
      {:tailwind, "~> 0.3", runtime: Mix.env() == :dev},
      {:heroicons,
       github: "tailwindlabs/heroicons",
       tag: "v2.2.0",
       sparse: "optimized",
       app: false,
       compile: false,
       depth: 1},
      # Security floor: 0.5.3 fixed the email header injection in the RFC 2822
      # renderer (CVE-2026-150248); the Gmail adapter renders through it.
      {:mail, "~> 0.5.3"},
      {:swoosh, "~> 1.16"},
      {:req, "~> 0.7"},
      # Security floor: 1.12.0 fixed the TLS hostname check that the default
      # partial_chain handler skipped (CVE-2026-144982), and the CPU costs of
      # HTTP/1 response lines and HTTP/2 bodies (CVE-2026-134902,
      # CVE-2026-142018) and blocking PING acknowledgements (CVE-2026-143856).
      {:mint, "~> 1.12.1"},
      {:telemetry_metrics, "~> 1.0"},
      {:telemetry_poller, "~> 1.0"},
      {:peep, "~> 6.0"},
      {:oban, "~> 2.20"},
      {:gettext, "~> 1.0"},
      {:jason, "~> 1.2"},
      {:earmark, "~> 1.4.50"},
      # Its CSS scrubber had bypasses until 1.5.4; the sanitizer is what stands
      # between member HTML and the page (and the phone app's WebView).
      {:html_sanitize_ex, "~> 1.5.6"},
      {:dns_cluster, "~> 0.2.0"},
      {:tz, "~> 0.28.4"},
      {:bandit, "~> 1.16"}
    ]
  end

  # Aliases are shortcuts or tasks specific to the current project.
  # For example, to install project dependencies and perform other setup tasks, run:
  #
  #     $ mix setup
  #
  # See the documentation for `Mix` for more info on aliases.
  defp aliases do
    [
      setup: ["deps.get", "ecto.setup", "assets.setup", "assets.build"],
      "ecto.setup": ["ecto.create", "ecto.migrate", "run priv/repo/seeds.exs"],
      "ecto.reset": ["ecto.drop", "ecto.setup"],
      test: ["ecto.create --quiet", "ecto.migrate --quiet", "test"],
      "assets.setup": [
        "tailwind.install --if-missing",
        "esbuild.install --if-missing",
        "cmd --cd assets npm install"
      ],
      "assets.build": [
        "compile",
        "tailwind potok_ide",
        "esbuild potok_ide",
        "esbuild potok_app_sdk"
      ],
      "assets.deploy": [
        "tailwind potok_ide --minify",
        "esbuild potok_ide --minify",
        "esbuild potok_app_sdk --minify",
        "phx.digest"
      ],
      precommit: [
        "compile --warnings-as-errors",
        "deps.unlock --unused",
        "format",
        "test",
        "potok.sync_reminder"
      ]
    ]
  end
end
