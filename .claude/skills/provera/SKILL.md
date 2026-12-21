---
name: provera
description: Check a change for real - the test database, full test runs that fail by timing, the app served on :4010 for browser checks with Playwright, and the Android app's WebView on an emulator. Use when tests have to run on this machine, when a full run fails in a test the change does not touch, when a screen has to be seen working in a browser or on a phone, or when the Android app behaves differently from the browser. Triggers — "provera", "proveri", "Playwright", "4010", "--serve", "test baza", "PGPORT", "flaky", "emulator", "WebView", "CDP", "adb".
---

# Checking a change

Tests first, then the real app when a screen changed. The dev server on :4000
and its database belong to whoever runs them: never migrate, stop or write to
them. Checks run on their own database.

## 1. The test database

The app needs PostGIS, so tests run on the repository's own image
([docker/db/Dockerfile](docker/db/Dockerfile): `postgres:16` with PostGIS 3).
[config/test.exs](config/test.exs) reads `PGPORT` and names the database
`potok_ide_test<MIX_TEST_PARTITION>`. When another Postgres holds 5432, run a
throwaway container on a free port:

```sh
docker build -t potok-postgis:16 docker/db
docker run -d --name potok_ide_test_tmp -e POSTGRES_USER=postgres -e POSTGRES_PASSWORD=postgres -p 15432:5432 potok-postgis:16
PGPORT=15432 mix test
```

- Do not use `postgis/postgis` images for a volume made by `postgres:16`: they
  run an older glibc and Postgres warns of a collation mismatch (text indexes
  may sort wrong). `docker-compose.yml` and `load_test/` build the same image.
- `config/dev.exs` does not read `PGPORT`: a `mix ecto.*` without
  `MIX_ENV=test` goes to whatever listens on 5432.
- While a dev `mix phx.server` runs, `mix compile` in dev waits on the
  `_build/dev` lock forever. Compile, merge gettext and test with `MIX_ENV=test`.
- Never run a seeding or measuring script with `MIX_ENV=test` and no
  `MIX_TEST_PARTITION`: outside ExUnit the sandbox commits, the rows stay in
  `potok_ide_test`, and `unique_account_email/0` later collides with them at
  random ("email has already been taken" in a setup).

## 2. Full runs

- Write the whole output to a file and read it there. Never cut it with `tail`
  or a grep: `mix test --failed` consumes the manifest and does not name a test
  that passes the second time, so the first message is the only one.
- A background `mix precommit > log; echo "exit $?"` reports the `echo`'s exit
  code in the notification. Read the printed line or the log.
- Under load (heavy Docker containers, another session testing on the same
  database, a :4010 server sharing Postgres) failures show as
  `dropped from queue`, `tcp recv: closed`, or a `DBConnection` error from a
  preload in a `Task` after the test's owner left. That is load, not the code:
  rerun the failures alone and the suite with `--max-cases 4`.
- Tests with a 100 ms window (`assert_receive`, `assert_push_event`,
  `assert_redirect`) can miss it in a full run. A `render(view)` before the
  assert syncs with the page and needs no timeout.
- `capture_push_requests!/0` swaps a global Application env, so push tests in
  `async: true` files can see each other's requests and fail at random.
- Other sessions may change files in the same tree. Before trusting a run,
  compare `git status` with your own file list, or test in a worktree with
  `MIX_DEPS_PATH=<repo>/deps MIX_TEST_PARTITION=wt`. In a fresh worktree
  `_build/test/lib/potok_ide/priv` is a copy, not a link, so new assets answer
  404: replace it with a junction (`New-Item -ItemType Junction`), and remove
  the junction before deleting the worktree.

Traps in writing tests:

- Calendar fixtures start at 18:00 ([events_fixtures.ex](test/support/fixtures/events_fixtures.ex)).
  A repeating event anchored on today's weekday flips at midnight. Start the
  series so that tomorrow is the next occurrence (`today - 13` for weekly).
- LiveViewTest crashes with `BadMapError ... template_static` (an EXIT, no test
  line) when one patch both moves a keyed `:for` entry and changes its structure.
  Browsers render it fine. Give such fixtures fixed names so the order avoids
  the move (see [root_public_groups_test.exs](test/potok_ide_web/live/group_live/root_public_groups_test.exs)).
- A `hero-*` class built at runtime renders as an empty box, while a test that
  looks for the class still passes. In a browser check read the computed
  `mask-image`.

## 3. The app on :4010

