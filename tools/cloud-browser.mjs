// 极简 CDP 驱动（Node 22+ 自带 WebSocket，不依赖 npm 包）：无头 Chrome + 页面级连接 + 真实鼠标/键盘输入 + 截图
//
// 来源：~/Project/study-web/fish-pond/tools/cdp.mjs（2026-12-04）。Drel 的页面/原型验证一律用它，不要在本机起 Chrome：
// 本机同时是远程桌面和 CI 构建机，本机起 Chrome 会连 macOS 窗口服务，窗口服务一卡全部起不来。
//
// 两种启动方式（环境变量 BROWSER 切换）：
//   BROWSER=cloud（默认）  极云浏览器 —— 跑在极空间 NAS 的 Linux 容器里（playwright-sys），不占本机、不连 macOS 窗口服务；
//                          用法与凭证见 ~/.agents/docs/jkj-nas.md「极云浏览器」小节。要求被测页面能从极空间访问：
//                          本机预览服务要监听 0.0.0.0，并把 BASE 指到本机局域网 IP（如 http://192.168.0.4:18440/）。
//   BROWSER=local          本机 Google Chrome（旧行为；窗口服务卡住、远程桌面黑屏时会起不来）
// 其余 CDP_ARGS / CHROME_PATH 只对 local 生效。
import { spawn } from 'node:child_process';
import { mkdirSync, readFileSync, writeFileSync } from 'node:fs';
import { homedir } from 'node:os';
import { join } from 'node:path';

const CHROME = process.env.CHROME_PATH || '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome';
const MODE = (process.env.BROWSER || 'cloud').toLowerCase();
const sleep = ms => new Promise(r => setTimeout(r, ms));

/* ---------- 极云浏览器（jkj playwright-sys）：REST 建会话 → 直连 machine 的 CDP 端点 → 用完 release ---------- */
const CLOUD = {
  manager: process.env.CLOUD_BROWSER_URL || 'http://192.168.0.29:3011',
  keyFile: join(homedir(), '.agents/private/playwright-manager/agent-cloud.md'),
};
function cloudKey() {
  const txt = readFileSync(CLOUD.keyFile, 'utf8');
  const m = txt.match(/`X-API-Key`：`([^`]+)`/);
  if (!m) throw new Error(`极云浏览器凭证格式不对：${CLOUD.keyFile}`);
  return m[1];
}
async function cloudSession({ width, height, args }) {
  const headers = { 'Content-Type': 'application/json', 'X-API-Key': cloudKey() };
  const res = await fetch(`${CLOUD.manager}/api/sessions`, {
    method: 'POST', headers,
    body: JSON.stringify({ viewport: { width, height }, ...(args?.length ? { args } : {}) }),
  });
  const body = await res.json().catch(() => ({}));
  if (!res.ok) throw new Error(`极云浏览器建会话失败 HTTP ${res.status}：${JSON.stringify(body).slice(0, 200)}`);
  const s = body.data || body;
  // 返回的 browserWSEndpoint 指向 docker 内网地址（192.168.224.x），局域网要走 <NAS IP>:<machine 端口>
  const u = new URL(s.browserWSEndpoint);
  const port = u.port || '80';
  const host = new URL(CLOUD.manager).hostname;
  const release = () => fetch(`${CLOUD.manager}/api/sessions/${s.id}/release`, { method: 'POST', headers, body: '{}' }).catch(() => null);
  if (!u.port) { await release(); throw new Error('极云浏览器没返回 machine 端口'); }
  const query = u.search;   // machine 的 HTTP / WS 接口都要带 sessionId 查询串
  return { id: s.id, base: `http://${host}:${port}`, wsBase: `ws://${host}:${port}`, query, release, info: s };
}

