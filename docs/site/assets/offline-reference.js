import { button, copyButton, crumb, el, icon, link, load, mount, notesLink, sidebar, t } from './reference.js';
import { localReader, verifyPackage } from './package-check.js';

const titles = () => ({
  offline: [t('纯离线应用', 'Offline app'), 'box', t('将 HTML、样式、脚本和图片一起保存到手机。安装后打开飞行模式，页面仍能启动。',
    'Bundle HTML, styles, scripts and images together. After installation, the app can launch in airplane mode.')],
  'offline-network': [t('离线与实时数据', 'Offline + live data'), 'wifi', t('页面从本地启动，联网后查询天气和 IP。断网时展示上次保存的数据，并标明更新时间。',
    'Launch locally, then fetch weather and IP data online. Show the last saved snapshot and its age when offline.')],
  template: [t('推送数据模板', 'Push template'), 'data', t('把页面布局留在本机，推送只传入标题、正文和列表。模板将这些值作为纯文本展示。',
    'Keep the layout on the device. The push supplies a title, body and list, rendered as plain text.')],
  local: [t('检查本地目录', 'Check a folder'), 'folder', t('选择解压后的文件夹。检查只在本机读取清单和已声明的文件，不会上传或运行应用代码。',
    'Select an extracted folder. The browser reads the manifests and declared files locally. It never uploads or runs your app.')],
});

const reasons = () => ({
  crypto: t('请通过 HTTPS 或 localhost 打开页面。', 'Open this page over HTTPS or localhost.'),
  manifest: t('根目录缺少清单，或清单大于 1 MiB', 'Missing manifest in root or larger than 1 MiB'),
  json: t('无法解析 JSON', 'Invalid JSON'),
  identity: t('请核对 schemaVersion、appId 和 version', 'Check schemaVersion, appId and version'),
  count: t('文件数量应为 1 至 2,000 个', 'Expected 1 to 2,000 files'),
  duplicate: t('文件路径冲突或重复', 'Duplicate or conflicting path'),
  path: t('资源路径无效', 'Invalid resource path'),
  url: t('资源 URL 无效或与样例不符', 'Invalid or unexpected resource URL'),
  entry: t('找不到唯一的入口文件', 'Missing or ambiguous entrypoint'),
  binding: t('清单版本或摘要绑定不一致', 'Manifest version or digest binding mismatch'),
  size: t('文件缺失、大小不符或超出限制', 'Missing file, size mismatch or limit exceeded'),
  digest: t('SHA-256 不符', 'SHA-256 mismatch'),
  timeout: t('读取超时，请重试', 'Request timed out. Try again.'),
});

function size(bytes) {
  if (bytes < 1024) return bytes + ' B';
  return bytes < 1024 * 1024 ? (bytes / 1024).toFixed(1) + ' KiB' : (bytes / 1024 / 1024).toFixed(1) + ' MiB';
}

function index(examples, selected, labels) {
  const nav = el('nav', 'directory', el('div', 'rail-title', t('离线应用', 'Offline packages')),
    el('div', 'rail-label', t('示例项目', 'Examples')));
  nav.setAttribute('aria-label', t('选择示例', 'Select an example'));
  for (const slug of [...examples.map(item => item.slug), 'local']) {
    const [title, glyph] = labels[slug];
    const a = link('#' + slug, 'endpoint fixture', icon(glyph, 18), title);
    if (selected === slug) a.setAttribute('aria-current', 'page');
    if (slug === 'local') nav.append(el('div', 'rail-label', t('开发工具', 'Developer tools')));
    nav.append(a);
  }
  nav.append(link('/docs/bridge/#runtime', 'endpoint fixture', icon('code', 18), t('检查运行环境', 'Runtime fields')));
  return sidebar(t('离线应用', 'Packages'), labels[selected][0], nav);
}

