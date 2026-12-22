# Potok

<div class="flex flex-row gap-2">
<img src="https://icon.icepanel.io/Technology/svg/Elixir.svg" width="50"/>
<img src="https://upload.wikimedia.org/wikipedia/en/thumb/1/1e/Phoenix_Framework_Logo.svg/1920px-Phoenix_Framework_Logo.svg.png" width="55"/>
<img src="https://www.svgrepo.com/download/374118/tailwind.svg" width="56"/>
<img src="https://img.daisyui.com/images/daisyui/mark-rotating.svg" alt="daisyUI logo" width="44"/>
</div>

Potok is a Phoenix 1.8 and LiveView application for account-based collaboration around profiles, groups, invitations, and posted values. The app is server-rendered, locale-aware, and organized around two states after login: profile selection and profile-scoped group activity. Group chats support replies, threads, reactions, @mentions, file attachments and link previews, groups keep a calendar of events with answers and reminders, and what members may do is set by per-group roles. It also exposes browser-side Potok APIs through LiveView hooks, providing a foundation for Potok-scoped application development on top of group descriptions and values.

## Domain Model

The main concepts in the system are:

* `Account`: the authenticated identity. An account has an email, optional password login, confirmation state, many profiles, one selected `current_profile`, and one `default_profile` used as the fallback profile when no explicit current profile is set.
* `Profile`: the social identity used inside groups. A profile can be `unique` or `shared`, can be linked to one or more accounts depending on sharing rules, and can create groups and values.
* `Group`: a hierarchical collaboration container with a creator profile, memberships, child groups, optional parent relations, and a persisted `home_page` preference that controls which panel opens by default.
* `GroupAltDescription`: an alternative description of a group (text or an app), shown next to the default description kept on the group. It can be limited to roles and can be the group's home description.
* `Value`: content posted by a profile in a group. A chat value can quote another value as an inline reply and carry @mentions, file attachments, reactions and a link preview. A data value (`is_data`) is written by a group app and never shows in the chat.
* `ValueReaction`: one emoji a profile put on a value.
* `ValueAttachment`: a file attached to a chat value. The bytes live in `PotokIde.Storage`.
* `ScheduledValue`: a message a profile wrote in a group to go out at `send_at`, gone once it is sent or cancelled. Its files are in storage already, listed on the row.
* `GroupMembership`: the join entity between profiles and groups. A membership held only through the parent group is marked `inherited`.
* `GroupManifest`: the roles of a group. A group without its own manifest uses the one of its nearest ancestor.
* `GroupRole`: a role of a manifest that allows or denies permissions.
* `GroupMemberRole`: a role held by a member in one group.
* `GroupValueRead`: the last value a profile has read in a group, the base of unread counts.
* `GroupInvitation`: an invitation from one profile to another profile to join a group.
* `GroupAccountInvitation`: a group invitation sent by email, to the account behind the address (`PotokIde.Social.EmailInvitations`). The account picks the profile that accepts it, and an accepted `GroupInvitation` naming it takes its place.
* `GroupJoinRequest`: a pending request from a non-member profile to join a public group, with the roles it would like (`role_keys`), why (`note`) and, while a vote decides it, that poll (`poll_id`).
* `GroupJoinRequestApproval`: the record of an accepted join request and who accepted it, a member (`approver_id`) or a vote (`poll_id`).
* `GroupRoleRequest`: a member's request for roles, holding only the roles still waiting for whoever decides; one per member and group, gone with the membership.
* `GroupRequestDecision`: what became of admission (`role_key` nil) or of one role asked for, `granted`, `declined` or `voted` (with its poll), by whom (nil when the rule put it to a vote) and why.
* `ProfileInvitation`: an invitation to share a `shared` profile with another profile's account. Accepting it links the profile to that account.
* `AccountProfile`: the join entity between accounts and profiles.
* `PushSubscription`: a Web Push subscription or native push token of an account, with the language of the session that saved it.
* `Poll`: a question put to a vote in a group, with the rules of who votes, who sees the results and who sees the details, its deadline and, once it ended, its decision. `PollOption` is an answer with its count, and `PollBallot` that a profile voted and, unless the poll is secret, for what.
* `Notices.GroupFollow`: a profile follows a group, member or not, to receive its notices, with its own switch for their push. `Notices.GroupNotice` is one notice a group sent, and `Notices.GroupNoticeReceipt` that it reached one follower and whether that one read it.
* `Event`: an event in a group's calendar, once or repeating, kept in its IANA time zone, with the organizer's reminders and the chat value that announced it. Its place is words, and on a map the place of a group (`place_group_id`) or a place of its own, a point, an area or a route (`latitude`/`longitude`, `area`, `route`), never both.
* `Events.Response`: a member's answer (going, maybe, not going) for one occurrence of an event, named by its local start date.
* `Events.MemberSetting`: a member's own reminders for an event, in place of the organizer's.
* `Tag`: a tag for groups, profiles, events, values and files. Without an owner it is public; otherwise it is the private tag of its owner profile.
* `Tagging`: one tag on one item. Each item kind has its own column, so deleting the item deletes its taggings.

Invitation behavior:

* Invitations are stored against the invitee profile, not against a specific account.
* If the invitee profile is shared, the pending invitation is effectively shared as well, because all linked accounts access the same profile record.
* Accepting an invitation adds the profile to the target group, so the resulting membership is also shared by every account linked to that profile.

Group access and direct-group behavior:

* Public groups support access requests from non-member profiles, and members ask for roles (`PotokIde.Social.GroupRequests`). Each role of a manifest says how it is had (`group_roles.request_mode`: `closed`, `approve`, `choose` or `vote`, with `request_poll`, a `RequestPoll` of quorum, majority, hours, secrecy and who votes), and a public group how it admits (`groups.join_mode`: `approve`, `choose` or `vote`, with `join_poll`). Admins and members with `manage_join_requests` decide in a dialog on the members tab or the requests page: admit, refuse or put admission to a vote, and give, refuse, put to a vote or leave for later each role, with a reason. Admin is given on request only by an admin, and only by a vote where the group elects its admins. A role or admission the rule puts to a vote raises a poll in the requester's name (`Polls.create_poll_for_request/3`, `polls.from_request`, never deleted); `admit` takes them in as it closes, with the roles asked for. Refusals and failed votes keep the same request back seven days, an account sends at most ten requests an hour (`RateLimit` `:group_request`), a request that waits for them pushes whoever decides it, and whoever asked gets a push for each decision.
* Members with `invite_members` can invite a profile by username or anyone by email. An email goes to the account behind the address as a `GroupAccountInvitation`, with the same answer to the inviter whoever is there: an address without an account gets a new one and a login link, any other account an email and a push, and the person picks the profile that accepts on Invitations.
* Groups persist a `home_page` enum with the values `description`, `chat`, and `subgroups`. The create-group and edit-group panels expose that setting so members can control the default landing panel for a group.
* Opening a group without an explicit tab uses its `home_page`: `description` opens the description panel, `chat` opens the values panel, and `subgroups` opens the sub-groups panel.
* Root groups ignore `home_page` and always open on the sub-groups panel.
* Besides its default description, a group can have up to 20 alternative descriptions (`GroupAltDescription`), managed in the edit-group panel. Each one is markdown, HTML or an app (`uses_api`). When a group has any, the description panel shows them as tabs after the default one, and `?d=<id>` (or `?d=default`) opens one directly. The text of a description holds at most 512 KB, an app's code 4 MB, and a chat message 64 KB.
* An alternative description with `visible_role_keys` is shown only to members holding one of those roles (`everyone` = every member) and to those who can edit the group. Without roles it is shown to everyone who sees the description.
* `home_alt_description_id` makes an alternative description open first instead of the default one. A viewer who cannot see it gets the default.
* In the edit-group panel the default description and the alternative ones can be written through a template (`PotokIdeWeb.PostTemplates`): a form that produces HTML, with the fields kept in a comment on the description's first line. FeedCreator writes the same format, so each opens what the other saved. See `docs/feed-i-feedcreator.md`.
* "Make default" swaps an alternative description with the default one: their contents and names trade places, and each app takes along what it keeps (data values, processes, personal memory, the files sent with its values). A description limited to roles becomes visible to everyone who sees the group once it is the default; the confirm says so.
* Direct groups are derived conversation groups, not a separate invitation flow. Opening `/profiles/:id/direct` finds or creates a private non-root group under the root group for exactly two profiles and then navigates to that group's values tab.
* Direct private groups ignore `home_page` and always open on the values panel.
* Because direct groups are fixed to two members, the group UI hides profile-invite actions, join-request management, and member removal controls for them.
* Groups that use the API (`uses_api`) show a 🧩 badge on the group avatar.

Roles and permissions:

* Every group uses a manifest: its own, or the one of its nearest ancestor that has one. The root group always has one, and its default manifest is fixed.
* The permissions are `post_values`, `attach_files`, `react`, `open_threads`, `create_subgroups`, `invite_members`, `mention_roles`, `manage_join_requests`, `remove_members`, `delete_values`, `create_events`, `manage_events`, `publish_events`, `create_polls`, `vote_polls`, `manage_polls`, `publish_polls`, `send_notices`, `manage_tags` and `edit_group`.
* The built-in `admin` role holds every permission. Every member implicitly holds `everyone`, which by default allows `post_values`, `attach_files`, `react`, `open_threads`, `create_subgroups`, `invite_members`, `mention_roles`, `create_events`, `create_polls` and `vote_polls`.
* For other roles a permission is granted when one of the member's roles allows it and none denies it. `everyone` can only allow.
* Creators become admins of their groups. Admins create roles, give a group its own manifest (a copy of the inherited one) or revert it to the inherited one, and assign roles per group in the members tab.

Member inheritance:

