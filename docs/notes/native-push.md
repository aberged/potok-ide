# Native apps and push

The Capacitor apps ([assets/android](/assets/android), [assets/ios](/assets/ios), [capacitor.config.ts](/assets/capacitor.config.ts)), what they add to the web app, and push notifications on every platform: the server's payloads, Android, iOS and the browser.

## How the apps ship

The app is a shell that loads the server (`server.url`). The server, [sw.js](/priv/static/sw.js) and [app.js](/assets/js/app.js) reach every installed version with a deploy; Java needs a Play release and Swift a TestFlight build. So a change that needs both sides goes to the server first and keeps older apps working: the FCM payload still carries `badge` because releases up to 1.0.4 draw their large icon from it.

- Android: [android-build-publish.yml](/.github/workflows/android-build-publish.yml) builds the signed bundle and sends it to a Play track. Each run's versionCode is 100 + the run number (`-PpotokVersionCode`); versionName stays in [build.gradle](/assets/android/app/build.gradle); "what's new" is in [assets/android/whatsnew](/assets/android/whatsnew).
- iOS: [ios-build-publish.yml](/.github/workflows/ios-build-publish.yml); `upload_to_testflight: false` makes a trial build. The project file is edited by hand for the Share and Notification Service extensions and the `InfoPlist.strings` localizations, so a trial build is the real check of such an edit.
- The iOS workflow pins `runs-on: macos-15` and `DEVELOPER_DIR` to Xcode 26.3. From April 2027 App Store Connect takes only builds made with the iOS 27 SDK (Xcode 27 or later). Switch both, then make a trial build before a real one; the two extensions are the likely breakers.
- [Info.plist](/assets/ios/App/App/Info.plist) has `ITSAppUsesNonExemptEncryption = false`, so TestFlight skips the export compliance question.
- The shell uses Capacitor **8.7.1** at least: older releases let a frame navigate to `/_capacitor_http_interceptor_` and load an arbitrary document at the app origin, with the app's cookies and native plugins. A server deploy does not replace the installed shell; both the Android and iOS builds must be rebuilt and shipped. `npm audit --omit=dev` must stay clean after a dependency change.
- Android keeps `allowBackup="false"` ([AndroidManifest.xml](/assets/android/app/src/main/AndroidManifest.xml)): the WebView's profile holds the session cookie, and an automatic or `adb` backup of it would hand the account to whoever restored it.

## Push payloads (server)

[PushNotifications](/lib/potok_ide/push_notifications.ex) builds a payload per language (`localized/1`, read back with `payload_for/2`), and [DeliverWorker](/lib/potok_ide/push_notifications/deliver_worker.ex) sends it through [WebPush](/lib/potok_ide/push_notifications/web_push.ex) or [FCM](/lib/potok_ide/push_notifications/fcm.ex).

- Both leave through `PushNotifications.request_fun/0`, in the options of `Req.post/1`: Web Push builds `:body` with `:headers`, FCM builds `:json` or `:form` with a bearer `:auth`. Its default is [Endpoint.request/1](/lib/potok_ide/push_notifications/endpoint.ex), so no push request goes to `Req` directly, and an option it does not read fails before a connection opens.
- It looks like a messaging app's notification: the title is the conversation ([Conversation](/lib/potok_ide/push_notifications/conversation.ex): the group; in a direct conversation the other person; a thread "Group › thread"), the body "name: text" (in a direct conversation the text alone). Chat text is `Value.excerpt/2`, never raw markdown.
- A chat payload ([social/notifications.ex](/lib/potok_ide/social/notifications.ex)) carries `kind`, `tag`, `url`, `group_id`, `icon`, `sender`, `sender_icon`, `direct`, `timestamp`, `expires_at`, `title`, `body`, `text`; others add `label` ("Request", "Report"). One tag per conversation (`group-<id>-chat`), so the newest message replaces the one before. A request that waits for a decider (`request_received/5`) is kind `request` (normal urgency), tag `group-<id>-request-asked`, leading to `/requests`.
- Pictures are PNG addresses that work without a session (`Avatars.group_badge_url/1`, `profile_badge_url/1`, signed), as the phone and the browser fetch them outside the page.
- `expires_at` sets how long a push service keeps a payload for an offline device (`ttl_for/1`), and a job that runs later sends nothing (`stale?/1`). Web Push gets `TTL`, an `Urgency` by kind (message, mention, reply, invitation and reminders are urgent) and a `Topic` from the tag.
- Android gets the payload as data alone, so the app draws every notification itself, also in the background. With a `notification` block, Firebase drew the background ones (no picture, no tag) and in the foreground the Capacitor plugin drew a second one.
- iOS gets an `apns` alert with `mutable-content: 1` (the extension adds the pictures), a `thread-id` per group and an `apns-collapse-id` from the tag.

