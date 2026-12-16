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
// The frame's messages still come by the window. What an app saves on its way
// out of a reload must arrive before the "hello" of the one that comes after
// it, and WebKit delivers what went into a port only later. Chrome delivers it
// in time but without a source, as the document is gone by then, so a save
// counts by its key alone.

// `key` gives the frame's key and `frame` its window, as the page has them now.
export const createBridge = ({key, frame}) => {
  let port = null

  const close = () => {
    port?.close()
    port = null
  }

  const fromFrame = (source, message) =>
    source === null ? message.event === "storage" : source !== undefined && source === frame()

  return {
    // Whether a message `event` is of the document the page put in the frame.
    // Its "hello" brings the port it listens on from now.
    accepts({data: message, source, ports}) {
      const expected = key()
      if (!expected || !message || message.potok !== 1 || message.key !== expected) return false
      if (!fromFrame(source, message)) return false

      if (message.event === "hello") {
        close()
        port = ports[0] ?? null
      }

      return true
    },

    post(message) {
      port?.postMessage(message)
    },

    close,
  }
}