**Quickest: the help pictures' world.** It seeds people, groups and apps into
its own database (`potok_ide_help`) and serves them on :4010:

```sh
MIX_ENV=test PGPORT=15432 mix run --no-start help_shots/make.exs --serve
```

`tmp/help_shots/world.json` holds the groups and a remember-me cookie
(`_potok_ide_web_account_remember_me`) per person. An old file survives a
restart until the compile ends, so delete it first and wait for it to come back,
or wait for the "The help world is at" line. Load `playwright-core`
from `help_shots/node_modules`, as [shots.mjs](help_shots/shots.mjs) does. The
`slike` skill describes the world.

**Your own seed** (`MIX_ENV=test MIX_TEST_PARTITION=ui PGPORT=15432`):

- `mix phx.server` serves nothing in test env (`server: false` wins). A serve
  script puts `server: true` into the endpoint's config, then
  `Application.ensure_all_started(:potok_ide)`. `PORT=4010`.
- Test config switches off what a check may need. Put these in the serve script
  before the app starts:
  - `Application.put_env(:potok_ide, :portals, true)`, as `make.exs` does.
    Without it, layers portalled to `<body>` (the process editor) stay under the
    top bar and cannot be clicked.
  - `enabled: true, interval_ms: 2_000` for a scheduler a check needs
    (`PotokIde.Processes.Scheduler`, `Polls.Scheduler`,
    `Events.ReminderScheduler`, scheduled values and publications). Without it a
    process stays "U toku" forever.
  - `Application.put_env(:potok_ide, PotokIde.LinkPreviews, [])` for real link
    previews (test config stubs the fetcher with `Req.Test`).
- Fixture accounts have no password. Set `valid_account_password/0` with
  `Accounts.update_account_password/2` in the seed and log in at
  `/accounts/log-in/password` (`/accounts/log-in` is the magic link form).
- A seed that makes several profiles for one account leaves the last one
  current. Pick the right one on `/profiles` before saving `storageState`.
- There are no watchers and no code reloader. Run `MIX_ENV=test mix assets.build`
  and restart after Elixir or HEEx changes. `_build/test/lib/potok_ide/priv`
  links to `priv/`, so rebuilt assets and `priv/static/sw.js` are served without
  a restart. A dev server's esbuild watcher writes the same
  `priv/static/assets/js/app.js`: build right before the check, and look at the
  file's time when the browser reports "unknown hook".
- The server binds 127.0.0.1. Probe it on `127.0.0.1`, because Node's
  `localhost` goes to `::1`. Keep the browser on `localhost` for `check_origin`.
- `mix run --no-compile --no-start file.exs` with the same env changes data
  next to the running server.
- Stop the server before `mix test` or `mix precommit`: they share the
  container's connections. On Windows, stopping the `mix` wrapper leaves
  `erl.exe` listening. Stop it by PID after checking its command line.

**Playwright:**

- Whatever touches the app's frame, windows or messages is checked in Firefox and
  WebKit too: they differ there more than anywhere else.
