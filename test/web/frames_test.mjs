// Run with: node --test test/web/frames_test.mjs
// Reading movie files in order for export: file indexes, decoding order and the fallback.
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import vm from 'node:vm';
import { muxerSource, plain } from './harness.mjs';

const source = readFileSync(new URL('../../web/recedit_frames.js', import.meta.url), 'utf8');

// A decoder that returns each picture in display order and counts what it was given.
function load({ failAfter = Infinity } = {}) {
  const stats = { decoders: 0, decoded: 0, open: 0 };
  class VideoDecoder extends EventTarget {
    static async isConfigSupported() { return { supported: true }; }
    constructor({ output, error }) { super(); Object.assign(this, { output, error, state: 'configured', held: [], decodeQueueSize: 0 }); stats.decoders++; }
    configure() {}
    decode(chunk) {
      stats.decoded++;
      if (stats.decoded > failAfter) { queueMicrotask(() => this.error(new Error('Damaged'))); return; }
      this.held.push(chunk.timestamp);
      this.held.sort((a, b) => a - b);
      if (this.held.length > 2) queueMicrotask(() => this.emit());
    }
    emit() {
      if (this.state === 'closed' || !this.held.length) return;
      stats.open++;
      this.output({ timestamp: this.held.shift(), close() { stats.open--; } });
    }
    async flush() { while (this.held.length) this.emit(); }
    close() { this.state = 'closed'; }
  }
  const context = vm.createContext({ Blob, console, VideoDecoder, EncodedVideoChunk: class { constructor(init) { Object.assign(this, init); } } });
  vm.runInContext(muxerSource, context);
  vm.runInContext(source, context);
  return { frames: context.RECeditFrames, muxer: context.RECeditMp4Muxer, stats };
}

const element = (id, ...body) => {
  const bytes = body.flatMap(b => typeof b === 'number' ? [b] : [...b]);
  return [...id, 0x10 | (bytes.length >> 24), (bytes.length >> 16) & 255, (bytes.length >> 8) & 255, bytes.length & 255, ...bytes];
};
const ascii = s => [...s].map(c => c.charCodeAt(0));
const unknown = [0x01, 255, 255, 255, 255, 255, 255, 255];

// A live recording: endless segment and clusters, with sound between the pictures.
function webm({ codec = 'V_VP9', color = [1, 13, 1, 2], blocks = 60 } = {}) {
  const [matrix, transfer, primaries, range] = color;
  const bytes = [
    ...element([0x1a, 0x45, 0xdf, 0xa3], element([0x42, 0x82], ascii('webm'))),
    0x18, 0x53, 0x80, 0x67, ...unknown,
    ...element([0x15, 0x49, 0xa9, 0x66], element([0x2a, 0xd7, 0xb1], [0x0f, 0x42, 0x40])),
    ...element([0x16, 0x54, 0xae, 0x6b],
      element([0xae], element([0xd7], 1), element([0x83], 2), element([0x86], ascii('A_OPUS'))),
      element([0xae], element([0xd7], 2), element([0x83], 1), element([0x86], ascii(codec)),
        element([0xe0], element([0x55, 0xb0], element([0x55, 0xb1], matrix), element([0x55, 0xb9], range),
          element([0x55, 0xba], transfer), element([0x55, 0xbb], primaries))))),
  ];
  for (let i = 0; i < blocks; i++) {
    if (i % 30 === 0) bytes.push(0x1f, 0x43, 0xb6, 0x75, ...unknown, ...element([0xe7], [(i * 100 / 3) >> 8, (i * 100 / 3) & 255]));
    const time = Math.floor(i * 100 / 3) - Math.floor(Math.floor(i / 30) * 1000);
    bytes.push(...element([0xa3], 0x81, time >> 8, time & 255, 0x80, 9, 9));
    bytes.push(...element([0xa3], 0x82, time >> 8, time & 255, i % 30 ? 0 : 0x80, 0x82, i));
  }
  return new Blob([new Uint8Array(bytes)]);
}

