import assert from 'node:assert/strict';
import {readFile} from 'node:fs/promises';
import test from 'node:test';

const sdkSource = await readFile(new URL('../docs/sdk/drel-web-preview.v1.js', import.meta.url), 'utf8');
const {DrelWebPreview} = await import(`data:text/javascript;base64,${Buffer.from(sdkSource).toString('base64')}`);

function setHost(handler) {
  const currentWindow = {webkit: {messageHandlers: {DrelWebPreview: {postMessage: handler}}}};
  currentWindow.top = currentWindow;
  globalThis.window = currentWindow;
}

test('browser and embedded frames report preview unavailable', async () => {
  delete globalThis.window;
  assert.equal((await DrelWebPreview.getCapabilities()).available, false);
  setHost(() => { throw new Error('must not contact host from iframe'); });
  window.top = {};
  assert.deepEqual(await DrelWebPreview.open({url: 'https://example.invalid/'}), {status: 'unavailable'});
});

test('only a matching host protocol is advertised', async () => {
  setHost(async () => ({available: true, protocolVersion: 2, presentations: ['sheet']}));
  assert.equal((await DrelWebPreview.getCapabilities()).available, false);
  setHost(async () => ({available: true, protocolVersion: 1, presentations: ['sheet', 'fullscreen']}));
  assert.deepEqual((await DrelWebPreview.getCapabilities()).presentations, ['sheet', 'fullscreen']);
});

test('session forwards the original grant and reports ready and close', async () => {
  const requests = [];
  setHost(async request => {
    requests.push(request);
    if (request.action === 'open') return {status: 'opened', sessionId: 'session-1'};
    if (request.action === 'ready') return {status: 'ready', navigationMs: 12};
    if (request.action === 'closed') return {status: 'closed'};
    if (request.action === 'close') return {status: 'closed'};
    throw new Error('unexpected action');
  });
  const grantURL = 'https://p-0123456789abcdef0123456789abcdef.vot.19930810.xyz:8443/__grant?t=abc.def';
  const session = await DrelWebPreview.open({url: grantURL, title: '测试', presentation: 'sheet'});
  assert.equal(session.status, 'opened');
  assert.equal(requests[0].url, grantURL);
  assert.equal(requests[0].protocolVersion, 1);
  assert.deepEqual(await session.ready, {status: 'ready', navigationMs: 12});
  assert.deepEqual(await session.closed, {status: 'closed'});
  assert.deepEqual(await session.close(), {status: 'closed'});
});

test('blocked inputs and host failure do not pretend preview opened', async () => {
  let calls = 0;
  setHost(async () => { calls += 1; throw new Error('host unavailable'); });
  assert.deepEqual(await DrelWebPreview.open({url: 'https://example.invalid/', presentation: 'unknown'}), {status: 'blocked'});
  assert.equal(calls, 0);
  assert.deepEqual(await DrelWebPreview.open({url: 'https://example.invalid/'}), {status: 'indeterminate'});
});

test('lost close reply does not claim the native preview closed', async () => {
  setHost(async request => {
    if (request.action === 'open') return {status: 'opened', sessionId: 'session-2'};
    if (request.action === 'ready') return {status: 'ready'};
    throw new Error('reply lost after native side effect');
  });
  const session = await DrelWebPreview.open({url: 'https://example.invalid/'});
  assert.deepEqual(await session.closed, {status: 'indeterminate'});
  assert.deepEqual(await session.close(), {status: 'indeterminate'});
});

test('malformed session replies leave preview state indeterminate', async () => {
  for (const malformed of [null, {}, {status: 'unavailable'}, {status: 'opened'}, 'closed']) {
    setHost(async request => request.action === 'open'
      ? {status: 'opened', sessionId: 'session-3'} : malformed);
    const session = await DrelWebPreview.open({url: 'https://example.invalid/'});
    assert.deepEqual(await session.ready, {status: 'indeterminate'});
    assert.deepEqual(await session.closed, {status: 'indeterminate'});
    assert.deepEqual(await session.close(), {status: 'indeterminate'});
  }
  for (const navigationMs of [undefined, -1, '12', Infinity]) {
    setHost(async request => request.action === 'open'
      ? {status: 'opened', sessionId: 'session-4'} : {status: 'ready', navigationMs});
    const session = await DrelWebPreview.open({url: 'https://example.invalid/'});
    assert.deepEqual(await session.ready, {status: 'indeterminate'});
    assert.deepEqual(await session.closed, {status: 'indeterminate'});
    assert.deepEqual(await session.close(), {status: 'indeterminate'});
  }
});
