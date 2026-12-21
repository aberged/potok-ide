---
name: slike
description: Take the help page's pictures again after a screen changed (help_shots). Use when a LiveView, component or style changed something a help picture shows, when the help text names a new picture, when a picture has to be added or looked at, or when the App Store's screenshots are needed. Triggers — "slike", "slike pomoći", "help pictures", "screenshots", "help_shots", "take the pictures again", "--only", "--serve", "--store".
---

# The help page's pictures

`/pomoc` and its tutorials show the app as a phone sees it, and the pictures are
not drawn by hand: [help_shots/make.exs](help_shots/make.exs) builds a
made-up world in a database of its own, serves the app and photographs it with
Chrome. A test sees that a picture is there, **not that it shows the right
thing** — so looking at what you took is part of the job, not a courtesy.

Read [help_shots/README.md](help_shots/README.md) once in the session
before the first run; this skill is the order of work, not a replacement for it.

## 1. Decide which pictures

- A change to one screen: grep `help_shots/shots.json` for the route and the
  selectors of that screen (`url`, `steps`, `clip`), and
  `priv/static/HELP.sr.md` plus `priv/static/help/*.sr.md` for the names that
  stand on the pages. Take those.
- A change that moves everything a little — the top bar, a header, spacing,
  a theme colour — has no shortlist: take them all (109 pictures, a few
  minutes). The last commits that touched the bars did exactly this.
- A new screen worth a picture: add the entry to `shots.json` first (see §4).

## 2. Make sure the world can be built

Needs Node (`cd help_shots && npm install`, once), Chrome or Edge, ImageMagick
(`magick`) and a Postgres **with PostGIS** — `make.exs` drops and creates its
own database `potok_ide_help`, so any PostGIS server will do:

```sh
pg_isready -h localhost -p 15432   # the temporary test container these notes use
pg_isready -h localhost -p 5432    # else the dev container (docker compose up -d db)
```

Use whichever answers and pass it as `PGPORT`. Never guess the port: a wrong
one spends minutes before it fails.

> **A note left on purpose.** `help_shots/README.md` points at "the test notes
> (`PGPORT=15432`)", and those notes are not in the repo — on 2026-12-05 only
> the dev container was up, which is why the port is looked for here instead of
> written down. When they turn up (how that temporary test container is
> started, on which port, with which volumes), bring them in: the command
> belongs in this skill, and in the repo's own notes if it is about running
> tests at all. The same goes for any note about Potok that lives outside the
> repo — once the work needs it, it belongs where the work is.

## 3. Run it

```sh
MIX_ENV=test PGPORT=15432 mix do assets.build + run --no-start help_shots/make.exs --only poruke,nit
```

- Without `--only` every picture is taken and the ones `shots.json` no longer
  lists are deleted; with `--only` the others are kept as they are. The world is
  built anew either way, so what you take matches the rest.
- `--serve` builds the world and serves it on <http://localhost:4010> until
  stopped — the way to find the moment for a new picture. Log in at
  `/accounts/log-in/password` as `ana@example.com` (marko, jelena, ...) with
  `hello world!`.
- `--store DIR` takes the App Store's pictures (`store.json`) instead; see
  [docs/app-store-listing.md](docs/app-store-listing.md).

Output: WebP in `priv/static/images/help/`, sizes in its `manifest.json`. The
run prints how many it wrote and names any picture of `shots.json` that is
still missing — "Still missing" is a failure, read the Chrome output above it.

## 4. A new picture

1. An entry in `shots.json`: `name` (the file name and the name the text uses),
   `as` (who looks; none for a guest), `url` (with `{groups.mz}` and the like
   from `tmp/help_shots/world.json`), `steps`, `clip` to cut out one element.
   Steps are `click`, `tap`, `fill`, `type`, `press`, `wait`, `gone`, `goto`,
   `scroll`, `show`, `top`, `longpress`, `frameClick`, `frameType`, `select`,
   `pause`, `eval`. **No step sends a form**: every picture shows the moment
   before, so the world stays the same for all of them.
2. The name in the help text, in all three languages: `sr` first, then the
   `.en.md`, then `mix potok.sr_cyrl`. A test compares the names on the page
   with the pictures, and the three languages with each other.
3. If the world has nothing to photograph, `world.exs` grows first.

## 5. Look at every picture you took

Open each WebP you just wrote (`priv/static/images/help/<name>.webp`) and look at
it — if the viewer refuses WebP, convert a copy first
(`magick priv/static/images/help/<name>.webp "$SCRATCHPAD/<name>.png"`). Ask:
is the thing this change was about actually visible, is nothing cut off at the
edge, is there no spinner, no empty map tile, no dialog left over from the step
before? This is the only check there is.

## 6. Traps

- Opening a chat marks it read at once in the test configuration, so a picture
  that shows unread messages comes **before** any other picture of the same
  chat in `shots.json`.
- An announcement (an event or a poll put to a chat) moves its author's read
  marker — that is why the unread line is photographed in the building's chat.
- Fonts and emoji are the system's: take them all on one machine, and do not
  mix pictures taken elsewhere into the same set.
- A name must match in `shots.json`, in `HELP.*.md` and in the tutorials; one
  picture may stand on several pages.
- After a restart the old `world.json` survives until the compile ends. Wait
  for the "The help world is at" line, not for the file.
- Announcements in `world.exs` need `Gettext.put_locale("sr")` before they are
  written. A backdated message needs its `value_id` backdated too, and then
  `groups.last_value_at` computed again.
- Git Bash rewrites an argument like `/groups/...` given to node into a Windows
  path: `MSYS_NO_PATHCONV=1` (`System.cmd` from `make.exs` is not affected).
- Chrome's `--disable-spell-checking` does nothing. Set `el.spellcheck = false`
  before typing. Date inputs follow the OS locale, not the page's.
- On a display at 100% (a pixel ratio of 1), Chrome 159's device emulation draws
  every cross-site frame at 1/ratio in the corner of its box: the pictures of an
  app come out with the app squeezed into a quarter, with scrollbars, and the
  rest of the frame empty ([chromium 590532657](https://issues.chromium.org/issues/590532657)).
  The app frame is one (a sandboxed `srcdoc` frame, see
  [apps.md](/docs/notes/apps.md)). `shots.mjs` starts Chrome with
  `--force-device-scale-factor` set to the device's own ratio, so the emulated
  ratio equals the display's; a picture that still shows an app in a corner
  means that flag did not reach the browser.
- In the roles list the last entry is always "Svi": select a role by its text
  (`li:has-text('savet')`), not by `:last-child`. Reminder chips are sr-only
  checkboxes: click the label.
- Forma's sticky header hides what `frameShow` scrolls to the top.
- `world.exs` is not in the formatter's inputs. Do not run `mix format` on it.
- Pictures taken just after midnight show this morning's messages next to
  notices from a few minutes ago.

## 7. Finish

```sh
git status --short priv/static/images/help    # only what you meant to take, plus manifest.json
mix test test/potok_ide_web/help_doc_test.exs
```

Say in the commit body which pictures were taken again ("Help pictures taken
again with the shorter tab", "Help text and picture `bez-traka`"). If the
change also made a page's words wrong, that is `/strane`.
