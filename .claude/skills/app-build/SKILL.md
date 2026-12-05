---
name: app-build
description: Take a new build of a preset's app (Feed, FeedCreator, Glasanje, Forme, Mapa, Naručivanje, Sajt) into priv/apps, write the fingerprints and tell the pages about it. Use when an app's own repository next door has a new build, when "Osveži na najnoviju" should reach older groups, or when the App API changed on both sides. Triggers — "uzmi build", "take the build", "novi build", "sync_apps", "app_builds", "builds.json", "potok-mleko", "potok-sajt", "aplikacija".
---

# A new build of a preset's app

The apps that presets come with are projects of their own, next to this one,
and the deploy does not reach them — so their builds are committed here, in
`priv/apps`. [GroupPresets](lib/potok_ide/social/group_presets.ex)
reads them from there.

| App | Repository | File here | Preset |
|---|---|---|---|
| Feed | `../potok-feed` | `priv/apps/feed.html` | `feed` |
| FeedCreator | `../potok-feed-creator` | `priv/apps/feed_creator.html` | the `.feed` of a feed |
| Glasanje | `../potok-glasanje` | `priv/apps/glasanje.html` | `polls` |
| Forme | `../potok-forme` | `priv/apps/forme.html` | `questionnaire` |
| Mapa | `../potok-mapa` | `priv/apps/mapa.html` | `map` |
| Naručivanje | `../potok-mleko` | `priv/apps/narucivanje.html` | `orders` |
| Sajt | `../potok-sajt` | `priv/apps/sajt.html` | `site` |

## 1. Build it there

```sh
(cd ../potok-mleko && npm run build)        # writes dist/potok-build.html
git -C ../potok-mleko log --oneline -3      # the commit the build is of
```

Note that short hash and what the build does: the commit body here names them
("potok-mleko 10363bb: the deadline, the trip and the handout of every round as
events").

## 2. Copy it in

```sh
mix potok.sync_apps
```

It copies **every** app whose `dist/potok-build.html` exists and **raises** when
one does not, so build the others too or, for one app alone, copy that file by
hand and then run `mix potok.app_builds`.

`mix potok.app_builds` (which `sync_apps` runs for you) writes
`priv/apps/builds.json`: the fingerprint of every build of each app ever
committed here, read from git history plus the file as it is now.

## 3. Commit the build with builds.json

Both files, in one commit. Without the new fingerprint in `builds.json`,
[AppBuilds](lib/potok_ide/social/app_builds.ex) does not recognise the
copy an older group carries, and "Osveži na najnoviju"
(`Social.refresh_app/3`) leaves that group behind — a pasted app of someone's
own is never replaced, and an unknown copy looks exactly like one.

A copy reaches only the groups made after it; every older group keeps the app it
was made with until an editor refreshes it.

## 4. Did the App API move too?

A build that only uses what the API already offers needs nothing else. If the
server side or the SDK changed in the same breath
(`assets/js/potok_app_sdk.js`, `AppApi`, `AppValues`, `AppData`, `AppLive`, a
limit, a new method), then:

- `/strane` — `DomainCopy.apps/0`, `HelpGuides.api/0` and `limits/0`, the two
  help pages on apps, and the App API section of the README. A test holds the
  SDK's methods against the page, and reads the limits from the code.
- `mix test test/potok_ide_web/app_frame_methods_test.exs test/potok_ide_web/help_guides_test.exs`

## 5. Finish

```sh
mix test test/potok_ide/social/app_builds_test.exs \
         test/potok_ide/social/app_refresh_test.exs \
         test/potok_ide/social/group_presets_test.exs
mix precommit
```

Commit in the usual voice: "Take the Naručivanje build that puts each round in
the group's calendar", with the app repo's commit and what `builds.json` now
knows in the body.