* A sub-group can be set to inherit members (`inherits_members`) when it is created or edited. It then holds every member of its parent with the roles they hold there, and follows the parent as members join or leave and as their roles change, down a whole chain of inheriting groups.
* It can inherit by roles instead (`inherit_role_keys`, picked under the switch from the parent's roles but `everyone`): then only the parent's members who hold one of them come in, still with all their parent roles, and they leave on losing the last of them. A direct member who holds none keeps the membership but gets no parent roles. Narrowing the pick sends away whoever no longer fits, except the editor, whose rows turn direct. Deleting a picked role in the parent (or reverting its manifest) takes it out of the pick; a pick left empty stops inheriting, as if switched off, rather than take every member in.
* Inherited memberships and roles are marked `inherited` and cannot be removed in the sub-group. Members and roles added in the sub-group itself stay when the parent ones go. Turning inheritance off keeps everyone as a direct member.
* Members who arrive through inheritance start with the sub-group's history read.
* Threads always inherit. Groups directly in the root group and direct groups never inherit, as they would hold every profile.

Chat values:

* A reply quotes the value it answers. Clicking the quote jumps to the original, even when it is not loaded, and quotes refresh when the original is edited or deleted.
* "Reply in thread" opens the value's thread: a chat-first sub-group of the value's group, created on first use (one per value, `groups.parent_value_id`). Its "Show original value" link opens the parent chat at that value (`?value=<id>`). Direct groups have inline replies only.
* `@username` and `@role` mentions are resolved against the group's members and its manifest's roles (roles only with `mention_roles`). Mentioned members get a mention push instead of the generic one.
* Reactions are single emoji. The value's author gets a push when someone reacts.
* The first http(s) link of a chat value gets an Open Graph preview card (title, description, site name, image), fetched after posting and cached per URL for 6 hours. The fetcher only connects to public addresses. The author can remove the card.
* The feed holds at most 200 values. Opening a value loads a window around it (ten older, twenty newer), scrolling loads pages of twenty at either end and drops as many at the other, and a button brings the feed back to the newest values.
* Unread counts come from `GroupValueRead`. A group's folder in the sub-groups tree shows the unread values of its whole subtree, and the root group's count is the sum over all groups.
* Opening a chat moves the marker to the newest value (`Social.read_group_chat/2`, one query, no write when nothing is unread) and draws a line above the first value that was unread. When the unread values do not fit on the screen the chat opens with the line at the top; more of them than a page load around the first. A profile with no marker gets no line; only members get markers, and an empty chat read gets one at 0.
* Rows of the sub-groups list show the group's newest value to members (`Social.last_chat_previews/1`, `ValuePreview`). New values bring their preview in the unread broadcast; editing or deleting the newest one sends `{:group_last_value_changed, ...}` on the group's unread topic.
* The magnifier in the header searches the chat (`Social.search_group_values/3`): `values.content_folded` (the content through `potok_fold/1`, a generated column, NULL for app data) against the folded term, each chat read from its newest value through its id index under a 3 s timeout, 20 at a time, `RateLimit` `:value_search`. Members also search the threads right below the group that they are in. Matches are lit with `TextFold`, the same fold in Elixir, which a test holds to the SQL one.
* A member can schedule a message (`PotokIde.Social.ScheduledValues`): "Schedule message" in the composer's + menu, or the send button held or right-clicked, asks for the time, and the composer's own form then sends itself, as files upload only with it. `PotokIde.Social.ScheduledValues.Scheduler` runs on every node, sets its timer for the next one, and takes each with `FOR UPDATE SKIP LOCKED` in a transaction of its own, in which the row goes and the value is written (`Social.insert_scheduled_value/5`), so it is sent once and everything about it is checked at that moment. Past an hour late, or refused, it keeps its row with `failure` and its author gets a push. It leaves the author's read marker before what others wrote and they have not read. History never follows the table.

Files:

* Members with `attach_files` can attach up to 10 files of up to 100 MB each to a value (limits from `ATTACHMENT_MAX_FILES` and `ATTACHMENT_MAX_FILE_SIZE_MB`). A value may carry only files.
* Images, video and audio are shown in place; other files are download rows.
* `GET /files/:id` serves a file only to members of its group, either by redirecting to a short-lived signed URL or by sending it with a sandboxing CSP.
* A picture a description's template takes from the device is posted to the group's chat as a value with the file. `GET /pictures/:token` serves it by its signed address; a logged-in viewer's current access is checked too, while non-members and sandboxed apps that send no session keep the token as the proof. The description stores `/pictures/i/<id>`, and the page signs it while drawing the description, so the link works for 30 days and a copy someone kept dies days after it was last shown. An app's or a site's own picture keeps an address with no age, because Potok does not draw that code again.
* The Files tab lists a group's files newest first, or shows the group and its visible sub-groups as folders.
* `PotokIde.Storage.Local` keeps files in `./uploads` in dev and test. `PotokIde.Storage.S3` keeps them in an S3-compatible bucket (Tigris on Fly, R2, S3) when `BUCKET_NAME` is set; browsers upload to it directly with presigned URLs. Without an adapter attachments are off.
* Deleting a value or a group deletes its stored files.

Sub-groups:

* The sub-groups tab has a list and a folder view (`?view=tree`). The folder view shows the whole tree below the group, up to 10 levels and 500 groups.
* Each row of the sub-groups tab has a menu with the sections and the options of that group (`GroupMenu`). It is worked out when opened, from the viewer's access to that group.
* "Create sub-group" opens a menu of presets (`CreateMenu`, `GroupPresets`): chat, folder, feed, polls, form, map, ordering, budget, site, page, projects and flyers. The root offers no map, as it has a map of its own (`GroupPresets.keys_for/1`; `Social.create_group_from_preset/5` refuses it too). The full form stays a link away. The feed, polls, form, map, ordering, budget, site, projects and flyers presets read their apps from `priv/apps`, which `mix potok.sync_apps` copies from the builds of `potok-feed`, `potok-feed-creator`, `potok-glasanje`, `potok-forme`, `potok-mapa`, `potok-mleko`, `potok-budzet`, `potok-sajt`, `potok-projekti` and `potok-flajeri`. A group keeps the copy it was made with; when Potok has a newer build, Edit group, Description, offers "Refresh to the newest" (`Social.refresh_app/3`), which replaces only the code (a Feed takes its `.feed`'s FeedCreator along) and leaves the app's data where they are. Potok knows a copy by the `<meta name="potok-app" content="potok-feed">` tag its builds carry, or an older build by its fingerprint in `priv/apps/builds.json` (`mix potok.app_builds`, which `sync_apps` runs); an app it does not know is never replaced.
* Thread groups are marked, and a threads toggle hides or shows them.

Map:

* A group can have a place (`Group.latitude`, `longitude`, `pin_icon`): both coordinates or neither, set on its Location card by whoever may edit it, with a pin from `PotokIde.Social.GroupPins` or its kind's.
* The root's map tab (`/groups/:root/map`, `RootMapState`) shows every group with a place the profile sees, at any depth, threads and direct conversations aside: its memberships, and public groups under the root's "Public groups" switch, the same switch as in the sub-groups tab. It narrows by membership or authorship, kind, name, the pins groups show (any of those picked in the **Pin** menu, by section of the picker) and a time frame: the last 24 hours, 7 or 30 days, 12 months, any time, or dates in the viewer's zone, counted from when a group appeared (`COALESCE(published_at, inserted_at)`) or from its newest message (`last_value_at`). It opens on any time; only the switch is remembered. A search by name, there, in the sub-groups and in the area menu, goes through `NameSearch`: `groups.name_folded` and the term both pass the database's `potok_fold/1` (lower case, Latin, no diacritics, Serbian Cyrillic letters and digraphs spelled out), and `%`/`_` are escaped.
* The browser draws the map (`root_map.js`, Leaflet) and asks for its view as it moves. `Social.list_map_cells/4` gathers the groups on a Web Mercator grid of cells about 64 pixels wide, so a reply holds a few hundred pins and clusters however many groups there are. The map's queries run under a 4-second statement timeout, without JIT. A tap on a pin opens the group's sheet (`GroupLive.Sheet`, which under the root takes any group the viewer sees); a cluster that cannot spread any further lists its groups.
* A group's place can be an area (`Group.area`, PostGIS `geometry(MultiPolygon, 4326)`, `PotokIde.Social.GroupAreas`): a border drawn on the Location card (`area_editor.js`) or read from a GeoJSON file in the browser, which never reaches the server as a file. The border goes to the server on its own (`edit_group_area`), not with the form, and the server checks it and puts the area's pin inside it (`ST_MaximumInscribedCircle`), so every query by pin works for areas too. An area holds a group when it holds the group's pin and, for another area, is the bigger one. Every place shows the areas the viewer sees around it ("Lies in"), on the description and in the sheet.
* On the root's map an area is only the shape of its group: one set of groups, the ones the filters keep (`Social.map_placed/4`, `Visibility.listed_sql/2`), gives the pins, the borders, the count and the box of "Show all", the list of a crowded spot and the areas a tap lists. An area's pin is in the clusters like any other, and once the area is about 64 pixels wide, two pins, its border is drawn under the pins as well (`groups.area_span`); the chosen areas of the area filter stay outlined (`ctx`) whatever the filters. Postgres keeps each area's size, box and width as generated columns, so no map query reads a border for them. Borders come once per level of detail (`root_map_shapes`, `ST_SimplifyPreserveTopology`), kept on the server by `AreaShapes` (ETS, ~64 MB, least recently used out) and cached in the browser. Three layers (places, areas, routes) are switched on the map and remembered in the browser. A tap off the pins lists the areas there (`root_map_here`), an area filter keeps the pins inside chosen areas and dims the rest, and `?area=ID` opens the map on an area.
* A group's place can also be a route (`Group.route`, PostGIS `geometry(MultiLineString, 4326)`, `PotokIde.Social.GroupRoutes`): a line drawn on the Location card (`route_editor.js`) or read in the browser from a GPX, KML or GeoJSON file (`route_files.js`). It goes to the server on its own (`edit_group_route`), which checks it and puts the pin at its start; a place is a point, an area or a route, never an area and a route at once (`groups_route_check`). A route lies in every area it passes through (`GroupAreas.areas_along/3`): its page says "Passes through", with its length (`groups.route_length`, metres along the Earth's surface), and the area filter keeps it. On the root's map its pin is in the clusters, and once it is about 64 pixels wide its line is drawn over the areas (`groups.route_span`, its own budget of 150 lines), fetched and cached like a border; a tap on the line opens the group, and `?route=ID` opens the map on one route, drawn whatever the filters.
* `?place=ID` opens the root's map on one group's place and `?event=ID` on a calendar event's (`Events.place/2`), with the event's card: from any time, fitted to the place, whose pin stands out with a pulsing ring whatever the filters (an area or a route is outlined as well; an event's own area or route is sent once, when the map asks for it, `root_map_focus_shape`). Only the map tab reads them, as the calendar has an `event` of its own; a group or an event the viewer cannot see, or a cancelled event, changes nothing. A group's page links to its place, as an area's and a route's do: to the map of its parent when that parent is a map app in Potok's newest build (`/groups/P?place=G`, which its `getMapConfig` reads as `focus`), and otherwise to the root's map.
* `?point=LAT,LNG&group=ID&label=TEXT` opens the root's map on a point an app keeps (`openMap`), such as a farm or where goods are handed out: a pin with the group's picture whatever its own pin, and a card with its name, the label (one line, at most 80 characters) and **Open group**. The group's own place stays as it is and is not outlined; a group the viewer cannot see leaves a plain pin and the label only, and a point with neither has no card. `?event=` and `?place=` win over it.
* A Map app (`potok-mapa`, the "Map" preset) shows the places of the groups right under its own; see [docs/mapa.md](docs/mapa.md).

Tags:

* Groups, profiles, events, values and files can carry tags (`PotokIde.Tags`). The `#` button on an item opens its tags: the current ones, a field with suggestions and, for those who may, a private/public switch.
* A private tag belongs to one profile, which can put it on anything it can open (a group it sees, the values, files and events of its groups, any profile). Only that profile sees it, so every account sharing a profile sees its private tags. Private tags stay until their owner deletes them on the tags page.
* A public tag is seen by everyone who can open the item. Public tags are one vocabulary for the whole app: a public tag is created when it is first used, and lists and suggestions show only those still on some item.
* Public tags on values, files and events need `manage_tags` in the item's group; on a group, `manage_tags` in that group or in its parent. Admins hold it, and they can give it through a role. A profile's public tags are put on it by the profile itself, from its edit page or its row in a members list.
* An item carries at most 10 public tags and 10 private tags per profile.
* `/tags` lists the profile's private tags (to rename or delete) and the public tags in use. `?t=3,7` shows what carries every one of the tags and the profile can open, by kind (`kind=groups|values|files|events|profiles`), optionally inside one group and its sub-groups (`group=12`; for profiles, its members). Clicking a tag anywhere opens it there, and a group's menu links to its tags and to the tags page limited to it.
* Changes to public tags reach the open pages of the item's group live.

Calendar:

* The calendar tab (`/groups/:id/calendar`) shows a month (`?month=2026-11`) or that month as a list (`mode=list`), and an open occurrence (`event=12&on=2026-11-07`). Only members see it. Other groups can include the events of the sub-groups the profile is a member of; the root group's calendar ("My calendar") shows the events of every group the profile is a member of.
* Members with `create_events` add events, except in the root group. Authors change and cancel their own events while they are members; `manage_events` changes anyone's. A cancelled event leaves the calendar and its chat card says it was cancelled. A single occurrence of a repeating event can be cancelled as well.
* Events happen once, all day or repeatedly: every N days, weeks (on chosen weekdays), months (on the start's day of the month, or its nth or last weekday) or years, optionally until a date. The rules follow RFC 5545, so an exported RRULE yields the same dates.
* Times are kept in the event's IANA zone (the creator's browser zone, through the `tz` database), so repeats keep their wall-clock time across daylight saving changes. Pages show times in the viewer's zone, which the browser sends when the LiveView socket connects.
* An occurrence is named by its local start date. Members answer going, maybe or not going per occurrence. Answers to come are dropped when the event's time changes, or when their date is no longer an occurrence.
* A new event can be announced in the group's chat: a chat value that shows the event's card, counts as unread and sends members a push. Members are also told when an event's time, place or repeat rule changes, and when the event or one of its occurrences is cancelled.
* The organizer picks the event's reminders (from "when it starts" to a week before; for all-day events counted from 09:00 on the day), and every member can pick their own or turn them off. Members who declined an occurrence get no reminder for it.
* `PotokIde.Events.ReminderScheduler` runs on every node and sends due reminders every 30 seconds. It takes events with `FOR UPDATE SKIP LOCKED`, so no reminder is sent twice, and drops reminders found more than 10 minutes late (say, after a deploy).
* Push notifications about events are written in the language each device saved its push subscription with; the browser saves it again when the language changes.
* An event's place is words, and it can also stand on a map: at the place of a group the author sees, picked from a menu of groups with a place, nearest first (`GroupPlaces.search/4`), where it follows the group, or at a place of its own drawn on a small map: a point, an area or a route, as on a group's Location card (the same `LocationPicker` with the event form's own server events, and the parts both share in `LocationEditor`); an area keeps its pin inside it and a route at its start. Whoever does not see the group sees only the words (`Events.place/2`), and deleting the group leaves the words. The event's page links to the root's map on its place.
* `GET /events/:id/event.ics` downloads an event for Google, Apple or Outlook calendars, with a `GEO` line for its place as the one who asks sees it.

Polls:

* A poll lives on the server (`PotokIde.Polls`), so its card in the chat, the polls tab and an app all read one record, and none of them can show more than `PotokIde.Polls.Rules` allows. A viewer gets a `PotokIde.Polls.View`, in which what they may not see is nil.
* Members with `create_polls` start polls, except at the root and in direct conversations. A poll in the chat also needs `post_values`. The organizer, while a member, and those with `manage_polls` end, change, reopen and delete a poll, within what a decision that changes roles allows. A poll's message and the poll go together: deleting either deletes both, with the votes.
* Each poll lists the roles that vote, that see the results and that see the details. `"everyone"` is every member, and an empty list leaves a thing to the organizer and those with `manage_polls`, who always see the results and details. Results show always, after voting or at the end; details always or at the end.
* Once a ballot is in, only the deadline and the reminder can change, as voters saw the rest; in a decision that changes roles only the reminder.
* One account gives one vote, whichever of its profiles it uses (`poll_ballots.account_id`). A poll says whether unique profiles vote (`polls.unique_votes`) and how a profile that several accounts really share does (`polls.shared_votes`): once on its own (`as_one`), each holder through it on their own account (`each_holder`, `poll_ballots.by_holder`), or not at all; somebody always votes (`polls_votes_check`). `PotokIde.Social.Identity` holds the rule (`voter/5`, `counted_voters/5`). Lists go by profile, as the account is what would tie two profiles together.
* A secret poll keeps no answers on its ballots, only the count on each answer. A vote cannot change, no counts show to anyone before the end, nothing reopens it, and it takes no answers from members. A check in the database holds this too. A crash report would print the event being handled, so `poll_vote` catches errors and logs only their kind, and `option_ids` is among `:filter_parameters`.
* A public poll, which takes `publish_polls` and a public group (`Group.guest_preview?/1`), also takes the votes of signed-in non-members, at most 10 a minute per profile and group. It has no quorum or decision, as anyone may vote. Others outside see the question of a poll for members in an open chat, and no more.
* A poll with one answer per vote can have a decision: the most votes, a majority of the votes, two thirds of them, or a majority of those who may vote, with a quorum. It is worked out in whole numbers as the poll closes and written down, with how many could vote, so that a later change of members leaves it as it was.
* A poll can let members add answers, up to 30 in all. Those who manage it remove answers without votes.
* A poll's decision can change roles (`polls.effect`, `PotokIde.Polls.Effects`): `grant` or `revoke` a role of the member it names (`effect_profile_id`), carried out when the answer that approves (`poll_options.approves`) wins; `elect` one of its candidates (`poll_options.profile_id`) to a role, with `effect_replace` taking it from its other holders; `end_elections`; or `admit`, which only a request raises. Voters see it on the card before they vote. It is carried out by `Polls.close_locked/3`, in the transaction that closes the poll, and never stops the closing: what came of it is `polls.effect_status`, and a role it gave keeps the poll (`group_member_roles.poll_id`). A role held through the parent is not taken, and the last admin stays. Such a poll is put to everyone, takes one answer, is decided by a majority with a quorum and ends at its deadline (`polls_effect_check`): it is not closed early, reopened or deleted, nor is its message once it has a vote (`Polls.decision?/1`). In a group of its founders only an admin raises one; where the group elects its admins, anyone with `create_polls`. Members stand in an election by adding themselves as an answer.
* A group can elect its admins (`groups.elects_admins`, `Social.set_elects_admins/3`): an admin switches it on, the admins it has stay until an election with `effect_replace` (as **Raspiši izbore** sets it) takes their place or a decision takes the role, Admin is then given and taken only by decisions, an admin is removed only so, and only a decision (`end_elections`) switches it off. Not at the root, in direct conversations or in threads.
* A process drawn in Potok puts such a poll to the group with its step `pollTask` and waits for its end, which wakes the run (`polls.process_instance_id`); what came of it is read as `poll_1.outcome`, `passed`, `winner`, `voters`, `eligible` and `applied`. A poll that only asks has `passed` whichever answer won, so the editor puts the condition `poll_1.winner = "Yes"` after it, about its first answer (`GraphEdit.poll_condition/1`). Deleted before its end, it fails the run that waits for it (`poll_gone`), to be taken up again. Cancelling the run, alone or with its process, ends a poll that only asks; a decision goes on to its deadline. Its decision may `grant` or `revoke` a role of whoever started the run or of a username a text gives. The process holds no more than `everyone`: the poll carries the role over, in a group of its founders only while the process's owner is an admin, and only an editor who may raise such a decision saves or switches on a drawing that has one.
* Votes reach open pages over `group_polls:<id>` with the counts in the message, into a style sheet of the page (`Components.poll_tally_css/1`), so a vote costs an open page no query and sends no message again. Only polls the viewer may see the counts of take them. What else changes a card goes through `Social.refresh_value/1`.
* The polls tab (`/groups/:id/polls`) lists open, waiting and finished polls (`?status=`), and an open poll beside them (`poll=12`), with statistics for those who see the details: turnout, who voted for what, by role, the course of the voting, who has not voted and a reminder for them, at most once an hour. The section shows once a group has a poll, and the group's menu leads there before that. The root's tab ("My polls") gathers the viewer's groups and public polls, with two switches the browser keeps.
* `PotokIde.Polls.Scheduler` runs on every node and every 30 seconds closes polls past their deadline and sends reminders, with `FOR UPDATE SKIP LOCKED`. A vote checks the time itself, so a deadline holds to the second.
* `GET /polls/:id/results.csv?part=results|voters` downloads a poll for those its rules show that part to.

Following and notices:

* Anyone who may see a group follows it with its bell: a public group any signed-in profile, a private one its members. The root, direct conversations and threads are not followed (`Notices.followable?/1`). Members do not follow by themselves.
* Those with `send_notices` (admins hold it) send notices from the group's Notices tab (`/groups/:id/notices`): one text of up to 2,000 characters, markdown like a message, never edited. The author, or anyone with `send_notices`, deletes one, and it goes from everyone who received it. A group sends at most 10 an hour (`RateLimit` `:group_notice`).
* A notice is written as a receipt for every follower who may see the group when it is sent, never for its author, in the same transaction (`INSERT ... SELECT`). What was received stays after unfollowing; a later follower finds the older notices on the group's tab.
* The tab lists everything the group sent to everyone who sees the group; the author shows only to its members. It joins the group's section bar once the group sent a notice and the bar has room (at most six sections); the bell and the group's menu always lead there.
* Unread receipts are a counter of their own in the header (`#nav-notices-link`), apart from unread messages, counted in the badges' one query (`Social.nav_counts/2`). `/notices` lists the received notices and reads them all, and the group's tab reads that group's.
* A push goes to the devices of a follower's accounts while both its follow (`push`) and its profile (`notice_push`, the switch in Settings) allow it, never to the accounts of the author's profile. It opens the notice on the group's page.
* Pages hear of notices over topics of their own, `notices:<profile_id>` and `group_notices:<group_id>`, as some LiveViews do not know every message of `profiles:` and `groups:`.

Relationship summary:

```text
Account 1----* AccountProfile *----1 Profile
Account 1----0..1 current_profile -> Profile
Account 1----0..1 default_profile -> Profile
Account 1----* PushSubscription

Profile 1----* GroupMembership *----1 Group
Profile 1----* GroupMemberRole *----1 Group
Profile 1----* GroupValueRead *----1 Group
Profile 1----* created_groups
Profile 1----* values

Group 1----* child_groups
Group 1----* values
Group 1----0..1 GroupManifest 1----* GroupRole
Group 1----* GroupAltDescription
Group 1----* Event
Group 0..1----1 parent_group
Group 0..1----1 parent_value (thread groups)

Value 0..1----1 parent_value (reply)
Value 1----* child_values
Value 1----* ValueReaction
Value 1----* ValueAttachment
Value 1----0..1 Event (announcement)

Group 1----* Notices.GroupFollow *----1 Profile
Group 1----* Notices.GroupNotice 1----* Notices.GroupNoticeReceipt *----1 Profile

Event 1----* Events.Response *----1 Profile
Event 1----* Events.MemberSetting *----1 Profile

Tag 0..1----1 owner (Profile, private tags)
Tag 1----* Tagging *----1 Group | Profile | Event | Value | ValueAttachment

GroupInvitation belongs_to group, inviter(profile), invitee(profile)
GroupAccountInvitation belongs_to group, inviter(profile), account
GroupJoinRequest belongs_to group, requester(profile), poll
GroupJoinRequestApproval belongs_to group, requester(profile), approver(profile) | poll
GroupRoleRequest belongs_to group, profile (a membership)
GroupRequestDecision belongs_to group, profile, decider(profile), poll
ProfileInvitation belongs_to profile, inviter(profile), invitee(profile)
```

Default profile behavior:

* The first profile created for an account becomes both its `current_profile` and `default_profile`.
* Later profile creation does not overwrite either selection.
* If `current_profile` is cleared, the web layer falls back to `default_profile` for profile-scoped behavior.

Avatar behavior:

* Profile avatars are resolved from `profile_picture_url` only when it is a non-empty string.
* When a profile has no avatar URL (or an empty URL), the app uses `GET /avatar/profile/:id` to render initials.
* An address of a profile's picture carries a signature (`s`, `PotokIdeWeb.Avatars`); without it the route answers with the same drawing of nobody for any id.
* Group avatars are served from `GET /avatar/group/:id` the same way, from `group_picture_url` or the group's initials.
* The nav bar updates this avatar source during profile switches through the `phx:current_profile_updated` event which always carries the signed address, so changing from a profile with a URL to one without a URL immediately shows its initials.
* Push-notification avatar fields follow the same fallback route strategy and are converted to absolute URLs before sending FCM payloads.

## Quick Start

### Local development

Prerequisites:

* Elixir `~> 1.15` as declared in `mix.exs`
* Erlang/OTP compatible with your Elixir installation
* PostgreSQL running locally
* Node.js and npm (required because `mix assets.setup` runs `npm install` in `assets/`)

For the smoothest release parity, use an Elixir and OTP pair that is compatible with the included Docker build, which currently uses Elixir `1.18.2` and OTP `27.3.4`.

Recommended local versions:

* Node.js `20+`
* npm `10+`

Default local database settings:

* username: `postgres`
* password: `postgres`
* hostname: `localhost`
* development database: `potok_ide_dev`
* test database: `potok_ide_test`

If your local PostgreSQL setup differs, update `config/dev.exs` and `config/test.exs` before running setup.

1. Install dependencies, create the database, run migrations, and build assets:

 ```sh
 mix setup
 ```

   The first run may take longer because `mix assets.setup` installs npm dependencies in `assets/`.

1. Start the application:

 ```sh
 mix phx.server
 ```

1. Open `http://localhost:4000`.

`mix phx.server` starts the Phoenix endpoint together with the configured Tailwind and esbuild watchers from `config/dev.exs`.

The seed script gives a fresh database an account to log in with: `dev@example.com` with the password `hello world!` at `/accounts/log-in/password`, its profile `dev` and a private group `Probna grupa`. Running it again keeps what is already there.

### Common commands

* `mix test` runs the test suite.
* `mix ecto.reset` drops and recreates the local database.
* `mix run priv/repo/seeds.exs` runs the seed script manually.
* `mix assets.setup` installs the pinned Tailwind and esbuild binaries used by the project.
* `mix assets.build` rebuilds Tailwind and esbuild assets.
* `mix precommit` runs the main verification alias: compile with warnings as errors, unlock unused deps, format, and test. It ends with `mix potok.sync_reminder`, which never fails and names the landing page or the domain map when changed app code left them untouched.

### Capacitor wrapper

Potok now includes Capacitor wrappers in `assets/` for both Android and iOS.

Important architecture note:

* Potok is a Phoenix LiveView application, so the Capacitor shell does **not** run a standalone static build of the app.
* The native WebView loads a running Phoenix server through Capacitor's `server.url` setting.
* By default the Capacitor config uses `http://10.0.2.2:4000` when syncing Android and `http://localhost:4000` when syncing iOS.
* Use `CAPACITOR_SERVER_URL` for a shared override, or `CAPACITOR_ANDROID_SERVER_URL` and `CAPACITOR_IOS_SERVER_URL` for platform-specific overrides.
* Magic-link emails now include a standard HTTPS deep link at `https://potok.rs/accounts/log-in/<token>?app=1`, which is used for both Android App Links and iOS Universal Links.

Files and commands:

* Capacitor config: `assets/capacitor.config.ts`
* Android project: `assets/android`
* iOS project: `assets/ios`
* Sync native project after config changes: `cd assets && npm run cap:sync:android`
* Sync iOS project after config changes: `cd assets && npm run cap:sync:ios`
* Open Android Studio: `cd assets && npm run cap:open:android`
* Open the iOS project in Xcode: `cd assets && npm run cap:open:ios`
* Run on a connected emulator or device: `cd assets && npm run cap:run:android`
* Run on an iOS simulator or device from macOS: `cd assets && npm run cap:run:ios`

Development workflow:

1. Start Phoenix locally with `mix phx.server`.
1. In another shell, set `CAPACITOR_SERVER_URL` if you are not using the platform default.
1. From `assets/`, run `npm run cap:sync:android`.
1. Open or run the Android app with one of the Capacitor scripts above.

Examples:

```powershell
# Android emulator against local Phoenix server
Set-Location assets
$env:CAPACITOR_SERVER_URL = "http://10.0.2.2:4000"
npm run cap:sync:android
npm run cap:open:android
```

```powershell
# Physical device on the same LAN
$env:PHX_DEV_BIND_ALL = "true"
mix phx.server

Set-Location assets
$env:CAPACITOR_SERVER_URL = "http://192.168.1.50:4000"
npm run cap:sync:android
npm run cap:run:android
```

For production, point `CAPACITOR_SERVER_URL` at your deployed HTTPS endpoint before syncing.

Example iOS simulator flow on macOS:

```sh
cd assets
CAPACITOR_SERVER_URL=http://localhost:4000 npm run cap:sync:ios
CAPACITOR_SERVER_URL=http://localhost:4000 npm run cap:open:ios
```

Magic-link login in the native apps:

1. Start the Capacitor app against the same backend you want to use for login.
1. Request a magic link from the login screen in the app.
1. In the email, tap the `https://potok.rs/accounts/log-in/...?...` app link to reopen the Potok app.
1. The app will navigate its WebView to the existing `/accounts/log-in/:token` screen on your configured backend.
1. Confirm the login on that screen so the Phoenix session cookie is created inside the app WebView.

Older `potok://login/...` links are still handled by the app for backward compatibility, but new emails use standard HTTPS deep links so they are clickable in mail clients and can be claimed by both Android and iOS.

iOS Universal Links notes:

* the app serves `/.well-known/apple-app-site-association` and `/apple-app-site-association`
* the generated iOS app enables the `applinks:potok.rs` associated domain in `assets/ios/App/App/App.entitlements`
* set `IOS_APP_LINK_TEAM_ID` in production so the association file can publish the real Apple app identifier
* if you need to override the generated identifier directly, set `IOS_APP_LINK_APP_ID`; otherwise the server composes it from `IOS_APP_LINK_TEAM_ID` and `IOS_APP_LINK_BUNDLE_ID`

### PWA push notifications

Potok now includes Web Push subscription support for the installable PWA.

Required environment variables:

* `WEB_PUSH_VAPID_SUBJECT`
* `WEB_PUSH_VAPID_PUBLIC_KEY`
* `WEB_PUSH_VAPID_PRIVATE_KEY`

You can generate a VAPID keypair with:

```sh
mix potok.gen.vapid_keypair
```

### Capacitor push notifications

The same account settings screen at `/accounts/settings` now also manages native push notifications for the installed Android and iOS apps.

Android setup requirements:

* install the Capacitor push plugin in `assets/` with `npm install @capacitor/push-notifications`
* place your Firebase `google-services.json` file in `assets/android/app/google-services.json`
* run `cd assets && npm run cap:sync:android` after changing Capacitor or Android notification config

iOS setup requirements:

* in Apple Developer, enable `Push Notifications` for the bundle identifier used by the signed app
* in Firebase Console, add the iOS app for that bundle identifier and upload an APNs auth key under Cloud Messaging
* replace `assets/ios/App/App/GoogleService-Info.plist` with the real Firebase-generated file before building a signed app
* the iOS app now forwards APNs registration to Capacitor and publishes the Firebase Messaging token from `assets/ios/App/App/AppDelegate.swift`
* the iOS target now includes `aps-environment` in `assets/ios/App/App/App.entitlements`; Debug uses `development` and Release uses `production`
* run `cd assets && npm run cap:sync:ios` after changing Capacitor or iOS notification config

Server-side Firebase configuration:

* either set `FIREBASE_SERVICE_ACCOUNT_JSON` to the full service-account JSON document
* or set all of `FIREBASE_PROJECT_ID`, `FIREBASE_CLIENT_EMAIL`, and `FIREBASE_PRIVATE_KEY`
* optionally set `FIREBASE_TOKEN_URL` if you need a non-default Google OAuth token endpoint
* optionally set `FIREBASE_CHANNEL_ID` to override the default notification channel id (`potok-default`)

Once the relevant browser or Firebase credentials are configured, `/accounts/settings` exposes the shared enable, disable, and test notification controls for the PWA and the installed native apps.

### Share to Potok

Potok appears in the system share sheet of the native apps and of the installed web app on Android. Shared text, links and files stay on the device until a group is picked on `/share`; the group's composer then takes them into its usual upload, so the file count, size and `attach_files` checks are the composer's own. `assets/js/share_inbox.js` reads the share from one of three places:

* Android: `SEND` / `SEND_MULTIPLE` intent filters on `MainActivity` and `ShareInboxPlugin.java`, which copies shared files into the app cache
* iOS: the `ShareExtension` target (`assets/ios/App/ShareExtension/`), which copies them into the App Group container `group.rs.potok.ide` and opens `potok://share/<id>`; `App/ShareInboxPlugin.swift` reads them from there
* installed web app: `share_target` in `priv/static/manifest.webmanifest`; the service worker keeps the post in IndexedDB (`POST /share-target` is the text-only fallback)

Native changes need a new app build. iOS setup in Apple Developer:

* enable `App Groups` on the app's identifier and add the group `group.rs.potok.ide`
* register the identifier `rs.potok.ide.share` with the same App Group
* regenerate the app's App Store provisioning profile and create one for `rs.potok.ide.share`; the workflow takes the second one from `IOS_SHARE_PROVISION_PROFILE_BASE64` and `IOS_SHARE_PROVISION_PROFILE_NAME`

### Signed release APKs via Gradle

The Android project is now set up so `assembleRelease` produces a signed APK and `bundleRelease` produces a signed Android App Bundle when the signing values are provided in `assets/android/release-signing.properties`, as Gradle properties, or as environment variables.

Required signing keys:

* `POTOK_UPLOAD_STORE_FILE`
* `POTOK_UPLOAD_STORE_PASSWORD`
* `POTOK_UPLOAD_KEY_ALIAS`
* `POTOK_UPLOAD_KEY_PASSWORD`

Recommended setup:

1. Copy `assets/android/release-signing.properties.example` to `assets/android/release-signing.properties`.
1. Fill in your keystore path, alias, and passwords there.

The real `release-signing.properties` file is gitignored, so you do not need to put signing secrets in shell history.

Example PowerShell flow:

```powershell
Set-Location assets
$env:CAPACITOR_SERVER_URL = "https://potok.rs"
npm run cap:sync:android

Set-Location android
.\gradlew.bat assembleRelease
```

The signed APK will be written to `assets/android/app/build/outputs/apk/release/`.

If you need an Android App Bundle (`.aab`) for Play Console upload, run:

```powershell
Set-Location assets
$env:CAPACITOR_SERVER_URL = "https://potok.rs"
npm run cap:sync:android

Set-Location android
.\gradlew.bat bundleRelease
```

The signed AAB will be written to `assets/android/app/build/outputs/bundle/release/app-release.aab`.

If any of the signing values are missing, Gradle now fails release builds with a clear error instead of silently producing an unsigned release artifact.

### Optional debug signing properties

The Android project can also load debug signing values from `assets/android/debug-signing.properties`.

Required debug signing keys:

* `POTOK_DEBUG_STORE_FILE`
* `POTOK_DEBUG_STORE_PASSWORD`
* `POTOK_DEBUG_KEY_ALIAS`
* `POTOK_DEBUG_KEY_PASSWORD`

Recommended setup:

1. Copy `assets/android/debug-signing.properties.example` to `assets/android/debug-signing.properties`.
1. Fill in the debug keystore path, alias, and passwords there.

If `debug-signing.properties` is absent, Android Gradle Plugin falls back to its normal default debug keystore behavior. If the file is present but incomplete, debug builds fail with a clear error.

### Development behavior

The default development configuration includes:

* local email delivery through `Swoosh.Adapters.Local`
* mailbox preview at `http://localhost:4000/dev/mailbox`
* LiveDashboard at `http://localhost:4000/dev/dashboard`
* live asset rebuilding through Phoenix endpoint watchers
* file attachments stored on disk in `./uploads` (git-ignored)

### Production email delivery

Production mail delivery is configured at runtime through `MAILER_ADAPTER`.

If `MAILER_ADAPTER` is omitted, the app defaults to `mailgun`.

For Gmail API delivery:

* set `MAILER_ADAPTER=gmail`
* set `MAILER_FROM_EMAIL`
* optionally set `MAILER_FROM_NAME` (defaults to `Potok`)
* either set `GMAIL_API_ACCESS_TOKEN`
* or set both `GMAIL_CLIENT_ID` and `GMAIL_CLIENT_SECRET`
* optionally set `GMAIL_REFRESH_TOKEN` when needed for initial token bootstrap

If you use the refresh token flow, the application exchanges the refresh token for a short-lived access token on each email send through Google's OAuth token endpoint. You can override that endpoint with `GMAIL_TOKEN_URL` if needed.

Mailgun remains available by setting `MAILER_ADAPTER=mailgun` together with `MAILGUN_API_KEY` and `MAILGUN_DOMAIN`.

## Product Flow

The entry flow at `/` is auth-aware:

1. Guests are redirected to `/accounts/log-in`.
2. Authenticated accounts without a current or default profile are redirected to `/profiles`.
3. Authenticated accounts with either a current profile or a default profile are redirected to `/groups`.

The web layer combines three cross-cutting concerns:

* `PotokIdeWeb.AccountAuth` for authenticated account loading across controllers and LiveViews
* `PotokIdeWeb.ProfileAuth` for loading and enforcing a current profile when profile-scoped features are used
* `PotokIdeWeb.Locale` for locale resolution from params, session, and request headers in both Plug and LiveView lifecycles

Profiles also have a sharing mode:

* `unique` profiles are meant to stay attached to one account
* `shared` profiles can be linked to multiple accounts through `AccountProfile`

Group invitations are addressed to profiles, except those by email, which go to the account and wait there for the profile it picks (`EmailInvitations`). That means a shared profile carries its memberships and pending invitations with it, and any linked account can see them when that shared profile is selected as the current profile.

### Limits on log-in and emails

`PotokIde.RateLimit` counts what anyone can repeat without being a member of anything, in fixed windows kept in `PotokIde.Cache`'s ETS table. A refusal is a flash message saying how many minutes to wait.

| What | Counted per | Limit |
|---|---|---|
| Password log-in attempts | IP | 60 per 10 minutes |
| Failed password log-ins | email address | 20 per 15 minutes |
| Login link requests | typed address, with an account or not | 5 per 15 minutes |
| Login link requests | IP | 20 per hour |
| Invitations by email, to any address (`/accounts/register` and a group's invite form) | inviting account | 50 per hour |
| Emails about invitations | email address they go to | 10 per hour |
| Email change confirmations | account | 10 per hour |

The password is hashed only after both password limits pass. An IPv6 client is counted by its /64 network. Each machine counts for itself, so with several machines a limit lets through that many times as much. Behind Fly's proxy `conn.remote_ip` is the proxy's address; `PotokIdeWeb.ClientIp` takes the client's from `Fly-Client-IP`, a header read only when `FLY_APP_NAME` is set.

## Tech Stack

Backend and framework:

* `Phoenix 1.8.3`
* `Phoenix LiveView 1.1`
* `Ecto` and `ecto_sql`
* `Postgrex`
* `Bandit`
* `dns_cluster`
* `tz` for IANA time zones of calendar events

Authentication, email, and HTTP:

* `pbkdf2_elixir`
* `Swoosh` and `mail`
* `Req`

Content:

* `Earmark` for Markdown
* `html_sanitize_ex` for sanitizing Markdown and HTML descriptions and values
* `LazyHTML` for parsing pages when building link previews

Frontend and assets:

* `Tailwind CSS 4.1.12`
* `daisyUI` theme plugins loaded through `assets/css/app.css`
* `esbuild 0.25.4`
* `Heroicons`

Localization and observability:

* `Gettext`
* `telemetry_metrics`
* `telemetry_poller`

Testing and DX:

* `ExUnit`
* `LazyHTML`
* Mix aliases for setup, asset builds, and verification

## Routes

The router is organized by authentication and profile requirements.

Public routes:

* `GET /` redirects based on account and profile state
* `GET /locale/:locale` updates the active locale
* `GET /privacy-policy` renders `priv/static/PRIVACY_POLICY.md`, or its `.sr.md` and `.sr_Cyrl.md` translations
* `GET /pomoc` renders the help page from `priv/static/HELP.sr.md` (the reference), `HELP.sr_Cyrl.md` (written by `mix potok.sr_cyrl`) and `HELP.en.md`, with pictures of the app that `help_shots/make.exs` takes (see `help_shots/README.md`); `GET /help` redirects there
* `GET /avatar/profile/:id` and `GET /avatar/group/:id` serve avatar images (no session)
* `GET /.well-known/assetlinks.json` for Android App Links
* `GET /.well-known/apple-app-site-association` and `GET /apple-app-site-association` for iOS Universal Links
* `POST /share-target` passes text shared to the installed web app on to `/share` when no service worker took the post (no session or CSRF; see "Share to Potok")
* `DELETE /accounts/log-out`

Routes for logged-out visitors only (logged-in accounts are redirected):

* `GET /accounts/log-in` and `GET /accounts/log-in/password` for password login
* `GET /accounts/log-in/magic-link` to request a login link
* `GET /accounts/log-in/:token` to confirm a login link
* `POST /accounts/log-in`
* `POST /accounts/log-in/magic-link` sends the login link (a plain form post, so the rate limit sees the IP)

Authenticated routes:

* `GET /profiles` for profile selection and setup
* `GET /profiles/new`
* `GET /profiles/:id/edit`
* `GET /accounts/settings/confirm-email/:token`
* `POST /accounts/update-password`
* `POST /accounts/push-subscriptions`
* `DELETE /accounts/push-subscriptions`
* `POST /accounts/push-subscriptions/test`
* `GET /files/:id` serves an attached file to members of its group (logged-out visitors go to the login page and come back)
* `GET /pictures/:token` serves a picture used in a description by its signed address, which works for 30 days; a logged-in request also checks the viewer's current access, while a guest or sandboxed frame relies on the signature. An app's or a site's own picture carries an address with no age.
* `GET /polls/:id/results.csv?part=results|voters` serves the results or the voters of a poll to those its rules show them to (logged-out visitors go to the login page and come back).
* `GET /events/:id/event.ics` serves an event as an iCalendar file to members of its group (logged-out visitors go to the login page and come back)

Authenticated routes that require a current profile:

* `GET /profiles/:id/direct`
* `GET /groups`
* `GET /share` picks the group for content shared from another app (see "Share to Potok")
* `GET /groups/:id`
* `GET /groups/:id/:tab`
* `GET /invitations`
* `GET /notices` lists the notices of the groups the profile follows, and the groups it follows
* `GET /requests`
* `GET /accounts/register`
* `GET /accounts/settings`

Development-only routes when `dev_routes` is enabled:

* `GET /dev/dashboard`
* `GET /dev/mailbox`

The router uses separate LiveView sessions for:

* logged-out login pages (`:current_account`)
* email-change confirmation (`:require_authenticated_account`)
* authenticated profile selection (`:authenticated`)
* profile-required collaboration screens and account settings (`:profile_required`)

## App API

In groups with `uses_api`, the group description is an app: HTML that runs in a sandboxed iframe (`Components.app_frame/1`) instead of being rendered as formatted content. An alternative description with `uses_api` is an app too, so a group can have one app per description. Each app has its own data values, `localStorage` and API calls; the default description's app is the one that existed before (its values have no `description_id`). The iframe has no `allow-same-origin`, so it gets an opaque origin and cannot reach the page, its cookies or the LiveSocket. It has `allowfullscreen` and `allow-pointer-lock`, so a game can fill the screen (`element.requestFullscreen()`) and lock the mouse pointer. Potok's phone app refuses the full screen: Capacitor's Android WebView closes it at once and iOS's has it off. There the viewer folds the bars away with the tab under the group's header.

The frame loads `assets/js/potok_app_sdk.js` first. The SDK talks to the `GroupAppFrame` hook in `assets/js/app.js` over `postMessage`. The page listens only to the document it put in the frame itself: that document carries a key (`potok-frame`), which the SDK takes out before the app's own code runs and sends with every message, and the page answers over a `MessagePort` the SDK hands it. So an app talks to Potok through `window.potok`; what it posts to `window.parent` on its own is ignored. The hook forwards whitelisted methods to the LiveView (`app_api` event) together with the frame's app id (`data-app-id`), and `PotokIdeWeb.GroupLive.Show.AppApi` checks every call again on the server. Calls act on the description on screen; a call from an app the viewer has just switched away from is refused with `stale_app`.

The frame document looks like this:

```html
<html lang="sr">  <!-- the page's language: an app reads it from here -->
<head>
  <link rel="stylesheet" href="/assets/css/app.css">  <!-- the page's daisyUI styles -->
  <meta name="potok-app" content="">  <!-- "" for the default description, else the alternative description's id -->
  <meta name="potok-frame" content="…">  <!-- the key the page knows this document by; the SDK takes it out -->
  <script src="/assets/js/potok_app_sdk.js"></script>
</head>
<body><div id="group-panel-description"><!-- group description --></div></body>
```

### `window.potok`

Every call resolves to the server reply, `{ok: true, ...}` or `{ok: false, error, message?}`, and rejects if the page does not answer within 10 seconds.

An app's code belongs to whoever may edit its group, and an app can send on whatever it gets. So which other groups it gets depends on whose app it is. One of Potok's builds (`priv/apps`, known by its fingerprint: `AppBuilds.shipped?/1`) gets what its viewer sees. Any other app gets a public group, and a closed one only when the viewer sees it **and so does everyone with the `edit_group` permission in the app's group** (`PotokIde.Social.AppViewer`). Every other group is `not_found`, and no list, count or map tells of it. It holds for every call below that gives groups or acts on them, and wherever this page says what "the viewer sees". If a sub-group is missing from your app, its editors have to join that sub-group; a draft shared by roles (`inheritRoleKeys`) has to name every role that may edit, `"admin"` too. A closed group the app made or closed itself it keeps until the page is left. `openGroup`, `showGroup` and `shareGroup` go by the viewer's rights, as Potok opens the group and the app gets nothing of it.

* `insertValue(data, options)` creates a data value of this app and resolves to `{ok: true, value}`.
  * `data` is an object or a JSON object string; anything else is refused with `invalid_value`. It holds at most 64 KB as JSON (`too_large` past that), as in a collection.
  * `options.contentFormat`: `"markdown"` (default) or `"html"`.
  * Members only; rate limited.
* `listValues(options)` resolves to `{ok: true, values, has_more, total}`. Members only. Options:
  * `scope`: without it, only this app's values; `"group"` adds the values of the group's other apps that the viewer can open (each carries its `description_id`)
  * `limit` (at most 200, default 50), `offset`
  * `orderDir`: `"asc"` (default, the oldest first) or `"desc"` (the newest first)
  * `afterId` / `beforeId`: a page right next to that id, in the order asked: `beforeId` gives the values just before it, `afterId` those just after it, and both give those in between. `has_more` says whether more lie beyond the page, away from the cursor: with `beforeId` alone, older ones. `offset` counts on from the cursor.
  * `match`: an object; keeps the values whose data contains it. It compares whole values, case and JSON type included: `{n: 5}` does not find `"5"`, and `{tags: ["a"]}` finds every list that holds `"a"`. Anything but an object (at most 4 KB as JSON) is refused with `invalid_match`; `{}` keeps everything.
  * `searchField` + `searchValue`: case-insensitive substring match on `data[searchField]`; it narrows together with `match`
  * `total: true` adds `total`, how many values the filters keep, over every page (`null` otherwise)
  * `orderBy`: a key in `data` (`"number"` sorts numerically first), in the direction of `orderDir`. Then the cursors only narrow by id, and pages go by `offset`.
  * snake_case names (`after_id`, `order_by`, ...) work too.
* `aggregateValues(options)` adds up numbers in the values `listValues` would page through with the same `scope`, `match` and `searchField` / `searchValue`, and resolves to `{ok: true, total, fields, buckets, other}`. Members only. Options:
  * `fields`: up to 5 keys. For each, `fields[key]` is `{count, sum, avg, min, max}` over the values that hold a number there: a JSON number, or a string that is a plain decimal (`"12"`, `"-3.5"`; not `"1,5"` or `"1e3"`), of at most 61 characters. `count` says how many did; with none, `sum` is 0 and the rest `null`.
  * `under`: a path of up to 3 keys to the object the keys are read in (`["a"]`); the top of `data` by default
  * `groupBy`: a key. `buckets` is then `[{value, count, fields}]` per value of that key, the 50 biggest first, and `other` is `{buckets, count}` for the rest, or `null`. A string, number or boolean is a group, as text cut to 200 characters; values without one are the `null` group. Without `groupBy`, `buckets` and `other` are `null`.
  * Keys are 1 to 64 bytes; anything else is refused with `invalid_aggregate`.
  * One call takes at most 5 seconds (`timeout` past that) and, with `summarizeValues`, counts toward a limit of 120 a minute per viewer (`rate_limited`), as each reads every value the filters keep.
* `updateDescription(description, options)` resolves to `{ok: true, group}`. It changes the app's own description (the default or an alternative one). `options.descriptionFormat` sets the format. It needs the `edit_group` permission and is rate limited. A new description is new app HTML, so the app restarts.
* `getDescription()` resolves to `{ok: true, group}` for the app's own description.
* `getCurrentProfile()` resolves to the profile, or `null`. Its `details` (`first_name`, `last_name`, `occupation`, `place`, `phone`, `email`, `website`, each left out when not filled) and `description` (`null`) are only what the group's members see (`ProfileDetails.for_app/3`), never what the profile keeps for itself.
* `listSubgroups(name, options)` resolves to `{ok: true, groups, has_more}`: the groups under this group's direct sub-group called exactly `name`, newest first. `name` may also be an id: of a direct sub-group, which stays when it is renamed, or of a group right under one, as a site's section in its `.site`. A group that stayed closed (private, not inheriting) counts from when it opened up. It sees what the viewer sees: threads, direct conversations and private groups the viewer is not in are left out, and the sub-group itself must be visible too, or the reply is `not_found`. Names are not unique, so of several sub-groups with one name the oldest counts. Options: `limit` (at most 50, default 20), `beforeId` (the id of the last group of the previous page), and `from` and `to`, ISO 8601 moments with a zone that keep the groups published in that period, on the same order: `from` counts in and `to` does not. They are moments and not days because only the app knows its viewer's zone. Send them with every page. A value that is not such a moment is refused with `invalid_date`. `aroundId` gives the groups around that one instead of the first page, however far down it lies: up to `limit` newer ones, the group and up to `limit` older ones. The reply then says `has_newer` when there are more above them, and it is `false` otherwise. A group the list does not hold gives the first page, so check for the id in `groups`.
* `openGroup(id, options)` takes the viewer, on the same page, to this group's parent or a group up to three levels below it, as far as the viewer can see each group on the way: to its chat, with `options.tab` set to `"description"` to its description, where a group that is an app runs, with `"settings"` to its settings, or with `"templates"` to the Šabloni card of its settings, where its editors make the templates `listTemplates` gives. The app's own group it reaches only with `"settings"` and `"templates"`. Any other group is refused with `not_found`. The app's frame goes away with the page, after saving its `localStorage`, and starts again when the viewer comes back.
* `openMap({lat, lng, label})` takes the viewer, on the same page, to the root's map at that point (`?point=`): a pin with this group's picture and a card with its name and `label`. It is for a place the app keeps in its own data; the group's own place (`Group.latitude`) stays as it is. A point out of range, or not in numbers, is refused with `invalid_place`, and a guest with `forbidden`, as the map is for signed-in viewers. The frame goes away with the page, as with `openGroup`.
* `saveEvent(key, {title, startsAt, endsAt, place, point, description, reminders})` puts an event in this group's calendar under a key of the app's own, or changes the one it keeps there (`PotokIde.Events.AppEvents`, `Event.app_key`, unique in the group). A key has 1 to 64 letters, digits and `_ . : -` (`invalid_key`). It acts in the viewer's name and with the viewer's rights: a new event needs `create_events`, a change its author or `manage_events` (`forbidden` otherwise), and only members reach the calendar (`not_a_member`). The app gives the whole event every time and what it leaves out is cleared: `startsAt` and `endsAt` are ISO 8601 moments, read in the zone the page sent (`calendar_time_zone`), which a new event keeps; without `endsAt` the event lasts an hour, and the end may equal the start, as a deadline does. `place` is words, `point` `{lat, lng}` or `null`, `reminders` the organizer's in minutes before the start (0, 5, 15, 30, 60, 120, 1440, 2880 or 10080; `[]` for none). Events from an app are one-off and timed. They are never announced in the chat, a change pushes nobody (the reminders follow the new time), and a save of a cancelled event brings it back with members' own reminders. Resolves to `{ok: true, event_id, created}` (`event_id`, as `id` is the call's own in the frame's messages); `{ok: false, error: "invalid_event", fields}` names what the event refused. An app reaches no event a person added, as those have no key. Naručivanje (`potok-mleko`) keeps three for each round: the order deadline, the trip to the producer and the handout.
* `cancelEvent(key)` cancels the event the app keeps under `key`, telling nobody; a later `saveEvent` brings it back. It needs the author or `manage_events`, resolves to `{ok: true}` also for one already cancelled, and to `not_found` when there is none. With `saveEvent` it counts against a limit of 120 events an hour per profile, besides the write tokens.
* `setEventReminders(key, minutes)` sets the viewer's own reminders for the event the app keeps under `key`, in place of the organizer's (`MemberSetting`): minutes before the start, `[]` for none, or `null` for the organizer's again. Anyone who sees the event sets their own, and nobody else's, so an app gives a reminder to those an event concerns as each of them acts: Naručivanje to whoever ordered or goes for the goods, while its deadline reminds everyone until they order.
* `toggleGroupReaction(id, emoji)` resolves to `{ok: true, reactions}`. It adds the viewer's reaction to a group up to three levels below this one, or takes it back, as a click on a reaction does. It is the one write that does not need `edit_group`: a reader leaves a reaction, so any viewer with `can_react` on that group may, and it counts as a write for the rate limit. The price is that an app can add a reaction in its viewer's name unasked, on a group below it, where the viewer sees it and can take it back. Any other group is refused with `not_found`, a viewer who may not react with `forbidden`, and what is not one emoji with `invalid_emoji`.
* `pickEmoji()` lets the viewer choose any emoji in Potok's own picker, and resolves to `{ok: true, emoji}` or, when they close it, to `{ok: false, error: "cancelled"}`. It waits for as long as they take. Where the page has no picker, for a viewer without a profile, the reply is `forbidden`.
* `shareGroup(id, options)` resolves to `{ok: true}` and opens the page's way of sharing with the link of a group `openGroup` can reach: the phone's share sheet in the mobile app, and Potok's link sheet on the web. A frame cannot do this itself, as the sandbox keeps it from Web Share and the clipboard. With `{inApp: true}` the link is to this app open on that group, which must lie below it. A guest who opens such a link gets the card of that group, when it is public, and returns to the app after logging in.
* `linkGroup(id)` resolves to `{ok: true}` and writes the group into the page's address as `?at=<id>`, without a new history entry, so that the address opens the app there. Only the app reads it back, so it should send the group it has on screen. `getLinkedGroup()` resolves to `{ok: true, group_id}`, the group in the address or `null`. The page does not check it: `listSubgroups` with `aroundId` does, by what the viewer can see. `linkPage(page)` does the same for the screen the app shows, as `?page=<path>`: in place, or with `{push: true}` as a new entry of the browser's history, so Back comes back to the screen before, which `onLinkedPageChange` hears as `onLinkedGroupChange` hears a group. `getLinkedPage()` resolves to `{ok: true, page, entry}`, the page in the address or `null`.
* `getGroup()` resolves to `{ok: true, group}`: this group, its parent and what the viewer may do here.
* `listPersonal()`, `getPersonal(key)`, `setPersonal(key, value)` and `deletePersonal(key)` are the app's personal memory (`AppProfileStore`): what it keeps for the viewer alone, the same on every device, such as how far they read. They resolve to `{ok: true, items: [{key, value, updated_at}]}`, `{ok: true, value}` (`null` for a missing key) and `{ok: true}`. Nobody else reads it, not the app's editors, its collections or its processes, and the viewer sees and deletes it in the account settings ("What apps remember for you"). A key has 1 to 64 letters, digits and `_ . : -` (`invalid_key`), a value is anything JSON holds up to 16 KB (`too_big`), and an app keeps up to 100 keys per profile (`too_many_keys`). Writes count against the rate limit. A guest's frame keeps the same in the browser (`potok-personal:<group id>[:alt-<id>]`), under the same limits. Deleting the app, its group or the account deletes it.
* `listPolls(options)` resolves to `{ok: true, polls, has_more}`: the polls of this group, the newest first, 30 per call, as far as their rules show them to this viewer, also to a non-member of a public group. `options.status` is `"open"` (the default), `"closed"` or `"waiting"`, those the viewer can still vote in. `options.beforeId` is the id of the last poll of the previous page. A count the viewer may not see is `null`.
* `getPoll(id)` resolves to `{ok: true, poll}`, or `not_found` for a poll of another group or one the viewer does not see.
* `openPoll(id)` opens the poll in a dialog on Potok's page, over the app, where the viewer votes. An app reads polls and nothing more: it runs for every viewer and a vote can be final, so there is no call that votes, ends or changes one.
* `openPollForm()` opens Potok's form for a new poll in this group, over the app. It needs `can_start_polls` from `getGroup`, and is refused with `forbidden` otherwise.
* `onPollChange(listener)` calls `listener(id)` when a poll of this group changes, gets a vote or is deleted, and returns a function that removes the listener. Read it again with `getPoll`. Changes are pushed only while a description is on screen.
* `getMapConfig()` resolves to what a map needs before its first pin: `focus` (`{id, lat, lng, shape, bbox?}`, the place the map's page was opened on with `?place=`, `bbox` `[west, south, east, north]` for an area or a route, `null` otherwise: the map starts fitted to it and marks its pin, without opening its sheet), `tiles` (`url` with `{z}`, `{x}` and `{y}`, which points at Potok's `/tiles` and never at the map service itself, `attribution` as HTML to show, `max_zoom`), `default_bounds` (`[[south, west], [north, east]]`, Serbia, where a map opens until its editors save a view of their own in its config), `pins` (the drop as an SVG path, `glyph_transform`, `tones` and, for each kind and each icon a group can pick, `key`, `title` in the viewer's language, `tone` and `paths`), `place_kinds` for `createPlace`, `can_create_places`, `can_describe_places` (whether `createPlace` takes a description here), `can_upload_place_media` (whether a place's description may carry pictures and videos from the device) and `can_edit_view`. The drawings come from the page, so a new pin needs no new app.
* `listPlaces()` resolves to `{ok: true, places, truncated}`: the sub-groups right under this group that the viewer sees and that have a place on a map (`Group.latitude`, set on the group's Location card), up to 2000, as `{id, name, lat, lng, kind, pin, picture_url, is_public, shape, areas}`. `kind` is the kind its avatar shows, `"app"` or `"none"`; `pin` is the icon the group picked, `"picture"` for its own picture, or `null` for its kind's. `shape` is `"point"`, `"area"` for a group that covers an area (`Group.area`; its `lat`, `lng` are then its pin, a point inside it), or `"route"` for a group that runs along a line (`Group.route`; its `lat`, `lng` are then its start, and `length` is in metres). An area and a route also have `bbox` (`[west, south, east, north]`) and `v`, which changes with its shape. `areas` are the ids of the areas among these places that hold this one, smallest first (`GroupAreas.among/1`: the pin inside, for an area only bigger ones, and for a route every area it passes through). Deeper groups are not on the map. It counts like a sum against the rate limit of heavy reads. The Map app (`potok-mapa`, the "Map" preset) is built on these calls; see [docs/mapa.md](docs/mapa.md).
* `listPlaces(view)`, with `{bbox: [west, south, east, north], zoom, search, pins, extent, counts}`: a map of up to 2000 places gets them all, as without a view, with `mode: "all"`, and filters them itself. A bigger one gets what its view shows, gathered on the server into cells of about 64 pixels as on the root's map (`Social.list_map_cells/4` over the group's direct sub-groups): `{ok: true, mode: "view", places, clusters: [{count, lat, lng, bounds, tones}], total, truncated}`, where `places` stand alone in their cells, `tones` counts the pins of each tone, `total` is what the filters keep in the view and `truncated` means more than 2000 cells. `search` (the name, as the root's map searches it) and `pins` (keys of `pins.icons`, `"picture"` and `"kind"`) narrow it; `extent: true` adds `extent: {count, bounds}` of all the filters keep, and `counts: true` adds `pins: [{pin, count}]` over the whole map, whatever the filters. A view slower than 4 seconds is `timeout`; views count against a limit of 300 a minute per viewer.
* `listPlacesAt(bounds, {search, pins})` resolves to `{ok: true, places, has_more}`: the places of a big map whose pins stand inside `bounds` (`[[south, west], [north, east]]`, edges included), by name, at most 50. It is what a cluster holds that no zoom can spread, and counts with the views.
* `createPlace({name, kind, lat, lng, isPublic, pin, description, descriptionFormat})` makes a sub-group standing there, the way the page's "Create sub-group" menu does: `kind` is one of `place_kinds`, and `isPublic` and `pin` may be left out for the preset's defaults. `description` and `descriptionFormat` (`"markdown"` or `"html"`, `"markdown"` when left out) give the new place its text at once, as written from one of the group's templates; an app's kind keeps its own HTML, so a description with it is `invalid_place`. It needs `can_create_places`, a member who may make sub-groups here, and is refused with `forbidden` otherwise and with `invalid_place` for a name, kind, place, pin, description or format it does not take. It counts as a write, and a profile makes at most 20 places an hour. Pictures and videos for its description come first with `uploadImage`/`uploadMedia` (`prepare_upload` with `image` or `media`): a member who may add a place sends up to 200 an hour, into the app's public group of files, which is made if the map has none yet; each reply's `file.path` (`/pictures/i/<id>`) is what the description stores. Resolves to `{ok: true, place}`.
* `placeShapes(ids, zoom)` resolves to `{ok: true, level, shapes: [{id, v, geojson}]}`: the borders of areas and the lines of routes among `listPlaces` (at most 100 ids, others left out), simplified for `zoom` (`level` is one of 6, 8, 10, 12, 14, 16, the one at or above the zoom), each a GeoJSON `MultiPolygon` for an area or `MultiLineString` for a route. An app keeps them by `id`, `v` and `level`. It counts against the heavy reads too.
* `showGroup(id)` opens the description of a sub-group right under this group on Potok's page, over the app, with a link to the whole group. Its own app, a form or a poll, runs there with that group's rights, in a LiveView of its own: an app never runs another app's code. Any other group is refused with `not_found`, and a call from inside what `showGroup` opened with `unavailable`. `onGroupSheetClose(listener)` calls `listener(id)` when the viewer closes it.
* `onSubgroupsChange(listener)` calls `listener()` when a sub-group of this group was made, changed or deleted, and returns a function that removes the listener. It says no more, as the group could be one the viewer does not see: read again what the app shows. Every viewer hears it at once, so read at a moment of your own (the map waits a random 0-2 s).
* `onNewValue(listener, options)` calls `listener(value)` for every new data value of this app, including the viewer's own, and returns a function that removes the listener. With `{scope: "group"}` it also gets the values of the group's other apps that the viewer can open. Each value of this app is also dispatched on `window` as a `phx:new_data_value` `CustomEvent` (`detail` is the value). Values are pushed only while a description is on screen. Values in a collection never come here: see below.
* The app's live room: the members who have this app of this group open and joined. Nothing in it is stored: messages go through PubSub on the room's topic (`groups:<id>:app_live:<app id>`) and who is in it is `PotokIde.Presence` on the same topic, so both work across the cluster (`GroupLive.Show.AppLive`). Members only, and only on the group's page (a sheet over a map answers `unavailable`). A page is in the room only while that app's frame can be on screen: changing the tab, the app (`?d=`) or the viewer's membership takes it out, and it comes back by itself when they return.
  * `joinLive()` resolves to `{ok: true, profiles}`, everyone in the room now, the viewer included; calling it again does no harm.
  * `leaveLive()` resolves to `{ok: true}`.
  * `broadcast(data)` sends `data`, a JSON object of at most 4 KB (`invalid_value` past that), to everyone else in the room and resolves to `{ok: true}`. The sending page does not hear it; the viewer's other pages do. A page sends 60 in a row, refilled over 1 second (`rate_limited`), apart from the tokens for writes, so a game may send one every frame. In a room of more than 10 open pages each sends fewer, as every message goes to all of them: 30 in a room of 20, and never under 3. The tokens live in the socket's `private`, not its assigns, so a message does not draw the group's page again.
  * `onBroadcast(listener)` calls `listener({data, profile_id, username})` for every message another page sent to the room; `profile_id` is set by the server. Returns a function that removes the listener.
  * `onPresence(listener)` calls `listener(profiles)` with everyone in the room, `[{profile_id, username, profile_picture_url}]`, one row per profile, when `joinLive` resolves and whenever someone comes or goes. Returns a function that removes the listener.

#### Guests

A public group can open its description to guests (Edit group, Access, `Group.guest_description?/1`), and each alternative description marked for them goes along. Whoever opens its link without an account then reads it on a plain page (`PotokIdeWeb.PublicPreview`, `PotokIdeWeb.GuestDescriptions`), and an app in it runs in a small LiveView of its own inside that page (`PotokIdeWeb.GroupLive.GuestApp`).

* `getCurrentProfile()` resolves to `null`, `getGroup()` has `signed_in: false`, and so does `viewer` in `getConfig()`.
* `openLogin()` takes the page to Potok's log-in, which brings the guest back to the same group, for an app's own "Log in to vote" and the like. A frame cannot leave the page itself. Anywhere but a guest's page it answers `unavailable`.
* A guest gets only the calls that read, with a guest's sight: `getGroup`, `getDescription`, `getCurrentProfile`, `listSubgroups`, `getSubgroup`, `searchSubgroups`, `openGroup` (a full page load), `shareGroup`, `showGroup` (a sheet of text over the app: the group's description when it is open to guests too, otherwise its card), `listPolls` and `getPoll` (public polls, with no vote), `getMapConfig`, `listPlaces`, `listPlacesAt` and `placeShapes`, and `getConfig`, `summarizeValues` and `aggregateValues` where a rule is public. Every other method is refused before its own checks, and `insertValue` and `listValues` answer `not_a_member`.
* It sees the public groups only, and the `description_html` of a group only when that group opens its description to guests too; `creator_id` is `null`.
* Everything else answers `forbidden` or `not_a_member`, as it would for a signed-in viewer who may not.
* The calls from one address count against a limit of 600 a minute. The page listens to nothing live: it asks again, at most once a minute, whether guests may still see the description, and answers `unavailable` once they may not.
* Groups keep the copy of a preset app they were made with, so an app that knows guests reaches only groups made after it, or those an editor refreshed. An older copy gets the same answers and shows them as it can.

#### Collections and rules

Values without a collection are what the calls above describe: every member reads them all. An app that needs more keeps its values in collections (`PotokIde.Social.AppData`), under rules its editors write into the app's config. Potok normalizes the rules and holds to them on every call. The Forma app (`potok-forme`, the "Form" preset) is built on them; see [docs/forma.md](docs/forma.md). The Projects app (`potok-projekti`, the "Projects" preset) keeps a board in three collections, `zadaci`, `projekti` and `komentari`, and a task's due date can stand in the group's calendar; see [docs/projekti.md](docs/projekti.md).

The config is one value of the reserved collection `config`, changed in place:

```js
{rules: {responses: {write: ["everyone"], read: ["<role uuid>"], summary: [], once: true, edit_own: false,
                     anonymous: false, public: false, open: true, closes_at: null, under: ["a"],
                     uploads: {q9: {target: "private", max_files: 5, max_bytes: 10485760, types: ["pdf"]}},
                     score: {release: "manual", released: false, show: {missed: true, correct: true, points: true}}}},
 secret: {score: {responses: {q1: {points: 2, eq: "o3"}}}},   // only editors read it
 files: {public: 512, private: 513},                          // written by Potok only
 ...anything else the app keeps}
```

* A rule names role keys (`everyone`, `admin` or a custom role's UUID; `listRoles` gives them). `write`: who adds values. `read`: who reads every value; everyone else reads only their own. Those who may edit the group (`edit_group`) always read everything, as they could change the rules. `summary`: who sees only counts.
* A collection without a rule is closed: members write, and only the author and the editors read.
* `once`: one value per person: one account once, whichever of its profiles, and a profile several accounts really share on its own (the rule of polls). `edit_own`: authors may change their value. `open: false` or a past `closes_at` takes no more. `public`: signed-in non-members of a public group write too, unless blocked, and read their own; it makes `write` `["everyone"]`.
* `anonymous`: a value written then never shows its author to anyone but the author, also after the rule changes. Its id and time still show, and an anonymous collection takes no files, as a file keeps its sender.
* `under` is the path to the map of answers in each value, which `uploads`, `score` and summaries read.
* `uploads` are the slots that take files: `target` is the app's private or public file group, `types` any of `document`, `presentation`, `spreadsheet`, `drawing`, `pdf`, `image`, `video`, `audio` (empty: any). A value names its files under its slot as `[{file: <id>, ...}]`; each must be the sender's own, sent for that slot, and belong to no other value.
* `score` makes it a quiz: Potok scores each value by the key in `secret` and writes `managed` (`score`, `max`, `pending`, per answer `ok` and `points`). Checks: `eq` (one choice), `set` (exactly those), `text` (any of those texts, ignoring case and spaces; `others_wrong` marks the rest wrong, otherwise they wait for an editor), `rows` and `row_sets` (grids, points per right row), `manual`. A new key scores everything again, keeping editors' grades. Authors see their `managed` once released (`release: "immediate"`, or `released: true`), as `show` allows. `immediate` cannot go with `edit_own`, and nobody changes a value after release.
* `process: {name, graph}` runs a process for every new value; see [Processes](#processes) below.
* Limits: a value is at most 64 KB as JSON, the config 512 KB, a page 100 values. Non-members write at most 10 values a minute and send 20 files an hour; an app's files take at most 1 GB. Files nobody's value claimed, and kept pictures, videos and documents that no description or data value of the app names, are deleted a day after they arrive (or after the last mention goes).

Calls:

* `getConfig()` resolves to `{ok: true, config: {id, revision, data} | null, caps, manage, can_create_groups, files, visible_role_keys, viewer}`. `caps` has, per ruled collection, what the viewer may do: `{write, write_block, read: "all" | "own", summary, edit_own, manage, open, once, anonymous, public, released, written, notify}`. `files` (editors only) says per file group `"ok"`, `"missing"` or `"exposed"`. Members get it, and anyone where a rule is public.
* `saveConfig(data, {revision})` resolves to `{ok: true, config}`, for editors. Pass the revision you started from (0 for the first save); someone else's save in between gives `{ok: false, error: "conflict", current}`. Invalid rules give `{error: "invalid_rules", reason}`, a process's graph that cannot hold `{error: "invalid_process", collection, path, reason}`. For editors, both calls add `process_warnings` when a collection has a process.
* `insertValue(data, {collection})` and `listValues({collection, mine, total, match, orderDir, limit, offset, beforeId, afterId})` work on a collection. A list goes by id and pages as above: `orderDir: "desc"` gives the newest first, a cursor gives the page right next to it, `total: true` adds `total`, `mine: true` keeps the viewer's own, and `match` (an object, full readers only) keeps values whose data contains it.
* `aggregateValues({collection, match, under, groupBy, fields})` adds up numbers in a collection as above, reading at the rule's `under` unless `under` is given. Only for full readers: a sum or a lowest value over a narrow `match` can tell a single answer, so the roles in `summary` get `forbidden` and keep to `summarizeValues`.
* `updateValue(id, data, {revision})` changes the viewer's own value; `deleteValue(id)` and `deleteValues(collection)` are for editors and take the files along.
* `summarizeValues(collection, {under, keys, score})` resolves to `{ok: true, summary: {total, keys, score}}`: per key in `keys`, how many answered, and per row (`null` for a plain answer) the 50 biggest buckets as `{value, count}` and `other`. A string, number or boolean is one bucket, a list one per element, a map one set per entry. `score: true` adds, for full readers, `{count, average, median, min, max, distribution, items}`.
* `gradeValue(id, items)`: an editor's `{question: {points, feedback}}`; `points: null` gives the answer back to the key.
* `listRoles()` resolves to `{ok: true, roles: [{key, name, builtin}]}`, for members.
* `setNotifications(collection, on)`: a full reader's push for each new value of the collection (not for changes, never to the author, without a name when anonymous).
* `ensureFileGroups()`: for editors who may make sub-groups, makes the app's two file groups that are missing, "Private files" (closed, not inheriting: only its members open its files, at first the editor who made it) and "Files" (inherits the app group's members), and records them in `files`. They stand right under the app's group; a site's (preset Site) stand in its `.site`, beside its sections.
* `uploadFile(file, {collection, slot, onProgress})` sends a file for a slot and resolves to `{ok: true, file: {file, name, size, type}}`. It goes through the page's upload, straight to the bucket where there is one, and waits for as long as that takes. `uploadImage(file)` sends a picture of the app itself (editors, and a member adding a place on a map; images up to 10 MB, into the public group) and its `file.url` is a signed address anyone who sees the app opens, while `file.path` (`/pictures/i/<id>`) is the address a description stores, signed again whenever Potok draws it. `uploadMedia(file)` does the same for a picture or a video (mp4, webm, ogg, quicktime, as big as any file may be), with both `file.url` and `file.path`. A map's place can take one before it exists: the public group is made if the map has none yet, and a member sends up to 200 pictures and videos an hour. `uploadDocument(file)` does it for a document (PDF, DOC/DOCX, ODT, RTF, PPT/PPTX, ODP, up to 20 MB), whose signed `file.url` downloads it and never shows it in place; the page names the type by the file's extension when the browser does not. Files nobody's value claimed are deleted after a day, and so are these kept files once nothing in the app's descriptions or data names them.
* `fileUrl(id)` resolves to `{ok: true, url, name, type, size}`: an address valid for ten minutes of a file that was sent with a value of this app, for a viewer who may open it (a member of the group that keeps it, or whoever sent it). Any other file, such as one of a chat or of another app, is `not_found`. At most 120 a minute per viewer.
* `onValues(listener, {collection})` calls `listener(change)` for what changes in the app's collections and the viewer may see: `{event: "created" | "updated", collection, value}`, `{event: "deleted", collection, id}`, `{event: "cleared", collection}` (`null`: all of the app's data), `{event: "regraded", collection}`, `{event: "config", id, revision}`, after which the app reads the config again, and `{event: "process", collection, id}` when an instance of a process moves (see below).

An app can also keep the groups right under its own. These calls act in the viewer's name, so all of them need a viewer with the `edit_group` permission in the app's group, who could rewrite the app anyway; by default that is only an admin. Anyone else gets `forbidden`, and `can_manage_children` in `getGroup` says so in advance. They reach direct sub-groups, as far as the viewer can see them, without threads and direct conversations. With `under` they act on the groups under a group one or two levels below instead: its id, or the name of a direct sub-group, as a site keeps its sections in `.site` and its articles in those sections. Never under an app or the app's file groups, nor under a group below one of those. Any other group is `not_found`. See [docs/feed-i-feedcreator.md](docs/feed-i-feedcreator.md) for two apps built on them.

* `listChildren(options)` resolves to `{ok: true, groups, has_more}`, in the order and with the options of `listSubgroups`. Both leave out the sub-groups an app keeps its files in ("Files", "Private files"): they are named in the config of an app of the group listed or of its parent, as a site keeps them in `.site`, and are no posts or places of it.
* `getChild(id)` resolves to `{ok: true, group}` with the group's source. `description` is `null` for a group the viewer cannot edit and for a group that is an app: an app never gets another app's code.
* `createChild(attrs)` resolves to `{ok: true, group}`. It also needs `create_subgroups`. The viewer becomes the group's admin. `attrs`:
  * `name` (required, at most 120 characters)
  * `description`, `descriptionFormat`: `"markdown"` (default) or `"html"`
  * `isPublic`, `inheritsMembers`: both off by default, which leaves a closed group that only the viewer sees
  * `inheritRoleKeys`: with `inheritsMembers`, only the app group's members who hold one of these roles there come in (keys from `listRoles`), with all their roles, and they leave on losing the last of them. Empty or `"everyone"` takes every member; a key the group has not is `invalid_group`. Narrowing it in `updateChild` sends away whoever no longer fits, except the viewer
  * `picture`: an image URL or a `data:` URL, at most 1,000,000 characters. It is served at `picture_url`, which needs no session, also for a private group
  * `lat`, `lng`: its place on a map, both or neither, rounded to 6 decimals; `pin`: a key of `pins.icons` or `"picture"`, `null` for its kind's. A group with a place is one of the map's places (`listPlaces`)
* `createChildren(children, {onExisting: "skip"})` makes up to 100 groups at once, all or none, for one write of the rate limit, and resolves to `{ok: true, groups: [{id, key, created}]}` in the order sent. Each child takes the `attrs` of `createChild` without `picture`, and a `key` of the app's own: 1 to 64 characters without control characters, unique under this group and set once (`Group.external_key`). A child whose key is there already is not made again (`created: false`, with that group's `id`), so a call that timed out can be sent again as it was. A child it cannot take fails the call with `invalid_group` and its `index`, and nothing is saved; more than 100 is `too_large`, a key taken by another call in between is `conflict`. It needs what `createChild` needs, and a profile makes at most 2000 such calls an hour. Open pages hear of the whole call once. Groups with a key are records: their own map shows them, the root's map and the place picker of events do not, and the viewer's unread counts do not follow them.
* `updateChild(id, attrs)` resolves to `{ok: true, group}`. It takes the same `attrs` and changes only the ones it gets; `lat` and `lng` both `null` take the place away. It also needs `edit_group` in that group, and a group that is an app is refused with `forbidden`. A closed group that opens up moves to the top of the order above.
* `withdrawChild(id)` resolves to `{ok: true, group}` and closes a group again, with the checks of `updateChild`: it turns private, stops inheriting and the inherited members leave with their roles. Setting `inheritsMembers: false` is not the same: then nobody leaves. Direct members stay, and so does the viewer, as a direct member. Chat and files stay too.
* `previewDescription(description, options)` resolves to `{ok: true, html}`: what `description_html` will be for that text, with `options.descriptionFormat`. `html` is `null` for an empty text. It counts as a write for the rate limit, so call it with a pause.
* `listTemplates()` resolves to `{ok: true, templates}`: the templates of the group's own and of every group above it, nearest first (`GroupTemplates`, made on the Šabloni card of Uredi grupu). Each is `{id: "custom:<n>", name, purpose, rev, fields, own, owner, thumbnail}`: `fields` as the template keeps them (`key`, `label`, `kind`, `required`, `hint`, `options`, and `captions` for `pictures`), `owner` the name of the group it comes from when the viewer sees that group (`null` for the group's own or a hidden one), `thumbnail` its HTML with sample values, sanitized. The ten built-in templates are not in it: an app keeps those itself. It needs `edit_group`, or being a member who may make sub-groups here, as a map's places are written from them.
* `renderTemplate(id, fields)` resolves to `{ok: true, description, name, html, missing, rev}`: the description of one of those templates with `fields` (text, or lists of text for `items`, `pictures` and their captions; other keys are dropped), rendered on the server, the one place a group's template becomes HTML. `description` is what to save with `descriptionFormat: "html"` (or pass to `createPlace`), `name` what its post is called (its first required short text, else the template's name), `html` how it shows, `missing` the labels of required fields still empty. A template that is not this group's or above it is `not_found`. It needs `edit_group`, or being a member who may make sub-groups here, and counts as a write for the rate limit.

An app cannot set `uses_api` or anything else outside `attrs`, and there is no call that deletes a group: `openGroup(id, {tab: "settings"})` leads to the group's own page for that.

#### Processes

A collection's rule can run a process for every new value: `process: {name, graph}` (`PotokIde.Processes`). The first save of the rule gives the process a profile of its own, called `name` (at most 60 characters): it joins the app's group, signs whatever the process writes, and nobody logs in as it. The editor who saved the rule owns the process. The profile holds what `everyone` holds in the app's group, so an action it lacks the permission for stops the instance. Removing the rule stops the process and cancels its instances that run or wait. The Forma app builds its graph from four steps the editor picks; see [docs/forma.md](docs/forma.md).

The graph is `{nodes, flows}`, its elements named as in BPMN. An instance stands on one element at a time: there are no parallel flows.

* Exactly one `{id, type: "startEvent"}`, and at least one `endEvent`. Ids are lowercase letters, digits, `-` and `_`, starting with a letter, at most 40 characters. Any element may carry a `label` (at most 60 characters), its name on a drawing and where an instance waits or stopped. A flow is `{from, to}`.
* `serviceTask` with an `action`:
  * `message` writes `text` into the app's group (`in: "app"`, the default) or into a sub-group the instance made (`in`: that element's id). It needs `post_values`.
  * `subgroup` makes a sub-group called `name`. Its `admins` are role keys, `"owner"` and `"triggered_by"`, by default the last two; while the owner no longer edits the app, `triggered_by` takes the owner's place. With `inherits: true` it inherits the members of the app's group, and with `inherit_roles` only the holders of those role keys (as `inheritRoleKeys`); a role the group has lost since is left out, and when none of them is left the sub-group does not inherit. It needs `create_subgroups`.
  * `push` sends `text` (at most 240 characters) to the people of `role`, as a mention of the role would. It needs `mention_roles`.
