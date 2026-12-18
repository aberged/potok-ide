defmodule PotokIde.Version do
  @moduledoc """
  Which version of Potok is running: the number in `mix.exs`, raised in the
  commit that ships (`0.1.0` → `0.1.1`), and on Fly the deployment that
  brought it.

  A deploy runs from a git worktree, where `.git` is a file pointing out of
  the directory sent to the build, so the image carries no commit and the
  number in `mix.exs` is what every page can read the same way.
  """

  @app :potok_ide

  @doc "The version of Potok this code is, e.g. `\"0.1.0\"`."
  def vsn do
    case Application.spec(@app, :vsn) do
      nil -> "dev"
      vsn -> to_string(vsn)
    end
  end

  @doc """
  The deployment on Fly this machine came with, as `FLY_IMAGE_REF` names it
  (`deployment-01J…`), nil elsewhere. `rel/env.sh.eex` takes the same
  variable for `RELEASE_NODE`.
  """
  def deploy do
    case System.get_env("FLY_IMAGE_REF") do
      nil ->
        nil

      ref ->
        ref
        |> String.split("@")
        |> hd()
        |> String.split(":")
        |> List.last()
        |> blank_to_nil()
    end
  end

  defp blank_to_nil(""), do: nil
  defp blank_to_nil(value), do: value
end
