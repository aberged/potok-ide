---
name: istorija
description: The three duties a change owes the history of groups - sign the write, place every new column, say who may read it. Use when a migration adds a column or a table, when new code writes to a table the history follows, when a new kind of thing should show in a group's history, or when `HISTORY_STRICT=1 mix test` fails. Triggers — "istorija", "history", "Tracked", "signed", "actor", "HISTORY_STRICT", "trigger", "GroupChange", "istorija grupe".
---

# The history of a group

Triggers keep what changes in a group ([PotokIde.History](lib/potok_ide/history.ex),
[History.Tracked](lib/potok_ide/history/tracked.ex), migration
`AddHistoryTriggers`), so nothing is recorded by hand. What the code owes is
three things, and each one is forgotten in its own way.

## 1. Sign the write

Every write to a followed table goes through a signature — unsigned, the change
is still kept, but with no name on it:

```elixir
History.signed([actor: editor], fn -> Repo.update(changeset) end)
History.transaction([actor: editor, via: :refresh], fn -> ... end)   # fun or Multi
History.update(changeset, actor: editor)
History.delete(struct, [actor: editor], opts)
```

- `:actor` — a profile or its id. **nil says nobody did it** (a deadline, a
  decision), and then one of the rest has to say what did.
- `:via` — how: `:system`, `:refresh`, `:kind`, `:regrade`…
- `:count`, `:poll`, `:process`, `:restored` — of how many things, the poll
  that decided it, the run that did it, the change that was put back.
- A signature inside another adds to it, so a step of a process keeps its run
  whatever the functions it calls sign.

Check it, because `mix precommit` does not:

```sh
HISTORY_STRICT=1 mix test
```

Every unsigned write to a followed table fails there (tests that write straight
to the database aside).

## 2. Place every new column

A new column of a followed table is either kept or named as left out — a test
fails until it is one of them, exactly once:

- `kept` — its old values go into `History.GroupChange`.
- `marked` — the row only says that it changed (a picture).
- `left_out` — what Potok keeps for itself, whose the row is and what it hangs
  on, and anything that would give away more than the group's members see.

A column that is **kept or marked** also needs a migration that replaces the
table's trigger, because the trigger names its columns
(`AFTER UPDATE OF ...`, `CREATE OR REPLACE TRIGGER`): copy the shape from
`AddHistoryTriggers`, or from
[AddSubGroupMovedHistory](priv/repo/migrations/20261127235654_add_sub_group_moved_history.exs)
for a trigger of its own. A column that is **left out** needs nothing but its
place in `Tracked` (as `text_folded` on `groups`).

Never follow: votes, members, profiles, accounts. Never keep a secret or a
message's text — of messages, reactions and notices only the fact is kept.

```sh
mix test test/potok_ide/history/tracked_test.exs     # columns ↔ Tracked ↔ triggers
```

## 3. Say who may read it

A new kind of thing in the history gets its rule in
[History.Reader](lib/potok_ide/history/reader.ex) — each thing by the
rules it is seen by itself (a member, who sees an alternative description then
and now, who reads an app's collection, who edits the group) — and a leak test
beside the others in
[test/potok_ide/history/reading_test.exs](test/potok_ide/history/reading_test.exs):
an outsider, a member who should not see it, and the one who should.

## Finish

```sh
mix test test/potok_ide/history/
HISTORY_STRICT=1 mix test
```

Then say in the commit body what the history now keeps of the change, and what
it deliberately leaves out.
