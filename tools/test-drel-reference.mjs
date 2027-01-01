// Exercise the exact module and data served by the built Pages snapshot.
// Run with node tools/test-drel-reference.mjs [build/drel-site-staging].
import assert from 'node:assert/strict';
import { readFileSync, existsSync } from 'node:fs';
import { resolve, dirname } from 'node:path';
import { spawnSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';
import { searchAPI } from '../docs/site/assets/bridge-search.js';
import { localReader, verifyPackage } from '../docs/site/assets/package-check.js';
import { test } from 'node:test';

const stage = resolve(process.argv[2] ?? resolve(dirname(fileURLToPath(import.meta.url)), '../build/drel-site-staging'));
const read = path => readFileSync(resolve(stage, path));
const json = path => JSON.parse(read(path));
const { interfaces } = json('docs/bridge/catalog.json');
const { examples } = json('docs/offline/examples.json');
for (const file of ['bridge-search.js', 'package-check.js']) {
  assert.deepEqual(read('assets/' + file), readFileSync(new URL('../docs/site/assets/' + file, import.meta.url)));
}

function checkSyntax(source, description) {
  const parse = spawnSync(process.execPath, ['--check', '--input-type=module'], {input: source});
  assert.equal(parse.status, 0, description + ' ' + parse.stderr);
}

test('exact names take priority over category matches, with bilingual field search', () => {
  const search = term => searchAPI(interfaces, term).map(item => item.swift.id);
  for (const row of interfaces) assert.deepEqual(search(row.swift.id.toUpperCase()), [row.swift.id]);
  assert.deepEqual(search(' sensors '), ['sensors']);
  assert.ok(search('quality').includes('captureScreenshot'));
  assert.ok(search('陀螺仪').includes('sensors'));
  assert.deepEqual(search('unknown-action-xyz'), []);
  assert.equal(search('').length, interfaces.length);
});

test('every reference module and exported SDK example parses as JavaScript', () => {
  for (const script of ['reference', 'bridge-reference', 'offline-reference', 'package-check']) {
    checkSyntax(read('assets/' + script + '.js'), script);
  }
  const byID = new Map(json('lab/v1/preconditions.json').interfaces.map(item => [item.id, item.preconditions]));
  assert.ok(interfaces.length);
  for (const {swift, preconditions} of interfaces) {
    checkSyntax(swift.usage, swift.id);
    assert.deepEqual(preconditions, byID.get(swift.id));
    for (const app of swift.examples) assert.ok(existsSync(resolve(stage, app.path.slice(1))), app.path);
  }
});

const sampleReader = (slug, inject = {}) => ({
  prefix: () => 'v1/',
  read: path => Object.hasOwn(inject, path) ? inject[path] : read('test/' + slug + '/' + path),
});

test('complete offline gallery, including matching archive names', () => {
  assert.deepEqual(examples.map(item => item.slug), ['offline', 'offline-network', 'template']);
  for (const item of examples) assert.ok(existsSync(resolve(stage, 'test', item.slug, item.archive)));
});

for (const example of examples) {
  test(example.slug + ' verifies online and locally, rejects modified bytes and bindings', async () => {
    const reader = sampleReader(example.slug);
    const report = await verifyPackage(reader, example);
    const paths = ['package.json', 'manifest.webmanifest', ...report.pkg.files.map(file => 'v1/' + file.path)];
    const files = paths.map(path => {
      const data = reader.read(path);
      return {webkitRelativePath: 'example/' + path, size: data.length, arrayBuffer: () => data};
    });
    assert.equal((await verifyPackage(localReader(files))).digest, example.packageSHA256);
    files.at(-1).arrayBuffer = () => Buffer.alloc(files.at(-1).size);
    await assert.rejects(verifyPackage(localReader(files)), /digest/);
    const bad = sampleReader(example.slug, {'gateway-manifest.json': Buffer.from('{}')});
    await assert.rejects(verifyPackage(bad, example), /binding/);
    await assert.rejects(verifyPackage(reader, {...example, size: example.size + 1}), /binding/);
  });
}

test('invalid directories fail before any declared file is read', async () => {
  const original = JSON.parse(sampleReader('offline').read('package.json'));
  const first = original.files[0];
  const cases = [
    [{entrypoint: 'unknown.html'}, /entry/],
    [{files: [first, first]}, /duplicate/],
    [{files: [{...first, path: '../index.html'}]}, /path/],
    [{files: [{...first, path: '.drel-verified-resource-manifest'}]}, /path/],
    [{files: [first, {...first, path: 'assets'}]}, /duplicate/],
    [{files: [{...first, url: 'http://example.org'}]}, /url/],
    [{files: [{...first, size: -1}]}, /size/],
    [{files: [{...first, size: 51 * 1024 * 1024}]}, /size/],
    [{files: [{...first, sha256: 'invalid'}]}, /digest/],
  ];
  for (const [change, reason] of cases) {
    const data = Buffer.from(JSON.stringify({...original, ...change}));
    const reader = {read(path) { assert.equal(path, 'package.json'); return data; }};
    await assert.rejects(verifyPackage(reader), reason);
  }
});
