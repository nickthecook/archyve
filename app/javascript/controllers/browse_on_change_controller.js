import { Controller } from "@hotwired/stimulus"

// Presses the Browse button beside a select when the select changes. Fields
// named in `clears` described the previous choice — a library on the old
// server, folders in the old library — so they are dropped first rather than
// riding along in the query string and being applied to the new one.
export default class extends Controller {
  static targets = ["browse"]
  static values = { clears: Array }

  browse() {
    const form = this.element.closest("form")

    for (const name of this.clearsValue) {
      form.querySelectorAll(`[name="${name}"]`).forEach(clear)
    }

    form.requestSubmit(this.browseTarget)
  }
}

// The folder list's hidden empty value stays, so a cleared list still submits
// as empty rather than as absent.
function clear(field) {
  if (field.type === "checkbox") field.checked = false
  else if (field.type !== "hidden") field.disabled = true
}
