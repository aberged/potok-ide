defmodule PotokIde.Processes.Pattern do
  @moduledoc """
  A regular expression an editor writes in a process: what a message must
  hold to start it (`Triggers`), what a sub-group's name must fit, what the
  functions of an expression look for (`Expr`), and the form a text answer
  must have (`GroupEntity.Attribute`).

  Every pattern reads letters of any script (`\\w` takes "Ђорђе") and never
  minds the letter case; `(?-i)` in the pattern minds it again. It reads a
  text as written: nothing is folded to Latin or stripped of diacritics.

  A pattern comes from an editor, but it runs on what everyone writes, and
  some patterns take ages on some texts (`(a+)+$` on "aaaa…b"). PCRE's own
  limits count from every place a search starts, so they alone do not bound
  a search; so each search here also runs in a process of its own, on at
  most the first `max_subject/0` characters of its text, with a pattern of
  at most `max_length/0`, and is killed once it has done `max_work/0`
  reductions' worth of work. Work, not time: a busy or slowed machine
  takes longer over the same search and must not stop an ordinary one. The
  heaviest ordinary search measured (every letter of 10,000 a match) did
  about 40,000 reductions; one that backtracks at every place it starts did
  18 million. A search that is stopped answers `:limit`, and each caller
  says what that means: a message whose pattern ran out starts nothing by
  it, an expression fails its run, an answer is refused.

  A pattern is compiled where it is used (a few microseconds) and never
  kept: the struct holds the compiled form, the number of its groups and the
  names of the named ones, which stay texts.
  """

  @enforce_keys [:source, :re]
  defstruct [:source, :re, groups: 0, names: []]

  @type t :: %__MODULE__{
          source: String.t(),
          re: tuple(),
          groups: non_neg_integer(),
          names: [String.t()]
        }

  @max_length 300
  @max_subject 10_000
  # A text of `max_subject/0` characters with a match at every character costs
  # about 515 000 reductions on OTP 29, which counts the work a search does in
  # the NIF, so the budget sits well above what an ordinary search takes.
  @max_work 2_000_000
  # How often a search's work is looked at, and the time after which it is
  # stopped whatever it did, in milliseconds.
  @tick 5
  @max_time 2_000
  @options [:unicode, :ucp, :caseless]
  @limits [:report_errors, {:match_limit, 100_000}, {:match_limit_recursion, 10_000}]

  @doc "The most characters a pattern may have."
  def max_length, do: @max_length

  @doc "How many characters of a text a search reads; the rest is not looked at."
  def max_subject, do: @max_subject

  @doc "How many reductions one search may take."
  def max_work, do: @max_work

  @doc """
  The pattern written in `source`, or why it cannot be one: `:empty`,
  `:too_long`, or `{:invalid, at}` with the place of the character where
  it stops making sense, counted from 0: its last one when what is missing
  comes after it, as a `)` that never closes. Settings at its very start
  (`(*UTF8)`, `(*LIMIT_MATCH=…)`) are refused: Potok sets them.
  """
  def compile(source) when is_binary(source) do
    cond do
      not String.valid?(source) -> {:error, {:invalid, 0}}
      String.trim(source) == "" -> {:error, :empty}
      String.length(source) > @max_length -> {:error, :too_long}
      String.starts_with?(source, "(*") -> {:error, {:invalid, 0}}
      true -> build(source, source)
    end
  end

  def compile(_source), do: {:error, :empty}

  @doc """
  The pattern a whole text must fit, from its very start to its very end,
  as a form's answer must (`a|ab` fits "ab"). Refused as `compile/1`
  refuses.
  """
  def full(source) do
    with {:ok, _alone} <- compile(source) do
      build(source, "\\A(?:" <> source <> "\\E)\\z")
    end
  end

  defp build(source, written) do
    case :re.compile(written, @options) do
      {:ok, re} ->
        with {:ok, groups} <- count_groups(source) do
          {:namelist, names} = :re.inspect(re, :namelist)
          {:ok, %__MODULE__{source: source, re: re, groups: groups, names: names}}
        end

      {:error, {_message, byte_at}} ->
        {:error, {:invalid, place(source, byte_at)}}
    end
  end

  # A search leaves out the groups at the end that took no part, so the
  # number of groups is read from a pattern whose own last group always
  # takes part. `\E` closes a `\Q` left open, and is nothing otherwise.
  defp count_groups(source) do
    with {:ok, re} <- :re.compile("(?:" <> source <> "\\E)(*FAIL)|()", @options),
         {:match, caught} <- :re.run("", re, [{:capture, :all, :index} | @limits]) do
      {:ok, length(caught) - 2}
    else
      _odd -> {:error, {:invalid, last(source)}}
    end
  end

  # Which place this PCRE names: at the character where reading stops, or one
  # past it. OTP 29 brought PCRE2, which counts one past — `)` is its first
  # character, and there alone the two answers differ.
  @errors_one_past (case :re.compile(")") do
                      {:error, {_message, 1}} -> true
                      _at_zero -> false
                    end)

  # PCRE names a place in bytes; the editor counts characters, and points at
  # one that is there.
  defp place(source, byte_at) do
    count =
      source
      |> binary_part(0, min(max(byte_at, 0), byte_size(source)))
      |> String.length()

    count = if @errors_one_past, do: max(count - 1, 0), else: count
    min(count, last(source))
  end

  defp last(source), do: max(String.length(source) - 1, 0)

  # ---------
  # Searching
  # ---------

  @doc """
  The first place in `text` the pattern finds: `{:match, whole, named}`
  with the whole match and what each named group caught (`""` for one that
  took no part), or `:nomatch`, or `:limit`.
  """
  def run(%__MODULE__{re: re, names: names}, text) when is_binary(text) do
    guarded(:nomatch, fn ->
      case :re.run(subject(text), re, [{:capture, [0 | names], :binary} | @limits]) do
        {:match, [whole | caught]} -> {:match, whole, Map.new(Enum.zip(names, caught))}
        :nomatch -> :nomatch
        {:error, _limit} -> :limit
      end
    end)
  end

  @doc "Whether the pattern finds anything in `text`: `{:ok, boolean}` or `:limit`."
  def found(%__MODULE__{re: re}, text) when is_binary(text) do
    guarded({:ok, false}, fn ->
      case :re.run(subject(text), re, [{:capture, :none} | @limits]) do
        :match -> {:ok, true}
        :nomatch -> {:ok, false}
        {:error, _limit} -> :limit
      end
    end)
  end

  @doc """
  What the pattern first finds in `text`, as a spreadsheet's REGEXEXTRACT
  gives it: what its first group caught when it has a group, the whole
  match when it has none, and `""` when it finds nothing. `{:ok, text}` or
  `:limit`.
  """
  def first(%__MODULE__{re: re} = pattern, text) when is_binary(text) do
    guarded({:ok, ""}, fn ->
      case :re.run(subject(text), re, [{:capture, [caught(pattern)], :binary} | @limits]) do
        {:match, [found]} -> {:ok, found}
        :nomatch -> {:ok, ""}
        {:error, _limit} -> :limit
      end
    end)
  end

  @doc """
  Everything the pattern finds in `text`, each as `first/2` gives it, in
  order, without the empty ones and at most `Types.max_items/0` of them.
  `{:ok, texts}` or `:limit`.
  """
  def scan(%__MODULE__{re: re} = pattern, text) when is_binary(text) do
    guarded({:ok, []}, fn ->
      options = [:global, {:capture, [caught(pattern)], :binary} | @limits]

      case :re.run(subject(text), re, options) do
        {:match, found} ->
          {:ok,
           found
           |> Enum.map(&hd/1)
           |> Enum.reject(&(&1 == ""))
           |> Enum.take(PotokIde.Processes.Types.max_items())}

        :nomatch ->
          {:ok, []}

        {:error, _limit} ->
          :limit
      end
    end)
  end

  defp caught(%__MODULE__{groups: 0}), do: 0
  defp caught(%__MODULE__{}), do: 1

  @doc """
  `text` with every place the pattern finds replaced by `with`, where `\\0`
  to `\\9`, `\\g{12}` and `\\g{name}` put in what a group caught (nothing
  for a group the pattern does not have) and `\\\\` is one backslash; all
  else is written as it is. What lies past `max_subject/0` characters is
  kept as it was. `{:ok, text}` or `:limit`.
  """
  def replace(%__MODULE__{re: re, groups: groups, names: names}, text, with)
      when is_binary(text) and is_binary(with) do
    parts = replacement(with, names, groups)
    subject = subject(text)
    rest = binary_part(text, byte_size(subject), byte_size(text) - byte_size(subject))
    capture = Enum.to_list(0..groups) ++ names

    guarded({:ok, text}, fn ->
      case :re.run(subject, re, [:global, {:capture, capture, :index} | @limits]) do
        {:match, matches} -> {:ok, splice(subject, matches, parts) <> rest}
        :nomatch -> {:ok, text}
        {:error, _limit} -> :limit
      end
    end)
  end

  # The replacement as texts and the places of groups in a match's list of
  # captures: groups by number first, then the named ones as `capture` asks.
  defp replacement(with, names, groups) do
    named = names |> Enum.with_index(groups + 1) |> Map.new()
    with |> parse_replacement([], "") |> Enum.map(&resolve(&1, named, groups))
  end

  defp parse_replacement("", parts, text), do: Enum.reverse([text | parts])

  defp parse_replacement("\\\\" <> rest, parts, text),
    do: parse_replacement(rest, parts, text <> "\\")

  defp parse_replacement(<<"\\", digit, rest::binary>>, parts, text) when digit in ?0..?9,
    do: parse_replacement(rest, [{:group, digit - ?0}, text | parts], "")

  defp parse_replacement("\\g{" <> rest = all, parts, text) do
    case String.split(rest, "}", parts: 2) do
      [name, rest] when name != "" ->
        group =
          case Integer.parse(name) do
            {number, ""} -> {:group, number}
            _name -> {:name, name}
          end

        parse_replacement(rest, [group, text | parts], "")

      _unclosed ->
        <<char::utf8, rest::binary>> = all
        parse_replacement(rest, parts, text <> <<char::utf8>>)
    end
  end

  defp parse_replacement(<<char::utf8, rest::binary>>, parts, text),
    do: parse_replacement(rest, parts, text <> <<char::utf8>>)

  # A byte that is not UTF-8 is written as it is.
  defp parse_replacement(<<byte, rest::binary>>, parts, text),
    do: parse_replacement(rest, parts, text <> <<byte>>)

  defp resolve(text, _named, _groups) when is_binary(text), do: text
  defp resolve({:group, n}, _named, groups) when n <= groups, do: {:at, n}
  defp resolve({:group, _n}, _named, _groups), do: ""

  defp resolve({:name, name}, named, _groups) do
    case Map.fetch(named, name) do
      {:ok, at} -> {:at, at}
      :error -> ""
    end
  end

  defp splice(subject, matches, parts) do
    {pieces, from} =
      Enum.reduce(matches, {[], 0}, fn [{start, length} | _groups] = caught, {pieces, from} ->
        between = binary_part(subject, from, start - from)
        {[pieces, between, written(subject, caught, parts)], start + length}
      end)

    IO.iodata_to_binary([pieces, binary_part(subject, from, byte_size(subject) - from)])
  end

  defp written(subject, caught, parts) do
    Enum.map(parts, fn
      text when is_binary(text) ->
        text

      {:at, at} ->
        case Enum.at(caught, at) do
          {start, length} when start >= 0 -> binary_part(subject, start, length)
          _none -> ""
        end
    end)
  end

  @doc """
  Whether each of `items` fits a pattern made by `full/1`: `:ok`,
  `{:unfit, index}` with the place of the first that does not, or
  `:limit`.
  """
  def fits(%__MODULE__{re: re}, items) when is_list(items) do
    guarded({:unfit, 0}, fn ->
      items
      |> Enum.with_index()
      |> Enum.reduce_while(:ok, fn {item, index}, :ok ->
        case :re.run(subject(item), re, [{:capture, :none} | @limits]) do
          :match -> {:cont, :ok}
          :nomatch -> {:halt, {:unfit, index}}
          {:error, _limit} -> {:halt, :limit}
        end
      end)
    end)
  end

  defp subject(text) when byte_size(text) <= @max_subject, do: text
  defp subject(text), do: String.slice(text, 0, @max_subject)

  # The search runs in a process of its own, killed when it has worked too
  # much; a text that is not UTF-8 holds nothing to find, and gets `nothing`.
  defp guarded(nothing, search) do
    task =
      Task.async(fn ->
        try do
          search.()
        rescue
          ArgumentError -> nothing
        end
      end)

    watch(task, System.monotonic_time(:millisecond) + @max_time)
  end

  defp watch(task, deadline) do
    case Task.yield(task, @tick) do
      {:ok, result} ->
        result

      {:exit, _reason} ->
        :limit

      nil ->
        if worked(task.pid) > @max_work or System.monotonic_time(:millisecond) > deadline,
          do: stop(task),
          else: watch(task, deadline)
    end
  end

  defp worked(pid) do
    case Process.info(pid, :reductions) do
      {:reductions, reductions} -> reductions
      nil -> 0
    end
  end

  defp stop(task) do
    case Task.shutdown(task, :brutal_kill) do
      {:ok, result} -> result
      _stopped -> :limit
    end
  end
end
