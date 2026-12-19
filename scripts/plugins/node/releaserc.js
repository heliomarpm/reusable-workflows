const path = require('path');
const base = require(path.resolve(__dirname, '../../shared/semantic-release/default-releaserc.json'));
const {
  resolvePkgRoot,
  discoverVersionFiles,
  buildBumpExecPlugin,
} = require(path.resolve(__dirname, '../../shared/semantic-release/version-files-helper.js'));

// Descobre dinamicamente a localização do package.json (pkgRoot)
const pkgRoot = resolvePkgRoot(process.cwd(), process.env.PROJECT_PATH || '.', 'package.json');
const pathGitAssets = pkgRoot === '.' ? '' : `${pkgRoot}/`;

// Assets a serem incluídos no commit de release
const skipVersion = process.env.SEMANTIC_RELEASE_SKIP_VERSION === 'true';
const skipChangelog = process.env.SEMANTIC_RELEASE_SKIP_CHANGELOG === 'true';
const versionFilesEnv = process.env.VERSION_FILES || '';

const extraVersionFiles = skipVersion
  ? []
  : discoverVersionFiles(process.cwd(), pkgRoot, versionFilesEnv, {
      exclude: ['package.json', 'package-lock.json', 'yarn.lock', 'pnpm-lock.yaml'],
    });

const gitAssets = [];
if (!skipChangelog) {
  gitAssets.push('CHANGELOG.md');

  if (pathGitAssets !== '') {
    gitAssets.push(`${pathGitAssets}CHANGELOG.md`);
  }
}

if (!skipVersion) {
  gitAssets.push(
    `${pathGitAssets}package.json`,
    `${pathGitAssets}package-lock.json`,
    `${pathGitAssets}yarn.lock`,
    `${pathGitAssets}pnpm-lock.yaml`
  );
  for (const vf of extraVersionFiles) {
    if (!gitAssets.includes(vf)) {
      gitAssets.push(vf);
    }
  }
}

// Clona e enriquece os plugins do base com as especificidades do Node.js
let plugins = base.plugins.map(plugin => {
  const name = Array.isArray(plugin) ? plugin[0] : plugin;
  if (name === '@semantic-release/git') {
    return [
      '@semantic-release/git',
      {
        assets: gitAssets,
        message: 'chore(release): ${nextRelease.version} [skip ci]\n\n${nextRelease.notes}'
      }
    ];
  }
  return plugin;
});

// Remove changelog plugin if skipped
if (skipChangelog) {
  plugins = plugins.filter(plugin => {
    const name = Array.isArray(plugin) ? plugin[0] : plugin;
    return name !== '@semantic-release/changelog';
  });
} else {
  const changelogTitle = process.env.CHANGELOG_TITLE || process.env.SEMANTIC_RELEASE_CHANGELOG_TITLE;
  if (changelogTitle) {
    plugins = plugins.map(plugin => {
      const name = Array.isArray(plugin) ? plugin[0] : plugin;
      if (name === '@semantic-release/changelog') {
        const opts = Array.isArray(plugin) && plugin[1] ? plugin[1] : {};
        return [
          '@semantic-release/changelog',
          {
            ...opts,
            changelogTitle: changelogTitle.replace(/\\n/g, '\n')
          }
        ];
      }
      return plugin;
    });
  }
}

// Insere o plugin npm (e opcionalmente bump-version.sh para manifestos extras) logo antes do git
if (!skipVersion) {
  const gitIndex = plugins.findIndex(p => (Array.isArray(p) ? p[0] : p) === '@semantic-release/git');
  const npmPlugin = [
    '@semantic-release/npm',
    {
      npmPublish: false,
      pkgRoot: pkgRoot
    }
  ];
  if (gitIndex !== -1) {
    plugins.splice(gitIndex, 0, npmPlugin);
  } else {
    plugins.push(npmPlugin);
  }

  if (extraVersionFiles.length > 0 || versionFilesEnv.trim() !== '') {
    const bumpScriptPath = path.resolve(__dirname, '../../shared/bump-version.sh');
    const updatedGitIndex = plugins.findIndex(p => (Array.isArray(p) ? p[0] : p) === '@semantic-release/git');
    const execPlugin = buildBumpExecPlugin(bumpScriptPath, pkgRoot, versionFilesEnv);
    if (updatedGitIndex !== -1) {
      plugins.splice(updatedGitIndex, 0, execPlugin);
    } else {
      plugins.push(execPlugin);
    }
  }
}

// Se não houver assets para commit, remove o plugin git
if (gitAssets.length === 0) {
  plugins = plugins.filter(plugin => {
    const name = Array.isArray(plugin) ? plugin[0] : plugin;
    return name !== '@semantic-release/git';
  });
}

const prereleaseIncremental = process.env.PRERELEASE_INCREMENTAL !== 'false' && process.env.PRERELEASE_STRATEGY !== 'same-tag';
const prereleaseSuffix = process.env.PRERELEASE_SUFFIX || 'rc';

const branches = base.branches.map(b => {
  if (typeof b === 'object' && b.name === 'release-*') {
    if (!prereleaseIncremental) {
      return { ...b, prerelease: false };
    }
    return { ...b, prerelease: prereleaseSuffix };
  }
  return b;
});

module.exports = {
  ...base,
  branches,
  plugins
};
