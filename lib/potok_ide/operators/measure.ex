defmodule PotokIde.Operators.Measure do
  @moduledoc """
  A measure a system administrator took (`PotokIde.Operators.Measures`): a
  removed message or group, a suspended account, or a suspension lifted. The
  log of them is public (`/mere`), so who took a measure, when and under
  which rule of the Terms is seen by every account; the note is only for the
  system administrators and the person it concerns, who gets it by email.

  What a measure took away is gone: its message and group stay only as ids,
  and the group as its name and whether it was public when it went. A
  private group's name and a suspended person are never shown in the log.
  """
  use Ecto.Schema

  alias PotokIde.Accounts.Account
  alias PotokIde.Social.Profile

  @kinds ~w(remove_value remove_group suspend lift)
  @rules ~w(minors intimate harassment hate violence personal_data spam_fraud rights illegal disruption)

  schema "operator_measures" do
    field :kind, :string
    field :rule, :string
    field :note, :string, redact: true
    field :value_id, :integer
    field :group_id, :integer
    field :group_name, :string
    field :group_public, :boolean
    field :accounts_count, :integer
    field :suspended_until, :utc_datetime

    belongs_to :actor_profile, Profile
    belongs_to :actor_account, Account
    belongs_to :target_profile, Profile

    timestamps(type: :utc_datetime, updated_at: false)
  end

  @doc "The kinds of measures."
  def kinds, do: @kinds

  @doc "The rules of the Terms (§5) a measure names, in their order there."
  def rules, do: @rules
end
