defmodule PotokIdeWeb.PageHTML do
  @moduledoc """
  This module contains pages rendered by PageController.

  See the `page_html` directory for all templates available.
  """
  use PotokIdeWeb, :html

  alias PotokIdeWeb.DomainCopy
  alias PotokIdeWeb.GroupLive.Show.{Components, GroupDescriptionTab}
  alias PotokIdeWeb.GuestDescriptions
  alias PotokIdeWeb.HelpGuides
  alias PotokIdeWeb.StackCopy

  embed_templates "page_html/*"

  # A text of the domain map, with its code and its links to entities.
  attr :text, :string, required: true

  defp domain_text(assigns) do
    ~H"""
    <.domain_part :for={part <- DomainCopy.parts(@text)} part={part} />
    """
  end

  # On one line each: whitespace here would show between the parts of a sentence.
  attr :part, :any, required: true

  defp domain_part(%{part: {:text, text}} = assigns) do
    assigns = assign(assigns, :text, text)
    ~H"{@text}"
  end

  defp domain_part(%{part: {:code, name}} = assigns) do
    assigns = assign(assigns, :name, name)
    ~H"<code>{@name}</code>"
  end

  defp domain_part(%{part: {:entity, id, label}} = assigns) do
    assigns = assign(assigns, id: id, label: label)
    ~H|<button type="button" class="dm-ent" data-entity={@id}>{@label}</button>|
  end

  # What a description can do as an app. Plain words, like the rest of the
  # page: this is an overview, so it names no calls of the app API.
  defp domain_apps(assigns) do
    assigns = assign(assigns, :apps, DomainCopy.apps())

    ~H"""
    <section id="domain-apps" class="dm-apps">
      <h2 class="font-brand">{@apps.title}</h2>
      <p class="dm-apps-lead"><.domain_text text={@apps.lead} /></p>

      <ol id="domain-apps-flow" class="dm-flow">
        <%= for {step, link} <- @apps.flow do %>
          <li class="dm-flow-step">{step}</li>
          <li :if={link} class="dm-flow-link" aria-hidden="true">
            <span>{link}</span>
            <.icon name="hero-arrow-right" class="size-4" />
          </li>
        <% end %>
      </ol>

      <div id="domain-apps-capabilities" class="dm-capabilities">
        <article :for={capability <- @apps.capabilities}>
          <span class="lp-icon"><.icon name={capability.icon} class="size-5" /></span>
          <div>
            <h3>{capability.title}</h3>
            <p><.domain_text text={capability.text} /></p>
          </div>
        </article>
      </div>

      <h3 class="dm-limits-title">{@apps.limits_title}</h3>
      <ul id="domain-apps-limits" class="dm-limits">
        <li :for={limit <- @apps.limits}>{limit}</li>
      </ul>
    </section>
    """
  end

  attr :edges, :list, required: true
  attr :entities, :map, required: true

  defp domain_links(assigns) do
    ~H"""
    <ul class="dm-rows">
      <li :for={edge <- @edges} class="dm-row">
        <button type="button" class="dm-ent" data-entity={edge.from}>
          {@entities[edge.from].name}
        </button>
        <span class="dm-field">{Enum.join(edge.columns, " + ")}</span>
        <span>
          →
          <button type="button" class="dm-ent" data-entity={edge.to}>
            {@entities[edge.to].name}
          </button>
        </span>
      </li>
    </ul>
    """
  end

  defp blocking_keys(edges), do: Enum.filter(edges, &(&1[:rule] == :restrict))
  defp soft_links(edges), do: Enum.filter(edges, &(&1.kind == :soft))

  defp composite_keys(edges) do
    Enum.filter(edges, &(&1.kind == :key and length(&1.columns) > 1))
  end

  # The heart of the domain map, on the landing page: a group contains values,
  # and a value opens a thread, which is a group again.
  defp domain_loop(assigns) do
    assigns = assign(assigns, :words, DomainCopy.core_labels())

    ~H"""
    <svg viewBox="0 0 320 124" class="lp-domain-loop" aria-hidden="true">
      <defs>
        <marker
          id="lp-domain-arrow"
          markerUnits="userSpaceOnUse"
          markerWidth="10"
          markerHeight="10"
          refX="9"
          refY="5"
          orient="auto"
        >
          <path d="M0 .8L9 5L0 9.2z" />
        </marker>
      </defs>
      <rect x="2" y="39" width="96" height="46" rx="11" />
      <text x="50" y="67">{DomainCopy.entity_name("Group")}</text>
      <rect x="222" y="39" width="96" height="46" rx="11" />
      <text x="270" y="67">{DomainCopy.entity_name("Value")}</text>
      <path d="M99 51H221" marker-end="url(#lp-domain-arrow)" />
      <text x="160" y="41">{@words.contains}</text>
      <path d="M221 73H99" marker-end="url(#lp-domain-arrow)" />
      <text x="160" y="95">{@words.opens_thread}</text>
    </svg>
    """
  end

  @doc """
  The lead of the landing's section on where Potok comes from, and the
  description of the overview it leads to (`/origin`).
  """
  def origin_lead do
    gettext(
      "After November 1, 2024, the student and citizen movement in Serbia talked in Viber groups, spread the word on Instagram and gathered sign-ups with forms and spreadsheets. Potok grew out of an overview of those eighteen apps and services and of what they offer."
    )
  end

  # The centers of eighteen apps in a funnel (columns of 6, 5, 4 and 3), and
  # the streams that run out of its tip.
  @origin_apps for {x, ys} <- [
                     {12, [12, 32, 52, 72, 92, 112]},
                     {32, [22, 42, 62, 82, 102]},
                     {52, [32, 52, 72, 92]},
                     {72, [42, 62, 82]}
                   ],
                   y <- ys,
                   do: {x, y}

  @origin_streams [
    "M84 55C122 40 156 76 205 55",
    "M84 62C124 62 160 52 205 62",
    "M84 69C122 84 156 48 205 69"
  ]

  # Eighteen small apps that run together into one stream, next to the
  # landing's section on where Potok comes from.
  defp origin_springs(assigns) do
    assigns =
      assign(assigns, apps: Enum.with_index(@origin_apps), streams: @origin_streams)

    ~H"""
    <svg viewBox="0 0 320 124" class="lp-origin-springs" aria-hidden="true">
      <rect
        :for={{{x, y}, i} <- @apps}
        class="lp-origin-app"
        x={x - 5.5}
        y={y - 5.5}
        width="11"
        height="11"
        rx="3.5"
        style={"--i:#{i}"}
      />
      <path :for={d <- @streams} class="lp-flow" d={d} />
      <rect class="lp-origin-box" x="206" y="39" width="110" height="46" rx="11" />
      <text class="font-brand" x="261" y="68">potok</text>
    </svg>
    """
  end

  # The cards of the landing page's "what Potok can do" section.
  defp features do
    [
      %{
        id: "groups",
        icon: "hero-user-group",
        title: gettext("Groups and sub-groups"),
        text:
          gettext(
            "Branch out your groups as far as you need. Each one is public or private, a sub-group can inherit members and roles, all of them or only those with the roles you pick, and unread counts add up through the whole tree. You can react to a group just as you do to a message. You start a new group from a ready setup: chat, folder, feed, polls, form, map, ordering, budget, site, page, projects or flyers. It starts out with its kind's picture, which you can change. A group from deep in the tree can also stand among the sub-groups of another group, or at the very top, as a shortcut: a tap on it opens the group where it stands. You can then narrow the list of sub-groups by kind, to the groups you are in, to those you created, or to those you follow, and keep only those with something new for you. You can put a group on a map, with a pin you pick for it, and the group's kind stays in the pin's corner. The map of groups shows every group with a place that you can see, and you narrow it with the same filters, by time and by pin. A map in a group can also hold tens of thousands of places that an app brings in from a list, such as the rows of an open dataset: they stay on that map, and the map of groups leaves them out. You can also draw a group an area, like a local community's, and the map then shows what lies in it and which areas a place lies in. You can also give a group a route, such as a walk, a race or a bike path: draw it or bring it from a GPX, KML or GeoJSON file, and the map shows where it goes and which areas it passes through. A search finds a group even when you type its name without diacritics, in Latin or in Cyrillic. From a group's page, one tap shows it on its group's map when that group is a map, and otherwise on the map of groups. On a wide screen your groups stand beside the group's page as a tree, with a search, and on a phone a button in the group's header opens them; the ones you pin stay on top, on the home page too. You can follow a group you see even when you are not its member, and its notices then come to you apart from the messages, with their own counter. The groups you follow stay on the list and on the map of groups even while the other public groups are hidden."
          )
      },
      %{
        id: "chat",
        icon: "hero-chat-bubble-left-right",
        title: gettext("Chat"),
        text:
          gettext(
            "Replies with a quote, threads for longer conversations, reactions and @mentions of people or whole roles. Links get a preview, and you can edit a message too. Every message has its own link, which opens the chat right at it. In another chat, that link shows the message's author, text and first picture to whoever may read it. A link to a form shows the form's title and subtitle to whoever may open it. You can open the chat of a public group, so that those who are not members write there too. You can start a poll right in the chat, and everyone votes from there. A poll says whether unique profiles vote, and whether a shared profile votes once for all who hold it or each of them does. A line shows you where the unread messages begin, the list of groups shows each one's newest message, and a search finds messages, in threads too, even when you type without diacritics, in Latin or in Cyrillic. You can also schedule a message: you pick the time, and it goes out by itself. A message you start and leave waits for you as a draft, an edited one says so, and you can mute a group for a while or until you turn it back on, while mentions still reach you. On a computer, your groups stand in a column beside the chat."
          )
      },
      %{
        id: "calendar",
        icon: "hero-calendar-days",
        title: gettext("Calendar"),
        text:
          gettext(
            "One-off, all-day and repeating events, the answers Going, Maybe or Not going, and reminders. My calendar gathers the events of all your groups, and you can export them to Google, Apple or Outlook. You give an event its place in words, as a group that stands on the map, or as a point, an area or a route you draw on the map, and one tap shows it on the map of groups. A group's app can put its own events in the calendar, as Ordering puts in each round's deadline, trip and handout, with a reminder for those they concern."
          )
      },
      %{
        id: "files",
        icon: "hero-paper-clip",
        title: gettext("Files"),
        text:
          gettext(
            "Up to 10 files per message, up to 100 MB each. Pictures, video and sound open right in the conversation, everything stays in the Files tab, where you search them by name and kind, and only members can download them, apart from the pictures you put in a group's description, the documents of a site and the files of an open chat. In the Android app you send a GIF or a sticker straight from the keyboard."
          )
      },
      %{
        id: "roles",
        icon: "hero-shield-check",
        title: gettext("Roles and permissions"),
        text:
          gettext(
            "Administrator, All members and roles you make yourself, with 20 permissions: from writing and sending files to creating events and editing the group. A sub-group takes over its parent's roles or has its own. A poll's decision can also give or take a role, a process can put that to the vote, and a group can elect its administrators instead of keeping its founders. You can also ask for a role, when you ask to join a group or as a member, and say why: each role says whether whoever manages requests gives it or a vote decides, and a group can let a vote decide who joins it too. Every member sees who may do what in the group, and why, also for one or more roles picked together; an admin can open the group as those roles would see it, and every change of roles stays on record for all the members. A group keeps its history too: every member sees who changed what and how the group looked on any day, and whoever may change something can put its earlier version back."
          )
      },
      %{
        id: "apps",
        icon: "hero-squares-plus",
        title: gettext("Apps in a group"),
        text:
          gettext(
            "A group's description doesn't have to be just text. It can also be a small app, say a form, a poll or a task list. A form, or another app, can also run a process: when a request comes in, it posts it in the chat, opens a sub-group for it and waits for whoever decides, with a reminder when they are late. You can also draw such a process yourself, right in Potok, even in a group without an app: it can start on a message with a word or a regular expression you pick, on a new sub-group, at a set time, or when someone starts it. One process can also call another and wait to see how it ends, send a signal others wait for, or keep a count the others read. You can describe the data it works with yourself, say a fault with its floor, keep what it needs in variables, and let it go through a list one item at a time. It can also ask you something on the way: a form opens, and what you fill in goes on with it. A form can also ask for lists, say the items of an order, and a process another one calls can hand back what it worked out, even to a group above or below. An app in the group sees what waits for you and opens the form for you. Or pick a template, say news or an event, and fill in the fields, or make your own, with your own fields and HTML, which the groups below can use too. You can open the description of a public group, app and all, to people without an account too. You can also make a group a site: menus, pages and articles in sections, written in blocks, and a theme of your own, and visitors read it like any site, moving between its pages with the Back button."
          )
      },
      %{
        id: "projects",
        icon: "hero-clipboard-document-check",
        title: gettext("Projects: a board of tasks"),
        text:
          gettext(
            "You can start a group from a board of tasks too: columns, cards in them, with a due date, an assignee, a checklist and comments. You drag a card from one column to another, and once its date passes the task sits among the overdue ones. Every change of a task stays in its history. A task with a due date can also stand in the group's calendar, with a reminder a day before. Tasks add up to projects, and an editor chooses who writes and who sees every task; the rest see only their own."
          )
      }
    ]
  end

  # The rows of the landing page's "always with you" section.
  defp perks do
    [
      %{
        id: "notifications",
        icon: "hero-bell",
        title: gettext("Notifications"),
        text:
          gettext(
            "On your phone and in the browser, for messages, mentions, events, polls, form responses and the notices of groups you follow."
          )
      },
      %{
        id: "phone",
        icon: "hero-device-phone-mobile",
        title: gettext("On your phone"),
        text: gettext("An app for your phone, or an install straight from the browser.")
      },
      %{
        id: "profiles",
        icon: "hero-users",
        title: gettext("Several profiles"),
        text:
          gettext(
            "Personal and shared, say for a family or an association. Each tells as much about you as you like, and to whom you like. All you do with one is in one place."
          )
      },
      %{
        id: "theme",
        icon: "hero-moon",
        title: gettext("Light and dark theme"),
        text: gettext("Or the way your system is set.")
      },
      %{
        id: "languages",
        icon: "hero-globe-alt",
        title: gettext("Latin and Cyrillic"),
        text: gettext("Serbian in both scripts, and English.")
      },
      %{
        id: "privacy",
        icon: "hero-shield-check",
        title: gettext("Privacy"),
        text:
          gettext(
            "No ads or tracking, photos lose their location before they are sent, and you delete your account whenever you like. You choose who finds you. You block whoever bothers you, and report a message that breaks the rules to the group's admins. What breaks the law you also send to the system administrators, and every measure they take is public."
          )
      }
    ]
  end

  # A tool's logo in its own hue (`--st-<tool>` in app.css). It always sits beside
  # the tool's name, so screen readers skip it. From Simple Icons (CC0). BEAM has
  # no logo of its own and takes Erlang's, which the page says.
  attr :tool, :string, required: true

  defp stack_logo(assigns) do
    assigns = assign(assigns, :path, logo_path(assigns.tool))

    ~H"""
    <span class="st-logo" style={"--tc:var(--st-#{@tool})"} aria-hidden="true">
      <svg viewBox="0 0 24 24"><path d={@path} /></svg>
    </span>
    """
  end

  # The frame of the help page and of its tutorials: the contents in a column
  # of their own on a wide screen and folded above the text on a phone, the
  # title and lead, the text and a way back to the top.
  attr :id, :string, required: true, doc: "the page's id, which starts every id inside"
  attr :doc, :map, required: true, doc: "the text, from `HelpDoc`"
  attr :serbian_pictures?, :boolean, required: true
  attr :flash, :map, required: true
  attr :current_scope, :any, required: true
  attr :current_locale, :string, required: true
  attr :available_locales, :list, required: true
  slot :kicker, required: true, doc: "what stands above the title"
  slot :after_text, doc: "what follows the text"

  defp help_frame(assigns) do
    ~H"""
    <Layouts.guest
      flash={@flash}
      current_locale={@current_locale}
      available_locales={@available_locales}
      about_link={true}
    >
      <:header_action :if={@current_scope && @current_scope.account}>
        <.link
          id={"#{@id}-back-link"}
          href={~p"/groups"}
          class="inline-flex items-center gap-1.5 rounded-full border border-base-content/15 px-4 py-2 text-sm font-medium transition duration-200 hover:border-base-content/30 hover:bg-base-content/5 active:scale-[0.98]"
        >
          <.icon name="hero-arrow-left" class="size-4" /> {gettext("Back to Potok")}
        </.link>
      </:header_action>

      <div id={@id} class="hp mx-auto w-full max-w-5xl px-5 pb-16 sm:px-8">
        <div class="hp-layout">
          <nav id={"#{@id}-toc"} class="hp-toc" aria-labelledby={"#{@id}-toc-title"}>
            <p id={"#{@id}-toc-title"} class="hp-toc-title">{gettext("Contents")}</p>
            <.help_toc toc={@doc.toc} prefix={"#{@id}-toc"} />
          </nav>

          <div class="hp-main">
            <header id={"#{@id}-top"} class="hp-top">
              {render_slot(@kicker)}
              <h1>{@doc.title}</h1>
              <p class="hp-lead">{@doc.lead}</p>
              <p :if={@serbian_pictures?} id={"#{@id}-language-note"} class="or-note">
                <.icon name="hero-language" class="size-4 shrink-0" />
                {gettext("The pictures show Potok in Serbian.")}
              </p>
            </header>

            <details id={"#{@id}-toc-phone"} class="hp-toc-phone">
              <summary>
                <.icon name="hero-list-bullet" class="size-5 text-(--lp-accent)" />
                <span>{gettext("Contents")}</span>
                <.icon name="hero-chevron-down" class="hp-toc-chevron size-4" />
              </summary>
              <.help_toc toc={@doc.toc} prefix={"#{@id}-toc-phone"} />
            </details>

            <article id={"#{@id}-text"} class="or-doc hp-doc">
              {raw(@doc.html)}
            </article>

            {render_slot(@after_text)}

            <a id={"#{@id}-to-top"} href={"##{@id}-top"} class="hp-to-top">
              <.icon name="hero-arrow-up" class="size-4" /> {gettext("Back to the top")}
            </a>
          </div>
        </div>
      </div>
    </Layouts.guest>
    """
  end

  # The contents of the help page: its sections, each with its subsections.
  attr :toc, :list, required: true
  attr :prefix, :string, required: true, doc: "keeps ids apart between the two lists"

  defp help_toc(assigns) do
    ~H"""
    <ol class="hp-toc-list">
      <li :for={section <- @toc}>
        <a id={"#{@prefix}-#{section.id}"} href={"##{section.id}"}>{section.title}</a>
        <ol :if={section.children != []}>
          <li :for={child <- section.children}>
            <a id={"#{@prefix}-#{child.id}"} href={"##{child.id}"}>{child.title}</a>
          </li>
        </ol>
      </li>
    </ol>
    """
  end

  # The frame of a page on how Potok works inside (`PotokIdeWeb.HelpGuides`):
  # a way back to the help, the title and lead, the page's sections, where its
  # facts come from in the code, and the other pages of the series.
  attr :guide, :map, required: true, doc: "the page, from `HelpGuides.guide/1`"
  attr :flash, :map, required: true
  attr :current_scope, :any, required: true
  attr :current_locale, :string, required: true
  attr :available_locales, :list, required: true
  slot :note, doc: "a line under the lead"
  slot :inner_block, required: true
  slot :sources, doc: "what stands after the list of the code's files"

  defp help_guide_frame(assigns) do
    assigns =
      assign(assigns, :others, Enum.reject(HelpGuides.guides(), &(&1.slug == assigns.guide.slug)))

    ~H"""
    <Layouts.guest
      flash={@flash}
      current_locale={@current_locale}
      available_locales={@available_locales}
      about_link={true}
    >
      <:header_action :if={@current_scope && @current_scope.account}>
        <.link
          id={"#{@guide.id}-back-link"}
          href={~p"/groups"}
          class="inline-flex items-center gap-1.5 rounded-full border border-base-content/15 px-4 py-2 text-sm font-medium transition duration-200 hover:border-base-content/30 hover:bg-base-content/5 active:scale-[0.98]"
        >
          <.icon name="hero-arrow-left" class="size-4" /> {gettext("Back to Potok")}
        </.link>
      </:header_action>

      <div id={@guide.id} class="dm hg mx-auto w-full max-w-6xl px-5 pb-16 sm:px-8">
        <svg class="hg-defs" aria-hidden="true" focusable="false">
          <defs>
            <marker
              :for={hue <- ~w(fg app potok proc wait muted ok no m1 m2)}
              id={"hg-m-#{hue}"}
              viewBox="0 0 10 10"
              refX="10"
              refY="5"
              markerWidth="6"
              markerHeight="6"
              orient="auto-start-reverse"
            >
              <path class={"hg-f-#{hue}"} d="M0 0 L10 5 L0 10 z" />
            </marker>
          </defs>
        </svg>

        <header id={"#{@guide.id}-top"} class="hp-top">
          <.link id={"#{@guide.id}-help-link"} href={~p"/pomoc"} class="hp-crumb">
            <.icon name="hero-arrow-left" class="size-4" /> {dgettext(
              "help_guides",
              "Back to the help"
            )}
          </.link>
          <p class="lp-kicker">{dgettext("help_guides", "How Potok works inside")}</p>
          <h1>{@guide.title}</h1>
          <p class="hp-lead"><.hg_text text={@guide.lead} /></p>
          <p :for={note <- @note} class="hg-note">{render_slot(note)}</p>
        </header>

        {render_slot(@inner_block)}

        <footer id={"#{@guide.id}-sources"} class="hg-sources">
          <p>{dgettext("help_guides", "Where this is in the code:")}</p>
          <ul class="hg-source-list">
            <li :for={path <- @guide.sources}><code>{path}</code></li>
          </ul>
          <p :for={sources <- @sources}>{render_slot(sources)}</p>
        </footer>

        <section
          id={"#{@guide.id}-others"}
          class="hp-others"
          aria-labelledby={"#{@guide.id}-others-title"}
        >
          <h2 id={"#{@guide.id}-others-title"} class="hp-others-title">
            {dgettext("help_guides", "From the same series")}
          </h2>
          <div class="hp-others-grid">
            <.link
              :for={other <- @others}
              id={"#{@guide.id}-other-#{other.slug}"}
              href={~p"/pomoc/#{other.slug}"}
              class="hp-other"
            >
              <span class="hp-other-title">{other.title}</span>
              <span class="hp-other-lead">{HelpGuides.plain(other.lead)}</span>
              <span class="hp-other-go">
                {dgettext("help_guides", "Read")} <.icon name="hero-arrow-right" class="size-4" />
              </span>
            </.link>
          </div>
        </section>

        <a id={"#{@guide.id}-to-top"} href={"##{@guide.id}-top"} class="hp-to-top">
          <.icon name="hero-arrow-up" class="size-4" /> {gettext("Back to the top")}
        </a>
      </div>
    </Layouts.guest>
    """
  end

  # A text of those pages, with its code, its links (`<a1>label</a1>`, to
  # `links["a1"]`) and its terms.
  attr :text, :string, required: true
  attr :links, :map, default: %{}

  defp hg_text(assigns) do
    ~H"""
    <.hg_part :for={part <- HelpGuides.parts(@text)} part={part} links={@links} />
    """
  end

  # On one line each: whitespace here would show between the parts of a sentence.
  attr :part, :any, required: true
  attr :links, :map, required: true

  defp hg_part(%{part: {:text, text}} = assigns) do
    assigns = assign(assigns, :text, text)
    ~H"{@text}"
  end

  defp hg_part(%{part: {:code, name}} = assigns) do
    assigns = assign(assigns, :name, name)
    ~H"<code>{@name}</code>"
  end

  defp hg_part(%{part: {:strong, label}} = assigns) do
    assigns = assign(assigns, :label, label)
    ~H"<strong>{@label}</strong>"
  end

  defp hg_part(%{part: {:link, name, label}} = assigns) do
    assigns = assign(assigns, href: Map.fetch!(assigns.links, name), label: label)
    ~H"<a href={@href}>{@label}</a>"
  end

  defp logo_path("beam") do
    "M8.859 7.889c.154-1.863 1.623-3.115 3.344-3.119 1.734.004 2.986 1.256 3.029 3.119zm12.11 11.707c.802-.86 1.52-1.872 2.172-3.03l-3.616-1.807c-1.27 2.064-3.127 3.965-5.694 3.977-3.738-.012-5.206-3.208-5.198-7.322h13.966c.019-.464.019-.68 0-.904.091-2.447-.558-4.504-1.737-6.106l-.007.005H24v15.186h-3.039zm-17.206-.001C1.901 17.62.811 14.894.813 11.64c-.002-2.877.902-5.35 2.456-7.232H0v15.187h3.761Z"
  end

  defp logo_path("elixir") do
    "M19.793 16.575c0 3.752-2.927 7.426-7.743 7.426-5.249 0-7.843-3.71-7.843-8.29 0-5.21 3.892-12.952 8-15.647a.397.397 0 0 1 .61.371 9.716 9.716 0 0 0 1.694 6.518c.522.795 1.092 1.478 1.763 2.352.94 1.227 1.637 1.906 2.644 3.842l.015.028a7.107 7.107 0 0 1 .86 3.4z"
  end

  defp logo_path("phoenix") do
    "m9.012 15.241-.188-.036c-1.34-.248-2.186-1.06-2.588-2.334-.25-.794.204-1.38 1.038-1.416.682-.032 1.15.36 1.562.816.532.588 1.02 1.216 1.542 1.814.754.86 1.64 1.412 2.854 1.24a5.404 5.404 0 0 0 2.86-1.308c.124-.108.26-.2.392-.302l-.084-.098a6.034 6.034 0 0 1-2.12.252c-1.092-.054-2.132-.282-3.064-.882-.848-.548-1.476-1.28-1.774-2.26-.24-.79.252-1.344 1.072-1.23.313.049.606.187.842.398.2.168.39.346.594.51.958.77 2.294.812 3.508-.022-1.996-.01-3.354-1.108-4.548-2.5-.466-.544-.922-1.1-1.4-1.636-.92-1.038-1.944-1.952-3.346-2.264-1.79-.398-3.518-.136-5.176.622A4.214 4.214 0 0 0 0 5.217h.352c.836-.022 1.464.35 1.916 1.034.328.498.482 1.06.6 1.64.176.86.086 1.734.188 2.598.26 2.22 1.394 3.768 3.506 4.56.774.292 1.568.39 2.45.19v.002zM3.674 5.113c-.334.084-.6-.05-.874-.328.47-.118.886-.164 1.332-.18a.562.562 0 0 1-.458.508zm10.938 12.96c-.03-.212-.212-.306-.356-.42-.634-.492-1.378-.668-2.164-.682a4.08 4.08 0 0 1-1.378-.208c-.204-.076-.43-.174-.426-.436.006-.266.238-.34.448-.404.174-.052.352-.084.548-.13-.5-.32-.988-.364-1.636-.102-1.024.41-2.032.36-3.052-.006-.574-.208-1.086-.534-1.618-.824l-.026.02c.44.722 1.038 1.304 1.71 1.8 1.296.96 2.712 1.53 4.37 1.276a22.8 22.8 0 0 1 1.614-.19c.676-.054 1.32.136 1.966.308v-.002zm-3.124-10.37c-.036-.026-.07-.09-.144-.024a5.258 5.258 0 0 0 2.284 1.776c1.488.604 3 .708 4.544.174 1.2-.414 2.06-.01 2.508 1.156.066-1.352-.73-2.338-1.996-2.53-.712-.11-1.37.128-2.038.32-1.856.54-3.584.274-5.16-.872h.002zm9.256 5.272.726.064c-.546-.48-1.212-.52-1.888-.48-1.026.058-1.766.65-2.44 1.356-.594.624-1.13 1.324-2.016 1.574l.02.04c.12.002.24.008.36.002 1.288-.058 2.5-.33 3.464-1.264.306-.294.576-.62.87-.926.226-.258.562-.394.904-.366zm-2.992-1.596c-.96.084-1.794.48-2.58 1.006-.602.404-1.248.594-1.972.468-.128-.022-.258-.04-.384-.058l-.006.054c.046.024.092.05.14.07.12.048.24.106.364.136 1.396.33 2.732.16 3.936-.618.76-.49 1.546-.582 2.398-.456.086.014.172.028.258.036.08.008.164.088.272 0a3.454 3.454 0 0 0-2.426-.638zm-3.434-3.26a2.68 2.68 0 0 0 1.534-.364c-.154.014-.22.014-.282.026a2.296 2.296 0 0 1-1.96-.472l-.646-.5c-.856-.652-1.836-.872-2.91-.852.018.052.02.088.038.106 1.168 1.18 2.52 1.996 4.226 2.054v.002zm8.452 6.06c-.724-.72-1.694-.81-2.59-.186.594.028 1.04.216 1.4.592.128.134.262.26.404.378.548.44 1.474.46 2.016.052-.636-.248-.636-.248-1.23-.838v.002zm-7.198 5.486c-.634-1.18-1.7-1.448-2.936-1.368.364.1.708.26 1.02.474.286.2.526.448.764.702.472.504 1.208.812 1.696.708-.224-.14-.546-.514-.546-.514h-.012l.008.006.004.018c.004-.02.006-.016.008-.01h.02l-.028-.012v.01l.01.004s.114.208-.008-.018z"
  end

  defp logo_path("tailwind") do
    "M12.001,4.8c-3.2,0-5.2,1.6-6,4.8c1.2-1.6,2.6-2.2,4.2-1.8c0.913,0.228,1.565,0.89,2.288,1.624 C13.666,10.618,15.027,12,18.001,12c3.2,0,5.2-1.6,6-4.8c-1.2,1.6-2.6,2.2-4.2,1.8c-0.913-0.228-1.565-0.89-2.288-1.624 C16.337,6.182,14.976,4.8,12.001,4.8z M6.001,12c-3.2,0-5.2,1.6-6,4.8c1.2-1.6,2.6-2.2,4.2-1.8c0.913,0.228,1.565,0.89,2.288,1.624 c1.177,1.194,2.538,2.576,5.512,2.576c3.2,0,5.2-1.6,6-4.8c-1.2,1.6-2.6,2.2-4.2,1.8c-0.913-0.228-1.565-0.89-2.288-1.624 C10.337,13.382,8.976,12,6.001,12z"
  end

  defp logo_path("daisyui") do
    "M12 0C7.828.001 4.396 3.433 4.395 7.605c.001 4.172 3.433 7.604 7.605 7.605 4.172-.001 7.604-3.433 7.605-7.605C19.604 3.433 16.172.001 12 0Zm0 .286c4.016 0 7.32 3.304 7.32 7.32-.001 4.015-3.305 7.318-7.32 7.318-4.015 0-7.319-3.304-7.32-7.319 0-4.016 3.304-7.32 7.32-7.32zm0 4.04a3.294 3.294 0 0 0-3.279 3.279v.001A3.296 3.296 0 0 0 12 10.884a3.294 3.294 0 0 0 3.279-3.279A3.294 3.294 0 0 0 12 4.326ZM8.34 16.681h-.008a3.67 3.67 0 0 0-3.652 3.652v.015A3.67 3.67 0 0 0 8.332 24h7.336a3.67 3.67 0 0 0 3.652-3.652v-.016a3.67 3.67 0 0 0-3.652-3.652h-.008Z"
  end
end
