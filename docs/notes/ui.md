# UI

The shell and the rules pages share: the phone-first group page and the themes, dialogs and stacking, folding a group's bars, going back on iOS and Android, sharing a page's link, closing Profiles. The shell is `Layouts.app` ([layouts.ex](/lib/potok_ide_web/components/layouts.ex), [root.html.heex](/lib/potok_ide_web/components/layouts/root.html.heex)); the variants are in [app.css](/assets/css/app.css).

## The phone-first group page

On a small phone with the keyboard open, the old bars left 31 px for messages. The page is built for that phone first.

- The header is the name and a bar of sections (`Components.group_tabs`): equal columns on phones, a row of links wider. They join the name's row only when the header is wide (a container query on `#group-header`).
- The top bar hides while the keyboard is open: `keyboard-open:` follows `data-keyboard-open` (set in app.js), `cramped:` adds screens under 30rem high. `--app-visual-height` holds the visible height.
- A long press on a message opens a bottom sheet ([value_sheet.js](/assets/js/value_sheet.js)) whose rows click the message's own buttons, so permissions stay in `Components.value_message/1`. An edit uses the composer.
- The interface calls a chat item only "poruka" (message). An app's stored data ("vrednosti podataka") are not messages; code names (`Value`, `/values`) stay.

Themes:
- Light primary is the mark's blue (#0a5bc4). The dark theme uses light colours with dark text, primary the mark's sky blue (#7fd2f7), so `text-primary` and `bg-primary text-primary-content` pass AA in both.
- `.chat-bubble-primary` keeps deep blue with white in the dark theme by redefining the two colour variables on the bubble, so everything inside follows.
- `dark:` covers the Dark theme and the System theme on a dark device (no `data-theme`). Scrims are `bg-black/NN`, as `bg-base-content` is light in the dark theme.

Traps:
- Touch checks use `(hover: none)`, never `pointer: coarse`: a phone with a stylus reports a fine pointer.
- Passing all of `assigns` to a helper in HEEx turns off change tracking for it: every patch re-renders it. `header_tabs/5` in show.ex takes the values it needs for that reason. A test that starts failing even alone after such a change is right.
- A contrast audit proves only the screens it had, and misses gradient backgrounds and light scrims: look at the pictures.

## Dialogs and stacking

Pages render in `<main id="main-content" class="relative z-0 ...">`, a stacking context beside `<nav class="relative z-100">` and the drawer (`z-4000`). A `fixed inset-0 z-[huge]` overlay in a page stays under the top bar.

- A modal or sheet is a top-layer `<dialog>` with `phx-mounted={JS.ignore_attributes(["open"])}`; its colocated hook calls `showModal()` in `mounted`/`updated` and turns `cancel` (Escape) into a `pushEvent` that closes it on the server.
- The dialog covers the flash, so its errors render inside it (`#tag-editor-error` in [tag_components.ex](/lib/potok_ide_web/components/tag_components.ex)). It also escapes the safe-area padding: a phone sheet adds `var(--app-safe-area-bottom)` itself. Without a device, set `--safe-area-inset-bottom: 34px` on `<html>` after load; app.css reads it before `env()`.
- `showModal()` focuses the first button, which Chrome rings as `:focus-visible` when opened from script. Chrome ignores `autofocus` on `<dialog>`; `tabindex="-1" autofocus` with `outline-none` on the inner `<section>` works (`#lp-action-sheet`).
- Never put a display class on a `popover` element: author CSS beats the browser's `display: none` and it always shows (`#lp-copied`).
- `main` scrolls (`overflow-y-auto`, `max-w-6xl` unless `full_width`). A plain `<a href="#x">` in a page's own scroll area scrolls `main` too and pushes the header away: scroll the inner element from a hook. A `sticky top-0` bar sticks below the scroller's padding, so the top space goes on the inner column (`tab_body/1`, `page_container/1`).
- Tabbed forms (`Components.settings_tabs/1`, `settings_card/1`, `.SectionTabs`) hide other cards rather than remove them, so every field posts. They are `novalidate`: a `required` input in a hidden card makes the browser silently refuse to submit, so the server opens the card with the error. Only a browser catches this.
- Ecto's `validate_required` drops the failing field from `changes`; a "dirty" check must count `errors` too.

## Folding a group's bars

A tab hangs from the middle of the group header's lower edge (`#group-bars-hide`); it folds the header and the top bar away, and the same tab at the top (`#group-bars-show`, in a zero-height `z-50` wrapper after the header) brings them back.

- Both dispatch `phx:toggle-group-bars`. The script in root.html.heex sets `data-group-bars="hidden"` on `<html>` from `localStorage["potok:group-bars"]` before the first paint, follows other tabs through `storage`, and moves the focus to the other tab. CSS uses `@custom-variant group-bars-hidden`.
- The fold fades: `.fold-bars` ([app.css](/assets/css/app.css)) is on `#app-bar`, `#group-header` and the root's `#group-path`, and they slide 0.5rem up over 200ms, leaving the layout when the fade ends (`display` is in the transition, `allow-discrete`), so the content takes their space in one step. Coming back is a `@keyframes` animation that the script marks with `data-group-bars-animating="shown"` for 240ms: `@starting-style` would fade them in on every first paint and on every navigation that mounts them again. Only the tap in this tab marks it; the first read and other tabs set the state without an animation.
- The keyboard folds the top bar at once (`keyboard-open:`, `cramped:`), so app.css drops `.fold-bars`' transition on `#app-bar` there; `#app-bar` is an id because `Components.group_path` is a `<nav>` too. `prefers-reduced-motion` drops the transition and the animation, and a WebView without `allow-discrete` folds as it did before (at once), while its way back still animates.
- Per device, for all groups. `<nav>` folds only with `collapse_nav`, which only `GroupLive.Show` passes.
- The tab hangs fully below the edge (one straddling it covered the phone's section labels). Rows under it start lower: `#group-location` `max-sm:pt-5` (group page only), `#group-children-filters` `pt-4` on every width, as its right-aligned controls reach the middle up to about 1180 px.
- [group_bars_test.exs](/test/potok_ide_web/live/group_live/group_bars_test.exs); help picture `bez-traka`; [shots.mjs](/help_shots/shots.mjs) removes the key so a fold never carries into the next picture.

## Going back on iOS and Android

- iOS has no back button: `MainViewController.capacitorDidLoad` ([MainViewController.swift](/assets/ios/App/App/MainViewController.swift)) sets `allowsBackForwardNavigationGestures = true`; Capacitor has no setting for it.
- Going back through the history closes every `dialog[open]` and the drawer (`registerHistoryClosesOverlays` in [app.js](/assets/js/app.js), on `phx:navigate` with `detail.pop`). Otherwise a dialog whose `open` LiveView keeps stays over the page it went back to.
- Android's back button (`registerCapacitorBackButton`) closes the topmost dialog (a cancelable `cancel`), then the drawer, then goes back, and with nowhere to go calls `App.minimizeApp()`, never `exitApp`, whose `finish()` drops the page.
- `DropdownMenu` (app.js): a tap outside the card, its button included, blurs it; `closedByTap` swallows the click that would reopen it. daisyUI sets `pointer-events: none` on the open trigger; Chrome blurs then, WebKit does not.
- `Layouts.guest` with a signed-in `current_scope` turns `about_link` into `#guest-back-link` ("Back to Potok") instead of `#guest-about-link`.

Traps:
- A server `push_patch` fires no `phx:page-loading-stop`; `phx:navigate` with `pop` (only when the path or query changed) is the hook for "went back".
- Navigations started from a script without user activation are marked skippable by Chrome, so `canGoBack` is false. Test going back with real taps.

## Sharing a page's link

The phone app has no address bar, so the top bar has a share button left of `#` (`#nav-share-page`, `data-share-current`), and each message has "Message link".

- [longpress.js](/assets/js/longpress.js) reads `location.href` at the click, because apps change the address with `replaceState` (`linkGroup`, `linkPage`) and the server never learns of it. It drops `as` and `share`, and the sheet hides "Open link" for the page itself.
- The apps go straight to `Share.share`. The web opens the sheet, so copying starts with a click on the page: iOS Safari lets only the click itself copy.
- "Message link" is the `link` action of the shared action bar (`#value-action-link`); the `.ValueActions` hook clones it as `#value-link-<id>` with `data-share-link` = `/groups/<group>/values?value=<id>`, and `ValueSheet` makes it a row by itself. Its card: [link-cards](link-cards.md).
- Copying shows `#lp-copied`, a `popover="manual"`, 6rem up to clear the composer.

Trap: a new action widens every toolbar (`left-[max(8.5rem,calc(100%-12.5rem))]`); check admins' toolbars beside a full-width bubble at 1024, 1280 and 1440 px.

## Closing Profiles

Picking a profile on `/profiles` goes back to where the tab came from, else `/groups`; making a default or accepting a shared profile leaves the page open.

- [app.js](/assets/js/app.js) keeps the tab's last signed-in page outside `/profiles` in `sessionStorage["potok:profiles-return"]` (a page with no one signed in clears it). The `.CloseProfiles` hook ([profile_live/index.ex](/lib/potok_ide_web/live/profile_live/index.ex)) goes there on `profiles_close`.
- Not `history.back()`: `/profiles/new` and `/edit` `push_navigate` back to `/profiles`, so back lands on a form. With the Navigation API the hook `traverseTo`s the entry behind the Profiles pages; otherwise `location.replace`.

Trap: the Profiles pages are the only routes of the `:authenticated` live session, so every target is a full page load, and LiveView's `js().navigate(..., {replace: true})` then pushes (`Browser.redirect` sets `location.href`) instead of replacing.
