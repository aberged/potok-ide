defmodule Mix.Tasks.Potok.SrCyrl do
  @moduledoc """
  Generates the Cyrillic Serbian translations (`sr_Cyrl`), privacy policy, terms
  of use, the overview of where Potok comes from (`/origin`), the help page (`/pomoc`) and
  its tutorials (`/pomoc/<slug>`) from the Latin ones (`sr`).

  `sr` is the reference: edit it, then run this task. The `sr_Cyrl` files are
  output, so changes made to them by hand are lost. A test fails when they are
  out of step.
  """
  use Mix.Task

  alias Expo.Message
  alias Expo.PO

  @shortdoc "Generates the sr_Cyrl translations from sr"

  @source "priv/gettext/sr/LC_MESSAGES"
  @target "priv/gettext/sr_Cyrl/LC_MESSAGES"
  @policy_source "priv/static/PRIVACY_POLICY.sr.md"
  @policy_target "priv/static/PRIVACY_POLICY.sr_Cyrl.md"
  @terms_source "priv/static/TERMS.sr.md"
  @terms_target "priv/static/TERMS.sr_Cyrl.md"
  @origin_source "priv/static/ORIGIN.sr.md"
  @origin_target "priv/static/ORIGIN.sr_Cyrl.md"
  @help_source "priv/static/HELP.sr.md"
  @help_target "priv/static/HELP.sr_Cyrl.md"
  @tutorials "priv/static/help"

  @letters ~w(a b c č ć d dž đ e f g h i j k l lj m n nj o p r s š t u v z ž)
           |> Enum.zip(~w(а б ц ч ћ д џ ђ е ф г х и ј к л љ м н њ о п р с ш т у в з ж))
           |> Enum.flat_map(fn {latin, cyrillic} ->
             capital = String.upcase(cyrillic)

             [
               {latin, cyrillic},
               {String.capitalize(latin), capital},
               {String.upcase(latin), capital}
             ]
           end)
           |> Map.new()

  # What stays in Latin: interpolations, markup, text marked as English,
  # addresses and site names, the role names (users see and type them as they
  # are), technical names and brands.
  @kept ~r/
    %?\{[^}]*\} | <span\ lang=en>[^<]*<\/span> | <[^>]*> | `[^`]*` | \b(?:https?|data):\S* |
    \b[\w-]+(?:\.[\w-]+)*\.(?:com|org|rs)\b | @?\b(?:admin|everyone)\b |
    \b(?:Amnesty\ International|Amnesty|APNs|App\ API|App\ Store|API|Apple|Auth|AVIF|BEAM|Böll|CSS|CSV|daisyUI|Deutrix|Ecto|Elixir|
    Endpoint|English|EPSG|ETS|EXIF|ExUnit|FCM|FeedCreator|Fly\.io|Fly|GPX|KML|KMZ|LineString|MultiLineString|Firebase\ Cloud\ Messaging|Firebase|GeoJSON|Gmail|
    Google\ Forms|Google\ Play|Google\ Sheets|Google|GPS|HEIC|Heinrich-Böll-Stiftung|Heroicons|Hook|hook|HTML|HTTPS|
    index\.html|iOS|iPhone|IPv4|IPv6|JavaScript|JPEG|LibreOffice|LiveDashboard|LiveView|localhost|Managed\ Postgres|Markdown|MOV|MP4|MultiPolygon|NoviSpy|Oban|OpenStreetMap|Outlook|P256DH|Peep|pg_trgm|Phoenix|PNG|
    Polygon|PostGIS|PostgreSQL|Postgres|Presence|Prometheus|PubSub|QGIS|QR|SDK|service\ worker|SHA-256|Sheets|SQL|Tailwind|Tigris|URL|USD|UTC|
    User\ Agent|UTF-8|WebM|WebP|WebSocket|WGS|Word|XMP|ZIP)\b
  /ux

  # The overview also keeps the handles of accounts (`@studenti\_u\_blokadi`).
  # Only there: in the translations, `@pominjanje` is a Serbian word.
  @origin_kept Regex.compile!(Regex.source(@kept) <> "| @\\w[\\w\\\\]*", "ux")

  # The help page also keeps where its links and pictures go (`](#poruke)`,
  # `](poruke-odgovor)`): the same names in every language.
  @help_kept Regex.compile!(Regex.source(@kept) <> "| \\]\\([^)\\s]*\\)", "ux")

  # Foreign words that the Latin text keeps in their own spelling.
  @words %{
    "builda" => "билда",
    "Chat" => "Чет",
    "chat" => "чет",
    "Discord" => "Дискорд",
    "Facebook" => "Фејсбук",
    "Feed" => "Фид",
    "feed" => "фид",
    "Push" => "Пуш",
    "push" => "пуш",
    "emoji" => "емоџи",
    "Viber" => "Вајбер",
    "WhatsApp" => "Вотсап",
    "YouTube" => "Јутјуб"
  }

  @impl Mix.Task
  def run(_args) do
    File.mkdir_p!(@target)

    for {path, contents} <- generate() do
      File.write!(path, contents)
      Mix.shell().info("Wrote #{path}")
    end
  end

  @doc "Every `sr_Cyrl` file as `{path, contents}`, from the current `sr` files."
  def generate do
    translations =
      for source <- Path.wildcard("#{@source}/*.po") do
        messages = source |> PO.parse_file!() |> to_cyrillic()

        {Path.join(@target, Path.basename(source)),
         messages |> PO.compose() |> IO.iodata_to_binary()}
      end

    [
      {@policy_target, @policy_source |> File.read!() |> transliterate()},
      {@terms_target, @terms_source |> File.read!() |> transliterate()},
      {@origin_target, @origin_source |> File.read!() |> transliterate(@origin_kept)},
      {@help_target, @help_source |> File.read!() |> transliterate(@help_kept)}
      | tutorials() ++ translations
    ]
  end

  # Each tutorial of the help page: `<slug>.sr.md` gives `<slug>.sr_Cyrl.md`.
  defp tutorials do
    for source <- Path.wildcard("#{@tutorials}/*.sr.md") do
      {String.replace_suffix(source, ".sr.md", ".sr_Cyrl.md"),
       source |> File.read!() |> transliterate(@help_kept)}
    end
  end

  @doc "Latin Serbian text in Cyrillic, without what has to stay in Latin."
  def transliterate(text, kept \\ @kept) do
    kept
    |> Regex.split(text, include_captures: true)
    |> Enum.chunk_every(2, 2, [""])
    |> Enum.map_join(fn [plain, kept] -> letters(plain) <> kept end)
  end

  defp to_cyrillic(%Expo.Messages{} = messages) do
    %{
      messages
      | headers:
          Enum.map(messages.headers, &String.replace(&1, "Language: sr\n", "Language: sr_Cyrl\n")),
        messages: Enum.map(messages.messages, &message/1)
    }
  end

  defp message(%Message.Singular{} = message) do
    %{message | msgstr: Enum.map(message.msgstr, &transliterate/1)}
  end

  defp message(%Message.Plural{} = message) do
    %{
      message
      | msgstr:
          Map.new(message.msgstr, fn {form, text} -> {form, Enum.map(text, &transliterate/1)} end)
    }
  end

  defp letters(text) do
    text
    |> String.replace(Map.keys(@words), &Map.fetch!(@words, &1))
    |> String.replace(~r/lj|nj|dž|./iu, &Map.get(@letters, &1, &1))
  end
end
