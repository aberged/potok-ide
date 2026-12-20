// Potok app SDK, loaded first inside the sandboxed iframe of `uses_api`
// groups (see `Components.app_frame/1`). It talks to the parent page's
// `GroupAppFrame` hook over postMessage; the server re-checks every call.
//
//   await potok.insertValue({score: 10})
//   const {values, has_more} = await potok.listValues({afterId: lastSeenId})
//   potok.onNewValue(value => render(value))
//
// `window.__potokLegacy` keeps the pre-sandbox API working:
// `document.getElementById("group-panel-description").potok.insertGroupValue(...)`.
//
// A site the description holds in a frame of its own talks to the SDK the
// same way, one level in (see "A site in a frame of the app's own" below).

import { windowOpener } from "./app_window"
import { homePath, sitePath } from "./site_path"

const CALL_TIMEOUT_MS = 10_000
const LEGACY_PAGE_SIZE = 200
const LEGACY_MAX_ROWS = 5_000
const STORAGE_SAVE_DELAY_MS = 200

let nextCallId = 1
const pendingCalls = new Map()
// listener -> whether it gets the values of every app in the group.
const newValueListeners = new Map()
const pollListeners = new Set()
const waitingListeners = new Set()
const subgroupListeners = new Set()
const sheetListeners = new Set()
const linkListeners = new Set()
const pageListeners = new Set()
// listener -> the collection it follows (null: all of them).
const collectionListeners = new Map()
// The app's live room: messages from the others, and who is in it.
const broadcastListeners = new Set()
const presenceListeners = new Set()
// call id -> progress callback of a file on its way.
const uploadProgress = new Map()

// A group has one app per description: "" for the default description, an
// alternative description's id otherwise. Values carry it as `description_id`.
const ownAppId = document.querySelector('meta[name="potok-app"]')?.content ?? ""
const ownValue = value => String(value?.description_id ?? "") === ownAppId

// The page listens only to the document it put here itself, which it knows by
// this key, and what it says comes by a port that goes away with the document
// (see `app_bridge.js`). The key is out of the document before the app's own
// code runs.
const keyTag = document.querySelector('meta[name="potok-frame"]')
const frameKey = keyTag?.content ?? ""
keyTag?.remove()

const toPage = (message, transfer = []) =>
  window.parent.postMessage({...message, potok: 1, key: frameKey}, "*", transfer)

const sayHello = () => {
  const {port1, port2} = new MessageChannel()
  port1.onmessage = event => handlePageMessage(event.data)
  toPage({event: "hello"}, [port2])
}

// The frame can start before the page's LiveView has connected and mounted
// the hook, so calls wait for its "ready", the answer to our "hello". A hook
// that comes later than the "hello" asks for another one ("knock").
let markParentReady
const parentReady = new Promise(resolve => { markParentReady = resolve })

// In Potok's phone app the WebView opens no windows, so a link to a new tab
// (every link of an app, by `<base target="_blank">`) or `window.open` would
// lead the page instead, which the sandbox refuses: nothing happened. There
// the page's "ready" says `native`, and such a link goes to the page, which
// opens it as it opens a link in the chat. On the web nothing changes.
let nativeApp = false
const LINK_PROTOCOLS = /^(https?|mailto|tel):$/i

const ownFrame = name =>
  Array.from(document.querySelectorAll("iframe[name]")).find(frame => frame.name === name)

const opensWindow = target => {
  const name = String(target ?? "").trim()
  if (name.toLowerCase() === "_blank") return true
  if (name === "" || name.startsWith("_")) return false

  // A frame of the app's own keeps the links that name it.
  return !ownFrame(name)
}

const outsideUrl = href => {
  try {
    const url = new URL(href, document.baseURI)
    return LINK_PROTOCOLS.test(url.protocol) ? url.href : null
  } catch (_error) {
    return null
  }
}

const openOutside = url => toPage({event: "open_link", url})

// On `window`, so the app's own handlers come first: a click it took for
// itself stays its own.
window.addEventListener("click", event => {
  if (!nativeApp || event.defaultPrevented || event.button !== 0) return

  const link = event.target?.closest?.("a[href], area[href]")
  if (!link || link.hasAttribute("download")) return

  const target = link.getAttribute("target") ?? document.querySelector("base[target]")?.getAttribute("target")
  if (!opensWindow(target)) return

  // An SVG link keeps its address in `href.baseVal`.
  const url = outsideUrl(typeof link.href === "string" ? link.href : link.href?.baseVal)
  if (!url) return

  event.preventDefault()
  openOutside(url)
})

window.open = windowOpener({
  open: window.open.bind(window),
  ownWindow: name => (name.toLowerCase() === "_self" ? window : ownFrame(name)?.contentWindow),
  sendOut: address => {
    const href = nativeApp ? outsideUrl(address) : null
    if (href) openOutside(href)
    return href !== null
  },
})

// A sandboxed frame has an opaque origin, so reading `localStorage` throws.
// Apps get an in-memory Storage instead: the parent keeps `localStorage` per
// group, sends it with "ready" and saves it again after every change.
const memoryStorage = onChange => {
  const items = new Map()

  const storage = {
    get length() { return items.size },
    key: index => Array.from(items.keys())[index] ?? null,
    getItem: key => items.get(String(key)) ?? null,
    setItem(key, value) {
      items.set(String(key), String(value))
      onChange()
    },
    removeItem(key) {
      items.delete(String(key))
      onChange()
    },
    clear() {
      items.clear()
      onChange()
    },
  }

  return {items, storage}
}

let storageSaveTimer = null

const saveLocalStorage = () => {
  clearTimeout(storageSaveTimer)
  storageSaveTimer = null

  void parentReady.then(() =>
    toPage({event: "storage", items: Object.fromEntries(local.items)})
  )
}

const local = memoryStorage(() => {
  clearTimeout(storageSaveTimer)
  storageSaveTimer = setTimeout(saveLocalStorage, STORAGE_SAVE_DELAY_MS)
})

const session = memoryStorage(() => {})

const installStorage = (name, storage) => {
  try {
    void window[name]
  } catch (_error) {
    Object.defineProperty(window, name, {value: storage, configurable: true})
  }
}

installStorage("localStorage", local.storage)
installStorage("sessionStorage", session.storage)

// Apps often save state right before `location.reload()`.
window.addEventListener("pagehide", () => {
  if (storageSaveTimer) saveLocalStorage()
})

let storageSeeded = false

const seedLocalStorage = snapshot => {
  if (storageSeeded || !snapshot || typeof snapshot !== "object") return
  storageSeeded = true

  // Writes made before "ready" win over the saved copy.
  Object.entries(snapshot).forEach(([key, value]) => {
    if (typeof value === "string" && !local.items.has(key)) local.items.set(key, value)
  })
}

// Same daisyUI theme as the page around the frame ("system" has no attribute).
const applyTheme = theme => {
  if (typeof theme === "string" && theme) {
    document.documentElement.setAttribute("data-theme", theme)
  } else {
    document.documentElement.removeAttribute("data-theme")
  }
}

