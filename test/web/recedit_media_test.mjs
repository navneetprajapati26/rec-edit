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
  const { recedit, state, context, db } = engine([project], opfs(project));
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
  return { recedit, state, context, db, probed, configured, downloads, run };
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

// ---- Importing assets ----

// Decodes a file whose bytes are JSON with its duration and channels; anything else fails.
const fakeAudio = context => {
  context.AudioContext = class {
    async decodeAudioData(data) {
      const { duration, channels } = JSON.parse(new TextDecoder().decode(data));
      return { duration, numberOfChannels: channels, sampleRate: 48000 };
    }
    async close() {}
  };
};
const soundFile = (name, duration = 2.5) => new File([JSON.stringify({ duration, channels: 2 })], name);

async function importer() {
  const run = engine([], {});
  fakeAudio(run.context);
  run.project = await run.recedit.createContainer('Voice', '', '');
  await run.recedit.openProject(run.project);
  run.status = () => JSON.parse(run.recedit.editorStatus());
  return run;
}

test('an audio file becomes an audio asset without a picture', async () => {
  const { recedit, state, db, project } = await importer();
  for (const ext of ['m4a', 'mp3', 'wav', 'aif', 'aiff', 'caf']) {
    const asset = JSON.parse(await recedit.importAsset(project, soundFile('Voice.' + ext.toUpperCase())));
    assert.deepEqual([asset.kind, asset.width, asset.height, asset.fps, asset.channels, asset.mediaDurationMs, asset.origin],
      ['audio', 0, 0, 0, 2, 2500, 'imported']);
    assert.deepEqual(Object.keys(asset.tracks), ['audio']);
    assert.ok(asset.relativeMediaPath.endsWith('.' + ext));
    assert.ok(state.media[asset.relativeMediaPath.split('/').pop()], 'the file is stored');
    assert.equal(await recedit.assetAction(project, asset.id, 'thumbnail', 0), null);
  }
  assert.equal(db.get(project).assets.length, 6);
});

test('an image asset becomes the thumbnail unchanged', async () => {
  const { recedit, context, state, project } = await importer();
  context.createImageBitmap = async () => ({ width: 1080, height: 1920, close() {} });
  const png = new Uint8Array([137, 80, 78, 71, 13, 10, 26, 10, 1, 2, 3]);
  const image = JSON.parse(await recedit.importAsset(project, new File([png], 'Cover.PNG', { type: 'image/png' })));
  const saved = JSON.parse(await recedit.setThumbnailFromAsset(project, image.id.toUpperCase()));
  const stored = state.media[saved.customThumbnailPath.split('/').pop()];
  assert.deepEqual(new Uint8Array(await stored.arrayBuffer()), png);
  const sound = JSON.parse(await recedit.importAsset(project, soundFile('Voice.m4a')));
  await assert.rejects(recedit.setThumbnailFromAsset(project, sound.id), /not an image/);
  await assert.rejects(recedit.setThumbnailFromAsset(project, 'missing'), /not found/);
});

test('audio this browser cannot decode is refused with a reason', async () => {
  const { recedit, db, project } = await importer();
  await assert.rejects(recedit.importAsset(project, new File(['?'], 'Old.aif')), /cannot read this audio file\. Import a copy as MP3/);
  assert.equal(db.get(project).assets.length, 0);
});

test('one bad file does not lose the others, and is named once', async () => {
  const { recedit, db, project, status } = await importer();
  const files = [soundFile('one.mp3'), new File(['?'], 'broken.wav'), new File(['x'], 'notes.txt'), soundFile('two.m4a')];
  const assets = JSON.parse(await recedit.importAssets(project, files));
  assert.deepEqual(assets.map(a => a.label), ['one.mp3', 'two.m4a']);
  assert.deepEqual(db.get(project).assets.map(a => a.label), ['one.mp3', 'two.m4a']);
  const { error } = status();
  assert.match(error, /broken\.wav: This browser cannot read/);
  assert.match(error, /notes\.txt: Unsupported file format/);
  assert.equal(status().error, '');
  await assert.rejects(recedit.importAssets(project, [files[1], files[2]]), /broken\.wav[^]*notes\.txt/);
  assert.equal(status().error, '');
});

test('the file chooser takes several files and a cancelled one adds nothing', async () => {
  const { recedit, context, project } = await importer();
  let input;
  const choose = files => {
    context.document.createElement = tag => tag !== 'input' ? element()
      : input = { click() { if (files) { this.files = files; this.onchange(); } else this.oncancel(); } };
  };
  choose([soundFile('a.wav'), soundFile('b.wav')]);
  assert.equal(JSON.parse(await recedit.importAssets(project)).length, 2);
  assert.equal(input.multiple, true);
  for (const ext of ['.mp4', '.png', '.m4a', '.caf']) assert.ok(input.accept.split(',').includes(ext), ext);
  choose(null);
  assert.equal(await recedit.importAssets(project), '[]');
});

