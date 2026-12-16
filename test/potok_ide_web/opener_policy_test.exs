defmodule PotokIdeWeb.OpenerPolicyTest do
  @moduledoc """
  Potok's pages are cut off from the windows that an app in a group opens, and
  from the windows that opened them (`Cross-Origin-Opener-Policy`).
  """

  use PotokIdeWeb.ConnCase, async: true

  import PotokIde.EventsFixtures

  defp policy(conn), do: get_resp_header(conn, "cross-origin-opener-policy")

  test "every page carries it, for guests and for members", %{conn: conn} do
    {account, owner} = account_with_profile!("op#{System.unique_integer([:positive])}")

    group =
      group_with_members!(owner, [], %{
        "is_public" => true,
        "uses_api" => true,
        "description" => "<p>app</p>",
        "description_format" => :html,
        "description_for_guests" => true
      })

    for path <- [~p"/", ~p"/accounts/log-in", ~p"/groups/#{group.id}"] do
      assert conn |> get(path) |> policy() == ["same-origin"], path
    end

    conn = log_in_account(conn, account)
    assert conn |> get(~p"/groups/#{group.id}") |> policy() == ["same-origin"]
  end

  test "it does not replace what Phoenix sends with every page", %{conn: conn} do
    conn = get(conn, ~p"/")
    assert [csp] = get_resp_header(conn, "content-security-policy")
    assert csp =~ "frame-ancestors 'self'"
    assert get_resp_header(conn, "x-content-type-options") == ["nosniff"]
  end

  test "a file is no page and goes without it", %{conn: conn} do
    assert conn |> get(~p"/app_files/nothing") |> policy() == []
    assert conn |> get(~p"/pictures/nothing") |> policy() == []
  end
end
