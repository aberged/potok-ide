defmodule PotokIde.Social.ReadMarkers do
  @moduledoc """
  Writes the read markers that group pages hand over, many in one statement.

  A page showing a chat marks what it shows at most once every few seconds
  (`GroupLive.Show`), and in a busy group every viewer does so: 300 viewers
  were 60 upserts a second, each its own round trip and connection. Here the
  markers of a partition wait up to `flush_ms` and go out together
  (`Social.write_read_markers/1`), which tells the profile's other pages as
  `Social.mark_group_values_read/3` would, skipping the page that read.

  One partition per scheduler, by profile, so each profile's markers are
  written in the order its pages hand them over. A marker that waits when the
  node stops is written on the way down: the endpoint stops before this, so
  its pages have handed over what they held.
  """

  use GenServer

  alias PotokIde.Social

  @flush_ms Application.compile_env(:potok_ide, [__MODULE__, :flush_ms], 1_000)

  @doc false
  def child_spec(_opts) do
    partition = %{
      id: __MODULE__,
      start: {GenServer, :start_link, [__MODULE__, :ok]},
      shutdown: 10_000
    }

    Supervisor.child_spec(
      {PartitionSupervisor, child_spec: partition, name: __MODULE__},
      id: __MODULE__
    )
  end

  @doc """
  Hands over that `profile_id` has read `group_id` up to `value_id`, as the
  page `origin` shows. The marker never moves back.
  """
  def mark(profile_id, group_id, value_id, origin \\ self())
      when is_integer(profile_id) and is_integer(group_id) and is_integer(value_id) do
    GenServer.cast(via(profile_id), {:mark, {profile_id, group_id}, value_id, origin})
  end

  @doc "Writes what waits now: every partition, or the one of `profile_id`."
  def flush do
    for {_id, pid, _type, _modules} <- PartitionSupervisor.which_children(__MODULE__),
        is_pid(pid),
        do: GenServer.call(pid, :flush)

    :ok
  end

  def flush(profile_id) when is_integer(profile_id), do: GenServer.call(via(profile_id), :flush)

  defp via(profile_id), do: {:via, PartitionSupervisor, {__MODULE__, profile_id}}

  # ---------

  @impl true
  def init(:ok) do
    # So that `terminate/2` writes what waits when the node stops.
    Process.flag(:trap_exit, true)
    {:ok, %{pending: %{}, timer: nil}}
  end

  @impl true
  def handle_cast({:mark, key, value_id, origin}, state) do
    pending =
      Map.update(state.pending, key, {value_id, origin}, fn
        {held, _origin} when value_id > held -> {value_id, origin}
        held -> held
      end)

    timer = state.timer || Process.send_after(self(), :flush, @flush_ms)
    {:noreply, %{state | pending: pending, timer: timer}}
  end

  @impl true
  def handle_call(:flush, _from, state), do: {:reply, :ok, write(state)}

  @impl true
  def handle_info(:flush, state), do: {:noreply, write(%{state | timer: nil})}
  def handle_info(_message, state), do: {:noreply, state}

  @impl true
  def terminate(_reason, state) do
    write(state)
    :ok
  end

  defp write(%{pending: pending} = state) when map_size(pending) == 0, do: state

  defp write(state) do
    if state.timer, do: Process.cancel_timer(state.timer)

    state.pending
    |> Enum.map(fn {{profile_id, group_id}, {value_id, origin}} ->
      {profile_id, group_id, value_id, origin}
    end)
    |> Social.write_read_markers()

    %{state | pending: %{}, timer: nil}
  end
end
