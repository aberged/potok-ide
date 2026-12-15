# Chat

The chat of a group: the feed and its scrolling, unread counts and the divider, search, the composer (drafts, the "+" menu, emoji, scheduled sending, GIFs from the keyboard), files, open chats for non-members and mute. Most of it lives in [show.ex](/lib/potok_ide_web/live/group_live/show.ex), [values_tab.ex](/lib/potok_ide_web/live/group_live/show/values_tab.ex), [components.ex](/lib/potok_ide_web/live/group_live/show/components.ex) and [social.ex](/lib/potok_ide/social.ex).

## The feed and its scrolling

The colocated `.ValuesFeed` hook in [values_tab.ex](/lib/potok_ide_web/live/group_live/show/values_tab.ex) owns the scroll of `#group-values-feed`.

- A feed resting on the newest value leaves it only by going up (`notePosition()` compares with `lastScrollTop`). Content grows between a scroll and its scroll event (a picture, a font, layout after connecting); judged by distance alone, the feed lost `atBottom` for good and stopped following. The resize observer takes a resting feed back down.
- The feed sets `overflow-anchor: none`; the hook keeps the top visible value in place itself (`findAnchor()`).
- A value jumped to (a quote, `?value=`, a search result, the divider) is held in view (`heldValue`) until the reader moves, as pictures above it get their height later.
- Others' values do not pull a feed scrolled up; the dot on `#group-values-jump-latest` tells of them.
- Runs of one author and day labels are worked out in the hook (`markRuns()`): streamed items do not know their neighbours.

Traps:
- No automated test sees scrolling. Check in a browser with the newest values loaded and pictures still arriving, and run an opening check several times: timing varies, and one good run proves nothing.
- Playwright's `page.goto` waits for `load`, which waits for the first pictures: use `waitUntil: "domcontentloaded"` and delay the pictures. `window.liveSocket.main.viewHooks` shows a hook's live state.

## Unread counts

The home badge is the sum of unread chat values over all memberships, the root left out (`Social.root_group_unread_snapshot/1`). Only members have counts and read markers; an open chat's outsider has none (`maybe_mark_group_values_read` in show.ex).

- **Every number on the badge must be findable in the lists**, or it strands a number nobody can clear. Threads stay hidden in lists but count everywhere: group rows, the threads switch and its folded filter button, the chat's thread pill. A group the profile sees whose parent it cannot ("detached") hangs from the root, threads included, in the list, the folders and the search; `hang_from_root/1` is the one definition, used by the overview and `detached_group_ids/1`. A new filter on sub-group lists must keep the count findable on the way to what it hides.
- **One broadcast per value** on `groups:<id>:unread` (`Social.subscribe_group_unread/1`), `{:group_value_unread, unread}` with the value's chain and preview. Pages subscribe to their profile's groups (`ProfileAuth.sync_profile_subscription/2`). A loop over members cost members × machines messages per value. A page adds the value without a query (`Social.add_unread_value/4`, with `ProfileAuth.unread_groups/1` and the muted groups).
- **`PotokIde.CountMark`** ([count_mark.ex](/lib/potok_ide/count_mark.ex)): ids are handed out before commit, so `MAX(id)` can pass a value still on its way, whose broadcast would then be dropped as counted. The count's statement also reads the ids among the newest 100 in the same snapshot and keeps the missing ones as new. Notices use it too. To test it, reserve an id with `nextval()`: the sandbox cannot hold another connection's uncommitted row.
- The thread pill's counts are CSS in `<style id="group-thread-unread-style">` (`Components.thread_unread_css/1`), like `presence_css/1`: one small frame per value, no stream item, no per-viewer query. It needs `Phoenix.HTML.raw`, as EEx escapes the quotes of `content:"3"`.
- The list statements pass detached ids as a parameter and use `= ANY(ARRAY(SELECT ...))`, which keeps the planner's estimate small (see [performance](performance.md) on JIT). [query_count_test.exs](/test/potok_ide_web/live/group_live/query_count_test.exs) holds the ceilings of a page's queries.

## The unread divider and the last message

