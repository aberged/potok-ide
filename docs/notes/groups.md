# Groups

How a group is made and what kind it is, how groups are found (the sub-groups bar, shortcuts, the column of your groups, pins), followed, reacted to and deleted. Who may do what inside a group is in [access](access.md).

## Presets and kinds

"Kreiraj podgrupu" opens a dialog of presets ([create_menu.ex](/lib/potok_ide_web/live/group_live/show/create_menu.ex)) that puts [GroupPresets](/lib/potok_ide/social/group_presets.ex) to work through `Social.create_group_from_preset/6`. "Podesi sve ručno" leads to the full form at `/groups/:id/create_group` (`Social.create_group/3`), which sets everything by hand.

- **The presets** are `chat folder feed polls questionnaire map orders budget site page projekti flajeri` (`GroupPresets.keys/0`). The form's key is `questionnaire`, because the menu's own form already has the element id `form`. The root offers all but `map` (`keys_for/1`): the root has its own map of every placed group, and a Map app right under it would show only part of that.
- **A preset only fills in settings any group has**, so everything can be changed later. The group keeps only the preset's name in `groups.preset`, for the mark on its avatar. `preset` is never cast: `create_group_from_preset` sets it and `Social.change_group_preset/4` changes it. A `.feed`, a `.site` and an app's file groups keep nil.
- **Defaults** (`defaults/2`): only a feed and a site start public, and only under the root or a public parent, because a public child of a closed group would show it to everyone. Members are inherited except right under the root.
- **Where it leads:** a feed opens its `.feed`, because an empty Feed only says there is no news and has no way to write; a page opens `/edit_group?section=description`; the rest open the group.
- **Nine presets open on an app** (`@apps`: feed polls questionnaire map orders budget site projekti flajeri). Their HTML is a committed copy in `priv/apps` (the `app-build` skill). Each group keeps the copy it was made with. A newer build reaches it only through "Osveži na najnoviju" (`Social.refresh_app/3`, [app_builds.ex](/lib/potok_ide/social/app_builds.ex)), which replaces only a copy Potok recognises as one of its own builds and leaves the data where they are. A Feed brings its `.feed` FeedCreator along.
- **Nobody hears of a group before it all stands.** `create_group/3` broadcasts at once, so a preset inserts through `insert_group_quietly` and calls `broadcast_group_created/4` after the outer transaction, once the `.feed` or `.site` exists too.
- `.feed` and `.site` are exact names the apps look for (`feed_group_name/0`, `site_group_name/0`).

### The kind mark and the kind filter

