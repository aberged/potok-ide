# Link cards

How links show as cards: links to Potok shared outside it (guest previews and drawn pictures), links inside chats and notices, a link to one chat message, and the signed addresses of group pictures that keep private groups unnamed. The main files are [public_preview.ex](/lib/potok_ide_web/public_preview.ex), [link_cards.ex](/lib/potok_ide/link_cards.ex), [link_previews.ex](/lib/potok_ide/link_previews.ex), [message_links.ex](/lib/potok_ide_web/message_links.ex) and [avatars.ex](/lib/potok_ide_web/avatars.ex).

## Guest previews

A guest at the link of a public group or a public event gets a small page instead of the log-in redirect (`PotokIdeWeb.PublicPreview`, a plug on `/groups/...`). Its meta tags (`Layouts.social_meta/1`) are what other sites and apps read for the card.

- It serves every guest, not a list of known crawlers, so there is no list to keep up and whoever opens a card sees what it promised. Every other link goes on to the log-in, so a guest cannot tell a private group from a missing one.
- Guests get a name, a picture and 200 characters of description; an event gets its title, time, place and description. Pages are `noindex`: cards yes, search engines no. Profiles get no card.
- "Public" therefore means visible outside Potok too: the notes under the two public switches and the privacy policy's section on what guests see say so. Group ids are sequential, so public groups can be walked through by number; that is what public means.
- A group's card text is a piece of its description; an app (or HTML whose first lines are no summary) says only what its own `<meta name="description">` says (`PublicPreview.own_description/1`), else "An app on Potok." / "A group on Potok.". An app or a FeedCreator template that writes that tag gives its card its own words.
- A group that opened its description to guests shows that instead (see [apps](apps.md)); the meta tags stay the card's. Group settings show the card as saved (`link_card/2` in [show.ex](/lib/potok_ide_web/live/group_live/show.ex)).
- `priv/static/images/og.png` (1200x630) is the card of every other page, with no slogan so it fits all three languages. It must be redrawn if the mark changes.

## Drawn card pictures

Every public group and event gets a 1200x630 JPEG drawn by `PotokIde.LinkCards` with ImageMagick, so it suits every site that shows cards (small or missing pictures, hotlinks that die) and does not depend on another server. A wide photo fills the card; any other picture sits in a tile above the name, and the mark stands in for none. An event shows its date and never its group, which may be private.