- `Social.read_group_chat/2` reads the marker and the unread span in one query, moves the marker and returns where the unread began (`unread_start/2` only reads). A marker with nothing after it is left alone; no marker gets one and no divider.
- `#group-values-unread-divider` sits on the first unread value (`data-unread-start`), positioned absolutely, as daisyUI's `chat` grid has fixed rows. It is noted once per visit and stays while the chat is open. The chat opens at it when the unread do not fit below (`showDivider()`), else at the newest.
- Group rows show the newest message under the name: `Social.last_chat_previews/1` into the virtual `Group.last_value`, as a [ValuePreview](/lib/potok_ide/social/value_preview.ex) (`Value.excerpt/2`, so files read "📎 name +2"). Only for the viewer's memberships and direct conversations: an outsider's row would not follow the chat.
- A new value brings its preview in `{:group_value_unread, ...}`; an edit or delete of the newest sends `{:group_last_value_changed, group_id, preview, at}`, which only `GroupLive.Show` takes (`@last_value_views` in [profile_auth.ex](/lib/potok_ide_web/profile_auth.ex)). Rows are patched in memory, then `stream_child_previews/1` re-streams them.

## Search in a chat

The header's magnifier opens a top-layer dialog (`#value-search-dialog`, [value_search.ex](/lib/potok_ide_web/live/group_live/show/value_search.ex)). A result in the same chat opens in the feed through `potok:show-value`. A member's search also covers every thread right below the group.

- `Social.search_group_values/3` matches `values.content_folded`, a stored generated column (NULL for data values), against `potok_fold($term)` with `LIKE`, each chat read from its newest value down (`CROSS JOIN LATERAL`), under a 3 s timeout with JIT off. An outsider's search skips announcements of events that are not public. `RateLimit` `:value_search`: 60 a minute.
- Why stored: folding on the fly cost about 40 µs a row, seconds for 100,000 values; stored, a word found nowhere costs about 30 ms. No `pg_trgm` or GIN index.
- [TextFold](/lib/potok_ide/text_fold.ex) folds as `potok_fold()` does, to find where a match lies for `Components.highlighted_text/1`; [text_fold_test.exs](/test/potok_ide/text_fold_test.exs) holds the two to the same tables.

Traps:
- Whitespace between inline `<span>`s shows as gaps around a highlight: `highlighted_text/1` is a `phx-no-format` one-liner.
- In a `type=search` input the first Escape clears the text and only the second closes the dialog; Android's back sends `cancel` at once.
- A generated column rewrites the whole table under `ACCESS EXCLUSIVE` (72 s for 1.4M values in a load test).

## What a message may hold

A message stands on Potok's own page, not in a frame, so its HTML goes through `RichContentScrubber` in every group, one with an app too (`render_formatted_content/1` in [components.ex](/lib/potok_ide_web/live/group_live/show/components.ex)). `uses_api` says only that the description is an app; nothing in the chat reads it.

- The format is the server's to choose: `create_value` and `save_edit_value` in show.ex drop what the page sends, along with the other keys a person does not write. The composer writes markdown. HTML messages come from processes, which keep writing them.
- The text holds at most 64 KB (`Value.max_content_bytes/0`), an outsider's 4,000 characters. The changeset checks only a text that changes.

## Edited mark, drafts, mute

