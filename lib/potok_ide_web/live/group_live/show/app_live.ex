defmodule PotokIdeWeb.GroupLive.Show.AppLive do
  @moduledoc """
  An app's live room: the members who have the same app of the same group on
  screen and asked to join (`joinLive`). They see who else is in the room and
  get what the others send (`broadcast`) a moment later. Nothing of it is
  stored: messages go through PubSub on the room's topic, and who is in the
  room is `PotokIde.Presence` on the same topic, so both work across the
  cluster.

  The page keeps the room it asked for (`:app_live_wanted`, an app id) and is
  in it only while that app's frame can be on screen: a member, on the group's
  page (host `"page"`, not a sheet over a map), with the description showing
  and that app active. `sync/1` puts the page in or out of the room whenever
  one of those changes; when the page goes away, Presence drops it by itself.

  A page does not hear its own messages: an app shows what it sends itself.
  The viewer's other pages do hear them.
  """

  import Phoenix.Component, only: [assign: 3]

  alias PotokIde.Presence
  alias PotokIdeWeb.Avatars
  alias PotokIdeWeb.GroupLive.Show
  alias PotokIdeWeb.GroupLive.Show.{AppApi, AppHost}

  # Messages a page sends in a row before it waits, and the time in which it
  # may send that many again: a game may send one every frame.
  @live_burst 60
  # Each message goes to every other page of the room, so past this many pages
  # a page sends fewer: what it costs the server stays as in a room this size.
  @full_rate_pages 10
  # A big room still hears everyone now and then.
  @min_burst 3
  # How long a page goes by the size of the room it counted.
  @size_for_ms 1_000
  @live_window_ms Application.compile_env(:potok_ide, :app_live_window_ms, 1_000)

  # The biggest message, as JSON.
  @max_bytes 4_096

  @doc "Messages a page sends in a row before it waits for tokens, in a room of up to ten pages."
  def live_burst, do: @live_burst

  @doc "The same in a room of `pages` open pages."
  def live_burst(pages) when pages <= @full_rate_pages, do: @live_burst

  def live_burst(pages), do: max(div(@live_burst * @full_rate_pages, pages), @min_burst)

  @doc "The most pages a room holds before each of them sends fewer messages."
  def full_rate_pages, do: @full_rate_pages

  @doc "The time in which a page's message tokens fill up again, in milliseconds."
  def live_window_ms, do: @live_window_ms

  @doc "The biggest message an app sends, in bytes of JSON."
  def max_bytes, do: @max_bytes

  @doc "The topic of the live room of app `app_id` (`AppApi.app_id/1`) in a group."
  def topic(group_id, app_id), do: "groups:#{group_id}:app_live:#{app_id}"

  @doc "The page asks to be in the live room of its active app."
  def join(socket) do
    socket
    |> assign(:app_live_wanted, AppApi.app_id(socket.assigns.active_alt_description))
    |> sync()
  end

  @doc "The page leaves the live room."
  def leave(socket), do: socket |> assign(:app_live_wanted, nil) |> sync()

  @doc """
  Puts the page in the room it asked for, or out of it, as the page now
  stands. Cheap when nothing changed, so it runs after every change of tab,
  app or access.
  """
  def sync(socket) do
    wanted = wanted_topic(socket)
    current = Map.get(socket.assigns, :app_live_topic)
    if wanted == current, do: socket, else: move(socket, current, wanted)
  end

  defp wanted_topic(%{assigns: assigns} = socket) do
    with app_id when is_binary(app_id) <- Map.get(assigns, :app_live_wanted),
         true <- Phoenix.LiveView.connected?(socket),
         "page" <- AppHost.host(socket),
         %{} <- Map.get(assigns, :current_profile),
         true <- Map.get(assigns, :is_member) == true,
         true <- app_id == AppApi.app_id(Map.get(assigns, :active_alt_description)),
         true <- Show.description_visible?(assigns) do
      topic(assigns.group.id, app_id)
    else
      _not_in_a_room -> nil
    end
  end

  defp move(socket, old, new) do
    if old do
      Presence.untrack(self(), old, socket.assigns.app_live_key)
      Phoenix.PubSub.unsubscribe(PotokIde.PubSub, old)
    end

    socket =
      if new do
        profile = socket.assigns.current_profile
        key = Integer.to_string(profile.id)
        Phoenix.PubSub.subscribe(PotokIde.PubSub, new)

        Presence.track(self(), new, key, %{
          username: profile.username,
          profile_picture_url: Avatars.profile_avatar_url(profile)
        })

        assign(socket, :app_live_key, key)
      else
        socket
      end

    assign(socket, :app_live_topic, new)
  end

  @doc "Who is in the page's room, one row per profile; empty out of a room."
  def profiles(socket) do
    case Map.get(socket.assigns, :app_live_topic) do
      nil -> []
      topic -> room(topic)
    end
  end

  defp room(topic) do
    topic
    |> Presence.list()
    |> Enum.map(fn {key, %{metas: [meta | _]}} ->
      %{
        profile_id: String.to_integer(key),
        username: meta.username,
        profile_picture_url: meta.profile_picture_url
      }
    end)
    |> Enum.sort_by(&{&1.username, &1.profile_id})
  end

  @doc """
  Sends `data` (a JSON object, or its text) to everyone else in the room of
  the page's active app, as the page's viewer. A page outside the room may
  send too: it is a member with the app open, and only hears nothing.
  """
  def broadcast(socket, data) do
    %{group: group, active_alt_description: alt, current_profile: profile} = socket.assigns
    topic = topic(group.id, AppApi.app_id(alt))

    with {:ok, socket} <- take_token(socket, topic),
         {:ok, data} <- decode(data) do
      message = %{data: data, profile_id: profile.id, username: profile.username}
      Phoenix.PubSub.broadcast_from(PotokIde.PubSub, self(), topic, {:app_live, topic, message})
      {:ok, socket}
    end
  end

  # The tokens are kept out of the assigns: a change there would draw the whole
  # group page again after every message, though nothing on it changed.
  defp take_token(socket, topic) do
    now = System.monotonic_time(:millisecond)
    kept = socket.private[:app_live_bucket]

    %{burst: burst, sized_at: sized_at} = size = room_size(kept, topic, now)
    %{tokens: tokens, refilled_at: refilled_at} = kept || %{tokens: burst, refilled_at: now}

    tokens = min(burst, tokens + (now - refilled_at) * burst / @live_window_ms)

    if tokens >= 1,
      do:
        {:ok,
         Phoenix.LiveView.put_private(socket, :app_live_bucket, %{
           tokens: tokens - 1,
           refilled_at: now,
           burst: burst,
           sized_at: sized_at,
           topic: size.topic
         })},
      else: {:error, :rate_limited}
  end

  # What the room's size allows, counted once in a while and not per message.
  defp room_size(%{topic: topic, sized_at: at} = kept, topic, now) when now - at < @size_for_ms,
    do: kept

  defp room_size(_old, topic, now) do
    pages =
      topic |> Presence.list() |> Enum.sum_by(fn {_key, %{metas: metas}} -> length(metas) end)

    %{burst: live_burst(pages), sized_at: now, topic: topic}
  end

  defp decode(text) when is_binary(text) and byte_size(text) <= @max_bytes do
    case Jason.decode(text) do
      {:ok, %{} = data} -> {:ok, data}
      _not_an_object -> {:error, :invalid_value}
    end
  end

  defp decode(%{} = data) do
    case Jason.encode(data) do
      {:ok, text} when byte_size(text) <= @max_bytes -> {:ok, data}
      _too_big_or_odd -> {:error, :invalid_value}
    end
  end

  defp decode(_other), do: {:error, :invalid_value}

  @doc "A message someone else sent to the page's room goes to the frame."
  def deliver(socket, topic, message) do
    if topic == Map.get(socket.assigns, :app_live_topic),
      do: AppHost.push(socket, "app_broadcast", %{message: message}),
      else: socket
  end

  @doc "Someone came into the page's room or left it: the frame gets the new list."
  def presence_changed(socket, topic) do
    if topic == Map.get(socket.assigns, :app_live_topic),
      do: AppHost.push(socket, "app_presence", %{profiles: room(topic)}),
      else: socket
  end
end
