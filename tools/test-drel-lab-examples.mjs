#!/usr/bin/env node
// Regression for the SDK Lab example apps (docs/site/lab/examples/).
//
// Each example is a single-file page the app opens in the host panel from
// https://drel.app/lab/examples/<id>/v1/index.html. Like the lab page itself,
// a page cannot be pointed at a local copy before the site ships it, so this
// harness runs each page's real inline script in a minimal fake DOM — built
// from the page's real markup — with a scripted host standing in for
// WKWebView. No browser and no simulator:
//
//   node --test tools/test-drel-lab-examples.mjs
//
// It checks three things.
//
// integrity  every example in `SDKLabExampleApps.all` has a page on disk,
//            every page on disk is registered, every example hangs on a real
//            catalogue interface, the site build lists them all, the coverage
//            doc agrees, every「使用前须知」line is copied verbatim from
//            preconditions.json, and every page keeps its top clear of the
//            host's floating「显示标题栏」button, and a fixed status line sits
//            above a floating button, opaque, not beside it;
// contract   the pages talk to the bridge script the framework injects
//            (`WebBridgePool.bridgeScriptSource`) and send action names and
//            JSON types the handlers validate;
// behaviour  what the page sends, what it draws when the host answers or an
//            event arrives, and that it explains itself instead of hanging
//            when there is no bridge (a plain browser) or a call is refused.
//
// What it cannot show: rendering (layout, dark mode, the native 80% panel)
// and the real gesture gate — one touch lets one protected call through, which
// is why no page chains two protected calls behind a single tap. Both need the
// site deploy plus a look in the app.
//
// The two sensor examples (gyro-charge, motion-compass) predate the page
// contract used here (a「使用前须知」notice and a live status line); they get
// the baseline checks only, and their behaviour is covered on a simulator by
// `SDKLabNavigationTests`.

import assert from 'node:assert/strict';
import {existsSync, readFileSync, readdirSync} from 'node:fs';
import test from 'node:test';
import path from 'node:path';
import {fileURLToPath} from 'node:url';
import vm from 'node:vm';

const root = fileURLToPath(new URL('..', import.meta.url));
const examplesRelative = 'docs/site/lab/examples';
const read = (relative) => readFileSync(path.join(root, relative), 'utf8');
const normalize = (text) => String(text ?? '').replace(/\s+/g, ' ').trim();
const settle = async () => {
  // A host reply is one microtask; a few event-loop turns cover a whole tap.
  for (let turn = 0; turn < 6; turn += 1) await new Promise((resolve) => setImmediate(resolve));
};

// ---------------------------------------------------------------------------
// The bridge script the host injects into every example page.
//
// Verbatim from WebBridgeKit `Sources/Core/WebBridgePool.swift`
// (`bridgeScriptSource`). The pages depend on its exact shapes: a reply
// resolves with the whole result object, a refusal rejects with
// `new Error(result.error)`, and an event arrives as `bark_<name>` carrying
// `detail`. The test "the framework bridge script is the one this harness
// runs" keeps this copy honest whenever the framework is checked out next to
// the app.
// ---------------------------------------------------------------------------
const bridgeScriptSource = `window.BarkBridge = {
    callNative: function(action, params) {
        console.log('[SEND] [Bark] callNative:', action, params);
        return new Promise((resolve, reject) => {
            const id = ++window.BarkBridge._callbackId;
            window.BarkBridge._callbacks[id] = { resolve, reject };
            const message = {
                action: action,
                params: params || {},
                callbackId: String(id)
            };
            try {
                window.webkit.messageHandlers.barkBridge.postMessage(message);
            } catch (error) {
                console.error('[FAIL] [Bark] Failed:', error);
                reject(error);
            }
        });
    },
    _callbackId: 0,
    _callbacks: {},
    receiveResult: function(result) {
        console.log('[RECV] [Bark] Received result:', result);
        const id = result.callbackId;
        let callback = this._callbacks[id];
        if (callback) {
            if (result.success !== false) {
                callback.resolve(result);
            } else {
                callback.reject(new Error(result.error || 'Unknown error'));
            }
            delete this._callbacks[id];
        }
    },
    receiveEvent: function(event, data) {
        console.log('[NOTIF] [Bark] Received event:', event, data);

        // 兼容旧的音频回调
        if (event === 'onAudioLevelChange' || event === 'onAudioLevel') {
            if (window.onAudioLevel) window.onAudioLevel(data.level !== undefined ? data.level : data);
            if (window.onAudioLevelChange) window.onAudioLevelChange(data.level !== undefined ? data.level : data);
        }

        // 手势事件回调
        if (event === 'onGesture') {
            if (window.onGesture) window.onGesture(data);
            const customEvent = new CustomEvent('bark_gesture', { detail: data });
            window.dispatchEvent(customEvent);
        }

        // 触发全局 CustomEvent
        const customEvent = new CustomEvent('bark_' + event, { detail: data });
        window.dispatchEvent(customEvent);
    }
};
console.log('[OK] [Bark] BarkBridge initialized');`;

