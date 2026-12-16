# Apps

A group description with `uses_api` is an app: HTML in a sandboxed frame that talks to Potok through the App API. The reference is the "App API" section of [README.md](/README.md); the guides are [feed-i-feedcreator.md](/docs/feed-i-feedcreator.md), [forma.md](/docs/forma.md), [mapa.md](/docs/mapa.md), [sajt-u-potoku.md](/docs/sajt-u-potoku.md) and [feed-sabloni-po-meri.md](/docs/feed-sabloni-po-meri.md). This note keeps the rules behind them, the reasons and the traps. Taking a new build of a preset's app is the `app-build` skill.

## The frame, the hook and the server

The frame is `Components.app_frame/1` in [components.ex](/lib/potok_ide_web/live/group_live/show/components.ex), the SDK is [potok_app_sdk.js](/assets/js/potok_app_sdk.js), the `GroupAppFrame` hook is in [app.js](/assets/js/app.js), and [app_api.ex](/lib/potok_ide_web/live/group_live/show/app_api.ex) answers every call.

- The hook forwards only the methods in `APP_FRAME_METHODS`, and `AppApi` checks every call again: the frame's code is written by the group's editors and runs for every viewer. A guest gets the reads in `@guest_methods`, and the collection calls that a public rule opens.
- **Whose rights a call has.** An app acts as whoever looks at it, and its editors, who wrote it, may have fewer rights than that person. So a new method may do only what fits that: read what the app itself keeps or what its group shows, and write what the viewer would expect from the app. What speaks in the person's name (a vote, a decision, a form) opens a dialog of Potok's and the person presses the button. What the viewer may see elsewhere stays out of reach: `file_url` goes through `AppFiles.get_file/4`, which takes only a file tagged with this app, not everything `Social.get_attachment_for_download/2` would open for the person.
- Parameters that are no map are refused in `AppApi.call/4` (`invalid_params`), before any clause reads them: the frame may post anything.
- A new method touches: the `AppApi` clause and its method lists (`@signed_in_methods`, `@guest_methods`), the SDK function, `APP_FRAME_METHODS`, the README, and the pages (`DomainCopy.apps/0`, `HelpGuides.api/0`; see the `strane` skill). [app_frame_methods_test.exs](/test/potok_ide_web/app_frame_methods_test.exs) holds the SDK against `APP_FRAME_METHODS`, and [help_guides_test.exs](/test/potok_ide_web/help_guides_test.exs) holds it against the help page. A new card in `DomainCopy.apps/0` also needs the counts in [page_controller_test.exs](/test/potok_ide_web/controllers/page_controller_test.exs) raised. The template `potok-vite` keeps the types (`potok.ts`) and the dev mock (`potok-dev.ts`); the apps copy both byte for byte.
- The hook answers with `{...(reply ?? {ok: true}), potok: 1, id}`, for two reasons:
  - A call that `push_navigate`s (`openGroup`, `openMap`) gets no hook reply from LiveView. Without the `{ok: true}` the app reads success as failure.
  - The call's `id` goes last. A reply may carry an `id` of its own (`delete_value` answers `{ok, id}`), and coming last it would overwrite the call's id: the SDK would wait 10 s and report a timeout. `save_event` answers `event_id` for the same reason.
