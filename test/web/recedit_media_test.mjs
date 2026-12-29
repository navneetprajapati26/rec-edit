// Run with: node --test test/web/recedit_media_test.mjs
import assert from 'node:assert/strict';
import test from 'node:test';
import vm from 'node:vm';
import { element, engine, id, layout, muxerSource, opfs, plain, recording, sleep, webm } from './harness.mjs';

test('a Home recording keeps its take, with cuts, in assets and on the timeline', async () => {
  const project = recording(['screen', 'camera', 'microphone']);
  project.edit.ranges = [[0, 3000], [5000, 9000]];
  const { recedit, db } = engine([project], opfs(project));
  const opened = JSON.parse(await recedit.openProject(id)).project;

  assert.deepEqual(opened.assets.map(a => [a.label, a.kind, a.folderId]),
    [['Screen', 'screen_camera', id], ['Webcam', 'camera_only', id]]);
  assert.equal(opened.assetFolders[0].name, 'Recording 1');
  assert.deepEqual(opened.clips.map(c => [c.sourceRole, c.sourceStartMs, c.sourceEndMs, c.timelineStartMs, c.timelineEndMs]), [
    ['screen', 0, 3000, 0, 3000], ['camera', 0, 3000, 0, 3000], ['audio', 0, 3000, 0, 3000],
    ['screen', 5000, 9000, 3000, 7000], ['camera', 5000, 9000, 3000, 7000], ['audio', 5000, 9000, 3000, 7000],
  ]);
  assert.deepEqual(opened.tracks.map(t => [t.name, t.kind, t.suggestedRole, t.frame?.width]),
    [['Camera', 'video', 'camera', 262], ['Screen', 'video', 'screen', 1632], ['Audio', 'audio', 'audio', undefined]]);
  assert.deepEqual(opened.edit.tracks, opened.tracks);
  assert.ok(opened.clips.every(c => c.layerOverride === null));
  assert.equal(opened.clips[1].trackId, opened.tracks[0].id);
  assert.equal(opened.groups.length, 2);
  assert.equal(opened.assets[0].tracks.audio.offsetSec, 0.04);
  assert.deepEqual(plain(opened.sources), plain(project.sources), 'source records are untouched');
  assert.equal(db.get(id).clips.length, 6, 'the conversion is stored');

  // Reopening must not add the take twice, even after its clips are removed.
  const stored = db.get(id);
  stored.clips = []; stored.edit.clips = [];
  const again = JSON.parse(await recedit.openProject(id)).project;
  assert.equal(again.assets.length, 2);
  assert.equal(again.clips.length, 0);
});

test('a camera-only recording fills the canvas and stays editable', async () => {
  const project = recording(['camera', 'microphone']);
  const { recedit } = engine([project], opfs(project));
  const opened = JSON.parse(await recedit.openProject(id)).project;
  assert.equal(opened.flattened, false);
  assert.deepEqual(opened.clips.map(c => c.sourceRole), ['camera', 'audio']);
  const { x, y, width, height } = opened.tracks[0].frame;
  assert.deepEqual([x, y, width, height], [0, 0, 1920, 1080]);
});

test('a recording held in IndexedDB becomes readable by file name', async () => {
  const project = recording(['screen'], { storage: 'indexeddb' });
  const media = { screen: webm() };
  const { recedit } = engine([project], media);
  await recedit.openProject(id);
  assert.ok(media[project.sources[0].fileName]);
});

test('an imported movie stays flattened', async () => {
  const project = recording(['composite'], { channels: 1 });
  const { recedit } = engine([project], opfs(project));
  const opened = JSON.parse(await recedit.openProject(id)).project;
  assert.equal(opened.flattened, true);
  assert.deepEqual(opened.clips.map(c => [c.sourceRole, c.muted]), [['video', false]]);
  assert.deepEqual(opened.tracks.map(t => [t.name, t.suggestedRole, t.frame]), [['Main', 'video', null]]);
  assert.equal(opened.assets[0].kind, 'flattened_legacy');
});

