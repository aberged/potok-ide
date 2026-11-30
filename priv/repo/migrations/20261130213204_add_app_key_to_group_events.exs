defmodule PotokIde.Repo.Migrations.AddAppKeyToGroupEvents do
  use Ecto.Migration

  # An app's own key for an event it keeps in its group's calendar
  # (`PotokIde.Events.AppEvents`), such as a round of Naručivanje's handout:
  # unique in one group, so the app finds the event again by the key and a
  # call sent twice makes no second one. Events people add have none, and an
  # app reaches no event without a key.
  def change do
    alter table(:group_events) do
      add :app_key, :string
    end

    create constraint(:group_events, :group_events_app_key_check,
             check: "app_key IS NULL OR char_length(app_key) BETWEEN 1 AND 64"
           )

    create unique_index(:group_events, [:group_id, :app_key],
             where: "app_key IS NOT NULL",
             name: :group_events_group_app_key_index
           )
  end
end