- Calls that take the page away (`openGroup`, `openMap`, `openLogin`) first flush the SDK's 200 ms `localStorage` debounce, because the frame dies with the page.
- The frame's head carries `<meta name="potok-app" content="<app id>">` ("" for the default description), and the SDK reads the first such tag. A preset build names itself with the same meta name in its body (`AppBuilds`, below). Keep the build's tag in the body, after the frame's.
- **The page answers only the document it put in the frame** ([app_bridge.js](/assets/js/app_bridge.js)). A frame's window stays the same whatever document stands in it, and the sandbox lets a frame go to another address, so `event.source` alone says nothing about who speaks.
  - The document carries a key in `<meta name="potok-frame">` ([app_frame_key.ex](/lib/potok_ide_web/app_frame_key.ex)): an HMAC over the viewer, the group and the app. The SDK removes the tag before the app's code runs and sends the key with every message. The key has to stay the same when the page connects again, as a new one changes the `srcdoc` and loads the app anew.
  - What the page says (answers, the saved `localStorage`, pushes) goes over a `MessagePort` that comes with the SDK's `hello`, never to the window. The port goes away with its document. A hook that mounts after the SDK posts an empty `knock`, and the SDK says `hello` again.
  - The frame's own messages stay on the window, not on the port: an app often saves right before `location.reload()`, and WebKit delivers what went into a port at `pagehide` only after the next document's `hello`, so the older copy would win. Chrome and Firefox deliver that last save in time but with `event.source` null, so a `storage` message counts by its key alone.
  - The SDK also listens to the window, for a page that was open since before a deploy.
