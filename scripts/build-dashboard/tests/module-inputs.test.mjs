import test from 'node:test';
import assert from 'node:assert/strict';
import { mkdtempSync, mkdirSync, writeFileSync, rmSync } from 'node:fs';
import { join, dirname } from 'node:path';
import { tmpdir } from 'node:os';
import { moduleInputs, sourceSnapshot } from '../module-inputs.mjs';

test('key changes follow protected build inputs and transitive edges, not the App commit', t => {
  const root = mkdtempSync(join(tmpdir(), 'lens-input-test-'));
  t.after(() => rmSync(root, { recursive: true, force: true }));
  function write(name, value) {
    const file = join(root, name);
    mkdirSync(dirname(file), { recursive: true });
    writeFileSync(file, typeof value === 'string' ? value : JSON.stringify(value));
  }
  const tools = { common: '8', native: 'link', obfuscator: 'v1' };
  const snapshot = () => moduleInputs(root, root, tools);
  const infra = 'Infrastructure', alg = 'Algorithms', native = 'Algorithms.Native';
  const all = [infra, alg, native];
  function assets(name, dep, sha512 = 'stable') {
    const libraries = { 'Pkg/1': { type: 'package', sha512 } };
    if (dep) libraries[dep] = { type: 'project', path: '../SiriusLens.' + dep + '/SiriusLens.' + dep + '.csproj' };
    write('src/SiriusLens.' + name + '/obj/project.assets.json', { libraries, targets: {} });
  }
  for (const name of [...all, 'Core']) {
    write('src/SiriusLens.' + name + '/SiriusLens.' + name + '.csproj', '<Project/>');
    assets(name, name === infra ? 'Core' : name === native ? alg : null);
  }
  write('scripts/protection/BuildWarnings.ps1', 'warnings');
  write('scripts/publish-protected.ps1', 'Release');
  write('scripts/protection/obfuscar.xml', 'config');
  write('SiriusLens.App.deps.json', { libraries: {} });
  assert.ok(Object.values(snapshot()).every(k => /^[0-9a-f]{64}$/.test(k)));
  function change(action, expected) {
    const before = snapshot();
    action();
    const after = snapshot();
    const changed = all.filter(n => before['SiriusLens.' + n + '.dll'] !== after['SiriusLens.' + n + '.dll']);
    assert.deepEqual(changed, expected);
  }
  const start = sourceSnapshot(root);
  change(() => write('src/SiriusLens.App/ViewModel.cs', 'fix'), []);
  assert.equal(sourceSnapshot(root), start);
  change(() => write('src/SiriusLens.Core/Entity.cs', 'fix'), [infra]);
  assert.notEqual(sourceSnapshot(root), start);
  change(() => write('src/SiriusLens.Algorithms/Measure.cs', 'fix'), [alg, native]);
  change(() => write('src/SiriusLens.Algorithms.Native/Export.cs', 'fix'), [native]);
  change(() => assets(infra, 'Core', 'different'), [infra]);
  change(() => write('scripts/protection/BuildWarnings.ps1', 'changed'), all);
  change(() => write('Directory.Build.props', 'new settings'), all);
  change(() => write('scripts/protection/obfuscar.xml', 'changed'), [alg]);
  change(() => { tools.native = 'link2'; }, [native]);
  change(() => { tools.common = '9'; }, all);
  change(() => write('SiriusLens.App.deps.json', { libraries: { 'Pkg/2': { type: 'package', sha512: '2' } } }), all);
  change(() => write('scripts/publish-protected.ps1', 'other'), all);
  assets(infra, 'Other');
  assert.equal(snapshot()['SiriusLens.Infrastructure.dll'], null);
  assert.ok(snapshot()['SiriusLens.Algorithms.dll']);
});
