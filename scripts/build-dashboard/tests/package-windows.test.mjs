import test from 'node:test';
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';

test('Windows PowerShell packaging loads hashing and signature commands without module autoloading', {
  skip: process.platform !== 'win32',
}, () => {
  const output = execFileSync('powershell.exe', ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-Command', `
    $ErrorActionPreference = 'Stop'
    Import-Module Microsoft.PowerShell.Management
    Import-Module Microsoft.PowerShell.Utility -Cmdlet '*'
    $PSModuleAutoLoadingPreference = 'None'
    if (Get-Command Get-FileHash -ErrorAction SilentlyContinue) { throw 'Expected Get-FileHash to be unavailable.' }
    & ./package.test.ps1
  `], { cwd: fileURLToPath(new URL('.', import.meta.url)), windowsHide: true, encoding: 'utf8' });
  assert.match(output, /PASS: ZIP root/);
});