test('a take lost by an older build returns to Assets without changing the timeline', async () => {
  const other = '33333333-3333-4333-8333-333333333333';
  const project = recording(['screen', 'camera']);
  project.assets = [{ id: other, kind: 'screen_only', label: 'Take 2', relativeMediaPath: 'Media/two.webm',
    webTrackFiles: { screen: 'two.webm' }, tracks: {}, channels: 0, mediaDurationMs: 5000 }];
  project.version = 2;
  delete project.tracks;
  project.clips = [{ id: '44444444-4444-4444-8444-444444444444', assetId: other, track: 'screen',
    sourceStartMs: 0, sourceEndMs: 5000, timelineStartMs: 0, timelineEndMs: 5000 }];
  const { recedit } = engine([project], { ...opfs(project), 'two.webm': webm() });
  const opened = JSON.parse(await recedit.openProject(id)).project;
  assert.deepEqual(opened.assets.map(a => a.label), ['Screen', 'Webcam', 'Take 2']);
  const { track, ...clip } = project.clips[0];
  assert.deepEqual(opened.clips, [{ ...clip, trackId: opened.tracks[0].id, sourceRole: track, layerOverride: null }]);
  assert.deepEqual(opened.tracks.map(t => [t.name, t.frame.width]), [['Screen', 1632]]);
});

async function openEdited() {
  const project = recording(['screen']);
  const run = engine([project], opfs(project));
  const opened = JSON.parse(await run.recedit.openProject(id)).project;
  run.state.saves = 0;
  run.edit = (volume, revision) => run.recedit.updateEdit(id, JSON.stringify({ ...opened.edit, volume }), revision);
  run.status = () => JSON.parse(run.recedit.editorStatus());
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
    const { edit, state, db, recedit } = await openEdited();
    await edit(0.2, 1);
    if (leave === 'hide') {
      state.visibility = 'hidden';
      state.listeners.visibilitychange.forEach(fn => fn());
    } else if (leave === 'unload') {
      let warned = false;
      state.listeners.beforeunload.forEach(fn => fn({ preventDefault() { warned = true; } }));
      assert.ok(warned);
    } else {
      await recedit.closeProject();
    }
    await sleep(20);
    assert.equal(db.get(id).edit.volume, 0.2, leave);
  }
});

test('removing every clip leaves an empty timeline', async () => {
  const { recedit, status } = await openEdited();
  const empty = { ranges: [[0, 9000]], layout: layout(), volume: 1, assets: [], clips: [], groups: [] };
  await recedit.updateEdit(id, JSON.stringify(empty), 1);
  await recedit.editorCommand('seek', 5000);
  assert.equal(status().position, 0);
  await recedit.closeProject();
  const reopened = JSON.parse(await recedit.openProject(id)).project;
  assert.deepEqual([reopened.assets.length, reopened.clips.length, reopened.duration], [0, 0, 0]);
});

test('renaming an open project survives the next autosave', async () => {
  const { edit, recedit, db } = await openEdited();
  await recedit.manage(id, 'rename', 'New name');
  await edit(0.1, 1);
  await sleep(600);
  assert.equal(db.get(id).name, 'New name');
});

// ---- MP4 export ----

// A 2D context whose calls do nothing, and an encoder that records its configs.
const canvasContext = () => new Proxy({}, {
  get: (target, key) => key in target ? target[key] : () => ({ addColorStop() {}, width: 0 }),
});