test('a live WebM is indexed with its times, keyframes and colours', async () => {
  const movie = await load().frames.open(webm());
  assert.equal(movie.samples.length, 60);
  assert.deepEqual(plain(movie.samples.map((s, i) => s.key ? i : -1).filter(i => i >= 0)), [0, 30]);
  assert.deepEqual(plain(movie.samples.slice(29, 32).map(s => s.time)), [966000, 1000000, 1033000]);
  assert.deepEqual(plain(movie.config.colorSpace), { primaries: 'bt709', transfer: 'iec61966-2-1', matrix: 'bt709', fullRange: true });
  const bytes = new Uint8Array(await movie.blob.arrayBuffer());
  assert.deepEqual(plain(movie.samples.map(s => bytes[s.offset + 1])), [...Array(60).keys()]);
});

test('unsupported files are left to the video element', async () => {
  const { frames } = load();
  assert.equal(await frames.open(webm({ codec: 'V_AV1' })), null);
  assert.equal(await frames.open(webm({ color: [9, 16, 9, 1] })), null, 'HDR');
  assert.equal(await frames.open(new Blob(['not a movie at all'])), null);
  assert.equal(await frames.open(new Blob([])), null);
});

test('our own MP4 export is indexed', async () => {
  const { frames, muxer } = load();
  const mux = muxer.createMuxer({ width: 1280, height: 720, fps: 30, sampleRate: 48000, channels: 2, hasAudio: false });
  for (let i = 0; i < 40; i++) {
    mux.addVideoChunk({ byteLength: 5, copyTo: b => b.set([0, 0, 0, 1, i]), timestamp: Math.round(i * 1e6 / 30), duration: 33333,
      type: i % 20 ? 'delta' : 'key' }, { decoderConfig: { description: new Uint8Array([1, 100, 0, 40, 255]).buffer } });
  }
  const blob = await mux.finalize();
  const movie = await frames.open(blob);
  assert.equal(movie.config.codec, 'avc1.640028');
  assert.deepEqual(plain(movie.samples.map((s, i) => s.key ? i : -1).filter(i => i >= 0)), [0, 20]);
  assert.ok(movie.samples.every((s, i) => Math.abs(s.time - i * 1e6 / 30) < 1000));
  const bytes = new Uint8Array(await blob.arrayBuffer());
  assert.deepEqual(plain(movie.samples.map(s => bytes[s.offset + 4])), [...Array(40).keys()]);
});

test('reading forward decodes once, and going back starts at a keyframe', async () => {
  const { frames, stats } = load();
  const cursor = new frames.Cursor(await frames.open(webm()));
  const at = async i => (await cursor.frameAt(i / 30)).timestamp;
  for (let i = 0; i < 60; i++) assert.equal(await at(i), Math.floor(i * 100 / 3) * 1000);
  assert.deepEqual([stats.decoders, stats.decoded], [1, 60]);
  assert.equal(await at(59), 1966000, 'the last picture is held');
  assert.equal(await cursor.frameAt(50).then(f => f.timestamp), 1966000);
  assert.equal(await at(35), 1166000);
  assert.equal(stats.decoders, 2);
  assert.ok(stats.decoded <= 60 + 30, 'started from the second keyframe');
  cursor.close();
  assert.equal(stats.open, 0, 'every picture was released');
});

test('clips cut from one file share a decoder, clips at one time do not', async () => {
  const { frames, stats } = load();
  const session = frames.createSession();
  assert.equal(await session.add('a', async () => webm()), true);
  await session.frameAt('one', 'a', 0.1);
  session.keep(new Set(['two']));
  assert.equal((await session.frameAt('two', 'a', 0.5)).timestamp, 500000);
  assert.equal(stats.decoders, 1);
  session.keep(new Set(['two', 'three']));
  await session.frameAt('three', 'a', 0.2);
  assert.equal(stats.decoders, 2);
  session.close();
  assert.equal(stats.open, 0);
});

test('a damaged file falls back from then on', async () => {
  const { frames, stats } = load({ failAfter: 10 });
  const session = frames.createSession();
  await session.add('a', async () => webm());
  assert.ok(await session.frameAt('one', 'a', 0));
  assert.equal(await session.frameAt('one', 'a', 1.5), null);
  assert.equal(await session.frameAt('one', 'a', 1.6), null);
  session.close();
  assert.equal(stats.open, 0);
});
