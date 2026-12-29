// Run with: node --test test/web/tracks_test.mjs
// Timeline tracks (schema v3): stacking, sound, migration and saving on the web.
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import vm from 'node:vm';
import { element, engine, id, layout, opfs, plain, recording, sleep, webm } from './harness.mjs';

const fixture = name => JSON.parse(readFileSync(new URL(`../fixtures/${name}.json`, import.meta.url), 'utf8')).cases;
const uuid = n => '00000000-0000-4000-8000-' + String(n).padStart(12, '0');

// A project whose clips each read their own asset, so drawn and heard media name the clip.
function project(clips, tracks, extra = {}) {
  const own = clips.map(c => ({ ...c, assetId: 'asset-' + c.id }));
  const assets = own.map(c => ({ id: c.assetId, kind: 'imported_video', label: c.id, relativeMediaPath: 'Media/Assets/' + c.id,
    tracks: {}, channels: 1, width: 1280, height: 720, mediaDurationMs: 60000 }));
  return { id, name: 'P', version: 3, created: 1, modified: 1, duration: 1000, channels: 1, width: 1920, height: 1080,
    sources: [], sourcesAdopted: true, assets, clips: own, tracks, groups: [],
    edit: { ranges: [], volume: 1, muted: false, layout: layout(), assets, clips: own, tracks, groups: [] }, ...extra };
}

// Opens it with elements that remember their clip, and a canvas that records what was drawn.
async function open(p) {
  const media = Object.fromEntries((p.clips || []).map(c => [c.id, Object.assign(webm(), { clip: c.id })]));
  const run = engine([p], media);
  const { context } = run;
  const elements = [];
  let drawn = [];
  const ctx = new Proxy({}, { get: (target, key) => key in target ? target[key]
    : key === 'drawImage' ? el => drawn.push(el.src) : () => ({ data: [], addColorStop() {} }) });
  context.URL = { createObjectURL: blob => blob.clip, revokeObjectURL() {} };
  context.requestAnimationFrame = () => 1;
  context.cancelAnimationFrame = () => {};
  context.document.createElement = tag => {
    const el = { ...element(), tagName: tag.toUpperCase(), style: {}, paused: true,
      async play() { this.paused = false; }, pause() { this.paused = true; },
      addEventListener(name, fn) { if (name === 'seeked') queueMicrotask(fn); },
      getContext: () => ctx, toDataURL: () => 'data:,x' };
    if (tag === 'video') elements.push(el);
    return el;
  };
  context.OfflineAudioContext = class {
    async decodeAudioData(buffer) { return buffer; }
    createGain() { return { gain: {}, connect() {} }; }
    createBufferSource() { return { connect: gain => gain, start() {} }; }
    async startRendering() { return { getChannelData: () => new Float32Array(1) }; }
  };
  const opened = JSON.parse(await run.framecast.openProject(p.id)).project;
  const surface = { style: {}, replaceChildren() {} };
  run.framecast.attachPreview(surface, 'editor');
  const el = clipId => elements.find(e => e.src === clipId);
  return { ...run, opened, elements, el,
    take() { const list = drawn; drawn = []; return list; },
    async sample(time) {
      drawn = [];
      await run.framecast.sampleFrames(p.id, JSON.stringify(opened.edit), 'composite', `[${time}]`, 320, 180, false, 0.8, false);
      return this.take();
    } };
}

// The clips the export mix reads, seen through the media it decodes.
async function mixed(run) {
  const read = [];
  const store = run.context.RECeditStorage;
  const original = store.readMediaBlob;
  store.readMediaBlob = async (...args) => { read.push(args[1]); return original(...args); };
  await run.framecast.waveform(id);
  store.readMediaBlob = original;
  return read;
}