* `userTask` waits for someone holding `role` to pick one of its `outcomes` (at most 10), each leaving by its own flow `{from, to, outcome}`. With a `deadline`, the flow marked `deadline: true` goes when the deadline passes.
* `timer` waits a `duration`. Durations are ISO 8601 (`PT30M`, `PT1H`, `P3D`, `P1W`), from a minute to a year.
* `exclusiveGateway` takes the first flow whose `condition` holds, else its `default: true` flow. A condition compares one field of the value, `{field, op, value}`, with `op` one of `=`, `!=`, `<`, `>`, `empty`.
* Texts and names may hold fields of the value, such as `{{title}}` or `{{a.q1}}`, and nothing else.

A rule is saved only with a graph an instance can finish: every element reachable from the start and able to reach an end, every outcome with its flow, every role key one the group has. Otherwise `saveConfig` gives `invalid_process` with the collection and the path counted from its rule, such as `process.graph.nodes.3.outcomes`, and a `reason` such as `no_flow`, `dead_end` or `unknown_role` (the full list is in `Processes.Graph`). `process_warnings` tells the editors, per collection, the permissions the profile lacks (`missing`) and whether the owner no longer edits the app (`owner_left`).

Who set off a step (`triggered_by`) is the value's author at the start (nobody for an anonymous value), then whoever finished a task, and nobody after a timer or a deadline. An instance takes at most 5000 steps in its life, and a process at most 60 a minute; the rest waits for the next pass, every 30 seconds. A step that fails stops the instance, with what went wrong in `error`.

