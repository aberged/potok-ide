# Profiles and privacy

A profile's details and who sees them, the profile card, who may find a profile, signed profile pictures, deleting an account, photo metadata, the legal texts, and the timeline of a profile's own activity.

The shape these keep: what a viewer may see of a profile is a pure function of `ProfileFacts`, read in one query, the way [access](access.md) rules are pure functions of `Access.from_facts/2`.

## Profile details

[profile_field.ex](/lib/potok_ide/social/profile_field.ex), [profile_facts.ex](/lib/potok_ide/social/profile_facts.ex), [profile_details.ex](/lib/potok_ide/social/profile_details.ex), the Detalji tab of the profile's settings.

- **Fields** (`ProfileField` keys): first and last name, occupation, place, phone, contact email, website (up to three links). A row exists only while the field is filled. The "about" text is the existing `profiles.description`, with its own `description_audience`.
- **Four audiences per field:** `only_me`, `groups` (picked groups), `shared_groups` ("all my groups"), `signed_in` (everyone signed in who sees the profile). The holders of the profile always see everything; a process or a deleted profile has no details.
- **A shared group** is a plain group: not the root (everyone is in it), a direct conversation (anyone could open one), a thread (its members are its group's) or an app's record (`ProfileFacts.plain_group_sql/1`). An inherited membership counts.
- **Relations that count as a shared group** (`relation_group_ids`): whoever is invited sees the inviter, and whoever decides on a request to join sees the one who asked.
- **Defaults** when a field is first filled (`@default_audiences`): names, occupation and place go to all my groups, phone, email and website stay with me. Names and what one does are what a group needs to know who someone is; how to reach them stays with them until they open it. The description starts as `only_me`.
- **Groups to pick** (`group_choices/1`, at most 500): groups joined directly, and sub-groups that inherit only some roles (`inherit_role_keys`). A sub-group that takes all of its parent's members, such as a map's places or a `.feed`, has nobody the parent lacks.
- **Apps** get only what the group's members see (`ProfileDetails.for_app/3`): what is for everyone signed in, and of the rest only what is for this group or for all the profile's groups. What is for the profile alone never reaches an app, because an app is code of the group's editors.

### The card

`ProfileCard`, the page `ProfileLive.Card` at `/u/:username` and a dialog on the group page. `profile_identity` takes `card: nil | :dialog | :page`. The members tab shows the full name as a second line; the chat keeps usernames. `names_for/5` costs at most two queries. On a group's page the group decides: whoever it shows there opens (`ProfileDetails.card_in_group?/3`).

### Traps

- No `cast_assoc` for the details: blank entries vanish from `inputs_for`. The form sends them as `details[<key>]`, each with its own changeset (`ProfileDetails.changesets/4`).
- An entity's description in `DomainCopy` is plain text: `<Entity>` markup works only in mechanisms, and the detail box would show it raw.
- When a daisyUI-styled `div` becomes a `button`, rules like `.avatar > div { overflow: hidden }` stop matching (square avatars): put `overflow-hidden` on the element itself.
- The help world's profiles have no real pictures (their initials are a round SVG): give a profile a square picture before checking how avatars are cut.
- A comment inside a HEEx class list makes the formatter reflow it: put it above the element. Run `mix format --check-formatted` before every commit.

## Who may find a profile

[discovery.ex](/lib/potok_ide/social/discovery.ex), `profiles.discovery`: `everyone` (also among invite suggestions and a tag's profiles), `by_username` (the default: whoever knows the exact name, plus whoever shares a group, who also gets it as a suggestion) or `shared_groups` (anyone else invites it by email).

- How the viewer came decides (`via`): `:username` (typed to invite, or `/u/:username`), `:list` (suggestions, a tag's profiles) or `:id` (a link such as `/profiles/:id/direct`, which says nothing of the name, so only `everyone` or an existing direct conversation lets a stranger through).
- **A refusal looks exactly like a profile that is not there**, so a lookup never tells that a hidden one exists. Making a profile still says a name is taken, as usernames are unique.
- Limits: `profile_search` 60 a minute per profile (on the machine), `profile_lookup` 120 an hour per account (shared, as an account can make many profiles): enough for a day of inviting, too few to try names one after another.
- The same principle for addresses: an invitation to Potok (`/accounts/register`) answers the same for every address, and an email change tells that an address is taken only on the link sent to it (`Accounts.update_account_email/2`), not in the settings form.

## Signed pictures

[avatars.ex](/lib/potok_ide_web/avatars.ex) signs every avatar address (`s`). `AvatarController` sends a profile's picture only with a valid signature, and otherwise the same drawing of nobody whether the profile exists or not; an unsigned address may be an old one an app kept, so it is no error. A group's picture needs the signature unless guests see the group. Potok signs the addresses it shows to those who see the profile or group, and those in push notifications, which a phone fetches with no session. An id alone tells nobody whether a profile or private group exists, what it is called or what its picture is. An external picture address is never followed with a redirect: a stored web address would let a group send a reader from Potok's origin to another site.

`/pictures/:token` stays a signed address for guests and sandboxed app frames, but a logged-in viewer is checked against the picture's group too: losing membership hides a private picture even when its old address is kept. A description no longer stores such an address: it stores `/pictures/i/<id>` ([picture.ex](/lib/potok_ide_web/post_templates/picture.ex)), and the page signs it while drawing the description (`Picture.sign_html/1`), so each rendering gives a fresh token that works for 30 days (`Picture.max_age/0`). A copy someone kept dies days after it was last shown, even if they left the group; a description written before that still carries the old, ageless address, which opens and is replaced by a fresh link the first time the description is drawn. An app's or a site's own picture (`Picture.address/1`, `uploadImage`, `SiteBuilder`) keeps its ageless address, because Potok does not draw that code again and an app cannot re-sign what it stored.

## Deleting an account

[deletion.ex](/lib/potok_ide/accounts/deletion.ex), from the settings or the public page `/brisanje-naloga` (public because app stores require it: the emailed link is the proof, so someone who cannot sign in can delete too). The link works for 60 minutes; `account_deletion_email` (3 an hour) and `account_deletion_ip` (10 an hour) limit asking for it.

- **What the person wrote stays**, under a profile that keeps no trace of them: a profile only this account used becomes `kind: :deleted`, named `obrisan-<id>`, without picture, description or details, left out wherever people are listed, mentioned or invited; its messages, files, polls, events and notices show "Obrisan korisnik". A profile other accounts use stays for them.
- The moduledoc lists what is deleted, emptied and kept. The line it draws: what ties the person to others (memberships, follows, reactions, tags, invitations, blocks, apps' personal memory) goes; what the groups hold (values, files, polls, events, notices, groups it made) stays. Memberships of direct conversations stay so the other side still sees whom it talked to, and a ballot loses only its account, so no count changes.
- When a new table holds a profile's rows, decide its place in that list in the same change.
- A group where it is the only admin who is a person, with other people or sub-groups, blocks the deletion until the admin is handed over (`preview/1` names them). A group where it is the only person and an admin goes with the account, with its parts, as `GroupDeletion.tree/1` finds them.
- The deletion runs under `History.off/1` (the account leaves no history of its own going), and `History.forget_profiles/1` drops its reactions from the history.
- Accounts someone opened by inviting an address whose person never came are deleted after 90 days with nothing inviting them (`purge_unclaimed/0`, from the hourly sweep).

### Traps

- Delete memberships before flipping `kind` to `:deleted`: the trigger that keeps `groups.member_count` counts only `kind = 'person'`, so the other order leaves the count too high.

## Photo metadata

Before a picture is uploaded, [strip_metadata.js](/assets/js/strip_metadata.js) cuts EXIF (often with GPS), XMP and the like out of a JPEG, PNG or WebP by its bytes, never by drawing it again, so the picture loses nothing; the orientation is written anew as the one tag of a tiny EXIF. HEIC, AVIF, GIF, videos and other files go as they are, and the privacy policy says so.

- [upload_stripping.js](/assets/js/upload_stripping.js) puts every LiveView upload through it: capture-phase listeners on `window` run before LiveView's and hand the stripped files over as a `track-uploads` event, so the size LiveView announces is the stripped one the presigned upload needs. Hooks that upload themselves go the same way; the app frame strips first in `GroupAppFrame.sendFile` (`stripForUpload`). A new upload path must pass through it too.
- It returns the original when it cannot read a file, so an upload never breaks on it.

## Legal texts

The privacy policy and the terms are Markdown in `priv/static` (`PRIVACY_POLICY.md`, `PRIVACY_POLICY.sr.md`, `TERMS.*`), compiled into `PageController` at build time and served at `/privacy-policy` and `/terms`; `mix potok.sr_cyrl` writes the Cyrillic files. They say formal "vi", while the app says "ti". The policy has to describe what the code does: when deletion, retention or uploads change, it changes too.

## My activity

`/activity` ([activity.ex](/lib/potok_ide/activity.ex), [sources.ex](/lib/potok_ide/activity/sources.ex), [entries.ex](/lib/potok_ide/activity/entries.ex), `ActivityLive.Index` with `Words`): what a profile did over all its groups and what others did with its messages, newest first.

- **Only the profile itself reads it** (every account that holds it), **by today's rights**: what is in a group it no longer reads is left out, and is back when it returns.
- **Nothing is recorded for it.** A page reads the things themselves, so deletes and rights stay right without bookkeeping, and the group history must not follow votes, members or message texts anyway.
- **Sources** (`@sources` in `Activity.Sources`): one query per source, each giving a page of its own newest, put together with `UNION ALL`; the page takes the newest of all. Order is by time, then source rank, then id, and the cursor is `{at, rank, id}`. The rank is a source's place in `@sources`, so new sources go last, or pages already handed out shift.
- Others' reactions are one row per message, at the newest. An app's records are one row per app and day with a count, never content. The viewer's own choice shows for polls that are not secret. Rights reuse `Visibility.in_read_chats/2`, `inside/1`, `with_membership/2`, `Polls.where_open_to/2` and `Tags.open_items/2`.
- A page runs in `Repo.with_statement_timeout(3_000, jit: false)` with `SET LOCAL plan_cache_mode = force_custom_plan`, because the right plan for a profile in five groups is the wrong one for a profile in a hundred thousand. Rights are read before the transaction, inside which no cache of rights is read.
- Labels use `pgettext("activity", ...)` and nouns, so no sentence needs the actor's gender.
- The SQL function `potok_member_up(group, profile)` (migration `AddThreadMembershipFunction`) answers whether a profile is a member of a thread or a group above it: written inline, the recursion was priced at some 900 a row and Postgres read and sorted everything a profile wrote instead of stopping at a page.

### Traps

- A timeout in one source takes the whole "Sve" page down: measure every new source with a heavy author (100,000 messages, many records, a group left with many messages).
- Collapsing records with `NOT EXISTS (newer)` was quadratic on a table without fresh statistics; one `GROUP BY` is not.
- In a grouped source the `until` bound goes inside the grouping (it says which rows count) and the cursor outside.
- A gettext msgid reused as a plural merges with the singular entry: look for removed `msgstr` lines after an extract.
- Reactions received on 100,000 own messages take over 100 ms; a `value_creator_id` column on `value_reactions` would fix it if it ever matters.