## Android notifications

[PotokMessagingService](/assets/android/app/src/main/java/rs/potok/ide/PotokMessagingService.java) draws every notification.

- Messages, mentions and replies of one conversation share a tag and stack in one `MessagingStyle` notification, the newest six lines, each with its sender's picture. Android tells notifications apart by tag and id together, so a tagged one has a fixed id and the same tag replaces it.
- One channel per kind (`FCM.channel_for/1`: messages, mentions, calendar, polls, notices, invitations, apps), so each can be silenced or given its own sound in the phone's settings. [PushChannels](/lib/potok_ide_web/push_channels.ex) names them in the page's language in `<meta name="potok-push-channels">`, and app.js creates or renames them on every start. Android keeps a channel's importance once it exists; only its name and description follow.

## iOS notifications

The [NotificationService](/assets/ios/App/NotificationService/NotificationService.swift) extension adds the pictures before iOS shows a notification. A message, mention, reply or reaction becomes a communication notification (the sender's picture, and for a group its name and picture), which needs the `com.apple.developer.usernotifications.communication` entitlement ([App.entitlements](/assets/ios/App/App/App.entitlements)). Anything else gets its picture as an attachment. If the pictures do not come in time, the notification goes as it came.

## Web push

[sw.js](/priv/static/sw.js) shows `icon` as the large picture and always `badge-96.png`, Potok's white mark, which phones use as a mask in the status bar. Never put an avatar in `badge`: it shows as a monochrome blot. A message replaces the conversation's notification (same tag) and still rings (`renotify`).

## Clearing what was read

`PotokIdeWeb.PushClear` ([push_clear.ex](/lib/potok_ide_web/push_clear.ex)) pushes `push:clear` with a group and kinds when a page marks the chat read or shows the notices, and every other page of the profile does on `{:group_unread_counts_updated, ...}`. So a phone with Potok open clears what was read on the computer. [notification_tray.js](/assets/js/notification_tray.js) clears the browser's notifications by `data.group_id` and `data.kind`, Android's by tag prefix (`group-<id>-`), iOS's by the FCM data. iOS lists delivered notifications only after `register()` in that session, so app.js registers on start when allowed.

## Turning notifications on

[app.js](/assets/js/app.js):
- The app asks for the system permission by itself once, right after the first sign-in, with no card of Potok's before it (`autoEnableNativePush`, remembered in `potok:push-asked`), and saves the device on every start while it is allowed. A refusal is left alone. Android 13+ and iOS cannot turn notifications on without that dialog.
- "Disable" in the settings sets `potok:push-off`, and nothing turns notifications back on while it is there. `keepOldPushSwitch` (first thing in `NativePushManager.setUp`) reads the older form of that switch: the old `potok:push-locale` key with no `potok:push-token`.
- The browser asks only after a click in the settings; a permission given there is saved again on every page load (`syncWebPushSubscription`), so the account signed in now gets that browser's notifications.
- Log-out takes the device off the account: the log-out form carries `push_device` (from `potok:push-device`, the FCM token or web push endpoint), and `AccountSessionController.delete` deletes that subscription of that account. A form field rather than a cookie, because the privacy policy promises login cookies only.
- A device that presents an endpoint or a token another account had moves to the account that signed in (`Accounts.upsert_push_subscription/2`), as it does on a phone handed on or a shared tablet. The move is logged with the kind of device and a hash of its address (`key=<8 hex>`), never the endpoint, the token or either account: an operator sees that it happened, and the log never leads back to the device.

Trap: Firebase hands over a token by itself (`registration`, onNewToken) after a reinstall or cleared data, before anyone is asked. Never save a token without checking that the permission is granted; the global listener checks `checkPermissions()` first.

Trap: every test that sends a push replaces `request_fun`, so the default `Endpoint.request/1` is covered only by [endpoint_test.exs](/test/potok_ide/push_notifications/endpoint_test.exs). A new shape of push request — FCM's `:json`, `:form` and `:auth`, Web Push's `:body` and `:headers` — gets a test there, because the stubbed tests cannot fail when the default stops reading it.

## Share to Potok

Potok stands in the phone's share sheet and in the installed web app's. Text, links and files land on `/share` (`ShareLive`, [share_live.ex](/lib/potok_ide_web/live/share_live.ex)), which lists the groups to pick (`Social.list_share_target_groups/2`); the picked group's chat opens with `?share=` and the `ShareComposer` hook puts the content into the usual composer upload, so the size, count and permission checks are the composer's own. The content stays on the device until then ([share_inbox.js](/assets/js/share_inbox.js)).

It comes from three places:
- Android: [ShareInboxPlugin](/assets/android/app/src/main/java/rs/potok/ide/ShareInboxPlugin.java), with `SEND` and `SEND_MULTIPLE` filters in the manifest, copies shared files into the app's storage.
- iOS: the [ShareExtension](/assets/ios/App/ShareExtension/ShareViewController.swift) target and [ShareInboxPlugin.swift](/assets/ios/App/App/ShareInboxPlugin.swift), through the App Group `group.rs.potok.ide` (`POTOK_APP_GROUP`).
- The installed web app: `share_target` in [manifest.webmanifest](/priv/static/manifest.webmanifest); sw.js keeps the share in IndexedDB (`potok-share`). A post no service worker took goes to `POST /share-target` (`ShareTargetController`), text only.

Traps:
- A logged-out app looped `/share` → log in → `/share`. `openPendingNativeShare` runs only with `body[data-signed-in="true"]`; the first page after logging in opens it.
- Capacitor Android's `call.getLong` ignores numbers that org.json read as Integer: use `call.getData().optLong(...)`.

## GIFs from the Android keyboard (native side)

A keyboard offers GIFs and stickers only to a field that says it takes them, and a page cannot say that from HTML. [PotokWebView](/assets/android/app/src/main/java/rs/potok/ide/PotokWebView.java) says it for every field while [KeyboardContentPlugin](/assets/android/app/src/main/java/rs/potok/ide/KeyboardContentPlugin.java) listens, the way `AppCompatEditText` does, and hands the content to the web app. It replaces Capacitor's WebView through an overriding layout of the same name, [capacitor_bridge_layout_main.xml](/assets/android/app/src/main/res/layout/capacitor_bridge_layout_main.xml): compare it with Capacitor's after an upgrade. The web side, and why it checks the focused field, is in [chat](chat.md).

- The web app calls `start` while a composer is on the page and `stop` when it leaves, so keyboards behave as before everywhere else. A `start` while a field is focused takes effect through `restartInput`, which also drops the keyboard from its GIF panel to letters.
- Each file is copied into the cache first, as the keyboard's permission to read it ends with its request. Only other apps' content is taken: a `file://` URI or one of the app's own provider could make it post its private files.

Trap: release builds shorten resource paths (`res/fj.xml`). To see that the overriding layout won, find its path with `aapt dump --values resources`, then read it with `aapt dump xmltree`.

## App Store requirements in the code

- [Info.plist](/assets/ios/App/App/Info.plist) has purpose strings for the camera, microphone, location when in use and adding to the photo library, translated in `InfoPlist.strings` for `en`, `sr-Latn` and `sr` (iOS calls Cyrillic Serbian `sr`).
- [PrivacyInfo.xcprivacy](/assets/ios/App/App/PrivacyInfo.xcprivacy) declares the file timestamp reason `C617.1` (the share plugin) and the data collected for app functionality, linked to the person and not used for tracking. A new kind of data the app collects goes there too.
- The app targets iPhone and iPad (`TARGETED_DEVICE_FAMILY = "1,2"`).
- Content people write needs a way to report it and to block someone (App Review guideline 1.2). Reports go to the admins of the message's group (`ValueReports`, [value_reports.ex](/lib/potok_ide/social/value_reports.ex); the Requests page's reports tab, a push of kind `request`); a message in a thread goes to the admins of the group it hangs from, and a group with no admin hands it to the nearest group above with one. An admin may delete a reported message in a thread without a role there (`Social.moderate_value/2`). Direct conversations have no reports: a block closes them instead (`ProfileBlocks`, [profile_blocks.ex](/lib/potok_ide/social/profile_blocks.ex)): `Access` gives neither side any permission (`:closed`), what was written stays readable, and no new direct conversation opens (`{:error, :blocked}`). See [access](access.md) and [operators-security](operators-security.md) for reports that reach the system administrators.
- Logging in accepts the terms of use (`/terms`, `TERMS*.md`, `Layouts.terms_note` under the log-in cards and in the invitation's welcome dialog).

## WebView behaviour

- The long-press link menu opens on a touch `contextmenu` as well as on its own 500 ms timer ([longpress.js](/assets/js/longpress.js)). At the system's long press the Android WebView starts dragging the link and sends `contextmenu`, then `pointercancel`, which stopped the timer, so phones with a short touch-and-hold delay got no menu. Touch drags of links are blocked for the same reason. A mouse keeps the browser's own right-click menu.
- iOS: capacitor.config.ts does not turn off WKWebView's own link preview, which Capacitor leaves on by default, so the system's preview can show on a long press there.
- Capacitor sends a link to another host to the system browser and keeps Potok's host in the app (`Bridge.launchIntent` compares the scheme and host, not the port). The app registers no `DownloadListener`, so a file link that stays on Potok's host does nothing in the WebView.
- WebView 113 draws daisyUI's bubble tail as a square (no unprefixed `mask`): an old WebView, not a bug to fix.
