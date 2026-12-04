// Runs the dart2js build of tool/web_smoke.dart on Node with just enough of
// the browser for lib/web.dart: a `document` whose <a> records each download
// (name, type and blob) in globalThis.__downloads.
//
//   node tool/web_smoke_node.js build/web_smoke.js
'use strict';
const path = require('path');
const { resolveObjectURL } = require('buffer');

globalThis.self = globalThis;
globalThis.__downloads = [];

// The object URL is released 40 s after the download: do not keep Node
// running for it.
const setTimeoutOrig = globalThis.setTimeout;
globalThis.setTimeout = (fn, ms, ...args) => {
  const t = setTimeoutOrig(fn, ms, ...args);
  if (ms >= 1000 && t && t.unref) t.unref();
  return t;
};

const children = new Set();
globalThis.document = {
  currentScript: null, // read by the dart2js bootstrap
  body: {
    appendChild(node) { children.add(node); return node; },
    removeChild(node) { children.delete(node); return node; },
  },
  createElement(tag) {
    if (tag !== 'a') throw new Error('unexpected element ' + tag);
    return {
      href: '', download: '', rel: '',
      click() {
        if (!children.has(this)) throw new Error('anchor not in the document');
        const blob = resolveObjectURL(this.href);
        if (!blob) throw new Error('object URL not found: ' + this.href);
        globalThis.__downloads.push({ name: this.download, type: blob.type, blob });
      },
    };
  },
};

process.on('unhandledRejection', (e) => { console.error(e); process.exit(1); });
require(path.resolve(process.argv[2]));