for (const c of fixture('track_stacking')) {
  test('stacking: ' + c.name, async () => {
    const run = await open(project(c.clips, c.tracks));
    const last = Math.max(...c.clips.map(k => k.timelineEndMs)) - 1;
    for (const { timeMs, backToFront } of c.expect) {
      assert.deepEqual(await run.sample(timeMs), backToFront, `sample at ${timeMs}`);
    }
    for (const { timeMs, backToFront } of c.expect) {
      if (timeMs > last) continue; // the preview holds its last frame at the end
      await run.framecast.editorCommand('seek', timeMs);
      run.take();
      run.framecast.previewQuality(720);
      assert.deepEqual(run.take(), backToFront, `preview at ${timeMs}`);
    }
    assert.deepEqual((await mixed(run)).sort(), [...c.audible].sort(), 'export mix');
    await run.framecast.editorCommand('seek', 0);
    await run.framecast.editorCommand('playPause', 0);
    run.framecast.previewQuality(720);
    const now = c.clips.filter(k => k.timelineStartMs === 0).map(k => k.id);
    assert.deepEqual(now.filter(k => !run.el(k).paused && !run.el(k).muted).sort(),
      now.filter(k => c.audible.includes(k)).sort(), 'preview sound');
    await run.framecast.closeProject();
  });
}

const v2Clip = (n, track, start, end, zIndex, extra) => ({ id: uuid(n), track, sourceStartMs: 0, sourceEndMs: end - start,
  timelineStartMs: start, timelineEndMs: end, label: null, groupId: null, muted: track !== 'audio', volume: track === 'audio' ? 1 : 0,
  fitMode: 'fit', layerOverride: null, zIndex, placeholder: false, ...extra });
function v2(clips, extra) {
  const p = project(clips, undefined, { version: 2, ...extra });
  delete p.tracks;
  delete p.edit.tracks;
  return p;
}

for (const name of ['a normal recording keeps one track per lane', 'an empty timeline has no tracks',
  'a hidden clip keeps its own frame']) {
  test('migration agrees with the shared case: ' + name, async () => {
    const c = fixture('track_migration').find(x => x.name === name);
    const p = v2(c.input.clips, { id: c.input.id });
    p.edit.layout = c.input.edit.layout;
    const { opened } = await open(p);
    // The one difference on the web: overlays without a frame fill the canvas.
    assert.deepEqual(opened.tracks, c.tracks.map(t => t.name === 'Overlay' ? { ...t, frame: null } : t));
    const strip = ({ assetId, ...clip }) => clip;
    assert.deepEqual(opened.clips.map(strip), c.clips.map(strip));
  });
}

test('migration keeps the web drawing order, not the zIndex order', async () => {
  const p = v2([v2Clip(1, 'overlay', 0, 1000, 0), v2Clip(2, 'screen', 0, 1000, 9), v2Clip(3, 'camera', 0, 1000, 1),
    v2Clip(4, 'main', 0, 1000, 20), v2Clip(5, 'audio', 0, 1000, 0)]);
  const run = await open(p);
  assert.deepEqual(run.opened.tracks.map(t => t.name), ['Overlay', 'Camera', 'Screen', 'Main', 'Audio']);
  assert.deepEqual(await run.sample(500), [4, 2, 3, 1].map(uuid));
  assert.equal(run.opened.version, 3);
  assert.ok(run.opened.clips.every(c => !('track' in c) && !('zIndex' in c)));
});

test('migration lifts the most used frame and keeps the picture', async () => {
  const frame = { ...layout().screen, x: 50, width: 500 };
  // The old web engine took fill from fitMode even for a clip with its own frame.
  const p = v2([v2Clip(1, 'screen', 0, 1000, 0, { layerOverride: { ...frame, fill: true } }),
    v2Clip(2, 'screen', 1000, 2000, 0, { layerOverride: frame }), v2Clip(3, 'screen', 2000, 3000, 0)]);
  const { opened } = await open(p);
  assert.equal(opened.tracks[0].frame.x, 50);
  assert.deepEqual(opened.clips.map(c => c.layerOverride && [c.layerOverride.x, c.layerOverride.fill]), [null, null, [6, false]]);
});

