defmodule PotokIde.Repo.Migrations.AddProjectsPreset do
  use Ecto.Migration

  # A group can start as a board of projects and tasks, with the Projekti app
  # (columns, due dates, checklists, comments). No group has the kind yet, so
  # nothing is written.
  def up do
    drop constraint(:groups, :groups_preset_check)

    create constraint(:groups, :groups_preset_check,
             check:
               "preset IN ('chat', 'folder', 'feed', 'polls', 'questionnaire', 'page', 'map', 'orders', 'site', 'budget', 'projekti')"
           )
  end

  # The groups made from it keep their app and lose only the kind.
  def down do
    execute "UPDATE groups SET preset = NULL WHERE preset = 'projekti'"

    drop constraint(:groups, :groups_preset_check)

    create constraint(:groups, :groups_preset_check,
             check:
               "preset IN ('chat', 'folder', 'feed', 'polls', 'questionnaire', 'page', 'map', 'orders', 'site', 'budget')"
           )
  end
end
