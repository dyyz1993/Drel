#!/usr/bin/env node
// Behaviour regression for the SDK Lab page (docs/site/lab/v1/index.html).
//
// The app loads the lab page from https://drel.app/lab/v1/ and its web view
// accepts no other address, so the page cannot be pointed at a local copy
// before the site ships it. This harness runs the page's real inline script
// in a minimal fake DOM with a scripted host standing in for WKWebView, and
// checks what the page sends and what it draws. No browser and no simulator:
//
//   node --test tools/test-drel-lab-page.mjs
//
// What it cannot show is rendering: layout, dark mode and the native frame
// around the page still need the site deploy plus a look in the app.

import assert from 'node:assert/strict';
import {readFile} from 'node:fs/promises';
import test from 'node:test';
import vm from 'node:vm';

const html = await readFile(new URL('../docs/site/lab/v1/index.html', import.meta.url), 'utf8');
const scripts = [...html.matchAll(/<script(?:\s[^>]*)?>([\s\S]*?)<\/script>/g)].map((match) => match[1]);
assert.equal(scripts.length, 1, 'the lab page carries exactly one inline script');
const pageSource = scripts[0];

class ClassList {
  constructor(node) {
    this.node = node;
    this.values = new Set();
  }

  write() {
    this.node.attributes.class = [...this.values].join(' ');
  }

  add(...names) {
    names.forEach((name) => this.values.add(name));
    this.write();
  }

  remove(...names) {
    names.forEach((name) => this.values.delete(name));
    this.write();
  }

  contains(name) {
    return this.values.has(name);
  }

  toggle(name, force) {
    const on = force === undefined ? !this.values.has(name) : Boolean(force);
    if (on) this.values.add(name);
    else this.values.delete(name);
    this.write();
    return on;
  }
}

class FakeNode {
  constructor(tag) {
    this.tagName = tag.toUpperCase();
    this.children = [];
    this.parentNode = null;
    this.attributes = {};
    this.listeners = new Map();
    this.style = {};
    this.disabled = false;
    this.ownText = '';
    this.classList = new ClassList(this);
  }

  get className() {
    return this.attributes.class || '';
  }

  set className(value) {
    this.attributes.class = value;
    this.classList.values = new Set(String(value).split(/\s+/).filter(Boolean));
  }

  get textContent() {
    return this.ownText + this.children.map((child) => child.textContent).join('');
  }

  set textContent(value) {
    this.children = [];
    this.ownText = String(value);
  }

  setAttribute(name, value) {
    this.attributes[name] = String(value);
    if (name === 'class') this.className = String(value);
    if (name === 'id') this.id = String(value);
    if (name === 'style') {
      String(value).split(';').forEach((declaration) => {
        const [property, propertyValue] = declaration.split(':');
        if (property && propertyValue) this.style[property.trim()] = propertyValue.trim();
      });
    }
  }

  getAttribute(name) {
    return this.attributes[name];
  }

