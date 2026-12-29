import { $, button, copyButton, crumb, el, icon, link, mount, notesLink, sidebar, t, zh } from './reference.js';

function index(rows, selected) {
  const input = el('input');
  input.type = 'search';
  input.placeholder = t('搜索接口、参数…', 'Find API or field…');
  input.setAttribute('aria-label', input.placeholder);
  input.setAttribute('aria-keyshortcuts', '/');
  input.autocomplete = 'off';
  const list = el('div', 'api-list');
  const count = el('span', 'count');
  count.setAttribute('aria-live', 'polite');
  const nav = el('nav', 'directory',
    el('div', 'rail-title', 'Bridge API', count), el('div', 'search', icon('search', 17), input, el('kbd', '', '/')), list);
  nav.setAttribute('aria-label', 'Bridge API');
  function filter() {
    const term = input.value.trim().toLowerCase();
    const results = rows.filter(row => JSON.stringify(row).toLowerCase().includes(term));
    count.textContent = String(results.length);
    list.replaceChildren();
    const groups = new Map();
    for (const row of results) {
      const name = zh ? row.swift.category : row.en.category;
      if (!groups.has(name)) {
        const group = el('div', 'api-group', el('div', 'rail-label', name));
        groups.set(name, group);
        list.append(group);
      }
      const id = row.swift.id;
      const a = link('#' + id, 'endpoint', id);
      a.title = zh ? row.swift.name : row.en.name;
      if (id === selected) a.setAttribute('aria-current', 'page');
      groups.get(name).append(a);
    }
    if (!results.length) list.append(el('p', 'empty', t('没有找到接口。', 'No results. '),
      button(() => { input.value = ''; filter(); input.focus(); }, 'text-link', t('清空搜索', 'Clear search'))));
  }
  input.addEventListener('input', filter);
  input.addEventListener('keydown', event => {
    if (event.key === 'Enter') $('.endpoint', list)?.click();
    if (event.key === 'ArrowDown') { event.preventDefault(); $('.endpoint', list)?.focus(); }
  });
  filter();
  return sidebar('Bridge API', selected, nav);
}

document.addEventListener('keydown', event => {
  if (event.key !== '/' || event.ctrlKey || event.metaKey || event.altKey ||
      event.target.closest('input, textarea, [contenteditable]')) return;
  const search = $('.search input');
  if (!search) return;
  event.preventDefault();
  if (!search.offsetWidth) $('.index-toggle').click();
  search.focus();
  search.select();
});

