/* Unified iPadOS 16–17 Safari/WebKit Compatibility Pack (com.tony.webcompat 1.1.0).
 * Feature-detected, zero hardcoded CDN hashes, zero multi-MB static bundle bloat.
 * Backports key Safari 16.4 / 17 / 18 / 26 WebKit & ES2023-2025 APIs so modern web apps
 * (Porsche Design System v4.x, AI web UIs, Auth0, Next.js/Angular/Stencil SPAs) work cleanly.
 */
(function () {
  "use strict";
  if (window.__tonyWebCompatInstalled) return;
  window.__tonyWebCompatInstalled = true;

  function defProto(obj, name, value) {
    if (!obj || typeof obj[name] === "function") return;
    try {
      Object.defineProperty(obj, name, {
        configurable: true,
        writable: true,
        value: value
      });
    } catch (_) {
      try { obj[name] = value; } catch (__) {}
    }
  }

  // 1. Constructable Stylesheets (Safari 16.4+): new CSSStyleSheet / replaceSync / adoptedStyleSheets
  var needsConstructable = false;
  try {
    var testSheet = new CSSStyleSheet();
    if (typeof testSheet.replaceSync !== "function" ||
        (typeof document !== "undefined" && !("adoptedStyleSheets" in document))) {
      needsConstructable = true;
    }
  } catch (_) {
    needsConstructable = true;
  }

  if (needsConstructable && typeof document !== "undefined") {
    var sheetTextMap = new WeakMap();
    var sheetNodesMap = new WeakMap();

    function syncSheetNodes(sheet) {
      var nodes = sheetNodesMap.get(sheet);
      if (!nodes) return;
      var css = sheetTextMap.get(sheet) || "";
      nodes.forEach(function (node) {
        if (node.textContent !== css) node.textContent = css;
      });
    }

    function TonyCSSStyleSheet() {
      sheetTextMap.set(this, "");
      sheetNodesMap.set(this, new Set());
    }
    TonyCSSStyleSheet.prototype.replaceSync = function (text) {
      sheetTextMap.set(this, String(text == null ? "" : text));
      syncSheetNodes(this);
    };
    TonyCSSStyleSheet.prototype.replace = function (text) {
      try {
        this.replaceSync(text);
        return Promise.resolve(this);
      } catch (err) {
        return Promise.reject(err);
      }
    };
    TonyCSSStyleSheet.prototype.insertRule = function (rule) {
      var prev = sheetTextMap.get(this) || "";
      sheetTextMap.set(this, prev + "\n" + String(rule || ""));
      syncSheetNodes(this);
      return 0;
    };
    TonyCSSStyleSheet.prototype.deleteRule = function () {};
    Object.defineProperty(TonyCSSStyleSheet.prototype, "cssRules", {
      get: function () { return []; }
    });

    try { window.CSSStyleSheet = TonyCSSStyleSheet; } catch (_) {}

    function installAdopted(proto, getContainer) {
      if (!proto || "adoptedStyleSheets" in proto) return;
      var rootSheets = new WeakMap();
      var rootStyleEls = new WeakMap();

      Object.defineProperty(proto, "adoptedStyleSheets", {
        configurable: true,
        enumerable: true,
        get: function () { return rootSheets.get(this) || []; },
        set: function (sheets) {
          var arr = Array.isArray(sheets) ? sheets.slice() : [];
          var prevEls = rootStyleEls.get(this) || [];
          prevEls.forEach(function (el) {
            if (el.parentNode) el.parentNode.removeChild(el);
          });
          var container = getContainer(this);
          var nextEls = [];
          if (container) {
            arr.forEach(function (s) {
              var style = document.createElement("style");
              style.setAttribute("data-tony-adopted", "1");
              style.textContent = sheetTextMap.get(s) || "";
              container.appendChild(style);
              nextEls.push(style);
              var set = sheetNodesMap.get(s);
              if (set) set.add(style);
            });
          }
          rootSheets.set(this, arr);
          rootStyleEls.set(this, nextEls);
        }
      });
    }

    installAdopted(Document.prototype, function (doc) { return doc.head || doc.documentElement; });
    if (typeof ShadowRoot !== "undefined") {
      installAdopted(ShadowRoot.prototype, function (sr) { return sr; });
    }
  }

  // 2. HTMLElement.prototype.attachInternals (Safari 16.4+)
  if (typeof HTMLElement !== "undefined") {
    defProto(HTMLElement.prototype, "attachInternals", function () {
      var el = this;
      return {
        shadowRoot: el.shadowRoot || null,
        form: el.closest ? el.closest("form") : null,
        labels: [],
        states: typeof Set !== "undefined" ? new Set() : null,
        willValidate: false,
        validity: { valid: true },
        validationMessage: "",
        setFormValue: function () {},
        setValidity: function () {},
        checkValidity: function () { return true; },
        reportValidity: function () { return true; }
      };
    });

    // 3. Basic Popover API shim (Safari 17.0+)
    defProto(HTMLElement.prototype, "showPopover", function () {
      this.setAttribute("data-tony-popover-open", "1");
      if (this.style && this.style.display === "none") this.style.display = "";
      try {
        this.dispatchEvent(new Event("toggle"));
      } catch (_) {}
    });
    defProto(HTMLElement.prototype, "hidePopover", function () {
      this.removeAttribute("data-tony-popover-open");
      if (this.style) this.style.display = "none";
      try {
        this.dispatchEvent(new Event("toggle"));
      } catch (_) {}
    });
    defProto(HTMLElement.prototype, "togglePopover", function (force) {
      var open = this.hasAttribute("data-tony-popover-open");
      var next = typeof force === "boolean" ? force : !open;
      if (next) this.showPopover(); else this.hidePopover();
      return next;
    });
  }

  // 4. Element.prototype.checkVisibility (Safari 17.4+)
  if (typeof Element !== "undefined") {
    defProto(Element.prototype, "checkVisibility", function (opts) {
      if (!this.isConnected) return false;
      var style = typeof getComputedStyle === "function" ? getComputedStyle(this) : null;
      if (!style) return true;
      if (style.display === "none" || style.contentVisibility === "hidden") return false;
      if (opts && opts.checkVisibilityCSS &&
          (style.visibility === "hidden" || style.visibility === "collapse")) {
        return false;
      }
      if (opts && opts.checkOpacity && parseFloat(style.opacity) === 0) return false;
      return true;
    });
  }

  // 5. URL.canParse (Safari 17.0+) & URL.parse (Safari 18.0+)
  if (typeof URL !== "undefined") {
    if (typeof URL.canParse !== "function") {
      URL.canParse = function (url, base) {
        try { new URL(url, base); return true; } catch (_) { return false; }
      };
    }
    if (typeof URL.parse !== "function") {
      URL.parse = function (url, base) {
        try { return new URL(url, base); } catch (_) { return null; }
      };
    }
  }

  // 6. AbortSignal.timeout (Safari 16.4+) & AbortSignal.any (Safari 17.4+)
  if (typeof AbortSignal !== "undefined" && typeof AbortController !== "undefined") {
    if (typeof AbortSignal.timeout !== "function") {
      AbortSignal.timeout = function (ms) {
        var ctrl = new AbortController();
        setTimeout(function () {
          try { ctrl.abort(new DOMException("TimeoutError", "TimeoutError")); }
          catch (_) { ctrl.abort(); }
        }, ms);
        return ctrl.signal;
      };
    }
    if (typeof AbortSignal.any !== "function") {
      AbortSignal.any = function (signals) {
        var ctrl = new AbortController();
        var list = Array.from(signals || []);
        for (var i = 0; i < list.length; i++) {
          var s = list[i];
          if (s && s.aborted) {
            ctrl.abort(s.reason);
            return ctrl.signal;
          }
        }
        list.forEach(function (s) {
          if (!s || typeof s.addEventListener !== "function") return;
          s.addEventListener("abort", function () {
            if (!ctrl.signal.aborted) ctrl.abort(s.reason);
          }, { once: true });
        });
        return ctrl.signal;
      };
    }
  }

  // 7. requestIdleCallback / cancelIdleCallback (Safari 18.4 / iPadOS 26!)
  if (typeof window.requestIdleCallback !== "function") {
    window.requestIdleCallback = function (cb, opts) {
      var start = Date.now();
      var delay = (opts && typeof opts.timeout === "number") ? Math.min(50, Math.max(1, opts.timeout)) : 1;
      return setTimeout(function () {
        cb({
          didTimeout: false,
          timeRemaining: function () { return Math.max(0, 50 - (Date.now() - start)); }
        });
      }, delay);
    };
  }
  if (typeof window.cancelIdleCallback !== "function") {
    window.cancelIdleCallback = function (id) { clearTimeout(id); };
  }

  // 8. Promise.withResolvers (Safari 17.4+) & Promise.try (ES2025 / Safari 18.2+)
  if (typeof Promise !== "undefined") {
    if (typeof Promise.withResolvers !== "function") {
      Promise.withResolvers = function () {
        var resolve, reject;
        var promise = new Promise(function (res, rej) { resolve = res; reject = rej; });
        return { promise: promise, resolve: resolve, reject: reject };
      };
    }
    if (typeof Promise.try !== "function") {
      Promise.try = function (fn) {
        var args = Array.prototype.slice.call(arguments, 1);
        return new Promise(function (resolve) {
          resolve(fn.apply(undefined, args));
        });
      };
    }
  }

  // 9. Object.groupBy & Map.groupBy (Safari 17.4+)
  if (typeof Object.groupBy !== "function") {
    Object.groupBy = function (items, cb) {
      var out = Object.create(null);
      var i = 0;
      for (var item of items) {
        var key = cb(item, i++);
        if (!out[key]) out[key] = [];
        out[key].push(item);
      }
      return out;
    };
  }
  if (typeof Map !== "undefined" && typeof Map.groupBy !== "function") {
    Map.groupBy = function (items, cb) {
      var out = new Map();
      var i = 0;
      for (var item of items) {
        var key = cb(item, i++);
        var arr = out.get(key);
        if (!arr) { arr = []; out.set(key, arr); }
        arr.push(item);
      }
      return out;
    };
  }

  // 10. ES2023 Array non-mutating & findLast methods
  defProto(Array.prototype, "toSorted", function (cmp) { return this.slice().sort(cmp); });
  defProto(Array.prototype, "toReversed", function () { return this.slice().reverse(); });
  defProto(Array.prototype, "toSpliced", function (start, deleteCount) {
    var copy = this.slice();
    var rest = Array.prototype.slice.call(arguments, 2);
    if (arguments.length === 0) return copy;
    if (arguments.length === 1) { copy.splice(start); return copy; }
    copy.splice.apply(copy, [start, deleteCount].concat(rest));
    return copy;
  });
  defProto(Array.prototype, "with", function (idx, val) {
    var copy = this.slice();
    var i = idx < 0 ? copy.length + idx : idx;
    if (i < 0 || i >= copy.length) throw new RangeError("Invalid index");
    copy[i] = val;
    return copy;
  });
  defProto(Array.prototype, "findLast", function (pred, thisArg) {
    for (var i = this.length - 1; i >= 0; i--) {
      if (pred.call(thisArg, this[i], i, this)) return this[i];
    }
    return undefined;
  });
  defProto(Array.prototype, "findLastIndex", function (pred, thisArg) {
    for (var i = this.length - 1; i >= 0; i--) {
      if (pred.call(thisArg, this[i], i, this)) return i;
    }
    return -1;
  });

  // 11. ES2025 Set methods (Safari 17.0+)
  if (typeof Set !== "undefined") {
    defProto(Set.prototype, "union", function (other) {
      var res = new Set(this);
      other.forEach(function (v) { res.add(v); });
      return res;
    });
    defProto(Set.prototype, "intersection", function (other) {
      var res = new Set();
      this.forEach(function (v) { if (other.has(v)) res.add(v); });
      return res;
    });
    defProto(Set.prototype, "difference", function (other) {
      var res = new Set();
      this.forEach(function (v) { if (!other.has(v)) res.add(v); });
      return res;
    });
    defProto(Set.prototype, "symmetricDifference", function (other) {
      var res = new Set(this);
      other.forEach(function (v) { if (res.has(v)) res.delete(v); else res.add(v); });
      return res;
    });
    defProto(Set.prototype, "isSubsetOf", function (other) {
      var ok = true;
      this.forEach(function (v) { if (!other.has(v)) ok = false; });
      return ok;
    });
    defProto(Set.prototype, "isSupersetOf", function (other) {
      var ok = true;
      other.forEach(function (v) { if (!this.has(v)) ok = false; }, this);
      return ok;
    });
    defProto(Set.prototype, "isDisjointFrom", function (other) {
      var ok = true;
      this.forEach(function (v) { if (other.has(v)) ok = false; });
      return ok;
    });
  }

  // 12. RegExp.escape (ES2025 / Safari 18.2+)
  if (typeof RegExp !== "undefined" && typeof RegExp.escape !== "function") {
    RegExp.escape = function (str) {
      if (typeof str !== "string") throw new TypeError("RegExp.escape requires a string");
      return str.replace(/[.*+?^${}()|[\]\\\/-]/g, "\\$&");
    };
  }

  // 13. crypto.randomUUID fallback (for non-secure LAN contexts on Safari 16-17)
  if (typeof crypto !== "undefined" && typeof crypto.randomUUID !== "function" &&
      typeof crypto.getRandomValues === "function") {
    try {
      crypto.randomUUID = function () {
        var b = new Uint8Array(16);
        crypto.getRandomValues(b);
        b[6] = (b[6] & 0x0f) | 0x40;
        b[8] = (b[8] & 0x3f) | 0x80;
        var h = Array.prototype.map.call(b, function (x) {
          return (x < 16 ? "0" : "") + x.toString(16);
        });
        return h.slice(0, 4).join("") + "-" + h.slice(4, 6).join("") + "-" +
               h.slice(6, 8).join("") + "-" + h.slice(8, 10).join("") + "-" +
               h.slice(10, 16).join("");
      };
    } catch (_) {}
  }
})();
