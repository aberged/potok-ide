// Puts a pinned group elsewhere by dragging it by its grip: in the strip above
// the root's groups and in the viewer's column of groups. The order is the
// profile's, so the server keeps it (`PotokIde.Social.PinnedGroups.reorder/2`)
// and the other pages of the profile follow.
//
// Only the grip carries `touch-action: none` (see the templates), so a finger
// scrolls the strip or the column over the rest of an item, and a long press
// on the item's link still opens the link menu.
const DRAG_START = 4
const EDGE = 48
const SCROLL_STEP = 14

export const PinnedReorder = {
  mounted() {
    this.axis = this.el.dataset.pinnedReorder === "y" ? "y" : "x"
    this.onPointerDown = event => this.start(event)
    this.el.addEventListener("pointerdown", this.onPointerDown)
  },

  updated() {
    if (this.item && !this.el.contains(this.item)) this.release()
  },

  destroyed() {
    this.el.removeEventListener("pointerdown", this.onPointerDown)
    this.release()
  },

  start(event) {
    if (!event.isPrimary || event.button !== 0) return

    const grip = event.target.closest?.("[data-pin-grip]")
    const item = grip && grip.closest("[data-pin-id]")
    if (!item || !this.el.contains(item)) return

    event.preventDefault()

    this.grip = grip
    this.item = item
    this.pointerId = event.pointerId
    this.startAt = this.coordinate(event)
    this.order = this.ids().join(",")

    this.onPointerMove = moveEvent => this.move(moveEvent)
    this.onPointerUp = upEvent => this.finish(upEvent)

    // The capture goes on the list and not on the grip: the tile moves in the
    // DOM while it drags, which takes a capture on a node inside it away.
    this.el.setPointerCapture?.(event.pointerId)
    this.el.addEventListener("pointermove", this.onPointerMove)
    this.el.addEventListener("pointerup", this.onPointerUp)
    this.el.addEventListener("pointercancel", this.onPointerUp)
    // In case the list itself goes while the pointer is down.
    window.addEventListener("pointerup", this.onPointerUp)
    window.addEventListener("pointercancel", this.onPointerUp)
  },

  move(event) {
    if (event.pointerId !== this.pointerId) return
    if (!this.el.contains(this.item)) return this.release()

    const at = this.coordinate(event)

    if (!this.moving) {
      if (Math.abs(at - this.startAt) < DRAG_START) return
      this.lift()
    }

    event.preventDefault()
    this.place(at)
    this.scroll(at)
  },

  finish(event) {
    if (event && event.pointerId !== this.pointerId) return

    const moved = this.moving
    const item = this.item
    this.release()

    if (!moved || !item) return

    const ids = this.ids()
    if (ids.join(",") === this.order) return

    this.pushEvent("pinned_reorder", {ids, id: Number(item.dataset.pinId)})
  },

  // The item stays where the pointer left it; the server answers with the
  // order it kept, which is this one.
  place(at) {
    const others = Array.from(this.el.querySelectorAll("[data-pin-id]")).filter(
      element => element !== this.item
    )
    const before = others.find(element => this.middle(element) > at)

    if (before !== this.item.nextElementSibling) this.el.insertBefore(this.item, before || null)
  },

  // The strip and the column scroll while a tile is held at their edge.
  scroll(at) {
    const scroller = this.scroller()
    const box = scroller.getBoundingClientRect()

    if (this.axis === "x") {
      if (at < box.left + EDGE) scroller.scrollLeft -= SCROLL_STEP
      else if (at > box.right - EDGE) scroller.scrollLeft += SCROLL_STEP
    } else {
      if (at < box.top + EDGE) scroller.scrollTop -= SCROLL_STEP
      else if (at > box.bottom - EDGE) scroller.scrollTop += SCROLL_STEP
    }
  },

  lift() {
    this.moving = true
    this.snap = this.el.style.scrollSnapType
    this.el.style.scrollSnapType = "none"
    this.item.classList.add("opacity-70", "ring-2", "ring-primary/40", "rounded-2xl")
  },

  release() {
    if (this.grip) {
      this.el.removeEventListener("pointermove", this.onPointerMove)
      this.el.removeEventListener("pointerup", this.onPointerUp)
      this.el.removeEventListener("pointercancel", this.onPointerUp)
      window.removeEventListener("pointerup", this.onPointerUp)
      window.removeEventListener("pointercancel", this.onPointerUp)

      if (this.el.hasPointerCapture?.(this.pointerId)) {
        this.el.releasePointerCapture(this.pointerId)
      }
    }

    if (this.moving) {
      this.el.style.scrollSnapType = this.snap || ""
      this.item?.classList.remove("opacity-70", "ring-2", "ring-primary/40", "rounded-2xl")
    }

    this.grip = null
    this.item = null
    this.pointerId = null
    this.moving = false
  },

  ids() {
    return Array.from(this.el.querySelectorAll("[data-pin-id]")).map(element =>
      Number(element.dataset.pinId)
    )
  },

  coordinate(event) {
    return this.axis === "x" ? event.clientX : event.clientY
  },

  middle(element) {
    const box = element.getBoundingClientRect()
    return this.axis === "x" ? box.left + box.width / 2 : box.top + box.height / 2
  },

  scroller() {
    if (this.axis === "x") return this.el
    return this.el.closest("#group-sidebar-scroll, #group-sidebar-sheet-scroll") || this.el
  },
}