- **Edited:** a message shows "edited" when `updated_at` is later than `inserted_at` (`value_time` in components.ex). So only an edit may move `updated_at`; code that writes a link preview, a poll or a reaction onto a value must leave it alone.
- **Drafts** stay in this browser only ([drafts.js](/assets/js/drafts.js), `potok:draft:<profile>:<group>`). `ComposerDraft` on the composer (`data-draft-key` from `Components.draft_key/2`) restores and writes; `DraftMark` on a group's row shows "Draft: …" in place of the last message. At most 50; log-out clears them (`data-clear-drafts`). Storage may refuse (a private window), so every access is guarded.
- **Mute** ([group_mutes.ex](/lib/potok_ide/social/group_mutes.ex), `group_memberships.muted_until`): an hour, eight hours, a week or until turned off (a far date). It silences pushes of what goes to everyone (messages, polls, events, app notices, a process's push to everyone); a mention, a reply, a reaction or a process asking the member still arrive. Muted unread leaves the home badge and the sums above, and shows grey on its own row. A thread follows its conversation's mute.

Trap: `gm.muted_until > now()` is NULL for no mute, and `NOT (NULL OR false)` drops the row. `GroupMutes.muted_sql/1` tests `IS NOT NULL AND ...` and is never NULL.

The column of groups beside the chat is in [groups](groups.md). Two of its traps hold for any list: LiveViewTest crashes on a keyed `:for` that moves an item and changes its structure in one patch (so its badges always render, with `hidden`), and the header's row break is a container query on `#group-header` (`@max-[70rem]`), not the viewport, as the column takes width.

## The composer's "+" menu

One "+" before the text (`add_menu/1`, colocated `.ComposerAddMenu`) holds "Add files" (`#group-value-attach`), "New poll" (`#group-value-poll`) and "Schedule message" (`#group-value-schedule`), and shows when at least one is allowed.

- An absolute popup above the button, not a top-layer dialog; `hidden` and `aria-expanded` survive patches through `JS.ignore_attributes`.
- The `live_file_input` sits outside the menu (sr-only, `tabindex="-1"`) and the files item calls `input.click()` in the same click, or the browser keeps the picker shut.
- A new kind of attachment is another `role="menuitem"` here, not a button beside the text.

## Emoji in the composer

With a mouse, a smiley before send (`composer_row/1`, also when editing) carries `data-emoji-insert=<textarea id>` and opens the page's one `ReactionPicker` ([reaction_picker.js](/assets/js/reaction_picker.js)), which also serves reactions and apps (`potok:pick-emoji`).

- Mouse only: the `mouse:` variant in [app.css](/assets/css/app.css) is `@media (hover: hover)`, the same test as Enter sending. Phones have their keyboard's emoji.
- The picker stays open after a pick, and closes on Escape, a click outside, the button or sending; as a bottom sheet (under 640 px) after one pick.
- Insertion is `setRangeText` + focus + one bubbling `input` event, which LiveView, `.SubmitOnEnter`, `ComposerDraft` and the mention menu follow.
- Mousedown is prevented on the button and in the picker (but its search), so the text never blurs: a blur sends the `phx-debounce` change at once.
- Escape is caught on `document` in the capture phase and stopped, or the text's own Escape also cancels a reply or edit.
- `Components.reaction_picker` renders when `@can_react or @can_post or @editing_value`.

Traps: `emoji-click` is async (an IndexedDB lookup), so a browser check must wait for the text to change. The help pictures emulate a phone (`hover: none`), so the button never shows there.

## Scheduled messages

A member who may post picks a time for a message, text or files ([ScheduledValues](/lib/potok_ide/social/scheduled_values.ex), [Scheduler](/lib/potok_ide/social/scheduled_values/scheduler.ex), on the page [scheduling.ex](/lib/potok_ide_web/live/group_live/show/scheduling.ex)). Two ways in: the "+" menu, and holding or right-clicking send (`.ComposerSubmit`, `data-can-schedule`).

- One-off, members only, at most 100 waiting per profile, up to 366 days ahead, no mark on the sent message. Up to an hour late it still goes; later it waits with its reason and the author gets a push, as what it says may no longer hold.
- It belongs to the profile: every account sharing it sees, changes and cancels it.
- Everything is decided at send time by `Social.insert_scheduled_value/5` (permission, mentions, processes, link cards), and the row goes in the same transaction, so it is sent once across nodes. The scheduler runs on every node, also at start, and traps exits so a deploy does not cut a send between commit and announce.
- The composer holds the time: LiveView uploads start only when the form with the file input is sent, so the dialog sets `@schedule_at` on the server and pushes `value_composer_submit`, which has the composer's form send itself.

Traps:
- The click that ends a hold lands on whatever opened under the finger (the dialog's button scheduled by itself). Any new hold needs a capture-phase click swallower on `document`, as [longpress.js](/assets/js/longpress.js) has.
- `unattended: true` moves an absent author's read marker only when nothing by others is unread.
- `{:scheduled_values_changed, ..., value_id}` goes before `:value_created` from the same process, so the author's page does not force-scroll on the echo.
- A profile row is never deleted (it becomes `kind: :deleted`): a new table with `profile_id` goes into [Accounts.Deletion](/lib/potok_ide/accounts/deletion.ex) by hand. Files waiting outside `value_attachments` need their keys removed in `remove_group`, `drop_membership` and deletion (`ScheduledValue.storage_keys/1`, `ScheduledValues.forget_profiles/1`).
- The content field has `redact: true`; never log its changeset or an exception holding it.

## GIFs from the Android keyboard (web side)

A GIF or sticker tapped in the Android app's keyboard goes out at once as its own message; the typed text stays. [keyboard_media.js](/assets/js/keyboard_media.js) (`KeyboardMedia`) takes it from the native plugin ([native-push](native-push.md)) into a separate auto-upload, `:keyboard_media`.

- It sends only while `document.activeElement` is `#group-value-content`: the WebView offers images for every field while the hook is mounted, so a GIF picked in a search box would otherwise post.
- A GIF is a file: `PageRules.can_send_keyboard_media?/3` asks for the attach permission and `Access.can_post_in_chat?/3`; others get a flash.
- Browsers have no such path: a page cannot tell a keyboard it takes images.

## Files on messages and the Files tab

Up to `ATTACHMENT_MAX_FILES` (10) files of up to `ATTACHMENT_MAX_FILE_SIZE_MB` (100) per message, for roles with `attach_files`. [Storage](/lib/potok_ide/storage.ex) keeps them on disk or, once `BUCKET_NAME` is set, in an S3-compatible bucket ([runtime.exs](/config/runtime.exs)).

- The browser PUTs straight into the bucket with a presigned URL. The signed `content-type` and `content-length` must match, and the bucket needs CORS for `PUT` with `content-type` from the app's origin.
- `/files/:id` ([attachment_controller.ex](/lib/potok_ide_web/controllers/attachment_controller.ex)) opens a file for whoever reads its chat (`Social.get_attachment_for_download/2`), redirecting to a signed bucket URL or serving from disk with Range support (Safari plays no video without it). Pictures, video and audio open in place; anything else downloads, so a file never runs as a page of Potok's origin. `?download=1` downloads anything, as the `download` attribute does not survive the redirect.
- `MediaViewer` previews them in a top-layer dialog.
- A browser gives no type (`""`) to a file it does not know, such as a `.dwg`, and some types with parameters or capitals. Compare and keep only `ValueAttachment.clean_content_type/1` of it.
- `consume_uploaded_entries` returns entries reversed; `consume_attachments` sorts them back into the picked order ([direct_upload_test.exs](/test/potok_ide_web/live/group_live/direct_upload_test.exs)).
- The Files tab ([files_tab.ex](/lib/potok_ide_web/live/group_live/show/files_tab.ex)): list or folders, kept per browser (`potok:files-view`, connect param `files_view`); search and kind hold only while on the group. Kinds come from `ValueAttachment.kind/1`, which the file icon uses too. A filtered tree uses `files-match-folder-<id>` ids, so folders mount open. The search compares the stored `value_attachments.filename_folded` with `TextFold.fold/1` of the term by `strpos`, so `_` and `%` are literal.

Trap: mounting the tab on the folder view crashed until `stream(:files, [])` in mount. Set up every stream in mount, even one the first view does not use.

## Open chat

A public group's switch (`groups.has_public_chat`) lets signed-in non-members read and write its chat. `Group.open_chat?/1` needs the switch and a public group that is not the root, a direct conversation or a thread. Tests hold each rule: [social/open_chat_test.exs](/test/potok_ide/social/open_chat_test.exs), [group_live/open_chat_test.exs](/test/potok_ide_web/live/group_live/open_chat_test.exs).

- A non-member writes, replies, reacts, edits and deletes their own messages; no files, no threads. Their message pushes only those it mentions (at most 5) and the author it answers; everyone's unread still grows.
- Outsider limits: 10 messages a minute per group, 4,000 characters, one edit per 10 s on a value (`@outsider_*` in social.ex, `Value.outsider_changeset/1`), checked in `update_value` too.
- Blocking (`Social.block_from_group/3`) takes `remove_members`. Membership comes first: blocking a member removes them under `remove_group_member/3` rules (an inherited member is refused).
- To add a chat action for non-members, use `Access.can_post_in_chat?/3` or `can_react_in_chat?/3` ([access.ex](/lib/potok_ide/social/access.ex)), never `Access.can?`, which is false for every non-member.

Why it is shaped so:
- `everyone` holds `post_values` by default, so following the group reactions' rule would have opened every public group at once; hence an explicit switch. Direct conversations hold it true and are never public.
- Turning a group private closes the chat but keeps the switch, so withdrawing and publishing a story again keeps its comments.
- A group an app creates takes the switch from the app's group (see [apps](apps.md)), as apps are frozen copies.
- An outsider's value is forced to markdown, though the sanitizer would also clean its HTML (see "What a message may hold").
- Announcements of events that are not public are hidden from outsiders at render time (`Components.event_hidden?/2`), reply quotes and `start_reply_value` included, as the text holds title, time and place.
- Files of an open chat open for outsiders, or its pictures would 404; thread files and the Files tab stay members-only.
- The read check is called in templates, not stored by `assign_access`, which runs with the old group.

Known limits: the rate limit is per profile, and one account can hold several. A thread opened on an outsider's message is not visible to them.
