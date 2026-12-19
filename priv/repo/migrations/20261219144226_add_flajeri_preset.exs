defmodule PotokIde.Repo.Migrations.AddFlajeriPreset do
  use Ecto.Migration

  # A group can start as evidence of handed-out flyers, with the Flajeri app
  # (streets, house numbers and mailboxes, and how many flyers were left at
  # each address). No group has the kind yet, so nothing is written.
  def up do
    drop constraint(:groups, :groups_preset_check)

    create constraint(:groups, :groups_preset_check,
             check:
               "preset IN ('chat', 'folder', 'feed', 'polls', 'questionnaire', 'page', 'map', 'orders', 'site', 'budget', 'projekti', 'flajeri')"
           )
  end

  # The groups made from it keep their app and lose only the kind.
  def down do
    execute "UPDATE groups SET preset = NULL WHERE preset = 'flajeri'"

    drop constraint(:groups, :groups_preset_check)

    create constraint(:groups, :groups_preset_check,
             check:
               "preset IN ('chat', 'folder', 'feed', 'polls', 'questionnaire', 'page', 'map', 'orders', 'site', 'budget', 'projekti')"
           )
  end
end
