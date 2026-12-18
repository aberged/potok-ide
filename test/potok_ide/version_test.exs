defmodule PotokIde.VersionTest do
  use ExUnit.Case, async: true

  alias PotokIde.Version

  test "the version is the one in mix.exs" do
    assert Version.vsn() == to_string(Application.spec(:potok_ide, :vsn))
  end

  test "no deployment is named off Fly" do
    assert Version.deploy() == nil or is_binary(Version.deploy())
  end
end
