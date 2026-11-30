defmodule PotokIde.Events.AppEvents do
  @moduledoc """
  The events an app keeps in its group's calendar, each under a key of the
  app's own (`Event.app_key`), unique in the group. Naručivanje keeps three
  for each round this way: the order deadline, the trip to the producer and
  the handout.

  An app reaches only the events it keeps under a key, never one a person
  added. It acts in its viewer's name and with the viewer's rights, which
  `PotokIde.Events` checks: a new event takes `create_events`, a change or a
  cancellation its author or `manage_events`.

  `save/5` gives the whole event every time: a one-off event with a start and
  an end, a place in words and a point, a description and the organizer's
  reminders. A save of a cancelled event brings it back, as a round that was
  cancelled and then restored. The app's events are never announced in the
  chat, and its changes and cancellations push nobody: the app tells its
  people itself, and the reminders follow the new time.

  Every viewer picks their own reminders (`set_reminders/4`), so an app gives
  a reminder to those an event concerns as each of them acts, as Naručivanje
  does for whoever orders or goes for the goods.
  """

  import Ecto.Query, only: [from: 2]

  alias PotokIde.Events
  alias PotokIde.Events.Event
  alias PotokIde.Repo
  alias PotokIde.Social.{Group, Profile}

  @key_format ~r/^[A-Za-z0-9._:-]{1,64}$/

  @doc "Whether `key` can name an app's event: 1 to 64 letters, digits and `._:-`."
  def valid_key?(key) when is_binary(key), do: Regex.match?(@key_format, key)
  def valid_key?(_key), do: false

  @doc "The event the group's app keeps under `key`, cancelled or not."
  def get(%Group{id: group_id}, key) when is_binary(key) do
    Repo.one(from(e in Event, where: e.group_id == ^group_id and e.app_key == ^key))
  end

  @doc """
  Adds the event the app keeps under `key`, or changes it, in `profile`'s
  name. `attrs` has `"title"`, `"starts_at"` and optionally `"ends_at"`
  (ISO 8601 moments; without an end it lasts an hour), `"place"` (words),
  `"point"` (`%{"lat", "lng"}` or nil), `"description"` and `"reminders"`
  (the organizer's, in minutes before the start). A new event reads its
  times in `time_zone` and keeps it; one that exists keeps its own.

  Returns `{:ok, event, created?}`, or `{:error, reason}`: `:invalid` for
  what cannot be read, a changeset for what the event refuses, and
  `:not_permitted`.
  """
  def save(%Profile{} = profile, %Group{} = group, key, attrs, time_zone) when is_map(attrs) do
    case get(group, key) do
      nil -> create(profile, group, key, attrs, time_zone)
      %Event{} = event -> update(profile, event, attrs)
    end
  end

  def save(_profile, _group, _key, _attrs, _time_zone), do: {:error, :invalid}

  defp create(profile, group, key, attrs, time_zone) do
    with {:ok, params} <- params(attrs, time_zone) do
      case Events.create_event(profile, group, params, time_zone,
             announce: false,
             app_key: key
           ) do
        {:ok, event} ->
          {:ok, event, true}

        {:error, %Ecto.Changeset{errors: errors} = changeset} ->
          # The same key from another page a moment earlier: change that one.
          if Keyword.has_key?(errors, :app_key),
            do: save_existing(profile, group, key, attrs),
            else: {:error, changeset}

        {:error, reason} ->
          {:error, reason}
      end
    end
  end

  defp save_existing(profile, group, key, attrs) do
    case get(group, key) do
      %Event{} = event -> update(profile, event, attrs)
      nil -> {:error, :invalid}
    end
  end

  defp update(profile, event, attrs) do
    with {:ok, params} <- params(attrs, event.time_zone),
         {:ok, event} <-
           Events.update_event(profile, event, params, notify: false, reinstate: true) do
      {:ok, event, false}
    end
  end

  @doc """
  Cancels the event the app keeps under `key`, telling nobody. One already
  cancelled stays as it is; `{:error, :not_found}` when there is none.
  """
  def cancel(%Profile{} = profile, %Group{} = group, key) do
    case get(group, key) do
      nil ->
        {:error, :not_found}

      %Event{} = event ->
        if Event.cancelled?(event),
          do: {:ok, event},
          else: Events.cancel_event(profile, event, notify: false)
    end
  end

  @doc """
  Sets `profile`'s own reminders for the event the app keeps under `key`, in
  minutes before its start, or with nil goes back to the organizer's.
  """
  def set_reminders(%Profile{} = profile, %Group{} = group, key, minutes)
      when is_nil(minutes) or is_list(minutes) do
    case get(group, key) do
      nil ->
        {:error, :not_found}

      %Event{} = event ->
        attrs = if is_nil(minutes), do: :default, else: %{"reminder_minutes" => minutes}

        case Events.set_member_reminders(profile, event, attrs) do
          {:ok, _setting} -> :ok
          {:error, %Ecto.Changeset{} = changeset} -> {:error, changeset}
          {:error, _not_a_member} -> {:error, :not_permitted}
        end
    end
  end

  def set_reminders(_profile, _group, _key, _minutes), do: {:error, :invalid}

  # The form's fields of the whole event, its times in `zone`: what the app
  # leaves out is cleared, so a save sets the event as the app sees it.
  defp params(attrs, zone) do
    with {:ok, starts_at} <- moment(attrs["starts_at"]),
         {:ok, ends_at} <- end_moment(attrs["ends_at"], starts_at),
         {:ok, point} <- point(attrs["point"]),
         {:ok, reminders} <- reminders(attrs["reminders"]),
         {:ok, title} <- text(attrs["title"]),
         {:ok, place} <- text(attrs["place"]),
         {:ok, description} <- text(attrs["description"]) do
      start = DateTime.shift_zone!(starts_at, zone)
      finish = DateTime.shift_zone!(ends_at, zone)

      {:ok,
       Map.merge(point, %{
         "title" => title,
         "location" => place,
         "description" => description,
         "place_group_id" => nil,
         "area" => nil,
         "route" => nil,
         "all_day" => false,
         "recurrence" => "none",
         "start_date" => DateTime.to_date(start),
         "start_time" => start |> DateTime.to_time() |> Time.truncate(:second),
         "end_date" => DateTime.to_date(finish),
         "end_time" => finish |> DateTime.to_time() |> Time.truncate(:second),
         "reminder_minutes" => reminders
       })}
    end
  end

  defp moment(value) when is_binary(value) do
    case DateTime.from_iso8601(value) do
      {:ok, moment, _offset} -> {:ok, DateTime.truncate(moment, :second)}
      {:error, _reason} -> {:error, :invalid}
    end
  end

  defp moment(_value), do: {:error, :invalid}

  defp end_moment(nil, starts_at), do: {:ok, DateTime.add(starts_at, 3600)}
  defp end_moment(value, _starts_at), do: moment(value)

  defp point(nil), do: {:ok, %{"latitude" => nil, "longitude" => nil}}

  defp point(%{"lat" => lat, "lng" => lng}) when is_number(lat) and is_number(lng),
    do: {:ok, %{"latitude" => lat / 1, "longitude" => lng / 1}}

  defp point(_point), do: {:error, :invalid}

  defp reminders(nil), do: {:ok, []}

  defp reminders(minutes) when is_list(minutes) do
    if Enum.all?(minutes, &(&1 in Event.reminder_choices(%Event{}))),
      do: {:ok, minutes},
      else: {:error, :invalid}
  end

  defp reminders(_minutes), do: {:error, :invalid}

  defp text(nil), do: {:ok, ""}
  defp text(value) when is_binary(value), do: {:ok, value}
  defp text(_value), do: {:error, :invalid}
end
