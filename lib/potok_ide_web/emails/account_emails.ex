defmodule PotokIdeWeb.AccountEmails do
  @moduledoc """
  The emails about an account: the sign-in link, the invitation that opens a
  new account, the confirmation of a new address, the link that deletes the
  account with the goodbye after it, and a system administrator's measure.
  Each returns its subject
  with an HTML and a plain-text body, in the current Gettext locale.
  """
  use Phoenix.Component
  use Gettext, backend: PotokIdeWeb.Gettext
  use PotokIdeWeb, :verified_routes

  import PotokIdeWeb.EmailComponents

  alias PotokIde.Accounts.AccountToken
  alias PotokIde.Social.GroupInvitation
  alias PotokIdeWeb.OperatorRules

  @doc """
  The sign-in link of a confirmed account.
  """
  def sign_in(%{to: to, url: url} = params) do
    minutes = AccountToken.magic_link_validity_in_minutes()

    assigns = %{
      to: to,
      url: url,
      app_url: params[:app_url],
      eyebrow: gettext("Sign-in"),
      title: gettext("Here's your sign-in link"),
      lead: gettext("Press the button and you're in, no password needed."),
      action: gettext("Sign in to Potok"),
      validity:
        ngettext(
          "The link works for %{count} minute, and only once.",
          "The link works for %{count} minutes, and only once.",
          minutes
        ),
      not_you:
        gettext(
          "If this wasn't you, just ignore this email: no one gets into your account without this link."
        )
    }

    %{
      subject: gettext("Your Potok sign-in link"),
      html: to_html(sign_in_html(assigns)),
      text:
        to_text([
          assigns.title,
          assigns.lead,
          assigns.action <> ":\n" <> url,
          assigns.validity,
          assigns.not_you,
          app_link_text(assigns.app_url)
        ])
    }
  end

  defp sign_in_html(assigns) do
    ~H"""
    <.layout to={@to} title={@title} eyebrow={@eyebrow} preheader={@validity}>
      <.paragraph>{@lead}</.paragraph>
      <.button href={@url}>{@action}</.button>
      <.note>{@validity}</.note>
      <.note>{@not_you}</.note>
      <.fallback url={@url} app_url={@app_url} />
    </.layout>
    """
  end

  @doc """
  The first link of an account someone opened for the recipient. Names the
  inviter's username and the group's name when they are known.
  """
  def invitation(%{to: to, url: url} = params) do
    inviter = params[:inviter]
    group = params[:group]
    days = AccountToken.invitation_validity_in_days()

    {subject, title} =
      cond do
        inviter && group ->
          title =
            gettext("@%{username} invites you to “%{group}” on Potok",
              username: inviter,
              group: group
            )

          {title, title}

        inviter ->
          title = gettext("@%{username} invites you to Potok", username: inviter)
          {title, title}

        true ->
          {gettext("Your invitation to Potok"), gettext("Potok is waiting for you")}
      end

    {expired_before, expired_after} =
      gettext("If it expires, enter %{email} on %{link} and a new one will arrive.",
        email: to,
        link: link_marker()
      )
      |> split_at_link()

    assigns = %{
      to: to,
      url: url,
      app_url: params[:app_url],
      eyebrow: gettext("Invitation"),
      title: title,
      preheader: gettext("Your account is ready, and you don't need a password."),
      about:
        gettext(
          "Potok is where groups talk, exchange values, decide and remember what they decided."
        ),
      account:
        gettext(
          "An account for %{email} is already set up. You don't need a password: the button takes you straight in.",
          email: to
        ),
      group_note:
        group &&
          gettext(
            "The invitation to “%{group}” is waiting: you join with the profile you make.",
            group: group
          ),
      action: gettext("Accept the invitation"),
      validity:
        ngettext(
          "The link works for %{count} day, and only once.",
          "The link works for %{count} days, and only once.",
          days
        ),
      expired_before: expired_before,
      expired_after: expired_after,
      sign_in_url: url(~p"/accounts/log-in/magic-link"),
      sign_in_label: gettext("the sign-in page"),
      unexpected:
        gettext(
          "Not expecting this invitation? Just ignore this email: nothing happens until someone clicks the link."
        )
    }

    expired =
      expired_before <>
        assigns.sign_in_label <> " (" <> assigns.sign_in_url <> ")" <> expired_after

    %{
      subject: subject,
      html: to_html(invitation_html(assigns)),
      text:
        to_text([
          title,
          assigns.about,
          assigns.account,
          assigns.group_note,
          assigns.action <> ":\n" <> url,
          assigns.validity <> " " <> expired,
          assigns.unexpected,
          app_link_text(assigns.app_url)
        ])
    }
  end

  defp invitation_html(assigns) do
    ~H"""
    <.layout to={@to} title={@title} eyebrow={@eyebrow} preheader={@preheader}>
      <.paragraph>{@about}</.paragraph>
      <.paragraph>{@account}</.paragraph>
      <.paragraph :if={@group_note}>{@group_note}</.paragraph>
      <.button href={@url}>{@action}</.button>
      <.note>
        {@validity <> " " <> @expired_before}<a
          href={@sign_in_url}
          target="_blank"
          style="color:#0a5bc4;"
        >{@sign_in_label}</a>{@expired_after}
      </.note>
      <.note>{@unexpected}</.note>
      <.fallback url={@url} app_url={@app_url} />
    </.layout>
    """
  end

  @doc """
  An invitation into a group, to someone who uses Potok already. It opens
  Invitations, where the person picks the profile that joins.
  """
  def group_invitation(%{to: to, inviter: inviter, group: group}) do
    title =
      gettext("@%{username} invites you to “%{group}” on Potok",
        username: inviter,
        group: group
      )

    notice(%{
      to: to,
      url: url(~p"/invitations"),
      title: title,
      lead:
        gettext(
          "You choose the profile you join with, and @%{username} sees it only once you accept.",
          username: inviter
        ),
      action: gettext("Open the invitation"),
      notes: [
        ngettext(
          "The invitation holds for %{count} day.",
          "The invitation holds for %{count} days.",
          GroupInvitation.valid_days()
        ),
        gettext(
          "Not expecting this invitation? Ignore this email, or delete the invitation on Potok: nothing happens until you accept it."
        )
      ]
    })
  end

  @doc """
  An invitation to Potok, to someone who uses it already: there is nothing
  to set up.
  """
  def potok_invitation(%{to: to, inviter: inviter}) do
    notice(%{
      to: to,
      url: url(~p"/"),
      title: gettext("@%{username} invites you to Potok", username: inviter),
      lead: gettext("You are here already: this address has an account, so sign in as always."),
      action: gettext("Open Potok"),
      notes: [gettext("Not expecting this? Just ignore this email.")]
    })
  end

  defp notice(assigns) do
    assigns = Map.put(assigns, :eyebrow, gettext("Invitation"))

    %{
      subject: assigns.title,
      html: to_html(notice_html(assigns)),
      text:
        to_text(
          [assigns.title, assigns.lead, assigns.action <> ":\n" <> assigns.url] ++ assigns.notes
        )
    }
  end

  defp notice_html(assigns) do
    ~H"""
    <.layout to={@to} title={@title} eyebrow={@eyebrow} preheader={@lead}>
      <.paragraph>{@lead}</.paragraph>
      <.button href={@url}>{@action}</.button>
      <.note :for={note <- @notes}>{note}</.note>
      <.fallback url={@url} />
    </.layout>
    """
  end

  @doc """
  The confirmation of a new address, sent to that address.
  """
  def email_change(%{to: to, old_email: old_email, url: url}) do
    days = AccountToken.change_email_validity_in_days()

    assigns = %{
      to: to,
      url: url,
      eyebrow: gettext("Address change"),
      title: gettext("Confirm your new address"),
      preheader: gettext("Until you confirm, your account keeps the old address."),
      lead:
        gettext(
          "A request came in to move your Potok account from %{old_email} to this address, %{new_email}.",
          old_email: old_email,
          new_email: to
        ),
      settings:
        gettext(
          "The link opens your account settings; if needed, Potok will ask you to sign in first."
        ),
      action: gettext("Confirm address"),
      validity:
        ngettext(
          "The link works for %{count} day, and only once.",
          "The link works for %{count} days, and only once.",
          days
        ),
      not_you:
        gettext(
          "If you don't know about this change, ignore this email: the account stays on the old address."
        )
    }

    %{
      subject: gettext("Confirm your new email address for Potok"),
      html: to_html(email_change_html(assigns)),
      text:
        to_text([
          assigns.title,
          assigns.lead,
          assigns.settings,
          assigns.action <> ":\n" <> url,
          assigns.validity,
          assigns.not_you
        ])
    }
  end

  @doc """
  The link that deletes the account, asked for in the settings or on the page
  `/brisanje-naloga`.
  """
  def account_deletion(%{to: to, url: url}) do
    minutes = AccountToken.delete_validity_in_minutes()

    assigns = %{
      to: to,
      url: url,
      eyebrow: gettext("Account deletion"),
      title: gettext("Delete your Potok account?"),
      preheader: gettext("Nothing is deleted until you confirm."),
      lead:
        gettext(
          "Someone asked to delete the Potok account of %{email}. The link shows what goes and what stays, and the account is deleted only when you confirm there.",
          email: to
        ),
      action: gettext("See and confirm"),
      validity:
        ngettext(
          "The link works for %{count} minute.",
          "The link works for %{count} minutes.",
          minutes
        ),
      not_you:
        gettext("If you didn't ask for this, ignore this email: the account stays as it is.")
    }

    %{
      subject: gettext("Deleting your Potok account"),
      html: to_html(account_deletion_html(assigns)),
      text:
        to_text([
          assigns.title,
          assigns.lead,
          assigns.action <> ":\n" <> url,
          assigns.validity,
          assigns.not_you
        ])
    }
  end

  defp account_deletion_html(assigns) do
    ~H"""
    <.layout to={@to} title={@title} eyebrow={@eyebrow} preheader={@preheader}>
      <.paragraph>{@lead}</.paragraph>
      <.button href={@url}>{@action}</.button>
      <.note>{@validity}</.note>
      <.note>{@not_you}</.note>
      <.fallback url={@url} />
    </.layout>
    """
  end

  @doc """
  The last email of a deleted account.
  """
  def account_deleted(%{to: to}) do
    assigns = %{
      to: to,
      eyebrow: gettext("Account deletion"),
      title: gettext("Your Potok account is deleted"),
      preheader: gettext("This address no longer has an account."),
      lead:
        gettext(
          "The account of %{email} is deleted, with its sign-ins and devices. What you wrote in groups stays there under \"Deleted user\", with no name, picture, description or details of yours.",
          email: to
        ),
      again: gettext("If someone invites this address again, a new account starts from nothing.")
    }

    %{
      subject: gettext("Your Potok account is deleted"),
      html: to_html(account_deleted_html(assigns)),
      text: to_text([assigns.title, assigns.lead, assigns.again])
    }
  end

  defp account_deleted_html(assigns) do
    ~H"""
    <.layout to={@to} title={@title} eyebrow={@eyebrow} preheader={@preheader}>
      <.paragraph>{@lead}</.paragraph>
      <.note>{@again}</.note>
    </.layout>
    """
  end

  @doc """
  A system administrator's measure (`PotokIde.Operators.Measures`), to whom
  it concerns: what was done, under which rule of the Terms, the note, and
  that a reply to this email asks for the decision to be looked at again.
  """
  def measure(%{to: to, kind: kind} = measure) do
    {title, lead} = measure_words(measure)

    assigns = %{
      to: to,
      eyebrow: gettext("System administrators"),
      title: title,
      lead: lead,
      excerpt:
        if(measure[:excerpt] not in [nil, ""],
          do: gettext("The message began: “%{excerpt}”", excerpt: measure.excerpt)
        ),
      note: if(measure[:note], do: gettext("Their note: %{note}", note: measure.note)),
      log:
        if(kind != "lift",
          do:
            gettext(
              "The measure is in Potok's public log, with the rule, but without your name or what was removed."
            )
        ),
      appeal:
        if(kind != "lift",
          do:
            gettext(
              "If you think it is a mistake, reply to this email and the decision will be looked at again."
            )
        ),
      url: url(~p"/terms"),
      action: gettext("Read the Terms of use"),
      sign_in: if(kind == "lift", do: url(~p"/accounts/log-in"))
    }

    %{
      subject: title,
      html: to_html(measure_html(assigns)),
      text:
        to_text([
          title,
          lead,
          assigns.excerpt,
          assigns.note,
          assigns.log,
          assigns.appeal,
          if(assigns.sign_in,
            do: gettext("Sign in to Potok") <> ":
" <> assigns.sign_in,
            else: assigns.action <> ":
" <> assigns.url
          )
        ])
    }
  end

  defp measure_words(%{kind: "remove_value"} = measure) do
    {gettext("Your message is removed"),
     gettext(
       "Potok's system administrators removed your message in “%{group}” under the rule “%{rule}” of the Terms of use.",
       group: measure.group_name,
       rule: OperatorRules.rule(measure.rule)
     )}
  end

  defp measure_words(%{kind: "remove_group"} = measure) do
    {gettext("The group “%{group}” is removed", group: measure.group_name),
     gettext(
       "Potok's system administrators removed the group “%{group}”, where you are an admin, with everything below it, under the rule “%{rule}” of the Terms of use.",
       group: measure.group_name,
       rule: OperatorRules.rule(measure.rule)
     )}
  end

  defp measure_words(%{kind: "suspend", until: nil} = measure) do
    {gettext("Your Potok account is suspended"),
     gettext(
       "Potok's system administrators suspended your account for good, under the rule “%{rule}” of the Terms of use. Every device of yours is signed out, and your messages in groups stay where they are.",
       rule: OperatorRules.rule(measure.rule)
     )}
  end

  defp measure_words(%{kind: "suspend"} = measure) do
    {gettext("Your Potok account is suspended"),
     gettext(
       "Potok's system administrators suspended your account until %{until}, under the rule “%{rule}” of the Terms of use. Every device of yours is signed out, and your messages in groups stay where they are.",
       until: OperatorRules.until(measure.until),
       rule: OperatorRules.rule(measure.rule)
     )}
  end

  defp measure_words(%{kind: "lift"}) do
    {gettext("Your Potok account works again"),
     gettext(
       "Potok's system administrators lifted the suspension of your account: you can sign in again."
     )}
  end

  defp measure_html(assigns) do
    ~H"""
    <.layout to={@to} title={@title} eyebrow={@eyebrow} preheader={@lead}>
      <.paragraph>{@lead}</.paragraph>
      <.paragraph :if={@excerpt}>{@excerpt}</.paragraph>
      <.paragraph :if={@note}>{@note}</.paragraph>
      <.note :if={@log}>{@log}</.note>
      <.note :if={@appeal}>{@appeal}</.note>
      <%= if @sign_in do %>
        <.button href={@sign_in}>{gettext("Sign in to Potok")}</.button>
        <.fallback url={@sign_in} />
      <% else %>
        <.button href={@url}>{@action}</.button>
      <% end %>
    </.layout>
    """
  end

  defp email_change_html(assigns) do
    ~H"""
    <.layout to={@to} title={@title} eyebrow={@eyebrow} preheader={@preheader}>
      <.paragraph>{@lead}</.paragraph>
      <.paragraph>{@settings}</.paragraph>
      <.button href={@url}>{@action}</.button>
      <.note>{@validity}</.note>
      <.note>{@not_you}</.note>
      <.fallback url={@url} />
    </.layout>
    """
  end
end
