// Run with: node --test test/web/framecast_media_test.mjs
// Loads the real web engine with small browser stand-ins and in-memory storage.
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import vm from 'node:vm';

const source = readFileSync(new URL('../../web/framecast_media.js', import.meta.url), 'utf8');
const sleep = ms => new Promise(resolve => setTimeout(resolve, ms));
const plain = value => JSON.parse(JSON.stringify(value));

function element() {
  return { readyState: 4, duration: 60, currentTime: 0, videoWidth: 1280, videoHeight: 720,
    addEventListener() {}, removeEventListener() {}, play: async () => {}, pause() {}, remove() {} };
}

const layer = (x, y, width, height, fill) => ({ x, y, width, height, fill, radius: 32, shape: 'rounded', visible: true });
const layout = () => ({ width: 1920, height: 1080, color: '0D1721',
  screen: layer(6, 8, 1632, 1064, false), camera: layer(1646, 810, 262, 262, true) });

// `media` is keyed by the name or kind readMediaBlob() receives.
function engine(projects, media) {
  const listeners = {};
  const db = new Map(projects.map(p => [p.id, structuredClone(p)]));
  const state = { saves: 0, failSaves: false, media, listeners, visibility: 'visible' };
  const on = (name, fn) => (listeners[name] ??= []).push(fn);
  const context = vm.createContext({
    console, crypto, structuredClone, TextEncoder, Blob, performance, setTimeout, clearTimeout, setInterval, clearInterval,
    URL: { createObjectURL: () => 'blob:x', revokeObjectURL() {} },
    navigator: {}, window: { addEventListener: on },
    document: { addEventListener: on, createElement: element, get visibilityState() { return state.visibility; } },
    RECeditStorage: {
      defaultTutorialLayout: layout,
      getProject: async id => structuredClone(db.get(id)),
      saveProject: async project => {
        if (state.failSaves) throw new Error('Disk full');
        state.saves++;
        db.set(project.id, structuredClone(project));
      },
      readMediaBlob: async (id, key, meta) =>
        media[key] || (meta?.storage === 'opfs' && media[meta.fileName]) || null,
      saveMediaBlob: async (id, key, blob) => { media[key] = blob; return { storage: 'opfs', fileName: key }; },
    },
  });
  vm.runInContext(source, context);
  return { framecast: context.framecast, db, state };
}

const id = '11111111-1111-4111-8111-111111111111';
const webm = () => new Blob(['x'], { type: 'video/webm' });
function recording(kinds, { storage = 'opfs', ...extra } = {}) {
  const sources = kinds.map((kind, i) => ({ id: id + '-' + kind, kind, 
    fileName: kind === 'composite' ? 'composite.webm' : `Takes/${id}/${kind}.webm`,
    storage, offsetMs: i * 20, durationMs: 9000, width: 1280, height: 720 }));
  return { id, name: 'Recording 1', version: 2, created: 1, modified: 1, duration: 9000, width: 1920, height: 1080,
    fps: 30, channels: kinds.includes('microphone') ? 1 : 0, flattened: !(kinds.includes('screen') && kinds.includes('camera')),
    status: 'ready', sources, initialLayout: layout(), edit: { ranges: [[0, 9000]], volume: 1, muted: false, layout: layout() }, ...extra };
}
const opfs = project => Object.fromEntries(project.sources.map(s => [s.fileName, webm()]));

test('a Home recording keeps its take, with cuts, in assets and on the timeline', async () => {
  const project = recording(['screen', 'camera', 'microphone']);
  project.edit.ranges = [[0, 3000], [5000, 9000]];
  const { framecast, db } = engine([project], opfs(project));
  const opened = JSON.parse(await framecast.openProject(id)).project;

  assert.deepEqual(opened.assets.map(a => [a.label, a.kind, a.folderId]),
    [['Screen', 'screen_camera', id], ['Webcam', 'camera_only', id]]);
  assert.equal(opened.assetFolders[0].name, 'Recording 1');
  assert.deepEqual(opened.clips.map(c => [c.track, c.sourceStartMs, c.sourceEndMs, c.timelineStartMs, c.timelineEndMs]), [
    ['screen', 0, 3000, 0, 3000], ['camera', 0, 3000, 0, 3000], ['audio', 0, 3000, 0, 3000],
    ['screen', 5000, 9000, 3000, 7000], ['camera', 5000, 9000, 3000, 7000], ['audio', 5000, 9000, 3000, 7000],
  ]);
  assert.equal(opened.clips[1].layerOverride.width, 262);
  assert.equal(opened.groups.length, 2);
  assert.equal(opened.assets[0].tracks.audio.offsetSec, 0.04);
  assert.deepEqual(plain(opened.sources), plain(project.sources), 'source records are untouched');
  assert.equal(db.get(id).clips.length, 6, 'the conversion is stored');

  // Reopening must not add the take twice, even after its clips are removed.
  const stored = db.get(id);
  stored.clips = []; stored.edit.clips = [];
  const again = JSON.parse(await framecast.openProject(id)).project;
  assert.equal(again.assets.length, 2);
  assert.equal(again.clips.length, 0);
});

