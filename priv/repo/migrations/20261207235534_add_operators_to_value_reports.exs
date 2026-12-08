defmodule PotokIde.Repo.Migrations.AddOperatorsToValueReports do
  use Ecto.Migration

  # A report also goes to Potok's system administrators when its reporter
  # sends it to them or no group above has an admin (`ValueReports`). They
  # dismiss it for themselves: a group admin's dismissal does not close it
  # for them, nor theirs for the admins.
  def change do
    alter table(:value_reports) do
      add :to_operators, :boolean, null: false, default: false
      add :operator_dismissed_at, :utc_datetime
      add :operator_dismissed_by_id, references(:profiles, on_delete: :nilify_all)
    end

    create index(:value_reports, [:id],
             where: "to_operators AND operator_dismissed_at IS NULL",
             name: :value_reports_open_for_operators_index
           )
  end
end