const subgroupPage = options => ({
  limit: options.limit ?? null,
  before_id: options.beforeId ?? options.before_id ?? null,
  from: options.from ?? null,
  to: options.to ?? null,
  around_id: options.aroundId ?? null,
  brief: options.brief === true,
})

// `under`: the group the calls on the groups below act in, one or two levels
// below the app's: its id, or the name of a direct sub-group (".site"). A site
// keeps its sections in its `.site` and its articles in those sections; left
// out, the app's group.
const underParam = options => (options?.under == null ? {} : {under: options.under})

// `root`: a direct sub-group (its id or name) that stands for the app's group,
// as a site's `.site` holds its sections.
const rootParam = options => (options?.root == null ? {} : {root: options.root})

// When a draft opens by itself: `publishAt` (ISO 8601 with a zone, or null to
// take the time away) and `publishAs` (`{isPublic, inheritsMembers}`, both
// true by default). Left out, nothing changes.
const publishParams = ({publishAt, publishAs} = {}) =>
  publishAt === undefined
    ? {}
    : {
        publish_at: publishAt,
        publish_public: publishAs?.isPublic !== false,
        publish_inherits: publishAs?.inheritsMembers !== false,
      }

// Calls whose answer depends on the viewer, who can take as long as they
// like, or on a file on its way: they wait without a timeout.
const WAITING_METHODS = new Set([
  "pick_emoji",
  "complete_task",
  "upload_file",
  "upload_image",
  "upload_media",
  "upload_document",
])

// Calls that carry a file (`uploadFile`).
const FILE_METHODS = new Set(["upload_file", "upload_image", "upload_media", "upload_document"])

// `file` goes along with the call.
const call = (method, params = {}, {waits = WAITING_METHODS.has(method), file = null, onProgress = null} = {}) =>
  new Promise((resolve, reject) => {
    const id = nextCallId++

    const timer = waits
      ? null
      : setTimeout(() => {
          pendingCalls.delete(id)
          reject(new Error(`potok.${method} timed out`))
        }, CALL_TIMEOUT_MS)

    pendingCalls.set(id, {resolve, timer})
    if (typeof onProgress === "function") uploadProgress.set(id, onProgress)

    const message = file ? {id, method, params, file} : {id, method, params}
    void parentReady.then(() => toPage(message))
  })

// A site in a frame of the app's own: `<iframe src="https://...">` in the
// description. Its parent is this frame, not the page, and it inherits the
// sandbox, so it has no origin to check and no way to the page of its own.
// The SDK answers it as the page answers the SDK: its "hello" gets "ready"
// with the theme and the language, every theme change follows, and its calls
// go on to the page, though only the methods the description lists on the
// frame (`data-potok-api="current_profile list_values"`). Whatever document
// stands in that frame gets the same, so a site keeps other hosts' pages out
// of it, and the list is as short as the site's work allows.
const siteFrames = new Set()

const siteFrameOf = source =>
  Array.from(document.querySelectorAll("iframe")).find(frame => frame.contentWindow === source) ?? null

const siteMethods = frame => (frame.dataset.potokApi ?? "").split(/[\s,]+/).filter(Boolean)

// "*" is required: the site's origin is opaque, as the app's own is to the page.
const postToSite = (frame, message) => frame.contentWindow?.postMessage(message, "*")

// The frames that said "hello" and still stand in the description.
const liveSiteFrames = () => {
  siteFrames.forEach(frame => {
    if (!frame.isConnected) siteFrames.delete(frame)
  })

  return Array.from(siteFrames)
}

// What the page pushes goes on to the sites that may make a call that reads
// the same thing; `readers` null sends to all of them.
const SITE_EVENT_READERS = {
  new_value: ["list_values"],
  app_value: ["list_values"],
  poll_changed: ["list_polls", "get_poll"],
  children_changed: ["list_children", "list_subgroups", "list_places"],
  waiting_changed: ["list_waiting"],
  group_sheet_closed: ["show_group"],
  broadcast: ["join_live"],
  presence: ["join_live"],
}

const postToSites = (message, readers = null) => {
  liveSiteFrames().forEach(frame => {
    const methods = readers && siteMethods(frame)
    if (!readers || readers.some(method => methods.includes(method))) postToSite(frame, message)
  })
}

// A site's page. A frame that the description marks with `data-potok-api`
// (even an empty one) and that has a web address is a site whose page Potok
// remembers: the site reports where its reader is ("page"), the SDK keeps it
// in the app's own `localStorage` copy, under PAGE_KEY and the frame's
// address, and the next time Potok builds the frame (another tab, another
// language, a reconnect) it opens there. A link may name a page too
// (`?page=`, in "ready"), which wins for the first such frame, and the page's
// address follows that frame's reader ("site_page"), so a shared address opens
// the same chapter. A page is only ever a path of the frame's own site
// (`sitePath`).
//
// Until the page's "ready" says where to go, such a frame waits with no
// address, or its first page would flash first; after HOLD_MS it loads its
// own, and a "ready" that comes later still takes a reader who has not moved
// to the remembered page. The page's LiveView may take a few seconds to
// connect. A frame is never sent somewhere while it is on its way elsewhere:
// Chrome can leave a frame of another site blank when its address changes
// mid-load, so the waiting frame is a fresh copy with no address, and a frame
// that must go somewhere else is replaced by a copy that goes there.
const PAGE_KEY = "__potok_page__:"
const HOLD_MS = 3000
// frame -> {home, placed, path}: its address in the description, whether it
// has been sent somewhere, and the path it was sent to or last reported.
const sitePages = new WeakMap()
let readyPage = null
let pageReady = false

const isPageSite = frame =>
  frame instanceof HTMLIFrameElement &&
  frame.hasAttribute("data-potok-api") &&
  /^https?:\/\//i.test(frame.getAttribute("src") || "")

const pageSites = () =>
  Array.from(document.querySelectorAll("iframe")).filter(frame => sitePages.has(frame))

const placeSite = (frame, {again = false} = {}) => {
  const state = sitePages.get(frame)
  if (!state || (state.placed && !again)) return

  const linked = pageSites()[0] === frame ? sitePath(readyPage, state.home) : null
  const kept = sitePath(local.items.get(PAGE_KEY + state.home), state.home)
  const path = linked ?? kept ?? homePath(state.home)
  const target = new URL(path, state.home).href

  // A late "ready" does not move a reader who has gone on by now.
  if (again && state.placed && state.path !== homePath(state.home)) return

  state.placed = true

  // The frame may have loaded before it could be held, and its site already
  // said it stands there: another `src` would load it again and lose a click.
  if (state.path === path) return

  state.path = path
  sendSite(frame, state, target)
}

// The frame's first address, or a copy of the frame with that address.
const sendSite = (frame, state, target) => {
  const current = frame.getAttribute("src")
  if (current === target) return

  if (current === null) {
    frame.setAttribute("src", target)
    return
  }

  const copy = frame.cloneNode(false)
  copy.setAttribute("src", target)
  sitePages.set(copy, state)
  frame.replaceWith(copy)
}