* `listProcesses(collection, {ids})` resolves to `{ok: true, processes}`: the instances the viewer may see, those of the values they read in full and of their own, newest first, at most 100. `ids` keeps those of these values. Each is `{id, value_id, status, element, wake_at, error, groups, task, log}`:
  * `status`: `running`, `waiting`, `done`, `failed` or `cancelled`
  * `error`: `{element, reason}` for a failed instance
  * `groups`: the sub-groups it made, by element
  * `task`: the task it waits on, `{element, outcomes, deadline_at, can_complete}`, where `can_complete` says whether the viewer may finish it
  * `log`: the decisions, `{at, element, outcome, comment, by: {id, username}}`
* `completeTask(id, element, outcome, {comment})` asks the viewer, someone holding the task's role, to finish the task the instance waits on. Potok opens a dialog over the app with the process, what is decided on, the outcome and the comment (at most 1000 characters), which the viewer may change, and the call waits until they answer. It resolves to `{ok: true, process}` once they confirm, and to `cancelled` (with a `message`) if they close the dialog: the app never decides by itself. A task no longer waiting gives `not_waiting`, an outcome it does not have `invalid_outcome`, a stopped process `process_inactive`, and a call while another decision is still open `busy`.
* `retryProcess(id)` takes a failed instance up again where it stopped (`not_failed` for any other), and `cancelProcess(id)` cancels one that runs or waits (`not_running` for any other). Both are for editors and resolve to `{ok: true, process}`.
* The `process` event of `onValues` says only which instance moved; the app reads it again with `listProcesses`, which shows only what the viewer may see.
* Processes that the group's editors draw in Potok are not the app's to list or run: `listProcesses` leaves their instances out, `retryProcess` and `cancelProcess` answer `not_found` for them, and their moves send no `process` event. A drawn process may start on a chat message, a new sub-group, a schedule or by hand, none of which reaches the app. What of them asks the viewer is the app's to see, and Potok's own dialogs fill it in:
  * `listWaiting()` resolves to `{ok: true, tasks}`: what waits for the viewer in the group, as the Processes tab lists it under Waiting for you, the nearest deadline first. Each is `{id, process: {id, name}, element, label, kind, title, text, deadline_at, outcomes, attributes, started_by_viewer}`, with `kind` `"form"` (its entity's `attributes`, each `{name, type, list, required, options | entity}`) or `"decision"` (its `outcomes`). Members only.
  * `openProcessForm(id)` opens Potok's dialog of such a form over the app (`not_found` once it no longer waits for the viewer); the app never fills one in itself.
  * `completeTask(id, element, outcome, {comment})` also works for a drawn decision that waits for the viewer, through the same dialog.
  * `listStartable()` resolves to `{ok: true, processes}`: the drawn processes the viewer may start by hand, `{id, name, takes, attributes}`, where `takes` is `"entity"` (its `attributes`) or `"text"` (a title and a text).
  * `openProcessStart(id, {prefill})` opens Potok's Start dialog of one over the app, with `prefill` (by attribute, or `title` and `text`) written in for the viewer to see and change.
  * `onWaiting(listener)` calls `listener` when what waits for the viewer changed; the app reads it again with `listWaiting`.
  * Potok's dialogs stand on the group's page: in a sheet over another page (`showGroup`) the two `open…` calls answer `not_here`.

#### Replies, errors and the frame

Reply shapes:

```js
// value (insertValue, onNewValue, listValues, onValues). creator_id and creator_username are null on
// someone else's anonymous value; managed is a quiz's score as the viewer may see it.
{id, content: "data:", data: {...}, content_format, is_data: true, group_id, parent_id, creator_id, creator_username,
 description_id, collection, anonymous, revision, managed, inserted_at, updated_at}

// group (updateDescription, getDescription); description_id is null for the default description
{id, description_id, name, description, description_format}

// sub-group (in `groups` of listSubgroups, listChildren); description_html is sanitized, so it is safe in the app's page.
// It is null for a group without a description and for an app, whose description is its source code.
// Wrap it in a `rich-content` element to get the styles of the group page.
// app_description is what an app says about itself in its meta tags, as plain text, and null otherwise.
// published_at is when a closed group last opened up, and null for a group that never was closed.
// comment_count is the messages in its chat. A thread is a group of its own and does not count.
// reactions come in the order each emoji was first used, and mine says the viewer is among them.
// can_react: a member with the react permission, or anyone signed in, in a public group,
// while the Everyone role holds that permission. Not on threads and direct conversations.
{id, name, description_html, app_description, uses_api, picture_url, is_public, inherits_members,
 creator_id, inserted_at, published_at, last_value_at, comment_count,
 reactions: [{emoji, count, mine}], can_react}

// child (getChild, createChild, updateChild, withdrawChild): a sub-group, and
// key (from createChildren, else null), lat, lng and pin (null without them)
{description, description_format, can_edit, inherit_role_keys, member_count, updated_at, key, lat, lng, pin}

// own group (getGroup); parent is null for a viewer who cannot see that group.
// can_create_children adds create_subgroups to can_manage_children.
// everyone_creates_subgroups: any member can add a group here by hand, past the app.
{id, name, is_public, inherits_members, inherit_role_keys, parent: {id, name, is_public, uses_api},
 can_manage_children, can_create_children, everyone_creates_subgroups}

// profile; roles are the names of the roles the profile holds in the group
{id, username, profile_picture_url, description, description_format, sharing, inserted_at, updated_at, admin, roles}
```

Error codes (`error`):

* From the server, with a localized `message`: `not_a_member`, `forbidden`, `invalid_value`, `invalid_description`, `invalid_group` (from `createChildren` with the `index` of the child), `rate_limited` (writes come in bursts of up to 30 per page, refilled over 10 seconds, and at most 600 a minute per viewer on all their pages; live-room messages 60, refilled over 1 second, fewer in a room of more than 10 pages; `summarizeValues` and `aggregateValues` together 120 a minute per viewer; all calls but `broadcast` 1200 a minute per viewer), `timeout` (a count, a sum, or a page of values read by `match`, a search, a key's order or a far offset took over 5 seconds, a map's view over 4), and from `createChildren` `too_large` and `conflict`.
* From the server, without a message: `stale_app` (the call came from an app that is no longer on screen), `not_found` (no such sub-group or group, or the viewer cannot see it), `invalid_emoji`, `invalid_date`, `invalid_match`, `invalid_aggregate`, `invalid_params` (the parameters are no object), `unknown_method`.
* For collections: `closed`, `already_answered`, `released`, `too_large`, `invalid_files`, `files_missing`, `files_exposed` (with a `message`), and `conflict` (with `current`), `invalid_rules` (with `reason`), `invalid_collection`, `no_config`, `not_scored`, `invalid_summary`.
* For processes: `invalid_process` (with `collection`, `path` and `reason`), `not_waiting`, `invalid_outcome`, `process_inactive`, `not_failed`, `not_running`, `busy` (another decision is open).
* From the hook: `preview` (the edit form's preview frame refuses API calls), `unknown_method`, `disconnected`, `cancelled` (the viewer closed the picker of `pickEmoji`; the dialog of `completeTask` answers the same, from the server and with a `message`), `forbidden` (the page has no picker).
* From the SDK, to a site in the app's frame: `not_listed` (the method is not in the frame's `data-potok-api`), `timeout` (the page did not answer within 10 seconds).

The frame environment:

* `localStorage` in the frame is an in-memory `Storage`. The page keeps a copy per app and viewer (`potok-app:<group id>:p<profile id>` for the default description, `potok-app:<group id>:alt-<id>:p<profile id>` for an alternative one, `:guest` in place of the profile for a visitor without an account, at most 256 KB) and restores it, so it survives reloads. Logging out deletes all of them from the browser, so an app saves what has to last as a value. What a guest left goes to their profile when they log in from the app (`openLogin`) within an hour. `sessionStorage` is in memory only. The copy belongs to the place, not the app: after "Make default" swaps two apps, each finds the other's saved copy.
* `window.open` opens a tab that has no tie to the app or to Potok's page (every page is sent with `Cross-Origin-Opener-Policy: same-origin`), and gives the app a stand-in for it. With an address the tab opens at once. An empty one waits for its address, so a click can ask for a file first: `const tab = window.open("", "_blank")`, then `tab.location.href = reply.url`, or `tab.close()` to give it up. Nothing can be written into the tab (`document`), and `postMessage` does not reach it. A frame of the app's own opens by its name as usual.
* The frame follows the page's daisyUI theme (`data-theme`).
* After a LiveSocket reconnect the frame reloads, because values pushed while offline never arrive. A description that only holds a site is the exception (below).
* The app also restarts when the description or the viewer's access (profile, membership, roles) changes.

### A site in the app's frame

A description that is an app can hold a site from another address, in a frame of its own:

```html
<iframe src="https://example.pages.dev/" title="..." data-potok-api="current_profile list_values"
        style="width: 100%; height: 100vh; border: none;" loading="lazy"></iframe>
```

The site's parent is the app's frame, not the page, and it inherits the sandbox: it has an opaque origin, no `localStorage` and no way to the page. The SDK answers it the way the page answers the SDK, so a site that knows these messages works like an app, one level in. A site that sends nothing is left as it was. How to write a site for this, with a whole adapter to copy, is in [docs/sajt-u-potoku.md](docs/sajt-u-potoku.md).

* The site posts `{potok: 1, event: "hello"}` to `window.parent` on every page it loads, and the SDK answers `{potok: 1, event: "ready", theme, lang, methods, app}`: `theme` is `"light"`, `"dark"` or `null` (the device's), `lang` is the frame's (`sr`, `sr-Cyrl`, `en`), `methods` is the frame's list and `app` the app's id.
* `{potok: 1, event: "theme", theme}` follows every change of the page's theme. The language changes only with a full page load, which builds the frame again.
* A call is `{potok: 1, id, method, params}`, with a number of the site's own as `id`; the reply comes back as `{potok: 1, id, ok, ...}`. `method` and `params` are what the SDK itself sends the page (`current_profile`, `list_values` and the other names its functions pass on, with the params they build). Only the methods in the frame's `data-potok-api`, separated by spaces or commas, go on. Any other is answered with `not_listed` and never reaches the page, and a call the page leaves unanswered for 10 seconds with `timeout`. Without the attribute a site gets the theme and the language, and nothing else.
* `upload_file`, `upload_image` and `upload_media` take the file as `file` next to `params`, and their progress comes as `{potok: 1, event: "upload_progress", id, progress}`.
* What the page pushes goes on to a site only where it may read the same: `new_value` and `app_value` with `list_values`, `poll_changed` with `list_polls` or `get_poll`, `children_changed` with `list_children`, `list_subgroups` or `list_places`, `waiting_changed` with `list_waiting`, and `group_sheet_closed` with `show_group`. The messages are the page's own, unchanged.
* After a LiveSocket reconnect, a description that holds such a site and no script of its own is not reloaded: the site gets `{potok: 1, event: "reconnected"}` and stays on the page its reader is on.
* The page a reader is on: a frame with a `data-potok-api` attribute (an empty one will do) and a web address is remembered. The site posts `{potok: 1, event: "page", page}` after `hello` and whenever its reader moves (`location.pathname + location.search + location.hash`). The SDK keeps it in the app's `localStorage` copy (key `__potok_page__:<the frame's address>`), only as a path of the frame's own site (`site_path.js`: same origin, no `//`, scheme or backslash, at most 1024 characters), and when Potok builds the frame again (another tab, the language, a reconnect) the frame opens there. Until the page says where to go, the frame waits with no address (at most 3 s, a fresh copy of it, as Chrome may leave a frame of another site blank when its address changes mid-load), so its first page does not flash.
* A link to a chapter: `?page=<path>` on the group's page opens the first such frame on that path, before anything remembered, and the page's address follows that frame's reader without new history entries (`site_page`), so a shared or copied address opens the same chapter. A guest's card of the link and the way back after logging in keep it. An app of its own writes the screen it shows into the same `?page=` (`linkPage`), and an entry it pushed belongs to it: `registerAppHistory` leaves Back and Forward to the app.

What this cannot check: the sandbox leaves the site no origin, so the SDK cannot tell which document stands in that frame. Whatever opens there gets the same answers and the same calls, in the viewer's name. The list is therefore the editor's to keep short, and the site's part is to keep other hosts' pages out of its frame (the adapter opens their links in a new tab). The site's code is also not kept with the group, as an uploaded app's is: the frame runs whatever that address serves at the time.

### Legacy API

Apps written before the sandbox ran inside the page and found the API on `document.getElementById("group-panel-description").potok`. The SDK keeps that working. Once the page is ready, it sets `potok` on `#group-panel-description` to a shim (also `window.__potokLegacy`):

* `el` (`#group-panel-description`) and `abortController` (for `{signal}` listener options)
* `insertGroupValue(content, options)`: `insertValue`, where `content` must be a string (a JSON object)
* `updateGroupDescription(description, options)`: `updateDescription`
* `getGroupDescription()`: resolves to `{description, descriptionFormat}` (format defaults to `"html"`)
* `getGroupDataValues(options)`: without `options.limit`, resolves to every value as `{ok: true, values}` (fetched in pages of 200 in the order of `options`, at most 5,000); with it, to one `listValues` page
* `getCurrentProfile()`
* `setNewValueCallback(fn)`: a single callback (a new one replaces it) that receives a `phx:new_data_value` `CustomEvent` with the value as `detail`

## Internationalization

The application currently ships with:

* `en` for English
* `sr` for Serbian in the Latin script (the default locale)
* `sr_Cyrl` for Serbian in the Cyrillic script

Translations live under `priv/gettext/`. Locale switching is exposed through the UI and backed by `PotokIdeWeb.Locale` in both Plug and LiveView flows.

`sr_Cyrl` is generated from `sr`, so don't edit its files by hand: change `sr` and run `mix potok.sr_cyrl`. A test fails when the two are out of step.

## Project Structure

High-level layout:

```text
.
|- .github/workflows/      # iOS build/TestFlight, Android build/Play and Fly deploy workflows
|- assets/
|  |- css/                 # Tailwind CSS entrypoint
|  |- js/                  # Phoenix / LiveView JavaScript entrypoint and app SDK
|  |- vendor/              # Bundled frontend vendor files
|  |- android/, ios/       # Capacitor native projects
|- config/                 # Environment-specific configuration
|- docs/                   # iOS secrets and checklist, the Feed apps as an App API example, a site in an app's frame
|- lib/
|  |- potok_ide/           # Domain contexts, schemas, repo, mailer, release helpers
|  |  |- accounts/         # Account schema and auth-related domain code
|  |  |- social/           # Profile, group, value, role, attachment schemas, access and inheritance
|  |  |- events/           # Calendar events, repeat rules, reminders and iCalendar export
|  |  |- polls/            # Polls: schemas, rules, decisions, statistics, deadlines, export
|  |  |- storage/          # Local and S3 storage adapters for attachments
|  |  |- link_previews/    # HTTP fetcher for Open Graph previews
|  |  |- push_notifications/ # Web Push and FCM senders
|  |  |- accounts.ex       # Account context
|  |  |- social.ex         # Social context
|  |  |- events.ex         # Calendar context
|  |  |- polls.ex          # Polls context
|  |- potok_ide_web/       # Web interface, routing, LiveViews, components
|  |  |- components/       # Shared UI components and layouts
|  |  |- controllers/      # Controller endpoints and session actions
|  |  |- live/             # LiveViews for auth, profiles, groups, invitations
|  |  |- account_auth.ex   # Account auth helpers for Plug and LiveView
|  |  |- profile_auth.ex   # Current profile loading and enforcement
|  |  |- locale.ex         # Locale resolution and LiveView mounting
|  |  |- router.ex         # Route and live_session composition
|- priv/
|  |- gettext/             # Translation catalogs
|  |- repo/                # Migrations and seeds
|  |- static/              # Compiled static assets
|- rel/                    # Release overlays and startup scripts
|- load_test/              # Docker stress test of the production release
|- test/                   # ExUnit tests for contexts and web layer
|- Dockerfile              # Multi-stage production image build
|- fly.toml                # Fly.io deployment configuration
|- mix.exs                 # Dependencies, aliases, and project config
```

## Running A Release With Docker

The repository includes a multi-stage `Dockerfile` that builds a production release and starts it with `/app/bin/server`.

The release image currently builds with:

* Elixir `1.18.2`
* Erlang/OTP `27.3.4`
* Debian `trixie-20260223-slim`

Build the image:

```sh
docker build -t potok-ide .
```

Run the release container by providing the required runtime configuration:

```sh
docker run --rm -p 4000:4000 \
  -e PHX_SERVER=true \
  -e PHX_HOST=localhost \
  -e PORT=4000 \
  -e SECRET_KEY_BASE=your-secret \
  -e DATABASE_URL=ecto://USER:PASS@HOST/DATABASE \
  -e MAILGUN_API_KEY=your-key \
  -e MAILGUN_DOMAIN=mg.example.com \
  -e MAILER_FROM_EMAIL=no-reply@mg.example.com \
  potok-ide
```

Notes:

* The Docker image is production-oriented. It does not provide code reloading or a local dev shell workflow.
* Your `DATABASE_URL` must point to a database reachable from inside the container.
* Asset compilation happens during image build through `mix assets.deploy`.
* Runtime avatar generation relies on ImageMagick SVG rendering support (for example `imagemagick` + `librsvg2-bin` on Debian-based images).

## Running A Release Without Docker

Build a release locally:

```sh
set MIX_ENV=prod
mix release
```

Start it with the required runtime variables available:

```sh
set PHX_SERVER=true
_build/prod/rel/potok_ide/bin/server
```

On Unix-like shells, the equivalent is:

```sh
MIX_ENV=prod mix release
PHX_SERVER=true _build/prod/rel/potok_ide/bin/server
```

## Production Configuration

Production configuration is loaded from runtime environment variables.

Required in all production setups:

* `DATABASE_URL`
* `SECRET_KEY_BASE` (changing it breaks the address of every picture stored in a description, see `GET /pictures/:token`)
* `MAILER_FROM_EMAIL`

Required when using Mailgun (`MAILER_ADAPTER=mailgun`, default):

* `MAILGUN_API_KEY`
* `MAILGUN_DOMAIN`

Required when using Gmail (`MAILER_ADAPTER=gmail`):

* either `GMAIL_API_ACCESS_TOKEN`
* or both `GMAIL_CLIENT_ID` and `GMAIL_CLIENT_SECRET`

Optional environment variables:

* `MAILER_ADAPTER` defaults to `mailgun`
* `PHX_HOST` defaults to `example.com`
* `PORT` defaults to `4000`
* `POOL_SIZE` defaults to `10`
* `ECTO_IPV6` enables IPv6 socket options when set to `true` or `1`
* `DNS_CLUSTER_QUERY` configures distributed node discovery
* `MAILER_FROM_NAME` defaults to `Potok`
* `MAILGUN_BASE_URL` can be set to `https://api.eu.mailgun.net/v3` for EU Mailgun accounts
* `GMAIL_TOKEN_URL` overrides the Gmail OAuth token endpoint
* `GMAIL_REFRESH_TOKEN` can be provided for initial Gmail token bootstrap
* `PHX_SERVER=true` enables the web server for releases if your runtime does not already set it
* `BOOTSTRAP_ACCOUNT_EMAIL` and `BOOTSTRAP_ACCOUNT_PASSWORD` (both together) make sure an account with that login exists at startup
* `ANDROID_APP_LINK_PACKAGE` (default `rs.potok.ide`) and `ANDROID_APP_LINK_SHA256_CERT_FINGERPRINTS` for Android App Links
* `IOS_APP_LINK_TEAM_ID`, `IOS_APP_LINK_BUNDLE_ID` (default `rs.potok.ide`), `IOS_APP_LINK_APP_ID` and `IOS_APP_LINK_PATHS` (default `/accounts/log-in/*`) for iOS Universal Links

File attachments (without `BUCKET_NAME` attachments are off in production):

* `BUCKET_NAME` turns on the S3 storage adapter
* `AWS_ACCESS_KEY_ID` and `AWS_SECRET_ACCESS_KEY` are required with it
* `AWS_ENDPOINT_URL_S3` defaults to `https://fly.storage.tigris.dev`
* `AWS_REGION` defaults to `auto`
* `S3_VIRTUAL_HOST=true` uses virtual-host style bucket URLs
* `ATTACHMENT_MAX_FILES` (default `10`) and `ATTACHMENT_MAX_FILE_SIZE_MB` (default `100`) set the limits per value

Operational notes:

* `PHX_HOST` is used to build endpoint URLs in production.
* `PORT` is read in all environments, not just production.
* `MAILGUN_BASE_URL` is useful for EU-region Mailgun accounts.
* `DNS_CLUSTER_QUERY` is only needed when you want DNS-based node discovery across multiple running nodes.

## Fly.io Deployment

The repository already contains `fly.toml` with these defaults:

* app name: `potok-ide`
* primary region: `fra`
* runtime host: `potok.rs`
* internal service port: `8080`
* release command: `/app/bin/migrate`
* preconfigured runtime env: `PHX_HOST=potok.rs`, `PORT=8080`, `MAILER_FROM_NAME=Potok`

Example Fly.io secrets setup:

```sh
fly secrets set SECRET_KEY_BASE=your-secret
fly secrets set DATABASE_URL=ecto://USER:PASS@HOST/DATABASE
fly secrets set MAILGUN_API_KEY=your-key MAILGUN_DOMAIN=mg.example.com MAILER_FROM_EMAIL=no-reply@mg.example.com
fly secrets set MAILER_FROM_NAME="Potok"
fly secrets set ANDROID_APP_LINK_SHA256_CERT_FINGERPRINTS="your-signing-cert-sha256"
fly secrets set IOS_APP_LINK_TEAM_ID="ABCDE12345" IOS_APP_LINK_BUNDLE_ID="rs.potok.ide"
```

For file attachments, `fly storage create` creates a Tigris bucket and sets `BUCKET_NAME`, `AWS_ACCESS_KEY_ID`, `AWS_SECRET_ACCESS_KEY`, `AWS_ENDPOINT_URL_S3` and `AWS_REGION` as app secrets.

For Android App Links, `ANDROID_APP_LINK_SHA256_CERT_FINGERPRINTS` should contain one or more comma-separated SHA-256 certificate fingerprints for the APK signing keys that should be allowed to open `https://potok.rs/accounts/log-in/...` inside the app. Use your debug key for `npm run cap:run:android` testing and add your release key fingerprint before shipping a signed release.

For iOS Universal Links, `IOS_APP_LINK_TEAM_ID` should be your Apple Developer Team ID and `IOS_APP_LINK_BUNDLE_ID` should match the bundle identifier used by the signed iOS app. If you prefer to set the full value yourself, use `IOS_APP_LINK_APP_ID` with the `TEAMID.bundle.id` format.

Deploy with:

```sh
fly deploy
```

`fly.toml` already enables HTTPS, exposes the app on port `8080`, and runs migrations during deployment.

`.github/workflows/fly-deploy.yml` deploys on pushes to `main`, which this repository does not use (the main branch is `dev`), so deploys are run by hand with `fly deploy`.

### iOS build and TestFlight workflow

The repository now includes `.github/workflows/ios-build-publish.yml`, which runs on GitHub-hosted macOS runners and performs these steps:

* installs npm dependencies in `assets/`
* syncs the Capacitor iOS project with `npm run cap:sync:ios`
* imports an Apple distribution certificate and the provisioning profiles of the app and its Share Extension
* archives the Xcode project and exports an IPA
* uploads the IPA as a GitHub artifact
* optionally uploads the IPA to App Store Connect / TestFlight

Current iOS versioning in the project:

* `MARKETING_VERSION` is currently `1.0` in `assets/ios/App/App.xcodeproj/project.pbxproj`
* `CFBundleVersion` is wired to `CURRENT_PROJECT_VERSION` in `assets/ios/App/App/Info.plist`
* the workflow overrides `CURRENT_PROJECT_VERSION` with the GitHub Actions run number, so each workflow run gets a unique build number automatically

Required GitHub Actions secrets:

* `CAPACITOR_SERVER_URL`
* `IOS_BUILD_CERTIFICATE_BASE64`
* `IOS_BUILD_CERTIFICATE_PASSWORD`
* `IOS_BUILD_KEYCHAIN_PASSWORD`
* `IOS_BUILD_PROVISION_PROFILE_BASE64`
* `IOS_BUILD_PROVISION_PROFILE_NAME`
* `IOS_SHARE_PROVISION_PROFILE_BASE64` and `IOS_SHARE_PROVISION_PROFILE_NAME` (the Share Extension `<bundle id>.share`, see "Share to Potok")
* `IOS_DEVELOPMENT_TEAM`
* `IOS_BUNDLE_IDENTIFIER`
* `IOS_FIREBASE_GOOGLE_SERVICE_INFO_BASE64`
* `APP_STORE_CONNECT_KEY_ID`
* `APP_STORE_CONNECT_ISSUER_ID`
* `APP_STORE_CONNECT_PRIVATE_KEY_BASE64`

Publish a new iOS build:

1. Commit and push the code you want to ship.
1. If this should appear as a new app version in App Store Connect, bump `MARKETING_VERSION` in `assets/ios/App/App.xcodeproj/project.pbxproj` before pushing. You usually only do this for a new public version such as `1.0` to `1.1`. The build number does not need a manual bump.
1. Make sure the required GitHub Actions secrets listed above are up to date.
1. Open GitHub Actions and run `iOS Build And Publish` with `upload_to_testflight=true`.
1. Wait for the workflow to finish. It will upload the `.ipa` artifact to GitHub either way, and when `upload_to_testflight=true` it also sends the build to App Store Connect.
1. In App Store Connect, wait for processing to finish, then add the build to TestFlight testing or to the App Store release you are preparing.

You can also trigger the workflow from the command line:

```powershell
gh workflow run "iOS Build And Publish" --repo aberged/potok-ide -f upload_to_testflight=true
```

Set `upload_to_testflight` to `false` if you only want a signed artifact without publishing it to TestFlight.

For iOS push-enabled builds, make sure the provisioning profile includes the Push Notifications capability and that `IOS_BUNDLE_IDENTIFIER` matches the identifier registered in both Apple Developer and Firebase.

For exact PowerShell and macOS secret commands plus a checked Apple Developer and Firebase review against the current Potok bundle id, see `docs/ios-secrets-and-checklist.md`.

### Android build and Google Play workflow

`.github/workflows/android-build-publish.yml` does for Google Play what the iOS workflow does for TestFlight. It runs by hand on a GitHub-hosted Ubuntu runner and:

* installs npm dependencies in `assets/` and writes `google-services.json` from a secret
* syncs the Capacitor Android project with `npm run cap:sync:android` against `CAPACITOR_SERVER_URL`
* builds the signed Android App Bundle with `./gradlew bundleRelease`, with the upload key from a secret
* uploads the `.aab` as a GitHub artifact
* optionally sends it to a Google Play track with the release notes in `assets/android/whatsnew/`

Inputs:

* `track`: `internal` (default), `v2` (the closed testing track "druga kap", where the testers are), `alpha`, `beta` or `production`
* `status`: `completed` (default) or `draft`, which waits for a click in Play Console
* `upload_to_play`: `true` (default); `false` only builds the artifact

Versioning:

* every run gets its own `versionCode`, 100 plus the run number (`-PpotokVersionCode`), as the iOS build number comes from the run number, so Play never sees one twice
* `versionName` stays in `assets/android/app/build.gradle`; raise it for a new public version such as `1.0.5` to `1.0.6`
* a local build keeps the `versionCode` written in `build.gradle`, which is lower than the pipeline's, so Play gets its builds from the pipeline only

Release notes: `assets/android/whatsnew/whatsnew-<language>` (at most 500 characters each), one file per language of the store listing (only `sr` for now). Change them before a run; a language the listing does not have makes the upload fail.

Required GitHub Actions secrets:

* `CAPACITOR_SERVER_URL` (shared with iOS)
* `ANDROID_UPLOAD_KEYSTORE_BASE64`: the upload keystore (`.jks`), base64
* `POTOK_UPLOAD_STORE_PASSWORD`, `POTOK_UPLOAD_KEY_ALIAS`, `POTOK_UPLOAD_KEY_PASSWORD`: the same names and values as in `release-signing.properties`; Gradle reads them from the environment
* `ANDROID_GOOGLE_SERVICES_JSON_BASE64`: `assets/android/app/google-services.json`, base64
* `PLAY_SERVICE_ACCOUNT_JSON`: the JSON key of a Google service account allowed to release the app (needed only with `upload_to_play=true`)

The service account, once:

1. In Google Cloud Console (the Firebase project or any other), enable the **Google Play Android Developer API**.
1. Under **IAM & Admin → Service accounts**, create an account (for example `potok-play-publisher`) without roles, then **Keys → Add key → JSON**, and keep the file outside the repository.
1. In Play Console, **Users and permissions → Invite new users**: the service account's email, with app permissions for Potok to release to testing tracks, release to production and manage testing tracks. The permission can take a few hours to work.
1. Put the JSON file's content into `PLAY_SERVICE_ACCOUNT_JSON`.

Publish a new Android build:

1. Commit and push the code you want to ship; raise `versionName` for a new public version and update `assets/android/whatsnew/`.
1. Run `Android Build And Publish`, by default to internal testing:

```powershell
gh workflow run "Android Build And Publish" --repo aberged/potok-ide --ref dev -f track=internal
```

1. Check the build on a phone from internal testing, then move it to production with **Promote release** in Play Console, or run the workflow again with `track=production`.

## Maintenance Notes

Use `mix precommit` as the final verification step for code changes. If you change the domain model, routes, or deployment assumptions, update this README at the same time so it stays aligned with the application. The landing page, the domain map at `/domain` and the help page at `/pomoc` follow the same rule: see "Landing page, domain map and help" in `AGENTS.md`.
