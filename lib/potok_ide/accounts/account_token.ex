defmodule PotokIde.Accounts.AccountToken do
  use Ecto.Schema
  import Ecto.Query
  alias PotokIde.Accounts.AccountToken

  @hash_algorithm :sha256
  @rand_size 32

  # It is very important to keep the magic link token expiry short,
  # since someone with access to the email may take over the account.
  @magic_link_validity_in_minutes 15
  # An unconfirmed account was made by an invitation, which people often open
  # hours or days later. Such an account has no password, and its link still
  # works only once.
  @invitation_validity_in_days 7
  @change_email_validity_in_days 7
  @session_validity_in_days 14
  # A link that deletes the account (`PotokIde.Accounts.Deletion`): sent to the
  # address on the account, and opened soon after it was asked for.
  @delete_validity_in_minutes 60

  schema "accounts_tokens" do
    field :token, :binary
    field :context, :string
    field :sent_to, :string
    field :authenticated_at, :utc_datetime
    belongs_to :account, PotokIde.Accounts.Account

    timestamps(type: :utc_datetime, updated_at: false)
  end

  def magic_link_validity_in_minutes, do: @magic_link_validity_in_minutes
  def invitation_validity_in_days, do: @invitation_validity_in_days
  def change_email_validity_in_days, do: @change_email_validity_in_days
  def session_validity_in_days, do: @session_validity_in_days
  def delete_validity_in_minutes, do: @delete_validity_in_minutes

  @doc """
  Generates a token that will be stored in a signed place,
  such as session or cookie. As they are signed, those
  tokens do not need to be hashed.

  The reason why we store session tokens in the database, even
  though Phoenix already provides a session cookie, is because
  Phoenix's default session cookies are not persisted, they are
  simply signed and potentially encrypted. This means they are
  valid indefinitely, unless you change the signing/encryption
  salt.

  Therefore, storing them allows individual account
  sessions to be expired. The token system can also be extended
  to store additional data, such as the device used for logging in.
  You could then use this information to display all valid sessions
  and devices in the UI and allow users to explicitly expire any
  session they deem invalid.
  """
  def build_session_token(account) do
    token = :crypto.strong_rand_bytes(@rand_size)
    dt = account.authenticated_at || DateTime.utc_now(:second)

    {token,
     %AccountToken{token: token, context: "session", account_id: account.id, authenticated_at: dt}}
  end

  @doc """
  Checks if the token is valid and returns its underlying lookup query.

  The query returns the account found by the token, if any, along with the token's creation time.

  The token is valid if it matches the value in the database and it has
  not expired (after @session_validity_in_days).
  """
  def verify_session_token_query(token) do
    now = DateTime.utc_now(:second)

    query =
      from token in by_token_and_context_query(token, "session"),
        join: account in assoc(token, :account),
        where: token.inserted_at > ago(@session_validity_in_days, "day"),
        # A suspended account has no session (`Accounts.suspended?/1`).
        where:
          is_nil(account.suspended_at) or
            (not is_nil(account.suspended_until) and account.suspended_until <= ^now),
        select: {%{account | authenticated_at: token.authenticated_at}, token.inserted_at}

    {:ok, query}
  end

  @doc """
  Builds a token and its hash to be delivered to the account's email.

  The non-hashed token is sent to the account email while the
  hashed part is stored in the database. The original token cannot be reconstructed,
  which means anyone with read-only access to the database cannot directly use
  the token in the application to gain access. Furthermore, if the account changes
  their email in the system, the tokens sent to the previous email are no longer
  valid.

  Users can easily adapt the existing code to provide other types of delivery methods,
  for example, by phone numbers.
  """
  def build_email_token(account, context) do
    build_hashed_token(account, context, account.email)
  end

  defp build_hashed_token(account, context, sent_to) do
    token = :crypto.strong_rand_bytes(@rand_size)
    hashed_token = :crypto.hash(@hash_algorithm, token)

    {Base.url_encode64(token, padding: false),
     %AccountToken{
       token: hashed_token,
       context: context,
       sent_to: sent_to,
       account_id: account.id
     }}
  end

  @doc """
  Checks if the token is valid and returns its underlying lookup query.

  If found, the query returns a tuple of the form `{account, token}`.

  The given token is valid if it matches its hashed counterpart in the
  database. A sign-in link (`context` "login") works for
  #{@magic_link_validity_in_minutes} minutes. An invitation (`context`
  "invite", which people often open hours or days later) works for
  #{@invitation_validity_in_days} days, and only while the account stays
  unconfirmed.
  """
  def verify_magic_link_token_query(token) do
    case Base.url_decode64(token, padding: false) do
      {:ok, decoded_token} ->
        hashed_token = :crypto.hash(@hash_algorithm, decoded_token)

        query =
          from token in AccountToken,
            join: account in assoc(token, :account),
            where: token.token == ^hashed_token and token.context in ["login", "invite"],
            where:
              (token.context == "login" and
                 token.inserted_at > ago(^@magic_link_validity_in_minutes, "minute")) or
                (token.context == "invite" and is_nil(account.confirmed_at) and
                   token.inserted_at > ago(^@invitation_validity_in_days, "day")),
            where: token.sent_to == account.email,
            select: {account, token}

        {:ok, query}

      :error ->
        :error
    end
  end

  @doc """
  Checks if the token is valid and returns its underlying lookup query.

  The query returns the account_token found by the token, if any.

  This is used to validate requests to change the account
  email.
  The given token is valid if it matches its hashed counterpart in the
  database and if it has not expired (after @change_email_validity_in_days).
  The context must always start with "change:".
  """
  def verify_change_email_token_query(token, "change:" <> _ = context) do
    case Base.url_decode64(token, padding: false) do
      {:ok, decoded_token} ->
        hashed_token = :crypto.hash(@hash_algorithm, decoded_token)

        query =
          from token in by_token_and_context_query(hashed_token, context),
            where: token.inserted_at > ago(@change_email_validity_in_days, "day")

        {:ok, query}

      :error ->
        :error
    end
  end

  @doc """
  Checks a link that deletes an account and returns its lookup query, which
  returns `{account, token}`. The link works for
  #{@delete_validity_in_minutes} minutes, and only while the account keeps the
  address it was sent to. Its context is `"delete"`.
  """
  def verify_delete_token_query(token) do
    case Base.url_decode64(token, padding: false) do
      {:ok, decoded_token} ->
        hashed_token = :crypto.hash(@hash_algorithm, decoded_token)

        query =
          from token in by_token_and_context_query(hashed_token, "delete"),
            join: account in assoc(token, :account),
            where: token.inserted_at > ago(^@delete_validity_in_minutes, "minute"),
            where: token.sent_to == account.email,
            select: {account, token}

        {:ok, query}

      :error ->
        :error
    end
  end

  defp by_token_and_context_query(token, context) do
    from AccountToken, where: [token: ^token, context: ^context]
  end
end