const holdSite = frame => {
  if (sitePages.has(frame) || !isPageSite(frame)) return

  const state = {home: frame.getAttribute("src"), placed: false, path: null}

  if (pageReady) {
    sitePages.set(frame, state)
    placeSite(frame)
    return
  }

  // A copy with no address waits; the frame itself, already on its way to
  // its first page, goes with all it started.
  const waiting = frame.cloneNode(false)
  waiting.removeAttribute("src")
  sitePages.set(waiting, state)
  frame.replaceWith(waiting)
}

const holdSites = root => {
  if (root instanceof HTMLIFrameElement) holdSite(root)
  root.querySelectorAll?.("iframe").forEach(holdSite)
}

new MutationObserver(records => {
  records.forEach(record => record.addedNodes.forEach(holdSites))
}).observe(document.documentElement, {childList: true, subtree: true})

document.addEventListener("DOMContentLoaded", () => holdSites(document))

setTimeout(() => {
  if (!pageReady) pageSites().forEach(frame => placeSite(frame))
}, HOLD_MS)

const placeSites = page => {
  readyPage = typeof page === "string" ? page : null
  const late = !pageReady
  pageReady = true
  pageSites().forEach(frame => placeSite(frame, {again: late}))
}

// The site says where its reader is.
const sitePageMoved = (frame, page) => {
  const state = sitePages.get(frame)
  if (!state) return

  const path = sitePath(page, state.home)
  if (!path) return

  state.placed = true
  state.path = path

  // Before "ready" the remembered page is not known yet: the page the frame
  // opened on while it waited must not take its place.
  if (!pageReady) return

  // Saved at once, not after the usual pause: the reader may leave the page
  // right after a link took them on.
  local.storage.setItem(PAGE_KEY + state.home, path)
  saveLocalStorage()

  if (pageSites()[0] === frame) {
    const atHome = path === homePath(state.home)
    void parentReady.then(() =>
      toPage({event: "site_page", page: atHome ? null : path})
    )
  }
}

const handleSiteMessage = event => {
  const message = event.data

  if (!message || message.potok !== 1 || !event.source) return

  // Only a frame right in this document is a site: one further in is not.
  const frame = siteFrameOf(event.source)
  if (!frame) return

  if (message.event === "page") {
    if (siteFrames.has(frame)) sitePageMoved(frame, message.page)
    return
  }

  // The site's link to a new tab, in the phone app (see `nativeApp`).
  if (message.event === "open_link") {
    const url = nativeApp && siteFrames.has(frame) && typeof message.url === "string" ? outsideUrl(message.url) : null
    if (url) openOutside(url)
    return
  }

  if (message.event === "hello") {
    siteFrames.add(frame)

    void parentReady.then(() =>
      postToSite(frame, {
        potok: 1,
        event: "ready",
        theme: document.documentElement.getAttribute("data-theme"),
        lang: document.documentElement.lang,
        methods: siteMethods(frame),
        app: ownAppId,
        native: nativeApp,
      })
    )
    return
  }

  if (typeof message.id !== "number" || typeof message.method !== "string") return

  const reply = result => postToSite(frame, {potok: 1, id: message.id, ...result})

  if (!siteMethods(frame).includes(message.method)) {
    reply({ok: false, error: "not_listed"})
    return
  }

  const carriesFile = FILE_METHODS.has(message.method)
  const params = message.params
  const isObject = params !== null && typeof params === "object" && !Array.isArray(params)

  call(message.method, isObject ? params : {}, {
    file: carriesFile ? (message.file ?? null) : null,
    onProgress: carriesFile
      ? progress => postToSite(frame, {potok: 1, event: "upload_progress", id: message.id, progress})
      : null,
  }).then(reply, () => reply({ok: false, error: "timeout"}))
}

// A page that was open since before the port was there still speaks to the
// window; the page is the only one who can, as it is the frame's parent.
window.addEventListener("message", event => {
  if (event.source === window.parent) handlePageMessage(event.data)
  else handleSiteMessage(event)
})

const handlePageMessage = message => {
  if (!message || message.potok !== 1) return

  if (message.event === "knock") {
    sayHello()
    return
  }

  if (message.event === "ready") {
    nativeApp = message.native === true
    seedLocalStorage(message.storage)
    applyTheme(message.theme)
    placeSites(message.page)
    markParentReady()
    postToSites({potok: 1, event: "theme", theme: message.theme ?? null})
    return
  }

  if (message.event === "theme") {
    applyTheme(message.theme)
    postToSites({potok: 1, event: "theme", theme: message.theme ?? null})
    return
  }

  // Values pushed while the page was offline never arrive, and apps load
  // their data once, so the app starts again (the old hook re-ran its scripts).
  // A description that only holds a site has nothing of its own to start
  // again: the site hears of it and stays on the page its reader is on.
  if (message.event === "reconnected") {
    if (liveSiteFrames().length > 0 && !document.querySelector("#group-panel-description script")) {
      postToSites({potok: 1, event: "reconnected"})
    } else {
      window.location.reload()
    }
    return
  }

  // Values in a collection come as `app_value`, to those the rules allow.
  const siteReaders = SITE_EVENT_READERS[message.event]

  if (Array.isArray(siteReaders) && !(message.event === "new_value" && message.value?.collection != null)) {
    postToSites(message, siteReaders)
  }

  if (message.event === "children_changed") {
    subgroupListeners.forEach(listener => {
      try {
        listener()
      } catch (error) {
        console.error(error)
      }
    })
    return
  }

  if (message.event === "linked_group") {
    linkListeners.forEach(listener => {
      try {
        listener({group_id: message.group_id ?? null, entry: message.entry ?? null})
      } catch (error) {
        console.error(error)
      }
    })
    return
  }

  if (message.event === "page") {
    pageListeners.forEach(listener => {
      try {
        listener({page: message.page ?? null, entry: message.entry ?? null})
      } catch (error) {
        console.error(error)
      }
    })
    return
  }

  if (message.event === "group_sheet_closed") {
    sheetListeners.forEach(listener => {
      try {
        listener(message.id)
      } catch (error) {
        console.error(error)
      }
    })
    return
  }

  if (message.event === "waiting_changed") {
    waitingListeners.forEach(listener => {
      try {
        listener()
      } catch (error) {
        console.error(error)
      }
    })
    return
  }

  if (message.event === "poll_changed") {
    pollListeners.forEach(listener => {
      try {
        listener(message.id)
      } catch (error) {
        console.error(error)
      }
    })
    return
  }

  if (message.event === "broadcast") {
    tellLive(broadcastListeners, message.message)
    return
  }

  if (message.event === "presence") {
    tellLive(presenceListeners, message.profiles || [])
    return
  }

  if (message.event === "app_value") {
    const change = message.change || {}

    collectionListeners.forEach((collection, listener) => {
      if (collection !== null && collection !== change.collection) return

      try {
        listener(change)
      } catch (error) {
        console.error(error)
      }
    })
    return
  }

  if (message.event === "upload_progress") {
    const listener = uploadProgress.get(message.id)

    try {
      listener?.(message.progress)
    } catch (error) {
      console.error(error)
    }
    return
  }

  if (message.event === "new_value") {
    // Values in a collection come as `app_value`, to those the rules allow.
    if (message.value?.collection != null) return

    const own = ownValue(message.value)

    newValueListeners.forEach((allApps, listener) => {
      if (!own && !allApps) return

      try {
        listener(message.value)
      } catch (error) {
        console.error(error)
      }
    })

    if (own) window.dispatchEvent(new CustomEvent("phx:new_data_value", {detail: message.value}))
    return
  }

  const pending = pendingCalls.get(message.id)
  if (!pending) return

  pendingCalls.delete(message.id)
  uploadProgress.delete(message.id)
  clearTimeout(pending.timer)

  const {potok: _version, id: _id, ...reply} = message
  pending.resolve(reply)
}