- Parts are in [priv/cards](/priv/cards), made by `build.sh`, with the upstream `Comfortaa-Bold.ttf` kept unmodified, as the font has a Reserved Font Name (the site's woff2 has no Cyrillic).
- Routes `/cards/group/:file`, `/cards/group/:app_id/:file` and `/cards/event/:file` in the `:avatars` pipeline, no session ([card_controller.ex](/lib/potok_ide_web/controllers/card_controller.ex)). Phoenix refuses `:id.jpg` as a segment, so the controller strips `.jpg`. Only what guests see has a card; anything else answers like an address that does not exist, even if its picture is in the cache.
- The address carries `?v=`, `LinkCards.version/1`: a hash of everything drawn (title, `Social.group_picture_hash/1`, an event's date) and `@design`. It comes from the data, never from the request, so nobody can ask for endless drawings. A whole card is `immutable` for a year; a card whose picture could not be read gets `max-age=300`. **Raise `@design` when the look changes** (`@pill_design` for the pill), or sites keep the old pictures forever.
- Drawing runs one at a time under `PotokIde.Renderers` (a task supervisor with one child), as ImageMagick's memory (up to ~150 MB for a big picture) is outside the VM's count. Finished cards are kept on disk by `PotokIde.RenderCache`; failures and partial cards only in memory, for a short time.

Traps:
- `caption:` with no `-pointsize` fits the text by trial and took over 15 s. The sizes are picked by length (`@plain_sizes` and the like).
- `-gravity center` on a caption cuts the marks off Č Š Ž in the first line. Draw it `north`, then `-trim`, then centre it by `-extent`; `-interline-spacing` keeps the marks off the line above.
- A card can pass every check and still be wrong: look at the pictures. A test must be seen failing first: one that measured the share of white pixels passed with the bug; text height (`magick ... -trim -format %h`) does not.
- The server's ImageMagick policy blocks `@file`. `LinkCards.escape/1` doubles `%` and `\` and guards a leading `@`.

## A story inside an app

A link into an app that names one of its groups (`?at=<item>`, such as a story of a feed) gets that group's card, with the app's name over its title ("Vesti · Potok") and the app's pill on its picture.

- `linkGroup` writes `?at=` onto whatever address is open, so the bare `/groups/<app>?at=<item>` counts as well as `/groups/<app>/group_home?at=<item>`; the bare address only where the app is the group's first page (`home_page == :description`).
- `PublicPreview.linked_groups/2` is the one check, also used by `CardController.linked/2` on every request: the app must be guest-visible and the item one of its sub-groups or a group up to two levels under one, every group on the way public (`Social.get_visible_descendant_group/3` with a nil viewer). Anything else gets the app's own card, so a link cannot put an app's mark on an unrelated group.
- The guest page is built only from the groups the preview found, so a link opens no other group's page.
- `page_site_name` becomes `og:site_name` and the in-app card's `site_name`.
- `LinkCards.linked_card/2` is the group's card plus the app's pill: its picture in a circle, or its initials on its colour from `PotokIde.Initials` (the palette the avatars use), and its name. The pill copies Potok's own; its label is drawn and measured first. It stands top right, or bottom left over a wide photo.

Traps:
- `Social.get_visible_group_below/3` exists and means something else (the sheet and the root map).
- The `group_with_members!` fixture defaults to `home_page: :chat`; a test app needs `:description`. `[id*='-link-']` also matches `notice-link-preview-<id>`.
- Old stories without `<meta name="description">` show an excerpt that includes the kicker and caption.

## Cards in chats and notices

`PotokIde.LinkPreviews` keeps the Open Graph card of the first link of a chat value (`Value.link_preview`) or a group notice (`GroupNotice.link_preview`), fetched after sending (`LinkPreviews.run/1`, at most three at a time; a link posted again comes from a 6-hour cache). Images load straight from the linked site.

- A link to Potok itself gets the card a guest would get, read from the database with no HTTP (`PublicPreview.link_preview/1`), so a private group stays as unnamed as outside Potok. `first_url/2` counts such a link only where it gets a card, so it reads the database: tests of own links need a `DataCase`.
- A link to a form gets the form's card ([form_links.ex](/lib/potok_ide_web/form_links.ex)); with `closed_forms: true` (a chat) one only the form's members see, the others the guest's card (`visible/2`).
- `Components.link_preview_card/1` draws both, with `item_id`, `id_prefix` and `dismiss_event`; its × removes the card for good.
- Notices: whoever may delete the notice removes its card (`Notices.can_delete?/4`, `Notices.dismiss_link_preview/4`). A notice is never edited, so nothing fetches again and there is no dismissed flag. When a card comes or goes, `{:preview_changed, profile_id, notice_id, group_id}` goes to every recipient and `{:preview_changed, notice_id}` to the group's topic; both pages apply it with `stream_insert(..., update_only: true)`, so the order of messages does not matter. `NoticeLive.Index` keeps a private MapSet (`:new_notice_ids`), so a row drawn again keeps its "new" mark.

Traps:
- `NoticesState` imports only `stream_insert/4` from LiveView, so a call without options does not compile there.
- `help_shots`' settle step skips `loading="lazy"` images, so the `obavestenja` picture waits for the card image (`[style]` or `[data-shape]`, set by its hook).
- `URI.decode_query/1` does not raise on `%zz`.

## A link to a chat message

A link to a message (`/groups/<g>/values?value=<v>`, "Message link") shows the message itself as a card to whoever may read it: the group, the author's picture and name, the date, up to four lines of text and the first picture. Chat only; notices keep the plain card.

- The value with the link keeps only a ref, `%{"url", "kind" => "message", "group_id", "value_id"}` plus the guest's card (`MessageLinks.ref/1`), never the text, author or files. A private message is never copied into another group, and the card follows the message as it is now: an edit shows on the next load, a deleted message drops the card.
- `LinkPreviews` asks for the message ref (`message_links: true`, a chat only) before the form's card, because a link to a message in a form's chat names the form too.
- `Social.readable_linked_values/2` is the reading rule: a member of the message's group reads it; anyone reads an open chat's message, but not the announcement of an event that is not public; a member of the group above a thread reads the thread's message without its picture, as `/files` serves thread files only to thread members; nobody else. Nested threads are checked one level up only, so the rule errs on the side of no card.
- `GroupLive.Show` reads the linked messages for the viewer (`with_link_access`, `linked_messages/2`, cached in the private `:link_messages`, cleared on reset) into the virtual `Value.link_message`. `Components.message_link_card/1`: a message in the chat on the page opens in the feed (`potok:show-value`); any other opens its chat. A direct conversation is named by its other member.

Trap: `LinkPreviews.visible/2` and `members_only_group_id/1` must ignore message refs. A ref has an integer `group_id`, which otherwise reads as a members-only form card and draws an empty card.

## Signed group pictures

`/avatar/group/:id` sends a group's picture without a signature only when guests see the group (`Group.guest_preview?/1`); otherwise it needs `s=`, or it answers 404 with an empty body, like a missing id, so a guest walking the ids learns nothing of private groups. Profiles' pictures always need theirs ([profiles-privacy](profiles-privacy.md)).

- `Avatars.group_avatar_url/1` and `group_badge_url/1` (PNG, for pushes) add `s`: an HMAC of the id with a key derived from `secret_key_base` (salt "group avatar"), 12 bytes in base64url. It never expires and is not bound to `v`: whoever was shown a picture once keeps its address, as they would keep a copy.
- **Any code that builds a group picture address must use `Avatars`**, never a literal `/avatar/group/#{id}`.

Trap: FeedCreator writes a story's own picture into the story's description as `/avatar/group/<story id>` without a signature. So a description is shown with its own group's picture signed (`Avatars.sign_group_pictures/2`): `Components.formatted_content/1` takes `group_id`, `description_html/1` signs the group's own id, and the App API signs the pictures of the feed's sub-groups (`Social.child_group_ids/2`). Any other place that shows HTML holding `/avatar/group/` addresses needs the same.

The avatar controller lets a data URL through only with an `image/*` type, and every avatar is sent with `default-src 'none'; style-src 'unsafe-inline'; sandbox`: the type in a data URL is whatever someone typed into the picture field. A stored `http`/`https` picture URL is not redirected to either: Potok would otherwise be an open redirect, so the controller draws the initials instead. A real remote-picture proxy would need the same public-address checks as [link previews](operators-security.md#web-push-endpoints).
