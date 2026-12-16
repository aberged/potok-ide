defmodule PotokIde.Social.AppViewer do
  @moduledoc """
  A profile that looks at groups through an app that is not one of Potok's
  builds (`AppBuilds.shipped?/1`).

  An app's code is written by those who may edit its group and runs for
  whoever opens it, so what Potok gives the app, its editors may come to have.
  The app therefore gets a closed group only when the viewer and every one of
  those editors see it (`Visibility.plain_groups/1`). The viewer is asked
  nothing: they could not judge the code either.

  `made_ids` are groups the app had in hand on this page and made or closed
  itself, so that it can finish what it began (`GroupLive.Show.AppApi`).
  """

  alias PotokIde.Social.{Access, Group, Profile}

  @enforce_keys [:profile, :editor_ids]
  defstruct [:profile, :editor_ids, made_ids: []]

  @type t :: %__MODULE__{
          profile: Profile.t(),
          editor_ids: [integer()],
          made_ids: [integer()]
        }

  @doc "`profile` as it looks through an app of `group`, with the group's editors as they are now."
  def new(%Profile{} = profile, %Group{} = group, made_ids \\ []) when is_list(made_ids) do
    %__MODULE__{
      profile: profile,
      editor_ids: Access.profile_ids_with_permission(group, :edit_group),
      made_ids: made_ids
    }
  end
end
