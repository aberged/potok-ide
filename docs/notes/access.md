# Access

Who may do what in a group, how members see it and how it changes: the access overview, "view as", the access history, invitations, leaving, inheriting members by roles, requests for roles, decisions of polls and elected admins, and the account emails. The rules themselves live in [access.ex](/lib/potok_ide/social/access.ex); the help page that explains them is `/pomoc/prava-pristupa` (the `strane` skill).

The shape everything here keeps: almost every rule is a pure function of an `%Access{}` and a `%Group{}`, and `Access.from_facts/2` builds an access for made-up roles. So the overview, the preview and the help's calculator ask the page's own predicates instead of copying them, and tests hold them together.

## Access overview

The tab `/groups/:id/access` ([access_tab.ex](/lib/potok_ide_web/live/group_live/show/access_tab.ex), [access_catalog.ex](/lib/potok_ide_web/live/group_live/show/access_catalog.ex), [access_overview.ex](/lib/potok_ide/social/access_overview.ex)): who may do what with messages, sub-groups, polls, files and the rest, for any combination of roles, and why (`Access.explain/2`).

- **Every member** sees it. Someone outside a public group sees only their own column and how one becomes a member or gets a role: no names and no counts of holders.
- Holders are counted by the sets of roles they hold, never named (`AccessOverview.role_sets/1` aggregates the keys before the join, so a group of 10,000 members stays cheap). Rules only, never content: a poll's rules and not its votes. One level of sub-groups (`children_limit/0`).
- [page_rules.ex](/lib/potok_ide_web/live/group_live/show/page_rules.ex) holds which tabs open for a viewer and what the composer takes, as pure functions with facts read lazily (`lazy_facts/1` for the page, `facts/1` once for the overview).
- **The members tab is for members only** (`PageRules.tab/4`); before, a public group's `/members` showed members and roles to anyone. It takes a `?role=` filter, served by the prefix of the unique `(group_id, profile_id, role_key)` index.
- `query_count_test.exs` bounds the access page's queries; none may be per member.

## View as

"Pogledaj grupu kao" ([access_preview.ex](/lib/potok_ide_web/live/group_live/show/access_preview.ex)): an admin opens the real group page as picked roles, someone outside or a blocked profile would see it (`?as=` with role keys, `everyone`, `outsider` or `blocked`). Only admins, because an admin already sees whatever any role sees, so the preview cannot show anything hidden from the one looking.

- **Nothing changes while it lasts.** `guard/3`, attached to every `handle_event`, lets through only the events in `@reading` (tabs, lists, searches, closing dialogs). Uploads never pass through events, so they are refused where they start (`presign_attachment`) and in the progress callbacks. The page writes no read marker, and an app shows only its name instead of running.
- It is set at mount and lasts as long as the page; links inside keep it. It ends when the viewer stops being an admin.
- Lists that belong to the viewer (the sub-groups list, unread counts, the column of groups) stay the admin's own; the banner says so. A guest's view is not a page here, because guests never mount `GroupLive.Show`: the overview describes it instead.

### Traps

- A new event that only reads must be added to `@reading`, or it does nothing in a preview. A new upload path or read marker bypasses the event guard: refuse it in a preview by itself.
- Two `stream(..., reset: true)` in one render (one at mount, one in `handle_params`) keep both batches: read URL params at mount so a tab loads once.
- An `attr` block followed by a new `defp` helper binds the attrs to the helper (`BadMapError` in `:maps.merge`): put helpers above a component's attrs.
- Killing a `LiveViewTest` page's pid kills the test, which is linked to it.
- In a query-count test build all data before opening any page: open pages refresh on broadcasts and their queries get counted.

## Access history

[access_history.ex](/lib/potok_ide/social/access_history.ex), table `group_access_changes` ([group_access_change.ex](/lib/potok_ide/social/group_access_change.ex), kinds in `@kinds`): who changed what of the access, so power has a name and an origin. Each change is written in the transaction that makes it, by the function that makes it, and only when something really changed (`AccessHistory.record!/4`).

