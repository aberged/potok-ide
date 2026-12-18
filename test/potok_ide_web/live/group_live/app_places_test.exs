defmodule PotokIdeWeb.GroupLive.AppPlacesTest do
  @moduledoc """
  What a map app gets from the App API: how to draw its pins
  (`map_config`), the placed sub-groups the viewer sees (`list_places`), a
  new place where the viewer taps (`create_place`), a sub-group's
  description over the app (`show_group`), and the root's map at a point the
  app keeps (`open_map`).
  """
  use PotokIdeWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import PotokIde.EventsFixtures, only: [account_with_profile!: 1, add_member!: 3]

  alias PotokIde.Repo
  alias PotokIde.Social

  alias PotokIde.Social.{
    AppBuilds,
    AppData,
    Group,
    GroupAreas,
    GroupPins,
    GroupPresets,
    GroupRoutes,
    GroupTemplates
  }

  setup do
    {owner_account, owner} = account_with_profile!("map-owner")
    {member_account, member} = account_with_profile!("map-member")
    {visitor_account, _visitor} = account_with_profile!("map-visitor")

    {:ok, map} =
      Social.create_group(owner, Social.get_root_group!(), %{
        "name" => "map-app",
        "description" => "<p>map</p>",
        "description_format" => :html,
        "uses_api" => true,
        "is_public" => true
      })

    add_member!(owner, map, member)

    %{
      owner_account: owner_account,
      member_account: member_account,
      visitor_account: visitor_account,
      owner: owner,
      member: member,
      map: map
    }
  end

  defp child!(owner, parent, attrs) do
    {:ok, group} =
      Social.create_group(
        owner,
        parent,
        Map.merge(
          %{
            "name" => "place-#{System.unique_integer([:positive])}",
            "description" => "Opis mesta",
            "description_format" => :markdown,
            "is_public" => true
          },
          attrs
        )
      )

    group
  end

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

  defp area_child!(owner, parent, area, attrs \\ %{}) do
    group = child!(owner, parent, attrs)
    {:ok, group} = Social.update_group(owner, group, %{"area" => area})
    group
  end

  defp open_map(conn, account, map) do
    {:ok, view, _html} = conn |> log_in_account(account) |> live(~p"/groups/#{map.id}/group_home")
    view
  end

  defp call(view, method, params \\ %{}) do
    render_hook(view, "app_api", %{"method" => method, "params" => params})
  end

  describe "map_config" do
    test "says where tiles come from, where the map opens and how pins look", ctx do
      view = open_map(build_conn(), ctx.owner_account, ctx.map)
      call(view, "map_config")

      assert_reply(view, %{ok: true} = config)
      assert config.tiles.url =~ ~r{/tiles/\{z\}/\{x\}/\{y\}\.png$}
      assert config.tiles.attribution =~ "OpenStreetMap"
      assert config.default_bounds == [[41.85, 18.82], [46.19, 23.01]]
      assert length(config.pins.icons) == length(GroupPins.icons())
      assert Enum.map(config.place_kinds, & &1.key) == GroupPresets.keys()
      assert config.can_create_places
      assert config.can_describe_places
      assert config.can_upload_place_media
      assert config.can_edit_view
    end

    test "a non-member of a public map may look, not add", ctx do
      view = open_map(build_conn(), ctx.visitor_account, ctx.map)
      call(view, "map_config")

      assert_reply(view, %{
        ok: true,
        can_create_places: false,
        can_describe_places: false,
        can_upload_place_media: false,
        can_edit_view: false
      })
    end

    test "a shipped map lets a place maker send pictures and videos", ctx do
      {:ok, _map} =
        Social.update_group(ctx.owner, ctx.map, %{
          "description" => AppBuilds.current_html("potok-mapa"),
          "description_format" => :html,
          "uses_api" => true
        })

      view = open_map(build_conn(), ctx.member_account, ctx.map)
      call(view, "map_config")

      assert_reply(view, %{ok: true, can_create_places: true, can_upload_place_media: true})
    end
  end

  describe "list_places" do
    test "gives the placed sub-groups right under the map that the viewer sees", ctx do
      shop =
        child!(ctx.owner, ctx.map, %{
          "latitude" => 44.8,
          "longitude" => 20.4,
          "pin_icon" => "shop"
        })

      closed =
        child!(ctx.owner, ctx.map, %{
          "latitude" => 45.2,
          "longitude" => 19.8,
          "is_public" => false,
          "inherits_members" => true
        })

      _unplaced = child!(ctx.owner, ctx.map, %{})
      _below = child!(ctx.owner, shop, %{"latitude" => 43.3, "longitude" => 21.9})

      member = open_map(build_conn(), ctx.member_account, ctx.map)
      call(member, "list_places")

      assert_reply(member, %{ok: true, truncated: false, places: places})
      assert Enum.map(places, & &1.id) == [shop.id, closed.id]

      assert %{lat: 44.8, lng: 20.4, pin: "shop", kind: "none", is_public: true} =
               Enum.find(places, &(&1.id == shop.id))

      assert %{pin: nil, is_public: false} = Enum.find(places, &(&1.id == closed.id))

      visitor = open_map(build_conn(), ctx.visitor_account, ctx.map)
      call(visitor, "list_places")

      assert_reply(visitor, %{ok: true, places: [%{id: shop_id}]})
      assert shop_id == shop.id
    end
  end

  describe "areas" do
    setup ctx do
      city = area_child!(ctx.owner, ctx.map, square({45.25, 19.85}, 0.2))
      quarter = area_child!(ctx.owner, ctx.map, square({45.25, 19.85}, 0.05))
      shop = child!(ctx.owner, ctx.map, %{"latitude" => 45.26, "longitude" => 19.86})
      far = child!(ctx.owner, ctx.map, %{"latitude" => 43.3, "longitude" => 21.9})
      # An area of another group: no place of this map, so it holds nothing here.
      _elsewhere = area_child!(ctx.owner, Social.get_root_group!(), square({45.25, 19.85}, 0.3))

      %{city: city, quarter: quarter, shop: shop, far: far}
    end

    test "list_places says which places are areas and which areas hold each place", ctx do
      view = open_map(build_conn(), ctx.member_account, ctx.map)
      call(view, "list_places")
      assert_reply(view, %{ok: true, places: places})

      by_id = Map.new(places, &{&1.id, &1})

      assert %{shape: "point", areas: areas} = by_id[ctx.shop.id]
      assert areas == [ctx.quarter.id, ctx.city.id]
      assert %{shape: "point", areas: []} = by_id[ctx.far.id]
      refute Map.has_key?(by_id[ctx.shop.id], :bbox)

      # The quarter lies in the city, not the city in the quarter its pin
      # falls in.
      assert %{shape: "area", areas: [city_id], bbox: [west, south, east, north], v: v} =
               by_id[ctx.quarter.id]

      assert city_id == ctx.city.id
      assert is_integer(v)
      assert_in_delta west, 19.8, 1.0e-6
      assert_in_delta south, 45.2, 1.0e-6
      assert_in_delta east, 19.9, 1.0e-6
      assert_in_delta north, 45.3, 1.0e-6
      assert %{shape: "area", areas: []} = by_id[ctx.city.id]
    end

    test "place_shapes gives the borders of this map's areas only", ctx do
      view = open_map(build_conn(), ctx.member_account, ctx.map)
      grandchild = area_child!(ctx.owner, ctx.city, square({45.25, 19.85}, 0.01))

      call(view, "place_shapes", %{
        "ids" => [ctx.city.id, grandchild.id, ctx.shop.id],
        "zoom" => 11
      })

      assert_reply(view, %{ok: true, level: 12, shapes: [shape]})
      assert shape.id == ctx.city.id

      assert %{"type" => "MultiPolygon", "coordinates" => [[ring]]} =
               shape.geojson |> Jason.encode!() |> Jason.decode!()

      assert length(ring) == 5

      call(view, "place_shapes", %{"ids" => "x", "zoom" => 11})
      assert_reply(view, %{ok: false, error: "invalid_place"})
    end
  end

  describe "routes" do
    setup ctx do
      quarter = area_child!(ctx.owner, ctx.map, square({45.25, 19.85}, 0.05))

      {:ok, line} =
        GroupRoutes.decode(%{
          "type" => "LineString",
          "coordinates" => [[19.6, 45.25], [19.86, 45.26], [19.95, 45.25]]
        })

      walk = child!(ctx.owner, ctx.map, %{})
      {:ok, walk} = Social.update_group(ctx.owner, walk, %{"route" => line})

      %{quarter: quarter, walk: walk}
    end

    test "list_places says which places are routes, how long, and which areas they pass through",
         ctx do
      view = open_map(build_conn(), ctx.member_account, ctx.map)
      call(view, "list_places")
      assert_reply(view, %{ok: true, places: places})

      by_id = Map.new(places, &{&1.id, &1})

      # Its pin, its start, is west of the quarter; its line runs through it.
      assert %{
               shape: "route",
               lat: 45.25,
               lng: 19.6,
               areas: areas,
               bbox: bbox,
               v: v,
               length: length
             } =
               by_id[ctx.walk.id]

      assert areas == [ctx.quarter.id]
      assert bbox == [19.6, 45.25, 19.95, 45.26]
      assert is_integer(v)
      assert is_integer(length) and length > 27_000
      assert %{shape: "area"} = by_id[ctx.quarter.id]
    end

    test "place_shapes gives a route's line", ctx do
      view = open_map(build_conn(), ctx.member_account, ctx.map)
      call(view, "place_shapes", %{"ids" => [ctx.walk.id, ctx.quarter.id], "zoom" => 12})
      assert_reply(view, %{ok: true, level: 12, shapes: shapes})

      by_id = Map.new(shapes, &{&1.id, &1.geojson |> Jason.encode!() |> Jason.decode!()})

      assert %{"type" => "MultiLineString", "coordinates" => [[[19.6, 45.25] | _]]} =
               by_id[ctx.walk.id]

      assert %{"type" => "MultiPolygon"} = by_id[ctx.quarter.id]
    end
  end

  describe "create_place" do
    test "makes a sub-group from a preset where the viewer tapped, and the map hears of it",
         ctx do
      view = open_map(build_conn(), ctx.member_account, ctx.map)

      call(view, "create_place", %{
        "name" => "Pekara",
        "kind" => "chat",
        "lat" => 44.81,
        "lng" => 20.46,
        "pin" => "food"
      })

      assert_reply(view, %{ok: true, place: %{id: id, name: "Pekara", kind: "chat", pin: "food"}})

      group = Repo.get!(Group, id)
      assert group.parent_id == ctx.map.id
      assert group.creator_id == ctx.member.id
      assert group.preset == :chat
      assert {group.latitude, group.longitude} == {44.81, 20.46}
      assert group.is_public == GroupPresets.defaults("chat", ctx.map)["is_public"]

      assert_push_event(view, "app_children_changed", %{host: "page"})
    end

    test "takes integers for coordinates and the viewer's choice of audience", ctx do
      view = open_map(build_conn(), ctx.owner_account, ctx.map)

      call(view, "create_place", %{
        "name" => "Trg",
        "kind" => "page",
        "lat" => 44,
        "lng" => 20,
        "is_public" => true
      })

      assert_reply(view, %{ok: true, place: %{id: id, lat: 44.0, lng: 20.0, is_public: true}})
      assert Repo.get!(Group, id).is_public
    end

    test "refuses a kind, a place or a pin it does not know", ctx do
      view = open_map(build_conn(), ctx.owner_account, ctx.map)

      for params <- [
            %{"name" => "x", "kind" => "castle", "lat" => 44, "lng" => 20},
            %{"name" => "x", "kind" => "chat", "lat" => 91, "lng" => 20},
            %{"name" => "x", "kind" => "chat", "lat" => "44", "lng" => 20},
            %{"name" => "  ", "kind" => "chat", "lat" => 44, "lng" => 20},
            %{"name" => "x", "kind" => "chat", "lat" => 44, "lng" => 20, "pin" => "unicorn"}
          ] do
        call(view, "create_place", params)
        assert_reply(view, %{ok: false, error: "invalid_place"})
      end
    end

    test "starts the place with the description written from a template", ctx do
      view = open_map(build_conn(), ctx.member_account, ctx.map)

      description = ~s(<!--potok-post {"v":1,"template":"custom:1"}-->\n<h2>Rupa</h2>)

      call(view, "create_place", %{
        "name" => "Rupa u putu",
        "kind" => "chat",
        "lat" => 45.25,
        "lng" => 19.84,
        "description" => description,
        "description_format" => "html"
      })

      assert_reply(view, %{ok: true, place: %{id: id}})
      group = Repo.get!(Group, id)
      assert group.description == description
      assert group.description_format == :html
    end

    test "takes a markdown description when no format is given", ctx do
      view = open_map(build_conn(), ctx.member_account, ctx.map)

      call(view, "create_place", %{
        "name" => "Rupa",
        "kind" => "chat",
        "lat" => 45.25,
        "lng" => 19.84,
        "description" => "**Rupa** u putu"
      })

      assert_reply(view, %{ok: true, place: %{id: id}})
      group = Repo.get!(Group, id)
      assert group.description == "**Rupa** u putu"
      assert group.description_format == :markdown
    end

    test "refuses a description in a format it does not know, or for an app's kind", ctx do
      view = open_map(build_conn(), ctx.owner_account, ctx.map)

      for params <- [
            %{
              "name" => "x",
              "kind" => "chat",
              "lat" => 44,
              "lng" => 20,
              "description" => "opis",
              "description_format" => "textile"
            },
            %{"name" => "x", "kind" => "chat", "lat" => 44, "lng" => 20, "description" => 7},
            %{
              "name" => "x",
              "kind" => "feed",
              "lat" => 44,
              "lng" => 20,
              "description" => "<p>opis</p>",
              "description_format" => "html"
            }
          ] do
        call(view, "create_place", params)
        assert_reply(view, %{ok: false, error: "invalid_place"})
      end

      assert [] = Social.list_child_groups(ctx.map)
    end

    test "a member who may add a place reads the map's templates and renders one", ctx do
      {:ok, template} =
        GroupTemplates.create(ctx.owner, ctx.map, %{
          "name" => "Rupa",
          "fields" => [%{"label" => "Opis", "kind" => "textarea", "required" => true}],
          "html" => "<p>{{opis|paragraphs}}</p>"
        })

      view = open_map(build_conn(), ctx.member_account, ctx.map)

      call(view, "list_templates")
      assert_reply(view, %{ok: true, templates: [%{id: id, name: "Rupa"}]})
      assert id == "custom:#{template.id}"

      call(view, "render_template", %{"id" => id, "fields" => %{"opis" => "Rupa u putu"}})
      assert_reply(view, %{ok: true, description: description, missing: []})
      assert description =~ "<p>Rupa u putu</p>"
      assert description =~ ~s("template":"custom:#{template.id}")
    end

    test "only whoever may make a sub-group here adds a place", ctx do
      view = open_map(build_conn(), ctx.visitor_account, ctx.map)
      call(view, "create_place", %{"name" => "x", "kind" => "chat", "lat" => 44, "lng" => 20})

      assert_reply(view, %{ok: false, error: "forbidden"})
    end
  end

  describe "media of a place" do
    test "a place maker sends a picture before the place exists", ctx do
      {:ok, _map} =
        Social.update_group(ctx.owner, ctx.map, %{
          "description" => AppBuilds.current_html("potok-mapa"),
          "description_format" => :html,
          "uses_api" => true
        })

      view = open_map(build_conn(), ctx.member_account, ctx.map)

      call(view, "prepare_upload", %{
        "image" => true,
        "name" => "rupa.png",
        "size" => 900,
        "type" => "image/png"
      })

      assert_reply(view, %{ok: true, ref: ref})
      assert is_binary(ref)

      config = AppData.get_config(ctx.map, nil)
      assert is_integer(config.data["files"]["public"])

      public = Repo.get!(Group, config.data["files"]["public"])
      assert public.parent_id == ctx.map.id
    end

    test "an app that is not Potok's map takes no place media from a member", ctx do
      view = open_map(build_conn(), ctx.member_account, ctx.map)

      call(view, "prepare_upload", %{
        "image" => true,
        "name" => "rupa.png",
        "size" => 900,
        "type" => "image/png"
      })

      assert_reply(view, %{ok: false, error: "forbidden"})
    end
  end

  describe "show_group" do
    test "opens a sub-group's description over the app, and closing tells the app", ctx do
      place = child!(ctx.owner, ctx.map, %{"latitude" => 44.8, "longitude" => 20.4})
      view = open_map(build_conn(), ctx.member_account, ctx.map)

      call(view, "show_group", %{"id" => place.id})
      assert_reply(view, %{ok: true})

      assert has_element?(view, "#group-sheet")
      assert has_element?(view, "#group-sheet-title", place.name)
      assert has_element?(view, "#group-sheet-open[href='/groups/#{place.id}']")

      view |> element("#group-sheet-close") |> render_click()

      refute has_element?(view, "#group-sheet")
      assert_push_event(view, "group_sheet_closed", %{id: id, host: "page"})
      assert id == place.id
    end

    test "reaches only a sub-group right under the app that the viewer sees", ctx do
      place = child!(ctx.owner, ctx.map, %{})
      below = child!(ctx.owner, place, %{})

      closed =
        child!(ctx.owner, ctx.map, %{"is_public" => false, "inherits_members" => false})

      view = open_map(build_conn(), ctx.member_account, ctx.map)

      for id <- [below.id, closed.id, ctx.map.id] do
        call(view, "show_group", %{"id" => id})
        assert_reply(view, %{ok: false, error: "not_found"})
      end

      refute has_element?(view, "#group-sheet")
    end
  end

  describe "open_map" do
    test "takes the viewer to the root's map at the point, with the group and the words", ctx do
      root = Social.get_root_group!()
      view = open_map(build_conn(), ctx.member_account, ctx.map)

      call(view, "open_map", %{"lat" => 45.1234567, "lng" => 19.9, "label" => "  Kod česme  "})

      assert_redirect(
        view,
        ~p"/groups/#{root.id}/map?#{[point: "45.123457,19.9", group: ctx.map.id, label: "Kod česme"]}"
      )

      # The group's own place stays as it was.
      assert Social.get_group!(ctx.map.id).latitude == nil
    end

    test "goes without words when there are none", ctx do
      root = Social.get_root_group!()
      view = open_map(build_conn(), ctx.member_account, ctx.map)

      call(view, "open_map", %{"lat" => 44, "lng" => 20.5, "label" => " "})

      assert_redirect(view, ~p"/groups/#{root.id}/map?#{[point: "44.0,20.5", group: ctx.map.id]}")
    end

    test "refuses a point out of range or not in numbers", ctx do
      view = open_map(build_conn(), ctx.member_account, ctx.map)

      for params <- [
            %{"lat" => 91, "lng" => 0},
            %{"lat" => 45, "lng" => -181},
            %{"lat" => "45.1", "lng" => 19.9},
            %{"lng" => 19.9}
          ] do
        call(view, "open_map", params)
        assert_reply(view, %{ok: false, error: "invalid_place"})
      end
    end
  end
end