test('a layer hidden by the old layout stays hidden', async () => {
  const p = v2([v2Clip(1, 'screen', 0, 1000, 0), v2Clip(2, 'camera', 0, 1000, 1)]);
  p.edit.layout.camera.visible = false;
  assert.deepEqual(await (await open(p)).sample(0), [uuid(1)]);
});

test('an old camera-only clip in the default inset fills the canvas', async () => {
  const p = v2([v2Clip(1, 'camera', 0, 1000, 1, { fitMode: 'fill' })]);
  p.assets[0].kind = 'camera_only';
  const { opened } = await open(p);
  assert.deepEqual([opened.tracks[0].frame.x, opened.tracks[0].frame.width], [0, 1920]);
});

test('the upgrade is saved once, with the original kept outside the project', async () => {
  const p = v2([v2Clip(1, 'screen', 0, 1000, 0)]);
  const { framecast, state, db, opened } = await open(p);
  assert.deepEqual(plain(state.originals), [plain(p)]);
  assert.equal(db.get(id).version, 3);
  assert.deepEqual(db.get(id).edit.tracks, db.get(id).tracks);
  const saves = state.saves;
  assert.deepEqual(JSON.parse(await framecast.openProject(id)).project, opened);
  assert.deepEqual([state.originals.length, state.saves], [1, saves]);
});

test('a thumbnail of an old project does not save it', async () => {
  const p = v2([v2Clip(1, 'screen', 0, 1000, 0)]);
  const run = await open({ ...project([], []), id: 'other' });
  run.db.set(id, structuredClone(p));
  run.state.media[uuid(1)] = Object.assign(webm(), { clip: uuid(1) });
  run.take();
  assert.match(await run.framecast.thumbnail(id, 0), /^data:/);
  assert.deepEqual(run.take(), [uuid(1)]);
  assert.equal(run.db.get(id).version, 2);
});

test('a newer project is refused and left alone', async () => {
  const p = { ...project([], []), version: 4, future: true };
  const { framecast, state, db } = engine([p], {});
  await assert.rejects(framecast.openProject(id), /Newer project version\. Update RECedit\./);
  assert.equal(await framecast.thumbnail(id, -1), '');
  assert.equal(state.saves, 0);
  assert.deepEqual(plain(db.get(id)), plain(p));
});

test('new and legacy visual projects start on v3', async () => {
  const { framecast, db } = engine([], {});
  const created = db.get(await framecast.createContainer('New', '', ''));
  assert.deepEqual(plain([created.version, created.tracks, created.edit.tracks]), [3, [], []]);

  const p = recording(['screen'], { version: 2 });
  p.edit.visualClips = [{ id: uuid(7), label: 'B-roll', relativeMediaPath: 'Media/Visuals/v.mp4', mediaDurationMs: 2000,
    sourceStartMs: 0, sourceEndMs: 2000, timelineStartMs: 1000, timelineEndMs: 3000 }];
  const run = engine([p], { ...opfs(p), 'v.mp4': webm() });
  const { project: opened } = JSON.parse(await run.framecast.openProject(id));
  assert.deepEqual(opened.tracks.map(t => [t.name, t.suggestedRole, t.frame?.x ?? null]), [['Overlay', 'video', null], ['Screen', 'screen', 6]]);
  assert.deepEqual(opened.clips.map(c => [c.sourceRole, c.trackId]),
    [['screen', opened.tracks[1].id], ['video', opened.tracks[0].id]]);
});

