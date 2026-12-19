defmodule PotokIdeWeb.GroupLive.GroupMapFocusTest do
  @moduledoc """
  A place under a map app opens on the map of its group, not on the root's: the
  link over its description, the sheet over the map, and `?place=` on the map's
  page, which the map app reads from `map_config` as `focus`.
  """
  use PotokIdeWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import PotokIde.EventsFixtures

  alias PotokIde.Social
  alias PotokIde.Social.{AppBuilds, GroupAreas, GroupPlaces, GroupRoutes}

  @ns {45.25, 19.85}

  defp square({lat, lng}, half) do
    {:ok, area} =
      GroupAreas.decode(%{
        "type" => "Polygon",
        "coordinates" => [
          [
            [lng - half, lat - half],
            [lng + half, lat - half],
            [lng + half, lat + half],
            [lng - half, lat + half],
            [lng - half, lat - half]
          ]
        ]
      })

    area
  end

  defp map_group!(owner, members, html \\ AppBuilds.current_html("potok-mapa"), attrs \\ %{}) do
    group_with_members!(
      owner,
      members,
      Map.merge(
        %{
          "name" => "Mapa #{System.unique_integer([:positive])}",
          "description" => html,
          "description_format" => :html,
          "uses_api" => true,
          "is_public" => true,
          "home_page" => :description
        },
        attrs
      )
    )
  end

  defp placed_child!(owner, members, parent, attrs) do
    group_with_members!(
      owner,
      members,
      Map.merge(%{"is_public" => true, "description" => "Opis mesta"}, attrs)
      |> Map.put(:parent, parent)
    )
  end

  defp area_child!(owner, members, parent, area) do
    group = placed_child!(owner, members, parent, %{"name" => "Područje"})
    {:ok, group} = Social.update_group(owner, group, %{"area" => area})
    group
  end

  defp route_child!(owner, members, parent, points) do
    {:ok, route} = GroupRoutes.decode(%{"type" => "LineString", "coordinates" => points})
    group = placed_child!(owner, members, parent, %{"name" => "Ruta"})
    {:ok, group} = Social.update_group(owner, group, %{"route" => route})
    group
  end

  defp open_page(account, path) do
    {:ok, lv, _html} =
      build_conn()
      |> log_in_account(account)
      |> put_connect_params(%{"time_zone" => "Europe/Belgrade"})
      |> live(path)

    lv
  end

  defp map_config(lv) do
    render_hook(lv, "app_api", %{"method" => "map_config", "params" => %{}})
    assert_reply(lv, %{ok: true} = config)
    config
  end

  setup do
    {_owner_account, owner} = account_with_profile!("gmf-owner")
    {viewer_account, viewer} = account_with_profile!("gmf-viewer")
    {lat, lng} = @ns

    map = map_group!(owner, [viewer])

    place =
      placed_child!(owner, [viewer], map, %{
        "name" => "Pekara",
        "latitude" => lat + 0.01,
        "longitude" => lng + 0.01
      })

    area = area_child!(owner, [viewer], map, square(@ns, 0.05))

    route =
      route_child!(owner, [viewer], map, [
        [lng - 0.2, lat + 0.05],
        [lng - 0.1, lat + 0.06],
        [lng, lat + 0.05]
      ])

    hidden =
      placed_child!(owner, [], map, %{
        "name" => "Sakriveno",
        "latitude" => lat + 0.02,
        "longitude" => lng + 0.02,
        "is_public" => false,
        "inherits_members" => false
      })

    unplaced =
      placed_child!(owner, [viewer], map, %{
        "name" => "Bez mesta",
        "latitude" => nil,
        "longitude" => nil
      })

    grandchild =
      placed_child!(owner, [viewer], place, %{
        "name" => "Unuk",
        "latitude" => lat + 0.011,
        "longitude" => lng + 0.011
      })

    plain_parent =
      group_with_members!(owner, [viewer], %{"name" => "Obična", "is_public" => true})

    plain_place =
      placed_child!(owner, [viewer], plain_parent, %{
        "name" => "Mesto obične",
        "latitude" => lat + 0.03,
        "longitude" => lng + 0.03
      })

    %{
      owner: owner,
      viewer: viewer,
      viewer_account: viewer_account,
      map: map,
      place: place,
      area: area,
      route: route,
      hidden: hidden,
      unplaced: unplaced,
      grandchild: grandchild,
      plain_place: plain_place
    }
  end

  test "a place under a map links to the map of its parent, opened on the place", ctx do
    lv = open_page(ctx.viewer_account, ~p"/groups/#{ctx.place.id}/group_home")

    assert has_element?(
             lv,
             ~s{#group-location-map[href="/groups/#{ctx.map.id}?place=#{ctx.place.id}"]}
           )

    lv = open_page(ctx.viewer_account, ~p"/groups/#{ctx.area.id}/group_home")

    assert has_element?(
             lv,
             ~s{#group-location-map[href="/groups/#{ctx.map.id}?place=#{ctx.area.id}"]}
           )

    lv = open_page(ctx.viewer_account, ~p"/groups/#{ctx.route.id}/group_home")

    assert has_element?(
             lv,
             ~s{#group-location-map[href="/groups/#{ctx.map.id}?place=#{ctx.route.id}"]}
           )

    # A place whose parent is not a map keeps the map of the root.
    root = Social.get_root_group!()
    lv = open_page(ctx.viewer_account, ~p"/groups/#{ctx.plain_place.id}/group_home")

    assert has_element?(
             lv,
             ~s{#group-location-map[href="/groups/#{root.id}/map?place=#{ctx.plain_place.id}"]}
           )

    # A grandchild's parent has no map of its own either.
    lv = open_page(ctx.viewer_account, ~p"/groups/#{ctx.grandchild.id}/group_home")

    assert has_element?(
             lv,
             ~s{#group-location-map[href="/groups/#{root.id}/map?place=#{ctx.grandchild.id}"]}
           )
  end

  test "the sheet over the map links the same way", ctx do
    lv = open_page(ctx.viewer_account, ~p"/groups/#{ctx.map.id}?place=#{ctx.place.id}")

    render_hook(lv, "app_api", %{
      "method" => "show_group",
      "params" => %{"id" => ctx.place.id}
    })

    assert_reply(lv, %{ok: true})
    [sheet] = Enum.filter(live_children(lv), &String.starts_with?(&1.id, "group-sheet-lv-"))

    assert has_element?(
             sheet,
             ~s{#sheet-location-map[href="/groups/#{ctx.map.id}?place=#{ctx.place.id}"]}
           )
  end

  test "the map's page carries the place in map_config, and the map without ?place= has none",
       ctx do
    lv = open_page(ctx.viewer_account, ~p"/groups/#{ctx.map.id}?place=#{ctx.place.id}")
    config = map_config(lv)

    assert config.focus == %{
             id: ctx.place.id,
             lat: ctx.place.latitude,
             lng: ctx.place.longitude,
             shape: "point"
           }

    # An area and a route carry their boxes too.
    lv = open_page(ctx.viewer_account, ~p"/groups/#{ctx.map.id}?place=#{ctx.area.id}")
    focus = map_config(lv).focus
    area = GroupPlaces.child_with_place(ctx.viewer, ctx.map, ctx.area.id)
    assert %{id: id, shape: "area", bbox: bbox} = focus
    assert id == ctx.area.id
    assert bbox == GroupAreas.bbox(area)

    lv = open_page(ctx.viewer_account, ~p"/groups/#{ctx.map.id}?place=#{ctx.route.id}")
    focus = map_config(lv).focus
    route = GroupPlaces.child_with_place(ctx.viewer, ctx.map, ctx.route.id)
    assert %{id: id, shape: "route", bbox: bbox} = focus
    assert id == ctx.route.id
    assert bbox == GroupRoutes.bbox(route)

    # Without a link, the map opens where it always did.
    lv = open_page(ctx.viewer_account, ~p"/groups/#{ctx.map.id}")
    assert map_config(lv).focus == nil
  end

  test "a place the viewer cannot see, or is not the map's own, is no focus", ctx do
    for id <- [ctx.hidden.id, ctx.grandchild.id, ctx.unplaced.id, 999_999, "nije-broj"] do
      lv = open_page(ctx.viewer_account, ~p"/groups/#{ctx.map.id}?place=#{id}")
      assert map_config(lv).focus == nil, "place=#{id}"
    end
  end

  test "an older build of the map, another app or a parent the viewer cannot see keeps the root's map",
       ctx do
    root = Social.get_root_group!()

    old_map =
      map_group!(
        ctx.owner,
        [ctx.viewer],
        AppBuilds.current_html("potok-mapa") <> "\n<!-- stariji build -->"
      )

    old_place =
      placed_child!(ctx.owner, [ctx.viewer], old_map, %{
        "name" => "Staro mesto",
        "latitude" => 44.6,
        "longitude" => 20.2
      })

    # A map app of an older build does not read `focus` yet: the link stays on
    # the root's map until its editors refresh the app.
    lv = open_page(ctx.viewer_account, ~p"/groups/#{old_place.id}/group_home")

    assert has_element?(
             lv,
             ~s{#group-location-map[href="/groups/#{root.id}/map?place=#{old_place.id}"]}
           )

    lv = open_page(ctx.viewer_account, ~p"/groups/#{old_map.id}?place=#{old_place.id}")
    assert map_config(lv).focus == nil

    other_app = map_group!(ctx.owner, [ctx.viewer], AppBuilds.current_html("potok-glasanje"))

    other_place =
      placed_child!(ctx.owner, [ctx.viewer], other_app, %{
        "name" => "Mesto glasanja",
        "latitude" => 44.5,
        "longitude" => 20.1
      })

    lv = open_page(ctx.viewer_account, ~p"/groups/#{other_place.id}/group_home")

    assert has_element?(
             lv,
             ~s{#group-location-map[href="/groups/#{root.id}/map?place=#{other_place.id}"]}
           )

    # The viewer is not in the map, nor is it public: its own map is out of
    # reach, so the place is on the root's map.
    closed_map =
      map_group!(ctx.owner, [], AppBuilds.current_html("potok-mapa"), %{"is_public" => false})

    public_place =
      placed_child!(ctx.owner, [], closed_map, %{
        "name" => "Javno mesto",
        "latitude" => 44.4,
        "longitude" => 20.0
      })

    lv = open_page(ctx.viewer_account, ~p"/groups/#{public_place.id}/group_home")

    assert has_element?(
             lv,
             ~s{#group-location-map[href="/groups/#{root.id}/map?place=#{public_place.id}"]}
           )
  end
end
