import { expect, test } from 'bun:test';
import cleanup from '../wrt_core/ci/cleanup_releases.cjs';

const { buildCleanupPlan, readSupportedModels, runCleanup } = cleanup;

function release(id, tagName, changes = {}) {
  return {
    id,
    tag_name: tagName,
    draft: false,
    prerelease: false,
    immutable: false,
    published_at: '2027-01-01T00:00:00Z',
    ...changes,
  };
}

function fakeGitHub(
  releases,
  latestId,
  failingReleaseId = null,
  missingTags = new Set(),
) {
  const events = [];
  const releasesById = new Map(releases.map((item) => [item.id, item]));
  const github = {
    paginate: async () => releases,
    rest: {
      repos: {
        listReleases: () => undefined,
        getLatestRelease: async () => ({
          data: releasesById.get(latestId),
        }),
        getRelease: async ({ release_id }) => ({
          data: releasesById.get(release_id),
        }),
        deleteRelease: async ({ release_id }) => {
          events.push(`release:${release_id}`);
          if (release_id === failingReleaseId) {
            const error = new Error('simulated release deletion failure');
            error.status = 500;
            throw error;
          }
        },
      },
      git: {
        getRef: async ({ ref }) => {
          const tagName = ref.slice('tags/'.length);
          const item = releases.find((entry) => entry.tag_name === tagName);
          if (!item || missingTags.has(tagName)) {
            const error = new Error('tag not found');
            error.status = 404;
            throw error;
          }
          return {
            data: {
              ref: `refs/${ref}`,
              object: { sha: `sha-${item.id}` },
            },
          };
        },
        deleteRef: async ({ ref }) => {
          events.push(`tag:${ref.slice('tags/'.length)}`);
        },
      },
    },
  };

  return { github, events };
}

function fakeCore() {
  return {
    messages: [],
    failure: null,
    info(message) {
      this.messages.push(message);
    },
    setFailed(message) {
      this.failure = message;
    },
  };
}

test('groups by complete deconfig name and sorts by Tag time for any source suffix', () => {
  const models = readSupportedModels();
  const model = [...models].find((name) => name.endsWith('_zwrt'));
  expect(model).toBeTruthy();

  const plan = buildCleanupPlan(
    [
      release(1, `27.01.01_10.00.00_${model}`, {
        published_at: '2026-01-01T00:00:00Z',
      }),
      release(2, `26.12.31_23.59.59_${model}`, {
        published_at: '2027-01-02T00:00:00Z',
      }),
      release(3, '27.01.01_09.00.00_not_in_deconfig_other'),
      release(4, `27.02.30_09.00.00_${model}`),
    ],
    models,
    1,
    null,
  );

  expect(plan.groups.map((group) => group.model)).toEqual([model]);
  expect(plan.groups[0].kept.map((item) => item.release.id)).toEqual([1]);
  expect(plan.candidates.map((item) => item.release.id)).toEqual([2]);
});

test('keeps the repository latest release in addition to the Tag-time limit', () => {
  const model = [...readSupportedModels()][0];
  const plan = buildCleanupPlan(
    [
      release(1, `27.01.03_10.00.00_${model}`),
      release(2, `27.01.02_10.00.00_${model}`),
      release(3, `26.12.31_10.00.00_${model}`),
      release(4, `27.01.04_10.00.00_${model}`, { draft: true }),
      release(5, `27.01.05_10.00.00_${model}`, { prerelease: true }),
      release(6, `27.01.06_10.00.00_${model}`, { immutable: true }),
    ],
    readSupportedModels(),
    1,
    3,
  );

  expect(plan.groups[0].kept.map((item) => item.release.id)).toEqual([1, 3]);
  expect(plan.candidates.map((item) => item.release.id)).toEqual([2]);
});

test('previews candidates without sending release or tag delete requests', async () => {
  const model = [...readSupportedModels()][0];
  const releases = [
    release(1, `27.01.02_10.00.00_${model}`),
    release(2, `27.01.01_10.00.00_${model}`),
  ];
  const { github, events } = fakeGitHub(releases, 1);
  const core = fakeCore();

  const result = await runCleanup({
    github,
    core,
    owner: 'owner',
    repo: 'repo',
    keepCount: 1,
    dryRun: true,
  });

  expect(events).toEqual([]);
  expect(result.actions).toEqual([
    {
      tag: releases[1].tag_name,
      status: 'PREVIEW DELETE',
    },
  ]);
  expect(core.messages[0]).toContain('Preview only');
});

test('deletes each Release before its matching Tag', async () => {
  const model = [...readSupportedModels()][0];
  const releases = [
    release(1, `27.01.03_10.00.00_${model}`),
    release(2, `27.01.02_10.00.00_${model}`),
    release(3, `27.01.01_10.00.00_${model}`),
  ];
  const { github, events } = fakeGitHub(releases, 1);
  const core = fakeCore();

  await runCleanup({
    github,
    core,
    owner: 'owner',
    repo: 'repo',
    keepCount: 1,
    dryRun: false,
  });

  expect(events).toEqual([
    'release:2',
    `tag:${releases[1].tag_name}`,
    'release:3',
    `tag:${releases[2].tag_name}`,
  ]);
  expect(core.failure).toBeNull();
});

test('does not delete a Tag when its Release deletion fails', async () => {
  const model = [...readSupportedModels()][0];
  const releases = [
    release(1, `27.01.02_10.00.00_${model}`),
    release(2, `27.01.01_10.00.00_${model}`),
  ];
  const { github, events } = fakeGitHub(releases, 1, 2);
  const core = fakeCore();

  await runCleanup({
    github,
    core,
    owner: 'owner',
    repo: 'repo',
    keepCount: 1,
    dryRun: false,
  });

  expect(events).toEqual(['release:2']);
  expect(core.failure).toContain('1 blocked or failed item');
});

test('keeps the Release when its matching Tag is already missing', async () => {
  const model = [...readSupportedModels()][0];
  const releases = [
    release(1, `27.01.02_10.00.00_${model}`),
    release(2, `27.01.01_10.00.00_${model}`),
  ];
  const missingTags = new Set([releases[1].tag_name]);
  const { github, events } = fakeGitHub(releases, 1, null, missingTags);
  const core = fakeCore();

  const result = await runCleanup({
    github,
    core,
    owner: 'owner',
    repo: 'repo',
    keepCount: 1,
    dryRun: false,
  });

  expect(events).toEqual([]);
  expect(result.failures).toEqual([
    {
      tag: releases[1].tag_name,
      reason: 'matching Git tag was not found',
    },
  ]);
  expect(result.actions).toEqual([
    {
      tag: releases[1].tag_name,
      status: 'BLOCKED',
    },
  ]);
  expect(core.failure).toContain('1 blocked or failed item');
});
