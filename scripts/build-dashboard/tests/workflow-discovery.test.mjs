import test from 'node:test';
import assert from 'node:assert/strict';
import { mkdtemp, mkdir, writeFile, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import path from 'node:path';
import { execFileSync } from 'node:child_process';
import { makePrompt } from '../workflow.mjs';

const config = { notion: { productName: 'SIRIUS LENS' } };
function prompt(action) {
  return makePrompt({id:'discovery', action, product:'lens', currentVersion:'1.0.6',
    options:{version:'1.0.7'}, existingCommit:'a'.repeat(40)}, config, 'C:/repo');
}

test('version workflow preserves exact-version manuals including previous releases', () => {
  const text = prompt('version');
  assert.ok(text.includes('per-version manual downloads'));
  assert.ok(text.includes('Earlier versions remain downloadable'));
  assert.ok(text.includes("must not borrow another version's manual"));
  assert.ok(!text.includes('newest-only manual-download contract'));
});

test('all worker actions provide discovery fallback without weakening retry restrictions', () => {
  for (const action of ['commit', 'version', 'sync']) {
    const text = prompt(action);
    for (const instruction of ['Get-Command rg', 'Get-ChildItem -LiteralPath',
      'Select-String -LiteralPath', 'Get-Content -LiteralPath', 'src/SiriusLens.App/'])
      assert.ok(text.includes(instruction));
  }
  assert.ok(prompt('sync').includes('Do not modify files or commit'));
});

test('PowerShell discovers files and text when rg is absent', {skip:process.platform !== 'win32'}, async () => {
  const root = await mkdtemp(path.join(tmpdir(), 'dashboard-discovery-'));
  try {
    const directory = path.join(root, 'source [sample]');
    await mkdir(directory);
    await writeFile(path.join(directory, 'manual.cs'), 'per-version-manual-marker\n');
    const powershell = path.join(process.env.SystemRoot, 'System32/WindowsPowerShell/v1.0/powershell.exe');
    const output = execFileSync(powershell, ['-NoProfile', '-NonInteractive', '-Command',
      "$ErrorActionPreference='Stop'; $env:PATH=''; if (Get-Command rg -ErrorAction SilentlyContinue) { throw 'rg unexpectedly available' }; $files=Get-ChildItem -LiteralPath $env:DISCOVERY_ROOT -File; $hits=Select-String -LiteralPath $files.FullName -Pattern 'per-version-manual-marker'; if (@($hits).Count -ne 1) { throw 'fallback search failed' }; Write-Output 'fallback-ok'"],
      {encoding:'utf8', windowsHide:true, env:{...process.env, DISCOVERY_ROOT:directory}});
    assert.ok(output.includes('fallback-ok'));
  } finally { await rm(root, {recursive:true, force:true}); }
});