function result(report) {
  const {pkg, digest, total, gateway, web} = report;
  const list = el('ul', 'files');
  const checked = ['package.json', web && 'manifest.webmanifest', gateway && 'gateway-manifest.json'].filter(Boolean);
  for (const entry of pkg.files) {
    list.append(el('li', '', icon('file', 17), el('code', '', entry.path), el('span', '', size(entry.size)), icon('tick', 17)));
  }
  const hash = el('div', 'digest', el('code', '', digest), copyButton(digest, t('复制', 'Copy'), 'text-link'));
  return el('div', 'verified',
    el('h2', '', icon('tick', 19), t('已核对全部 ', 'Verified '), String(pkg.files.length), t(' 个文件', ' files'), ' · ', size(total)),
    el('p', '', pkg.appId + ' · v' + pkg.version), list, el('p', '', t('已检查 ', 'Checked ') + checked.join(' · ')),
    el('h3', '', 'package.json · SHA-256'), hash);
}

function workflow() {
  const steps = [
    [t('准备资源', 'Prepare files'), t('将入口、脚本、字体和图片放进包里，使用相对路径。外部 API 和 CDN 断网后不可用，需要为它们准备本地内容。',
      'Include the entrypoint, scripts, fonts and images. Use relative paths and provide local fallbacks for remote APIs and CDNs.')],
    [t('绑定清单', 'Bind the manifest'), t('在 package.json 里列出每个文件的路径、字节数和 SHA-256。网关把资源清单的摘要写入父清单，再签名发布。',
      'List each path, size and SHA-256 in package.json. The gateway binds the digest of that file into the parent manifest and signs it.')],
    [t('确认安装', 'Confirm installation'), t('在 Drel 核对应用和来源，确认下载。手机验证签名和所有文件后才会启用新包。试着断网后从应用中心打开它。',
      'Review the app and origin in Drel. Confirm the download and let the phone verify the signature and files. Then launch from the app center offline.')],
    [t('升级与恢复', 'Update and recover'), t('更新时递增版本并重新签名。下载或校验失败时继续使用已安装的完整版本。推送本身不会静默替换应用。',
      'Increase the version and sign again. If a download or check fails, the current installation stays usable. A push alone cannot replace it.')],
  ];
  const list = el('ol', 'workflow');
  for (const [title, detail] of steps) list.append(el('li', '', el('h3', '', title), el('p', '', detail)));
  return el('section', 'process', el('h2', '', t('从网页到离线应用', 'From web page to offline app')), list);
}

function resources(example) {
  const box = el('aside', 'context');
  if (example) {
    const base = '/test/' + example.slug + '/';
    box.append(el('h2', '', icon('file', 18), t('示例源文件', 'Example files')));
    for (const file of ['package.json', 'manifest.webmanifest', 'gateway-manifest.json']) {
      box.append(link(base + file, 'resource', file, icon('up', 14)));
    }
    box.append(link(base, 'resource', t('打开示例', 'Open example'), icon('up', 14)));
  }
  box.append(el('h2', example ? 'related' : '', icon('code', 18), t('私有网关与 MCP', 'Private gateway & MCP')),
    el('p', '', t('测试中的私有网关支持用 publish_offline_app 发布新版本。扫码配对后，由用户在手机上确认安装。发布不会授予原生权限。',
      'The experimental private gateway supports publish_offline_app. Pair once and confirm installation on the phone. Publishing grants no native permissions.')),
    link('https://github.com/dyyz1993/Drel/pull/185', 'resource', t('查看开发进度', 'Track development'), icon('up', 14)), notesLink());
  return box;
}

function exampleReader(example, signal) {
  const root = '/test/' + example.slug + '/';
  return {
    prefix: () => 'v1/',
    async read(path, limit) {
      const response = await load(root + path, signal);
      if (Number(response.headers.get('Content-Length')) > limit && !response.headers.has('Content-Encoding')) {
        throw Object.assign(new Error('size'), {path});
      }
      return response.arrayBuffer();
    },
  };
}