- **A window an app opens has no tie to Potok's page.** The `:browser` pipeline sends `Cross-Origin-Opener-Policy: same-origin`. The milder `same-origin-allow-popups` is not enough: in Firefox the opened window still reaches the page around the app. With the full value the browser gives the app null for `window.open`, so the SDK gives it a stand-in ([app_window.js](/assets/js/app_window.js)), which opens a tab once its address is known. A click still counts a few seconds later, so the shape every app uses for a file (an empty tab at once, its address after `fileUrl`) works as written. Under that header Firefox and WebKit also open a tab for `window.open(url, "<name of the app's own frame>")` and for `_self`, so the stand-in leads those frames itself. Playwright's WebKit blocks no popups: what Safari lets through, only a real one shows.
- The frame has `<base target="_blank">`, so every link of an app wants a new window. Capacitor's WebView opens no windows, and the sandbox refuses to navigate the top page, so the links would do nothing. So the page's `ready` says `native`. In the phone app the SDK hands `_blank` links and what the stand-in for `window.open` would open to the page (`open_link`), and the page follows them only right after a tap (`openAppLink` in [longpress.js](/assets/js/longpress.js), `navigator.userActivation`). A site framed inside the app gets the same through the SDK.
- Two token buckets per page. Writes use `app_api_bucket` in the socket's assigns (30, refilled over 10 s). Live-room messages use `app_live_bucket` in `socket.private` (60, refilled over 1 s), because an assign changed on every message drew the whole group page again. On top of them `RateLimit` counts a profile's calls on all its pages together: `app_call` (1,200 a minute, everything but `broadcast`), `app_write` (600), `app_heavy_read` (120) and `app_file_url` (120). A guest's calls are counted by address instead. In tests both windows are an hour ([config/test.exs](/config/test.exs)), so a test can count up to the limit. When you move a bucket, move its read and its write together: a half move makes the limit silently never hold.
- **`localStorage` is kept per viewer** ([app_storage.js](/assets/js/app_storage.js)): `potok-app:<group>[:alt-<id>]:p<profile>`, or `:guest`. `storage_key/3` in group_description_tab.ex writes the key into the frame, and the hook keeps the copy. Browsers are shared, and a person may have several profiles. Logging out deletes every copy (`[data-clear-drafts]`, with the message drafts), and from that click on the frames save nothing, or the last debounced save would bring a copy back. A guest's copy moves to a profile only after `openLogin` left its marker (`potok:app-handover`, valid for an hour), so a half-filled form survives the log-in and a stranger's does not reach the next person. A key without a viewer, from before, goes once to the first profile that opens the app.
- **Sizes.** A plain value takes as much as one of a collection (`AppData.max_value_bytes/0`, 64 KB), as an app reads them by the hundred. A description takes 512 KB and an app's code 4 MB (`Group.validate_description_size/1`). The changesets check only a field that changes, so a bigger row of before still takes other edits.
- A page of values that may read the whole table (`match`, a search, a key's order, a far offset) runs under a 5 s timeout (`Social.page_group_data_value_rows/2`) and answers `timeout`.
- Apps that use Potok's CSS get its themes: the light theme's `--color-success` is magenta, so a neutral notice uses `info`.

Traps:
- **Uploads from the frame.** `GroupAppFrame.sendFile` copies the file (`new File([file], ...)`, a blob reference, nothing read into memory) before it uploads. Chrome runs the sandboxed `srcdoc` frame in a process of its own. A file picked there keeps a disk path that only that process may read, and the S3 uploader's `xhr.send(file)` sends that path. With [sw.js](/priv/static/sw.js)'s `fetch` handler Chrome kills the tab (`RESULT_CODE_KILLED_BAD_MESSAGE`); without it the upload just fails. Dev and test use `Storage.Local`, where LiveView's channel uploader reads the file in slices, so only S3 shows it. Rule: when the page uploads a file it did not pick itself, copy it first. Playwright's `setInputFiles` inside the frame reproduces it as a real file chooser does.
- **The dev mock is not the server.** `potok-dev.ts` calls its server directly and returns whole rows. It shows neither hook bugs (the call id above) nor the narrower payloads the server sends. Check every new call on a real page.

## Sub-groups an app reads and keeps

Feed reads stories under `.feed`, FeedCreator and Sajt write them. The calls are in `AppApi`; the queries are in [social.ex](/lib/potok_ide/social.ex).

- **The name is only a name.** `listSubgroups(name)` reads under any direct sub-group of that name (the oldest one the viewer sees). The dot in `.feed` or `.site` carries no meaning, and reach is exactly what the viewer sees. Do not add a rule for dot names: an app's reach is its viewer's, whatever the name.
- **Depth.** Reading and opening reach three levels below the app's group (`Social.get_visible_descendant_group/3`: `getSubgroup`, `openGroup`, `toggleGroupReaction`). The keeping calls act on the groups under the app's group, or with `under` under a group one or two levels down (`Social.get_visible_section_group/3`). `under` as a string is a name; a number is an id, so a numeric string is still a name. Never under an app or one of the app's file groups, nor below one of those.
- **Order.** `list_visible_child_groups_newest_first/3` sorts by `COALESCE(published_at, inserted_at)`, then `id`, and pages with `before_id`. `list_child_groups_for_profile/3` sorts by unread and activity and would move while someone reads. `Social.update_group/3` sets `published_at` when a group stops being a draft and clears it when it becomes one again. `Group.draft?/1` means closed, or private and inheriting only some roles. `from` and `to` are moments, not days, because only the app knows its viewer's zone.
- **What a sub-group carries.** `description_html` is sanitized on the server, and it is nil for a group that is an app (`Components.description_html/1`): raw HTML would run inside the reading app with the viewer's rights. An app sub-group shows `app_description` instead (`PublicPreview.own_description/1`, from its `<meta name="description">`). `brief: true` gives the card text (`summary`) in place of the HTML.
- **An app never runs inside another app.** `AppApi` binds every call to the group on screen, and a nested frame would talk to the outer app, not to the page. A story that is an app opens with `openGroup(id, {tab: "description"})` or over the app with `showGroup`, in a LiveView of its own.
- **Keeping needs `edit_group` in the app's group** (`require_child_manager`). Members may create sub-groups by default, so without this rule any app could quietly make groups in an ordinary viewer's name. Whoever passes the rule could rewrite the app anyway, which is why there is no consent dialog. The cost: a role that publishes also edits the app.
- An app never sets `uses_api` (it would run its own code for every viewer of the new group), never reads or changes a group that is an app, and has no call that deletes a group.
- `withdrawChild` is a call of its own. Turning inheritance off keeps every inherited member as a direct one (`MemberInheritance.release/2`). Withdrawing drops them (`drop_inherited/3`) and keeps the one withdrawing as a direct member, so the group never empties.
- A new child takes `has_public_chat` and `description_for_guests` from the app's group (`access_flags/1`), so apps need not know about open chats or guests. `applyAccessToChildren` aligns the existing ones after the app's group changed (`Social.align_children_access/4`).
- `createChild` with `editorsOnly` gives the new group a copy of the manifest (`Social.create_editors_only_group/3`): `everyone` loses `create_subgroups` and every role with `edit_group` gains it. Because it is a copy, a role added above later reaches the group only when an admin adds it there too.
- `updateChild` with `updatedAt` refuses a save made from an older read (`conflict`).
- `publishAt` schedules a draft ([scheduled_publications.ex](/lib/potok_ide/social/scheduled_publications.ex), with its `Scheduler`). At the time it goes through `update_group/3` in the scheduling editor's name. An editor who lost the right publishes nothing, and the row keeps the reason. A late publication still goes out.
- `moveChild` moves a group under a sibling of its parent (`Social.move_to_sibling/3`). The trigger `history_sub_group_moved` writes the move into both parents' history with the other parent's id only, and the history feed names that group only for a reader who sees it.
- `searchSubgroups` reads `groups.text_folded`, a STORED generated column (the folded text without comments and tags; NULL for apps). Folding during the search took about 10 s for 2,000 articles of 10 KB; reading the column takes milliseconds. A guest searches the text of groups open to guests only.
- `listSubgroups` and `listChildren` leave out the app's file groups (`Social.app_file_group_ids/1` reads the configs of the group and of its parent), or "Fajlovi" would show as a story.
- A child's `picture` becomes the group's picture. `/avatar/group/:id` needs no session, but a group that guests cannot see is served only by an address Potok signed (`s=`, [avatar_controller.ex](/lib/potok_ide_web/controllers/avatar_controller.ex)); the `picture_url` in replies carries the signature. FeedCreator sends a device picture first and sets the audience last, so nobody sees a post without its picture.

Traps:
- Changing the expression of `text_folded` rewrites the whole `groups` table under an exclusive lock. On a big table that takes a while, so plan the migration for it.

## Sajt: a site in groups

The preset `site`: the site's group holds the Sajt app, its `.site` holds the sections, and the sections hold articles and pages. See [site_content.ex](/lib/potok_ide/social/site_content.ex), `GroupPresets.site_attrs/1` in [group_presets.ex](/lib/potok_ide/social/group_presets.ex) and [site_builder.ex](/lib/potok_ide/social/site_builder.ex). Articles are groups, so comments, reactions, link cards and drafts come with them.

- `.site` is a plain group that opens on its sub-groups and inherits the site's members. It has no manifest of its own, so a role made in the site later reaches it too. (A feed's `.feed` has a copy of the manifest instead.) Sections are `editorsOnly` groups inside it. The app's two file groups stand in `.site` as well (`AppFiles.ensure_groups/3`, `AppFiles.file_group/3`).
- The app names `.site` in its calls (`under: ".site"`, `root: ".site"`) and never keeps its id. Its config names the sections by id, which survives a move. `SiteContent.nest/1` brings a site made before `.site` to it: it moves the sections and file groups and refreshes the app.
- The config is public: with `"public": true` a non-member of a public group reads it (`AppData.readable_config?/2`), because menus and theme are for whoever opens the site. `secret` still goes to editors only.
- Blocks are `data-potok-block` with the values per tag in `RichContentScrubber.blocks/0` ([rich_content_scrubber.ex](/lib/potok_ide_web/rich_content_scrubber.ex)). Fonts are served by Potok at `/fonts/site/`, never by a font service. The endpoint lets every origin load them, because the sandboxed frame has an opaque origin. Only families whose licence reserves no font name are there, so serving subsets is allowed ([README](/priv/static/fonts/site/README.md)).
- Pages in the browser history: `linkGroup(id, {push: true})` pushes an entry, and `onLinkedGroupChange` hears Back and Forward. `linkPage(page, {push: true})` does the same for an app's own screens, in `?page=`, with `onLinkedPageChange`; a site's reader moves that parameter in place instead. `registerAppHistory` in `app.js` listens for `popstate` in the capture phase, before `liveSocket.connect()` adds LiveView's listener, and stops entries that differ only in `?at=` or, on an entry the app pushed itself (`potokEntry`), in `?page=`. Otherwise LiveView would patch or reload the page, and the app with it. Guest pages need this too: they have no LiveView around the app.
- A draft shared by the editors is private and inherits by editor roles (`inherit_role_keys`). `Group.draft?/1` counts that as a draft, so `published_at` stays unset until it opens to all. `listChildren` carries `inherit_role_keys`, so a dashboard can tell such a draft from "for members".
- Uredi grupu shows a note in place of the templates for a description that starts with the site's marker `<!--potok-site `.