// `supports(config)` decides what the browser can encode. `avcC` is the decoder config it reports.
async function exporter({ supports = () => true, canvas = layout(), avcC = [1, 100, 0, 40, 255] } = {}) {
  const project = recording(['screen', 'camera'], { width: canvas.width, height: canvas.height });
  project.edit.layout = canvas;
  const { recedit, state, context } = engine([project], opfs(project));
  const probed = [];
  const configured = [];
  const downloads = [];
  Object.assign(context, {
    VideoEncoder: class {
      static async isConfigSupported(config) { probed.push(plain(config)); return { supported: supports(config) }; }
      constructor({ output }) { this.output = output; }
      configure(config) { configured.push(plain(config)); }
      encode(frame, { keyFrame }) {
        this.output({ byteLength: 4, copyTo: b => b.set([0, 0, 0, 0]), timestamp: frame.timestamp, duration: frame.duration,
          type: keyFrame ? 'key' : 'delta' }, { decoderConfig: { description: new Uint8Array(avcC).buffer } });
      }
      async flush() {}
      close() {}
    },
    AudioEncoder: class { static async isConfigSupported() { return { supported: true }; } },
    EncodedVideoChunk: class {}, EncodedAudioChunk: class {},
    VideoFrame: class { constructor(_, init) { Object.assign(this, init); } close() {} },
    URL: { createObjectURL: blob => { downloads.push(blob); return 'blob:x'; }, revokeObjectURL() {} },
  });
  context.document.createElement = () => ({ ...element(), getContext: canvasContext, click() {} });
  vm.runInContext(muxerSource, context);
  await recedit.openProject(id);
  downloads.length = 0;
  const run = options => recedit.exportMovie(
    JSON.stringify({ height: 1080, fps: 30, mbps: 12, rangeJson: '[[0,100]]', ...options }), 'Movie');
  return { recedit, state, context, probed, configured, downloads, run };
}

const portrait = () => ({ ...layout(), width: 1080, height: 1920 });
for (const [name, options, canvas, codec, width, height] of [
  ['720p', { height: 720, mbps: 8 }, layout(), 'avc1.64001f', 1280, 720],
  ['720p at 60 fps', { height: 720, mbps: 8, fps: 60 }, layout(), 'avc1.640020', 1280, 720],
  ['1080p landscape', {}, layout(), 'avc1.640028', 1920, 1080],
  ['1080p portrait', {}, portrait(), 'avc1.640028', 1080, 1920],
  ['1080p above 20 Mbps', { mbps: 40 }, layout(), 'avc1.640029', 1920, 1080],
  ['1080p at 60 fps', { fps: 60 }, layout(), 'avc1.64002a', 1920, 1080],
  ['4K', { height: 2160, mbps: 44 }, layout(), 'avc1.640033', 3840, 2160],
  ['4K at 60 fps', { height: 2160, mbps: 44, fps: 60 }, layout(), 'avc1.640034', 3840, 2160],
]) {
  test(`${name} exports MP4 with ${codec}, checked and configured alike`, async () => {
    const { probed, configured, run } = await exporter({ canvas });
    assert.equal(await run(options), 'Movie.mp4');
    assert.deepEqual(configured, [{ codec, width, height, framerate: options.fps || 30, bitrate: (options.mbps || 12) * 1e6 }]);
    assert.deepEqual(probed.at(-1), configured[0]);
  });
}

test('export falls to a lower H.264 profile at the same level', async () => {
  const { configured, run } = await exporter({ supports: c => c.codec.startsWith('avc1.42') });
  assert.equal(await run(), 'Movie.mp4');
  assert.equal(configured[0].codec, 'avc1.420028');
});

test('the MP4 carries the decoder config the encoder reported', async () => {
  const avcC = [1, 77, 64, 42, 255, 225, 0, 1, 9];
  const { downloads, run } = await exporter({ avcC });
  await run();
  const bytes = Buffer.from(await downloads.at(-1).arrayBuffer());
  const at = bytes.indexOf('avcC');
  assert.equal(bytes.readUInt32BE(at - 4), 8 + avcC.length);
  assert.deepEqual([...bytes.subarray(at + 4, at + 4 + avcC.length)], avcC);
});