/* pageSession：给一个 CDP 端点（浏览器级或带 sessionId 的页面级）补齐本驱动需要的页面能力 */
async function openPage(wsUrl, { width, height }) {
  const ws = new WebSocket(wsUrl);
  await new Promise((r, j) => { ws.onopen = r; ws.onerror = () => j(new Error('CDP WebSocket 连不上：' + wsUrl)); });
  let id = 0; const pending = new Map(); const errors = [];
  ws.onmessage = e => {
    const m = JSON.parse(e.data);
    if (m.id && pending.has(m.id)) { const p = pending.get(m.id); pending.delete(m.id); m.error ? p.j(m.error) : p.r(m.result); return; }
    if (m.method === 'Runtime.exceptionThrown') { const d = m.params.exceptionDetails; errors.push('EXCEPTION ' + ((d.exception && d.exception.description) || d.text) + (d.lineNumber != null ? ` @${(d.url || '').split('/').pop()}:${d.lineNumber}` : '')); }
    else if (m.method === 'Runtime.consoleAPICalled' && ['error', 'assert'].includes(m.params.type)) errors.push('console.' + m.params.type + ' ' + m.params.args.map(a => a.value ?? a.description ?? '').join(' ').slice(0, 300));
    else if (m.method === 'Log.entryAdded' && m.params.entry.level === 'error') errors.push('log ' + (m.params.entry.text || '').slice(0, 200) + ' ' + (m.params.entry.url || ''));
  };
  const send = (method, params = {}) => new Promise((r, j) => { const i = ++id; pending.set(i, { r, j }); ws.send(JSON.stringify({ id: i, method, params })); });
  await send('Runtime.enable'); await send('Page.enable'); await send('Log.enable');
  await send('Emulation.setDeviceMetricsOverride', { width, height, deviceScaleFactor: 2, mobile: false });
  return { ws, send, errors };
}
function pageApi({ send, ev, waitFor, goto, shot, close }) {
  const sleep2 = sleep;
  const mouse = async (type, x, y, extra = {}) => send('Input.dispatchMouseEvent', { type, x, y, button: 'left', buttons: type === 'mouseReleased' ? 0 : 1, clickCount: 1, ...extra });
  const tap = async (x, y) => { await mouse('mouseMoved', x, y, { button: 'none', buttons: 0 }); await mouse('mousePressed', x, y); await sleep2(40); await mouse('mouseReleased', x, y); };
  const drag = async (pts, stepMs = 25) => { await mouse('mouseMoved', pts[0].x, pts[0].y, { button: 'none', buttons: 0 }); await mouse('mousePressed', pts[0].x, pts[0].y); for (let i = 1; i < pts.length; i++) { const a = pts[i - 1], b = pts[i]; for (let k = 1; k <= 4; k++) { await mouse('mouseMoved', a.x + (b.x - a.x) * k / 4, a.y + (b.y - a.y) * k / 4); } await sleep2(stepMs); } await sleep2(40); await mouse('mouseReleased', pts.at(-1).x, pts.at(-1).y); };
  const center = sel => ev(`(() => { const e = document.querySelector(${JSON.stringify(sel)}); if (!e) return null; const r = e.getBoundingClientRect(); return { x: r.left + r.width / 2, y: r.top + r.height / 2, w: r.width, h: r.height, left: r.left, top: r.top }; })()`);
  const clickNth = async (sel, i) => { const c = await ev(`(() => { const e = document.querySelectorAll(${JSON.stringify(sel)})[${i}]; if (!e) return null; const r = e.getBoundingClientRect(); return { x: r.left + r.width / 2, y: r.top + r.height / 2 }; })()`); if (!c) throw new Error('no element ' + sel + '[' + i + ']'); await tap(c.x, c.y); };
  const click = async sel => { const c = await center(sel); if (!c) throw new Error('no element ' + sel); await tap(c.x, c.y); return c; };
  const typeText = async text => send('Input.insertText', { text });
  return { ev, waitFor, tap, drag, click, clickNth, center, typeText, shot, goto, sleep: sleep2, send, close };
}

export async function launch(opts = {}) {
  if (MODE === 'cloud') return launchCloud(opts);
  return launchLocal(opts);
}