Traps:
- Inheriting by roles takes only the holders of the keys listed, and `admin` is a key like any other: a shared draft that should reach the site's admins lists `admin` too. An article's author is its admin, so taking their editor role away does not stop them from editing it.
- Code that builds a site outside a request (an `rpc`, a script) runs in Gettext's default language, English, and the names Potok gives on the way (the file groups) come out English. Wrap it in `SiteBuilder.in_site_language/1`.
- Ecto's `fragment` counts every `?` as a parameter, also inside a regex such as `.*?`: escape it as `\\?`. Raw SQL in a migration's `execute` is not affected.

## A site from another address in the app's frame

The messages and the adapter are in the README ("A site in the app's frame") and [sajt-u-potoku.md](/docs/sajt-u-potoku.md). The bridge lives in the SDK, so a description needs nothing beyond the `<iframe>`. Theme and language go to every site that says `hello`. Calls go on only for the methods listed in `data-potok-api`, because the SDK cannot tell which document stands in the frame.

Traps:
- Chrome sometimes leaves a frame of another site blank when its `src` changes mid-load. While it waits, the SDK holds a fresh copy of the frame without `src`, and it replaces the element rather than setting `src` again.
- A page report that arrives before `ready` must not be saved: it would overwrite the remembered page when LiveView connects late (the `pageReady` guard in the SDK).
- From `file://`, Chrome loads no CSS or JS of a site into a sandboxed frame. Test it sandboxed over http.
- A site in the frame has no `localStorage`. The adapter keeps its state across pages in `window.name`.

