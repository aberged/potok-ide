defmodule PotokIde.Accounts.Account do
  use Ecto.Schema
  import Ecto.Changeset

  schema "accounts" do
    field :email, :string
    field :password, :string, virtual: true, redact: true
    field :hashed_password, :string, redact: true
    field :confirmed_at, :utc_datetime
    field :authenticated_at, :utc_datetime, virtual: true
    # Set by a system administrator's measure (`PotokIde.Operators.Measures`):
    # until `suspended_until`, or for good when it is nil (`Accounts.suspended?/1`).
    field :suspended_at, :utc_datetime
    field :suspended_until, :utc_datetime

    belongs_to :invited_by, PotokIde.Social.Profile
    belongs_to :current_profile, PotokIde.Social.Profile
    belongs_to :default_profile, PotokIde.Social.Profile

    many_to_many :profiles, PotokIde.Social.Profile,
      join_through: PotokIde.Social.AccountProfile,
      on_replace: :delete

    has_many :push_subscriptions, PotokIde.Accounts.PushSubscription

    timestamps(type: :utc_datetime)
  end

  @doc """
  A account changeset for registering or changing the email.

  It requires the email to change otherwise an error is added.

  ## Options

    * `:validate_unique` - Set to false if you don't want to validate the
      uniqueness of the email, useful when displaying live validations.
      Defaults to `true`.
    * `:validate_changed` - Whether the email has to differ from the
      account's. Defaults to `:validate_unique`.
  """
  def email_changeset(account, attrs, opts \\ []) do
    account
    |> cast(attrs, [:email])
    |> validate_email(opts)
  end

  defp validate_email(changeset, opts) do
    changeset =
      changeset
      |> validate_required([:email])
      |> validate_format(:email, ~r/^[^@,;\s]+@[^@,;\s]+$/,
        message: "must have the @ sign and no spaces"
      )
      |> validate_length(:email, max: 160)

    unique? = Keyword.get(opts, :validate_unique, true)

    changeset =
      if unique? do
        changeset
        |> unsafe_validate_unique(:email, PotokIde.Repo)
        |> unique_constraint(:email)
      else
        changeset
      end

    if Keyword.get(opts, :validate_changed, unique?),
      do: validate_email_changed(changeset),
      else: changeset
  end

  defp validate_email_changed(changeset) do
    if get_field(changeset, :email) && get_change(changeset, :email) == nil do
      add_error(changeset, :email, "did not change")
    else
      changeset
    end
  end

  @doc """
  A account changeset for changing the password.

  It is important to validate the length of the password, as long passwords may
  be very expensive to hash for certain algorithms.

  ## Options

    * `:hash_password` - Hashes the password so it can be stored securely
      in the database and ensures the password field is cleared to prevent
      leaks in the logs. If password hashing is not needed and clearing the
      password field is not desired (like when using this changeset for
      validations on a LiveView form), this option can be set to `false`.
      Defaults to `true`.
  """
  def password_changeset(account, attrs, opts \\ []) do
    account
    |> cast(attrs, [:password])
    |> validate_confirmation(:password, message: "does not match password")
    |> validate_password(opts)
  end

  defp validate_password(changeset, opts) do
    changeset
    |> validate_required([:password])
    |> validate_length(:password, min: 12, max: 72)
    # Examples of additional password validation:
    # |> validate_format(:password, ~r/[a-z]/, message: "at least one lower case character")
    # |> validate_format(:password, ~r/[A-Z]/, message: "at least one upper case character")
    # |> validate_format(:password, ~r/[!?@#$%^&*_0-9]/, message: "at least one digit or punctuation character")
    |> maybe_hash_password(opts)
  end

  defp maybe_hash_password(changeset, opts) do
    hash_password? = Keyword.get(opts, :hash_password, true)
    password = get_change(changeset, :password)

    if hash_password? && password && changeset.valid? do
      changeset
      # Hashing could be done with `Ecto.Changeset.prepare_changes/2`, but that
      # would keep the database transaction open longer and hurt performance.
      |> put_change(:hashed_password, PotokIde.Accounts.Password.hash(password))
      |> delete_change(:password)
    else
      changeset
    end
  end

  @doc """
  Confirms the account by setting `confirmed_at`.
  """
  def confirm_changeset(account) do
    now = DateTime.utc_now(:second)
    change(account, confirmed_at: now)
  end

  @doc """
  Verifies the password.

  If there is no account or the account doesn't have a password, we call
  `PotokIde.Accounts.Password.no_user_verify/0` to avoid timing attacks.
  """
  def valid_password?(%PotokIde.Accounts.Account{hashed_password: hashed_password}, password)
      when is_binary(hashed_password) and byte_size(password) > 0 do
    PotokIde.Accounts.Password.verify(password, hashed_password)
  end

  def valid_password?(_, _) do
    PotokIde.Accounts.Password.no_user_verify()
  end
end
