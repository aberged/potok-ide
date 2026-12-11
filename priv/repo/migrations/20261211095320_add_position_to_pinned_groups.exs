defmodule PotokIde.Repo.Migrations.AddPositionToPinnedGroups do
  use Ecto.Migration

  # Where a profile puts each of its pinned groups in the strip of the root's
  # page and in its column of groups (`PotokIde.Social.PinnedGroups`); a drag
  # there writes these places. The pins kept so far keep the order they were
  # pinned in, which was the order of their ids.
  def up do
    alter table(:pinned_groups) do
      add :position, :integer, null: false, default: 0
    end

    execute """
    UPDATE pinned_groups AS p
    SET position = numbered.place
    FROM (
      SELECT id, row_number() OVER (PARTITION BY profile_id ORDER BY id) - 1 AS place
      FROM pinned_groups
    ) AS numbered
    WHERE numbered.id = p.id
    """

    create index(:pinned_groups, [:profile_id, :position])
  end

  def down do
    drop index(:pinned_groups, [:profile_id, :position])

    alter table(:pinned_groups) do
      remove :position
    end
  end
end
