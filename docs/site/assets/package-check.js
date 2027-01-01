// Byte checks only. The caller supplies either a local File reader or the public
// example reader. A manifest URL is never a fetch target, even for public demos.
const MiB = 1024 * 1024;
const fingerprint = /^[a-f0-9]{64}$/i;
const validPath = path => typeof path === 'string' && !/[\\\0]/.test(path)
  && path.split('/').every(part => part && part !== '.' && part !== '..')
  && path.split('/')[0] !== '.drel-verified-resource-manifest';

function requireThat(valid, code, path) {
  if (!valid) throw Object.assign(new Error(code), {path});
}

async function sha(bytes) {
  requireThat(globalThis.crypto?.subtle, 'crypto');
  const digest = new Uint8Array(await crypto.subtle.digest('SHA-256', bytes));
  return Array.from(digest, value => value.toString(16).padStart(2, '0')).join('');
}

function parse(bytes, path) {
  requireThat(bytes && bytes.byteLength <= MiB, 'manifest', path);
  try {
    return JSON.parse(new TextDecoder('utf-8', {fatal: true}).decode(bytes));
  } catch {
    requireThat(false, 'json', path);
  }
}

function checkFiles(pkg) {
  requireThat(pkg?.schemaVersion === '1' && typeof pkg.appId === 'string' && pkg.appId
    && typeof pkg.version === 'string' && pkg.version, 'identity');
  requireThat(Array.isArray(pkg.files) && pkg.files.length > 0 && pkg.files.length <= 2000, 'count');
  const paths = new Set();
  const folders = new Set();
  let size = 0;
  for (const file of pkg.files) {
    const path = file?.path;
    requireThat(validPath(path), 'path', path);
    const parts = path.split('/');
    let dir = '';
    for (const part of parts.slice(0, -1)) {
      dir += (dir ? '/' : '') + part;
      requireThat(!paths.has(dir), 'duplicate', path);
      folders.add(dir);
    }
    requireThat(!paths.has(path) && !folders.has(path), 'duplicate', path);
    paths.add(path);
    requireThat(typeof file.sha256 === 'string' && fingerprint.test(file.sha256), 'digest', path);
    requireThat(Number.isSafeInteger(file.size) && file.size >= 0 && file.size <= 50 * MiB, 'size', path);
    requireThat(URL.canParse(file.url) && new URL(file.url).protocol === 'https:', 'url', path);
    size += file.size;
    requireThat(size <= 250 * MiB, 'size', path);
  }
  requireThat(paths.has(pkg.entrypoint), 'entry', pkg.entrypoint);
  return size;
}

export async function verifyPackage(reader, example, progress = () => {}) {
  const bytes = await reader.read('package.json', MiB);
  const pkg = parse(bytes, 'package.json');
  const digest = await sha(bytes);
  const total = checkFiles(pkg);
  const base = example && 'https://drel.app/test/' + example.slug;
  const webBytes = await reader.read('manifest.webmanifest', MiB);
  const gatewayBytes = await reader.read('gateway-manifest.json', MiB);
  const web = webBytes && parse(webBytes, 'manifest.webmanifest');
  const gateway = gatewayBytes && parse(gatewayBytes, 'gateway-manifest.json');
  const webDigest = webBytes && await sha(webBytes);
  const bound = binding => binding?.resource_manifest_sha256 === digest && binding.version === pkg.version;
  if (webBytes) requireThat(bound(web?.drel_offline), 'binding', 'manifest.webmanifest');
  if (gatewayBytes) {
    const cache = gateway?.cache;
    requireThat(gateway?.appId === pkg.appId && cache?.version === pkg.version
      && cache.strategy === 'manifest' && cache.persistent === true && cache.resourceManifestSHA256 === digest
      && (!gateway.drel_offline || bound(gateway.drel_offline))
      && (!gateway.webManifest || (web && gateway.webManifest.sha256 === webDigest)), 'binding', 'gateway-manifest.json');
  }
  if (example) {
    requireThat(digest === example.packageSHA256 && webDigest === example.webManifestSHA256
      && pkg.appId === example.appId && pkg.version === example.version
      && total === example.size && pkg.files.length === example.files, 'binding', 'package.json');
    const manifest = base + '/package.json';
    requireThat(gateway?.cache?.resourceManifestURL === manifest && web?.drel_offline?.resource_manifest === manifest
      && gateway.drel_offline?.resource_manifest === manifest && gateway.webManifest?.url === base + '/manifest.webmanifest'
      && gateway.startURL === base + '/v1/' + pkg.entrypoint && web.start_url === gateway.startURL, 'binding', 'gateway-manifest.json');
  }
  progress(0, pkg.files.length);
  const prefix = reader.prefix(pkg.entrypoint);
  for (const [index, file] of pkg.files.entries()) {
    if (example) {
      requireThat(/^[\w./-]+$/.test(file.path) && file.url === base + '/v1/' + file.path, 'url', file.path);
    }
    const data = await reader.read(prefix + file.path, file.size);
    requireThat(data && data.byteLength === file.size, 'size', file.path);
    requireThat(await sha(data) === file.sha256.toLowerCase(), 'digest', file.path);
    progress(index + 1, pkg.files.length);
  }
  return {pkg, digest, total, gateway: Boolean(gateway), web: Boolean(web)};
}

export function localReader(files) {
  const byPath = new Map();
  for (const file of files) {
    const path = file.webkitRelativePath.split('/').slice(1).join('/');
    requireThat(!byPath.has(path), 'duplicate', path);
    byPath.set(path, file);
  }
  return {
    prefix(entry) {
      const choices = ['', 'v1/', 'files/'].filter(dir => byPath.has(dir + entry));
      requireThat(choices.length === 1, 'entry', entry);
      return choices[0];
    },
    async read(path, limit) {
      const file = byPath.get(path);
      if (!file) return null;
      requireThat(file.size <= limit, 'size', path);
      return file.arrayBuffer();
    },
  };
}