## Guests

A public group can open its description, and the alternative descriptions marked for it, to visitors without an account. The API is in the README ("Guests"). The page is `PublicPreview` ([public_preview.ex](/lib/potok_ide_web/public_preview.ex)), an app runs in `GroupLive.GuestApp` ([guest_app.ex](/lib/potok_ide_web/live/group_live/guest_app.ex)), and a sub-group opens over it as text (`GuestSheet`).

- The group's switch (`description_for_guests`) comes first: an alternative description counts only while it is on, and only with its own `for_guests`. A CHECK constraint keeps alternative descriptions limited to roles away from guests. Guest pages are `noindex`.
- `Social` takes `nil` as a guest (the `is_viewer` guard, `Visibility.plain_groups(nil)`). Guests see public plain groups only.
- `GuestApp` follows no topic of the group, because every message would wake every guest. It asks again whether guests may still read the description, at most once a minute, and shares one cached copy of the app's code among its guests. Calls from one address are limited to 600 a minute (`:app_guest_client`, a hashed IP in the LiveView session).
- The shell is `Layouts.guest` with the `bar` slot and `fill` ([layouts.ex](/lib/potok_ide_web/components/layouts.ex)): one bar on every width, and an app from the bar to the bottom. The ☰ menu is an HTML `popover` (`.lp-sheet`), because the page runs no LiveView of its own and no script.

