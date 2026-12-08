defmodule PotokIde.Repo.Migrations.AddBudgetPreset do
  use Ecto.Migration

  # A group can start as a budget, with the Budžet app (income and expenses,
  # a plan, accounts, goals). No group has the kind yet, so nothing is written.
  def up do
    drop constraint(:groups, :groups_preset_check)

    create constraint(:groups, :groups_preset_check,
             check:
               "preset IN ('chat', 'folder', 'feed', 'polls', 'questionnaire', 'page', 'map', 'orders', 'site', 'budget')"
           )
  end

  # The groups made from it keep their app and lose only the kind.
  def down do
    execute "UPDATE groups SET preset = NULL WHERE preset = 'budget'"

    drop constraint(:groups, :groups_preset_check)

    create constraint(:groups, :groups_preset_check,
             check:
               "preset IN ('chat', 'folder', 'feed', 'polls', 'questionnaire', 'page', 'map', 'orders', 'site')"
           )
  end
end