  /** A `<select>` lists its `<option>` children here. */
  get options() {
    return this.children.filter((child) => child.tagName === 'OPTION');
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

  dispatch(type, event = {}) {
    event.type = type;
    for (const listener of [...(this.listeners.get(type) || [])]) listener(event);
  }

  matches(selector) {
    if (selector.startsWith('.')) return this.classList.contains(selector.slice(1));
    if (selector.startsWith('#')) return this.id === selector.slice(1);
    return this.tagName === selector.toUpperCase();
  }

  querySelector(selector) {
    for (const child of this.children) {
      if (child.matches(selector)) return child;
      const found = child.querySelector(selector);
      if (found) return found;
    }
    return null;
  }

  querySelectorAll(selector) {
    const found = [];
    for (const child of this.children) {
      if (child.matches(selector)) found.push(child);
      found.push(...child.querySelectorAll(selector));
    }
    return found;
  }

  click() {
    if (this.disabled) return false;
    // `button.onclick = …` is a handler too, not only addEventListener.
    if (typeof this.onclick === 'function') this.onclick({preventDefault() {}});
    this.dispatch('click');
    return true;
  }
}

// Lets every promise chain the page started run to completion. A host reply
// is one microtask, so a few event-loop turns cover a whole tap.
async function settle() {
  for (let turn = 0; turn < 6; turn += 1) {
    await new Promise((resolve) => setImmediate(resolve));
  }
}

/**
 * The page in a box. `answer(message, lab)` plays the native side of one
 * bridge call: it returns the reply, or a promise of one (hold it to test a
 * reply that arrives late), and may emit events through `lab.emit`.
 */
function createLab(answer = async () => ({success: true, data: {}})) {
  const taps = [];
  const calls = [];
  const timers = new Map();
  let timerSequence = 0;
  const root = new FakeNode('div');
  root.id = 'root';
  const document = {
    hidden: false,
    body: new FakeNode('body'),
    createElement: (tag) => new FakeNode(tag),
    createElementNS: (namespace, tag) => {
      const node = new FakeNode(tag);
      node.namespaceURI = namespace;
      return node;
    },
    createTextNode: (text) => {
      const node = new FakeNode('#text');
      node.textContent = text;
      return node;
    },
    getElementById: (id) => (id === 'root' ? root : null),
  };
  document.body.appendChild(root);
  const windowTarget = new FakeNode('window');
  // The server shapes call `fetch`; a test installs the gateway's answer.
  let fetchHandler = null;
  const sandbox = {
    console,
    document,
    navigator: {userAgent: 'drel-lab-page-harness'},
    fetch(url, init) {
      if (!fetchHandler) return Promise.reject(new Error('harness: no fetch installed'));
      return Promise.resolve(fetchHandler(url, init));
    },
    CustomEvent: class {
      constructor(type, init) {
        this.type = type;
        this.detail = init && init.detail;
      }
    },
    setTimeout(callback, delay) {
      timerSequence += 1;
      timers.set(timerSequence, {callback, ms: delay});
      return timerSequence;
    },
    clearTimeout(id) {
      timers.delete(id);
    },
  };
  sandbox.window = sandbox;
  // The host shapes navigate with `window.location.href = 'drel://…'`.
  sandbox.location = {href: ''};
  sandbox.addEventListener = windowTarget.addEventListener.bind(windowTarget);
  sandbox.removeEventListener = windowTarget.removeEventListener.bind(windowTarget);
  sandbox.dispatchEvent = (event) => windowTarget.dispatch(event.type, event);
  sandbox.webkit = {
    messageHandlers: {
      barkBridge: {
        postMessage(message) {
          calls.push(message);
          Promise.resolve()
            .then(() => answer(message, lab))
            .then(
              // The bridge stamps the callback id twice (`messageId` is the
              // legacy name) and answers a rejection with its code.
              (reply) => sandbox.BarkBridge.receiveResult({
                callbackId: message.callbackId,
                messageId: message.callbackId,
                ...(reply.success === false && reply.code === undefined ? {code: 500} : {}),
                ...reply,
              }),
              () => sandbox.BarkBridge.receiveResult({
                callbackId: message.callbackId,
                messageId: message.callbackId,
                code: 500,
                success: false,
                error: 'harness: the scripted host threw',
              }),
            );
        },
      },
      DrelSDKLabet: {
        postMessage(message) {
          taps.push({...message, payload: JSON.parse(message.payload)});
        },
      },
    },
  };

  vm.createContext(sandbox);
  vm.runInContext(pageSource, sandbox, {filename: 'lab/v1/index.html'});

  const lab = {
    calls,
    taps,
    timers,
    document,
    /** Bridge sub-actions in the order the page sent them. */
    actions: () => calls.map((call) => `${call.action}:${call.params.action}`),
    /** Tap records other than the page's own `ready`. */
    records: () => taps.filter((tap) => tap.kind !== 'ready').map((tap) => ({
      kind: tap.kind,
      action: tap.action,
      payload: tap.payload,
    })),
    openBluetooth() {
      sandbox.drelLab.prepare('bluetooth', '{"action":"getState"}', '蓝牙', 'bluetooth', '{}');
    },
    /** The next catalogue entry: the one-button shape every plain call uses. */
    prepareVibrate() {
      sandbox.drelLab.prepare('vibrate', '{"duration":100}', '振动', 'action', '{}');
    },
    /** What `window.DrelRuntime` says: the host installs it before the page runs. */
    setRuntime(value) {
      sandbox.DrelRuntime = value;
    },
    /** The gateway's next answers: `{status, body}` per call in order. */
    setFetch(handler) {
      fetchHandler = handler;
    },
    prepareEntry(action, params, label, layout, contextJSON = '{}') {
      sandbox.drelLab.prepare(action, params, label, layout, contextJSON);
    },
    node(selector) {
      return root.querySelector(selector);
    },
    text(selector) {
      return root.querySelector(selector)?.textContent ?? null;
    },
    buttonTexts() {
      return root.querySelectorAll('button').map((node) => node.textContent);
    },
    button() {
      return root.querySelector('#call');
    },
    /** Taps the page's button; false when the button is disabled. */
    clickButton() {
      return lab.button().click();
    },
    rows() {
      return (root.querySelector('.devices')?.children ?? []).map((row) => row.children.map((cell) => cell.textContent));
    },
    emit(event, detail) {
      sandbox.BarkBridge.receiveEvent(event, detail);
    },
    /** Where the page last navigated the web view. */
    locationHref() {
      return sandbox.location.href;
    },
    /** A window event that is not a bridge event (pagehide, visibilitychange). */
    windowEvent(type) {
      windowTarget.dispatch(type);
    },
    fireTimers() {
      for (const [id, timer] of [...timers]) {
        timers.delete(id);
        timer.callback();
      }
    },
  };
  return lab;
}

const scanAnswers = (message) => {
  const action = message.params.action;
  if (action === 'getState') return {success: true, data: {available: true, state: 'poweredOn'}};
  if (action === 'startScan') return {success: true, data: {status: 'scanning'}};
  if (action === 'stopScan') return {success: true, data: {status: 'stopped'}};
  throw new Error(`unexpected action ${action}`);
};

/** What the bridge hands the page: the reply plus the callback id, twice. */
const nativeReply = (callbackId, reply) => ({callbackId: String(callbackId), messageId: String(callbackId), ...reply});

async function startScanning(lab) {
  lab.openBluetooth();
  lab.clickButton();
  await settle();
}

test('the page announces its version and draws the bluetooth shape with one button', async (t) => {
  const lab = createLab();
  lab.openBluetooth();
  const ready = lab.taps.find((tap) => tap.kind === 'ready');
  assert.equal(ready.action, 'lab');
  assert.equal(ready.payload.protocol, 1);
  // Bump with the page: the app shows this version next to the lab.
  // 2.1.0: the bluetooth scan shape. 2.2.0: the context may carry preconditions.
  // 2.3.0: `runtime` is read from the page global; the sensor button says 开始.
  // 2.3.1: the host-shaped entries take the route from the selected app.
  // 2.3.4: the approval entries can create a real approval; 「复制坐标」 reports its write.
  assert.equal(ready.payload.pageVersion, '2.3.4');
  assert.equal(lab.text('.coords'), '—');
  assert.equal(lab.text('.acc'), '点「扫描附近设备」开始');
  assert.equal(lab.button().textContent, '扫描附近设备');
  assert.equal(lab.button().disabled, false);
  assert.equal(lab.calls.length, 0, 'nothing is called before the tap');
  t.diagnostic(`pageVersion ${ready.payload.pageVersion}, protocol ${ready.payload.protocol}`);
});

test('simulator: getState answers unsupported, the page explains and never scans', async (t) => {
  const lab = createLab(async () => ({success: true, data: {available: false, state: 'unsupported'}}));
  lab.openBluetooth();
  lab.clickButton();
  assert.equal(lab.button().disabled, true, 'the button waits for the reply');
  await settle();
  assert.deepEqual(lab.actions(), ['bluetooth:getState']);
  assert.deepEqual(lab.records(), [
    {kind: 'request', action: 'bluetooth', payload: {action: 'getState'}},
    {
      kind: 'response',
      action: 'bluetooth',
      payload: nativeReply(1, {success: true, data: {available: false, state: 'unsupported'}}),
    },
  ]);
  assert.equal(lab.text('.coords'), '不支持');
  assert.equal(lab.node('.warn').style.display, 'block');
  assert.equal(lab.text('.warn'), '当前设备不支持蓝牙（模拟器就是这样），请用真机体验。');
  assert.equal(lab.text('.acc'), '蓝牙不支持');
  assert.equal(lab.button().disabled, false, 'the button is usable again');
  assert.equal(lab.button().textContent, '扫描附近设备');
  t.diagnostic(`calls ${lab.actions().join(' → ')}`);
});

test('device: an unknown first answer waits for the state event, then scans from the same tap', async (t) => {
  const lab = createLab(async (message) => (message.params.action === 'getState'
    ? {success: true, data: {available: false, state: 'unknown'}}
    : scanAnswers(message)));
  await startScanning(lab);
  assert.deepEqual(lab.actions(), ['bluetooth:getState'], 'no scan is started on an unknown state');
  assert.equal(lab.button().disabled, true);
  assert.equal(lab.text('.coords'), '未知');
  assert.equal(lab.text('.acc'), '正在读取蓝牙状态…');
  assert.equal(lab.timers.size, 1);
  assert.equal([...lab.timers.values()][0].ms, 8000);

  lab.emit('onBluetoothStateChange', {state: 5});
  await settle();
  assert.deepEqual(lab.actions(), ['bluetooth:getState', 'bluetooth:startScan']);
  assert.equal(lab.text('.coords'), '已开启');
  assert.equal(lab.node('.warn').style.display, 'none');
  assert.equal(lab.button().textContent, '停止扫描');
  assert.equal(lab.button().disabled, false);
  assert.equal(lab.text('.acc'), '正在扫描，已发现 0 个设备');
  assert.equal(lab.timers.size, 0, 'the wait is cancelled once the state arrives');

  // CoreBluetooth identifies a peripheral by its UUID string.
  lab.emit('onBluetoothDeviceFound', {id: '11111111-AAAA-4AAA-8AAA-11111111AAAA', name: 'Watch', rssi: -55, localName: ''});
  lab.emit('onBluetoothDeviceFound', {id: '22222222-BBBB-4BBB-8BBB-22222222BBBB', name: 'Unknown Device', rssi: -42, localName: 'Beacon'});
  lab.emit('onBluetoothDeviceFound', {id: '33333333-CCCC-4CCC-8CCC-33333333CAFE', name: 'Unknown Device', rssi: -70, localName: ''});
  lab.emit('onBluetoothDeviceFound', {rssi: -1});
  assert.deepEqual(lab.rows(), [
    ['Beacon', '-42 dBm'],
    ['Watch', '-55 dBm'],
    ['设备 33CAFE', '-70 dBm'],
  ], 'strongest first; a device without a name shows the tail of its id; a device without an id is dropped');
  assert.equal(lab.text('.acc'), '正在扫描，已发现 3 个设备');
  lab.emit('onBluetoothDeviceFound', {id: '11111111-AAAA-4AAA-8AAA-11111111AAAA', name: 'Unknown Device', rssi: -30, localName: ''});
  assert.deepEqual(lab.rows(), [
    ['Watch', '-30 dBm'],
    ['Beacon', '-42 dBm'],
    ['设备 33CAFE', '-70 dBm'],
  ], 'a later advertisement updates the row and keeps the name seen earlier');

  lab.clickButton();
  await settle();
  assert.deepEqual(lab.actions(), ['bluetooth:getState', 'bluetooth:startScan', 'bluetooth:stopScan']);
  assert.equal(lab.button().textContent, '扫描附近设备');
  assert.equal(lab.text('.acc'), '已发现 3 个设备');

  lab.clickButton();
  await settle();
  // The adapter state is known by now, so the stale "unknown" this script
  // still answers is corrected from the last state event: no second wait.
  assert.deepEqual(lab.actions().slice(-2), ['bluetooth:getState', 'bluetooth:startScan'],
    'a new tap reads the state again and goes on without waiting');
  t.diagnostic(`calls ${['bluetooth:getState', 'bluetooth:startScan', '…', 'bluetooth:stopScan', 'bluetooth:getState'].join(' → ')}`);
});

test('a state event that lands before the getState reply still finishes the tap', async () => {
  const lab = createLab(async (message, current) => {
    if (message.params.action === 'getState') {
      current.emit('onBluetoothStateChange', {state: 5});
      return {success: true, data: {available: false, state: 'unknown'}};
    }
    return scanAnswers(message);
  });
  await startScanning(lab);
  assert.deepEqual(lab.actions(), ['bluetooth:getState', 'bluetooth:startScan']);
  assert.equal(lab.text('.coords'), '已开启');
  assert.equal(lab.button().textContent, '停止扫描');
});

test('simulator, first answer unknown: the state event 2 ends on 不支持 with the same note', async (t) => {
  // Measured on the Simulator (iOS 18.3, `SDKLabBluetoothGateTests`): the
  // first getState answers `unknown`, and the state event right after
  // carries 2 (unsupported).
  const lab = createLab(async (message) => (message.params.action === 'getState'
    ? {success: true, data: {available: false, state: 'unknown'}}
    : scanAnswers(message)));
  await startScanning(lab);
  lab.emit('onBluetoothStateChange', {state: 2});
  await settle();
  assert.deepEqual(lab.actions(), ['bluetooth:getState'], 'unsupported never scans');
  assert.equal(lab.text('.coords'), '不支持');
  assert.equal(lab.text('.warn'), '当前设备不支持蓝牙（模拟器就是这样），请用真机体验。');
  assert.equal(lab.text('.acc'), '蓝牙不支持');
  assert.equal(lab.button().disabled, false);
  assert.equal(lab.timers.size, 0);
  t.diagnostic('unknown → state event 2 → 不支持, no scan');
});

test('a powered-on answer scans at once', async () => {
  const lab = createLab(scanAnswers);
  await startScanning(lab);
  assert.deepEqual(lab.actions(), ['bluetooth:getState', 'bluetooth:startScan']);
  assert.equal(lab.node('.warn').style.display, 'none');
  assert.equal(lab.text('.coords'), '已开启');
  assert.equal(lab.button().textContent, '停止扫描');
  assert.equal(lab.button().disabled, false);
});

test('a switched-off or unauthorized adapter is explained and never scanned', async (t) => {
  const cases = [
    ['poweredOff', '蓝牙未开启：在控制中心或设置里打开蓝牙后再点一次。', '已关闭'],
    ['unauthorized', '蓝牙权限未授权：在「设置 → 隐私与安全性 → 蓝牙」里允许 Drel。', '未授权'],
  ];
  for (const [state, reason, label] of cases) {
    const lab = createLab(async () => ({success: true, data: {available: false, state}}));
    lab.openBluetooth();
    lab.clickButton();
    await settle();
    assert.deepEqual(lab.actions(), ['bluetooth:getState'], state);
    assert.equal(lab.text('.coords'), label);
    assert.equal(lab.node('.warn').style.display, 'block');
    assert.equal(lab.text('.warn'), reason);
    assert.equal(lab.button().disabled, false);
    t.diagnostic(`${state} → ${label}: ${reason}`);
  }
});

test('no state event: the wait gives up and asks for one more tap', async () => {
  const lab = createLab(async (message) => (message.params.action === 'getState'
    ? {success: true, data: {available: false, state: 'unknown'}}
    : scanAnswers(message)));
  await startScanning(lab);
  lab.fireTimers();
  await settle();
  assert.equal(lab.button().disabled, false);
  assert.equal(lab.text('.acc'), '还没读到蓝牙状态，请再点一次');
  lab.emit('onBluetoothStateChange', {state: 2});
  await settle();
  assert.deepEqual(lab.actions(), ['bluetooth:getState'], 'a late event does not start anything on its own');
  assert.equal(lab.text('.coords'), '不支持');
});

test('leaving the page stops a running scan once', async () => {
  const lab = createLab(scanAnswers);
  await startScanning(lab);
  lab.windowEvent('pagehide');
  await settle();
  assert.deepEqual(lab.actions(), ['bluetooth:getState', 'bluetooth:startScan', 'bluetooth:stopScan']);
  assert.equal(lab.button().textContent, '扫描附近设备');
  lab.windowEvent('pagehide');
  await settle();
  assert.equal(lab.calls.length, 3, 'a second pagehide sends nothing');
});

test('the page going hidden stops the scan; coming back does not', async () => {
  const lab = createLab(scanAnswers);
  await startScanning(lab);
  lab.document.hidden = false;
  lab.windowEvent('visibilitychange');
  await settle();
  assert.equal(lab.calls.length, 2);
  lab.document.hidden = true;
  lab.windowEvent('visibilitychange');
  await settle();
  assert.deepEqual(lab.actions(), ['bluetooth:getState', 'bluetooth:startScan', 'bluetooth:stopScan']);
});

test('el() appends children passed inside the attributes, so the other shapes keep their buttons', async (t) => {
  // The rows of the location and clipboard shapes, the legend of the sensor
  // shape and the device rows of the Bluetooth shape all pass `children`
  // inside the attribute object. Treated as an attribute that drew nothing:
  // both cards came up without a single button.
  const lab = createLab();
  lab.prepareEntry('getLocation', '{"accuracy":"best"}', '定位', 'location');
  assert.deepEqual(lab.buttonTexts(), ['读取位置', '复制坐标']);
  assert.equal(lab.node('.row').children.length, 2);
  assert.equal(lab.node('.row').getAttribute('children'), undefined);
  lab.prepareEntry('clipboard', '{"action":"read"}', '剪贴板', 'clipboard');
  assert.deepEqual(lab.buttonTexts(), ['读取', '写入']);
  lab.prepareEntry('sensors', '{"action":"startGyroscope","interval":0.1}', '实时数据', 'sensor');
  assert.equal(lab.text('.legend'), 'xyz', 'a bare string becomes a text node');
  assert.equal(lab.node('.legend').children[0].children[0].style.background, '#ef4444');
  assert.equal(lab.calls.length, 0, 'drawing a shape calls nothing on its own');
  t.diagnostic('location → 读取位置 / 复制坐标; clipboard → 读取 / 写入; sensor legend → x y z');
});

test('复制坐标 waits for the clipboard write and says so (it was silent on a device)', async (t) => {
  const lab = createLab(async (message) => {
    if (message.action === 'getLocation') {
      return { success: true, data: { latitude: 23.15339, longitude: 113.40565, accuracy: 5 } };
    }
    return { success: true, data: {} };
  });
  lab.prepareEntry('getLocation', '{"accuracy":"high"}', '定位', 'location');
  lab.clickButton();
  await settle();
  assert.equal(lab.text('.coords'), '23.15339 · 113.40565');
  assert.equal(lab.text('.status'), '', 'nothing copied yet');

  const copy = lab.node('.row').children[1];
  assert.equal(copy.textContent, '复制坐标');
  copy.click();
  assert.equal(lab.text('.status'), '', 'no success text before the host answers');
  await settle();
  assert.deepEqual(lab.actions(), ['getLocation:undefined', 'clipboard:write']);
  assert.equal(lab.calls[1].params.text, '23.15339 · 113.40565（精度 5 米）');
  assert.equal(lab.text('.status'), '已复制坐标，可以粘贴到别处');
  assert.equal(lab.node('.status').classList.contains('failed'), false);
  t.diagnostic(`calls ${lab.actions().join(' → ')}; status "${lab.text('.status')}"`);
});

test('复制坐标 before a fix says nothing instead of writing "— · —"', async () => {
  const lab = createLab();
  lab.prepareEntry('getLocation', '{"accuracy":"high"}', '定位', 'location');
  lab.node('.row').children[1].click();
  await settle();
  assert.equal(lab.calls.length, 0, 'no clipboard call without a fix');
  assert.equal(lab.text('.status'), '');
});

const approvalContext = JSON.stringify({pushKey: 'lab-key-ad7d', pushBaseURL: 'https://api.test'});
const jsonResponse = (status, body) => ({
  status,
  statusText: status === 200 ? 'OK' : 'Error',
  ok: status >= 200 && status < 300,
  text: async () => JSON.stringify(body),
});

test('创建示例审批 posts a real pending approval and shows its requestId for 入参', async (t) => {
  const requests = [];
  const lab = createLab();
  lab.setFetch(async (url, init) => {
    requests.push({url, init});
    return jsonResponse(200, {code: 200, attempted: 1, accepted: 1, requestId: 'lab-x'});
  });
  lab.prepareEntry('approval-status', '{"requestId":"approval-42"}', '查询审批状态', 'http', approvalContext);
  assert.deepEqual(lab.buttonTexts(), ['查询审批状态', '创建示例审批']);
  lab.node('.secondary').click();
  assert.equal(lab.text('.status'), '', 'nothing claimed before the gateway answers');
  await settle();

  assert.equal(requests.length, 1);
  assert.equal(requests[0].url, 'https://api.test/push');
  assert.equal(requests[0].init.method, 'POST');
  const body = JSON.parse(requests[0].init.body);
  assert.equal(body.device_key, 'lab-key-ad7d');
  assert.equal(body.type, 'approval');
  assert.equal(body.state, 'pending');
  assert.equal(body.revision, 1);
  assert.equal(body.presentation, 'native');
  assert.equal(body.requestId, body.id);
  assert.match(body.requestId, /^lab-[0-9a-z]+$/);
  assert.equal(body.approval.responseMode, 'poll');
  assert.deepEqual(body.approval.actions.map((action) => [action.id, action.resultState]), [['approve', 'approved'], ['reject', 'rejected']]);
  assert.match(body.approval.actions[0].title, /同意/);

  const created = lab.node('input');
  assert.equal(created.style.display, 'block');
  assert.equal(created.value, body.requestId, 'the requestId to paste into 入参');
  assert.match(lab.text('.status'), /已创建审批/);
  const http = lab.text('.http');
  assert.match(http, /HTTP 200 OK/);
  assert.ok(!http.includes('lab-key-ad7d'), 'the device key stays masked in the request echo');
  assert.ok(!JSON.stringify(lab.taps).includes('lab-key-ad7d'), 'the device key never reaches the host log');
  assert.deepEqual(lab.records().map((record) => `${record.kind}:${record.action}`), ['response:approval-status'],
    'the creation is one request/response of the entry; no stray clipboard or "created" tap');
  t.diagnostic(`POST /push type=approval requestId=${body.requestId}; status "${lab.text('.status')}"`);
});

test('创建示例审批 that the gateway refuses hides the requestId and shows the status', async () => {
  const lab = createLab();
  lab.setFetch(async () => jsonResponse(500, {error: 'boom'}));
  lab.prepareEntry('approval-response', '{"requestId":"approval-42","actionId":"approve","expectedRevision":1,"values":{}}', '提交审批响应', 'http', approvalContext);
  lab.node('.secondary').click();
  await settle();
  assert.equal(lab.node('input').style.display, 'none');
  assert.ok(!lab.node('input').value, 'no requestId to paste');
  assert.match(lab.text('.status'), /HTTP 500/);
  assert.ok(!lab.text('.status').includes('已创建'));
});

test('switching to another entry stops the scan and detaches the page listeners', async (t) => {
  const lab = createLab(scanAnswers);
  await startScanning(lab);
  lab.emit('onBluetoothDeviceFound', {id: '44444444-DDDD-4DDD', name: 'Band', rssi: -60, localName: ''});
  assert.equal(lab.rows().length, 1);

  // The lab redraws the page in place for the next entry; nothing navigates.
  lab.calls.length = 0;
  lab.prepareVibrate();
  await settle();
  assert.deepEqual(lab.actions(), ['bluetooth:stopScan'], 'the scan ends with the entry');
  assert.equal(lab.text('#call'), '振动', 'the next shape is on screen');
  lab.emit('onBluetoothDeviceFound', {id: '55555555-EEEE-4EEE', name: 'Late', rssi: -10, localName: ''});
  lab.emit('onBluetoothStateChange', {state: 4});
  await settle();
  assert.equal(lab.calls.length, 1, 'detached listeners forward nothing');
  assert.equal(lab.text('#call'), '振动');
  t.diagnostic('prepare(vibrate) while scanning → bluetooth:stopScan');
});

test('a scan whose reply lands after the entry was switched is stopped at once', async () => {
  let releaseScan;
  const lab = createLab(async (message) => {
    if (message.params.action === 'startScan') {
      return new Promise((resolve) => {
        releaseScan = () => resolve({success: true, data: {status: 'scanning'}});
      });
    }
    return scanAnswers(message);
  });
  lab.openBluetooth();
  lab.clickButton();
  await settle();
  assert.deepEqual(lab.actions(), ['bluetooth:getState', 'bluetooth:startScan']);

  lab.calls.length = 0;
  lab.prepareVibrate();
  await settle();
  assert.deepEqual(lab.actions(), [], 'nothing to stop yet');
  releaseScan();
  await settle();
  assert.deepEqual(lab.actions(), ['bluetooth:stopScan'], 'a scan nothing on screen can stop is stopped here');
});

test('a host rejection is reported and leaves the button usable', async (t) => {
  const policy = 'Action is not enabled by the host policy';
  const lab = createLab(async () => ({success: false, error: policy}));
  lab.openBluetooth();
  lab.clickButton();
  await settle();
  assert.deepEqual(lab.actions(), ['bluetooth:getState']);
  assert.deepEqual(lab.records(), [
    {kind: 'request', action: 'bluetooth', payload: {action: 'getState'}},
    {kind: 'error', action: 'bluetooth', payload: {error: policy}},
  ]);
  assert.equal(lab.text('.status'), `失败：${policy}`);
  assert.equal(lab.node('.status').classList.contains('failed'), true);
  assert.equal(lab.button().disabled, false);
  t.diagnostic(`403 from the host → status "${lab.text('.status')}"`);
});

test('a rejected startScan (Bluetooth switched off in between) ends as a failed status', async () => {
  const reason = 'Bluetooth is not powered on (State: 4)';
  const lab = createLab(async (message) => (message.params.action === 'startScan'
    ? {success: false, error: reason}
    : scanAnswers(message)));
  await startScanning(lab);
  assert.deepEqual(lab.actions(), ['bluetooth:getState', 'bluetooth:startScan']);
  assert.equal(lab.text('.status'), `失败：${reason}`);
  assert.equal(lab.button().textContent, '扫描附近设备');
  assert.equal(lab.button().disabled, false);
  assert.equal(lab.text('.acc'), '点「扫描附近设备」开始');
});

test('Bluetooth switched off under a running scan ends the scan with an explanation', async (t) => {
  const lab = createLab(scanAnswers);
  await startScanning(lab);
  lab.emit('onBluetoothStateChange', {state: 4});
  await settle();
  assert.deepEqual(lab.actions(), ['bluetooth:getState', 'bluetooth:startScan', 'bluetooth:stopScan']);
  assert.equal(lab.text('.coords'), '已关闭');
  assert.equal(lab.node('.warn').style.display, 'block');
  assert.equal(lab.text('.warn'), '蓝牙未开启：在控制中心或设置里打开蓝牙后再点一次。');
  assert.equal(lab.button().textContent, '扫描附近设备');
  t.diagnostic('state event 4 (poweredOff) during a scan → stopScan + explanation');
});

// ---------------------------------------------------------------------------
// 使用前须知 — the preconditions a host passes in `prepare`'s context.
//
// `docs/site/lab/v1/preconditions.json` is generated from the Swift table the
// app's own callout reads, so these tests run the page against the published
// rows rather than hand-typed samples.
// ---------------------------------------------------------------------------

const published = JSON.parse(await readFile(new URL('../docs/site/lab/v1/preconditions.json', import.meta.url), 'utf8')).interfaces;
const rowsOf = (item) => published.find((entry) => entry.id === item).preconditions;
const noticeRows = (root) => root.querySelectorAll('.preconditions-row');

function openEntry(lab, action, layout, context) {
  lab.prepareEntry(action, '{}', action, layout, JSON.stringify(context));
}

test('the published microphone preconditions draw the notice above the demo', () => {
  const lab = createLab();
  const microphone = rowsOf('audioLevel');
  openEntry(lab, 'audioLevel', 'audio', {preconditions: microphone});
  const root = lab.document.getElementById('root');
  const [notice, ...rest] = root.children;
  assert.equal(notice.className, 'preconditions', 'the notice is the first thing on the card');
  assert.equal(notice.getAttribute('role'), 'note');
  assert.equal(notice.getAttribute('aria-label'), '使用前须知');
  assert.equal(notice.querySelector('.preconditions-title').textContent, '使用前须知');
  const rows = noticeRows(root);
  assert.equal(rows.length, microphone.length);
  assert.deepEqual(
    rows.map((row) => [row.children[1].children[0].textContent, row.children[1].children[1].textContent]),
    microphone.map((row) => [row.title, ` ${row.detail}`]),
  );
  // An inline SVG triangle in the SVG namespace: never an image or an emoji.
  const icons = notice.querySelectorAll('svg');
  assert.equal(icons.length, microphone.length + 1, 'one icon for the heading and one per row');
  assert.ok(icons.every((icon) => icon.namespaceURI === 'http://www.w3.org/2000/svg'));
  assert.ok(icons.every((icon) => icon.children.every((path) => path.tagName === 'PATH')));
  // The demo's own controls still follow the notice.
  assert.ok(rest.some((node) => node.tagName === 'BUTTON'), 'the hold button is still rendered');
  assert.ok(lab.buttonTexts().includes('点击开始'));
});

test('the page carries the notice styles for both appearances', () => {
  assert.match(html, /\.preconditions \{ margin-bottom: 8px;[^}]*background: #FFF4E5; color: #1A1D2E;/);
  // The icon takes the text colour in both appearances: the warning hue is
  // only 2.9:1 on the tint, too low for the mark that carries the meaning.
  assert.match(html, /\.preconditions svg \{[^}]*stroke: currentColor/);
  assert.doesNotMatch(html, /\.preconditions svg \{ stroke: #/);
  const dark = html.match(/@media[^{]*prefers-color-scheme: dark[^{]*\{([\s\S]*?)\n  \}/);
  assert.ok(dark, 'the page has a dark-mode media block');
  // Same specificity, so the light rule has to come first for dark to win.
  assert.ok(
    html.indexOf('.preconditions { margin-bottom') < html.indexOf('@media (prefers-dark-scheme'),
    'the light rule must precede the dark media block',
  );
  assert.match(dark[1], /\.preconditions \{ background: rgba\(251,191,36,\.14\); color: #FBBF24;/);
});

test('the page leaves the notice to the native detail page when the host says so', () => {
  const lab = createLab();
  openEntry(lab, 'audioLevel', 'audio', {preconditions: rowsOf('audioLevel'), preconditionsSurface: 'native'});
  assert.equal(noticeRows(lab.document.getElementById('root')).length, 0, 'the native callout is not repeated in the web view');
  assert.ok(lab.buttonTexts().includes('点击开始'));
});

test('no preconditions, a missing list or a malformed list draws nothing', () => {
  for (const context of [
    {},
    {preconditions: []},
    {preconditions: rowsOf('runtime')},
    {preconditions: 'none'},
    {preconditions: [{kind: 'other', detail: 'a row without a title is skipped'}]},
  ]) {
    const lab = createLab();
    openEntry(lab, 'runtime', 'action', context);
    assert.equal(noticeRows(lab.document.getElementById('root')).length, 0, JSON.stringify(context));
    assert.ok(lab.button(), 'the call button is still drawn');
  }
});

test('every published interface renders as many rows as it declares', () => {
  for (const entry of published) {
    const lab = createLab();
    openEntry(lab, entry.id, 'action', {preconditions: entry.preconditions});
    const root = lab.document.getElementById('root');
    assert.equal(noticeRows(root).length, entry.preconditions.length, entry.id);
    assert.equal(root.querySelectorAll('.preconditions').length, entry.preconditions.length ? 1 : 0, entry.id);
  }

});

test('runtime is read from the page global and never asked of the bridge', async () => {
  const runtime = {appVersion: '1.5.9', buildNumber: '183', bridgeVersion: '1.0', isOfflinePackage: false};
  const lab = createLab(() => {
    throw new Error('runtime is a page global, not a bridge action');
  });
  lab.setRuntime(runtime);
  lab.prepareEntry('runtime', '{}', '运行环境', 'action');
  assert.deepEqual(lab.buttonTexts(), ['读取 运行环境']);
  lab.clickButton();
  await settle();
  assert.deepEqual(lab.calls, [], 'no callNative for runtime');
  assert.deepEqual(lab.records(), [
    {kind: 'request', action: 'runtime', payload: {}},
    {kind: 'response', action: 'runtime', payload: runtime},
  ]);
});

const gyroAnswers = (message) => ({success: true, data: {status: message.params.action.startsWith('start') ? 'started' : 'stopped'}});
const openGyro = (lab) => lab.prepareEntry('sensors', '{"action":"startGyroscope","interval":0.1}', '陀螺仪与加速度计', 'sensor');

test('the sensor stream starts on the first tap and the button says so', async () => {
  const lab = createLab(gyroAnswers);
  openGyro(lab);
  assert.equal(lab.button().textContent, '开始', 'nothing is running yet');
  lab.clickButton();
  await settle();
  assert.deepEqual(lab.actions(), ['sensors:startGyroscope']);
  assert.equal(lab.button().textContent, '停止');
  lab.clickButton();
  await settle();
  assert.deepEqual(lab.actions(), ['sensors:startGyroscope', 'sensors:stopGyroscope']);
  assert.equal(lab.button().textContent, '开始');
});

test('a start the host refuses leaves the sensor button ready to start again', async () => {
  const lab = createLab(() => ({success: false, code: 500, error: 'Gyroscope not available'}));
  openGyro(lab);
  lab.clickButton();
  await settle();
  assert.equal(lab.text('.status'), '失败：Gyroscope not available');
  assert.equal(lab.button().textContent, '开始', 'nothing is running');
  lab.clickButton();
  await settle();
  assert.deepEqual(lab.actions(), ['sensors:startGyroscope', 'sensors:startGyroscope'], 'the second tap starts again; it does not stop nothing');
});

const hostApps = {
  apps: [
    {id: 'dev.drel.offline-demo', name: 'Drel Offline Demo', startURL: 'https://drel.app/offline-demo/v1/index.html', route: '/offline-demo/v1/index.html',
      offline: {version: '3', resourceManifestURL: 'https://drel.app/offline-demo/package.json', resourceManifestSHA256: 'a'.repeat(64)}},
    {id: 'dev.drel.plain', name: 'Plain', startURL: 'https://drel.app/plain/v1/index.html', route: '/plain/v1/index.html'},
  ],
};

test('the offline entry opens the app on its own declared route, not on its start URL', async (t) => {
  const lab = createLab();
  lab.prepareEntry('offline', '{}', '离线包启动', 'host', JSON.stringify(hostApps));
  assert.deepEqual(lab.buttonTexts(), ['离线打开所选应用']);
  lab.clickButton();
  await settle();
  const url = new URL(lab.locationHref());
  assert.equal(`${url.protocol}//${url.host}`, 'drel://app');
  assert.equal(url.searchParams.get('app_id'), 'dev.drel.offline-demo');
  // The start URL is not a declared route: Drel refused it every time, so the
  // offline entry could never open anything.
  assert.equal(url.searchParams.get('route'), null);
  assert.deepEqual(lab.records(), [{kind: 'request', action: 'offline', payload: {url: url.href}}]);
  t.diagnostic(`offline → ${url.href}`);
});

test('the route and app-link entries hand drel://app the chosen app and route', async () => {
  const lab = createLab();
  lab.prepareEntry('app-link', '{"app_id":"dev.drel.plain"}', '从外部链接打开应用', 'host', JSON.stringify(hostApps));
  lab.clickButton();
  await settle();
  const url = new URL(lab.locationHref());
  assert.equal(url.searchParams.get('app_id'), 'dev.drel.plain');
  assert.equal(url.searchParams.get('route'), '/plain/v1/index.html');
});

// The route of a `route` / `app-link` link belongs to the selected app. Drel
// checks it against the app's signed manifest and refuses the link otherwise
// ("HTML app launch route is invalid or expired"), so a link must never carry
// another app's route.
const routeApps = {
  apps: [
    {id: 'dev.drel.action-demo', name: 'Action Demo', startURL: 'https://drel.app/test/actions/v1/index.html', route: '/test/actions/v1/index.html'},
    {id: 'dev.drel.plain', name: 'Plain', startURL: 'https://drel.app/plain/v1/index.html', route: '/plain/v1/index.html'},
    {id: 'dev.drel.bare', name: 'Bare', startURL: 'https://drel.app/bare/v1/index.html'},
  ],
};

/** Picks another app in the card's select, the way a change event does. */
function pick(lab, id) {
  const select = lab.node('select');
  select.value = id;
  select.dispatch('change');
}

test('choosing another app gives the link that app and its own route', async (t) => {
  const lab = createLab();
  lab.prepareEntry('route', '{"appId":"dev.drel.action-demo","route":"/test/actions/v1/index.html"}', '点通知进入应用', 'host', JSON.stringify(routeApps));
  pick(lab, 'dev.drel.plain');
  assert.equal(lab.clickButton(), true);
  await settle();
  const url = new URL(lab.locationHref());
  assert.equal(url.searchParams.get('app_id'), 'dev.drel.plain');
  assert.equal(url.searchParams.get('route'), '/plain/v1/index.html');
  // The default app's route, the one written in the parameters, is not
  // carried over to another app: the manifest check refuses it.
  assert.equal(url.href.includes(encodeURIComponent('/test/actions/v1/index.html')), false);
  assert.deepEqual(lab.records(), [{kind: 'request', action: 'route', payload: {url: url.href}}]);
  t.diagnostic(`route → ${url.href}`);
});

test('no link carries the route of an app other than the selected one', async () => {
  for (const action of ['route', 'app-link']) {
    for (const [selected, route] of [['dev.drel.action-demo', '/test/actions/v1/index.html'], ['dev.drel.plain', '/plain/v1/index.html']]) {
      const lab = createLab();
      lab.prepareEntry(action, '{"appId":"dev.drel.action-demo","app_id":"dev.drel.action-demo","route":"/test/actions/v1/index.html"}', '打开应用', 'host', JSON.stringify(routeApps));
      pick(lab, selected);
      lab.clickButton();
      await settle();
      const url = new URL(lab.locationHref());
      const where = `${action} → ${selected}`;
      assert.equal(url.searchParams.get('app_id'), selected, where);
      assert.equal(url.searchParams.get('route'), route, `${where}: its own declared route`);
      for (const other of routeApps.apps.filter((app) => app.id !== selected)) {
        assert.notEqual(url.searchParams.get('route'), other.route, `${where} must not carry ${other.id}'s route`);
      }
    }
  }
});

test('an app that declares no route leaves the button disabled, with the reason', () => {
  const lab = createLab();
  lab.prepareEntry('app-link', '{"app_id":"dev.drel.action-demo","route":"/test/actions/v1/index.html"}', '从外部链接打开应用', 'host', JSON.stringify(routeApps));
  assert.equal(lab.button().disabled, false, 'the default app declares a route');
  pick(lab, 'dev.drel.bare');
  // The parameters name another app, so their route is not this app's to use.
  assert.equal(lab.button().disabled, true);
  assert.match(lab.text('.hint'), /该应用没有声明路由/);
  assert.equal(lab.clickButton(), false);
  assert.equal(lab.locationHref(), '', 'nothing was handed to Drel');
  assert.deepEqual(lab.records(), []);
  pick(lab, 'dev.drel.action-demo');
  assert.equal(lab.button().disabled, false, 'a routed app brings the button back');
});

test('the parameters\' route is used only for the app they name, and only when it declares none', async (t) => {
  const lab = createLab();
  lab.prepareEntry('app-link', '{"app_id":"dev.drel.bare","route":"/bare/v1/index.html"}', '从外部链接打开应用', 'host', JSON.stringify(routeApps));
  assert.equal(lab.button().disabled, false);
  lab.clickButton();
  await settle();
  const url = new URL(lab.locationHref());
  assert.equal(url.searchParams.get('app_id'), 'dev.drel.bare');
  assert.equal(url.searchParams.get('route'), '/bare/v1/index.html');
  t.diagnostic(`app-link → ${url.href}`);
});