Traps:
- `live_render` from the `PublicPreview` plug inherits the route's `live_session` `on_mount` (`Phoenix.LiveView.Static` reads `conn.private.phoenix_live_view`). The log-in check then runs inside the guest's app and fails with "cannot redirect from a child LiveView". `put_private(conn, :phoenix_live_view, nil)` comes first.
- A popover's `::backdrop` takes no clicks, and a tap inside an iframe never reaches the page, so the menu would stay open over an app. `.landing:has(.lp-sheet:popover-open) iframe { pointer-events: none }` lets the tap through while it is open.

## Preset apps, refresh and the ZIP

Groups keep the app copy they were made with. "Osveži na najnoviju" is `Social.refresh_app/3`, with [app_builds.ex](/lib/potok_ide/social/app_builds.ex) recognising the copy.

- A copy is recognised by `<meta name="potok-app" content="potok-feed">` in the build's body, else by its fingerprint in `priv/apps/builds.json`. The fingerprint (`AppBuilds.Fingerprint`) is a sha256 without the tag, with LF line endings and trimmed, so a copy that went through a form, or one that differs only by the tag, is the same build. It is a module of its own because `AppBuilds` reads the builds while it compiles.
- A refresh replaces only the description; the data stay where they are, because it is the same app. A Feed brings along the FeedCreator of its `.feed`. A copy Potok does not recognise is never touched, because it may be someone's own app. The button (`#<prefix>-app-refresh` in `Components.app_archive`) refuses while the form has unsaved changes.
- An app description goes in and out as a ZIP that exists only in the browser ([description_archive.js](/assets/js/description_archive.js), hook `DescriptionArchive`). The upload unpacks it, or takes a plain `.html`, into the form's hidden field. The download writes `index.html` and zips it. It uses the browser's own `DecompressionStream` and `CompressionStream("deflate-raw")`, with no dependency. The size guard is 3.5 MB URL-encoded, because the socket takes frames up to 4 MB. The phone app refuses the download, because its WebView saves no blob.

Traps:
- An HTML comment next to the tag in an app's `index.html` goes into the build and changes the fingerprint: keep only the tag.
- A new build that differs from the shipped copy by nothing real (one CSS colour rounded) would show every group a "newer version" that changes nothing. Do not take such a copy in.
- A preset key becomes DOM ids: `form` would collide with `group-create-preset-form`, which is why the form preset is `questionnaire`.
- A hidden input's `.value` is its attribute, so a `MutationObserver` on it also sees the hook's own write. The hook records what it wrote (`this.loaded`) and ignores that.

## Description templates and galleries

Uredi grupu writes descriptions through the same templates as FeedCreator (`PotokIdeWeb.PostTemplates`), and through a group's own templates (`PostTemplates.Custom`). The format, the two copies of the built-in templates, the sanitizer's rules and the gallery markup are in [feed-i-feedcreator.md](/docs/feed-i-feedcreator.md) and [feed-sabloni-po-meri.md](/docs/feed-sabloni-po-meri.md).

- A picture from the device on Uredi grupu becomes an ordinary chat message with the file, sent as soon as it is picked. So it lands among the group's files, makes unread and push, moves `last_value_at`, counts as a comment on a Feed post, and deleting the message takes it out of the description.
- Its address is `/pictures/:token` ([picture.ex](/lib/potok_ide_web/post_templates/picture.ex)): a `Phoenix.Token` over the attachment id, with no expiry, served through the `:files` pipeline. A logged-in viewer's current access is checked as for `/files`; a guest or the sandboxed frame sends no session and the signed address is its proof. `/files/:id` needs a session and membership, but non-members of a public group and the sandboxed frame read descriptions too. It is a full URL because FeedCreator's `safeImage` passes only web addresses, and so is what `uploadImage` returns. Changing `secret_key_base` breaks every stored address.
- The create-group tab is a plain editor (the `templates` attr is off). An app's description has no template button, and the page says so (`-template-app`): when something is hidden on purpose, say so on the page.
- A group's templates live on the server (`GroupTemplate`, `GroupTemplates`) and serve the group and every group below it. Only `PostTemplates.Custom` renders them; FeedCreator asks through `renderTemplate`. An app cannot own them, because they serve any group's description and an app cannot read another group's data. New template features go into `GroupTemplate`, `Custom` and `TemplatesState`, never into a second renderer in TypeScript.
- `Galleries.decorate/1` ([galleries.ex](/lib/potok_ide_web/galleries.ex)) runs after the formatted-content cache, because the button labels are translated and the cache key has no locale. It finds the strip structurally (`[data-potok-gallery] > div`), so undecorated thumbnails look right too. The buttons show only with `html[data-potok-galleries]` (set by [gallery.js](/assets/js/gallery.js)) and a fine pointer.

