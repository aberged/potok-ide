---
name: strane
description: Keep the pages that describe Potok in step with a change - the landing page, the domain map, the help page and its three guides on how Potok works inside, and the stack page. Use when planning or finishing a change that makes one of them wrong or incomplete, when `mix potok.sync_reminder` names a page, or when their text has to be written in all three languages. Triggers — "strane", "landing", "mapa domena", "pomoc", "help page", "sync_reminder", "sr_cyrl", "prevod", "translations".
---

# The pages that describe Potok

`/` (for guests), `/domain` (the map of the domain), `/pomoc` (the help, with a
tutorial per example organization), the three guides under it on how Potok
works inside, and `/stack`. **They are part of every change that makes them
wrong**, in the same commit, in every language. See "Landing page, domain map
and help" in [AGENTS.md](AGENTS.md) for the rule; this is the order of
work.

## 1. Ask what the change touched

```sh
mix potok.sync_reminder            # reads the changed files from git
mix potok.sync_reminder lib/potok_ide/social.ex
```

It names each page the change left untouched — each of the three guides when the
code it was drawn from changed (`watch` in `HelpGuides`) and its template did
not. It never fails and it cannot judge, so the table below decides. While **planning**, write the short
"Landing / domain / help" section: what changes on which page, or "not affected"
and why.

## 2. Find the place

| What changed | Where | What a test sees |
|---|---|---|
| A feature users see: new, gone, working differently | `features/0` and `perks/0` in [page_html.ex](lib/potok_ide_web/controllers/page_html.ex), [home.html.heex](lib/potok_ide_web/controllers/page_html/home.html.heex) | the count of features and perks ([page_controller_test.exs](test/potok_ide_web/controllers/page_controller_test.exs)) |
| A number on the landing (permissions, file limits) | same place | a test fails until the numbers agree |
| A schema, column, check or key | [domain_map.ex](lib/potok_ide/domain_map.ex), [domain_copy.ex](lib/potok_ide_web/domain_copy.ex); a new entity also needs a place in [domain_map.js](assets/js/domain_map.js) | [domain_map_test.exs](test/potok_ide/domain_map_test.exs) fails until done |
| A rule: who may do what, what deleting does, threads, inheritance, unread counts | `mechanisms/0` in `domain_copy.ex` | nothing — read it yourself |
| The core words: group, value, thread | `core_labels/0` in `domain_copy.ex`, `#landing-domain` | no |
| What apps can do: the App API, `potok_app_sdk.js` | `apps/0` in `domain_copy.ex` | no |
| What apps and processes can do and where they stop | `/pomoc/procesi-i-aplikacije`: [help_processes_apps.html.heex](lib/potok_ide_web/controllers/page_html/help_processes_apps.html.heex) and `step_names/0`, `facts/0` in [help_guides.ex](lib/potok_ide_web/help_guides.ex) | the steps and the App API must agree with the code ([help_guides_test.exs](test/potok_ide_web/help_guides_test.exs)); the arrows and sentences, no |
| How an app runs: its frame, the SDK, the `GroupAppFrame` hook, `AppApi`, `AppData`, `AppValues`, a collection's rules, a limit the server keeps | `/pomoc/arhitektura-aplikacije`: [help_app_architecture.html.heex](lib/potok_ide_web/controllers/page_html/help_app_architecture.html.heex), `api/0` and `limits/0` in `help_guides.ex`. Also the `potok-vite` template and the example app `potok-mleko`, in their own repositories | every SDK method must be placed in a family, and the limits are read from the code; the diagrams and the two other repositories, no |
| Who may do what and how it is worked out: `Access`, roles, manifests, inheriting members, blocks, threads, direct conversations | `/pomoc/prava-pristupa`: the three diagrams, "who changes what" and the special cases in [help_access.html.heex](lib/potok_ide_web/controllers/page_html/help_access.html.heex) | the calculator asks `Access` itself (`calc/0`), so only the words around it can go wrong |
| A screen users see: a button, a label, a tab, a step that moved | [priv/static/HELP.sr.md](priv/static/HELP.sr.md) and [priv/static/help/](priv/static/help/)`<slug>.sr.md`, then the pictures | [help_doc_test.exs](test/potok_ide_web/help_doc_test.exs) keeps the three languages and the pictures in step, not the words |
| How the app is built: a dependency, a daisyUI part taken up or dropped | `tools/0` in [stack_copy.ex](lib/potok_ide_web/stack_copy.ex) (`/stack`) | a few; the reminder does not name this page |

Usually not affected: fixes that restore what the pages already say, styling,
refactors, tests, operations. [docs/potok-landing.html](docs/potok-landing.html)
is the user's own page and the app does not read it — leave it.

## 3. Write it in all three languages

`sr` is the reference: **compose the sentence in Serbian first**, then make the
English say the same thing.

- **Gettext text** (`domain_map` for the map, `help_guides` for the three
  guides, `stack` for `/stack`, `default` for the rest): the msgid in the
  template or module is the English, so write it there, then
  `mix gettext.extract --merge`, then fill the `msgstr` in
  `priv/gettext/sr/LC_MESSAGES/<domain>.po`, then `mix potok.sr_cyrl`.
- **The help texts** (`priv/static/HELP.sr.md`, `priv/static/help/<slug>.sr.md`):
  edit `sr`, then the `.en.md`, then `mix potok.sr_cyrl`.
- `sr_Cyrl` is **output**. Hand edits there are lost and a test fails when it is
  out of step with `sr`.
- A name from the code stays in Latin: `` `Access` `` in a sentence, a binding
  in a diagram's label. The transliteration keeps what the `@kept` regex in
  [potok.sr_cyrl.ex](lib/mix/tasks/potok.sr_cyrl.ex) lists — a new
  brand or technical word may have to be added there.
- The voice: "ti" in Serbian, to everyone, log-in pages included. The landing
  copy is the user's own wording — keep it and write new sentences in the same
  voice.

## 4. Pictures

A screen that moved makes its pictures wrong. That is `/slike` — do it in the
same change.

## 5. Finish

```sh
mix test test/potok_ide/domain_map_test.exs test/potok_ide_web/help_doc_test.exs \
         test/potok_ide_web/help_guides_test.exs \
         test/potok_ide_web/controllers/page_controller_test.exs \
         test/mix/tasks/potok_sr_cyrl_test.exs
mix potok.sync_reminder
```

Then say plainly in the final message what was updated on which page, or that a
page the reminder named needs nothing and why. The mechanisms, the diagram
arrows and the words around the calculator no test reads: if you changed what
they describe, read them.
