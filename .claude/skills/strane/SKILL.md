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

### Rules and traps per page

**Translations, all pages.**
- Never "fix" the Serbian copy on your own. Point out a problem (a pronoun that
  no longer agrees) and offer a change.
- Legal texts (terms, privacy policy) stay formal "vi". Plural address stays
  plural ("vas dvoje").
- Where "ti" would need a gendered past participle ("prijavljen si"), rephrase
  neutrally ("Odjava je uspela.").
- In Cyrillic the name is Поток. The logo stays Latin.
- The privacy policy is edited in `priv/static/PRIVACY_POLICY.sr.md`, and the
  task writes the `.sr_Cyrl.md`. `PageController` reads all three files at
  compile time, so the Cyrillic file must exist before anything compiles.
- A commit that only moves lines leaves `.po` references stale, and
  `gettext.extract --check-up-to-date` fails on that alone. `--merge` fixes it.
- After new copy, read the generated Cyrillic vocabulary. "Push" came out as
  "Пусх" and no check caught it.

**Landing.**
- The landing and the three log-in LiveViews use `Layouts.guest`,
  `Layouts.guest_card` and `Layouts.mark` instead of `Layouts.app`. That is a
  deliberate exception. Styles are the `.lp-*` rules under `.landing`.
- `#landing-join` must stay, because `Layouts.guest_card` links to it.
- `#landing-domain` is the last section, so the page ends on the domain link.
  A test pins the order.
- The hero lead's msgid is also the default `meta description` and
  `og:description` in `layouts.ex`. A new lead changes how shared links look.
- The bottom button leads to log-in. Registration needs a signed-in account,
  so a guest would only get an error.

**Domain map.**
- `/domain` is a controller page, so a visitor holds no LiveView process.
  `PotokIde.DomainMap` reads Ecto reflection and the Postgres catalog at
  runtime and caches it until restart.
- The page describes attributes and never names them: `DomainCopy.map/1`
  turns columns, indexes and checks into words on the server, and a test fails
  when a raw name shows up. The only code it shows is what visitors see as it
  is: the roles `admin` and `everyone`.
- Its words: the account is the identity, a profile is its face, and a group
  holds "vrednosti" (`Value`: messages and app data alike). On the map the node
  is "Vrednost", while the app's screens say "poruka" for a chat item. The app
  says "uloge" and "tagovi", never "role" or "oznake". Serbian avoids foreign
  words the transliteration would mangle ("razgovor", "veb").
- Links inside texts are written `<Value>tekst</Value>`, and the task leaves
  them alone.
- The apps section says only members read and save values. `list_values` and
  the push in `announce_new_data_value` are the only two ways a value reaches a
  viewer, so a new way must keep that rule or the page is wrong.
- A column named like an enum value reads as that value on the page (the ballot
  column is `by_holder`, not `each_holder`, for that reason).
- The page leaves out any check whose definition holds `= ANY (` (an `IN`
  list): spell modes out with `OR` when a check should show.
- Key column labels must fit 27 characters in every language
  (`domain_copy_test.exs`).
- Reworded msgids come back fuzzy from a merge (see AGENTS.md). While a new
  `domain_map.*` is uncommitted, delete those files before extracting.

**The three guides.**
- The pages in Potok are the only source. Edit the templates, never generate
  them again from anything.
- The permission calculator ([help_access.js](assets/js/help_access.js)) holds
  no rule: the server works out every case with `Access.from_facts/2`, and the
  script only looks it up.
- HEEx counts braces inside `{...}` even in a string, so a label like
  `"roles: {organize: [admin],"` breaks the template. Write it as `<%= "..." %>`.
- A diagram label that holds code takes the code as a binding (`%{c1}`), or
  `mix potok.sr_cyrl` spells it in Cyrillic.
- `LazyHTML.text/1` joins neighbouring elements with nothing between them.
  Strip tags to spaces before checking words.
- The app's write window is 3600 s in test config. A :4010 server shows
  "30 / 3600 s" where production shows "30 / 10 s".

**Help.**
- `priv/static/HELP.*.md` and `priv/static/help/<slug>.*.md` become HTML at
  compile time: `HelpMarkdown` walks Earmark's AST with a tag allowlist and
  raises on raw HTML, and `HelpDoc` keeps the result.
- Headings are written `## X {:#id}`. Pictures are written
  `![caption](name)`, sized from `priv/static/images/help/manifest.json`.
- No sanitizer runs, on purpose: `HtmlSanitizeEx.html5` strips
  `figure`/`figcaption`/`loading`.
- `sw.js` does not cache `/images/help/`, because their number would push
  `offline.html` out of the cache.

**/stack.**
- `mix potok.sync_reminder` does not name `/stack` on purpose: nearly every
  change would fire it, and the page rarely follows one.
  [stack_copy_test.exs](test/potok_ide_web/stack_copy_test.exs) holds the
  claims a test can check.
- No benchmark numbers: they come from a laptop and would read as promises.
- Inflected names take a hyphen ("Elixir-u", "BEAM-u"), so `@kept` needs no
  suffixes.
- Words: "kanal" for a PubSub topic ("tema" reads as a color theme),
  "kompajler" (not "prevodilac", which clashes with translations),
  "nadzornik" for a supervisor.

**/origin.**
- `priv/static/ORIGIN.sr.md` is the owner's own text. `PageController` renders
  it at compile time with Earmark `escape: false`, so a `<span lang=en>` with an
  unquoted attribute survives (quotes would become typographic ones).
- English visitors get the Latin text with a note.
- Site names and `<span lang=en>...</span>` stay Latin in Cyrillic.
  Brand names (Viber, WhatsApp, ...) are respelled through `@words`.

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