Traps:
- `phx-debounce` on an input that a hook writes to: a page update during the wait resets the value, and the event then sends "". The picture fields have none, and a test holds that. Only a real browser shows it; LiveViewTest passes.
- `phx-change` sends `_unused_<field>` for untouched inputs, and LiveViewTest never does: `PostTemplates.Form` takes only the keys it knows.
- The template list renders only while it is open (`template_list`, one event). A function component's assigns count as changed on every render, so a closed list would resend about 15 KB of thumbnails on every keystroke.
- A form compares itself with the saved description and returns that verbatim when they are equal, so opening a post in another language rewrites nothing.
- Ids: a template `list` would collide with a `-template-list` grid id, which is why the grid is `-templates`.
- A look's own `img` rule must say `> div img`, or the shared `> div img` rule wins on specificity.
- LiveViewTest's upload client stops at the first consumed entry, so a pick of several files can be tested only in a browser. Each picture is consumed as it arrives, and the message goes out once none is pending (`description_picture_batch`, in pick order). One pick takes at most `Storage.max_files()` (10).
- `attr` declarations attach to the next `def`: a private helper between the `attr`s and their component breaks the compile ("Components must be functions with arity 1").
- `<.input field=...>` hides errors until the input is "used". A field removed in the template editor passes `errors` explicitly, so the error shows at once.
- `mix potok.sr_cyrl` breaks an inflected kept word ("Markdownu"). Word the Serbian so the kept word stays whole.

## Collections with rules: Forma, Naručivanje and Budžet

Rules, calls and limits are in the README ("Collections and rules") and [forma.md](/docs/forma.md); the code is [app_data.ex](/lib/potok_ide/social/app_data.ex) and [app_files.ex](/lib/potok_ide/social/app_files.ex). The server knows nothing about questions or orders. It knows who writes which collection, who reads it, how often and until when.

- Editors (`edit_group`) always read everything, because they could change the rules. A collection without a rule is closed.
- What a rule cannot say, the app keeps itself. Naručivanje (`potok-mleko`, preset `orders`) has a deadline per round, one order per person and round (the earliest counts, editors delete extras), and cancelling as an empty order, because authors cannot delete their own values. Its driver's ticks live in the driver's own value (`edit_own`), so Potok lets only the driver tick.
- Budžet (`potok-budzet`, preset `budget`, [budzet.md](/docs/budzet.md)) keeps one value per transaction and writes `month` and `year` into it, because `match` compares whole values and cannot ask for a range of dates. Its sums come from `aggregateValues`, which answers only someone who reads the whole collection and returns at most 50 buckets, so it groups by one month, category or account at a time. A viewer who may only write sees their own values and gets no overview.
- `AppData.save_config/5` normalizes what it gets (adds `files`, `rules`): compare with the config read back, not with what was sent.

Traps:
- After an editor's own `saveConfig`, the `caps` in the reply are stale (only `config` updates): read `getConfig` again before using them.
- A browser check of `uploadImage` needs a config first (`saveConfig({}, {revision: 0})`) and then `ensureFileGroups()`, or the server answers `no_config`, then `files_missing`.
- Pushes on `groups:<id>:app_values` arrive late under a full test run: `render(lv)` before `assert_push_event`.

## Polls and apps

