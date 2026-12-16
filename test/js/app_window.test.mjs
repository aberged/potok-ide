// `node --test test/js/app_window.test.mjs`: what `window.open` gives an app in
// its frame (assets/js/app_window.js).
import assert from "node:assert/strict"
import { test } from "node:test"

import { windowOpener } from "../../assets/js/app_window.js"

const setup = ({phone = false, own = {}} = {}) => {
  const opened = []
  const sent = []

  const open = windowOpener({
    open: (...args) => {
      opened.push(args)
      return null
    },
    ownWindow: target => own[target] ?? null,
    sendOut: url => {
      if (phone) sent.push(url)
      return phone
    },
  })

  return {open, opened, sent}
}

test("an address opens at once, and the app gets a window that is not the real one", () => {
  const {open, opened} = setup()
  const tab = open("https://example.com/a", "_blank", "noopener")

  assert.deepEqual(opened, [["https://example.com/a", "_blank", "noopener"]])
  assert.equal(tab.closed, false)
  assert.equal(tab.location.href, "https://example.com/a")

  // It opened once and belongs to the app no more.
  tab.location.href = "https://example.com/b"
  tab.location = "https://example.com/c"
  assert.equal(opened.length, 1)
})

test("an empty tab waits for its address, however the app gives it", () => {
  const ways = [
    (tab, url) => (tab.location.href = url),
    (tab, url) => (tab.location = url),
    (tab, url) => tab.location.assign(url),
    (tab, url) => tab.location.replace(url),
  ]

  for (const blank of ["", "about:blank", undefined, null]) {
    for (const way of ways) {
      const {open, opened} = setup()
      const tab = open(blank, "_blank")
      assert.deepEqual(opened, [])
      assert.equal(tab.location.href, "about:blank")

      way(tab, "https://example.com/file")
      assert.deepEqual(opened, [["https://example.com/file", "_blank"]])
    }
  }
})

test("a tab closed before it got an address never opens", () => {
  const {open, opened} = setup()
  const tab = open("", "_blank")
  tab.close()
  assert.equal(tab.closed, true)

  tab.location.href = "https://example.com/file"
  assert.deepEqual(opened, [])
})

test("the rest of a window's calls do nothing and fail nothing", () => {
  const tab = setup().open("https://example.com/")
  tab.focus()
  tab.blur()
  tab.postMessage("hello", "*")
  assert.equal(tab.opener, null)
})

test("the app's own frames stay windows it may reach, and stay in their place", () => {
  // The browser's own call would open a tab for them in Firefox and Safari.
  for (const phone of [false, true]) {
    const chapter = {location: {href: "about:blank"}}
    const self = {location: {href: "about:srcdoc"}}
    const {open, opened, sent} = setup({phone, own: {chapter, _self: self}})

    assert.equal(open("https://example.com/", "chapter"), chapter)
    assert.equal(chapter.location.href, "https://example.com/")

    // Without an address the call only finds the window.
    assert.equal(open("", "chapter"), chapter)
    assert.equal(open(undefined, "chapter"), chapter)
    assert.equal(chapter.location.href, "https://example.com/")

    assert.equal(open("/other", "_self"), self)
    assert.equal(self.location.href, "/other")
    assert.deepEqual([opened, sent], [[], []])
  }
})

test("the page around the app is left to the browser, which refuses it", () => {
  const {open, opened, sent} = setup({phone: true})
  assert.equal(open("https://example.com/", "_top"), null)
  assert.equal(open("https://example.com/", "_PARENT"), null)
  assert.deepEqual(opened, [["https://example.com/", "_top"], ["https://example.com/", "_PARENT"]])
  assert.deepEqual(sent, [])
})

test("in the phone app an address goes to the page, also one that came later", () => {
  const {open, opened, sent} = setup({phone: true})
  open("https://example.com/a")
  open("", "_blank").location.href = "https://example.com/file"

  assert.deepEqual(sent, ["https://example.com/a", "https://example.com/file"])
  assert.deepEqual(opened, [])
})