sayHello()

const toData = data => (typeof data === "string" ? data : JSON.stringify(data ?? {}))

const tellLive = (listeners, payload) => {
  listeners.forEach(listener => {
    try {
      listener(payload)
    } catch (error) {
      console.error(error)
    }
  })
}

const listParams = (options = {}) => ({
  limit: options.limit ?? null,
  offset: options.offset ?? null,
  after_id: options.afterId ?? options.after_id ?? null,
  before_id: options.beforeId ?? options.before_id ?? null,
  search_field: options.searchField ?? options.search_field ?? null,
  search_value: options.searchValue ?? options.search_value ?? null,
  order_by: options.orderBy ?? options.order_by ?? null,
  order_dir: options.orderDir ?? options.order_dir ?? null,
  scope: options.scope ?? null,
  collection: options.collection ?? null,
  mine: options.mine === true,
  total: options.total === true,
  match: options.match ?? null,
})

// What an app may set on a group below it. A field left out stays as it is;
// `lat` and `lng` both null take its place on a map away, `pin` null shows its
// kind's. `inheritRoleKeys` (keys from `listRoles`) narrows inheriting to the
// members who hold one of those roles here; empty takes them all.
const childParams = ({name, description, descriptionFormat, isPublic, inheritsMembers, inheritRoleKeys, picture, lat, lng, pin, under} = {}) =>
  Object.fromEntries(
    Object.entries({
      name,
      description,
      description_format: descriptionFormat,
      is_public: isPublic,
      inherits_members: inheritsMembers,
      inherit_role_keys: inheritRoleKeys,
      picture,
      lat,
      lng,
      pin,
      under,
    }).filter(([_field, value]) => value !== undefined)
  )

// A child of `createChildren`: what `childParams` takes, and the app's `key`.
const newChildParams = ({key, ...attrs} = {}) => ({
  ...childParams(attrs),
  ...(key === undefined ? {} : {key}),
})

// The filters of a big map's view, or of the spot of a cluster.
const placeFilters = ({search, pins} = {}) => ({
  ...(typeof search === "string" && search.trim() !== "" ? {search} : {}),
  ...(Array.isArray(pins) && pins.length > 0 ? {pins} : {}),
})

