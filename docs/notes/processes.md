# Processes

Processes that a group's editors draw in Potok on the collections of the group's apps: typed graphs, entities, forms, calls across the tree of groups, and polls. The engine is in [lib/potok_ide/processes/](/lib/potok_ide/processes/), the drawings in [drawn_processes.ex](/lib/potok_ide/social/drawn_processes.ex), the screens in `ProcessEditor`, `ProcessesTab`, `ProcessForm` and `EntityFields` under [show/](/lib/potok_ide_web/live/group_live/show/). An app's own process (the rule `process` in its config) and the calls apps make are in the README ("Processes"). The module docs of `Graph`, `Engine`, `Scope` and `Types` describe each element; this note keeps the rules across them and the traps.

## Two languages of a graph

A graph without a version speaks the first language (`Processes.Legacy`): fields as `{{naslov}}` and one-field conditions. A drawn process speaks today's (`"v" => 2`): expressions (`Expr`) over the names `Scope` gives, typed by `Types`, checked on save by `Check` ([graph.ex](/lib/potok_ide/processes/graph.ex)).

- A graph that is kept is never rewritten. An app's own process and every run that started before today's language keep the first one to their end. The editor turns an old drawing into today's language as it opens it (`Graph.upgrade/1` in `ProcessEditorState`), and `GraphEdit` draws only in today's.
- In today's language `-` is always minus, so ids are names: `call_1`, not `call-1`. The upgrade rewrites `-` to `_` and returns the map of old ids to new.
- Keywords are English and reserved as step ids: `group and or not true false empty` (`Scope.reserved/0`). Attribute names also may not be `from signal outcome author` (`Types.reserved/0`).
- A graph carries what it was saved with: `entry` (the type that starts it), `types` (the entities it uses) and `fields` (the group fields' types), all written by `Check`. A run therefore reads its names the same way long after the drawing or the entities changed. A drawing that has fallen out of step is "stale" (`DrawnProcesses.stale?/2`): it runs on as it was saved, and its editors are told to look it over.

## Entities, variables and types

Entities are defined per group ([group_entities.ex](/lib/potok_ide/processes/group_entities.ex)) and used by the group's drawn processes as typed data: what starts a run, what a form asks, what a signal or a call carries, what a run keeps in variables.

- The types and how values are kept are in the docs of `Types`. A group has at most 50 entities, nested at most 4 deep and never in a circle.
- An entity also takes anything that holds each of its attributes (`Types.fits?/3`), so what set a run going, or a caller's own entity, can be handed to a process that expects a different entity with the same attributes.
- Group fields (`group.<name>`, `GroupFields`) have scalar types declared on the Processes tab. A graph saved before fields had types reads them as any.

## Calls, public processes and what comes back

A `callActivity` starts another drawn process and may wait for it (`Engine`, `Reach` in [reach.ex](/lib/potok_ide/processes/reach.ex)).

- A process that others call is private (its own group only) or public (`app_processes.is_public`). A public process is callable from the groups above and below its group, never from the branches beside it. Groups are walked upwards only, because a tree may be wide.
- The root is an ancestor of every group. So a public process of the root is callable everywhere, and the root's editors are offered every public process, capped at 200 (`Reach`).
- The Public switch is on the start step's panel (`#process-trigger-public`) and is saved with the drawing. Callers do not keep a public process from being deleted or made private: their calls then fail, and their drawings turn stale.
- A run started across groups gets what the call hands over and nothing else: no subject, nobody who set it off, because the caller's value and people are no part of that group.
- What comes back: a process with a return entity (`return_entity_id`; the graph's `returns`, filled by each end's `values`) hands that entity, up to 16 KB, to a caller in any group. Without one, a caller in the same group gets the end's outcome with the fields and results (up to 8 KB), and a caller in another group gets only the outcome. The outcome is the end's label, or its id when it has none, so name the ends a caller branches on.
- Calls nest at most 3 deep. A callee that fails at run time leaves its caller waiting, as any failed callee does, until an editor retries it. Only a cancelled or vanished callee fails the caller (`call_cancelled`).
- Signals stay inside the group, except where the receiving wait or start opts in to the groups above and below (`related`, `AppProcess.hears_related`).

## The form step

A `formTask` stops a run until a person fills in the entity it names: whoever started the run (`by` `starter`, the default) or someone holding a role. What was filled in is read as `form_1.<attribute>` and `form_1.author`. The step may say something first (`intro`) and start with values in some attributes (`values`), worked out when the form is shown (`Engine.form_view/1`); the person may change them.

- The dialog opens by itself only for the starter, and only as an answer to their own step: a message they wrote, a Start they pressed, a form before this one ([process_form.ex](/lib/potok_ide_web/live/group_live/show/process_form.ex)). Any other form waits on the Processes tab under "Waiting for you". A form never asks a role by popping up.
- A run nobody started (on a schedule) cannot ask its starter: it fails with `no_starter`.
- Forms and the Start dialog share `EntityFields` ([entity_fields.ex](/lib/potok_ide_web/live/group_live/show/entity_fields.ex)): an entity inside another is a framed group, a list is a row per item. Inputs are named by path (`answers[stavke][0][naziv]`). `required` goes on top-level inputs only, because an empty extra list item would block the browser's submit; empty items are dropped on the server (`EntityFields.value/3`).
- Forms never push. A push goes out only from a drawn `push` step, to a role.

## What waits for you

A run waiting on a step a person finishes keeps whom it asks in columns, `asks_role` and `asks_profile_id`, so the counts read columns instead of the graph. Measured on 50,000 waiting runs: about 3 ms by the columns, against about 180 ms through the jsonb.

- The two columns mean something only while `status = 'waiting'`. Every entry into a wait rewrites both, and nothing clears them, so read them together with the status. When a run moves, the engine tells the old pair as `asks` too, so those it stopped asking count again. It also broadcasts `{:profile_waiting_updated, id}` to the profiles asked (`Processes.asked_profile_ids/2`: the starter, or a role's people up to 500; beyond that, pages learn it on their next load).
- One statement answers "what waits for this profile in all its groups": `Processes.waiting_sql/1`, used by `Social.nav_counts/2` and `Processes.waiting_by_group/1` ([processes.ex](/lib/potok_ide/processes.ex)). The hand in the top bar counts join requests and waiting tasks in one number (`pending_group_join_requests_count`). The Requests page has a Processes section, and its rows link to `/groups/:id/processes?form=<run>`, which opens the dialog.
- The group page skips `Social.waiting_overview/1` when the hand shows 0, which keeps the root page within `@max_root_page_queries` in [query_count_test.exs](/test/potok_ide_web/live/group_live/query_count_test.exs).

Traps:
- `waiting_sql/1` matches roles straight from `group_member_roles` (or `everyone`) and skips the manifest filter `Access` applies. A role assignment the group's manifest no longer honours can count in the hand while the group page shows nothing.

## A decision asked for by an app

`completeTask` of the App API decides nothing by itself ([app_decision.ex](/lib/potok_ide_web/live/group_live/show/app_decision.ex)). An app runs for every viewer, and a decision is final, stands in the run's log under the person's name and sets off what follows. So Potok's dialog shows the process, what was sent (open from the start, as the app may have shown something else), the outcome and the comment, and the person confirms. This holds for the app's own processes too: whoever writes the app's code need not hold the role that decides.

- `Processes.decision/7` asks whether the person could decide now (`Engine.may_complete/4`, the same checks `complete_task/5` makes) before the dialog opens. Confirming goes through `Processes.complete_task/8`, which checks again, so a role lost in the meantime decides nothing.
- The server answers the call at once with `needs_confirmation` and a `ref`. The hook keeps it from the app and waits for `app_decision_done` with that `ref`. A lost connection answers `disconnected`, since the dialog went with the old page. A page that still runs an older script hands the app `needs_confirmation` with its `message`.
- One question at a time (`busy`): otherwise a second call could change the outcome under a finger about to press. For the same reason the dialog takes no confirmation in its first 700 ms, as the app chooses when it opens.
- When someone else decides while the dialog is open, `AppDecision.moved/2` closes it.

## Polls in processes

A `pollTask` puts a question to the group's vote and waits for it to end ([engine.ex](/lib/potok_ide/processes/engine.ex)).

- After a poll that only asks (`effect` `none`), the editor's first condition is `poll_1.winner = "<first answer>"` (`GraphEdit.poll_condition/1`). Such a poll has "passed" whichever answer won, "No" included. `passed` keeps that meaning at run time, and saved drawings are not migrated. A decision that grants or revokes a role starts with `poll_1.passed`.
- A poll deleted before its end fails the run waiting for it (`poll_gone`, `Engine.poll_deleted/1`). `Engine.fail_orphaned_polls/1`, run by the hourly `AppFileSweeper`, catches any other way a poll disappears.
- Cancelling a run, or switching its process off, ends a plain poll. A decision on a role goes on to its deadline: voters counted on it, and an editor must not take a vote back by stopping the process.
- `Engine.poll_closed/2` wakes a run only while it still waits at a poll. Otherwise a poll that is reopened and closed again wakes a run that has moved on to wait for something else.

## Limits

- At most 25 elements in a row without waiting and 5,000 in a run's life (`loop`, `too_many_steps`). After 100 elements a pass gives way to other runs.
- Only the steps that write outside the run (a message, a sub-group, a push, a group field, a signal, a call) count toward the 60 a minute one process may take (`RateLimit`, `:process_step`); the rest waits for the minute to turn.
- At most 10 drawn processes per app and 30 variables per graph. Variables and results together hold at most 64 KB, and a `loop` reads at most 200 items.
- Every failure reason the engine can write needs its words in `failure_reason/1` in [processes_tab.ex](/lib/potok_ide_web/live/group_live/show/processes_tab.ex); an unknown one shows only "an error".

## Traps

- Help pictures of process screens come from [help_shots/world.exs](/help_shots/world.exs), which must draw its processes with `"v" => 2`, or the pictures show the upgrade banner.
- In help texts and translations, a `{` whose next `}` comes after ordinary words (as in "between `{{` and `}}`") fails `potok_sr_cyrl_test` ("have the interpolations of sr"). The test reads everything between them as one interpolation, while `sr_Cyrl` turns the words into Cyrillic. Write "u duplim vitičastim zagradama" in prose and keep code in backticks. Words that must stay Latin inside a gettext string (`and`, `or`, `not`) go in as `%{...}` interpolations.
- A short msgid gets shared by accident: "What it starts with" was already a variable's initial value, so the form's prefill is "Already filled in". After every `.po` script, check the diff of the `msgstr` lines; a new msgid can also fuzzy-match an old one ("Remove" took "Ukloni fajl").
- A text shown with `whitespace-pre-line` must sit on one line in the template (`phx-no-format`), or the template's own line breaks show.
- In tests the database sandbox drops a connection that waits longer than twice `queue_target`, so [config/test.exs](/config/test.exs) sets `queue_target: 5_000`. The app write bucket refills over an hour there (`:app_write_window_ms`), so tests can reach the limit.
