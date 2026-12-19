# Map

Places on groups (a point, an area or a route), the pins they show, the root's map of every placed group, the Map app and its sheet, event places, and the tool that imports areas from GeoJSON. The user-facing description, in Serbian, is [docs/mapa.md](/docs/mapa.md); this note is about how it is built and where it bites.

## A group's place

A group has a pin (`latitude`, `longitude`) and, optionally, a shape: an area (`groups.area`, PostGIS `MultiPolygon`, [group_areas.ex](/lib/potok_ide/social/group_areas.ex)) or a route (`groups.route`, `MultiLineString`, [group_routes.ex](/lib/potok_ide/social/group_routes.ex)). Whoever may `edit_group` sets it on the Location card of the edit tab ([location_editor.ex](/lib/potok_ide_web/live/group_live/show/location_editor.ex), [location_picker.js](/assets/js/location_picker.js)).

- **Every shape keeps a pin**, so every query about places works by the pin. The server sets it: inside an area with `ST_MaximumInscribedCircle` (`GroupAreas.pin_inside/1`), at the start of a route (`GroupRoutes.start/1`), both through `put_pin/1` in `Social.update_group/3`.
- **Point, area or route, never area and route.** `groups_area_check` (area ⇒ pin) and `groups_route_check` (route ⇒ pin and no area). `Group.update_changeset/2` (`one_shape/1`) force-writes the other shape to nil when one is set, so the row never holds both even when the other was not loaded.
- **Limits:** an area takes at most 10,000 points in 100 parts and less than 180° of width; a route the same counts with at least two points per part, and may cross itself or close into a loop.
- **Shapes are heavy, so they load on demand.** `area` and `route` are `load_in_query: false`; `Social.load_area/1` reads them. `update_group` loads them before building the changeset, otherwise clearing a shape is "no change" and does nothing.
- **Postgres keeps what maps ask most** as generated columns: `area_size`, `area_west/south/east/north`, `area_span`, `route_length` (metres, `ST_Length(route::geography)`), `route_west/…/north`, `route_span`, and `name_folded`. All are `writable: :never`, so no query reads a whole border for a size or a box.
- **The border and the line do not go through the edit form.** `phx-change` sends every field on every key, which would resend thousands of points. The picker pushes `edit_group_area` / `edit_group_route`; Show checks it at once (pin, length, the areas around) and keeps one draft in `@edit_group_shape` (`nil`, `{:ok, shape}` or `{:error, :area | :route, reason}`), which `put_shape_draft/2` merges into validate and save so the save bar sees it. Discarding pushes `location_reset`.
- **Route drawing:** `RouteEditor extends AreaEditor` ([route_editor.js](/assets/js/route_editor.js), [area_editor.js](/assets/js/area_editor.js)) through the `renderFixed`/`makeShape`/`cornerHtml` hooks. Files are read in the browser: GeoJSON for areas; GPX, KML (not KMZ) and GeoJSON for routes ([route_files.js](/assets/js/route_files.js)). Segments are straight: no street routing, no outside service.
- **Distances** are written by `PotokIdeWeb.Distance` ("1,3 km", decimal separator from `pgettext("decimal separator", ".")`).

### What lies in an area

A group lies in an area when its pin is inside the border, and for an area group only a **bigger** area can hold it (`area_size` comparison, `larger_than` in `GroupAreas.areas_at/4`). Without that rule a city's centre pin falls inside one of its quarters and the city "lies in" the quarter. A route lies in every area it **passes through** (`GroupAreas.areas_along/3`, `ST_Intersects`), not only the one its start is in. The same rule is in `GroupAreas.containing/3`, `GroupAreas.among/1` (for the Map app), the root map's area filter (`map_inside_areas_sql`) and the client's band test.

### Traps

- PostGIS needs `geo_postgis` with `PotokIde.PostgresTypes` and `config :geo_postgis, json_library: Jason`: its default is Poison.
- The `postgis` extension has to be enabled on a database before the first migration that uses it; on Fly Managed Postgres that is a dashboard or `fly mpg` step, not something the migration can do.
- `ST_Simplify` drops a short loop as NULL: lines use `ST_Simplify(route, tol, true)` (keep collapsed parts). Borders use `ST_SimplifyPreserveTopology`.
- The page's sticky header covers the top of the Location map: browser clicks there land on the edit tabs. Centre the map first.
- The editors draw non-interactive paths (`.potok-area-edit`, `.potok-route-edit`), not `path.leaflet-interactive`; a test click on a route needs a point on the line (its box centre misses).