- **Kept:** roles given and taken (by an admin, a poll's decision or an approved request), the statute (roles, permissions, how a role is had), a manifest copied or dropped, the settings that let people in, who sees an alternative description, the join rule, elections on and off, members admitted, removed, blocked, unblocked and gone of their own accord (`member_left`, with the names of the roles they held in `data`). `put_member_role/5` and `drop_member_roles/5` take who did it as `by` (`actor:`, `poll:`, `via:`).
- **Not kept:** what follows by itself (members coming into an inheriting sub-group) and invitations: they are membership, not power.
- **Readers:** every member; blocks only those who may lift them (`GroupAccessChange.block_kinds/0`, as they see the list of blocks); nobody outside. The name of an alternative description is told only to those who see it.
- `data` never holds anyone's name, so deleting a profile forgets them here too. Rows are kept for good.
- The actor filter (`history_actor`) resolves a profile only through `History.Feed.actor/2`, which asks the same reader rules as the list. A profile outside the group's readable history is answered as unknown, so an id cannot be used to discover a hidden profile.
- Serbian lines are in the present tense ("%{actor} daje profilu %{subject} ulogu"), like the app's other lines about people, which avoids gendered past forms.

### Traps

- A new kind is a new `Ecto.Enum` value in stored data: ship the value in one deploy and the code that writes it in the next, or a machine still running the old code meets a row it cannot load.
- The moduledoc of `AccessHistory` still says members leaving are not kept; `member_left` is (`Social.leave_group/2`).

## Invitations

### Expiry

A group invitation to a profile ([group_invitation.ex](/lib/potok_ide/social/group_invitation.ex)) lapses after 30 days (`valid_days/0`, `cutoff/1`, `expired?/2`). One tried after that is deleted on the spot (`{:error, :expired}`), and the hourly sweep (`AppFileSweeper`) calls `Social.delete_expired_invitations/0`, which deletes account invitations as old too.

### By email

[email_invitations.ex](/lib/potok_ide/social/email_invitations.ex): an invitation by email goes to the account behind the address, never to one of its profiles (`GroupAccountInvitation`).

- The inviter gets the same answer whether the address has an account, an account without a profile, or none: an address tells nothing of who is behind it. A new address gets an account and a sign-in link; any other account gets an email and a push. The person picks on Invitations which profile accepts, or makes a new one; only then does the inviter learn the profile. No direct conversation opens before that.
- `Social.invitation_refusal/2` runs first, before any account is opened or mail sent.
- Limits ([rate_limit.ex](/lib/potok_ide/rate_limit.ex)): `invitation_email` 50 an hour per inviting account, `invitation_address` 10 an hour per address, a limit of its own so that others' invitations never use up someone's sign-in links.
- Mail goes out through `in_background/1`, which carries the sender's Gettext locale into the task: work started with `Dispatch.run` or a task otherwise loses it. An invitation email follows the sender's language.
- An invitation to Potok alone (`invite_to_potok/4`, the `/accounts/register` page for a signed-in account) answers the same way for every address.
- Invitations bypass admission votes.

### The welcome from an email link

The link `/accounts/log-in/:token` of an account with no profile shows a card for the invitation and `ProfileLive.Components.welcome_dialog/1` (a username and a picture). The button creates the profile in the LiveView (`Social.create_profile_from_invitation/2`), accepts the oldest waiting account invitation, then posts to `/accounts/log-in?_action=welcome`, which redirects into the group (`log_in_account/4` with `return_to:`).

- Only the oldest invitation is accepted, as only the first one sent an email; the others wait on Invitations.
- The token is spent only by the button, so mail scanners that open links do not spend it.
- `/profiles` opens the same modal for a signed-in account with no profile, and `on_mount(:require_profile)` sends such an account there without the error flash.
- An invitation link of an unconfirmed account works for 7 days; an ordinary sign-in link for 15 minutes (`AccountToken`).

Trap: dot hook names are per module, and `.ProfilePicturePicker` is defined in `ProfileLive.Components`, so the modal must stay in that module.

### Asking for a sign-in link

The sign-in link is the default way in: the page at `/accounts/log-in` ([login.ex](/lib/potok_ide_web/live/account_live/login.ex)) posts the address as a plain form to `AccountSessionController.magic_link/2`: a LiveView event carries no client IP, and `magic_link_ip` and `magic_link_email` count it ([rate_limit.ex](/lib/potok_ide/rate_limit.ex)).

- Email and password are the alternative, at `/accounts/log-in/password` ([password_login.ex](/lib/potok_ide_web/live/account_live/password_login.ex)); a failed or refused password log in goes back there with the address in the flash. The old `/accounts/log-in/magic-link` stays as an alias of the sign-in link page, for emails already sent.
- The answer is the same for every address, with or without an account.
- The typed address is trimmed and, when no account has it exactly, looked up without regard to case (`Accounts.get_account_by_email/1`); the password log in finds the account the same way. People type their address by hand, and an address typed in another case used to send nothing.
- The state after sending rides in the flash `:magic_link_sent` (the address), not in the URL: `mount` reads it and shows the "check your email" card instead of the form. `Layouts.flash_group` draws only `:info` and `:error`, so this key is no toast.
- "Send me another link" posts the same form again; "Use another address" is a `phx-click` that puts the address back into the form, and its `href` reloads the page when scripts do not run.

### Accepting with another profile

An invitation to a unique profile may be accepted with another unique profile of the same account, or with a new one (`Social.accept_group_invitation_as/3`, `accept_as_refusal/3`, `invitation_profile_choices/2`, `create_profile_and_accept_invitation/3`; UI `InvitationLive.Components.accept_as_dialog/1` with hook `.AcceptAsDialog`, and `welcome_dialog/1` with `first={false}`).

- Invitee and acceptor are both `sharing: :unique` (the field, not `Identity.really_shared?`) and held by the same account; the acceptor is a `:person`, not a member and not blocked. Blocks are checked at accepting, not only at inviting.
- **The invitation moves to the profile that came in:** `GroupInvitation.accept_changeset/2` rewrites `invitee_id` together with `accepted_at` in one update (the index of pending invitations is partial). The inviter's Sent list and the acceptance push name that profile, and the chooser warns that the inviter will see which profile accepted: it links the two profiles for them.
- That profile becomes current and the group opens. It is offered only on the invited profile's card on Invitations. Accepting drops the joiner's other pending invitations to the group. Not in the access history.

## Leaving a group

`Social.leave_group/2` under `leave_refusal/2` (menu item `#group-leave` with `data-confirm`, event `group_leave`): the member's roles go, and so do its places in the sub-groups that inherit it, its read marker and what it scheduled there.

- No leaving the root, a direct conversation or a thread. A member held through the parent leaves there; an app's process goes with its app; the last admin stays.
- An admin of a group that elects its admins may leave, which resigns the role.
- Kept in the access history as `member_left`.

## Inheriting members by roles

`groups.inherit_role_keys` (`text[]`) narrows "Nasleđuje članove" to the parent's members who hold one of the picked roles there ([member_inheritance.ex](/lib/potok_ide/social/member_inheritance.ex)).

- Members who fit bring **all** their parent roles. Parent admins come only if Admin is picked. "everyone" in a pick means everyone and is normalized to `[]` (`Group` `normalize_role_keys/1`).
- Narrowing the pick, or losing the role in the parent, sends inherited members away; direct members stay. The editor who changed it stays too: their rows turn direct. A direct member who does not fit keeps the membership but gets no parent roles.
- Deleting a picked role, or reverting the parent's manifest, takes it out of the pick (`MemberInheritance.forget_roles/3`). A pick left empty stops inheriting as switching off does (nobody falls out); it never widens to everyone.
- It can be set on the edit tab, the create tab, the preset dialog, the App API (`inheritRoleKeys` in potok_app_sdk.js) and the drawn process step that makes a sub-group (`inherit_roles`). A step whose roles are gone at run time drops them; with none left it does not inherit.
- Narrowing can leave a sub-group without an admin: only the editor is kept.

### Traps

- `Access.inherited_by_profile/2`, not the `inherited` flag, decides "inherited" for the badge and the removal guards, so it must apply the pick.
- Syncing with an empty pick runs the old statements unchanged (the thread hot path); filtered ones take an extra `::text[]` parameter.
- The app repositories keep their own copies of the SDK's TypeScript types (`potok.ts`, `potok-dev.ts`); a new SDK option does not reach them by itself.

## Requests for roles and admission

[group_requests.ex](/lib/potok_ide/social/group_requests.ex): someone asks to join with the roles they want and a note; members ask for roles too. The ask and decide dialogs ([request_dialogs.ex](/lib/potok_ide_web/live/group_live/show/request_dialogs.ex)) are shared by the group page and `/requests`.

- **How a role is had is the statute's, per role:** `group_roles.request_mode` (`closed`, `approve`, `choose`, `vote`) with its `request_poll`. **Admission is the group's:** `groups.join_mode` (`approve`, `choose`, `vote`) with its `join_poll`. Nobody fits either to the case, and whoever asks reads the rule before sending.
- **Deciders:** admins and holders of `manage_join_requests` ("Upravljanje zahtevima"); no separate permission.
- **A vote's rules come from the statute** ([request_poll.ex](/lib/potok_ide/social/request_poll.ex)), not from whoever raises it. The poll is raised in the name of the one who asked, by the group's rule rather than their rights (`Polls.create_poll_for_request/3`), and is never deletable (`polls.from_request`). Admission is carried out by the poll's `admit` decision, a role by `grant`.
- Admission takes the asked roles along: those given are given in the same transaction, those to vote on get their polls, the rest wait as the new member's `GroupRoleRequest`. Every part leaves a `GroupRequestDecision`, which the one who asked reads too.
- Admin is given on request only by an admin, and in a group that elects its admins only by a vote (`mode/2`).
- Whoever was refused or not carried waits 7 days (`wait_days/0`); `RateLimit` `:group_request` allows 10 requests an hour per account, as each vote is a message in the group's chat. No withdrawal once a vote runs.
- **Who hears of a request:** `Notifications.request_received/5` goes to whoever decides — the profiles `Access.profile_ids_with_permission(group, :manage_join_requests)` gives, the same set the badge broadcasts to (`Social.broadcast_group_join_request_updates_for_group/1`), minus the one who asked — as soon as something waits for them. Kind `request`, tag `group-<id>-request-asked` (one per group, so the newest request replaces the one before), `/requests`, a week. It is personal like a decision, so a muted group does not stop it. A `:vote` rule raises its poll at once instead, and the poll's message is the push; a role left only for a vote does the same. The one who asked gets the decision and the vote's end (`request_decided/3`, `request_vote_ended/2`).
- Requests are taken by public groups from outsiders, and not at the root, in a direct conversation or a thread.
- In `join_mode: vote` an older waiting request still needs a way out, so `admission_choices/1` gives `[:vote]`.

### Who votes

`polls.unique_votes` (`yes`, `no`) and `polls.shared_votes` (`as_one`, `each_holder`, `no`) say whether unique profiles vote (one vote per account) and how a shared profile does (as one, each holder separately, or not), worked out by `Identity.voter/5` and `counted_voters/5`. Only members with `vote_polls` and a role on the poll's list vote, not "the whole group". A ballot cast by one holder of a shared profile is marked `by_holder`.

### Traps

- The ballot column is `by_holder`, not `each_holder`, for the domain map's sake (see the `strane` skill).
- `varchar[]` columns need `::text[]` for `<@` and `&&`.
- The join rule's fields sit in the access card, inside the group's form, so they use the HTML `form` attribute instead of a nested form (`RequestRules`).

## Decisions of polls and elected admins

A poll can change roles ([effects.ex](/lib/potok_ide/polls/effects.ex)): `Poll.effect` is `grant`, `revoke`, `elect`, `end_elections` or `admit`, with `effect_role_key`, `effect_profile_id` and `effect_replace`. The effect is on the poll, so voters read "if it passes, X gets role Y" before voting.

- It is carried out in the transaction that closes the poll and never stops the closing: what came of it goes to `effect_status`. Polls past their deadline close together in one transaction (`Polls.Deadlines`), so each decision runs in a savepoint of its own. A group never loses its last admin this way either.
- **The power comes from the decision:** a role a decision gave keeps its poll (`GroupMemberRole.poll_id`), and a process that raises such a poll holds no more than "everyone".
- **Who proposes** (`may_propose?/3`, `available/2`): in a group that elects its admins, anyone who may start a poll; elsewhere only an admin, who hands the decision to the group. Never at the root, in a direct conversation or a thread.
- **Such a poll is binding:** quorum and deadline are required, its answers are fixed, it closes only at its deadline (`:effect_poll`), it is never reopened, and once it has a vote or has ended neither it nor its message can be deleted (`Polls.decision?/1`).
- **Elected admins** (`groups.elects_admins`, `Social.set_elects_admins/3`): only an admin turns it on. The admins it has stay for the time being, until an election that replaces the holders (`effect_replace`, which "Raspiši izbore" sets) or a decision takes the role. Turning it off takes a decision (`end_elections`), or elected admins could keep their places by switching it off. While on, Admin is never given or taken by hand (`:elected_role`), an admin cannot be removed from the group (`:elected_admin`), and Admin is had on request only by a vote. There are no terms of office.
- The process step "Glasanje" (`pollTask`) raises such a poll (grant or revoke) and goes on by its outcome through an inserted condition `<poll id>.passed` (`GraphEdit.poll_condition/1`); its results are `outcome`, `passed`, `winner`, `voters`, `eligible`, `applied`. The poll names the run (`process_instance_id`), and closing it wakes the run. See [processes](processes.md).

### Traps

- Granting a role the member already holds through the parent hit the inherited row: the upsert's `where: not r.inherited` touched no row and Ecto raised a stale error. Decisions check `not_held_through_parent/3` first (`{:error, :inherited_role}`).
- A form for a decision not yet complete must keep its kind in the changeset (`put_change(:effect, kind)`), or the form forgets what was picked.
- A check written `x IN (...) AND y IS NOT NULL` fails for a NULL `x`: write `x IS NULL OR (...)`.
- A helper put between two clauses of one function breaks `--warnings-as-errors`.

## Account emails

The look is in `PotokIdeWeb.EmailComponents`, the copy in `PotokIdeWeb.AccountEmails` (both in [lib/potok_ide_web/emails/](/lib/potok_ide_web/emails/account_emails.ex)); `AccountNotifier` only delivers them. Each returns a subject with an HTML and a plain-text body in the current Gettext locale.

- The voice is "ti", like the landing page, in gender-neutral sentences. Serbian is the reference copy.
- Gmail cannot show SVG, so the mark is a PNG, `priv/static/images/email/mark.png` (102 px, transparent), rendered from the path of `Layouts.mark/1`. Render it again whenever the mark changes.
