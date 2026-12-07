defmodule PotokIde.Social.ReadMarkersTest do
  @moduledoc """
  The read markers the group pages hand over, written together: the newest
  of each profile and group, in one statement, told to the profile's other
  pages but not to the page that read.
  """

  use PotokIde.DataCase, async: true

  import PotokIde.EventsFixtures

  alias PotokIde.Repo
  alias PotokIde.Social
  alias PotokIde.Social.{GroupValueRead, ReadMarkers}

  defp unique, do: System.unique_integer([:positive])

  # A partition of its own, which the test's sandbox lets in.
  defp start_partition! do
    pid =
      start_supervised!(%{
        id: make_ref(),
        start: {GenServer, :start_link, [ReadMarkers, :ok]}
      })

    Ecto.Adapters.SQL.Sandbox.allow(Repo, self(), pid)
    pid
  end

  defp marker(profile, group) do
    Repo.get_by(GroupValueRead, profile_id: profile.id, group_id: group.id)
  end

  setup do
    {_account, reader} = account_with_profile!("rm#{unique()}")
    {_account, other} = account_with_profile!("rm#{unique()}")
    first = group_with_members!(reader, [other])
    second = group_with_members!(reader, [])
    %{reader: reader, other: other, first: first, second: second}
  end

  test "the newest mark of each profile and group goes out once, and never moves back", ctx do
    partition = start_partition!()

    GenServer.cast(partition, {:mark, {ctx.reader.id, ctx.first.id}, 10, self()})
    GenServer.cast(partition, {:mark, {ctx.reader.id, ctx.first.id}, 30, self()})
    GenServer.cast(partition, {:mark, {ctx.reader.id, ctx.first.id}, 20, self()})
    GenServer.cast(partition, {:mark, {ctx.reader.id, ctx.second.id}, 5, self()})
    GenServer.cast(partition, {:mark, {ctx.other.id, ctx.first.id}, 7, self()})
    :ok = GenServer.call(partition, :flush)

    assert marker(ctx.reader, ctx.first).last_read_value_id == 30
    assert marker(ctx.reader, ctx.second).last_read_value_id == 5
    assert marker(ctx.other, ctx.first).last_read_value_id == 7

    GenServer.cast(partition, {:mark, {ctx.reader.id, ctx.first.id}, 12, self()})
    :ok = GenServer.call(partition, :flush)

    assert marker(ctx.reader, ctx.first).last_read_value_id == 30
  end

  test "the profile's other pages hear of a marker that moved, the page that read does not",
       ctx do
    test_pid = self()
    Social.subscribe_profile(ctx.reader)

    other_page =
      spawn_link(fn ->
        Social.subscribe_profile(ctx.reader)
        send(test_pid, :subscribed)

        receive do
          message -> send(test_pid, {:other_page, message})
        end
      end)

    assert_receive :subscribed

    :ok = Social.write_read_markers([{ctx.reader.id, ctx.first.id, 40, self()}])

    {reader_id, group_id} = {ctx.reader.id, ctx.first.id}
    assert_receive {:other_page, {:group_unread_counts_updated, ^reader_id, ^group_id}}
    refute_received {:group_unread_counts_updated, _profile_id, _group_id}

    # Nothing moved, so nobody is told.
    :ok = Social.write_read_markers([{ctx.reader.id, ctx.first.id, 40, other_page}])
    refute_receive {:group_unread_counts_updated, _profile_id, _group_id}, 50
  end

  test "a group deleted meanwhile is skipped, the rest are written", ctx do
    gone = ctx.second.id + 1_000_000

    :ok =
      Social.write_read_markers([
        {ctx.reader.id, gone, 9, self()},
        {ctx.reader.id, ctx.first.id, 9, self()}
      ])

    assert marker(ctx.reader, ctx.first).last_read_value_id == 9
    refute Repo.get_by(GroupValueRead, profile_id: ctx.reader.id, group_id: gone)
  end

  test "the running partitions take marks by profile and write them on flush", ctx do
    for {_id, pid, _type, _modules} <- PartitionSupervisor.which_children(ReadMarkers),
        do: Ecto.Adapters.SQL.Sandbox.allow(Repo, self(), pid)

    :ok = ReadMarkers.mark(ctx.reader.id, ctx.first.id, 3)
    :ok = ReadMarkers.flush(ctx.reader.id)

    assert marker(ctx.reader, ctx.first).last_read_value_id == 3
  end
end
