const fs = require('fs');
const path = require('path');

const IGNORED_DIRS = new Set(['node_modules', 'vendor', '.git', '__reusable_actions__']);
const AUTO_EXACT_FILES = [
  'package.json',
  'composer.json',
  'pyproject.toml',
  'project.toml',
  'Cargo.toml',
  'pubspec.yaml',
  'pubspec.yml',
  'Directory.Build.props',
  'pom.xml',
  'build.gradle',
  'build.gradle.kts',
  'Chart.yaml',
  'deno.json',
  'deno.jsonc',
  'jsr.json',
  'setup.cfg',
  'VERSION',
];

function toPosix(p) {
  return p.replace(/\\/g, '/');
}

function normalizeRel(p) {
  const cleaned = toPosix(p || '.').replace(/^\.\//, '').replace(/\/+$/, '');
  return cleaned || '.';
}

function resolvePkgRoot(cwd, rawProjectPath, probeFile) {
  let rawPath = rawProjectPath || '.';
  if (path.isAbsolute(rawPath) && rawPath.startsWith(cwd)) {
    rawPath = path.relative(cwd, rawPath) || '.';
  }
  let pkgRoot = normalizeRel(rawPath);

  if (probeFile && !fs.existsSync(path.resolve(cwd, pkgRoot, probeFile))) {
    if (fs.existsSync(path.resolve(cwd, probeFile))) {
      pkgRoot = '.';
    } else if (fs.existsSync(path.resolve(cwd, 'app', probeFile))) {
      pkgRoot = 'app';
    } else {
      try {
        const entries = fs.readdirSync(cwd, { withFileTypes: true });
        for (const entry of entries) {
          if (entry.isDirectory() && !entry.name.startsWith('.') && !IGNORED_DIRS.has(entry.name)) {
            if (fs.existsSync(path.resolve(cwd, entry.name, probeFile))) {
              pkgRoot = entry.name;
              break;
            }
          }
        }
      } catch (_) {
        // Ignore directory read errors
      }
    }
  }

  return pkgRoot;
}

function hasCsprojVersionTag(filePath) {
  try {
    const content = fs.readFileSync(filePath, 'utf8');
    return /<(?:Package)?Version>[^<]*<\/(?:Package)?Version>/.test(content);
  } catch (_) {
    return false;
  }
}

function joinAsset(pkgRoot, relFile) {
  const cleanRel = normalizeRel(relFile);
  if (pkgRoot === '.' || !pkgRoot) {
    return cleanRel;
  }
  return toPosix(`${pkgRoot}/${cleanRel}`);
}

function expandSimpleGlob(baseDir, pattern) {
  const normPattern = toPosix(pattern).replace(/^\.\//, '');
  const regexStr =
    '^' +
    normPattern
      .replace(/[.+^${}()|[\]\\]/g, '\\$&')
      .replace(/\*\*/g, '.*')
      .replace(/\*/g, '[^/]*')
      .replace(/\?/g, '[^/]') +
    '$';
  const regex = new RegExp(regexStr);
  const results = [];

  function walk(dir, relPrefix) {
    let entries;
    try {
      entries = fs.readdirSync(dir, { withFileTypes: true });
    } catch (_) {
      return;
    }
    for (const entry of entries) {
      if (IGNORED_DIRS.has(entry.name)) continue;
      const fullPath = path.join(dir, entry.name);
      const relPath = relPrefix ? `${relPrefix}/${entry.name}` : entry.name;
      if (entry.isDirectory()) {
        if (normPattern.includes('/')) {
          walk(fullPath, relPath);
        }
      } else if (entry.isFile() && regex.test(relPath)) {
        results.push(relPath);
      }
    }
  }

  walk(baseDir, '');
  return results.sort();
}

function discoverVersionFiles(cwd, pkgRoot, versionFilesEnv, options = {}) {
  const exclude = new Set((options.exclude || []).map(f => normalizeRel(f)));
  const baseDir = path.resolve(cwd, pkgRoot || '.');
  const found = [];
  const seen = new Set();

  function add(relToPkg) {
    const cleanRel = normalizeRel(relToPkg);
    if (exclude.has(cleanRel) || exclude.has(path.posix.basename(cleanRel))) {
      return;
    }
    const assetPath = joinAsset(pkgRoot, cleanRel);
    if (!seen.has(assetPath)) {
      seen.add(assetPath);
      found.push(assetPath);
    }
  }

  const rawCsv = (versionFilesEnv || '').trim();
  if (rawCsv) {
    for (const rawItem of rawCsv.split(',')) {
      const item = rawItem.trim();
      if (!item) continue;
      if (item.includes('*') || item.includes('?')) {
        for (const matched of expandSimpleGlob(baseDir, item)) {
          add(matched);
        }
      } else {
        const abs = path.resolve(baseDir, item);
        if (fs.existsSync(abs) && fs.statSync(abs).isFile()) {
          add(item);
          if (path.posix.basename(toPosix(item)) === 'package.json') {
            const lockRel = path.posix.join(path.posix.dirname(toPosix(item)), 'package-lock.json');
            const lockAbs = path.resolve(baseDir, lockRel);
            if (fs.existsSync(lockAbs) && fs.statSync(lockAbs).isFile()) {
              add(lockRel);
            }
          }
        }
      }
    }
    return found;
  }

  if (!fs.existsSync(baseDir)) {
    return found;
  }

  for (const name of AUTO_EXACT_FILES) {
    const fullPath = path.join(baseDir, name);
    if (!fs.existsSync(fullPath) || !fs.statSync(fullPath).isFile()) continue;
    if (name === 'Directory.Build.props' && !hasCsprojVersionTag(fullPath)) continue;
    add(name);
    if (name === 'package.json') {
      const lockPath = path.join(baseDir, 'package-lock.json');
      if (fs.existsSync(lockPath) && fs.statSync(lockPath).isFile()) {
        add('package-lock.json');
      }
    }
  }

  try {
    const entries = fs.readdirSync(baseDir, { withFileTypes: true }).sort((a, b) => a.name.localeCompare(b.name));
    for (const entry of entries) {
      if (IGNORED_DIRS.has(entry.name)) continue;
      if (entry.isFile() && entry.name.endsWith('.csproj')) {
        const fullPath = path.join(baseDir, entry.name);
        if (hasCsprojVersionTag(fullPath)) {
          add(entry.name);
        }
      }
    }
  } catch (_) {
    // Ignore directory read errors
  }

  return found;
}

function buildBumpExecPlugin(bumpScriptPath, pkgRoot, versionFilesEnv) {
  const posixScript = toPosix(bumpScriptPath);
  const posixRoot = normalizeRel(pkgRoot || '.');
  let cmd = `bash "${posixScript}" --version "\${nextRelease.version}" --project-path "${posixRoot}"`;
  const trimmedFiles = (versionFilesEnv || '').trim();
  if (trimmedFiles) {
    cmd += ` --version-files "${trimmedFiles}"`;
  }
  return [
    '@semantic-release/exec',
    {
      prepareCmd: cmd,
    },
  ];
}

module.exports = {
  toPosix,
  normalizeRel,
  resolvePkgRoot,
  discoverVersionFiles,
  buildBumpExecPlugin,
};