- **`GroupPresets.shown/1`** gives the preset while the group still fits it: an app preset while `uses_api`, any other while not. Otherwise the avatar shows a puzzle for any app and nothing for a plain group (`Components.group_kind_mark/1`, icons from `CreateMenu.mark/1`). Groups made before presets were kept are not guessed.
- The same rule in SQL is `shown_kind_sql/1` in [social.ex](/lib/potok_ide/social.ex): the preset, `'app'` or `'none'`, the names `GroupPins.kind/1` uses too. `shown/1` trusts only `uses_api`: a Feed group with another app pasted in still shows Feed.
- **The sub-groups bar** has two menus built from [choice_menus.ex](/lib/potok_ide_web/live/group_live/show/choice_menus.ex) (`choice_toggle/1` opens `choice_menu/1` on the client, hook `.ChoiceMenu`): membership (`relation_choices/1`: all, member, creator, follower, news; the root's map passes `news?: false`) and kind (`kind_choices/0`: every preset, "App", "No kind"). One pick per menu, and every group falls under exactly one kind. One menu with short labels instead of toggle buttons, because more buttons overflow a 360 px bar.
- The queries take `:relation` (`"member"` is any membership row, inherited too; `"creator"` is `creator_id`; `"follower"` see [Following](#following-and-notices); `"news"` below) and `:preset`. In the folder view a filter works like the search: it matches at any depth and shows the folders on the way. `clear_children_filters` takes both off.
- **The relation stands in the page's address** (`?relation=`, `route_relation/5` and `maybe_put_relation_query/4` in show.ex) on a tab that lists sub-groups, so going back finds it again; a new visit starts at all. The direct conversations leave it out. The kind is not kept between groups.
- **The root's kind switch** (`#group-sub-groups-kind-tabs`: conversations or groups) sits in its header on every tab. On a tab that does not list the sub-groups (`needs_children?/2` false: calendar, map, polls, notices…) a click patches to `/groups/:root/sub_groups?sub_groups_kind=…` keeping the remembered view and relation, rather than adding the kind to that tab's address; `maybe_put_sub_groups_kind_query/4` writes the kind only on the tabs that list them.
- **"Gde ima novosti"** (`news`) keeps the groups with something new at or below them (`Social.news_group_ids/3`): unread values outside muted groups and what waits for the viewer in a process, both from the counts the page already keeps live, plus `news_extra_group_ids/2`, the join requests the viewer decides and the notices not read yet, hung from the root with the groups above them. A notice counts until read even after unfollowing, as on the bell. A read value or a new one changes the list by itself; a request or notice that comes or goes reads the extras again (`news_changed/1`). The root's map leaves it out (`Social.map_relations/0`), as it would change with every value read.

### Kind pictures

Every preset group starts with its kind's picture, a white heroicon on Potok blue: PNGs in `priv/kinds`, drawn by `priv/kinds/build.sh` (ImageMagick), read by `GroupPresets.picture/1`. PNG because push notifications cannot show SVG. It is an ordinary picture, replaceable in Uredi grupu. `attrs/3` with `picture: false` skips it; the area import passes that, as its thousands of `page` groups are meant to have none. Only existing forms without a picture got theirs by a migration: do not backfill other kinds, which would reach those imported groups too.

### Form link cards

A link to a form (a group that `shown/1` says is a `questionnaire`) in a chat value gets a card with the form's icon, title and subtitle from its config ([form_links.ex](/lib/potok_ide_web/form_links.ex), `FormLinks.card/1`, `AppData.get_config/2`). More in [link-cards](link-cards.md).

- A closed form gets the card too, but only those who may open the form see it: its members, or everyone for a public form (`"open"`, from `AppData.public_config?/2`). Others see the card a guest would get when the group is public (`"guest"` inside the card), else a plain link (`LinkPreviews.visible/2`, `members_only_group_id/1`).
- Only chat values ask for members-only cards (`LinkPreviews.fetch/2` with `closed_forms: true`, from `@value_links` in social.ex); notices get only cards anyone may see. The page decides per viewer through `with_link_access/2` in show.ex (the virtual `Value.link_preview_visible`).
- A card is a snapshot from posting time.

### Changing the kind

Uredi grupu → Osnovno, row `#group-edit-kind`, dialog [kind_menu.ex](/lib/potok_ide_web/live/group_live/show/kind_menu.ex) (`group_kind_*` events, handled in show.ex because saving reaches the edit form and the sub-groups list).

- `GroupPresets.change_plan/4` is pure and is read both by the dialog and by `Social.change_group_preset/4`, so what the editor is told is what happens. `Social.group_kind_facts/2` reads what it needs.
- **Nothing is deleted.** What stood in the description moves to an alternative description seen only by role `admin` (editors see restricted alternatives anyway, `Access.sees_alt_description?/2`), with everything its app kept (`AppScope.move/4`). The old description's versions in the history become editors-only too (`History.close_description/2`).
- The decision is by `uses_api`, not by the old kind: a chat with a pasted app parks the app. A text is parked only when an app replaces it. "No kind" only drops the name.
- The picture follows only when it is the old kind's PNG or none: a picture of the group's own stays.
- A feed reuses its oldest `.feed`, and leaving Feed keeps the `.feed`; a site and its `.site` the same.
- Refused for the root, a direct conversation, a thread, the `.feed` or `.site` of an app and an app's file groups (`kind_here?/2`), and when the group already holds the maximum of alternative descriptions.
- **[AppScope](/lib/potok_ide/social/app_scope.ex)** is everything an app keeps: data values, `app_processes`, `app_profile_entries` and the file values whose `data.alt` names it. A move takes all of it, so the app left behind starts empty. `swap/4` goes through a temporary alternative row, because the unique indexes are checked row by row.
- **The edit form saves only what the editor changed** (`edited_attrs/2` in show.ex) and refuses a description edit when the description, `uses_api` or `preset` moved since the form was built (`description_moved?/3`). Otherwise a form opened before a kind change or an app's own `updateDescription` writes the old description back.
- Known limits: a guest's open frame keeps the old app until it reloads; an app's `localStorage`, kept per place and viewer, passes to the new app.

### Traps

- A new kind needs an entry in `@kinds` of [group_pins.ex](/lib/potok_ide/social/group_pins.ex), or `PinIcons.kind_look/1` crashes on its `List.keyfind` match. The kind filters, the root map's filter and the Map app's place kinds follow `CreateMenu.kinds/0` and `keys_for/1` by themselves.
- `CreateMenu` writes each mark's icon name out in full: Tailwind builds CSS only for icon names it finds in the source.
- `mix potok.sr_cyrl` spells "feed" in Cyrillic (`@words`), so a sentence that names `.feed` passes it as `%{name}`. `FeedCreator` is in `@kept`.
- The /domain copy test refuses a space before a dot (the sign of a gap around a link), so `.feed` cannot stand in that copy.
- The rollback test in `group_presets_test.exs` needs a trigger on `groups`, which locks the table, so the file is `async: false`.
- The empty chat's "start the conversation below" depends on `can_post`: a member who may not write must not be invited to.
- `mix gettext.extract --merge` can guess a fuzzy translation from a near msgid ("Folderi" for "Folder"): read the fuzzy entries.

## Shortcuts

A shortcut ("Prečica", [group_shortcut.ex](/lib/potok_ide/social/group_shortcut.ex), table `group_shortcuts`) is a row in a group that opens a deeper group, like a shortcut on a computer. Nested groups never show in the root's list, and a shortcut brings one up without moving it. It is made only from the "Kreiraj podgrupu" menu (`group_create_menu_shortcut*` events).

- **Shared:** everyone who sees the parent and the target sees it. A private target stays hidden from non-members.
- **Placing** (`Social.create_group_shortcut/3`) takes membership and `create_subgroups` in the parent and a target the profile sees (`Visibility.plain_groups`). Not the root, the parent itself or one of its own sub-groups, a thread, a direct conversation or an app's record. One per parent and target (`{:error, :already_listed}`). `search_shortcut_targets/4` with an empty search lists the profile's own groups the parent does not hold yet.
- **Removing** (`delete_group_shortcut/2`): its author or an admin of the parent, from any visible parent, so a leaf deep in the folder view has the menu too. The target is untouched. Deleting either group deletes the shortcut (both keys `on_delete: :delete_all`).
- **In lists** the row is the target `Group` with the virtual `shortcut_id`, so stream and badge ids stay one per list: a fourth `UNION` arm, `shortcut_children_sql/2`. In folders it is a leaf (no children counted), and the folder search skips shortcuts. `sub_group_count` and `child_count` count visible shortcuts.
- **Unread:** the row shows the target's count but never adds to the parent's, the root's or a kind's badge.
- **Live:** an update, withdrawal or deletion of a target tells the shortcut parents too (`broadcast_shortcut_parents`). The page tracks targets it has not loaded (`track_shortcut_child`, `:unloaded_shortcut_targets`, read only while the list is not all loaded). `child_on_list?` asks `ProfileAuth.unread_groups`, which costs no query.
- The App API does not see shortcuts.

### Traps

- **JIT:** `FROM group_shortcuts s JOIN groups g ON g.id = s.target_id` gets a generic plan that walks `groups_pkey` in id order: fast for low target ids, hundreds of milliseconds to over a second with JIT for high ones. `g.id = ANY(ARRAY(SELECT target_id ...))` (`shortcut_targets_sql/1`) reads each by its key. Seed test targets with high ids (`ORDER BY g.id DESC`) to see it.

## The column of your groups

[group_sidebar.ex](/lib/potok_ide_web/live/group_live/show/group_sidebar.ex): beside a group's page from `xl` (80rem), top down a search, the pinned groups, the tree of the viewer's groups and its direct conversations (up to 20). The root has none: its page is that list.

- **The tree** is the root's folder view without public groups the viewer is not in: `SubGroupTree` with `public?: false, threads?: false, records?: false`, so memberships, followed groups and the folders on the way, with detached groups at the top. Folders on the way to the page's group come open, and so do the ones this browser remembers (`localStorage` `potok:group-sidebar-open`, at most 300, sent with `group_sidebar_load`).
- **Counts** let every number of the home badge be followed down: a closed folder counts its whole sub-tree, an open one only what its shown sub-groups do not (its own values and threads). Shortcut leaves are left out. What waits for the viewer counts the same way.
- **It loads only once the browser says it shows** (`.GroupSidebar` pushes `group_sidebar_load`), so a phone never pays for it. Its button hides it on the device: `data-group-sidebar="hidden"` on `<html>`, kept in `localStorage` `potok:group-sidebar` and read before the first paint.
- **Records are left out** (`records?: false` in `list_sub_group_folders`, `search_sub_group_folders`, `SubGroupTree`, the counts and the detached walk): an app can make a profile a member of hundreds of thousands of records. The partial index `groups_plain_id_index` (`groups(id) WHERE external_key IS NULL`) narrows memberships to plain groups. The sub-groups tab keeps records.
- **The tree search** (`search_sub_group_folders`) runs in `Repo.with_statement_timeout(3_000, jit: false)` and gives `{[], true}` on a timeout; the root's folder search shares it. With JIT the walk took seconds.
- Rows show the group's avatar with its kind mark (`Components.group_kind_mark/1`), from `Social.group_avatar_facts/1` read once per loaded id; folders on the way that the viewer is not in are dimmed.

### Pinned groups

[pinned_groups.ex](/lib/potok_ide/social/pinned_groups.ex), table `pinned_groups`: up to 20 per profile, seen only by it, in the order its `position` column gives them. A new pin goes last, and the rest the profile arranges (`reorder/2`). Any group it sees but the root and a direct conversation. A pinned group it no longer sees stays pinned but is not listed; a reorder that does not name it puts it after the ones it named. `list/1` reads pins with their path names in one recursive statement, `ORDER BY position, id`.

- `Social.pin_group/2`, `unpin_group/2` and `reorder_pinned_groups/2` broadcast `{:group_pins_changed, profile_id}`. Menu items `#group-pin` / `#group-unpin`, and `#<prefix>-pin` on a row's menu (`pin_item` in [group_menu.ex](/lib/potok_ide_web/live/group_live/show/group_menu.ex)).
- The pinned ids ride in `Social.nav_counts/2` into `socket.private[:pinned_group_ids]`, so the menu needs no query of its own.
- **A drag** ends in `pinned_reorder` ([show.ex](/lib/potok_ide_web/live/group_live/show.ex)), which keeps the order and answers through the profile's own `{:group_pins_changed, _}`. The grip (`data-pin-grip`) is the only part of a tile or a row that carries `touch-none`: a finger still scrolls the strip and the column over the rest of an item, and a long press on the item's link still opens the link menu ([longpress.js](/assets/js/longpress.js)). The grip stands outside the link for that reason.
- **The arrows** on the grip (`phx-keydown="pinned_move"`: left and right in the strip, up and down in the column) move a pin one place for whoever does not drag; the server works the new order out from the pins it sees.
- **Where a group landed is said out** (`#root-pinned-status`, `#group-sidebar-pinned-status`, `aria-live="polite"`, `@pinned_status`), because the tiles themselves only move.
- **The hook** is [pinned_reorder.js](/assets/js/pinned_reorder.js) (`PinnedReorder`) on both lists, `data-pinned-reorder="x"` in the strip and `"y"` in the column. It moves the `<li>` under the pointer as it passes a middle, scrolls the list at its edges, and pushes `pinned_reorder` with `ids` and the `id` that moved once the order changed. The strip's `snap-x` fights a drag, so the hook turns `scroll-snap-type` off meanwhile. The pointer is captured by the **list**, not by the grip: moving a tile in the DOM takes a capture on a node inside it away (`lostpointercapture`), and then the drop never reaches the page.
- A test reaches the drag with `render_hook("pinned_reorder", %{"ids" => ..., "id" => ...})` on the list: it moves keyed `:for` entries in one patch, so keep the fixtures' names fixed if LiveViewTest complains with `BadMapError ... template_static` (see `provera`).

### On phones and tablets

- Below `xl` a header button (`#group-sidebar-sheet-show`, `xl:hidden`) dispatches `potok:group-sidebar-sheet`; the column's hook, mounted at every width, pushes `group_sidebar_sheet` with the remembered folders. `GroupSidebar.sheet/1` is a top-layer `<dialog id="group-sidebar-sheet">`: a bottom sheet (88dvh) on a phone, a left panel (`w-80`) from `sm`.
- **One DOM for both.** `contents/1` and `search_form/1` render either in the aside or in the dialog (`@sidebar_sheet?`), never both, so ids and tests stay the same. `#group-sidebar-scroll` stays in the aside so the `.GroupSidebar` hook keeps its element.
- `open_sheet/2` opens at once and sends `{:group_sidebar_load, params}` to the page, so the skeleton shows rather than a wait. `.GroupSidebarSheet` closes on cancel (Esc, Android back) and when the screen reaches 80rem.
- Touch: `pointer-coarse:` rows are 44 px tall, the unpin × always shows, the chevron gets a taller hit area.
- **The pinned strip** (`PinnedStrip.strip/1`) stands at the top of the root's groups tab on every screen, through the `:before_list` slot of `SubGroupsTab.panel`. `@root_pins` is read only when `socket.private[:pinned_group_ids]` is not empty, so the root costs no query for most people. Hidden on the conversations tab and while searching.

### Traps

- `query_count_test.exs` bounds the queries of each page. A per-page "pinned?" query broke it: fold such a read into `nav_counts` instead of raising a bound.

## Following and notices

[notices.ex](/lib/potok_ide/notices.ex) with `GroupFollow`, `GroupNotice` and `GroupNoticeReceipt`.

- **Who follows:** anyone who may see a plain group: any signed-in profile in a public group, members in a private one. Not the root, direct conversations or threads. Nobody is followed in automatically; blocks do not touch following.
- **Push** needs both switches: the follow's (`GroupFollow.push`, on by default) and the profile's (`profiles.notice_push`, never cast, `set_notice_push/2`).
- **Sending** takes `send_notices` (admins hold it as every permission, so the permission needed no data migration). A notice is one markdown text of 1 to 2,000 characters, with a check that it is not blank (`group_notices_body_check`). `RateLimit` `:group_notice` allows 10 an hour per group, counted for all machines, because each notice is a push to every follower; a body that fails validation costs no attempt.
- **Delivery:** one receipt per follower who may see the group at that moment, never the author, by one `INSERT ... SELECT`. Receipts stay after unfollowing; a later follower finds older notices on the group's page. No edit; the author or anyone who sends notices deletes one, with its receipts.
- **Counts:** a separate unread counter. `/notices` reads all, the group's tab reads that group's. The badge is two columns of `Social.nav_counts/2` (capped at 1,000, with `MAX(id)` as `as_of`).
- The follower count shown is of followers who still see the group; there is no list. The author's name shows only to members (followers hear from the group). The App API does not see notices.
- **Topics:** `notices:<profile_id>` (`ProfileAuth` subscribes for the page's profile) and `group_notices:<group_id>` (the group page), never `profiles:` or `groups:`, whose LiveViews do not all know every message.
- The push opens `/groups/:id/notices?notice=N`, which works for whichever profile the account uses.
- The first link's card is fetched after sending; notices get only cards anyone may see (no members-only form cards, see [link-cards](link-cards.md)).

### Following and the root's lists

- "Grupe koje pratim" is the fourth membership choice (key `follower`, `hero-bell`, short label "Follower"/"Pratilac", since "Following" already means "Pratiš" on the notices tab). The root's map shares `relation_choices/1` (without news) and the switch below.
- With "Javne grupe" off, followed public groups still show, and so do the groups above them, or a followed group deep in the tree would be unreachable in folders. `member_paths_sql/2` is the parents of memberships `UNION` followed public groups `UNION` the walk up, used by the list, folders, search and map, so the public filter stays one `IN member_paths`. The `followed` CTE (follows the profile may still see) is only for the follower match in search and map.
- A follow made on another page reloads the root's list or map (`follows_changed` in show.ex, `RootMapState.follows_changed/1`). `child_on_list?` asks `Notices.follows?/2` last.

### Traps

- Tests that send more than 10 notices hit the group's limit: insert rows directly for paging tests.
- **JIT:** mixing follows into the membership seed as one `(SELECT … UNION SELECT …)` with an `OR EXISTS` in the public filter grew the planner's estimate past the JIT threshold for a profile in thousands of groups (several times slower). As a separate `UNION` arm it is not.

## The root's "Javne grupe" switch

Only the root has it. Off by default: the root hides public groups the viewer is not in, on every level of its folder view and in its search, but keeps those the viewer follows and those above a group it is in (being in a sub-group needs no membership in the parent). The choice lives in `localStorage` `potok:root-public-groups` and reaches the server as the connect param `show_public_groups` (app.js). The threads toggle and the root calendar's filters work the same way.

## Tags

[tags.ex](/lib/potok_ide/tags.ex): tags on groups, profiles, events, values and files. A private tag belongs to one profile and only it sees it. Public tags are one vocabulary for the whole app.

- Putting a public tag on an item takes `manage_tags` in the item's group (for a group, in itself or its parent): a per-group permission, admins implicit, not a global role.
- A profile's public tags are set only by the profile itself.
- Filtering by tags lives only on `/tags` (`TagLive.Index`), not on each tab.

## Reactions on groups

Table `group_reactions`. A Feed story is a group, so reactions are a feature of any plain group, and Feed's card footer shows date, reactions, share and "Komentari N".

- **Who:** `Access.can_react_to_group?/3`. A member by `react`; a signed-in non-member of a public group while "everyone" holds `react` and they are not blocked. An admin cannot remove one person's reaction, only turn reactions off for everyone through that role. The function takes the profile as well as the access, because the access of a nil profile is the same as a non-member's and a guest would pass in a public group.
- Not on the root, direct conversations or threads. No push on a group reaction. A group that is an app shows no reaction row on its own page.
- `comment_count` is the group's chat values (`Social.group_comment_counts/1`); a thread is a group of its own and does not count.
- **The one app write without `edit_group`:** `toggleGroupReaction` (`toggle_group_reaction` in [app_api.ex](/lib/potok_ide_web/live/group_live/show/app_api.ex)) asks only what the same reaction asks on the page. The price: app code can add a reaction in its viewer's name unasked, on a group below it, where the viewer sees it and can take it back.
- **Share and the emoji picker run on the page**, because the sandboxed frame has no Web Share, clipboard or Capacitor. The web gets the `lp-action-sheet`, so copying starts from a click on the page itself (iOS Safari does not count a click in the frame after a server round trip); native goes straight to the share sheet.
- `pickEmoji` waits without a timeout (`pick_emoji` is in `WAITING_METHODS` of potok_app_sdk.js), and the frame gets `pointer-events: none` while the picker is open, or a tap on the frame never reaches the page and the picker never closes (`pickEmoji()` in app.js).
- `#reaction-picker` is one id rendered by the chat and by the description, which never show together; a sheet host uses `sheet-reaction-picker` (`AppHost.picker_id/1`).
- `subgroup_payload` needs batch stats, so every path goes through `subgroup_payloads/2`.

## Deleting a group

[group_deletion.ex](/lib/potok_ide/social/group_deletion.ex) with the dialog [group_deletion_dialog.ex](/lib/potok_ide_web/live/group_live/show/group_deletion_dialog.ex).

- **Parts go with the group**: threads (`parent_value_id`), an app's records (`external_key`) and its file groups (`Social.app_file_group_ids_by_group/1`) need no option and no rights check, as messages don't.
- **Sub-groups go only with `with_subgroups: true`**, and only when the actor is a member and admin of every one (inherited admin counts). Otherwise the dialog names the blockers the actor sees and only counts the others. Nobody gains a right.
- **One group at a time, deepest first**, each in its own `Social.remove_group/3` transaction, because the database never deletes a group that still has children. A run that stops leaves a smaller tree that is still whole. Rights are asked again before each group; new sub-groups found on the way trigger up to three passes.
- `remove_group/3` locks the row, refuses a group that still has children (`:group_has_children`) and gives `:not_found` for one already gone, which the walk skips. `redirect_id:` sends every open page in the tree to the parent of the top.
- The dialog runs the work in a `Task.Supervisor` task with progress messages, so closing the page does not stop it halfway; tests run it inline (`config :potok_ide, async_group_deletion: false`).
- After a run that touched groups with processes, `Engine.fail_orphaned_calls/1` fails callers at once instead of waiting for the hourly sweep.
- An operator's measure deletes a whole tree without asking admins (`delete_by_operator/2`, signed `via: :operator`), see [operators-security](operators-security.md). `Accounts.Deletion` uses `GroupDeletion.tree/1` too, so parts never count as sub-groups there.
- **What stays outside:** link cards to a deleted group are hidden when read (`LinkPreviews.forget_gone_groups/1`, one query); nothing in the database changes. Ids in `description_group_ids` or a process's `callActivity` stay: bigserial ids are never reused, so a dead id never matches, and the process editor refuses a graph whose callee is gone. Potok never rewrites an app's config: its format is the app's.
- **Not cleaned up:** files an app (Sajt, FeedCreator) stored for the group in an ancestor's file group. Nothing links a file to the group that uses it except the `/pictures/<token>` in its HTML, so a cleanup could only guess, and outside uses of the URL would break. They count against the app's storage.