/* ---------- 极云浏览器 ----------
   machine 只开一条浏览器级 WebSocket（ws://<NAS>:<machinePort>?sessionId=<会话号>）；页面要在它上面
   Target.attachToTarget 成子会话，之后的页面指令都带 sessionId。会话自带一个 about:blank 页面，直接用它 */
async function launchCloud({ width = 430, height = 900, url = 'about:blank' }) {
  const sess = await cloudSession({ width, height });
  let ws = null;
  try {
    ws = new WebSocket(`${sess.wsBase}${sess.query}`);
    await new Promise((r, j) => { ws.onopen = r; ws.onerror = () => j(new Error('极云浏览器 CDP 连不上（会话可能还没就绪）')); });
    let id = 0; const pending = new Map(); const errors = [];
    const send = (method, params = {}, sessionId) => new Promise((r, j) => { const i = ++id; pending.set(i, { r, j }); ws.send(JSON.stringify({ id: i, method, params, ...(sessionId ? { sessionId } : {}) })); });
    ws.onmessage = e => {
      const m = JSON.parse(e.data);
      if (m.id && pending.has(m.id)) { const p = pending.get(m.id); pending.delete(m.id); m.error ? p.j(m.error) : p.r(m.result); return; }
      if (m.method === 'Runtime.exceptionThrown') { const d = m.params.exceptionDetails; errors.push('EXCEPTION ' + ((d.exception && d.exception.description) || d.text) + (d.lineNumber != null ? ` @${(d.url || '').split('/').pop()}:${d.lineNumber}` : '')); }
      else if (m.method === 'Runtime.consoleAPICalled' && ['error', 'assert'].includes(m.params.type)) errors.push('console.' + m.params.type + ' ' + m.params.args.map(a => a.value ?? a.description ?? '').join(' ').slice(0, 300));
      else if (m.method === 'Log.entryAdded' && m.params.entry.level === 'error') errors.push('log ' + (m.params.entry.text || '').slice(0, 200) + ' ' + (m.params.entry.url || ''));
    };
    const { targetInfos } = await send('Target.getTargets');
    let targetId = (targetInfos.find(t => t.type === 'page' && t.url === 'about:blank') || targetInfos.find(t => t.type === 'page') || {}).targetId;
    if (!targetId) ({ targetId } = await send('Target.createTarget', { url, newWindow: true, width, height }));
    const { sessionId } = await send('Target.attachToTarget', { targetId, flatten: true });
    const psend = (method, params = {}) => send(method, params, sessionId);
    await psend('Runtime.enable'); await psend('Page.enable'); await psend('Log.enable');
    await psend('Emulation.setDeviceMetricsOverride', { width, height, deviceScaleFactor: 2, mobile: false });
    const ev = async (expression) => { const r = await psend('Runtime.evaluate', { returnByValue: true, awaitPromise: true, expression }); if (r.exceptionDetails) throw new Error('page exception: ' + (r.exceptionDetails.exception?.description || r.exceptionDetails.text)); return r.result.value; };
    const waitFor = async (expr, ms = 15000, step = 120) => { const t0 = Date.now(); while (Date.now() - t0 < ms) { let v; try { v = await ev(expr); } catch { v = false; } if (v) return v; await sleep(step); } return false; };
    const shotDir = process.env.SHOT_DIR || 'verify'; mkdirSync(shotDir, { recursive: true });
    const shot = async name => { const r = await psend('Page.captureScreenshot', { format: 'png' }); writeFileSync(`${shotDir}/${name}.png`, Buffer.from(r.data, 'base64')); return `${shotDir}/${name}.png`; };
    const goto = async (u, waitMs = 0) => { await psend('Page.navigate', { url: u }); if (waitMs) await sleep(waitMs); };
    const api = pageApi({ send: psend, ev, waitFor, goto, shot, close: async () => { wsSafeClose(ws); await sess.release(); } });
    api.errors = errors; api.targetId = targetId; api.cloud = { id: sess.id, wsBase: sess.wsBase };
    return api;
  } catch (err) {
    if (ws) wsSafeClose(ws);
    await sess.release();
    throw err;
  }
}
function wsSafeClose(ws) { try { ws.close(); } catch {} }

