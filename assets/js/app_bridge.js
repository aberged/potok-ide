// Which document in an app's frame the page listens to and answers.
//
// The page knows the frame's window, and a window keeps its place whatever
// document stands in it. So the document the page puts there carries a key in
// its head (`PotokIdeWeb.AppFrameKey`), which the SDK takes out before the
// app's own code runs and sends with every message. What comes without it, the
// page does not hear.
//
// The answers, the app's `localStorage` and what the page pushes go by a port
// that the SDK hands over with its "hello", never to the window: a port goes
// away with its document, so whatever comes to stand in the frame next gets
// none of it.
//
// The key has two parts, `<place>.<document>`: who looks at which app, and its
// code, as the new code may be trusted with more than the one of before
// (`AppViewer`). Once the key on the page changes, the document of before gets
// no answer more. LiveView leaves the element alone while a call is on its way,
// so a document that keeps calling keeps its place and the key on the page with
// it: the server reads the key of every call for itself.
//
// The frame's messages still come by the window. What an app saves on its way
// out of a reload must arrive before the "hello" of the one that comes after
// it, and WebKit delivers what went into a port only later. Chrome delivers it
// in time but without a source, as the document is gone by then, so a save
// counts by its key alone, by that of the place, as a save belongs to it.

// `key` gives the frame's key and `frame` its window, as the page has them now.
export const createBridge = ({key, frame}) => {
  let port = null
  let portKey = null

  const close = () => {
    port?.close()
    port = null
  }

  const placeOf = key => String(key).split(".")[0]

  const fromFrame = (source, isSave) =>
    source === null ? isSave : source !== undefined && source === frame()

  return {
    // Whether a message `event` is of the document the page put in the frame.
    // Its "hello" brings the port it listens on from now.
    accepts({data: message, source, ports}) {
      const expected = key()
      if (!expected || !message || message.potok !== 1) return false

      const isSave = message.event === "storage"
      if (isSave ? placeOf(message.key) !== placeOf(expected) : message.key !== expected) return false
      if (!fromFrame(source, isSave)) return false

      if (message.event === "hello") {
        close()
        port = ports[0] ?? null
        portKey = expected
      }

      return true
    },

    post(message) {
      if (portKey !== key()) close()
      port?.postMessage(message)
    },

    close,
  }
}