test('without H.264 the export is an honest WebM', async () => {
  const { context, configured, run, recedit } = await exporter({ supports: () => false });
  context.MediaRecorder = class {
    static isTypeSupported(type) { return type.startsWith('video/webm'); }
    start() {}
    stop() { this.ondataavailable({ data: new Blob(['x']) }); this.onstop(); }
  };
  context.document.createElement = () => ({ ...element(), getContext: canvasContext, click() {},
    captureStream: () => ({ getTracks: () => [], addTrack() {} }) });
  assert.equal(await run(), 'Movie.webm');
  assert.match(JSON.parse(recedit.exportMetadata()).format, /^WebM/);
  assert.equal(configured.length, 0);
});

test('MP4 capability follows the default 1080p export', async () => {
  const full = await exporter();
  assert.equal(JSON.parse(await full.recedit.detectCapabilities()).h264Encoding, true);
  assert.ok(full.probed.some(c => c.codec === 'avc1.640028' && c.width === 1920 && c.height === 1080));
  const small = await exporter({ supports: c => c.height <= 720 });
  const capabilities = JSON.parse(await small.recedit.detectCapabilities());
  assert.equal(capabilities.h264Encoding, false);
  assert.ok(!capabilities.supportedExportFormats.some(f => f.startsWith('MP4')));
});

test('a phone is the camera: later recorder, same timeline, and it never replaces a local camera', async () => {
  const { recedit, db, context } = engine([], {});
  const recorders = [];
  const track = () => ({ kind: 'video', readyState: 'live', getSettings: () => ({}), addEventListener() {},
    stop() { this.readyState = 'ended'; } });
  const stream = () => { const t = [track()]; return { getTracks: () => t, getVideoTracks: () => t, getAudioTracks: () => [] }; };
  context.MediaRecorder = class {
    static isTypeSupported() { return true; }
    constructor(s, options) { this.mimeType = options.mimeType; this.state = 'inactive'; recorders.push(this); }
    start() { this.state = 'recording'; this.startedAt = performance.now(); }
    stop() { this.state = 'inactive'; this.stoppedAt = performance.now(); this.onstop(); }
  };
  const local = stream(), modes = [];
  context.navigator.mediaDevices = { getUserMedia: async () => local, enumerateDevices: async () => [] };
  let paired = stream();
  context.RECeditPhone = { DELAY_MS: 120, isPhone: id => !!id && id.startsWith('phone:'), stream: () => paired,
    size: () => ({ width: 720, height: 1280 }), recording: on => modes.push(on), camera: () => null };

  await recedit.startPreview(JSON.stringify({ cameraId: 'local', layout: layout() }));
  await recedit.startPreview(JSON.stringify({ cameraId: 'phone:1', layout: layout() }));
  assert.equal(local.getTracks()[0].readyState, 'ended', 'the local camera is off');
  const begun = performance.now();
  await recedit.startRecording();
  assert.equal(recorders.length, 1);
  assert.equal(recorders[0].state, 'inactive', 'waits for the first picture of this recording');
  await sleep(200);
  assert.ok(recorders[0].startedAt - begun >= 115);
  const stopping = performance.now();
  const result = JSON.parse(await recedit.stopRecording());
  assert.ok(recorders[0].stoppedAt - stopping >= 115, 'also records the last pictures');
  const saved = db.get(result.projectId).sources[0];
  assert.deepEqual([saved.kind, saved.width, saved.height], ['camera', 720, 1280]);
  assert.ok(saved.offsetMs >= 0 && saved.offsetMs < 60, 'offset ' + saved.offsetMs);
  // Exactly as long as its recorder ran: a late start and an equally late stop.
  const ran = recorders[0].stoppedAt - recorders[0].startedAt;
  assert.ok(Math.abs(saved.durationMs - ran) < 5, `duration ${saved.durationMs}, recorder ran ${ran}`);
  assert.deepEqual(modes, [true, false]);
});