function highlight(source) {
  const code = el('code');
  const tokens = /('(?:[^'\\]|\\.)*'|"(?:[^"\\]|\\.)*"|\b(?:await|const|true|false|if|return|import|from|async|function|window|\d+(?:\.\d+)?)\b|\w+(?=\())/g;
  for (const [i, part] of source.split(tokens).entries()) {
    if (i % 2 === 0) code.append(part);
    else code.append(el('span', /^['"]/.test(part) ? 'string' : /^(callNative|getCapabilities|open)$/.test(part) ? 'method' : 'key', part));
  }
  return code;
}

function snippet(row) {
  const { swift, access } = row;
  const pre = el('pre');
  const tools = el('div', 'snippet-tools');
  const note = el('p', 'caption');
  const panel = el('section', 'sample', el('div', 'snippet', tools, pre), note);
  const variants = [{
    title: 'JavaScript',
    source: swift.usage,
    hint: t('在 Drel 内调用。普通浏览器需提供备用操作。', 'Run inside Drel. Provide a fallback in a regular browser.'),
  }];
  if (access === 'always' || access === 'appSession') {
    const declaration = {
      action: swift.id,
      origins: ['https://app.example.com'],
      purposeId: 'use-' + swift.id.toLowerCase(),
      purpose: t(swift.name, row.en.name),
      scope: access,
    };
    variants.push({
      title: 'Manifest v2',
      source: JSON.stringify({capabilities_v2: [declaration]}, null, 2),
      hint: t('这是父清单片段。替换来源和用途，合并到已有动作列表后重新签名。',
        'Parent manifest fragment. Set the exact origin and purpose, merge into the existing list and sign again.'),
    });
  }
  function choose(variant) {
    const {source, hint} = variant;
    for (const [i, item] of variants.entries()) {
      tools.children[i].setAttribute('aria-pressed', String(variant === item));
    }
    // Preserve the exact SDK example on copy. Wrap simple single-line calls
    // for display without splitting user-supplied strings.
    const display = source.replace(/^(await window\.BarkBridge\.callNative\('[\w-]+', \{) ([^{}\n]+) \}\);$/,
      (_, start, args) => start + '\n  ' + args.replace(/, (?=\w+: )/g, ',\n  ') + '\n});');
    pre.replaceChildren(highlight(display));
    tools.lastElementChild.replaceWith(copyButton(source, t('复制', 'Copy')));
    note.textContent = hint;
  }
  for (const item of variants) tools.append(button(() => choose(item), 'variant', item.title));
  tools.append(el('span'));
  choose(variants[0]);
  return panel;
}

function fields(row, key, title) {
  const fields = row.swift[key];
  if (!fields.length) return null;
  const body = el('tbody');
  const section = el('section', 'fields', el('h2', '', title, el('span', 'count', String(fields.length))));
  for (const field of fields) {
    const label = zh ? field.description : row.en[key][field.name];
    const name = el('th', '', el('code', 'field-name', field.name), el('span', 'type', field.type));
    name.scope = 'row';
    const detail = el('td', '', label);
    const bits = el('div', 'properties');
    if (key === 'parameters') {
      bits.append(el('span', field.required ? 'required' : '', field.required ? t('必填', 'Required') : t('可选', 'Optional')));
      if (field.defaultValue != null && field.defaultValue !== '') {
        bits.append(el('span', '', t('示例值 ', 'Lab value '), el('code', '', field.defaultValue)));
      }
    }
    if (bits.childElementCount) detail.append(bits);
    if (field.options?.length) detail.append(el('div', 'options', ...field.options.map(value => el('code', '', value))));
    body.append(el('tr', '', name, detail));
  }
  const table = el('table', '', body);
  table.setAttribute('aria-label', title);
  section.append(table);
  return section;
}

function conditions(row, data) {
  const accessText = {
    always: t('签名声明后仍要获得用户授权。授权可保留，也可撤销。', 'A signed declaration still requires consent. A saved grant can be revoked.'),
    appSession: t('清单按应用会话声明，使用时需由用户触发。', 'Declare the action for the app session. A user gesture is required.'),
    capability: t('由宿主版本和对应能力控制，请勿加入 capabilities_v2。', 'Check the host build and capability. Omit this action from capabilities_v2.'),
    runtime: t('直接读取运行环境，普通浏览器可能没有这些字段。', 'Read directly. These fields can be absent outside Drel.'),
    query: t('只读查询，不会申请或授予权限。', 'Read only. This query never grants or requests permission.'),
    module: t('独立 JavaScript 模块，限已获准的来源使用。', 'Separate JavaScript module for approved origins only.'),
  };
  const box = el('aside', 'context', el('h2', '', icon('shield', 19), t('调用条件', 'Before you call')),
    el('p', '', accessText[row.access]));
  for (const item of row.preconditions) {
    const summary = el('div', 'condition', icon('tick'), t(item.title, item.summary));
    if (zh) {
      const entry = el('details', 'why', el('summary', '', summary, icon('down', 14)), el('p', '', item.detail));
      box.append(entry);
    } else box.append(summary);
  }
  if (row.swift.examples.length) {
    box.append(el('h2', 'related', icon('code', 18), t('体验室示例', 'SDK Lab examples')));
    for (const example of row.swift.examples) {
      box.append(link(example.path, 'resource', t(example.name, data.examples[example.id]), icon('up', 14)));
    }
  }
  if (row.swift.id !== 'getCapabilities') {
    box.append(link('#getCapabilities', 'resource discover', t('检查可用能力', 'Check capabilities'), icon('arrow')));
  }
  box.append(notesLink());
  return box;
}

function render(root, data) {
  const {interfaces} = data;
  const id = location.hash.slice(1);
  const row = interfaces.find(item => item.swift.id === id) || interfaces.find(item => item.swift.id === 'share') || interfaces[0];
  const {swift, en, access} = row;
  const labels = zh ? swift : en;
  document.title = swift.id + ' · Bridge API · Drel';
  const tag = {capability: t('宿主能力', 'Host capability'), query: t('只读', 'Read only'),
    runtime: t('只读', 'Read only'), module: t('独立模块', 'JS module')}[access] || access;
  const title = el('h1', 'action-title', swift.id, el('span', '', labels.name));
  title.tabIndex = -1;
  const detail = el('article', 'detail',
    crumb(['Bridge API', labels.category], swift.id), title, el('p', 'summary', labels.summary),
    el('div', 'meta', el('span', '', labels.hostSupport), el('span', '', labels.version), el('code', '', tag)),
    el('div', 'columns',
      el('div', 'contract', snippet(row),
        fields(row, 'parameters', t('参数', 'Parameters')),
        el('section', 'return', el('h2', '', t('返回值', 'Return value')), el('p', '', labels.returns)),
        fields(row, 'output', t('返回字段', 'Response fields')),
        fields(row, 'events', t('事件字段', 'Event fields'))),
      conditions(row, data)));
  const oldScroll = $('.rail')?.scrollTop || 0;
  root.replaceChildren(index(interfaces, swift.id), detail);
  const rail = $('.rail');
  rail.scrollTop = oldScroll;
  const active = $('.endpoint[aria-current]');
  if (active?.offsetWidth && active.getBoundingClientRect().bottom > rail.getBoundingClientRect().bottom) {
    rail.scrollTop += active.getBoundingClientRect().bottom - rail.getBoundingClientRect().bottom + 20;
  }
}

mount('/docs/bridge/catalog.json', render, '授权与兼容性说明');
