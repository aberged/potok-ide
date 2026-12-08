# Calendar

The group calendar: events once or repeating, answers per occurrence, reminders, public events, `.ics` files, places on a map, and the events apps keep under their own keys. Code: [events.ex](/lib/potok_ide/events.ex) and [lib/potok_ide/events/](/lib/potok_ide/events/), UI in [calendar_state.ex](/lib/potok_ide_web/live/group_live/show/calendar_state.ex) and [calendar_tab.ex](/lib/potok_ide_web/live/group_live/show/calendar_tab.ex).

## Who sees and does what

- Only members see and use a group's calendar. Permissions: `create_events` (every member by default), `manage_events` (change or cancel anyone's), `publish_events` (make an event public; not in the default "everyone" role). Authors change and cancel their own while they are members.
- The root holds every profile, so it holds no events: its calendar shows the events of all the profile's groups, with switches for its groups and for public events, kept in localStorage (`potok:calendar-filters`) and sent back as the connect param `calendar_filters`. Group calendars have no such switches; they can include sub-groups' events.
- **Public events** (`is_public`): every profile sees them in the root calendar and may answer and pick its own reminders; non-members get reminders and change pushes for the occurrences they said going or maybe to. A non-member of a **public** group has its calendar tab only while the group has a public event (`PageRules.calendar?/3`), and sees only those. A link to a public event of a **private** group sends a non-member to the root calendar (`public_event_path/4` in Show).
- A new event is announced in the chat as a card when the author may post (`announce: true` by default).

## Recurrence

[recurrence.ex](/lib/potok_ide/events/recurrence.ex) implements the RFC 5545 rules the calendar offers, so an exported `RRULE` yields the same dates: daily, weekly on chosen weekdays, monthly on the day of the month or the start's nth or last weekday, yearly.

- Dates are computed in the event's `time_zone`, and every occurrence keeps the first one's wall-clock start across DST. That needs a real zone database: the `tz` dependency (`config :elixir, :time_zone_database, Tz.TimeZoneDatabase`).
- An occurrence is named by its local start date: answers (`Response`) and cancelled single occurrences (`excluded_dates`) use it.
- `group_events.live_until` (generated: a one-off's end, a series' last date plus 32 days, `infinity` for an open series) with two partial indexes lets `list_occurrences` skip the past in SQL instead of reading every event a group ever had.

## Reminders

An event has the organizer's offsets (`reminder_minutes`, at most 5, from a fixed list), and each member may pick their own (`MemberSetting`). A member gets theirs or the organizer's, unless they declined that occurrence. All-day reminders count from 09:00 on the day.

- No job library: [reminder_scheduler.ex](/lib/potok_ide/events/reminder_scheduler.ex) ticks every 30 s and once at start (reminders due during a deploy still go out). It runs on every node; [reminders.ex](/lib/potok_ide/events/reminders.ex) takes events `FOR UPDATE SKIP LOCKED`, so nodes never send twice.
- `reminded_through` is the source of truth; `next_reminder_at` is only when to look again. It may be early (a pass sends nothing) but never late, so a writer computing it from an older `reminded_through` stays safe.
- Reminders found more than 10 minutes late are dropped: "starts in 15 minutes" an hour late helps nobody.
- A failed pass is logged and the next runs as usual: crashing would restart it in a loop while the database is away and take the app down.
- The scheduler is off in tests; they call `Events.send_due_reminders/1`.
- Pushes go out in each device's language (`push_subscriptions.locale`, the default locale when nil). See [native push](native-push.md).

## Places and files

An event's place is words, and it may also stand on a map: at a group's place (a link that follows the group, shown only to those who see it) or at a point, area or route of its own. `Events.place/2` is the only reader; details and traps in [map](map.md#event-places).

`/events/:id/event.ics` (`EventIcsController`, signed in, for whoever `Events.get_event/2` lets see the event; [ics.ex](/lib/potok_ide/events/ics.ex)) carries `RRULE` for a series and `GEO` for a place. `sequence` rises when the schedule changes, so calendar apps replace an imported copy.

## Events an app keeps

An app keeps events in its group's calendar under keys of its own ([app_events.ex](/lib/potok_ide/events/app_events.ex); App API `save_event`, `cancel_event`, `set_event_reminders`; SDK `saveEvent`, `cancelEvent`, `setEventReminders`). Naručivanje keeps three per round: the order deadline, the trip to the producer and the handout. See [apps](apps.md).

- `group_events.app_key` (1..64 of `[A-Za-z0-9._:-]`) is unique per group. An app reaches only keyed events, never one a person added. The key is left out of the group history.
- The app acts in its viewer's name and rights: a new event needs `create_events`, a change or cancel the author or `manage_events`. All three calls need membership; saves and cancels are limited per profile (`:app_events`, 120/h).
- `save` gives the whole event every time: one-off and timed only, with words, a point, a description and the organizer's reminders. A new event reads its times in the viewer's zone (`calendar_time_zone`, else UTC) and keeps it.
- App events are never announced in the chat, and app changes and cancels push nobody (`notify: false`): the app tells its people itself, and reminders follow the new time.
- Saving a cancelled keyed event brings it back (`reinstate: true`), members' settings kept. Two pages saving the same new key at once: the unique index refuses the second insert and `save` updates the first.
- An app cannot set another person's reminder, so each viewer sets their own as they act (`set_event_reminders`, nil = back to the organizer's). That is why Naručivanje gives reserves the trip and handout reminders too.
- The event detail says an app keeps it (`#calendar-event-app`).

### Traps

- `GroupAppFrame.handleCall` puts the call's own `id` **last** in the reply: a reply with an `id` of its own (`delete_value` returns the value's id) used to overwrite it, and the SDK timed out after 10 s. `save_event` replies `event_id`, never `id`.
- An app's dev mock calls its server directly and never shows frame-level bugs like that one: check a new call on a real page.