test('track edits reuse media, repaint a paused preview and are saved', async () => {
  const c = fixture('track_stacking')[0];
  const run = await open(project(c.clips, c.tracks));
  const [front, back] = c.clips.map(k => k.id);
  const count = run.elements.length;
  let revision = 0;
  const edit = async (tracks, expected) => {
    run.take();
    await run.framecast.updateEdit(id, JSON.stringify({ ...run.opened.edit, tracks }), ++revision);
    assert.deepEqual(run.take(), expected);
    assert.equal(run.elements.length, count, 'no media was loaded again');
  };
  const [a, b] = c.tracks;
  await edit([b, a], [front, back]);
  await edit([a, { ...b, hidden: true }], [front]);
  await edit([a, { ...b, muted: true, name: 'Renamed' }], [back, front]);
  await sleep(600);
  const saved = run.db.get(id);
  assert.equal(saved.tracks[1].name, 'Renamed');
  assert.deepEqual(plain(saved.edit.tracks), plain(saved.tracks));
  assert.equal(run.framecast.editorStatus().includes('"saved":3'), true);
});

test('replacing a placeholder keeps the tracks', async () => {
  const c = fixture('track_stacking')[0];
  const run = await open(project(c.clips, c.tracks));
  run.context.File = File;
  run.context.AudioContext = class { async decodeAudioData() { throw new Error('No audio.'); } async close() {} };
  const result = JSON.parse(await run.framecast.finishUpload(id, 'video/mp4', new Uint8Array(16),
    JSON.stringify({ replaceClipId: c.clips[0].id, label: 'New' })));
  assert.equal(result.replacedClip.trackId, c.tracks[0].id);
  const saved = run.db.get(id);
  assert.deepEqual(plain([saved.tracks, saved.edit.tracks]), [c.tracks, c.tracks]);
});

// ---- Real storage on a tiny IndexedDB ----
function realStorage() {
  const stores = {};
  const request = result => { const r = { result }; queueMicrotask(() => r.onsuccess?.()); return r; };
  const key = k => JSON.stringify(k);
  const db = { objectStoreNames: { contains: n => n in stores }, createObjectStore: n => { stores[n] = new Map(); },
    transaction(name) {
      const tx = { objectStore: () => ({
        put: (v, k) => stores[name].set(key(k ?? v.id), structuredClone(v)),
        get: k => request(structuredClone(stores[name].get(key(k)))),
        getAll: () => request([...stores[name].values()].map(v => structuredClone(v))),
        delete: k => stores[name].delete(key(k)) }) };
      setTimeout(() => tx.oncomplete?.());
      return tx;
    } };
  const context = vm.createContext({ console, crypto, structuredClone, Blob, setTimeout, navigator: {},
    IDBKeyRange: { bound: (...range) => range },
    indexedDB: { open() { return Object.defineProperty(request(db), 'onupgradeneeded', { set(fn) { queueMicrotask(fn); } }); } } });
  vm.runInContext(readFileSync(new URL('../../web/framecast_storage.js', import.meta.url), 'utf8'), context);
  return { storage: context.RECeditStorage, stores };
}

test('storage keeps the first pre-upgrade copy until the project is deleted', async () => {
  const { storage, stores } = realStorage();
  await storage.keepBeforeUpgrade({ id, version: 2, name: 'first' });
  await storage.keepBeforeUpgrade({ id, version: 2, name: 'second' });
  await storage.saveProject({ id, version: 3 });
  await storage.saveProject({ id, version: 3 });
  assert.deepEqual([...stores.backups.values()].map(b => b.name ?? b.version), ['first', 3]);
  assert.equal((await storage.recoverProject(id)).version, 3, 'recovery uses the normal backup');
  await storage.deleteProjectPermanently(id);
  assert.equal(stores.backups.size, 0);
});

test('a newer project is listed without being rewritten', async () => {
  const { storage, stores } = realStorage();
  const newer = { id, version: 9, future: [1], modified: 1 };
  await storage.saveProject(newer);
  const before = JSON.stringify([...stores.projects]);
  assert.deepEqual((await storage.listProjects()).map(p => p.version), [9]);
  assert.equal(JSON.stringify([...stores.projects]), before);
  assert.equal(stores.backups.size, 0);
});