// ---------------------------------------------------------------------------
// A minimal DOM, built from the page's real markup.
// ---------------------------------------------------------------------------
const VOID_ELEMENTS = new Set([
  'area', 'base', 'br', 'col', 'embed', 'hr', 'img', 'input', 'link', 'meta', 'param', 'source', 'track', 'wbr',
]);
const RAW_TEXT_ELEMENTS = new Set(['script', 'style']);
const ENTITIES = {'&amp;': '&', '&lt;': '<', '&gt;': '>', '&quot;': '"', '&#39;': "'", '&nbsp;': '\u00a0'};
const decodeEntities = (text) => text.replace(/&(amp|lt|gt|quot|#39|nbsp);/g, (entity) => ENTITIES[entity]);

class ClassList {
  constructor(node) {
    this.node = node;
  }

  get values() {
    return new Set(String(this.node.attributes.class ?? '').split(/\s+/).filter(Boolean));
  }

  write(values) {
    const names = [...values];
    if (names.length) this.node.attributes.class = names.join(' ');
    else delete this.node.attributes.class;
  }

  add(...names) {
    const values = this.values;
    names.forEach((name) => values.add(name));
    this.write(values);
  }

  remove(...names) {
    const values = this.values;
    names.forEach((name) => values.delete(name));
    this.write(values);
  }

  contains(name) {
    return this.values.has(name);
  }

  toggle(name, force) {
    const on = force === undefined ? !this.contains(name) : Boolean(force);
    if (on) this.add(name);
    else this.remove(name);
    return on;
  }
}

class TextNode {
  constructor(text) {
    this.text = text;
    this.parentNode = null;
  }

  get textContent() {
    return this.text;
  }
}

class Element {
  constructor(tagName) {
    this.tagName = tagName;
    this.attributes = {};
    this.children = [];
    this.parentNode = null;
    this.ownText = '';
    this.listeners = new Map();
    this.style = {};
    this.properties = {};
    this.classList = new ClassList(this);
  }

  get elements() {
    return this.children.filter((child) => child instanceof Element);
  }

  get textContent() {
    return this.ownText + this.children.map((child) => child.textContent).join('');
  }

  set textContent(value) {
    this.children = [];
    this.ownText = String(value);
  }

  get id() {
    return this.attributes.id ?? '';
  }

  get className() {
    return this.attributes.class ?? '';
  }

  set className(value) {
    this.attributes.class = String(value);
  }

  get disabled() {
    return this.properties.disabled === true;
  }

  set disabled(value) {
    this.properties.disabled = Boolean(value);
  }

  get hidden() {
    return Object.hasOwn(this.attributes, 'hidden');
  }

  set hidden(value) {
    if (value) this.setAttribute('hidden', '');
    else this.removeAttribute('hidden');
  }

  /** The live value of a form control; falls back to its `value` attribute. */
  get value() {
    return Object.hasOwn(this.properties, 'value') ? this.properties.value : (this.attributes.value ?? '');
  }

  set value(value) {
    this.properties.value = String(value);
  }

  setAttribute(name, value) {
    this.attributes[name] = String(value);
    if (name === 'style') {
      String(value).split(';').forEach((declaration) => {
        const separator = declaration.indexOf(':');
        if (separator < 0) return;
        this.style[declaration.slice(0, separator).trim()] = declaration.slice(separator + 1).trim();
      });
    }
  }

  getAttribute(name) {
    return Object.hasOwn(this.attributes, name) ? this.attributes[name] : null;
  }

  removeAttribute(name) {
    delete this.attributes[name];
  }

  hasAttribute(name) {
    return Object.hasOwn(this.attributes, name);
  }

  appendChild(child) {
    if (child.parentNode) child.parentNode.children.splice(child.parentNode.children.indexOf(child), 1);
    child.parentNode = this;
    this.children.push(child);
    return child;
  }

  addEventListener(type, listener) {
    if (!this.listeners.has(type)) this.listeners.set(type, new Set());
    this.listeners.get(type).add(listener);
  }

  removeEventListener(type, listener) {
    this.listeners.get(type)?.delete(listener);
  }

  /** Runs the listeners for `type`; `detail` is what a bridge event carries. */
  dispatch(type, {detail} = {}) {
    const event = {
      type,
      detail,
      target: this,
      currentTarget: this,
      defaultPrevented: false,
      preventDefault() {
        this.defaultPrevented = true;
      },
    };
    for (const listener of [...(this.listeners.get(type) || [])]) listener(event);
    return event;
  }

  click() {
    if (this.disabled) return false;
    this.dispatch('click');
    return true;
  }

  querySelector(selector) {
    return queryAll(this, selector)[0] ?? null;
  }

  /** Every element below this one, in document order. */
  descendants() {
    const found = [];
    for (const child of this.children) {
      if (!(child instanceof Element)) continue;
      found.push(child);
      found.push(...child.descendants());
    }
    return found;
  }
}

/** `tag#id.class[attr="v"]`, possibly as a descendant chain `#a .b`. */
function parseSelector(selector) {
  return selector.trim().split(/\s+/).map((compound) => {
    const match = /^([a-zA-Z][\w-]*)?((?:[#.][\w-]+|\[[^\]]+\])*)$/.exec(compound);
    if (!match) throw new Error(`unsupported selector: ${selector}`);
    const parsed = {tag: match[1] ? match[1].toLowerCase() : null, id: null, classes: [], attributes: []};
    for (const part of match[2].matchAll(/#([\w-]+)|\.([\w-]+)|\[([\w-]+)(?:="([^"]*)")?\]/g)) {
      if (part[1]) parsed.id = part[1];
      else if (part[2]) parsed.classes.push(part[2]);
      else parsed.attributes.push([part[3], part[4] ?? null]);
    }
    return parsed;
  });
}

function matchesCompound(element, part) {
  if (part.tag && element.tagName.toLowerCase() !== part.tag) return false;
  if (part.id !== null && element.id !== part.id) return false;
  const classes = element.classList.values;
  if (!part.classes.every((name) => classes.has(name))) return false;
  return part.attributes.every(([name, value]) => {
    if (!element.hasAttribute(name)) return false;
    return value === null || element.getAttribute(name) === value;
  });
}

function matchesChain(element, chain) {
  if (!matchesCompound(element, chain[chain.length - 1])) return false;
  let ancestor = element.parentNode;
  for (let index = chain.length - 2; index >= 0; index -= 1) {
    while (ancestor && !(ancestor instanceof Element && matchesCompound(ancestor, chain[index]))) {
      ancestor = ancestor.parentNode;
    }
    if (!ancestor) return false;
    ancestor = ancestor.parentNode;
  }
  return true;
}

function queryAll(scope, selector) {
  const chain = parseSelector(selector);
  return scope.descendants().filter((element) => matchesChain(element, chain));
}

/** Turns the page's markup into an element tree; scripts and styles stay as text. */
function parseHTML(source) {
  const document = new Element('#document');
  const stack = [document];
  let cursor = 0;
  while (cursor < source.length) {
    const open = source.indexOf('<', cursor);
    if (open < 0) {
      stack[stack.length - 1].appendChild(new TextNode(decodeEntities(source.slice(cursor))));
      break;
    }
    if (open > cursor) {
      const text = source.slice(cursor, open);
      if (text.trim()) stack[stack.length - 1].appendChild(new TextNode(decodeEntities(text)));
    }
    if (source.startsWith('<!--', open)) {
      cursor = source.indexOf('-->', open) + 3;
      continue;
    }
    if (source.startsWith('<!', open)) {
      cursor = source.indexOf('>', open) + 1;
      continue;
    }
    const close = source.indexOf('>', open);
    if (close < 0) throw new Error('unclosed tag');
    const inner = source.slice(open + 1, close).trimEnd();
    cursor = close + 1;
    if (inner.startsWith('/')) {
      const name = inner.slice(1).trim().toLowerCase();
      while (stack.length > 1) {
        const popped = stack.pop();
        if (popped.tagName.toLowerCase() === name) break;
      }
      continue;
    }
    const selfClosing = inner.endsWith('/');
    const body = selfClosing ? inner.slice(0, -1) : inner;
    const nameMatch = /^([a-zA-Z][\w:-]*)/.exec(body);
    if (!nameMatch) continue;
    const tag = nameMatch[1];
    const element = new Element(tag);
    const attributeSource = body.slice(nameMatch[0].length);
    for (const attribute of attributeSource.matchAll(/([^\s=/>]+)(?:\s*=\s*("([^"]*)"|'([^']*)'|[^\s>]+))?/g)) {
      element.setAttribute(attribute[1], attribute[3] ?? attribute[4] ?? attribute[2] ?? '');
    }
    stack[stack.length - 1].appendChild(element);
    if (selfClosing || VOID_ELEMENTS.has(tag.toLowerCase())) continue;
    if (RAW_TEXT_ELEMENTS.has(tag.toLowerCase())) {
      const end = source.toLowerCase().indexOf(`</${tag.toLowerCase()}>`, cursor);
      const text = source.slice(cursor, end < 0 ? source.length : end);
      if (text) element.appendChild(new TextNode(text));
      cursor = end < 0 ? source.length : source.indexOf('>', end) + 1;
      continue;
    }
    stack.push(element);
  }
  return document;
}

/** The page as its script sees it: a `document` plus the window it gets. */
function makeDocument(documentElement) {
  const body = documentElement.elements.find((element) => element.tagName === 'body');
  const scripts = documentElement.descendants().filter((element) => element.tagName === 'script');
  const windowTarget = new Element('window');
  const documentListeners = new Map();
  return {
    windowTarget,
    document: {
      documentElement,
      body,
      hidden: false,
      createElement: (tag) => new Element(tag),
      createTextNode: (text) => new TextNode(text),
      getElementById: (id) => documentElement.descendants().find((element) => element.id === id) ?? null,
      querySelector: (selector) => queryAll(documentElement, selector)[0] ?? null,
      querySelectorAll: (selector) => queryAll(documentElement, selector),
      addEventListener(type, listener) {
        if (!documentListeners.has(type)) documentListeners.set(type, new Set());
        documentListeners.get(type).add(listener);
      },
      removeEventListener(type, listener) {
        documentListeners.get(type)?.delete(listener);
      },
      /** A document event that is not a bridge event (`visibilitychange`). */
      dispatch(type) {
        for (const listener of [...(documentListeners.get(type) || [])]) listener({type});
      },
    },
  };
}

// ---------------------------------------------------------------------------
// A controllable clock: pages animate with timers, tests decide when they run.
// ---------------------------------------------------------------------------
const EPOCH = Date.UTC(2026, 11, 6, 12, 0, 0);

function createClock() {
  let now = 0;
  let sequence = 0;
  const timers = new Map();
  const schedule = (callback, ms, interval) => {
    sequence += 1;
    timers.set(sequence, {callback, due: now + Math.max(0, ms || 0), interval});
    return sequence;
  };
  return {
    get now() {
      return now;
    },
    setTimeout: (callback, ms) => schedule(callback, ms, 0),
    setInterval: (callback, ms) => schedule(callback, ms, Math.max(1, ms || 1)),
    clearTimeout: (id) => timers.delete(id),
    clearInterval: (id) => timers.delete(id),
    /** Timers still waiting, oldest deadline first. */
    pending: () => [...timers.entries()]
      .sort((left, right) => left[1].due - right[1].due)
      .map(([id, timer]) => ({id, ms: timer.interval || timer.due - now})),
    /** Runs every timer that falls due within `ms`, in order, moving the clock. */
    advance(ms) {
      const end = now + ms;
      for (;;) {
        const due = [...timers.entries()]
          .filter(([, timer]) => timer.due <= end)
          .sort((left, right) => left[1].due - right[1].due || left[0] - right[0])[0];
        if (!due) break;
        const [id, timer] = due;
        now = timer.due;
        if (timer.interval) timer.due += timer.interval;
        else timers.delete(id);
        timer.callback();
      }
      now = end;
    },
  };
}

/**
 * One example page in a box. `answer(message, lab)` plays the native side of
 * one bridge call: it returns the reply, or a promise of one (hold it to test a
 * reply that arrives late). `bare` is the page in a plain browser: no bridge.
 */
function createExample(item, {answer = async () => ({success: true, data: {}}), bare = false} = {}) {
  const html = read(`${examplesRelative}/${item.id}/v1/index.html`);
  const page = parseHTML(html);
  const {document, windowTarget} = makeDocument(page.elements.find((element) => element.tagName === 'html'));
  const scripts = document.documentElement.descendants().filter((element) => element.tagName === 'script');
  assert.equal(scripts.length, 1, `${item.id}: exactly one inline script`);
  const clock = createClock();
  const calls = [];
  const sandbox = {
    console: {log() {}, warn() {}, error() {}},
    document,
    navigator: {userAgent: 'drel-lab-examples-harness'},
    performance: {now: () => clock.now},
    CustomEvent: class {
      constructor(type, init) {
        this.type = type;
        this.detail = init && init.detail;
      }
    },
    Date: class extends Date {
      constructor(...args) {
        if (args.length === 0) super(EPOCH + clock.now);
        else super(...args);
      }

      static now() {
        return EPOCH + clock.now;
      }
    },
    setTimeout: clock.setTimeout,
    clearTimeout: clock.clearTimeout,
    setInterval: clock.setInterval,
    clearInterval: clock.clearInterval,
    requestAnimationFrame: (callback) => clock.setTimeout(callback, 16),
    innerHeight: 700,
    scrollTo() {},
  };
  sandbox.window = sandbox;
  sandbox.addEventListener = windowTarget.addEventListener.bind(windowTarget);
  sandbox.removeEventListener = windowTarget.removeEventListener.bind(windowTarget);
  // The bridge script hands events to the page with `window.dispatchEvent`.
  sandbox.dispatchEvent = (event) => windowTarget.dispatch(event.type, {detail: event.detail});
  vm.createContext(sandbox);
  const lab = {
    html,
    calls,
    clock,
    sandbox,
    node: (selector) => document.querySelector(selector),
    all: (selector) => document.querySelectorAll(selector),
    text: (selector) => normalize(document.querySelector(selector)?.textContent),
    click(selector) {
      const element = document.querySelector(selector);
      assert.ok(element, `${selector} exists`);
      assert.equal(element.tagName, 'button', `${selector} is a button`);
      return element.click();
    },
    /** A pointer event on a hold control (`pointerdown` / `pointerup`). */
    pointer(selector, type) {
      const element = document.querySelector(selector);
      assert.ok(element, `${selector} exists`);
      return element.dispatch(type);
    },
    /** What the page asked the host for, in order: the action plus its params. */
    // Through JSON so the objects are plain host-realm objects (the page built them in the vm context).
    sent: () => JSON.parse(JSON.stringify(calls.map((call) => ({action: call.action, params: call.params})))),
    emit(event, detail) {
      sandbox.BarkBridge.receiveEvent(event, detail);
    },
    windowEvent(type) {
      windowTarget.dispatch(type);
    },
    documentEvent(type) {
      document.dispatch(type);
    },
    advance: (ms) => clock.advance(ms),
  };
  if (!bare) {
    // In the app the page posts to `messageHandlers.barkBridge` and the reply
    // comes back through the bridge script's own `receiveResult`.
    sandbox.webkit = {
      messageHandlers: {
        barkBridge: {
          postMessage(message) {
            calls.push(message);
            Promise.resolve()
              .then(() => answer(message, lab))
              .then(
                (reply) => sandbox.BarkBridge.receiveResult({
                  callbackId: message.callbackId,
                  messageId: message.callbackId,
                  ...reply,
                }),
                (error) => sandbox.BarkBridge.receiveResult({
                  callbackId: message.callbackId,
                  messageId: message.callbackId,
                  success: false,
                  error: `harness: the scripted host threw: ${error.message}`,
                }),
              );
          },
        },
      },
    };
    vm.runInContext(bridgeScriptSource, sandbox, {filename: 'WebBridgePool.bridgeScriptSource'});
  }
  vm.runInContext(scripts[0].textContent, sandbox, {filename: `${item.id}/v1/index.html`});
  return lab;
}

// ---------------------------------------------------------------------------
// Registry, catalogue and the published preconditions.
// ---------------------------------------------------------------------------
const ENTRY = /example\(\s*"([\w-]+)",\s*"([^"]*)",\s*"([^"]*)",\s*\[([^\]]*)\]\s*\)/g;

/** The examples `SDKLabExampleApps.all` registers, read from its source. */
function parseRegistry(registrySource) {
  const body = /static let all: \[SDKLabExampleApp\] = \[\n([\s\S]*?)\n    \]/.exec(registrySource)?.[1];
  if (body === undefined) return null;
  return {
    body,
    entries: [...body.matchAll(ENTRY)].map((match) => ({
      id: match[1],
      name: match[2],
      summary: match[3],
      interfaces: match[4].split(',').map((value) => value.trim().replace(/^"|"$/g, '')).filter(Boolean),
    })),
  };
}

/**
 * Every way the registry, the disk and the catalogue can disagree. Pure over
 * its inputs, so the same file can feed it a bad sample (a deleted page, a
 * page nobody registered) without touching the working tree.
 */
function integrityProblems({
  registrySource, catalogSource, mediaSource, siteScriptSource, coverageSource, preconditions,
  pageIDs, readPage,
}) {
  const interfaces = new Set(
    [catalogSource, mediaSource].flatMap((source) =>
      [...source.matchAll(/interface\(\.init\(id: "([\w-]+)"/g)].map((match) => match[1])),
  );
  const registry = parseRegistry(registrySource);
  if (!registry) return ['SDKLabExampleApps.all could not be found in SDKLabCatalog.swift'];
  const {body, entries} = registry;
  const problems = [];
  const helperCalls = (body.match(/\bexample\(/g) ?? []).length;
  if (helperCalls !== entries.length) {
    problems.push(`SDKLabExampleApps.all has ${helperCalls} entries but only ${entries.length} read as example("id", "名称", "摘要", ["接口"]); register new examples through the helper`);
  }
  if (/\bSDKLabExampleApp\(/.test(body)) {
    problems.push('SDKLabExampleApps.all builds an app without the `example` helper, so the registry could not be read');
  }
  if (entries[0]?.id !== 'gyro-charge') {
    problems.push('the first example must stay gyro-charge: the open-web-preview demo opens SDKLabExampleApps.all.first');
  }

  const ids = new Set();
  const names = new Set();
  for (const entry of entries) {
    if (ids.has(entry.id)) problems.push(`${entry.id} is registered twice`);
    ids.add(entry.id);
    if (names.has(entry.name)) problems.push(`「${entry.name}」is the name of two examples`);
    names.add(entry.name);
    if (!/^[a-z0-9-]+$/.test(entry.id)) problems.push(`${entry.id || '(empty)'} is not a URL path segment (lowercase letters, digits, hyphens)`);
    if (!entry.name) problems.push(`${entry.id} has no name`);
    if (!entry.summary) problems.push(`${entry.id} has no summary`);
    if (entry.interfaces.length === 0) problems.push(`${entry.id} hangs on no interface`);
    for (const interfaceID of entry.interfaces) {
      if (!interfaces.has(interfaceID)) problems.push(`${entry.id} hangs on ${interfaceID}, which is not in the catalogue`);
    }
    const html = readPage(entry.id);
    if (html === null) {
      problems.push(`${entry.id} is registered but ${examplesRelative}/${entry.id}/v1/index.html does not exist`);
      continue;
    }
    problems.push(...pageProblems(entry, html, preconditions));
  }
  for (const id of pageIDs) {
    if (!ids.has(id)) problems.push(`${examplesRelative}/${id}/v1/index.html exists but is not registered in SDKLabExampleApps.all`);
  }

  const listed = /for example in ([^;]+); do/.exec(siteScriptSource)?.[1].replace(/\\\n/g, ' ').split(/\s+/).filter(Boolean) ?? [];
  for (const id of ids) {
    if (!listed.includes(id)) problems.push(`tools/build-drel-lab-site.sh does not check for ${id}`);
  }
  for (const id of listed) {
    if (!ids.has(id)) problems.push(`tools/build-drel-lab-site.sh checks for ${id}, which is not registered`);
  }

  const rows = new Map(
    [...coverageSource.matchAll(/^\| \d+ \| `([\w-]+)` \|.*\| ([^|]*) \|$/gm)].map((match) => [match[1], normalize(match[2])]),
  );
  const covered = new Set(entries.flatMap((entry) => entry.interfaces));
  for (const [interfaceID, cell] of rows) {
    if (covered.has(interfaceID) && !cell.startsWith('有')) {
      problems.push(`docs/sdk-lab-coverage.md still says「${cell}」for ${interfaceID}, which has an example now`);
    }
    // 「有：<名称>」names an example app; 「有（经示例面板）」means the device
    // demo borrows the panel, which is not an example of that interface.
    if (!covered.has(interfaceID) && cell.startsWith('有：')) {
      problems.push(`docs/sdk-lab-coverage.md says「${cell}」for ${interfaceID}, but no registered example lists it`);
    }
  }
  for (const interfaceID of covered) {
    if (!rows.has(interfaceID)) problems.push(`docs/sdk-lab-coverage.md has no row for ${interfaceID}`);
  }
  return problems;
}

/**
 * What one page must contain whatever it does. Every page gets the baseline;
 * a page wrapped in `<main id="example">` also carries the batch-1 contract:
 * the registered name in its title and heading, an empty live status line and
 * a「使用前须知」notice copied line for line from preconditions.json.
 */
function pageProblems(entry, html, preconditions) {
  const problems = [];
  const fail = (message) => problems.push(`${entry.id}: ${message}`);
  const need = (condition, message) => {
    if (!condition) fail(message);
  };
  need(html.startsWith('<!doctype html>'), 'does not start with <!doctype html>');
  need(/<html lang="zh-CN">/.test(html), 'is not tagged zh-CN');
  need(
    html.includes('<meta name="viewport" content="width=device-width,initial-scale=1,viewport-fit=cover">'),
    'viewport is not device-width with viewport-fit=cover',
  );
  need(html.includes('示例应用 · 下滑可关闭，标题栏上推可全屏'), 'does not tell the user how the panel closes and expands');
  need(html.includes('@media (prefers-color-scheme: dark)'), 'has no dark mode');
  need(html.includes('env(safe-area-inset-bottom)'), 'does not reserve the bottom safe area');
  // Runtime fullscreen starts the page at the panel's top edge, where the host
  // floats its 44pt「显示标题栏」button 8pt down. The page cannot tell that state
  // from the sheet, so both get the same top padding: at least the button's 56pt.
  const wrapRule = /\.wrap\s*\{([^}]*)\}/.exec(html)?.[1] ?? '';
  const wrapTop = /(?:^|;)\s*padding:\s*([\d.]+)px\b/.exec(wrapRule);
  need(
    wrapTop && Number(wrapTop[1]) >= 56,
    `does not keep the top 56px clear of the host's floating「显示标题栏」button (.wrap top padding is ${wrapTop ? `${wrapTop[1]}px` : 'not a plain px value'})`,
  );
  // A page with a floating button and a fixed status line keeps the line on a
  // row of its own above the button, out of the touches, and opaque in every
  // theme: a 94% background let the article scrolled underneath read through.
  const fab = /\n\.fab \{ position: fixed;([^}]*)\}/.exec(html)?.[1];
  const statusLine = /\n\.status \{ position: fixed;([^}]*)\}/.exec(html)?.[1];
  if (fab && statusLine) {
    const fromBottom = (declarations) => Number(/(?:^|;)\s*bottom:\s*calc\(([\d.]+)px/.exec(declarations)?.[1] ?? NaN);
    const buttonTop = fromBottom(fab) + Number(/(?:^|;)\s*min-height:\s*([\d.]+)px/.exec(fab)?.[1] ?? NaN);
    need(fromBottom(statusLine) >= buttonTop, 'the status line shares the floating button\'s row instead of sitting above it');
    need(/pointer-events:\s*none/.test(statusLine), 'the status line takes touches');
    need(!/\.status\s*\{[^}]*rgba\(/.test(html), 'the status line is see-through');
  }
  need(!/<script\s+[^>]*src=/.test(html), 'loads an external script');
  need(!/<link\b/.test(html), 'loads an external stylesheet or resource');
  need(!/url\(\s*["']?https?:/.test(html), 'loads an external CSS resource');
  need(!/\s(?:src|href)="https?:\/\//.test(html), 'loads or links an external resource');
  need((html.match(/<script>/g) ?? []).length === 1, 'carries exactly one inline script');
  need(!/[\u{1F000}-\u{1FAFF}\u{2600}-\u{27BF}]/u.test(html), 'uses an emoji; icons are inline SVG');
  need(html.includes(`<title>${entry.name} · Drel SDK 示例</title>`), 'title does not carry the registered name');

  const main = /<main class="wrap" id="example" data-example="([^"]+)">/.exec(html);
  if (!main) return problems;
  need(main[1] === entry.id, `is wrapped as data-example="${main[1]}"`);
  need(html.includes(`<h1>${entry.name}</h1>`), 'heading does not carry the registered name');
  need(html.includes('<p class="status" id="status" role="status" aria-live="polite"></p>'), 'has no empty live status line');

  // The notice: every line copied from preconditions.json, and everything
  // that can make the call fail or be invisible is in it.
  const box = /<section class="warn"[^>]*>([\s\S]*?)<\/section>/.exec(html);
  const rows = [...(box?.[1] ?? '').matchAll(
    /<div class="warn-row" data-source="([\w-]+):(\d+)"><svg[^>]*>.*?<\/svg><span><strong>(.*?)<\/strong> (.*?)<\/span><\/div>/g,
  )].map((match) => ({interfaceID: match[1], index: Number(match[2]), text: normalize(`${match[3]} ${match[4]}`)}));
  const key = (item) => `${item.title}\u0000${item.detail}`;
  const citable = new Map();
  const required = new Map();
  for (const interfaceID of entry.interfaces) {
    (preconditions[interfaceID] ?? []).forEach((item) => {
      // Two kinds of line never belong in an example page: the one about
      // embedding these calls in another page (the host already vouches for
      // this document), and the one describing the lab's own demo path (an
      // example page *is* the real path that line points at).
      if (item.title.startsWith('网页应用需先声明') || item.title.startsWith('体验室里的演示路径')) return;
      citable.set(key(item), {interfaceID, item});
      // 「需要用户点击」may be spelled out (it explains a two-button page)
      // but never has to be: the example's own buttons are the gesture.
      if (item.kind !== 'userGesture') required.set(key(item), {interfaceID, item});
    });
  }
  if (!citable.size) {
    need(!box, 'draws a「使用前须知」notice although nothing can go wrong');
    return problems;
  }
  if (!box) {
    fail('has no「使用前须知」notice');
    return problems;
  }
  need(/class="warn-title"><svg[^>]*aria-hidden="true"/.test(box[1]), 'the notice title has no alert icon');
  const cited = [...new Set(rows.map((row) => row.interfaceID))].sort();
  const declared = /data-preconditions="([^"]*)"/.exec(html)?.[1].split(',').filter(Boolean) ?? [];
  need(
    cited.join(',') === [...new Set(declared)].sort().join(',') && declared.length === new Set(declared).size,
    'data-preconditions does not list, once each, the interfaces its rows cite',
  );
  for (const row of rows) {
    const item = preconditions[row.interfaceID]?.[row.index];
    if (!item || !entry.interfaces.includes(row.interfaceID)) {
      fail(`notice row cites ${row.interfaceID}:${row.index}, which is not an entry of this example`);
      continue;
    }
    if (row.text !== normalize(`${item.title} ${item.detail}`)) {
      fail(`notice row for ${row.interfaceID} reads「${row.text}」; preconditions.json says「${item.title} ${item.detail}」`);
    }
    if (!required.delete(key(item)) && item.kind !== 'userGesture') {
      fail(`lists「${item.title}」for ${row.interfaceID}, which this example does not need`);
    }
  }
  for (const missing of required.values()) {
    fail(`does not warn about「${missing.item.title}」(${missing.interfaceID})`);
  }
  return problems;
}

const preconditions = Object.fromEntries(
  JSON.parse(read('docs/site/lab/v1/preconditions.json')).interfaces.map((entry) => [entry.id, entry.preconditions]),
);
const realInputs = {
  registrySource: read('SuperApp/Sources/Views/SDKLab/SDKLabCatalog.swift'),
  catalogSource: read('SuperApp/Sources/Views/SDKLab/SDKLabCatalog.swift'),
  mediaSource: read('SuperApp/Sources/Views/SDKLab/SDKLabCatalog+Media.swift'),
  siteScriptSource: read('tools/build-drel-lab-site.sh'),
  coverageSource: read('docs/sdk-lab-coverage.md'),
  preconditions,
  pageIDs: readdirSync(path.join(root, examplesRelative), {withFileTypes: true})
    .filter((entry) => entry.isDirectory())
    .map((entry) => entry.name)
    .filter((id) => existsSync(path.join(root, examplesRelative, id, 'v1/index.html'))),
  readPage: (id) => (existsSync(path.join(root, examplesRelative, id, 'v1/index.html'))
    ? read(`${examplesRelative}/${id}/v1/index.html`)
    : null),
};
const examples = parseRegistry(realInputs.registrySource)?.entries ?? [];
const example = (id) => examples.find((item) => item.id === id);
/** The pages written against the contract in this file, and the control that makes their main call. */
const mainControl = {
  'haptic-metronome': '#pad',
  'spot-the-bug': '#capture',
  'clipboard-relay': '#write',
  'image-compress': '#pick',
  'where-am-i': '#locate',
  'sound-meter': '#hold',
  'immersive-reading': '#toggle',
};
const contractExamples = examples.filter((item) => Object.hasOwn(mainControl, item.id));

// ---------------------------------------------------------------------------
// Integrity
// ---------------------------------------------------------------------------

test('registry, disk and catalogue agree', () => {
  assert.deepEqual(integrityProblems(realInputs), []);
  assert.equal(examples.length, 9, 'the two sensor examples plus the seven in this batch');
  assert.equal(contractExamples.length, 7);
});

test('a registered example without a page, a page nobody registered and a dangling interface are reported', () => {
  const mutated = (change) => integrityProblems({...realInputs, ...change});
  assert.deepEqual(
    mutated({readPage: (id) => (id === 'sound-meter' ? null : realInputs.readPage(id))}),
    ['sound-meter is registered but docs/site/lab/examples/sound-meter/v1/index.html does not exist'],
  );
  assert.deepEqual(
    mutated({pageIDs: [...realInputs.pageIDs, 'orphan-demo']}),
    ['docs/site/lab/examples/orphan-demo/v1/index.html exists but is not registered in SDKLabExampleApps.all'],
  );
  const dangling = mutated({
    registrySource: realInputs.registrySource.replace('["captureScreenshot"]),', '["captureScreenshot", "noSuchAction"]),'),
  });
  assert.ok(
    dangling.includes('spot-the-bug hangs on noSuchAction, which is not in the catalogue'),
    dangling.join('\n'),
  );
  assert.deepEqual(
    mutated({siteScriptSource: realInputs.siteScriptSource.replace('sound-meter ', '')}),
    ['tools/build-drel-lab-site.sh does not check for sound-meter'],
  );
  const staleDoc = mutated({
    coverageSource: realInputs.coverageSource.replace('| 有：触感节拍器（节拍垫 + 跟拍） |', '| 无 |'),
  });
  assert.ok(staleDoc.some((problem) => problem.includes('still says「无」for vibrate')), staleDoc.join('\n'));
  const unreadable = mutated({
    registrySource: realInputs.registrySource.replace('example("sound-meter",', 'SDKLabExampleApp(id: "sound-meter",'),
  });
  assert.deepEqual(unreadable, [
    'SDKLabExampleApps.all builds an app without the `example` helper, so the registry could not be read',
    'docs/site/lab/examples/sound-meter/v1/index.html exists but is not registered in SDKLabExampleApps.all',
    'tools/build-drel-lab-site.sh checks for sound-meter, which is not registered',
    'docs/sdk-lab-coverage.md says「有：音量条」for audioLevel, but no registered example lists it',
  ]);
});

test('a page that drifted from the contract is reported', () => {
  const lint = (id, html) => pageProblems(example(id), html, preconditions);
  assert.deepEqual(
    lint('spot-the-bug', realInputs.readPage('spot-the-bug')
      .replace('content="width=device-width,initial-scale=1,viewport-fit=cover"', 'content="width=device-width"')
      .replace('<script>', '<script src="https://cdn.example.com/app.js">')),
    [
      'spot-the-bug: viewport is not device-width with viewport-fit=cover',
      'spot-the-bug: loads an external script',
      'spot-the-bug: loads or links an external resource',
      'spot-the-bug: carries exactly one inline script',
    ],
  );
  assert.deepEqual(
    lint('spot-the-bug', realInputs.readPage('spot-the-bug').replace('示例应用 · 下滑可关闭，标题栏上推可全屏', '示例应用')),
    ['spot-the-bug: does not tell the user how the panel closes and expands'],
  );
  assert.deepEqual(
    lint('clipboard-relay', realInputs.readPage('clipboard-relay').replace('<h1>剪贴板中转</h1>', '<h1>中转站</h1>')),
    ['clipboard-relay: heading does not carry the registered name'],
  );
  // The layout from before the top was reserved (20px, 24px) is the known-bad
  // sample: it put the first glyph of the heading under the host's button.
  assert.deepEqual(
    lint('spot-the-bug', realInputs.readPage('spot-the-bug').replace('padding: 60px 20px', 'padding: 20px 20px')),
    ['spot-the-bug: does not keep the top 56px clear of the host\'s floating「显示标题栏」button (.wrap top padding is 20px)'],
  );
  assert.deepEqual(
    lint('gyro-charge', realInputs.readPage('gyro-charge').replace('padding:60px 20px', 'padding:24px 20px')),
    ['gyro-charge: does not keep the top 56px clear of the host\'s floating「显示标题栏」button (.wrap top padding is 24px)'],
  );
  // The reading page's footer before the fix: the line squeezed into the
  // button's row, 13pt to spare, over a 94% background.
  assert.deepEqual(
    lint('immersive-reading', realInputs.readPage('immersive-reading')
      .replace('right: 16px; bottom: calc(72px + env(safe-area-inset-bottom)); left: 16px;', 'right: 124px; bottom: calc(22px + env(safe-area-inset-bottom)); left: 16px;')
      .replace('border-radius: 10px; background: #fff; text-align: left;', 'border-radius: 10px; background: rgba(255,255,255,.94); text-align: left;')),
    [
      'immersive-reading: the status line shares the floating button\'s row instead of sitting above it',
      'immersive-reading: the status line is see-through',
    ],
  );
});

test('a notice that was reworded, dropped or padded is reported', () => {
  const page = realInputs.readPage('where-am-i');
  const lint = (html) => integrityProblems({...realInputs, readPage: (id) => (id === 'where-am-i' ? html : realInputs.readPage(id))});
  assert.deepEqual(
    lint(page.replace('模拟器默认没有位置数据', '模拟器没有位置数据')),
    ['where-am-i: notice row for getLocation reads「模拟器需先设定位置 模拟器没有位置数据，要先在 Features ▸ Location 里选一个位置；真机首次定位可能要等几秒。」; '
      + 'preconditions.json says「模拟器需先设定位置 模拟器默认没有位置数据，要先在 Features ▸ Location 里选一个位置；真机首次定位可能要等几秒。」'],
  );
  assert.deepEqual(
    lint(page.replace(/\n    <div class="warn-row" data-source="getLocation:0">.*<\/div>/, '')),
    ['where-am-i: does not warn about「首次点击弹出定位授权」(getLocation)'],
  );
  assert.deepEqual(
    lint(page.replace('</section>', '<div class="warn-row" data-source="vibrate:0"><svg viewBox="0 0 24 24" aria-hidden="true"></svg>'
      + '<span><strong>需要真机才能感觉到</strong> 模拟器没有振动马达：调用会成功返回，但不会有振动。</span></div></section>')),
    [
      'where-am-i: data-preconditions does not list, once each, the interfaces its rows cite',
      'where-am-i: notice row cites vibrate:0, which is not an entry of this example',
    ],
  );
});

test('the framework bridge script is the one this harness runs', (t) => {
  const framework = path.join(root, '..', 'WebBridgeKit-Framework', 'Sources/Core/WebBridgePool.swift');
  if (!existsSync(framework)) {
    t.skip('the framework is not checked out next to the app; the CI job that runs this file has no framework');
    return;
  }
  const source = readFileSync(framework, 'utf8').match(/static let bridgeScriptSource: String = """\n([\s\S]*?)\n\s*"""/)[1];
  const frameworkScript = source.split('\n').map((line) => line.replace(/^ {8}/, '')).join('\n');
  assert.equal(bridgeScriptSource.trim(), frameworkScript);
});

// ---------------------------------------------------------------------------
// Every contract page
// ---------------------------------------------------------------------------

/** Presses the page's main control the way a finger would. */
function activate(lab, id) {
  if (id === 'sound-meter') lab.pointer('#hold', 'pointerdown');
  else lab.click(mainControl[id]);
}

/** Whether the page is waiting for the host to answer its main call. */
function waiting(lab, id) {
  return id === 'sound-meter'
    ? lab.node('#hold').classList.contains('active')
    : lab.node(mainControl[id]).disabled;
}

for (const item of contractExamples) {
  test(`${item.id}: loads with its heading, its notice and an empty status line`, () => {
    const lab = createExample(item);
    assert.equal(lab.text('h1'), item.name);
    assert.equal(lab.text('.meta'), '示例应用 · 下滑可关闭，标题栏上推可全屏');
    assert.ok(lab.text('.lede').length > 0, 'a one-line description');
    assert.equal(lab.node('.warn') !== null, lab.html.includes('<section class="warn"'), 'the notice in the markup is in the page');
    assert.equal(lab.text('#status'), '');
    assert.equal(lab.node(mainControl[item.id])?.tagName, 'button', 'the main control is a button');
    assert.equal(lab.calls.length, 0, 'nothing is called before the user acts');
  });

  test(`${item.id}: without the bridge it explains itself instead of hanging`, async () => {
    const lab = createExample(item, {bare: true});
    assert.equal(lab.sandbox.BarkBridge, undefined, 'a plain browser has no bridge');
    activate(lab, item.id);
    await settle();
    assert.equal(lab.calls.length, 0);
    assert.equal(lab.node('#status').classList.contains('failed'), true, 'the status line is marked failed');
    assert.match(lab.text('#status'), /Drel/, 'the message says where the page has to run');
    assert.equal(waiting(lab, item.id), false, 'the control is usable again');
  });

  test(`${item.id}: a refused call is reported and the control recovers`, async () => {
    const lab = createExample(item, {answer: async () => ({success: false, error: '请在应用前台通过页面交互发起此操作'})});
    activate(lab, item.id);
    assert.equal(waiting(lab, item.id), true, 'the control waits for the answer');
    await settle();
    assert.equal(lab.node('#status').classList.contains('failed'), true);
    assert.match(lab.text('#status'), /请在应用前台通过页面交互发起此操作/);
    assert.equal(waiting(lab, item.id), false);
    assert.equal(lab.sent().length, 1);
  });
}

// ---------------------------------------------------------------------------
// haptic-metronome — vibrate + haptic
// ---------------------------------------------------------------------------

test('haptic-metronome: each tap plays the next style of the bar, one call per tap', async () => {
  const lab = createExample(example('haptic-metronome'));
  const styles = ['heavy', 'light', 'light', 'selection'];
  for (const [index, style] of styles.entries()) {
    lab.click('#pad');
    assert.equal(lab.node('#pad').disabled, true, 'the pad waits for the host');
    await settle();
    assert.deepEqual(lab.sent().at(-1), {action: 'haptic', params: {style}}, `tap ${index + 1}`);
    assert.equal(lab.sent().length, index + 1, 'one touch, one protected call');
    assert.equal(lab.node('#pad').disabled, false);
    assert.equal(typeof lab.sent().at(-1).params.style, 'string');
  }
  assert.equal(lab.text('#pad-label'), 'selection · 选择');
  assert.match(lab.text('#status'), /^haptic · selection（选择）已触发/);
  assert.equal(lab.all('.beat.hit').length, 4, 'every beat of the bar is marked as played');
  assert.match(lab.text('#score'), /^已点 4 下 · 准 0 · 早 0 · 晚 0（没开节拍，不评分）$/);
  lab.click('#pad');
  await settle();
  assert.deepEqual(lab.sent().at(-1), {action: 'haptic', params: {style: 'heavy'}}, 'the bar starts over');
});

test('haptic-metronome: a style chip fires that style and shows it as pressed', async () => {
  const lab = createExample(example('haptic-metronome'));
  lab.all('#styles .chip').find((chip) => chip.getAttribute('data-style') === 'error').click();
  await settle();
  assert.deepEqual(lab.sent(), [{action: 'haptic', params: {style: 'error'}}]);
  assert.deepEqual(
    lab.all('#styles .chip').map((chip) => chip.getAttribute('aria-pressed')),
    ['false', 'false', 'false', 'false', 'false', 'true', 'false'],
    'every one of the seven styles is listed and only the last one is pressed',
  );
  lab.all('#styles .chip')[0].click();
  await settle();
  assert.deepEqual(lab.sent().at(-1), {action: 'haptic', params: {style: 'light'}});
  assert.equal(lab.all('#styles .chip')[0].getAttribute('aria-pressed'), 'true');
  assert.equal(lab.all('#styles .chip')[5].getAttribute('aria-pressed'), 'false');
});

test('haptic-metronome: vibrate sends a number of milliseconds', async () => {
  const lab = createExample(example('haptic-metronome'));
  lab.click('#vibrate-short');
  await settle();
  assert.deepEqual(lab.sent(), [{action: 'vibrate', params: {duration: 200}}]);
  assert.equal(typeof lab.sent()[0].params.duration, 'number');
  assert.equal(lab.text('#status'), 'vibrate · 200 毫秒：振动一下');
});

test('haptic-metronome: a long vibrate is one call and the page counts the pulses', async () => {
  const lab = createExample(example('haptic-metronome'));
  lab.click('#vibrate-long');
  await settle();
  assert.deepEqual(lab.sent(), [{action: 'vibrate', params: {duration: 4000}}]);
  assert.match(lab.text('#status'), /共 4 次$/);
  assert.equal(lab.node('#vibrate-long').classList.contains('pulsing'), false, 'the first pulse is over');
  lab.advance(1000);
  assert.equal(lab.node('#vibrate-long').classList.contains('pulsing'), true, 'second pulse');
  lab.advance(1000);
  assert.equal(lab.node('#vibrate-long').classList.contains('pulsing'), false, 'third pulse');
  lab.advance(2000);
  assert.equal(lab.node('#vibrate-long').classList.contains('pulsing'), false, 'the train is over');
  assert.equal(lab.clock.pending().length, 0);
  assert.equal(lab.sent().length, 1, 'a pulse train never needs a second call');
});

// A host that echoes the request is what WebBridgeKit 1.5.8 does for
// `haptic` and `vibrate` (framework #32, Drel #99): `data.style` and
// `data.duration` come back as they were sent, and nothing is flagged.
test('haptic-metronome: a host that echoes the request (WebBridgeKit 1.5.8) gets no warning at all', async () => {
  const lab = createExample(example('haptic-metronome'), {answer: async (message) => ({success: true, data: {...message.params}})});
  lab.click('#pad');
  await settle();
  assert.deepEqual(lab.sent(), [{action: 'haptic', params: {style: 'heavy'}}]);
  assert.equal(lab.text('#pad-label'), 'heavy · 重', 'the pad shows the style that was asked for and played');
  assert.equal(lab.text('#status'), 'haptic · heavy（重）已触发');
  assert.equal(lab.node('#status').className, 'status', 'nothing to flag');

  lab.all('#styles .chip')[5].click();
  await settle();
  assert.deepEqual(lab.sent().at(-1), {action: 'haptic', params: {style: 'error'}});
  assert.equal(lab.text('#status'), 'haptic · error（错误）已触发');
  assert.equal(lab.all('#styles .chip')[5].getAttribute('aria-pressed'), 'true', 'the style the host played stays pressed');

  lab.click('#vibrate-short');
  await settle();
  assert.equal(lab.text('#status'), 'vibrate · 200 毫秒：振动一下');
  lab.click('#vibrate-long');
  await settle();
  assert.deepEqual(lab.sent().at(-1), {action: 'vibrate', params: {duration: 4000}});
  assert.equal(lab.text('#status'), 'vibrate · 4000 毫秒：宿主立刻振一次，之后每秒一次，共 4 次');
  assert.equal(lab.node('#status').className, 'status');
  // The handler repeats once per whole second (`duration / 1000`, integer
  // division), so the page counts whole seconds too.
  assert.deepEqual(lab.clock.pending().map((timer) => timer.ms), [1000]);
});

// A host can still answer differently from the request — an older build, or a
// value the handler caps (`duration` at 10000). The page goes by what the host
// says it did and reports that; it never shows an effect that did not happen.
test('haptic-metronome: when the host answers with another style, the page reports that instead of the request', async () => {
  const lab = createExample(example('haptic-metronome'), {answer: async () => ({success: true, data: {style: 'medium'}})});
  lab.click('#pad');
  await settle();
  assert.deepEqual(lab.sent(), [{action: 'haptic', params: {style: 'heavy'}}], 'the request keeps its documented shape');
  assert.equal(lab.text('#pad-label'), 'medium · 中', 'the pad shows the style the host played');
  assert.equal(lab.text('#status'), '请求 heavy（重）；以下为 Drel 实际执行的参数：style = medium（中）');
  assert.equal(lab.node('#status').className, 'status warned');
  assert.equal(lab.node('#status').classList.contains('failed'), false, 'the call did succeed');

  lab.all('#styles .chip')[5].click();
  await settle();
  assert.deepEqual(lab.sent().at(-1), {action: 'haptic', params: {style: 'error'}});
  assert.equal(
    lab.all('#styles .chip')[5].getAttribute('aria-pressed'),
    'false',
    'a style the host did not play is not shown as pressed',
  );
  assert.equal(lab.all('#styles .chip').filter((chip) => chip.getAttribute('aria-pressed') === 'true').length, 0);
});

test('haptic-metronome: when the host answers with another duration, the page counts what the host did', async () => {
  // The handler caps `duration` at 10000 ms, so this is what an oversized
  // request comes back as on WebBridgeKit 1.5.8.
  const lab = createExample(example('haptic-metronome'), {answer: async () => ({success: true, data: {duration: 1000}})});
  lab.click('#vibrate-long');
  await settle();
  assert.deepEqual(lab.sent(), [{action: 'vibrate', params: {duration: 4000}}]);
  assert.equal(lab.text('#status'), '请求 4000 毫秒；以下为 Drel 实际执行的参数：duration = 1000 毫秒（振了 1 下）');
  assert.equal(lab.node('#status').className, 'status warned');
  lab.advance(5000);
  assert.equal(lab.node('#vibrate-long').classList.contains('pulsing'), false, 'no pulse train for a single vibration');
  assert.equal(lab.clock.pending().length, 0);
});

test('haptic-metronome: the metronome is visual only and follows the tempo', async () => {
  const lab = createExample(example('haptic-metronome'));
  lab.click('#metronome');
  assert.equal(lab.node('#metronome').textContent, '停止节拍');
  assert.equal(lab.all('.beat')[0].classList.contains('current'), true, 'the first beat sounds at once');
  assert.deepEqual(lab.clock.pending(), [{id: 1, ms: 500}], '120 beats a minute');
  lab.advance(500);
  assert.equal(lab.all('.beat')[1].classList.contains('current'), true);
  assert.equal(lab.all('.beat')[0].classList.contains('current'), false);
  assert.equal(lab.sent().length, 0, 'a timer never reaches the bridge');

  lab.click('[data-bpm="60"]');
  assert.equal(lab.node('[data-bpm="60"]').getAttribute('aria-pressed'), 'true');
  assert.equal(lab.node('[data-bpm="120"]').getAttribute('aria-pressed'), 'false');
  assert.equal(lab.clock.pending()[0].ms, 1000, 'a running metronome picks up the new tempo');

  lab.click('#metronome');
  assert.equal(lab.node('#metronome').textContent, '开始节拍');
  assert.equal(lab.clock.pending().length, 0);
  assert.equal(lab.all('.beat.current').length, 0);
});

test('haptic-metronome: with the metronome on, a tap is rated against the beat', async () => {
  const lab = createExample(example('haptic-metronome'));
  lab.click('#metronome');
  lab.advance(500);
  lab.click('#pad');
  await settle();
  assert.equal(lab.all('.beat')[0].querySelector('em').textContent, '准', 'right on the beat');

  lab.advance(350); // 350 ms after a beat at 120 bpm: 150 ms ahead of the next one
  lab.click('#pad');
  await settle();
  assert.equal(lab.all('.beat')[1].querySelector('em').textContent, '早');

  lab.advance(150); // on the next beat …
  lab.advance(150); // … then 150 ms after it
  lab.click('#pad');
  await settle();
  assert.equal(lab.all('.beat')[2].querySelector('em').textContent, '晚');
  assert.match(lab.text('#score'), /^已点 3 下 · 准 1 · 早 1 · 晚 1$/);
});

test('haptic-metronome: leaving the page stops the metronome', () => {
  const lab = createExample(example('haptic-metronome'));
  lab.click('#metronome');
  lab.windowEvent('pagehide');
  assert.equal(lab.clock.pending().length, 0);
  lab.click('#metronome');
  lab.sandbox.document.hidden = true;
  lab.documentEvent('visibilitychange');
  assert.equal(lab.clock.pending().length, 0, 'a hidden page stops it too');
});

// ---------------------------------------------------------------------------
// spot-the-bug — captureScreenshot
// ---------------------------------------------------------------------------

// What `WebCaptureHandler.finish` hands back: the picture's fields at the top
// level — no `success`, no `data` wrapper (the handler calls
// `completion(payload)` itself; only a refusal is `{ success: false, … }`).
// The post-deploy check of #100 caught the page reading `result.data.url` and
// answering「宿主没有返回图片。」to every capture.
const screenshot = {
  id: 'blob-1', url: 'wbk-blob://blob-1/screenshot.webp', name: 'screenshot.webp', mime: 'image/webp',
  size: 184320, width: 1170, height: 1800, format: 'webp', lossless: true, expiresAt: EPOCH + 10 * 60 * 1000,
};
// 1.5.9 build 186+: the notes the user typed beside the numbers, the composed
// picture (notes under the screenshot) and the clean original. All three
// blobs belong to the same task and expire together.
const annotated = Object.assign({}, screenshot, {
  notes: [{index: 1, text: '称呼写的是「李雷」，收货人却是「王小明」', x: 0.22, y: 0.27}],
  merged: {id: 'blob-2', url: 'wbk-blob://blob-2/screenshot-notes.webp', name: 'screenshot-notes.webp', mime: 'image/webp',
    size: 201216, width: 1170, height: 1924, format: 'webp', lossless: true, expiresAt: EPOCH + 10 * 60 * 1000},
  original: {id: 'blob-3', url: 'wbk-blob://blob-3/screenshot-original.webp', name: 'screenshot-original.webp', mime: 'image/webp',
    size: 180224, width: 1170, height: 1800, format: 'webp', lossless: true, expiresAt: EPOCH + 10 * 60 * 1000},
});

test('spot-the-bug: the capture sends native types and shows the picture that comes back', async () => {
  const lab = createExample(example('spot-the-bug'), {answer: async () => screenshot});
  assert.equal(lab.node('#result').hidden, true, 'nothing is shown before the first capture');
  assert.match(lab.text('.order'), /李雷，你好.*王小明.*¥ 28\.00.*¥ 6\.00.*¥ 36\.00.*12 月 32 日/, 'the three mistakes are on the page');
  lab.click('#capture');
  assert.equal(lab.node('#capture').disabled, true, 'one capture at a time');
  await settle();
  assert.deepEqual(lab.sent(), [{action: 'captureScreenshot', params: {edit: true, scope: 'screen', format: 'webp', quality: 1, notes: 'both'}}]);
  assert.equal(typeof lab.sent()[0].params.edit, 'boolean');
  assert.equal(typeof lab.sent()[0].params.quality, 'number');
  assert.equal(lab.node('#capture').disabled, false);
  assert.equal(lab.node('#shot').getAttribute('src'), screenshot.url);
  assert.equal(lab.node('#result').hidden, false);
  assert.equal(lab.text('#shot-facts'), '1170 × 1800 · 180 KB · WEBP · 无损 · 临时文件，稍后过期');
  assert.equal(lab.text('#status'), '截图已交回页面（含你的标注）。');
  // A host without the notes fields (1.5.9 before build 186) lists nothing and
  // draws no composed picture.
  assert.equal(lab.node('#shot-notes').hidden, true, 'no notes, no list');
  assert.equal(lab.node('#merged').hidden, true, 'no composed picture, no second frame');
});

test('spot-the-bug: the notes the user typed are listed under the picture, with the composed picture', async () => {
  const lab = createExample(example('spot-the-bug'), {answer: async () => annotated});
  lab.click('#capture');
  await settle();
  assert.equal(lab.node('#shot-notes').hidden, false);
  const items = lab.all('#shot-notes li');
  assert.equal(items.length, 1, 'only the numbers with a note are listed');
  assert.equal(items[0].querySelector('.n').textContent, '1', 'the same red number as on the picture');
  assert.match(lab.text('#shot-notes'), /称呼写的是「李雷」，收货人却是「王小明」/);
  assert.equal(lab.node('#merged').hidden, false, 'the composed picture is shown when the host made one');
  assert.equal(lab.node('#merged-shot').getAttribute('src'), annotated.merged.url);
  assert.equal(lab.node('#shot').getAttribute('src'), annotated.url, 'the marked picture stays the main one');
  assert.equal(lab.text('#status'), '截图已交回页面（含你的标注和 1 条说明）。');
});

test('spot-the-bug: notes without a composed picture (notes: separate on an older host) list the text only', async () => {
  const lab = createExample(example('spot-the-bug'), {answer: async () => Object.assign({}, screenshot, {
    notes: [{index: 1, text: '合计算错了', x: 0.5, y: 0.6}, {index: 2, text: '日期不存在', x: 0.5, y: 0.7}],
    merged: null, original: null,
  })});
  lab.click('#capture');
  await settle();
  assert.equal(lab.node('#shot-notes').hidden, false);
  assert.equal(lab.all('#shot-notes li').length, 2);
  assert.equal(lab.node('#merged').hidden, true, '`merged: null` draws no second frame');
  assert.equal(lab.node('#merged-shot').getAttribute('src'), null);
  assert.equal(lab.text('#status'), '截图已交回页面（含你的标注和 2 条说明）。');
});

test('spot-the-bug: the annotation step can be switched off', async () => {
  const lab = createExample(example('spot-the-bug'));
  lab.click('#edit-toggle');
  assert.equal(lab.node('#capture').textContent, '直接截图');
  assert.equal(lab.node('#edit-toggle').getAttribute('aria-pressed'), 'false');
  lab.click('#capture');
  await settle();
  assert.deepEqual(lab.sent(), [{action: 'captureScreenshot', params: {edit: false, scope: 'screen', format: 'webp', quality: 1, notes: 'both'}}]);
});

test('spot-the-bug: cancelling the editor brings no picture back', async () => {
  const lab = createExample(example('spot-the-bug'), {answer: async () => ({status: 'cancelled'})});
  lab.click('#capture');
  await settle();
  assert.equal(lab.node('#result').hidden, true);
  assert.equal(lab.text('#status'), '已取消标注，没有图片交回页面。');
  assert.equal(lab.node('#status').classList.contains('failed'), false, 'a cancel is not a failure');
  assert.equal(lab.node('#capture').disabled, false);
});

test('spot-the-bug: a host that wraps the fields in `data` is read too', async () => {
  const lab = createExample(example('spot-the-bug'), {answer: async () => ({success: true, data: screenshot})});
  lab.click('#capture');
  await settle();
  assert.equal(lab.node('#shot').getAttribute('src'), screenshot.url);
  assert.equal(lab.text('#status'), '截图已交回页面（含你的标注）。');
});

test('spot-the-bug: an answer without a picture says so instead of showing an empty frame', async () => {
  const lab = createExample(example('spot-the-bug'), {answer: async () => ({success: true})});
  lab.click('#capture');
  await settle();
  assert.equal(lab.node('#result').hidden, true);
  assert.equal(lab.text('#status'), '宿主没有返回图片。');
  assert.equal(lab.node('#status').classList.contains('failed'), true);
  assert.equal(lab.node('#capture').disabled, false);
});

test('spot-the-bug: a refused capture names the reason in words', async () => {
  const lab = createExample(example('spot-the-bug'), {answer: async () => ({success: false, error: 'SOURCE_UNAVAILABLE', code: 404})});
  lab.click('#capture');
  await settle();
  assert.equal(lab.node('#status').classList.contains('failed'), true);
  assert.equal(lab.text('#status'), 'captureScreenshot 没有成功：SOURCE_UNAVAILABLE（当前网页不可用，截不了图）');
  assert.equal(lab.node('#capture').disabled, false);
});

test('spot-the-bug: a second tap while the editor is up sends nothing', async () => {
  let release;
  const lab = createExample(example('spot-the-bug'), {answer: () => new Promise((resolve) => { release = resolve; })});
  lab.click('#capture');
  assert.equal(lab.click('#capture'), false, 'the button is disabled while the editor is up');
  await settle();
  assert.equal(lab.node('#capture').disabled, true, 'still waiting for the editor');
  assert.equal(lab.sent().length, 1);
  release(screenshot);
  await settle();
  assert.equal(lab.sent().length, 1);
  assert.equal(lab.node('#shot').getAttribute('src'), screenshot.url);
});

// ---------------------------------------------------------------------------
// clipboard-relay — clipboard
// ---------------------------------------------------------------------------

const defaultText = '你好，剪贴板！这段文字经 Drel 写入系统剪贴板。';
const clipboardWrite = {action: 'clipboard', params: {action: 'write', text: defaultText, reason: '把示例页输入的文字写入剪贴板'}};
const clipboardRead = {action: 'clipboard', params: {action: 'read'}};

test('clipboard-relay: writing sends the text and never reads in the same tap', async () => {
  const lab = createExample(example('clipboard-relay'), {answer: async () => ({success: true, data: {text: defaultText}})});
  assert.equal(lab.node('#text').value, defaultText);
  assert.equal(lab.text('#count'), `${defaultText.length} 个字符`);
  lab.click('#write');
  await settle();
  assert.deepEqual(lab.sent(), [clipboardWrite]);
  assert.equal(lab.sent().length, 1, 'one touch lets one protected call through');
  assert.equal(lab.text('#status'), `已写入 ${defaultText.length} 个字符。现在点「从剪贴板读回」。`);
  assert.equal(lab.node('#compare').hidden, true, 'nothing to compare yet');
});

test('clipboard-relay: a second tap reads back and compares', async () => {
  const lab = createExample(example('clipboard-relay'), {answer: async (message) => ({success: true, data: {text: message.params.text ?? defaultText}})});
  lab.click('#write');
  await settle();
  lab.click('#read');
  await settle();
  assert.deepEqual(lab.sent(), [clipboardWrite, clipboardRead]);
  assert.equal(lab.node('#compare').hidden, false);
  assert.equal(lab.text('#written'), defaultText);
  assert.equal(lab.text('#readback'), defaultText);
  assert.equal(lab.node('#verdict').className, 'verdict ok');
  assert.match(lab.text('#verdict'), /^一致/);
  assert.equal(lab.text('#status'), `已读回 ${defaultText.length} 个字符。`);
});

test('clipboard-relay: text that differs, an empty clipboard and a read before any write', async () => {
  let clipboard = '别的 App 写的';
  const lab = createExample(example('clipboard-relay'), {answer: async (message) => ({success: true, data: {text: message.params.action === 'write' ? message.params.text : clipboard}})});
  lab.click('#read');
  await settle();
  assert.equal(lab.text('#written'), '（还没写入过）');
  assert.equal(lab.text('#readback'), '别的 App 写的');
  assert.match(lab.text('#verdict'), /^还没写入过/);

  lab.click('#write');
  await settle();
  lab.click('#read');
  await settle();
  assert.equal(lab.node('#verdict').className, 'verdict diff');
  assert.match(lab.text('#verdict'), /^不一致/);

  clipboard = '';
  lab.click('#read');
  await settle();
  assert.equal(lab.text('#readback'), '（空）');
  assert.match(lab.text('#verdict'), /^读回为空/);
  assert.equal(lab.text('#status'), '读回的是空字符串。');
});

test('clipboard-relay: what goes out is what the user typed', async () => {
  const lab = createExample(example('clipboard-relay'), {answer: async (message) => ({success: true, data: {text: message.params.text ?? '改过了'}})});
  lab.node('#text').value = '改过了';
  lab.node('#text').dispatch('input');
  assert.equal(lab.text('#count'), '3 个字符');
  lab.click('#write');
  await settle();
  assert.equal(lab.sent()[0].params.text, '改过了');
  lab.click('#read');
  await settle();
  assert.equal(lab.node('#verdict').className, 'verdict ok');
});

test('clipboard-relay: empty input stays on the page, a refused write is reported', async () => {
  const lab = createExample(example('clipboard-relay'), {answer: async () => ({success: false, error: 'Missing text parameter'})});
  lab.node('#text').value = '';
  lab.node('#text').dispatch('input');
  lab.click('#write');
  await settle();
  assert.equal(lab.sent().length, 0, 'nothing is sent for an empty text');
  assert.equal(lab.text('#status'), '先输入要写入的文字');
  lab.node('#text').value = 'x';
  lab.click('#write');
  await settle();
  assert.equal(lab.text('#status'), 'clipboard 没有成功：Missing text parameter');
  assert.equal(lab.node('#status').classList.contains('failed'), true);
});

// ---------------------------------------------------------------------------
// image-compress — pickImage
// ---------------------------------------------------------------------------

const pickedFile = {
  id: 'blob-2', url: 'wbk-blob://blob-2/photo.jpeg', name: 'photo.jpeg', mime: 'image/jpeg',
  size: 204800, width: 1920, height: 1080, bytesOriginal: 3145728, expiresAt: EPOCH + 10 * 60 * 1000,
};
const picked = {success: true, data: {taskId: 'task-1', files: [pickedFile]}};

test('image-compress: picking sends the options as native types and shows the size against the original', async () => {
  const lab = createExample(example('image-compress'), {answer: async () => picked});
  assert.equal(lab.node('#result').hidden, true);
  lab.click('#pick');
  assert.equal(lab.node('#pick').disabled, true);
  assert.equal(lab.node('#shoot').disabled, true, 'one pick at a time');
  await settle();
  assert.deepEqual(lab.sent(), [{
    action: 'pickImage',
    params: {source: 'library', maxCount: 1, maxDimension: 1920, format: 'jpeg'},
  }]);
  assert.equal(typeof lab.sent()[0].params.maxCount, 'number');
  assert.equal(typeof lab.sent()[0].params.maxDimension, 'number');
  assert.equal(lab.node('#pick').disabled, false);
  assert.equal(lab.node('#preview').getAttribute('src'), pickedFile.url);
  assert.equal(lab.node('#result').hidden, false);
  assert.equal(lab.text('#facts'), '1920 × 1080 像素 · 200 KB · image/jpeg · 约 10 分钟后过期');
  assert.equal(lab.node('#meter-fill').style.width, '7%');
  assert.equal(lab.text('#ratio'), '原图 3.0 MB → 压缩后 200 KB，体积是原来的 7%。');
});

test('image-compress: the options change the next call, and the camera is the other source', async () => {
  const lab = createExample(example('image-compress'), {answer: async () => picked});
  lab.all('#dimension .chip')[2].click();
  lab.all('#format .chip')[1].click();
  assert.deepEqual(lab.all('#dimension .chip').map((chip) => chip.getAttribute('aria-pressed')), ['false', 'false', 'true']);
  assert.deepEqual(lab.all('#format .chip').map((chip) => chip.getAttribute('aria-pressed')), ['false', 'true', 'false']);
  lab.click('#pick');
  await settle();
  assert.deepEqual(lab.sent()[0].params, {source: 'library', maxCount: 1, maxDimension: 2560, format: 'png'});
  lab.click('#shoot');
  await settle();
  assert.deepEqual(lab.sent()[1].params, {source: 'camera', maxCount: 1, maxDimension: 2560, format: 'png'});
});

test('image-compress: closing the picker cancels without a picture', async () => {
  const lab = createExample(example('image-compress'), {
    answer: async () => ({success: true, data: {taskId: 'task-1', cancelled: true, files: []}}),
  });
  lab.click('#pick');
  await settle();
  assert.equal(lab.text('#status'), '已取消选择。');
  assert.equal(lab.node('#result').hidden, true);
  assert.equal(lab.node('#pick').disabled, false);
});

test('image-compress: no camera, no permission and no original size each get their words', async () => {
  let reply = {success: false, error: 'SOURCE_UNAVAILABLE', code: 404};
  const lab = createExample(example('image-compress'), {answer: async () => reply});
  lab.click('#shoot');
  await settle();
  assert.equal(lab.text('#status'), 'pickImage 没有成功：SOURCE_UNAVAILABLE（这台设备没有这个来源（模拟器没有摄像头））');
  assert.equal(lab.node('#shoot').disabled, false);

  reply = {success: false, error: 'PERMISSION_DENIED', code: 403};
  lab.click('#shoot');
  await settle();
  assert.match(lab.text('#status'), /PERMISSION_DENIED（没有获得相册或相机的授权）/);

  reply = {success: true, data: {taskId: 't', files: [{...pickedFile, bytesOriginal: 0}]}};
  lab.click('#pick');
  await settle();
  assert.match(lab.text('#ratio'), /^宿主没有给出原图体积/);
  assert.equal(lab.node('#meter-fill').style.width, '0%');
});

// ---------------------------------------------------------------------------
// where-am-i — getLocation
// ---------------------------------------------------------------------------

const location = (accuracy) => ({success: true, data: {latitude: 31.2304, longitude: 121.4737, accuracy}});

test('where-am-i: the fix arrives with its accuracy and a circle that grows with it', async () => {
  let accuracy = 12;
  const lab = createExample(example('where-am-i'), {answer: async () => location(accuracy)});
  assert.equal(lab.text('#coords'), '— · —');
  lab.click('#locate');
  assert.equal(lab.node('#locate').disabled, true);
  assert.match(lab.text('#acc'), /正在读取/);
  await settle();
  assert.deepEqual(lab.sent(), [{action: 'getLocation', params: {accuracy: 'high'}}]);
  assert.equal(lab.node('#locate').disabled, false);
  assert.equal(lab.text('#coords'), '31.23040 · 121.47370');
  assert.equal(lab.text('#acc'), '精度约 12 米 · 很准');
  const close = Number(lab.node('#uncertainty').getAttribute('r'));
  assert.ok(close > 12 && close < 20, `a small circle for 12 m, got ${close}`);
  assert.equal(lab.node('#uncertainty').classList.contains('invalid'), false);
  assert.equal(lab.text('#status'), '已读到位置。');

  accuracy = 800;
  lab.click('#locate');
  await settle();
  assert.equal(lab.text('#acc'), '精度约 800 米 · 粗略');
  assert.ok(Number(lab.node('#uncertainty').getAttribute('r')) > close, 'a wider circle for a worse fix');
});

test('where-am-i: an invalid fix says so instead of drawing a circle', async () => {
  const lab = createExample(example('where-am-i'), {answer: async () => location(-1)});
  lab.click('#locate');
  await settle();
  assert.equal(lab.text('#acc'), '没有精度信息');
  assert.equal(lab.node('#uncertainty').classList.contains('invalid'), true);
});

test('where-am-i: a disabled service, a denied permission and a failed fix are told apart', async () => {
  let reply = {success: false, error: 'Location services disabled'};
  const lab = createExample(example('where-am-i'), {answer: async () => reply});
  lab.click('#locate');
  await settle();
  assert.equal(lab.text('#status'), 'getLocation 没有成功：系统定位服务已关闭，请到「设置 → 隐私与安全性 → 定位服务」里打开');
  assert.equal(lab.text('#acc'), '没有拿到位置');
  assert.equal(lab.node('#locate').disabled, false);

  reply = {success: false, error: '定位权限被拒绝 (状态: denied)', code: 403};
  lab.click('#locate');
  await settle();
  assert.match(lab.text('#status'), /定位权限被拒绝，请到系统设置里允许 Drel 使用位置/);

  reply = {success: false, error: 'Failed to get location: kCLErrorDomain Code=2'};
  lab.click('#locate');
  await settle();
  assert.match(lab.text('#status'), /Failed to get location: kCLErrorDomain Code=2/);
});

// ---------------------------------------------------------------------------
// sound-meter — audioLevel
// ---------------------------------------------------------------------------

const audioStarted = {success: true, data: {message: 'Monitoring started', fps: 30}};
const audioOK = async (message) => (message.params.action === 'start'
  ? audioStarted
  : {success: true, data: message.params.action === 'stop' ? {message: 'Monitoring stopped'} : {sensitivity: message.params.sensitivity}});

test('sound-meter: holding starts the stream with numbers, levels arrive as events, releasing stops', async () => {
  const lab = createExample(example('sound-meter'), {answer: audioOK});
  assert.equal(lab.text('#level'), '0%');
  lab.emit('onAudioLevelChange', {level: 0.9});
  assert.equal(lab.text('#level'), '0%', 'nothing is running yet, so a stray level is ignored');

  lab.pointer('#hold', 'pointerdown');
  await settle();
  assert.deepEqual(lab.sent(), [{action: 'audioLevel', params: {action: 'start', fps: 30, sensitivity: 5}}]);
  assert.equal(typeof lab.sent()[0].params.fps, 'number');
  assert.equal(typeof lab.sent()[0].params.sensitivity, 'number');
  assert.equal(lab.node('#hold').classList.contains('active'), true);
  assert.equal(lab.node('#hold').textContent, '松开停止');
  assert.equal(lab.text('#hold-note'), '采集中 · 每秒 30 次');

  lab.emit('onAudioLevelChange', {level: 0.42});
  assert.equal(lab.text('#level'), '42%');
  const bars = lab.all('#bars i');
  assert.equal(bars.length, 28);
  assert.equal(bars.at(-1).style.height, '42%', 'the newest sample is the right-most bar');
  assert.equal(bars.at(-2).style.height, '4%');
  lab.emit('onAudioLevelChange', {level: 1});
  assert.equal(lab.text('#level'), '100%');
  assert.equal(bars.at(-1).style.height, '100%');
  assert.equal(bars.at(-1).classList.contains('loud'), true);
  assert.equal(bars.at(-2).style.height, '42%', 'the history moves left');

  lab.pointer('#hold', 'pointerup');
  await settle();
  assert.deepEqual(lab.sent().at(-1), {action: 'audioLevel', params: {action: 'stop'}});
  assert.equal(lab.node('#hold').classList.contains('active'), false);
  assert.equal(lab.node('#hold').textContent, '按住采集');
  assert.equal(lab.text('#level'), '0%');
  lab.emit('onAudioLevelChange', {level: 0.7});
  assert.equal(lab.text('#level'), '0%', 'a level after the stop is ignored');
});

test('sound-meter: a sensitivity chip is a call of its own and feeds the next start', async () => {
  const lab = createExample(example('sound-meter'), {answer: audioOK});
  lab.all('#sensitivity .chip')[2].click();
  await settle();
  assert.deepEqual(lab.sent(), [{action: 'audioLevel', params: {action: 'setSensitivity', sensitivity: 10}}]);
  assert.equal(typeof lab.sent()[0].params.sensitivity, 'number');
  assert.equal(lab.all('#sensitivity .chip')[2].getAttribute('aria-pressed'), 'true');
  assert.equal(lab.all('#sensitivity .chip')[1].getAttribute('aria-pressed'), 'false');
  assert.equal(lab.text('#status'), '灵敏度已设为 10。');
  lab.pointer('#hold', 'pointerdown');
  await settle();
  assert.deepEqual(lab.sent().at(-1), {action: 'audioLevel', params: {action: 'start', fps: 30, sensitivity: 10}});
});

test('sound-meter: a denied microphone is reported and the pad goes back to idle', async () => {
  const lab = createExample(example('sound-meter'), {answer: async () => ({success: false, error: '麦克风权限被拒绝 (状态: denied)', code: 403})});
  lab.pointer('#hold', 'pointerdown');
  assert.equal(lab.node('#hold').classList.contains('active'), true, 'the press is acknowledged at once');
  await settle();
  assert.equal(lab.node('#hold').classList.contains('active'), false);
  assert.equal(lab.node('#hold').textContent, '按住采集');
  assert.equal(lab.node('#status').classList.contains('failed'), true);
  assert.equal(lab.text('#status'), 'audioLevel 没有成功：麦克风权限被拒绝，请到系统设置里允许 Drel 访问麦克风');
});

test('sound-meter: a finger that leaves early still stops what it started', async () => {
  let release;
  const lab = createExample(example('sound-meter'), {
    answer: (message) => (message.params.action === 'start'
      ? new Promise((resolve) => { release = resolve; })
      : Promise.resolve({success: true, data: {}})),
  });
  lab.pointer('#hold', 'pointerdown');
  lab.pointer('#hold', 'pointerup');
  await settle();
  assert.deepEqual(lab.sent().map((call) => call.params.action), ['start', 'stop']);
  release(audioStarted);
  await settle();
  assert.equal(lab.node('#hold').classList.contains('active'), false, 'a late answer does not revive a released press');
  assert.equal(lab.text('#level'), '0%');
});

test('sound-meter: the host stopping by itself and the page going away both reset the meter', async () => {
  const lab = createExample(example('sound-meter'), {answer: audioOK});
  lab.pointer('#hold', 'pointerdown');
  await settle();
  lab.emit('onAudioLevelStopped', {status: 'stopped'});
  assert.equal(lab.node('#hold').classList.contains('active'), false);
  assert.equal(lab.sent().length, 1, 'the host already stopped: the page does not stop it again');
  assert.match(lab.text('#hold-note'), /宿主已停止采集/);

  lab.pointer('#hold', 'pointerdown');
  await settle();
  lab.windowEvent('pagehide');
  await settle();
  assert.deepEqual(lab.sent().at(-1), {action: 'audioLevel', params: {action: 'stop'}});
  lab.pointer('#hold', 'pointerdown');
  await settle();
  lab.sandbox.document.hidden = true;
  lab.documentEvent('visibilitychange');
  await settle();
  assert.equal(lab.sent().at(-1).params.action, 'stop');
});

// ---------------------------------------------------------------------------
// immersive-reading — fullscreen
// ---------------------------------------------------------------------------

test('immersive-reading: one tap enters fullscreen with a boolean, the next tap leaves', async () => {
  const lab = createExample(example('immersive-reading'), {
    answer: async (message) => ({success: true, data: {fullscreen: message.params.enabled}}),
  });
  assert.equal(lab.node('#toggle').textContent, '全屏阅读');
  assert.equal(lab.node('#toggle').getAttribute('aria-pressed'), 'false');
  lab.click('#toggle');
  assert.equal(lab.node('#toggle').disabled, true);
  await settle();
  assert.deepEqual(lab.sent(), [{action: 'fullscreen', params: {enabled: true}}]);
  assert.equal(typeof lab.sent()[0].params.enabled, 'boolean');
  assert.equal(lab.node('#toggle').disabled, false);
  assert.equal(lab.node('body').classList.contains('is-fullscreen'), true);
  assert.equal(lab.node('#toggle').textContent, '退出全屏');
  assert.equal(lab.node('#toggle').getAttribute('aria-pressed'), 'true');
  assert.match(lab.text('#status'), /^已进入全屏/);
  assert.equal(lab.sent().length, 1, 'one tap is one call');

  lab.click('#toggle');
  await settle();
  assert.deepEqual(lab.sent().at(-1), {action: 'fullscreen', params: {enabled: false}});
  assert.equal(lab.node('body').classList.contains('is-fullscreen'), false);
  assert.equal(lab.node('#toggle').textContent, '全屏阅读');
  assert.match(lab.text('#status'), /^已退出全屏/);
});

test('immersive-reading: a host that does not switch leaves the page as it was', async () => {
  const lab = createExample(example('immersive-reading'), {answer: async () => ({success: true, data: {fullscreen: false}})});
  lab.click('#toggle');
  await settle();
  assert.equal(lab.node('body').classList.contains('is-fullscreen'), false, 'the page follows the host, not its own button');
  assert.equal(lab.node('#toggle').textContent, '全屏阅读');
});

test('immersive-reading: the reading progress follows the scroll', () => {
  const lab = createExample(example('immersive-reading'));
  assert.ok(lab.text('.article').length > 800, 'a long read, enough to scroll');
  lab.sandbox.document.documentElement.scrollHeight = 1700;
  lab.sandbox.document.documentElement.scrollTop = 500;
  lab.windowEvent('scroll');
  assert.equal(lab.node('#progress-fill').style.width, '50%');
  lab.sandbox.document.documentElement.scrollTop = 1700;
  lab.windowEvent('scroll');
  assert.equal(lab.node('#progress-fill').style.width, '100%', 'never past the end');
});

test('immersive-reading: a refused switch is reported and the button stays usable', async () => {
  const lab = createExample(example('immersive-reading'), {answer: async () => ({success: false, error: 'Fullscreen requires a Boolean enabled value', code: 400})});
  lab.click('#toggle');
  await settle();
  assert.equal(lab.node('body').classList.contains('is-fullscreen'), false);
  assert.equal(lab.node('#toggle').disabled, false);
  assert.match(lab.text('#status'), /^fullscreen 没有成功：Fullscreen requires a Boolean enabled value$/);
});