/* ---------- 本机 Chrome（旧方式，BROWSER=local） ---------- */
async function launchLocal({ port = 9380, width = 430, height = 900, profile, url = 'about:blank' }) {
  mkdirSync(profile, { recursive: true });
  // CDP_ARGS：追加/替换启动参数（空格分隔）。测 WebGL 页面时传 '--use-angle=swiftshader --enable-unsafe-swiftshader'，
  // 否则 --disable-gpu 会让 WebGL 不可用；不传时行为和以前完全一样
  const extra = (process.env.CDP_ARGS || '').split(/\s+/).filter(Boolean);
  const chrome = spawn(CHROME, ['--headless=new', ...extra, '--disable-gpu', `--user-data-dir=${profile}`, `--remote-debugging-port=${port}`, `--window-size=${width},${height}`, '--no-first-run', '--no-default-browser-check', '--autoplay-policy=no-user-gesture-required', 'about:blank'], { stdio: 'ignore' });
  const exited = new Promise(r => chrome.once('exit', r));
  let ver = null;
  for (let i = 0; i < 150; i++) { try { ver = await (await fetch(`http://127.0.0.1:${port}/json/version`)).json(); break; } catch { await sleep(200); } }
  if (!ver) { chrome.kill(); throw new Error('headless chrome did not start'); }
  const bws = new WebSocket(ver.webSocketDebuggerUrl);
  await new Promise((r, j) => { bws.onopen = r; bws.onerror = j; });
  let bid = 0; const bp = new Map();
  bws.onmessage = e => { const m = JSON.parse(e.data); if (m.id && bp.has(m.id)) { const p = bp.get(m.id); bp.delete(m.id); m.error ? p.j(m.error) : p.r(m.result); } };
  const bsend = (method, params = {}) => new Promise((r, j) => { const i = ++bid; bp.set(i, { r, j }); bws.send(JSON.stringify({ id: i, method, params })); });
  const { targetId } = await bsend('Target.createTarget', { url, newWindow: true, width, height });
  let wsUrl = null;
  for (let i = 0; i < 100; i++) { const l = await (await fetch(`http://127.0.0.1:${port}/json/list`)).json(); const t = l.find(x => x.id === targetId); if (t && t.webSocketDebuggerUrl) { wsUrl = t.webSocketDebuggerUrl; break; } await sleep(100); }
  const page = await openPage(wsUrl, { width, height });
  const ev = async (expression) => { const r = await page.send('Runtime.evaluate', { returnByValue: true, awaitPromise: true, expression }); if (r.exceptionDetails) throw new Error('page exception: ' + (r.exceptionDetails.exception?.description || r.exceptionDetails.text)); return r.result.value; };
  const waitFor = async (expr, ms = 15000, step = 120) => { const t0 = Date.now(); while (Date.now() - t0 < ms) { let v; try { v = await ev(expr); } catch { v = false; } if (v) return v; await sleep(step); } return false; };
  const shotDir = process.env.SHOT_DIR || 'verify'; mkdirSync(shotDir, { recursive: true });
  const shot = async name => { const r = await page.send('Page.captureScreenshot', { format: 'png' }); writeFileSync(`${shotDir}/${name}.png`, Buffer.from(r.data, 'base64')); return `${shotDir}/${name}.png`; };
  const goto = async (u, waitMs = 0) => { await page.send('Page.navigate', { url: u }); if (waitMs) await sleep(waitMs); };
  const api = pageApi({ send: page.send, ev, waitFor, goto, shot, close: async () => {
    try { await bsend('Browser.close'); } catch {}
    await Promise.race([exited, sleep(1500)]);
    if (chrome.exitCode === null) { try { chrome.kill('SIGKILL'); } catch {} await Promise.race([exited, sleep(500)]); }
    wsSafeClose(page.ws); wsSafeClose(bws);
  } });
  api.errors = page.errors; api.targetId = targetId;
  return api;
}