- Device emulation (`isMobile`/`hasTouch`) with a `deviceScaleFactor` other than
  the display's draws cross-site frames — the app frame, a site inside an app —
  at 1/ratio in the corner of their box in Chrome 159, with scrollbars; the page
  around them is fine ([chromium 590532657](https://issues.chromium.org/issues/590532657),
  [apps.md](/docs/notes/apps.md)). Use `deviceScaleFactor: 1`, or start Chrome
  with `--force-device-scale-factor` set to the emulated ratio.
- `playwright-core` with the installed Chrome (`channel: "chrome"`). In a fresh
  folder write a `package.json` before `npm install playwright-core@1`, or npm
  installs into a parent folder without a word.
- After every `goto`, wait for `[data-phx-main].phx-connected` before filling or
  clicking. LiveView resets inputs on connect, and a `phx-click` sent before it
  is lost. Submit the log-in with `form.requestSubmit()`, because the first
  button in the password form is the eye toggle. Wait for the redirect with
  `waitUntil: "commit"`.
- The theme comes from `localStorage["phx:theme"]`, not from `colorScheme`. Set
  it with `addInitScript`. That script also runs in sandboxed app frames and
  logs a `localStorage` error there: noise.
- To call the App API as an app does, evaluate in the frame whose URL holds
  `srcdoc`: `frame.evaluate(() => window.potok...)`.
- A field of an app's own form may carry no `type` attribute (`<input
  class="pj-input" maxlength="200">`), and `input[type="text"]` matches none of
  it, while `el.type` still says `text`: reach for the app's own class, or for
  the field's place in the sheet.
- The Quill editor loses the tail of text typed with zero delay. Type with
  `{delay: 120}`.
- Long press goes through CDP `Input.dispatchTouchEvent` (start, 800 ms, end)
  in an `isMobile`/`hasTouch` context. [longpress.js](assets/js/longpress.js)
  skips links and buttons on purpose, so pick a point with no `a, button` under
  `elementFromPoint`. The chat opens at the first unread, so a value picked by
  id may sit above the screen.
- Swipes inside an app frame need `dispatchTouchEvent` with a dozen `touchMove`.
  `synthesizeScrollGesture` sends no `touchmove` into the sandboxed frame.
- A keyboard is `focus()` plus a lower viewport, which also drives
  `data-keyboard-open`.
- `window.liveSocket.main.getHook(el)` gives a hook's instance.
- Pass the zone with `timezoneId`, or `put_connect_params(%{"time_zone" => ...})`
  in tests.
- In `emoji-picker` the first `button.emoji` is the skin tone. Pick from
  `[role="menuitem"].emoji`.
- What a page costs on the wire: `page.on("websocket", ws => ws.on("framereceived", ...))`.

Read-only checks against a dev server on :4000: the code reloader makes the
first request after an edit slow (60-90 s timeouts), and dev streams server logs
into the browser console, so filter them out of console-error checks.

## 4. The Android app (WebView)

The Android project is [assets/android](assets/android), and the server URL comes
from [capacitor.config.ts](assets/capacitor.config.ts).

- A debug build against the local server:
  `CAPACITOR_ANDROID_SERVER_URL=http://10.0.2.2:4010 npx cap sync android`, then
  `gradlew assembleDebug` (JDK 21). The :4010 serve script needs
  `check_origin: false`, or LiveView never connects from `10.0.2.2`. Sync again
  with `CAPACITOR_SERVER_URL=https://potok.rs` afterwards.
- Start the emulator in the background and wait on the device:
  `adb wait-for-device shell 'while [ "$(getprop sys.boot_completed)" != "1" ]; do sleep 2; done'`.
  With little free memory give it `-memory 2048`. An image with Google's services
  then swaps until the WebView answers nothing: `adb shell pm disable-user --user 0`
  on `com.google.android.gms` and the other big ones, `pm enable` afterwards.
- Git Bash rewrites `/sdcard/...` arguments: prefix adb calls with
  `MSYS_NO_PATHCONV=1`, and then give `adb install` a `C:/...` path.
- DevTools: find `webview_devtools_remote_<pid>` in `/proc/net/unix`, then
  `adb forward tcp:9333 localabstract:<name>`. Playwright's `connectOverCDP`
  fails on a WebView, so use raw CDP over a WebSocket from `/json`, and end the
  script with `process.exit(0)` or the open socket keeps it alive.
- To run a local JS build in an app that loads production, intercept
  `*/assets/js/*` with CDP `Fetch` and serve the files from
  `priv/static/assets/js/`.
- Navigations started over CDP have no user activation. Chrome marks those
  history entries skippable and `canGoBack` is false. Check the back button with
  real `adb shell input tap` (target's screenX/screenY plus CSS coordinates times
  `devicePixelRatio`).
- Long press: `adb shell input swipe x y x+d y+d 1200`. Setting
  `settings put secure long_press_timeout 300` mimics phones with a short delay.
- An emulator with a hardware keyboard shows only Gboard's toolbar and the
  viewport grows. Use an image with `hw.keyboard=no`, or
  `settings put secure show_ime_with_hard_keyboard 1` (reset to 0 afterwards).
  `wm size 720x1280; wm density 320` gives a 360x640 dp phone.
- Some emulator digitizers report a stylus (`pointer: fine`, `hover: none`), as
  phones with a stylus do. Gate touch code on `(hover: none)`, not on
  `pointer: coarse`.
- Old WebViews (113) draw daisyUI's bubble tail as a square (no unprefixed
  `mask`). That is old WebView only, not a bug to fix.
- App-frame links: Capacitor compares scheme and host only, not the port, so a
  test site on `10.0.2.2:<other port>` counts as the app. Serve test sites on the
  host's LAN address. To see which app a tap opened: `adb logcat -c`, tap, then
  `adb logcat -d -s ActivityTaskManager:I | grep "START u0"`.
- Gboard's GIF panel needs a plain text field. Email and password fields grey
  it out.