test('an uploaded sound is an audio asset and cannot replace a picture', async () => {
  const { recedit, context, db, project } = await importer();
  context.File = File;
  const bytes = new TextEncoder().encode(JSON.stringify({ duration: 1, channels: 1 }));
  for (const [mime, ext] of [['audio/mp4', 'm4a'], ['audio/mpeg', 'mp3'], ['audio/wav', 'wav']]) {
    const { asset } = JSON.parse(await recedit.finishUpload(project, mime, bytes, JSON.stringify({ label: 'Hi', origin: 'ai_generated' })));
    assert.deepEqual([asset.kind, asset.origin, asset.relativeMediaPath.split('.').pop()], ['audio', 'ai_generated', ext]);
  }
  await recedit.updateMetadata(project, JSON.stringify({ clips: [{ id: 'c', sourceRole: 'video', timelineStartMs: 0, timelineEndMs: 1000 }] }));
  await assert.rejects(recedit.finishUpload(project, 'audio/wav', bytes, '{"replaceClipId":"c"}'), /only replace an audio clip/);
  assert.equal(db.get(project).assets.length, 3);
});

// ---- Speech and loudness ----

test('unsupported speech analysis says so', async () => {
  const { recedit, project } = await importer();
  const result = JSON.parse(await recedit.analyzeSpeech('op', project, '[[0,1000]]', 'en-US', null));
  assert.equal(result.available, false);
  assert.match(result.reason, /not supported in this browser/);
});

const sine = (seconds, { rate = 48000, frequency = 997, level = 1 } = {}) =>
  Float32Array.from({ length: seconds * rate }, (_, i) => level * Math.sin(2 * Math.PI * frequency * i / rate));
const near = (actual, expected, by = 0.05) => assert.ok(Math.abs(actual - expected) <= by, `${actual}, not ${expected}`);

test('loudness follows BS.1770', () => {
  const { recedit } = engine([], {});
  const measure = (channels, rate = 48000) => {
    const meter = recedit.loudnessMeter(rate, channels.length);
    // Uneven pieces must not change the result.
    for (let at = 0; at < channels[0].length; at += 7001) meter.add(channels, at, Math.min(channels[0].length, at + 7001));
    return meter.result();
  };
  for (const rate of [44100, 48000]) {
    const tone = sine(4, { rate });
    const one = measure([tone, new Float32Array(tone.length)], rate);
    near(one.lufs, -3.01);
    near(one.peak, 1, 0.001);
    near(measure([tone, tone], rate).lufs, 0);
  }
  // Silence between sentences is left out of the average.
  const spoken = new Float32Array(48000 * 12);
  spoken.set(sine(4, { level: 0.1 }));
  near(measure([spoken]).lufs, -23.01, 0.4);
  assert.equal(measure([new Float32Array(48000)]).lufs, -Infinity);
});

test('the loudness gain is constant and keeps the peak at -1 dBFS', () => {
  const { recedit } = engine([], {});
  near(recedit.loudnessGain(-14, { lufs: -20, peak: 0.1 }), 10 ** (6 / 20), 1e-9);
  near(recedit.loudnessGain(-14, { lufs: -20, peak: 0.9 }) * 0.9, 10 ** (-1 / 20), 1e-9);
  near(recedit.loudnessGain(-14, { lufs: -8, peak: 1 }), 10 ** (-6 / 20), 1e-9);
  assert.equal(recedit.loudnessGain(-14, { lufs: -Infinity, peak: 0 }), null);
});

// An export with sound: `level` is the recorded tone. Returns the peak that reached the encoder.
async function exportedPeak(options, level = 0.05) {
  const run = await exporter();
  const tone = sine(1, { level });
  let peak = 0;
  run.context.OfflineAudioContext = class {
    async decodeAudioData() { return {}; }
    createGain() { return { gain: {}, connect() {} }; }
    createBufferSource() { return { connect: gain => gain, start() {} }; }
    async startRendering() { return { numberOfChannels: 2, sampleRate: 48000, duration: 1, getChannelData: () => tone }; }
  };
  run.context.AudioData = class { constructor(init) { Object.assign(this, init); } close() {} };
  run.context.AudioEncoder = class {
    static async isConfigSupported() { return { supported: true }; }
    configure() {}
    encode({ data }) { for (const v of data) peak = Math.max(peak, Math.abs(v)); }
    async flush() {}
    close() {}
  };
  const opened = run.db.get(id);
  await run.recedit.updateEdit(id, JSON.stringify({ ...opened.edit, volume: 0.5,
    assets: opened.assets.map(a => ({ ...a, channels: 2 })) }), 1);
  assert.equal(await run.run({ rangeJson: '[[0,1000]]', ...options }), 'Movie.mp4');
  return peak;
}

test('an export reaches the chosen loudness, and keeps the mix without one', async () => {
  near(await exportedPeak({}), 0.025, 0.0005);
  // A 997 Hz tone on both sides reads 0 LUFS at full scale, so -14 LUFS is -14 dBFS.
  near(20 * Math.log10(await exportedPeak({ targetLufs: -14 })), -14, 0.1);
  near(20 * Math.log10(await exportedPeak({ targetLufs: 0 })), -1, 0.01);
});

test('only a finished export reports progress 1', async () => {
  const { run, recedit, context } = await exporter();
  const progress = () => JSON.parse(recedit.editorStatus()).progress;
  let atSave;
  context.showSaveFilePicker = async () => { atSave = progress(); throw Object.assign(new Error('x'), { name: 'AbortError' }); };
  assert.equal(await run(), null);
  assert.ok(atSave > 0.8 && atSave < 1, 'not finished before it is saved: ' + atSave);
  assert.equal(progress(), 0);
  delete context.showSaveFilePicker;
  assert.equal(await run(), 'Movie.mp4');
  assert.equal(progress(), 1);
});