Polls live on the server with their rules ([polls.ex](/lib/potok_ide/polls.ex)). An app only reads them; voting and the form open as Potok's dialogs over the app (`openPoll`, `openPollForm`). A vote can be final, and an app runs for every viewer. Voting on data values could not work, because every member reads every value through the API.

- Votes travel on the group's own topic `group_polls:<id>` with the counts, so a vote costs an open page no query. The card draws only from `Polls.View` (`PollsState.with_views/2`). The voting form sits in a `phx-update="ignore"` keyed by `form_key`, because any morph of the stream item clears an unsent `checked`.
- A secret poll: `poll_options` has no timestamps (a change of that row is a vote), while it is open only the number of voters goes out, it cannot be reopened (the difference between two closings, next to the new voters, would give the votes away), its options cannot be deleted, a failed vote logs only the exception's kind, and `option_ids` is in `:filter_parameters`.
- **A new permission takes two deploys.** `group_roles.allowed` and `denied` are `{:array, Ecto.Enum}`, and the release migrates before the new machine starts. Old code that loads a row with a value it does not know raises `ArgumentError`. First ship code that accepts the new value in `values:` ([group_role.ex](/lib/potok_ide/social/group_role.ex)), then the code that writes it. The same goes for any new `Ecto.Enum` value in stored data.

Traps:
- English says "poll" for the whole and "vote" for one ballot; otherwise a sentence reads "delete this vote with all its votes". One msgid cannot serve two Serbian forms (the filter "Open" and the verb), hence "View" and "Ended".
- `validate_length` counts graphemes and `varchar` counts code points, so an emoji passes one and fails the other: use `count: :codepoints`.

## Calendar events from apps

`saveEvent`, `cancelEvent` and `setEventReminders` ([app_events.ex](/lib/potok_ide/events/app_events.ex); README; [calendar](calendar.md)). An app reaches only the events it keeps under its own `app_key`, unique in the group. The key is a handle, so history leaves it out. The app acts with the viewer's rights. Its edits and cancellations tell nobody. Its events are one-off and timed, in the zone the page sent. An app cannot set another person's reminder, so each person gets theirs when they act: Naručivanje sets one for whoever orders or offers to drive. Budžet keeps one event per recurring item that asks for a reminder, under `rec.<id>`, for its next due date. Saves count against `:app_events` (120 an hour per profile).

## The live room

`joinLive`, `broadcast`, `onBroadcast`, `onPresence` ([app_live.ex](/lib/potok_ide_web/live/group_live/show/app_live.ex)): PubSub and Presence on `groups:<id>:app_live:<app id>`, nothing stored, members only, on the group's page only.

- The limit is 60 messages in a row, refilled over 1 s (`AppLive.live_burst/0`, `live_window_ms/0`), so a game may send one per frame. Measured locally, each send or delivery costs about 170 µs of BEAM CPU, so a full room of six at 60 a second takes about half a CPU.
- A message goes to every page of the room, so the cost grows with the square of the room. Past 10 pages each sends fewer (`live_burst/1`: 600 divided by the pages, at least 3). The page counts the room from Presence at most once a second.
- When the viewer comes back to the description tab, the app starts again in a new `window`, and `AppLive.sync/1` puts the page back in the room before the new instance calls `joinLive`. An app that joins only on a button is in the room again without asking.
- Full screen and pointer lock work on the web only (`allowfullscreen`, not `allow="fullscreen"`, because `srcdoc` has no origin). The phone apps refuse full screen (README).

## App repositories

The apps are projects of their own next to this one, all public: the template `potok-vite`, and `potok-feed`, `potok-feed-creator`, `potok-glasanje`, `potok-forme`, `potok-mapa`, `potok-mleko`, `potok-sajt`, `potok-budzet` and others. Potok deploys only the copies committed in `priv/apps`. A change to the App API changes the template's `potok.ts` and `potok-dev.ts` first, then the apps that use the call. FeedCreator's tests build reply types by hand, so a new field in a reply breaks its `tsc`.
