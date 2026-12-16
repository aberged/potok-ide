// What `window.open` gives an app in its frame.
//
// A window an app opens has no tie to Potok's page, nor the page to it
// (`Cross-Origin-Opener-Policy`, in the router), so the browser hands the app
// no window, only null. Apps were written for the window, though, and the way
// to open a file is to open an empty tab at once, as a browser lets a click do,
// and to send it to the address once the server gave one. So an app gets a
// stand-in, and a tab without an address opens when it gets one: the click
// still counts a few seconds later.
//
// The stand-in opens one tab and then leads nowhere: the tab is the reader's.
// Nothing can be written into it (`document`).
//
// A frame of the app's own, or the app itself (`_self`), is no new window and
// the app keeps it. On a page with that header Firefox and Safari open a tab
// for it all the same, so the address goes straight to the frame.

const BLANK = /^(about:blank)?$/i
const AROUND = /^_(parent|top)$/i

// `open` is the browser's own, `ownWindow` gives the app's window of a name, if
// it has one, and `sendOut` gives an address to Potok's page when the phone app
// has to open it, and says whether it did.
export const windowOpener = ({open, ownWindow, sendOut}) => (url, target, ...features) => {
  const place = target == null || target === "" ? "_blank" : String(target)
  if (AROUND.test(place)) return open(url, target, ...features)

  const own = ownWindow(place)

  if (own) {
    if (url != null && String(url) !== "") own.location.href = String(url)
    return own
  }

  let address = "about:blank"
  let spent = false
  let closed = false

  const go = to => {
    if (spent) return
    spent = true
    address = String(to)
    if (!sendOut(address)) open(address, place, ...features)
  }

  const location = {
    get href() { return address },
    set href(to) { go(to) },
    assign: go,
    replace: go,
    toString: () => address,
  }

  if (url != null && !BLANK.test(String(url).trim())) go(url)

  return {
    get location() { return location },
    set location(to) { go(to) },
    get closed() { return closed },
    close() {
      spent = true
      closed = true
    },
    opener: null,
    focus() {},
    blur() {},
    postMessage() {},
  }
}
