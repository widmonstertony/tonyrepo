/* Unified iPadOS 16–17 Web/Login Compatibility Shim (com.tony.webcompat).
 * Feature-detected, zero hardcoded CDN hashes, zero multi-MB static bundle bloat.
 * Fixes modern Web Components & Auth/Login pages (including Porsche Design System v4.x,
 * Auth0, Next.js/Angular SPAs) on Safari 16.1–16.3 where Constructable Stylesheets and
 * ElementInternals were not yet supported, plus missing ES2023+/Web APIs.
 */
(function () {
  "use strict";
  if (window.__tonyWebCompatInstalled) return;
  window.__tonyWebCompatInstalled = true;

  // 1. Constructable Stylesheets (new CSSStyleSheet / replaceSync / replace / adoptedStyleSheets)
  // Missing on Safari < 16.4; required by StencilJS & Porsche Design System v4.x Web Components.
  var needsConstructable = false;
  try {
    var testSheet = new CSSStyleSheet();
    if (typeof testSheet.replaceSync !== "function" || !("adoptedStyleSheets" in document)) {
      needsConstructable = true;
    }
  } catch (e) {
    needsConstructable = true;
  }

  if (needsConstructable) {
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

    try {
      window.CSSStyleSheet = TonyCSSStyleSheet;
    } catch (_) {}

    function installAdopted(proto, getContainer) {
      if (!proto || "adoptedStyleSheets" in proto) return;
      var rootSheets = new WeakMap();
      var rootStyleEls = new WeakMap();

      Object.defineProperty(proto, "adoptedStyleSheets", {
        configurable: true,
        enumerable: true,
        get: function () {
          return rootSheets.get(this) || [];
        },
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

  // 2. HTMLElement.prototype.attachInternals (missing on Safari < 16.4; used by form Web Components)
  if (typeof HTMLElement !== "undefined" && typeof HTMLElement.prototype.attachInternals !== "function") {
    HTMLElement.prototype.attachInternals = function () {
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
    };
  }

  // 3. Modern Web/JS APIs commonly checked by login & SPA frameworks
  if (typeof URL !== "undefined" && typeof URL.canParse !== "function") {
    URL.canParse = function (url, base) {
      try {
        new URL(url, base);
        return true;
      } catch (_) {
        return false;
      }
    };
  }

  if (typeof AbortSignal !== "undefined" && typeof AbortSignal.timeout !== "function") {
    AbortSignal.timeout = function (ms) {
      var ctrl = new AbortController();
      setTimeout(function () {
        try { ctrl.abort(new DOMException("TimeoutError", "TimeoutError")); }
        catch (_) { ctrl.abort(); }
      }, ms);
      return ctrl.signal;
    };
  }

  if (typeof Promise !== "undefined" && typeof Promise.withResolvers !== "function") {
    Promise.withResolvers = function () {
      var resolve, reject;
      var promise = new Promise(function (res, rej) { resolve = res; reject = rej; });
      return { promise: promise, resolve: resolve, reject: reject };
    };
  }

  if (typeof Array.prototype.toSorted !== "function") {
    Object.defineProperty(Array.prototype, "toSorted", {
      configurable: true,
      writable: true,
      value: function (cmp) { return this.slice().sort(cmp); }
    });
  }
  if (typeof Array.prototype.toReversed !== "function") {
    Object.defineProperty(Array.prototype, "toReversed", {
      configurable: true,
      writable: true,
      value: function () { return this.slice().reverse(); }
    });
  }
  if (typeof Array.prototype.with !== "function") {
    Object.defineProperty(Array.prototype, "with", {
      configurable: true,
      writable: true,
      value: function (idx, val) {
        var copy = this.slice();
        var i = idx < 0 ? copy.length + idx : idx;
        if (i < 0 || i >= copy.length) throw new RangeError("Invalid index");
        copy[i] = val;
        return copy;
      }
    });
  }
})();
