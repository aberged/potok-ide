defmodule PotokIde.Processes.PatternTest do
  @moduledoc """
  The regular expressions editors write in processes: read in any letter
  case and script, refused with the place where they stop making sense, and
  stopped in time when a text makes them search without end.
  """

  use ExUnit.Case, async: true

  alias PotokIde.Processes.Pattern

  defp compile!(source) do
    {:ok, pattern} = Pattern.compile(source)
    pattern
  end

  defp full!(source) do
    {:ok, pattern} = Pattern.full(source)
    pattern
  end

  describe "compile/1" do
    test "reads a pattern in any letter case, with Serbian and Cyrillic letters" do
      assert {:ok, true} = Pattern.found(compile!("kvar"), "KVAR na liftu")
      assert {:ok, true} = Pattern.found(compile!("\\bšuma\\b"), "ŠUMA gori")
      assert {:ok, true} = Pattern.found(compile!("^\\w+$"), "Ђорђе")
      assert {:ok, false} = Pattern.found(compile!("kvar"), "квар")
    end

    test "reads the text as written: nothing is folded" do
      assert {:ok, false} = Pattern.found(compile!("kuca"), "kuća")
      assert {:ok, false} = Pattern.found(compile!("sprat"), "спрат")
    end

    test "refuses an empty or too long pattern, and settings at its start" do
      assert {:error, :empty} = Pattern.compile("")
      assert {:error, :empty} = Pattern.compile("   ")
      assert {:error, :empty} = Pattern.compile(nil)
      assert {:error, :too_long} = Pattern.compile(String.duplicate("a", 301))
      assert {:ok, _pattern} = Pattern.compile(String.duplicate("a", 300))
      assert {:error, {:invalid, 0}} = Pattern.compile("(*LIMIT_MATCH=99999999)a")
      assert {:error, {:invalid, 0}} = Pattern.compile("(*UTF8)a")
    end

    test "names where a broken pattern stops, in characters" do
      assert {:error, {:invalid, 2}} = Pattern.compile("šđ)x")
      # What never came is missed at the last character, not past it.
      assert {:error, {:invalid, 5}} = Pattern.compile("šđ(?<x")
      assert {:error, {:invalid, 0}} = Pattern.compile("(")
      assert {:error, {:invalid, _at}} = Pattern.compile("a)(b")
    end

    test "knows its named groups and how many groups it has" do
      assert %Pattern{groups: 0, names: []} = compile!("kvar")
      assert %Pattern{groups: 0} = compile!("[(]")
      assert %Pattern{groups: 1} = compile!("a(b)?")
      assert %Pattern{groups: 1} = compile!("(?|(a)|(b))")
      assert %Pattern{groups: 3} = compile!("(a)|(b)(c)?")

      assert %Pattern{groups: 2, names: names} = compile!("(?<ulica>\\w+) (?<broj>\\d+)")
      assert Enum.sort(names) == ["broj", "ulica"]
    end
  end

  describe "searching" do
    test "gives the whole match and each named group, empty for one that took no part" do
      pattern = compile!("stan (?<broj>\\d+)(?<sprat>, sprat \\d+)?")

      assert {:match, "Stan 12", %{"broj" => "12", "sprat" => ""}} =
               Pattern.run(pattern, "Curi voda u Stan 12 odozgo")

      assert :nomatch = Pattern.run(pattern, "nema broja")
    end

    test "turns case-blindness off with (?-i)" do
      assert {:ok, false} = Pattern.found(compile!("(?-i)Kvar"), "kvar")
      assert {:ok, true} = Pattern.found(compile!("(?-i)Kvar"), "Kvar")
    end

    test "first gives the first group, or the whole match, or nothing" do
      assert {:ok, "12"} = Pattern.first(compile!("stan (\\d+)"), "stan 12, stan 14")
      assert {:ok, "stan 12"} = Pattern.first(compile!("stan \\d+"), "stan 12, stan 14")
      assert {:ok, ""} = Pattern.first(compile!("stan (\\d+)"), "nema")
      assert {:ok, ""} = Pattern.first(compile!("a|(b)"), "a")
    end

    test "scan gives everything found, without empty ones, at most 200" do
      assert {:ok, ["12", "14"]} = Pattern.scan(compile!("stan (\\d+)"), "stan 12, stan 14")
      assert {:ok, ["1", "22"]} = Pattern.scan(compile!("\\d*"), "a1b22")
      assert {:ok, []} = Pattern.scan(compile!("\\d"), "bez cifara")

      assert {:ok, many} = Pattern.scan(compile!("a"), String.duplicate("a", 500))
      assert length(many) == 200
    end

    test "replace swaps every match, puts groups in, and keeps & and $" do
      assert {:ok, "stan br. 12 i stan br. 14"} =
               Pattern.replace(compile!("stan (\\d+)"), "stan 12 i stan 14", "stan br. \\1")

      assert {:ok, "[12]"} = Pattern.replace(compile!("(\\d+)"), "12", "[\\g{1}]")
      assert {:ok, "<12>"} = Pattern.replace(compile!("(?<n>\\d+)"), "12", "<\\g{n}>")
      assert {:ok, "x&$y"} = Pattern.replace(compile!("a"), "xay", "&$")
      assert {:ok, "x\\y"} = Pattern.replace(compile!("a"), "xay", "\\\\")
      assert {:ok, "x-a-y"} = Pattern.replace(compile!("a"), "xay", "-\\0-")
      assert {:ok, "xy"} = Pattern.replace(compile!("a"), "xay", "\\3\\g{nema}")
      assert {:ok, "nema"} = Pattern.replace(compile!("\\d"), "nema", "#")
    end

    test "replace keeps the text past what a search reads" do
      text = String.duplicate("a", Pattern.max_subject()) <> "aaa"
      assert {:ok, replaced} = Pattern.replace(compile!("a"), text, "b")
      assert replaced == String.duplicate("b", Pattern.max_subject()) <> "aaa"
    end

    test "a text that is not UTF-8 holds nothing" do
      broken = <<0xFF, 0xFE>>
      assert :nomatch = Pattern.run(compile!("a"), broken)
      assert {:ok, false} = Pattern.found(compile!("a"), broken)
      assert {:ok, ""} = Pattern.first(compile!("a"), broken)
    end
  end

  describe "full/1" do
    test "the whole text must fit, alternatives included" do
      assert :ok = Pattern.fits(full!("a|ab"), ["ab"])
      assert :ok = Pattern.fits(full!("\\d{3}-\\d{4}"), ["123-4567", "765-4321"])
      assert {:unfit, 1} = Pattern.fits(full!("\\d{3}-\\d{4}"), ["123-4567", "x123-4567"])
      assert {:unfit, 0} = Pattern.fits(full!("\\d+"), ["12a"])
      assert :ok = Pattern.fits(full!("STAN \\d+"), ["stan 5"])
    end

    test "a pattern that only reads once wrapped is refused" do
      assert {:error, {:invalid, _at}} = Pattern.full("a)(b")
      assert {:error, :empty} = Pattern.full("")
    end

    test "a quote left open does not swallow the wrapping" do
      assert :ok = Pattern.fits(full!("a\\Q.b"), ["a.b"])
      assert {:unfit, 0} = Pattern.fits(full!("a\\Q.b"), ["axb"])
    end
  end

  describe "limits" do
    test "a pattern that backtracks without end stops at once" do
      text = String.duplicate("a", 5_000) <> "b"
      {micros, result} = :timer.tc(fn -> Pattern.found(compile!("(a+)+$"), text) end)

      assert result == :limit
      assert micros < 1_000_000
    end

    # Left to run, it takes two seconds and finds nothing.
    test "a search slow at every place it starts stops when it has worked enough" do
      text = String.duplicate("ulica ", 1_700)
      pattern = compile!("(?<ulica>[\\w ]+) (?<broj>\\d+)")
      {micros, result} = :timer.tc(fn -> Pattern.run(pattern, text) end)

      assert result == :limit
      assert micros < 1_500_000
    end

    test "an ordinary search with many matches is not stopped" do
      text = String.duplicate("a", Pattern.max_subject())
      assert {:ok, found} = Pattern.scan(compile!("a"), text)
      assert length(found) == 200
      assert {:ok, _replaced} = Pattern.replace(compile!("a"), text, "b")
    end

    test "every search answers :limit when stopped" do
      text = String.duplicate("a", 5_000) <> "b"
      pattern = compile!("(a+)+$")

      assert :limit = Pattern.run(pattern, text)
      assert :limit = Pattern.first(pattern, text)
      assert :limit = Pattern.scan(pattern, text)
      assert :limit = Pattern.replace(pattern, text, "x")
      assert :limit = Pattern.fits(full!("(a+)+"), [text])
    end
  end
end
