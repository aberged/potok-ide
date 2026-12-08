defmodule PotokIde.Repo.Migrations.AddOperatorMeasures do
  use Ecto.Migration

  def change do
    # The measures of the system administrators, the log `/mere` shows. What
    # a measure took away is gone, so its group and message are only ids and
    # the group's name as it was; the people stay while their profiles do.
    create table(:operator_measures) do
      add :kind, :string, null: false
      add :rule, :string
      add :note, :text
      add :actor_profile_id, references(:profiles, on_delete: :nilify_all)
      add :actor_account_id, references(:accounts, on_delete: :nilify_all)
      add :target_profile_id, references(:profiles, on_delete: :nilify_all)
      add :value_id, :bigint
      add :group_id, :bigint
      add :group_name, :string
      add :group_public, :boolean
      add :accounts_count, :integer
      add :suspended_until, :utc_datetime

      timestamps(type: :utc_datetime, updated_at: false)
    end

    create index(:operator_measures, [:target_profile_id])
    create index(:operator_measures, [:actor_profile_id])
    create index(:operator_measures, [:actor_account_id])

    # A suspended account has no session and cannot sign in: until
    # `suspended_until`, or for good when it is nil.
    alter table(:accounts) do
      add :suspended_at, :utc_datetime
      add :suspended_until, :utc_datetime
    end
  end
end