const potok = {
  // With `{collection}` the value goes into that collection, as its rule in the
  // app's config allows (`getConfig`), and it resolves to `{ok: true, value}`.
  insertValue: (data, options = {}) =>
    call("insert_value", {
      data: toData(data),
      content_format: options.contentFormat || options.content_format || "markdown",
      collection: options.collection ?? null,
    }),

  // Up to 200 values per call, oldest first; `orderDir: "desc"` for the newest
  // first. A page lies right next to its cursor: `beforeId` gives the values
  // just before it, `afterId` those just after it, and `has_more` tells
  // whether more lie beyond, away from the cursor. `offset` counts on from it.
  // `total: true` adds the count, `match` keeps the values whose data contains
  // it (`{status: "open"}`), and `scope: "group"` also lists the values of the
  // group's other apps. With `orderBy` the cursors only narrow by id.
  // With `{collection}`: up to 100, every value for those who read the
  // collection, otherwise only the viewer's own (`mine: true` asks for those
  // anyway).
  listValues: (options = {}) => call("list_values", listParams(options)),

  // The app's config (its `secret` part only for its editors), its `revision`,
  // and per collection with a rule what the viewer may do there (`caps`).
  // Editors also get `process_warnings`: per collection whose rule has a
  // `process`, the permissions its graph's actions need that its profile
  // lacks (`missing`) and whether its owner no longer edits the app
  // (`owner_left`).
  getConfig: () => call("get_config"),

  // Saves the config, for the app's editors. Pass the revision you started
  // from (0 for the first); someone else's save in between gives
  // `{ok: false, error: "conflict", current}`. `rules` is what Potok holds to.
  // A rule's `process: {name, graph}` gives its collection a process with a
  // profile of its own; `graph` is `{nodes, flows}`, with elements named as in
  // BPMN (startEvent, serviceTask, userTask, timer, exclusiveGateway,
  // endEvent). A graph that cannot hold gives `{ok: false, error:
  // "invalid_process", collection, path, reason}`, the path running from the
  // rule (`process.graph.nodes.3.outcomes`). The reply carries
  // `process_warnings`, as `getConfig` does.
  saveConfig: (data, options = {}) =>
    call("save_config", {data: toData(data), revision: options.revision ?? null}),

  // Changes the viewer's own value in a collection whose rule allows it.
  updateValue: (id, data, options = {}) =>
    call("update_value", {id, data: toData(data), revision: options.revision ?? null}),

  // For the app's editors: one value of a collection, or all of one.
  deleteValue: id => call("delete_value", {id}),
  deleteValues: collection => call("delete_values", {collection}),

  // The app's personal memory: what it keeps for the viewer alone, the same
  // on every device, such as how far they read. Nobody else reads it, not even
  // the app's editors, and the viewer can delete it in the settings. A key has
  // 1 to 64 letters, digits and `_ . : -`; a value is anything JSON holds, up
  // to 16 KB, and an app keeps up to 100 keys per person. A guest's stay in
  // the browser.
  listPersonal: () => call("list_personal"),
  getPersonal: key => call("get_personal", {key}),
  setPersonal: (key, value) => call("set_personal", {key, value}),
  deletePersonal: key => call("delete_personal", {key}),

  // Counts over the answers under `under` (a path in each value), for `keys`
  // only: one bucket per choice, per element of a list, per row of a map.
  // `score: true` adds a quiz's scores, for those who read everything.
  summarizeValues: (collection, options = {}) =>
    call("summarize_values", {
      collection,
      under: options.under ?? null,
      keys: options.keys ?? [],
      score: options.score === true,
    }),

  // Sums over the numbers in the values `listValues` would page through with
  // the same `match`, `searchField` / `searchValue` and `scope`: for each of
  // up to 5 `fields`, how many hold a number and their sum, average, lowest
  // and highest, read at `under` (a path, the top by default). With
  // `groupBy` the same per value of that field, 50 biggest groups first.
  // `{collection}` works for those who read all of it.
  aggregateValues: (options = {}) =>
    call("aggregate_values", {
      collection: options.collection ?? null,
      scope: options.scope ?? null,
      match: options.match ?? null,
      search_field: options.searchField ?? options.search_field ?? null,
      search_value: options.searchValue ?? options.search_value ?? null,
      under: options.under ?? null,
      group_by: options.groupBy ?? options.group_by ?? null,
      fields: options.fields ?? null,
    }),

  // An editor's points and words for the answers of one value of a quiz.
  gradeValue: (id, items) => call("grade_value", {id, items}),

  // The group's roles, to pick from: `{key, name, builtin}`.
  listRoles: () => call("list_roles"),

  // Whether the viewer gets a push for each new value of the collection.
  setNotifications: (collection, on) => call("set_notifications", {collection, on: on === true}),

  // For the app's editors: makes the sub-groups that keep its files.
  ensureFileGroups: () => call("ensure_file_groups"),

  // An address the frame can show a file by, valid for ten minutes.
  fileUrl: id => call("file_url", {id}),

  // Sends a file for `slot` of `collection`, as its rule allows. Resolves to
  // `{ok: true, file: {file, name, size, type}}`; put `{file}` in the value.
  uploadFile: (file, options = {}) =>
    call(
      "upload_file",
      {collection: options.collection ?? null, slot: options.slot ?? null},
      {file, onProgress: options.onProgress}
    ),

  // A picture of the app itself, for its editors, and for a member adding a
  // place on a map. Resolves with `file.url`, an address anyone who sees the
  // app can open, and `file.path` (`/pictures/i/<id>`), what a description
  // stores so Potok signs it again when it draws it.
  uploadImage: (file, options = {}) =>
    call("upload_image", {}, {file, onProgress: options.onProgress}),

  // A picture or a video of the app itself, for its editors, and for a member
  // adding a place on a map: a video may be as big as any file. Resolves with
  // `file.url` and `file.path`, as `uploadImage` does.
  uploadMedia: (file, options = {}) =>
    call("upload_media", {}, {file, onProgress: options.onProgress}),

  // A document of the app itself, for its editors: a PDF, a text of Word or
  // LibreOffice, a presentation, up to 20 MB. Resolves with `file.url`, an
  // address anyone who sees the app can open, which downloads it.
  uploadDocument: (file, options = {}) =>
    call("upload_document", {}, {file, onProgress: options.onProgress}),

  // Calls `listener` with each change in the app's collections the viewer may
  // see: `{event, collection, value?, id?, revision?}`, where `event` is
  // "created", "updated", "deleted", "cleared", "regraded", "config" or
  // "process", when an instance of the collection's process moved (`id` is
  // the instance's: read it again with `listProcesses`).
  onValues(listener, options = {}) {
    if (typeof listener !== "function") return () => {}

    collectionListeners.set(listener, options.collection ?? null)
    return () => collectionListeners.delete(listener)
  },

  // The instances of `collection`'s process the viewer may see, newest first,
  // up to 100 (`ids` keeps those of these values): `status` ("running",
  // "waiting", "done", "failed" or "cancelled"), `element`, `wake_at`,
  // `error`, the sub-groups it made (`groups`), who decided what (`log`), and
  // the `task` it waits on, with its `outcomes` and whether the viewer may
  // pick one (`can_complete`).
  listProcesses: (collection, options = {}) =>
    call("list_processes", {collection, ids: options.ids ?? null}),

  // Asks the viewer, who holds the task's role, to finish the task the
  // instance waits on at `element` with `outcome`: Potok's dialog opens over
  // the app, and the call waits until they confirm. `comment` is there for
  // them to keep or change, and goes into the log. One they close gives
  // `{ok: false, error: "cancelled"}`, a task someone finished first
  // `not_waiting`, and a call while another decision is open `busy`.
  completeTask: (id, element, outcome, options = {}) =>
    call("complete_task", {id, element, outcome, comment: options.comment ?? null}),

  // What waits for the viewer in the group, of the processes drawn in it: a
  // `kind` "form" to fill in (its `attributes`) or "decision" (its
  // `outcomes`), with its `process`, `label`, `title`, `deadline_at` and
  // whether the viewer started its run (`started_by_viewer`).
  listWaiting: () => call("list_waiting"),

  // Opens Potok's dialog of a form that waits for the viewer, over the app.
  // A decision is finished with `completeTask(id, element, outcome)`.
  openProcessForm: id => call("open_process_form", {id}),

  // The processes drawn in the group the viewer may start by hand: `takes`
  // "entity" (its `attributes`) or "text" (a title and a text).
  listStartable: () => call("list_startable"),

  // Opens Potok's Start dialog of such a process, over the app, with
  // `prefill` (by attribute) already written in for the viewer to change.
  openProcessStart: (id, options = {}) =>
    call("open_process_start", {id, prefill: options.prefill ?? null}),

  // Calls `listener` when what waits for the viewer changed; read it again
  // with `listWaiting`.
  onWaiting(listener) {
    if (typeof listener !== "function") return () => {}

    waitingListeners.add(listener)
    return () => waitingListeners.delete(listener)
  },

  // For the app's editors: takes a failed instance up again where it stopped,
  // or cancels one that runs or waits.
  retryProcess: id => call("retry_process", {id}),
  cancelProcess: id => call("cancel_process", {id}),

  updateDescription: (description, options = {}) =>
    call("update_description", {
      description: typeof description === "string" ? description : "",
      description_format: options.descriptionFormat || options.description_format || null,
    }),

  getDescription: () => call("get_description"),

  getCurrentProfile: async () => {
    const reply = await call("current_profile")
    return reply.ok ? reply.profile : null
  },

  // The groups under this group's direct sub-group called `name`, newest
  // first, up to 50 per call (default 20); page with `beforeId`. `from` and `to`
  // (ISO 8601 with a zone) keep those published in that period: `from` counts
  // in, `to` does not. `aroundId` gives the groups around that one instead of
  // the first page, however far down it lies, and `has_newer` says there is more
  // above them.
  // `name` may also be that sub-group's id, which stays when it is renamed,
  // or the id of a group right under one (a site's section in its `.site`).
  // `brief: true` gives each group's `summary` (the text of its card, plain)
  // instead of its whole `description_html`.
  listSubgroups: (name, options = {}) =>
    call("list_subgroups", {
      ...(typeof name === "number" ? {id: name} : {name}),
      ...subgroupPage(options),
    }),

  // A group up to three levels below this one (one `listSubgroups` could
  // return, or a direct sub-group), with its `parent_id`: what an app opens
  // from its address (`getLinkedGroup`) without knowing where it stands.
  // `{brief: true}` as in `listSubgroups`.
  getSubgroup: (id, options = {}) => call("get_subgroup", {id, brief: options.brief === true}),

  // Groups one level under this group's direct sub-groups (or under `under`,
  // as in `listChildren`, or under the sub-groups of `root`, as a site's
  // sections in `.site`) whose name or text holds `q`, in any case, with or
  // without diacritics, in either script: what a site's search box shows.
  // Each comes as with `brief`; newest first, page with `beforeId`.
  searchSubgroups: (q, options = {}) =>
    call("search_subgroups", {
      q,
      ...subgroupPage(options),
      ...underParam(options),
      ...rootParam(options),
    }),

  // Takes the viewer to this group's parent or a group up to three levels
  // below it (as `getSubgroup`): to its chat, with `tab: "description"` to its
  // description, where a group that is an app runs, or with `tab: "settings"`
  // to its settings. The frame goes away with the page, so a pending
  // `localStorage` save goes first.
  openGroup: (id, options = {}) => {
    if (storageSaveTimer) saveLocalStorage()
    return call("open_group", {id, tab: options.tab ?? null})
  },

  // Takes the viewer, on the same page, to the root's map at `lat`, `lng`
  // (degrees): a pin with this group's picture, and a card with its name and
  // `label` (at most 80 characters). For a place the app keeps, such as a farm
  // or where goods are handed out; the group's own place stays as it is.
  // `{ok: false, error: "invalid_place"}` for a point out of range. The frame
  // goes away with the page, so a pending `localStorage` save goes first.
  openMap: ({lat, lng, label} = {}) => {
    if (storageSaveTimer) saveLocalStorage()
    return call("open_map", {lat, lng, label: typeof label === "string" ? label : null})
  },

  // Puts an event in the group's calendar under a key of the app's own (1 to 64
  // letters, digits and `._:-`), or changes the one it keeps there, in the
  // viewer's name: a new one needs the viewer's `create_events`, a change its
  // author or `manage_events`. `event` is the whole event every time: `title`,
  // `startsAt` and `endsAt` (ISO moments; without an end it lasts an hour; the
  // end may equal the start, as a deadline does), `place` (words), `point`
  // (`{lat, lng}` or null), `description` and `reminders` (the organizer's,
  // minutes before the start: 0, 5, 15, 30, 60, 120, 1440, 2880 or 10080), and
  // what it leaves out is cleared. A cancelled one comes back. It is never
  // announced in the chat, and a change pushes nobody. Resolves to `{ok: true,
  // event_id, created}`; `{ok: false, error: "invalid_event", fields}` names
  // what the event refused.
  saveEvent: (key, {title, startsAt, endsAt, place, point, description, reminders} = {}) =>
    call("save_event", {
      key,
      event: {
        title,
        starts_at: startsAt,
        ends_at: endsAt ?? null,
        place: place ?? null,
        point: point ? {lat: point.lat, lng: point.lng} : null,
        description: description ?? null,
        reminders: reminders ?? null,
      },
    }),

  // Cancels the event the app keeps under `key`, telling nobody: it leaves the
  // calendar, and a later `saveEvent` brings it back. Resolves to `{ok: true}`,
  // also for one already cancelled; `not_found` when there is none.
  cancelEvent: key => call("cancel_event", {key}),

  // The viewer's own reminders for the event the app keeps under `key`, in
  // place of the organizer's: minutes before the start, `[]` for none, or
  // null to take the organizer's again. Each person sets their own, as they
  // act: an app gives a reminder to those an event concerns.
  setEventReminders: (key, minutes) =>
    call("set_event_reminders", {key, minutes: Array.isArray(minutes) ? minutes : null}),

  // Adds the viewer's reaction to a group below this one, or takes it back, as a
  // click on a reaction does. Works for any viewer with `can_react` on that
  // group and counts as a write. Resolves to `{ok: true, reactions}`.
  toggleGroupReaction: (id, emoji) => call("toggle_group_reaction", {id, emoji}),

  // Lets the viewer choose any emoji in Potok's own picker. Resolves to
  // `{ok: true, emoji}`, or `{ok: false, error: "cancelled"}` when they close it.
  pickEmoji: () => call("pick_emoji"),

  // Opens the page's way of sharing with the link of a group `openGroup` can
  // reach. A frame has neither Web Share nor the clipboard. With `{inApp: true}`
  // the link is to this app open on that group, which must lie below it.
  shareGroup: (id, options = {}) => call("share_group", {id, in_app: options.inApp === true}),

  // Puts a group in the page's address, so that the address opens this app on
  // it: what a feed does with the story on screen. The app itself finds the
  // group again, with `getLinkedGroup`. With `{push: true}` it is a new
  // entry of the browser's history, as a site goes to another page: Back
  // brings the address before it, and the app hears of that through
  // `onLinkedGroupChange` instead of the page leaving. `id` null takes the
  // group out of the address. Resolves to `{ok: true, entry}`.
  linkGroup: (id, options = {}) => call("link_group", {id, push: options.push === true}),

  // Resolves to `{ok: true, group_id, entry}`: the group in the address, or
  // null, and the entry of the history the app pushed for it (a number), or
  // null: an app that remembers where each entry had scrolled finds it again.
  getLinkedGroup: () => call("linked_group"),

  // Calls `listener` with `{group_id, entry}` when Back or Forward brings the
  // page to another of the entries the app pushed (`linkGroup` with `push`),
  // or to the address it opened with: show that group, or the start for null.
  onLinkedGroupChange(listener) {
    if (typeof listener !== "function") return () => {}

    linkListeners.add(listener)
    return () => linkListeners.delete(listener)
  },

  // Puts the screen the app shows in the page's address as `?page=<path>`, so
  // that the address opens the app there and a copied link names it. The app
  // finds it again with `getLinkedPage`. With `{push: true}` it is a new entry
  // of the browser's history, as a site goes to another page: Back brings the
  // screen before, and the app hears of it through `onLinkedPageChange`
  // instead of the page leaving. Without it the address changes in place, as a
  // site's pages do. `page` null takes it out of the address. Resolves to
  // `{ok: true, entry}`.
  linkPage: (page, options = {}) =>
    call("link_page", {page: typeof page === "string" ? page : null, push: options.push === true}),

  // Resolves to `{ok: true, page, entry}`: the page in the address, or null,
  // and the entry of the history the app pushed for it (a number), or null.
  getLinkedPage: () => call("linked_page"),

  // Calls `listener` with `{page, entry}` when Back or Forward brings the page
  // to another of the entries the app pushed (`linkPage` with `push`), or to
  // the address it opened with: show that screen, or the first one for null.
  onLinkedPageChange(listener) {
    if (typeof listener !== "function") return () => {}

    pageListeners.add(listener)
    return () => pageListeners.delete(listener)
  },

  // For a guest (`getCurrentProfile()` is null): takes the page to Potok's
  // log-in, which brings them back to this group afterwards. Resolves to
  // `{ok: true}` as the page leaves, or `unavailable` where there is no guest.
  // The frame goes away with the page, so a pending `localStorage` save goes
  // first: the same browser finds it again once signed in.
  openLogin: () => {
    if (storageSaveTimer) saveLocalStorage()
    return call("open_login")
  },

  // This group, its parent and what the viewer may do here.
  getGroup: () => call("get_group"),

  // The calls below keep the groups right under this one. They act in the
  // viewer's name, so they need a viewer who may edit this group
  // (`can_manage_children` in `getGroup`). Up to 50 per call (default 20),
  // the newest publication first; page with `beforeId`.
  // Each takes `under`, a group one or two levels below this one (its id, or
  // a direct sub-group's name), to act on the groups right under that one
  // instead: a site writes its sections into `.site` and its articles into
  // those sections. Not a sub-group that is an app, nor one keeping the app's
  // files, nor a group under one of those.
  listChildren: (options = {}) =>
    call("list_children", {...subgroupPage(options), ...underParam(options)}),

  getChild: (id, options = {}) => call("get_child", {id, ...underParam(options)}),

  // `editorsOnly: true` makes a group where only those who may edit it add
  // groups, as a site's section: members cannot put their own groups among
  // its articles.
  // A draft made with `publishAt` opens by itself then (`publish_at` in the
  // reply; `publish_failure` when its editor could no longer publish it).
  createChild: ({editorsOnly, publishAt, publishAs, ...attrs} = {}) =>
    call("create_child", {
      ...childParams(attrs),
      ...publishParams({publishAt, publishAs}),
      ...(editorsOnly === true ? {editors_only: true} : {}),
    }),

  // Up to 100 children at once, all or none: `invalid_group` with the `index`
  // of the one that failed, and nothing saved. A child whose `key` (1 to 64
  // characters, unique under this group) is there already is not made again:
  // `{ok: true, groups: [{id, key, created}]}` in the order sent, `created`
  // false for those. So a call that timed out can be sent again as it was.
  // One write for the rate limit; open pages hear of the call once. Groups
  // with a key are records: the root's map does not show them.
  createChildren: (children, options = {}) =>
    call("create_children", {
      children: Array.isArray(children) ? children.map(newChildParams) : children,
      ...(options.onExisting === undefined ? {} : {on_existing: options.onExisting}),
    }),

  // With `{updatedAt}` (the `updated_at` the app read) a save after someone
  // else's gives `{ok: false, error: "conflict", group}` instead of writing
  // over it. Whether the group goes to guests and takes outsiders in its chat
  // follows this group each time (`for_guests`, `public_chat`).
  updateChild: (id, {publishAt, publishAs, ...attrs} = {}, options = {}) =>
    call("update_child", {
      ...childParams(attrs),
      ...publishParams({publishAt, publishAs}),
      id,
      ...(options.updatedAt == null ? {} : {updated_at: options.updatedAt}),
    }),

  // Moves a group from under `under` (as in `listChildren`) to under `to`,
  // a group with the same parent: a site's article to another section.
  moveChild: (id, {under, to} = {}) => call("move_child", {id, under, to}),

  // Closes the group again, and its inherited members leave.
  withdrawChild: (id, options = {}) => call("withdraw_child", {id, ...underParam(options)}),

  // Gives the groups this app keeps (its sub-groups and the groups right under
  // them) this group's guests and open chat again, where they differ: for when
  // those changed after the groups were made. With `{root}`, a direct
  // sub-group (id or name) the app keeps them in: that group, its sub-groups
  // and the groups under those, as a site's `.site`, sections and articles.
  // `{ok: true, updated, skipped}`.
  applyAccessToChildren: (options = {}) => call("apply_access_to_children", rootParam(options)),

  // The description as it will be shown, sanitized on the server.
  previewDescription: (description, options = {}) =>
    call("preview_description", {
      description: typeof description === "string" ? description : "",
      description_format: options.descriptionFormat || options.description_format || null,
    }),

  // The templates of the group's own and of every group above it, for its
  // editors: `{ok: true, templates: [{id, name, purpose, rev, fields, own,
  // owner, thumbnail}]}`. The built-in ones an app keeps itself.
  listTemplates: () => call("list_templates", {}),

  // A description from one of those templates, rendered on the server:
  // `{ok: true, description, name, html, missing, rev}`. `description` is the
  // text to save with `descriptionFormat: "html"`; `html` is how it shows.
  renderTemplate: (id, fields) =>
    call("render_template", {
      id: typeof id === "string" ? id : "",
      fields: fields && typeof fields === "object" && !Array.isArray(fields) ? fields : {},
    }),

  // The polls of this group, the newest first, 30 per call; page with `beforeId`.
  // `status` is "open" (the default), "closed" or "waiting", those the viewer can
  // still vote in. A poll holds only what its rules show this viewer, so
  // `votes_count` of an answer may be null. An app cannot vote or change a poll:
  // `openPoll` and `openPollForm` do that on Potok's own page.
  listPolls: (options = {}) =>
    call("list_polls", {
      status: options.status ?? null,
      before_id: options.beforeId ?? null,
    }),

  getPoll: id => call("get_poll", {id}),

  // Opens the poll in a dialog of Potok's, over the app, where the viewer votes.
  openPoll: id => call("open_poll", {id}),

  // Opens Potok's form for a new poll in this group, over the app.
  openPollForm: () => call("open_poll_form"),

  // Calls `listener` with the id of a poll that changed, or got a vote or was
  // deleted. Read it again with `getPoll`; a deleted one is `not_found`.
  onPollChange(listener) {
    if (typeof listener !== "function") return () => {}

    pollListeners.add(listener)
    return () => pollListeners.delete(listener)
  },

  // `{scope: "group"}` also passes on the values of the group's other apps.
  onNewValue(listener, options = {}) {
    if (typeof listener !== "function") return () => {}

    newValueListeners.set(listener, options.scope === "group")
    return () => newValueListeners.delete(listener)
  },

  // The app's live room: the members who have this app of this group open
  // and joined. Resolves to `{ok, profiles}`, everyone in the room now, the
  // viewer too; from then on `onPresence` hears every change and
  // `onBroadcast` what the others send. Members only, on the group's page.
  joinLive: () =>
    call("join_live").then(reply => {
      if (reply?.ok) tellLive(presenceListeners, reply.profiles || [])
      return reply
    }),

  leaveLive: () => call("leave_live"),

  // Sends a JSON object (at most 4 KB) to everyone else in the room, at once
  // and never stored. A page sends 60 in a row, refilled over 1 s, so a game
  // may send one every frame (`rate_limited` past that).
  broadcast: data => call("broadcast", {data: toData(data)}),

  // Calls `listener` with `{data, profile_id, username}` for every message
  // another page sent to the room; `profile_id` is the sender's, set by Potok.
  onBroadcast(listener) {
    if (typeof listener !== "function") return () => {}

    broadcastListeners.add(listener)
    return () => broadcastListeners.delete(listener)
  },

  // Calls `listener` with everyone in the room (`[{profile_id, username,
  // profile_picture_url}]`, one per profile) whenever someone comes or goes.
  onPresence(listener) {
    if (typeof listener !== "function") return () => {}

    presenceListeners.add(listener)
    return () => presenceListeners.delete(listener)
  },

  // What a map needs before its first pin: `tiles` (`url` with {z}, {x} and
  // {y}, `attribution` as HTML, `max_zoom`), `default_bounds` ([[south, west],
  // [north, east]], where a map opens until its editors save a view),
  // `pins` (how every pin is drawn: `drop`, `glyph_transform`, `tones`,
  // `kinds` and `icons` with SVG `paths` and names in the viewer's language;
  // each kind's small `mark`, nil for "none", goes by `mark_transform` in the
  // top right corner of a pin the group picked, the lock of a closed group in
  // the top left), `place_kinds` for `createPlace`, `can_create_places`,
  // `can_describe_places` (whether `createPlace` takes a description),
  // `can_upload_place_media` (whether a place's description may carry pictures
  // and videos from the device) and `can_edit_view`.
  getMapConfig: () => call("map_config"),

  // The sub-groups right under this group that the viewer sees and that have a
  // place: `{ok: true, places: [{id, name, lat, lng, kind, pin, picture_url,
  // is_public, shape, areas}], truncated}`, up to 2000. `pin` is the group's
  // own choice (a key of `pins.icons`, or "picture" for its picture), null for
  // its kind's. `shape` is "point", "area" for a group that covers an area
  // (then `lat`, `lng` are its pin, a point inside it), or "route" for a group
  // that runs along a line, such as a walk or a bike path (then `lat`, `lng`
  // are its start, and `length` is in metres). An area and a route also have
  // `bbox` ([west, south, east, north]) and `v`, which changes with its shape.
  // `areas` are the ids of the areas among these places that hold this one,
  // smallest first (an area holds another only when it is the bigger one; a
  // route lies in every area it passes through).
  //
  // With a view, `{bbox: [west, south, east, north], zoom, search, pins,
  // extent, counts}`, a map of up to 2000 places gets them all as above, with
  // `mode: "all"`, and a bigger one what its view shows, gathered by Potok
  // into cells of about 64 pixels: `{ok: true, mode: "view", places (each
  // alone in its cell), clusters: [{count, lat, lng, bounds: [[south, west],
  // [north, east]], tones: {tone: count}}], total, truncated}`, with `extent:
  // {count, bounds}` when asked for (`extent: true`) and `pins: [{pin, count}]`
  // over the whole map (`counts: true`). `search` and `pins` (keys of
  // `pins.icons`, and "kind") filter a big map only. Ask again when the view
  // moves; a view slower than 4 seconds is `timeout`.
  listPlaces: view =>
    view === undefined
      ? call("list_places")
      : call("list_places", {
          bbox: view.bbox,
          zoom: view.zoom,
          ...placeFilters(view),
          ...(view.extent === true ? {extent: true} : {}),
          ...(view.counts === true ? {counts: true} : {}),
        }),

  // The places of a big map whose pins stand inside `bounds` ([[south, west],
  // [north, east]], edges included), by name, at most 50: what a cluster holds
  // that cannot spread any further. `{ok: true, places, has_more}`.
  listPlacesAt: (bounds, options = {}) => call("list_places_at", {bounds, ...placeFilters(options)}),

  // The shapes of areas and routes among `listPlaces`, simplified for `zoom`
  // (at most 100 ids): `{ok: true, level, shapes: [{id, v, geojson}]}`, where
  // `geojson` is a MultiPolygon for an area and a MultiLineString for a route,
  // and `level` the zoom they were simplified for (one of 6, 8, 10, 12, 14,
  // 16); keep them by `id`, `v` and `level`.
  placeShapes: (ids, zoom) => call("place_shapes", {ids, zoom}),

  // Makes a sub-group standing at `lat`, `lng`, as the page's "Create
  // sub-group" menu does: `kind` is one of `place_kinds`, `isPublic` and `pin`
  // may be left out. `description` and `descriptionFormat` give it its text at
  // once, written from one of the group's templates; an app's kind takes none.
  // Needs `can_create_places`. Resolves to `{ok: true, place}`.
  createPlace: ({name, kind, lat, lng, isPublic, pin, description, descriptionFormat} = {}) =>
    call("create_place", {
      name,
      kind,
      lat,
      lng,
      ...(isPublic === undefined ? {} : {is_public: isPublic}),
      ...(pin === undefined ? {} : {pin}),
      ...(description === undefined ? {} : {description}),
      ...(descriptionFormat === undefined ? {} : {description_format: descriptionFormat}),
    }),

  // Opens a sub-group's description on Potok's page, over the app, with a
  // link to the group: where its own app, a form or a poll, runs with that
  // group's rights. Only for a sub-group right under this group.
  showGroup: id => call("show_group", {id}),

  // Calls `listener` with the group's id when the viewer closes what
  // `showGroup` opened.
  onGroupSheetClose(listener) {
    if (typeof listener !== "function") return () => {}

    sheetListeners.add(listener)
    return () => sheetListeners.delete(listener)
  },

  // Calls `listener` when a sub-group of this group was made, changed or
  // deleted. It says no more, as the group could be one the viewer does not
  // see: read again what the app shows (`listPlaces`, `listChildren`).
  onSubgroupsChange(listener) {
    if (typeof listener !== "function") return () => {}

    subgroupListeners.add(listener)
    return () => subgroupListeners.delete(listener)
  },
}

