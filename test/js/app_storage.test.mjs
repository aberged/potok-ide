// `node --test test/js/app_storage.test.mjs`: whose `localStorage` an app in a
// group gets, and what crosses from one viewer to another
// (assets/js/app_storage.js).
import assert from "node:assert/strict"
import { test } from "node:test"

import { MAX_CHARS, clearAppStorage, leaveForLogin, takeOver } from "../../assets/js/app_storage.js"

const storage = items => {
  const kept = new Map(Object.entries(items))

  return {
    get length() {
      return kept.size
    },
    key: i => [...kept.keys()][i] ?? null,
    getItem: key => kept.get(key) ?? null,
    setItem: (key, value) => void kept.set(key, String(value)),
    removeItem: key => void kept.delete(key),
    all: () => Object.fromEntries(kept),
  }
}

const json = JSON.stringify

test("one profile never gets what another one's app kept", () => {
  const store = storage({"potok-app:5:p1": json({draft: "mine"})})
  takeOver(store, "potok-app:5:p2")
  assert.equal(store.getItem("potok-app:5:p2"), null)
  assert.deepEqual(store.all(), {"potok-app:5:p1": json({draft: "mine"})})
})

test("the key of before goes to the first profile, once, and never to a guest", () => {
  const store = storage({"potok-app:5:alt-7": json({a: "1"})})

  takeOver(store, "potok-app:5:alt-7:guest")
  assert.equal(store.getItem("potok-app:5:alt-7:guest"), null)

  takeOver(store, "potok-app:5:alt-7:p1")
  assert.equal(store.getItem("potok-app:5:alt-7:p1"), json({a: "1"}))
  assert.equal(store.getItem("potok-app:5:alt-7"), null)

  takeOver(store, "potok-app:5:alt-7:p2")
  assert.equal(store.getItem("potok-app:5:alt-7:p2"), null)
})

test("the key of before never replaces what the profile already has", () => {
  const store = storage({"potok-app:5": json({a: "old"}), "potok-app:5:p1": json({a: "new"})})
  takeOver(store, "potok-app:5:p1")
  assert.equal(store.getItem("potok-app:5:p1"), json({a: "new"}))
})

test("what a guest left goes to a profile only if they went to log in from the app", () => {
  const left = {"potok-app:5:guest": json({draft: "x"})}

  const passing = storage(left)
  takeOver(passing, "potok-app:5:p1", 1_000)
  assert.equal(passing.getItem("potok-app:5:p1"), null)

  const back = storage({...left, "potok-app:5:p1": json({seen: "1", draft: ""})})
  leaveForLogin(back, "potok-app:5:guest", 1_000)
  takeOver(back, "potok-app:6:p1", 2_000)
  takeOver(back, "potok-app:5:p1", 2_000)
  assert.deepEqual(back.all(), {"potok-app:5:p1": json({seen: "1", draft: "x"})})
})

test("a log-in that took too long brings nothing along", () => {
  const store = storage({"potok-app:5:guest": json({draft: "x"})})
  leaveForLogin(store, "potok-app:5:guest", 0)
  takeOver(store, "potok-app:5:p1", 60 * 60 * 1000)
  assert.equal(store.getItem("potok-app:5:p1"), null)
})

test("more than the page keeps for an app leaves only what the guest had", () => {
  const guest = json({draft: "x"})
  const store = storage({
    "potok-app:5:guest": guest,
    "potok-app:5:p1": json({big: "a".repeat(MAX_CHARS - 12)}),
  })

  leaveForLogin(store, "potok-app:5:guest", 0)
  takeOver(store, "potok-app:5:p1", 1)
  assert.equal(store.getItem("potok-app:5:p1"), guest)
})

test("logging out clears what every app kept, and nothing else", () => {
  const store = storage({
    "potok-app:5": "{}",
    "potok-app:5:p1": "{}",
    "potok-app:6:alt-2:guest": "{}",
    "potok:app-handover": "{}",
    "phx:theme": "dark",
  })

  clearAppStorage(store)
  assert.deepEqual(store.all(), {"phx:theme": "dark"})
})
