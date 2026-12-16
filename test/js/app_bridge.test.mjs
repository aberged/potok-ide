// `node --test test/js/app_bridge.test.mjs`: which document in an app's frame
// the page listens to and answers (assets/js/app_bridge.js).
import assert from "node:assert/strict"
import { test } from "node:test"

import { createBridge } from "../../assets/js/app_bridge.js"

const FRAME = {name: "the frame's window"}

const bridgeOf = key => createBridge({key: () => key, frame: () => FRAME})

const port = () => {
  const heard = []
  return {heard, closed: false, postMessage: message => heard.push(message), close() { this.closed = true }}
}

const event = (data, {source = FRAME, ports = []} = {}) => ({data, source, ports})
const hello = (key, port) => event({potok: 1, event: "hello", key}, {ports: port ? [port] : []})

test("only a message with the frame's key counts", () => {
  const bridge = bridgeOf("k1")

  assert.equal(bridge.accepts(hello("k1", port())), true)
  assert.equal(bridge.accepts(event({potok: 1, id: 1, method: "get_group", key: "k1"})), true)

  assert.equal(bridge.accepts(hello("k2", port())), false)
  assert.equal(bridge.accepts(hello(undefined, port())), false)

  for (const message of [{potok: 1, id: 1, method: "get_group"}, {key: "k1"}, "hello", null]) {
    assert.equal(bridge.accepts(event(message)), false)
  }
})

test("a frame without a key is never listened to", () => {
  for (const none of [undefined, "", null]) {
    const bridge = bridgeOf(none)
    assert.equal(bridge.accepts(hello(none, port())), false)
    assert.equal(bridge.accepts(hello("k1", port())), false)
  }
})

test("another window is not listened to, key or not", () => {
  const bridge = bridgeOf("k1")
  const call = {potok: 1, id: 1, method: "get_group", key: "k1"}

  assert.equal(bridge.accepts(event(call, {source: {name: "another"}})), false)
  assert.equal(createBridge({key: () => "k1", frame: () => undefined}).accepts(event(call)), false)
  assert.equal(createBridge({key: () => "k1", frame: () => undefined}).accepts(event(call, {source: undefined})), false)
})

test("a document that just left still gets its last save in, and nothing else", () => {
  // Chrome delivers what was sent at `pagehide` with no source.
  const bridge = bridgeOf("k1")
  const left = {source: null}

  assert.equal(bridge.accepts(event({potok: 1, event: "storage", items: {}, key: "k1"}, left)), true)
  assert.equal(bridge.accepts(event({potok: 1, event: "storage", items: {}, key: "k2"}, left)), false)
  assert.equal(bridge.accepts(event({potok: 1, event: "storage", items: {}}, left)), false)
  assert.equal(bridge.accepts(event({potok: 1, id: 1, method: "get_group", key: "k1"}, left)), false)

  const late = port()
  assert.equal(bridge.accepts(event({potok: 1, event: "hello", key: "k1"}, {source: null, ports: [late]})), false)
  bridge.post({event: "ready"})
  assert.deepEqual(late.heard, [])
})

test("what the page says goes only to the document that gave the key", () => {
  const bridge = bridgeOf("k1")
  const [app, foreign] = [port(), port()]

  // Nobody said hello yet.
  bridge.post({event: "theme"})

  bridge.accepts(hello("k1", app))
  bridge.accepts(hello("guess", foreign))
  bridge.post({event: "ready"})

  assert.deepEqual(app.heard, [{event: "ready"}])
  assert.deepEqual(foreign.heard, [])
})

test("a document whose code the page has since replaced gets nothing more", () => {
  let key = "place.one"
  const bridge = createBridge({key: () => key, frame: () => FRAME})
  const [before, after] = [port(), port()]
  bridge.accepts(hello("place.one", before))

  // The editors changed the app: the old document stands there a moment longer.
  key = "place.two"
  bridge.post({id: 1, ok: true})
  assert.deepEqual(before.heard, [])
  assert.equal(before.closed, true)

  assert.equal(bridge.accepts(event({potok: 1, id: 2, method: "list_children", key: "place.one"})), false)
  assert.equal(bridge.accepts(hello("place.one", port())), false)

  // Its last save still counts, as the place is the same, but not of another viewer.
  const save = {potok: 1, event: "storage", items: {}}
  assert.equal(bridge.accepts(event({...save, key: "place.one"}, {source: null})), true)
  assert.equal(bridge.accepts(event({...save, key: "place.one"})), true)
  assert.equal(bridge.accepts(event({...save, key: "other.one"}, {source: null})), false)

  bridge.accepts(hello("place.two", after))
  bridge.post({event: "ready"})
  assert.deepEqual(after.heard, [{event: "ready"}])
})

test("an app that loaded again takes the place of the one before", () => {
  const bridge = bridgeOf("k1")
  const [before, after] = [port(), port()]
  bridge.accepts(hello("k1", before))
  bridge.accepts(hello("k1", after))
  bridge.post({event: "ready"})

  assert.equal(before.closed, true)
  assert.deepEqual(before.heard, [])
  assert.deepEqual(after.heard, [{event: "ready"}])

  bridge.close()
  assert.equal(after.closed, true)
  bridge.post({event: "theme"})
  assert.equal(after.heard.length, 1)
})
