const path = require('path');
const base = require(path.resolve(__dirname, 'default-releaserc.json'));
const {
  resolvePkgRoot,
  discoverVersionFiles,
  buildBumpExecPlugin,
} = require(path.resolve(__dirname, 'version-files-helper.js'));

const pkgRoot = resolvePkgRoot(process.cwd(), process.env.PROJECT_PATH || '.', null);
const pathGitAssets = pkgRoot === '.' ? '' : `${pkgRoot}/`;

const skipVersion = process.env.SEMANTIC_RELEASE_SKIP_VERSION === 'true';
const skipChangelog = process.env.SEMANTIC_RELEASE_SKIP_CHANGELOG === 'true' || process.env.SKIP_CHANGELOG === 'true';
const versionFilesEnv = process.env.VERSION_FILES || '';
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

const detectedVersionFiles = skipVersion
  ? []
  : discoverVersionFiles(process.cwd(), pkgRoot, versionFilesEnv);

const gitAssets = [];
if (!skipChangelog) {
  gitAssets.push('CHANGELOG.md');
  if (pathGitAssets !== '') {
    gitAssets.push(`${pathGitAssets}CHANGELOG.md`);
  }
}
for (const vf of detectedVersionFiles) {
  if (!gitAssets.includes(vf)) {
    gitAssets.push(vf);
  }
}

let plugins = base.plugins.map(plugin => {
  const name = Array.isArray(plugin) ? plugin[0] : plugin;
  if (name === '@semantic-release/git') {
    return [
      '@semantic-release/git',
      {
        assets: gitAssets,
        message: 'chore(release): ${nextRelease.version} [skip ci]\n\n${nextRelease.notes}',
      },
    ];
  }
  return plugin;
});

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
            changelogTitle: changelogTitle.replace(/\\n/g, '\n'),
          },
        ];
      }
      return plugin;
    });
  }
}

if (!skipVersion && (detectedVersionFiles.length > 0 || versionFilesEnv.trim() !== '')) {
  const bumpScriptPath = path.resolve(__dirname, '../bump-version.sh');
  const gitIndex = plugins.findIndex(p => (Array.isArray(p) ? p[0] : p) === '@semantic-release/git');
  const execPlugin = buildBumpExecPlugin(bumpScriptPath, pkgRoot, versionFilesEnv);
  if (gitIndex !== -1) {
    plugins.splice(gitIndex, 0, execPlugin);
  } else {
    plugins.push(execPlugin);
  }
}

if (gitAssets.length === 0) {
  plugins = plugins.filter(plugin => {
    const name = Array.isArray(plugin) ? plugin[0] : plugin;
    return name !== '@semantic-release/git';
  });
}

module.exports = {
  ...base,
  branches,
  plugins,
};
