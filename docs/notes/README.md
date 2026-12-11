# Notes on the code

What the code cannot say by itself, one file per area: how a feature works, why
it is shaped that way, and the traps found in it. Read the area's note before
changing it. Write what you learn into it in the same change (see "Notes on the
code" in [AGENTS.md](../../AGENTS.md)).

| Note | What it covers |
|---|---|
| [chat](chat.md) | The feed and its scrolling, unread counts and the divider, search, the composer (drafts, the "+" menu, emoji, scheduled messages, keyboard GIFs), files, open chats, mute |
| [groups](groups.md) | Presets and kinds, kind pictures, changing the kind, shortcuts, the column of your groups, pinned groups, following and notices, the root's public switch, tags, reactions on groups, deleting a group |
| [access](access.md) | The access overview, "view as", the access history, invitations, leaving, inheriting members by roles, requests for roles, decisions of polls and elected admins, account emails |
| [profiles-privacy](profiles-privacy.md) | Profile details and their audiences, the card, who may find a profile, signed pictures, deleting an account, photo metadata, the legal texts, My activity |
| [operators-security](operators-security.md) | Rate limits, the client's IP behind Fly's proxy, the hosting costs page |
| [map](map.md) | A group's place (point, area, route), pins, the root's map, area bands, event places, the Map app and its sheet, importing areas |
| [calendar](calendar.md) | Events, recurrence, reminders, public events, `.ics`, events an app keeps |
| [apps](apps.md) | The app frame and the App API, sub-groups an app reads and keeps, Sajt, sites in the frame, guests, preset apps and refresh, templates and galleries, Forma, Naručivanje and Budžet, polls, the live room |
| [processes](processes.md) | Drawn processes: the two graph languages, entities and types, calls and public processes, the form step, what waits for you, polls in processes, limits |
| [link-cards](link-cards.md) | Guest previews, drawn card pictures, stories inside apps, cards in chats and notices, links to a message, signed group pictures |
| [ui](ui.md) | The phone-first group page and themes, dialogs and stacking, folding a group's bars, going back on iOS and Android, sharing a page's link, closing Profiles |
| [native-push](native-push.md) | The Capacitor apps, push payloads on every platform, clearing what was read, turning notifications on, Share to Potok, keyboard GIFs, App Store requirements, WebView behaviour |
| [performance](performance.md) | The machine, memory per connection, no waves, read markers, background work, big groups, caches, the database behind PgBouncer, several nodes, indexes, app data queries, what the load test taught |
| [backup](backup.md) | The daily copy of the database in the bucket, why Potok keeps its own, how it is made and put back, the traps |

The long chores (deploying, checking a change, the help pictures, the pages that
describe Potok, a new app build, the history of groups, the stress test) are
skills in [.claude/skills/](../../.claude/skills/).
