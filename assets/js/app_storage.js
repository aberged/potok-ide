// The `localStorage` of the groups' apps, kept for them by the page: one key
// per app and viewer (`potok-app:<group>[:alt-<id>]:p<profile>`, or `:guest`
// for a visitor without an account). People share browsers, and one person may
// have several profiles, so what an app kept for one never reaches the next.
//
// Two things cross from one key to another, each once:
// - what a guest left when they went to log in from the app (`openLogin`),
//   such as a half-filled form, goes to the profile that comes back for it;
// - the key of before, without a viewer, goes to the first profile that opens
//   the app.

const PREFIX = "potok-app:"
const HANDOVER = "potok:app-handover"
// The time someone has to log in, or to make an account first.
const HANDOVER_MS = 60 * 60 * 1000

export const MAX_CHARS = 256 * 1024

const read = (store, key) => {
  try {
    const items = JSON.parse(store.getItem(key) || "{}")
    return items && typeof items === "object" && !Array.isArray(items) ? items : {}
  } catch (_error) {
    return {}
  }
}

const viewerOf = key => key.match(/:(guest|p\d+)$/)?.[0] ?? null

// The guest whose app is under `key` goes to log in.
export function leaveForLogin(store, key, now = Date.now()) {
  if (!store || !key || viewerOf(key) !== ":guest") return
  store.setItem(HANDOVER, JSON.stringify({key, at: now}))
}

// Brings to a profile's `key` what is its to take. A guest takes nothing.
export function takeOver(store, key, now = Date.now()) {
  if (!store || !key) return

  const viewer = viewerOf(key)
  if (!viewer || viewer === ":guest") return

  const base = key.slice(0, -viewer.length)
  const before = store.getItem(base)

  if (before !== null && store.getItem(key) === null) {
    store.setItem(key, before)
    store.removeItem(base)
  }

  const guest = `${base}:guest`
  const handover = read(store, HANDOVER)
  if (handover.key !== guest) return

  store.removeItem(HANDOVER)
  const left = store.getItem(guest)
  if (left === null || !(now - handover.at < HANDOVER_MS)) return

  const items = JSON.stringify({...read(store, key), ...read(store, guest)})
  store.setItem(key, items.length <= MAX_CHARS ? items : left)
  store.removeItem(guest)
}

// On logging out, as with the drafts of messages: the computer may be shared.
export function clearAppStorage(store) {
  if (!store) return

  const keys = []

  for (let i = 0; i < store.length; i++) {
    const key = store.key(i)
    if (key?.startsWith(PREFIX)) keys.push(key)
  }

  keys.forEach(key => store.removeItem(key))
  store.removeItem(HANDOVER)
}