let pending;
function render(root, data) {
  pending?.abort();
  const labels = titles();
  const examples = data.examples;
  if (!examples.length || !examples.every(item => Object.hasOwn(labels, item.slug)
      && item.slug !== 'local' && /^[a-z0-9-]+\.zip$/.test(item.archive))) throw new Error('Invalid examples');
  const slug = location.hash.slice(1);
  const example = slug === 'local' ? null : examples.find(item => item.slug === slug) || examples[0];
  const id = example?.slug || 'local';
  const [name, , description] = labels[id];
  const title = el('h1', 'package-title', name);
  title.tabIndex = -1;
  document.title = name + ' · Drel';
  const status = el('div', 'report');
  status.setAttribute('role', 'status');
  const picker = el('input');
  picker.type = 'file';
  picker.hidden = true;
  picker.setAttribute('webkitdirectory', '');
  picker.multiple = true;
  const verify = button(() => example ? check() : picker.click(), 'primary', icon(example ? 'shield' : 'folder', 18),
    example ? t('校验示例', 'Verify files') : t('选择目录', 'Choose folder'));
  picker.addEventListener('change', () => {
    if (picker.files.length) check(Array.from(picker.files));
    picker.value = '';
  });
  async function check(files) {
    const request = new AbortController();
    pending = request;
    const timer = setTimeout(() => request.abort(), 20000);
    verify.disabled = true;
    status.replaceChildren(el('p', 'progress', t('正在读取清单…', 'Reading manifests…')));
    try {
      const reader = example ? exampleReader(example, request.signal) : localReader(files);
      const report = await verifyPackage(reader, example, (n, total) => {
        request.signal.throwIfAborted();
        status.firstChild.textContent = t('正在核对文件 ', 'Checking files ') + n + ' / ' + total;
      });
      status.replaceChildren(result(report));
    } catch (error) {
      const message = reasons()[request.signal.aborted ? 'timeout' : error.message] ||
        t('无法读取文件，请检查网络或目录后重试。', 'Cannot read files. Check the network or folder and retry.');
      status.replaceChildren(el('p', 'failed', icon('info', 18), el('span', '', message,
        typeof error.path === 'string' ? ' · ' + error.path : '')));
    } finally {
      clearTimeout(timer);
      verify.disabled = false;
    }
  }
  const controls = el('div', 'buttons', picker, verify);
  const body = el('div', 'package-body');
  if (example) {
    const zip = link('/test/' + id + '/' + example.archive, 'secondary', icon('download', 17), t('下载 ZIP', 'Download ZIP'));
    zip.download = example.archive;
    controls.append(zip);
    body.append(el('code', 'app-id', example.appId),
      el('div', 'metrics', ...[[example.version, t('版本', 'Version')], [example.files, t('文件', 'Files')],
        [size(example.size), t('资源大小', 'Assets')]].map(([value, label]) => el('div', '', el('strong', '', String(value)), label))));
  } else {
    body.append(el('h2', '', 'package.json'), el('p', '', t('资源可以和清单同级，也可以放在 v1/ 或 files/ 下。请只选择一个应用的目录。',
      'Keep assets beside the manifest or inside v1/ or files/. Choose the root folder of a single app.')));
  }
  body.append(controls);
  const picture = el('img', 'layers');
  picture.src = '/assets/package-layers.svg';
  picture.alt = '';
  const content = el('div', 'contract', el('div', 'package-card', body, picture), status,
    el('p', 'caption', t('浏览器只核对清单、大小和 SHA-256。签名验证和安装在 Drel 内完成。',
      'This checks manifests, sizes and SHA-256. Drel verifies the signature and installs the app.')), workflow());
  root.replaceChildren(index(examples, id, labels), el('article', 'detail offline',
    crumb([t('离线应用', 'Offline packages'), example ? t('示例项目', 'Examples') : t('开发工具', 'Developer tools')], id),
    title, el('p', 'summary', description), el('div', 'columns', content, resources(example))));
}

mount('/docs/offline/examples.json', render, '安装与更新说明');