// Before the sandbox, `getGroupDataValues()` without a limit returned every
// row; the legacy wrapper pages through the capped API to keep that contract.
const legacyListAll = async options => {
  const values = []
  let offset = 0

  while (values.length < LEGACY_MAX_ROWS) {
    const reply = await potok.listValues({...options, limit: LEGACY_PAGE_SIZE, offset})
    if (!reply.ok) return reply

    values.push(...reply.values)
    if (!reply.has_more) break
    offset += reply.values.length
  }

  return {ok: true, values}
}

let legacyCallback = null

// The old `el.potok` was the LiveView hook itself, so apps also use its
// `el` and `abortController` (for `{signal}` listener options).
const legacy = {
  get el() {
    return document.getElementById("group-panel-description")
  },

  abortController: new AbortController(),

  insertGroupValue: (content, options = {}) =>
    potok.insertValue(typeof content === "string" ? content : "", options),

  updateGroupDescription: (description, options = {}) =>
    potok.updateDescription(description, options),

  getGroupDescription: async () => {
    const reply = await potok.getDescription()

    return {
      description: reply.group?.description || "",
      descriptionFormat: reply.group?.description_format || "html",
    }
  },

  getGroupDataValues: (options = {}) =>
    options.limit == null ? legacyListAll(options) : potok.listValues(options),

  getCurrentProfile: () => potok.getCurrentProfile(),

  setNewValueCallback(fn) {
    if (typeof fn !== "function") return

    // The old callback received the `phx:new_data_value` event itself.
    if (legacyCallback) newValueListeners.delete(legacyCallback)
    legacyCallback = value => fn(new CustomEvent("phx:new_data_value", {detail: value}))
    newValueListeners.set(legacyCallback, false)
  },
}

window.potok = potok
window.__potokLegacy = legacy

// Like the old hook, `el.potok` appears once the page is connected, so apps
// that poll for it start with `localStorage` and the theme already in place.
const exposeLegacy = () => {
  const host = legacy.el
  if (host) host.potok = legacy
}

void parentReady.then(() => {
  if (document.readyState === "loading") {
    document.addEventListener("DOMContentLoaded", exposeLegacy, {once: true})
  } else {
    exposeLegacy()
  }
})
