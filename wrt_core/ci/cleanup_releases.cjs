'use strict';

const fs = require('node:fs');
const path = require('node:path');

const KEEP_COUNTS = new Set([1, 2, 3, 5, 10]);
const TAG_PATTERN =
  /^(\d{2})\.(\d{2})\.(\d{2})_(\d{2})\.(\d{2})\.(\d{2})_(.+)$/;

function readSupportedModels() {
  const deconfigDir = path.join(__dirname, '..', 'deconfig');
  return new Set(
    fs
      .readdirSync(deconfigDir, { withFileTypes: true })
      .filter((file) => file.isFile() && file.name.endsWith('.config'))
      .map((file) => file.name.slice(0, -'.config'.length)),
  );
}

function parseSupportedTag(tagName, supportedModels) {
  if (typeof tagName !== 'string') {
    return null;
  }

  const match = TAG_PATTERN.exec(tagName);
  if (!match || !supportedModels.has(match[7])) {
    return null;
  }

  const [, year, month, day, hour, minute, second] = match;
  const isoTime = `20${year}-${month}-${day}T${hour}:${minute}:${second}.000Z`;
  const timestamp = Date.parse(isoTime);
  if (!Number.isFinite(timestamp) || new Date(timestamp).toISOString() !== isoTime) {
    return null;
  }

  return { model: match[7], timestamp };
}

function buildCleanupPlan(releases, supportedModels, keepCount, latestReleaseId) {
  if (!KEEP_COUNTS.has(keepCount)) {
    throw new RangeError(`Unsupported keep count: ${keepCount}`);
  }

  const grouped = new Map();

  for (const release of releases) {
    if (
      release.draft ||
      release.prerelease ||
      release.immutable ||
      !release.published_at
    ) {
      continue;
    }

    const parsed = parseSupportedTag(release.tag_name, supportedModels);
    if (!parsed) {
      continue;
    }

    const entry = { release, ...parsed };
    const entries = grouped.get(parsed.model) ?? [];
    entries.push(entry);
    grouped.set(parsed.model, entries);
  }

  const groups = [...grouped.entries()]
    .sort(([left], [right]) => left.localeCompare(right))
    .map(([model, entries]) => {
      entries.sort(
        (left, right) =>
          right.timestamp - left.timestamp ||
          right.release.id - left.release.id,
      );

      const firstByTagTime = entries.slice(0, keepCount);
      const keepIds = new Set(firstByTagTime.map((entry) => entry.release.id));
      keepIds.add(latestReleaseId);

      return {
        model,
        kept: entries.filter((entry) => keepIds.has(entry.release.id)),
        candidates: entries.filter((entry) => !keepIds.has(entry.release.id)),
      };
    });

  return {
    releasesScanned: releases.length,
    groups,
    candidates: groups.flatMap((group) => group.candidates),
  };
}

const isNotFound = (error) => error?.status === 404;

async function latestReleaseId(github, owner, repo) {
  try {
    const response = await github.rest.repos.getLatestRelease({ owner, repo });
    return response.data.id;
  } catch (error) {
    if (isNotFound(error)) {
      return null;
    }
    throw error;
  }
}

async function readTagRef(github, owner, repo, tagName) {
  const response = await github.rest.git.getRef({
    owner,
    repo,
    ref: `tags/${tagName}`,
  });
  const expectedRef = `refs/tags/${tagName}`;

  if (
    response.data.ref !== expectedRef ||
    typeof response.data.object?.sha !== 'string'
  ) {
    throw new Error(`GitHub returned an unexpected tag reference for ${tagName}`);
  }

  return response.data.object.sha;
}

function markdownReport({ dryRun, keepCount, plan, actions, failures }) {
  const mode = dryRun ? 'Preview only' : 'Deletion run';
  const actionByTag = new Map(actions.map((action) => [action.tag, action.status]));
  const rows = plan.groups.flatMap((group) => [
    ...group.kept.map((entry) => [group.model, 'KEEP', entry.release.tag_name]),
    ...group.candidates.map((entry) => [
      group.model,
      actionByTag.get(entry.release.tag_name) ?? 'BLOCKED',
      entry.release.tag_name,
    ]),
  ]);

  const lines = [
    '## WRT Release cleanup',
    '',
    `- Mode: **${mode}**`,
    `- Keep per deconfig model: **${keepCount}**`,
    `- Releases scanned: **${plan.releasesScanned}**`,
    `- Supported groups: **${plan.groups.length}**`,
    `- Verified deletion candidates: **${actions.filter((item) => item.status === 'PREVIEW DELETE' || item.status === 'DELETED').length}**`,
    `- Failures or blocked candidates: **${failures.length}**`,
    '',
    '| Model + source | Result | Tag |',
    '| --- | --- | --- |',
    ...rows.map(([model, result, tag]) => `| ${model} | ${result} | ${tag} |`),
  ];

  if (failures.length > 0) {
    lines.push('', '### Failures', '');
    for (const failure of failures) {
      lines.push(`- \`${failure.tag}\`: ${failure.reason}`);
    }
  }

  return `${lines.join('\n')}\n`;
}