## Pins

[group_pins.ex](/lib/potok_ide/social/group_pins.ex) is the catalogue (`{key, heroicon, tone}`, in sections: places and services, community and events, nature and sights, reports and safety); [pin_icons.ex](/lib/potok_ide_web/pin_icons.ex) reads the Heroicons paths, names them and draws the pin (`pin/1`, `group_pin/1`).

- `Group.pin_icon` is nil (show the kind, as the avatar does), `"picture"` (the group's picture) or an icon key. A key is a plain string checked in Elixir, so a new pin needs no migration; an unknown key shows as the kind.
- Each tone carries white glyphs at 4.5:1 or more in both themes.
- **Kind mark:** a pin the group picked (an icon or its picture) carries the kind's small glyph top right, from Heroicons 16/solid like the avatar's `-micro` (`PinIcons.mark/1`, `<g data-pin-mark>`, placed by `mark_transform`). A pin by kind is already the kind, and kind `"none"` has no mark. A closed group's lock is top left, mirroring the avatar (privacy left, kind right).
- Apps get the whole catalogue with `map_config` (`PinIcons.catalogue/0`), so a new icon needs no app build. [root_map.js](/assets/js/root_map.js) and the Map app draw pins the same way.
- `municipality` (in places) and `local_community` (in community) are the pins `AreaImport` gives; `route` is for route groups.

## The root's map

The root has its own tab `/groups/:root/map` ([root_map_state.ex](/lib/potok_ide_web/live/group_live/show/root_map_state.ex), [root_map_tab.ex](/lib/potok_ide_web/live/group_live/show/root_map_tab.ex), hook [root_map.js](/assets/js/root_map.js)): every group with a place the viewer sees, at any depth. That is why the Map preset is not offered at the root (`GroupPresets.keys_for/1`): it shows only direct children.

**Server-side clusters.** The browser asks only for its view (`root_map_view`, 300/min per viewer). `Social.list_map_cells/4` groups the kept groups into a Web Mercator grid of about 64 px cells in SQL: a cell with one group returns its pin, any other a cluster with a count, bounds and tone counts. A view is a few hundred markers however many groups exist. A fixed grid still puts clusters of neighbouring cells on top of each other, so `root_map.js` merges markers that would overlap (biggest first, `MERGE_GAP` 8 px; a pin is measured from its visual centre, half its height above the tip). Clusters draw a ring split by the tones inside (`ringGradient`, shared with the Map app).

**One set for everything.** `map_placed/4` builds one `placed` CTE with only the filters picked, and the pins, borders, lines, total, "show all" extent, the list of a crowded spot (`list_map_spot/4`) and the areas a tap finds (`list_map_areas_at/5`) all read it. `load_map/3` runs the extent and the view in one transaction.

- An area or a route is **only the shape of its group**: the filters and the "public groups" switch keep it or drop it like any group. Its pin gathers into clusters like any pin; its border (or line) is drawn as well once it is at least 64 px wide on screen, two pins wide (`GroupAreas.min_span/1`, `area_span`/`route_span`).
- The view is one statement: cells (`'c'`, by `in_box`), the 300 biggest drawn areas (`'a'`), the 150 widest drawn routes (`'r'`, a budget of its own: NULL `area_size` sorts first and would push out every area if they shared one) and the total (`'t'`).
- The chosen areas of the area filter are context (`ctx: true`, outline plus mask) and never in the set. `?route=ID`, `?place=ID` and `?event=ID` draw their shape whatever the filters.
- Filters: public groups (shared with the sub-groups tab), membership/own/followed, kind (including `"app"` and `"none"`), name, pins (several at once, `root_map_pin`), areas, and time by creation (`COALESCE(published_at, inserted_at)`, as in Feed) or by last message (`last_value_at`): 24 h, 7/30 days, 12 months, any, or a from-to range. The map opens on any time. Only the public switch is remembered; the layers (places, areas, routes) are kept in localStorage by the hook.
- Threads, direct conversations and records (`external_key`) are never on the root map; the indexes it reads (`groups_place_index`, `groups_pin_index`) do not hold records.
- The empty state has several reasons (`RootMapState.empty_reason/2`) and offers the fix (any time, show public groups). It closes with an × (`#root-map-empty-close`) and comes back with the next count.
- No live updates: the map refreshes when it moves, a filter changes or the tab opens again.
- A card laid over the map's bottom (`#root-map-here`, `#root-map-spot`, `#root-map-focus`) would cover Leaflet's zoom buttons and attribution: a MutationObserver sets `--map-cover` and `.leaflet-bottom` moves above it.

**Borders and lines** come once per level of detail (`root_map_shapes`, levels 6..16, simplified to ~0.75 px, at most 100 ids a request) as `Jason.Fragment` GeoJSON, and the browser keeps them. `GroupAreas.shapes/4` goes through [area_shapes.ex](/lib/potok_ide/social/area_shapes.ex): an ETS table of up to 64 MB, least recently used out, keyed by id, `updated_at`, size and level, so an edit twice in one second is still made again. Simplifying a big border per request cost more than the rest of the view.

**Area bands.** When an area holds a drawn area (that one's pin inside it, it the bigger one), its border also gets a wide soft band under every area, so a municipality's border still shows where its local communities' borders lie exactly on it. It is computed in the browser on the simplified shapes it already has (`contains`, `holderIds`); the server is untouched. Band: polygon copy, `fill: false`, `interactive: false`, weight 8, own pane `potokAreaBands` at z 340 under the areas (350); stroke-opacity 0.3 light, 0.45 dark (`.potok-area-band`). Chosen and event shapes take no part. The Map app does the same from `place.areas`.

**Search** is one folded name search ([name_search.ex](/lib/potok_ide/social/name_search.ex)): both sides through the SQL function `potok_fold`, the name kept in `groups.name_folded`, so Cyrillic finds Latin and diacritics do not matter. The root map uses `NameSearch.wide_term/1` (three letters or more, trigram index); see [performance](performance.md).

Measured on a dev database with ~4,200 placed groups: view at zoom 7 in 19 ms, count with an area filter 207 → 5 ms after the one-set rewrite, borders from the cache 2–3 ms against ~100 ms simplified per request.

### Traps

- `map_placed` SQL uses named `$params` through [map_sql.ex](/lib/potok_ide/social/map_sql.ex) (`MapSql.bind/2`): never count `$1..$18` by hand.
- Do not give the map queries a `cache_statement` name: their text changes with the filters.
- They run through `Repo.with_statement_timeout/3` (4 s, JIT off) and return `{:error, :timeout}` instead of holding a connection.
- Colocated hooks are named by module: the choice menus shared by the map and sub-groups tabs live in `Show.ChoiceMenus` for that reason.
- Leaflet's tile pane has no size: a Playwright wait for it needs `state: 'attached'`.
- A viewer in no group sees nothing until the public switch (`#root-map-public-toggle`) is on; a localStorage guess does nothing in a test.

## Links to one place

`?place=ID` (a group's place, pin with a pulsing ring `.potok-focus-ring`, static under reduced motion; an area or route outlined), `?event=ID` (an event's place plus a card `#root-map-focus`), `?point=LAT,LNG&group=ID&label=TEXT` (a point an app keeps, `open_map`). `event` beats `place`, `place` beats `point`. A group or event the viewer cannot see changes nothing; a cancelled event shows nothing. An event's own area or route is fetched once with `root_map_focus_shape`.

A place's page links to its **parent's map** when that parent is a map app Potok ships in its newest build (`GroupPlaces.map_parent/2`: `AppBuilds.status(parent.description)` is `{:current, "potok-mapa"}` and the viewer sees the parent): `/groups/P?place=G` for a point, an area or a route alike; otherwise the root's links stay (`?area=`, `?route=`, `?place=`). An older map build ignores `focus`, so a group whose map is outdated keeps the root's link until an editor refreshes the app. `GroupDescriptionTab.location/2` decides both, and the sheet over a map shows the same link.

On a map's own page `GroupLive.Show` reads `?place=ID` (`map_place_focus/2`): only a signed-in viewer, a current shipped map build, and a direct sub-group with a place the viewer sees (`GroupPlaces.child_with_place/3`, records included, threads and direct conversations out) give `{id, lat, lng, shape, bbox?}`; `map_config` returns it as `focus` and nil otherwise. No App API method or SDK listener was added: the existing `getMapConfig` carries it. The map app starts fitted to it and marks its pin (`.pm-focus-ring`, as on the root's map) without opening the sheet; a place gathered into a cluster opens that cluster's list instead.

Trap: the calendar also reads `?event=`, and Show's tab-change branch calls both `CalendarState.assign_params` and `RootMapState.assign_params`. The root map reads its focus params only when `active_tab == "map"` and the group is the root; the map app's page reads `place` only for a map, so the two do not collide. The map app reads `focus` each time it loads, so returning to the description tab reloads it and focuses the place again while the address still holds `?place=`.

## Event places

An event's place is words (`location`), and it can also stand on a map ([event.ex](/lib/potok_ide/events/event.ex), [events.ex](/lib/potok_ide/events.ex)): at a group's place (`group_events.place_group_id`, nilify on delete) or at a place of its own (a point, an area or a route), never both (`group_events_place_check`, `group_events_shape_check`). See [calendar](calendar.md).

- **A picked group stays a link**, so the event follows the group when it moves. `Events.place/2` is the only reader: it shows the group only to those who see it, otherwise only the words. `:place_group` is never preloaded for display.
- `check_place` accepts a new `place_group_id` only for a group the author sees with a place; an unchanged link survives even when this editor cannot see it (another member picked it).
- The group menu (`GroupPlaces.search/4`) lists the nearest first from the event's point, the chosen group or the calendar group's pin, 20 rows with distances; without a point, own groups then by name. Picking a group fills the words only when they are blank or equal to the previous group's name.
- An own area or route gets its pin by the same `GroupAreas.put_pin`/`GroupRoutes.put_pin`. `lock_event!` select-merges the shapes so a change of place knows what to clear; `Events.load_shape/1` loads them for the form. `CalendarState` keeps a shape draft like Show's (`calendar_place_area`, `calendar_place_route`, `calendar_place_mode`), never in the form's fields. `LocationEditor.picker_attrs/1` gives the picker its event names, so the group card and the event form share the same component.
- The `.ics` file gets a `GEO` line.

### Traps

- KNN: `ORDER BY pin <-> point, g.id` makes Postgres sort every row and compute the select list (geography `ST_Distance`) for each: ~380 ms against 14 ms with the `<->` key alone over ~4,200 places. Order by the index expression only.
- Form place state lives in always-rendered fields. Server picks merge strings into `calendar_form.params` and drop `_unused_<key>`; never `put_change`, because Ecto drops a change equal to the data and the old param comes back.
- Inserting a function component between another component's `attr`s and its `def` steals those attrs (compile warning "missing required attribute").
- Do not edit a migration that may already have run on someone's database; add a new one.

## The Map app and its sheet

The Map app is its own repository (`potok-mapa`, a `potok-vite` app with Leaflet and supercluster); its build is frozen into [priv/apps/mapa.html](/priv/apps/mapa.html) and taken with the `app-build` skill. It shows the **direct** sub-groups of its group. App API calls: `map_config`, `list_places` (all at once up to 2,000, otherwise by view with server cells, `mode: "view"`), `list_places_at`, `place_shapes` (100 ids, direct children only), `create_place` (20/h, for whoever may make sub-groups), `show_group`, `open_map` ([app_api.ex](/lib/potok_ide_web/live/group_live/show/app_api.ex)). See [apps](apps.md).

**Tiles** come through Potok, `/tiles/:z/:x/:y.png` ([map_tiles.ex](/lib/potok_ide/map_tiles.ex), [map_tile_controller.ex](/lib/potok_ide_web/controllers/map_tile_controller.ex)), from OpenStreetMap: an app frame sends no `Referer`, which OSM asks of web maps; OSM never sees who looks; and the source can change without touching any app. Each tile is kept a week (OSM's policy) on the machine's disk (`RenderCache`) and in the files bucket under `tiles/` (shared by all machines), fetched once however many ask at the same moment. The User-Agent names the site only (`Potok/1.0 (+https://potok.rs)`); never put a person's email in it.

**The sheet.** `showGroup(id)` opens the sub-group's description over the map in a top-layer dialog of the page (`Show.GroupSheet`) holding a nested LiveView bound to that group ([sheet.ex](/lib/potok_ide_web/live/group_live/sheet.ex)); guests get [guest_sheet.ex](/lib/potok_ide_web/live/group_live/guest_sheet.ex). Every App API call is bound to `socket.assigns.group`, so a form or poll inside the sheet works with the sub-group's rights and the map never runs another app's code. An iframe of an embed route was rejected: Show's mount side effects, Android back sees only top-document dialogs, navigation breakouts. `push_navigate` from the nested LiveView navigates the page. The root map's tap opens the same sheet (`Social.get_visible_group_below/3` allows any depth under the root).

### Traps

- A nested LiveView rendered after the parent's mount gets nothing from the parent's assigns (`assign_new` finds nothing). Its session is only what `live_render(session:)` passes, signed: Show passes account, profile, parent, locale and time zone, and Sheet checks visibility again.
- A nested LiveView may not call `get_connect_params` (it raises), hence `PollsState.init_dialog/1`.
- `push_event` reaches every hook of the page: app pushes carry `host` (`"page"`/`"sheet"`, `AppHost.push/3`) and `GroupAppFrame` takes only its own. A view also finds the file inputs of views nested in it, so the sheet's upload is `:sheet_app_file`; its emoji picker is `sheet-reaction-picker`, and `reaction_picker.js` answers only triggers inside its own LiveView (`[data-phx-session]`).
- Leaflet 1.9's `package.json` names only the UMD build: esbuild's dynamic import must target `leaflet/dist/leaflet-src.esm.js` or `L.map` is undefined (only a browser shows it).
- App builds may not use dynamic import: the build wrapper inlines one script.
- `gettext("Location")` was already "Mesto" (calendar): the card is `pgettext("map", "Location")`.
- `mix potok.sync_apps` copies every app's `dist`; a stale or foreign build of another app can land in `priv/apps`. Check `git status` after it.

## Importing areas

[area_import.ex](/lib/potok_ide/social/area_import.ex) and `mix potok.import_areas` ([potok.import_areas.ex](/lib/mix/tasks/potok.import_areas.ex)) bring the features of a GeoJSON file in as groups: one group under the root per value of a parent property (`--parent-key`), with the union of its features as its area, and under it one group per feature (`--name-key`). Both are public `page` groups with the `municipality` / `local_community` pins, made by a dedicated profile (`--account`, `--username`) that becomes member and admin of each, so no person's groups and unread counts carry thousands of them.

- Names become title case in Latin (`title_case/1`); short words stay lower case, but not "do", which is a valley in "Suvi Do".
- The union drops slivers: parts and holes under 0.01 km², and holes narrower than 50 m on average (2 × area / perimeter), which are thin gaps between neighbours that do not quite meet. Real enclaves are far wider and stay. A union over 10,000 points is simplified with a growing tolerance until it fits.
- An invalid border is mended with `ST_MakeValid` when that gives a polygon; the report counts parents, children, created, reused, areas, repaired and failed.
- Running it again is safe: a group of the same name under the same parent by the same profile is taken again, and a border is written only where there is none. `--remove` (or `AreaImport.remove/1`) takes it all away.
- On a release there is no Mix: copy the file to the machine and call `AreaImport.start/4` over `bin/potok_ide rpc`; it runs under `PotokIde.TaskSupervisor`, so a dropped connection does not stop it, and logs "Area import done" with its report.

### Traps

- `create_group` does not cast `area`: create the group first, then `update_group` with the area and pin.
- A full import inside a test sandbox holds its connection for minutes: give it `ownership_timeout: :infinity`.
- From Git Bash, `/tmp/...` arguments to `fly ssh sftp` or `rpc` are rewritten into Windows paths: run them from PowerShell or set `MSYS_NO_PATHCONV=1`.
