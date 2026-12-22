import { createHash } from 'node:crypto';
import { execFileSync } from 'node:child_process';
import { existsSync, lstatSync, readFileSync, readdirSync } from 'node:fs';
import { basename, join, resolve } from 'node:path';
import { pathToFileURL } from 'node:url';

const hash = data => createHash('sha256').update(data).digest('hex');
const digest = value => hash(JSON.stringify(value));
const json = file => JSON.parse(readFileSync(file, 'utf8').replace(/^\uFEFF/, ''));
const modules = {
  Infrastructure: ['Core'], Algorithms: [], 'Algorithms.Native': ['Algorithms']
};

function tree(dir, filter = () => true, prefix = '') {
  const files = [];
  for (const name of readdirSync(dir).sort()) {
    if (!filter(name)) continue;
    const path = join(dir, name);
    const stat = lstatSync(path);
    if (stat.isSymbolicLink()) throw new Error('Unsupported linked input');
    if (stat.isDirectory()) files.push(...tree(path, filter, prefix + name + '/'));
    else files.push([prefix + name, hash(readFileSync(path))]);
  }
  return files;
}

function projectKey(root, name, dependencies, runtime) {
  const dir = join(root, 'src', 'SiriusLens.' + name);
  const assets = json(join(dir, 'obj/project.assets.json'));
  const expected = dependencies.map(dep => '../SiriusLens.' + dep + '/SiriusLens.' + dep + '.csproj');
  const projects = [];
  const packages = [];
  for (const id of Object.keys(assets.libraries).sort()) {
    const lib = assets.libraries[id];
    if (lib.type === 'project') projects.push(lib.path.replaceAll('\\', '/'));
    else if (lib.type === 'package' && lib.sha512) {
      // Include the version actually selected by the host as well as the compile-time package.
      packages.push([id, lib.sha512, runtime.get(id.split('/')[0].toLowerCase())]);
    } else throw new Error('Unknown dependency');
  }
  if (digest(projects.sort()) !== digest(expected.sort())) throw new Error('Unexpected project dependency');
  const project = readFileSync(join(dir, 'SiriusLens.' + name + '.csproj'), 'utf8');
  if (/<Import\b|<(?:Compile|Reference|Analyzer|AdditionalFiles|EmbeddedResource)\b[^>]*\bInclude\s*=/i.test(project)) {
    throw new Error('Untracked external build inputs');
  }
  return digest([tree(dir, n => !/^(bin|obj)$/i.test(n)), packages, assets.targets]);
}

function sharedSettings(root) {
  const shared = ['.', 'src'].map(dir => readdirSync(join(root, dir)).sort()
    .filter(n => /^(global\.json|nuget\.config|\.editorconfig|.*\.(props|targets|rsp))$/i.test(n))
    .map(n => [n, hash(readFileSync(join(root, dir, n)))]));
  return [shared, ...['scripts/publish-protected.ps1', 'scripts/protection/BuildWarnings.ps1']
    .map(file => hash(readFileSync(join(root, file))))];
}

// Restore and tests rewrite obj between checks. Compare the actual editable inputs separately.
export function sourceSnapshot(root) {
  return digest([sharedSettings(root), hash(readFileSync(join(root, 'scripts/protection/obfuscar.xml'))),
    ...['Core', ...Object.keys(modules)].map(name =>
      tree(join(root, 'src', 'SiriusLens.' + name), n => !/^(bin|obj)$/i.test(n)))]);
}

export function moduleInputs(root, stage, tools) {
  const common = digest(['lens-modules-v1', sharedSettings(root), tools.common]);
  const runtime = new Map(Object.entries(json(join(stage, 'SiriusLens.App.deps.json')).libraries)
    .filter(([, lib]) => lib.type === 'package')
    .map(([id, lib]) => [id.split('/')[0].toLowerCase(), [id, lib.sha512]]));
  const result = {};
  for (const [name, refs] of Object.entries(modules)) {
    const dll = 'SiriusLens.' + name + '.dll';
    try {
      const tool = name === 'Algorithms'
        ? [tools.obfuscator, hash(readFileSync(join(root, 'scripts/protection/obfuscar.xml')))]
        : name === 'Algorithms.Native' ? tools.native : 'managed';
      if (!tool || (name === 'Algorithms' && !tools.obfuscator)) throw new Error('Missing tool');
      result[dll] = digest([name, common, tool, projectKey(root, name, refs, runtime),
        ...refs.map(dep => projectKey(root, dep, [], runtime))]);
    } catch {
      // Unknown project edges or unresolved restore metadata must never authorize reuse.
      result[dll] = null;
    }
  }
  return result;
}

function nativeTools() {
  const vswhere = join(process.env['ProgramFiles(x86)'], 'Microsoft Visual Studio/Installer/vswhere.exe');
  const vs = execFileSync(vswhere, ['-latest', '-products', '*', '-requires',
    'Microsoft.VisualStudio.Component.VC.Tools.x86.x64', '-property', 'installationPath'],
  { encoding: 'utf8' }).trim();
  const version = readFileSync(join(vs, 'VC/Auxiliary/Build/Microsoft.VCToolsVersion.default.txt'), 'utf8').trim();
  const linker = join(vs, 'VC/Tools/MSVC', version, 'bin/Hostx64/x64/link.exe');
  const kits = join(process.env['ProgramFiles(x86)'], 'Windows Kits/10/Lib');
  return [version, hash(readFileSync(linker)), readdirSync(kits).sort()];
}

if (process.argv[1] && import.meta.url === pathToFileURL(resolve(process.argv[1])).href) {
  const [root, stage, toolDir] = process.argv.slice(2);
  if (stage === '--snapshot') {
    console.log(sourceSnapshot(root));
    process.exit(0);
  }
  const dotnet = arg => execFileSync('dotnet', [arg], { cwd: root, encoding: 'utf8' }).trim();
  const env = ['Configuration', 'Platform', 'DefineConstants', 'LangVersion', 'Optimize',
    'DebugType', 'DebugSymbols', 'RuntimeIdentifier', 'TargetFramework', 'PlatformTarget',
    'ContinuousIntegrationBuild', 'Deterministic', 'MSBuildSDKsPath', 'DOTNET_ROOT',
    'VCToolsInstallDir', 'WindowsSDKVersion', 'LINK', 'LIB', 'CL'];
  const tools = {
    common: [dotnet('--version'), dotnet('--list-runtimes').split(/\r?\n/).filter(x => / 8\.0\./.test(x)),
      env.map(key => process.env[key])],
    obfuscator: [basename(toolDir), tree(toolDir)],
    native: null
  };
  try { tools.native = nativeTools(); } catch { /* sign Native with a fresh build */ }
  console.log(JSON.stringify(moduleInputs(root, stage, tools)));
}