async function runCleanup({ github, core, owner, repo, keepCount, dryRun }) {
  if (typeof dryRun !== 'boolean') {
    throw new TypeError('dryRun must be a boolean');
  }

  const releases = await github.paginate(github.rest.repos.listReleases, {
    owner,
    repo,
    per_page: 100,
  });
  const latestId = await latestReleaseId(github, owner, repo);
  const plan = buildCleanupPlan(
    releases,
    readSupportedModels(),
    keepCount,
    latestId,
  );
  const verifiedCandidates = [];
  const failures = [];
  const actions = [];

  for (const candidate of plan.candidates) {
    const tag = candidate.release.tag_name;
    try {
      const sha = await readTagRef(github, owner, repo, tag);
      verifiedCandidates.push({ ...candidate, tagSha: sha });
    } catch (error) {
      if (!isNotFound(error)) {
        throw error;
      }
      failures.push({ tag, reason: 'matching Git tag was not found' });
      actions.push({ tag, status: 'BLOCKED' });
    }
  }

  if (dryRun) {
    for (const candidate of verifiedCandidates) {
      actions.push({
        tag: candidate.release.tag_name,
        status: 'PREVIEW DELETE',
      });
    }
  } else {
    for (const candidate of verifiedCandidates) {
      const releaseId = candidate.release.id;
      const tag = candidate.release.tag_name;
      const currentLatestId = await latestReleaseId(github, owner, repo);
      if (releaseId === currentLatestId) {
        failures.push({ tag, reason: 'release became the repository latest' });
        actions.push({ tag, status: 'BLOCKED' });
        continue;
      }

      let currentRelease;
      let currentTagSha;
      try {
        currentRelease = await github.rest.repos.getRelease({
          owner,
          repo,
          release_id: releaseId,
        });
        currentTagSha = await readTagRef(github, owner, repo, tag);
      } catch (error) {
        if (!isNotFound(error)) {
          throw error;
        }
        failures.push({ tag, reason: 'release or Git tag disappeared after planning' });
        actions.push({ tag, status: 'BLOCKED' });
        continue;
      }

      if (
        currentRelease.data.tag_name !== tag ||
        currentRelease.data.draft ||
        currentRelease.data.prerelease ||
        !currentRelease.data.published_at ||
        currentRelease.data.immutable ||
        currentTagSha !== candidate.tagSha
      ) {
        failures.push({ tag, reason: 'release or tag changed after planning' });
        actions.push({ tag, status: 'BLOCKED' });
        continue;
      }

      try {
        await github.rest.repos.deleteRelease({ owner, repo, release_id: releaseId });
      } catch (error) {
        const reason = error instanceof Error ? error.message : String(error);
        failures.push({ tag, reason: `release deletion failed: ${reason}` });
        actions.push({ tag, status: 'RELEASE DELETE FAILED' });
        continue;
      }

      try {
        await github.rest.git.deleteRef({ owner, repo, ref: `tags/${tag}` });
        actions.push({ tag, status: 'DELETED' });
      } catch (error) {
        const reason = error instanceof Error ? error.message : String(error);
        failures.push({ tag, reason: `release deleted, tag deletion failed: ${reason}` });
        actions.push({ tag, status: 'TAG DELETE FAILED' });
      }
    }
  }

  const report = markdownReport({ dryRun, keepCount, plan, actions, failures });
  core.info(report);
  if (process.env.GITHUB_STEP_SUMMARY) {
    fs.appendFileSync(process.env.GITHUB_STEP_SUMMARY, report);
  }
  if (failures.length > 0) {
    core.setFailed(`Release cleanup had ${failures.length} blocked or failed item(s).`);
  }

  return { plan, actions, failures, report };
}

module.exports = {
  buildCleanupPlan,
  readSupportedModels,
  runCleanup,
};