test('a camera-only recording fills the canvas and stays editable', async () => {
  const project = recording(['camera', 'microphone']);
  const { framecast } = engine([project], opfs(project));
  const opened = JSON.parse(await framecast.openProject(id)).project;
  assert.equal(opened.flattened, false);
  assert.deepEqual(opened.clips.map(c => c.track), ['camera', 'audio']);
  const { x, y, width, height } = opened.clips[0].layerOverride;
  assert.deepEqual([x, y, width, height], [0, 0, 1920, 1080]);
});

test('a recording held in IndexedDB becomes readable by file name', async () => {
  const project = recording(['screen'], { storage: 'indexeddb' });
  const media = { screen: webm() };
  const { framecast } = engine([project], media);
  await framecast.openProject(id);
  assert.ok(media[project.sources[0].fileName]);
});

test('an imported movie stays flattened', async () => {
  const project = recording(['composite'], { channels: 1 });
  const { framecast } = engine([project], opfs(project));
  const opened = JSON.parse(await framecast.openProject(id)).project;
  assert.equal(opened.flattened, true);
  assert.deepEqual(opened.clips.map(c => [c.track, c.muted]), [['main', false]]);
  assert.equal(opened.assets[0].kind, 'flattened_legacy');
});

test('a take lost by an older build returns to Assets without changing the timeline', async () => {
  const other = '33333333-3333-4333-8333-333333333333';
  const project = recording(['screen', 'camera']);
  project.assets = [{ id: other, kind: 'screen_only', label: 'Take 2', relativeMediaPath: 'Media/two.webm',
    webTrackFiles: { screen: 'two.webm' }, tracks: {}, channels: 0, mediaDurationMs: 5000 }];
  project.clips = [{ id: '44444444-4444-4444-8444-444444444444', assetId: other, track: 'screen',
    sourceStartMs: 0, sourceEndMs: 5000, timelineStartMs: 0, timelineEndMs: 5000 }];
  const { framecast } = engine([project], { ...opfs(project), 'two.webm': webm() });
  const opened = JSON.parse(await framecast.openProject(id)).project;
  assert.deepEqual(opened.assets.map(a => a.label), ['Screen', 'Webcam', 'Take 2']);
  assert.deepEqual(opened.clips, plain(project.clips));
});

async function openEdited() {
  const project = recording(['screen']);
  const run = engine([project], opfs(project));
  const opened = JSON.parse(await run.framecast.openProject(id)).project;
  run.state.saves = 0;
  run.edit = (volume, revision) => run.framecast.updateEdit(id, JSON.stringify({ ...opened.edit, volume }), revision);
  run.status = () => JSON.parse(run.framecast.editorStatus());
  return run;
}

test('edits save themselves once after a short pause', async () => {
  const { edit, status, state, db } = await openEdited();
  await edit(0.8, 1);
  await edit(0.6, 2);
  await edit(0.4, 3);
  assert.equal(status().saved, 0);
  await sleep(600);
  assert.equal(state.saves, 1);
  assert.equal(status().saved, 3);
  assert.equal(db.get(id).edit.volume, 0.4);
});

test('a failed autosave is reported and the next edit retries', async () => {
  const { edit, status, state, db } = await openEdited();
  state.failSaves = true;
  await edit(0.5, 1);
  await sleep(600);
  assert.equal(status().saved, 0);
  assert.equal(status().saveError, 'Disk full');
  state.failSaves = false;
  await edit(0.3, 2);
  await sleep(600);
  assert.equal(status().saved, 2);
  assert.equal(status().saveError, '');
  assert.equal(db.get(id).edit.volume, 0.3);
});

test('hiding, leaving or closing the page saves without waiting', async () => {
  for (const leave of ['hide', 'unload', 'close']) {
    const { edit, state, db, framecast } = await openEdited();
    await edit(0.2, 1);
    if (leave === 'hide') {
      state.visibility = 'hidden';
      state.listeners.visibilitychange.forEach(fn => fn());
    } else if (leave === 'unload') {
      let warned = false;
      state.listeners.beforeunload.forEach(fn => fn({ preventDefault() { warned = true; } }));
      assert.ok(warned);
    } else {
      await framecast.closeProject();
    }
    await sleep(20);
    assert.equal(db.get(id).edit.volume, 0.2, leave);
  }
});

test('removing every clip leaves an empty timeline', async () => {
  const { framecast, status } = await openEdited();
  const empty = { ranges: [[0, 9000]], layout: layout(), volume: 1, assets: [], clips: [], groups: [] };
  await framecast.updateEdit(id, JSON.stringify(empty), 1);
  await framecast.editorCommand('seek', 5000);
  assert.equal(status().position, 0);
  await framecast.closeProject();
  const reopened = JSON.parse(await framecast.openProject(id)).project;
  assert.deepEqual([reopened.assets.length, reopened.clips.length, reopened.duration], [0, 0, 0]);
});

test('renaming an open project survives the next autosave', async () => {
  const { edit, framecast, db } = await openEdited();
  await framecast.manage(id, 'rename', 'New name');
  await edit(0.1, 1);
  await sleep(600);
  assert.equal(db.get(id).name, 'New name');
});
