// Run with: node --test test/web/phone_test.mjs
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import vm from 'node:vm';

const read = path => readFileSync(new URL('../../' + path, import.meta.url), 'utf8');
vm.runInThisContext(read('web/recedit_phone_worker.js'));
const { Link, Pictures, Pacer, Clock, keys, comeback, cipher, parse, ping, control, BYE } = globalThis.RECeditPhoneLink;
const cases = JSON.parse(read('test/fixtures/phone_link_v1.json')).cases;
const of = kind => { const found = cases.filter(c => c.kind === kind); assert.ok(found.length, kind); return found; };
const unhex = s => Uint8Array.from(s.match(/../g) ?? [], b => parseInt(b, 16));
const hex = b => Buffer.from(b).toString('hex');
const sleep = ms => new Promise(r => setTimeout(r, ms));
async function until(check, what) {
  for (let i = 0; i < 300; i++) { if (check()) return; await sleep(10); }
  assert.fail('Timed out: ' + what);
}

test('keys, comeback and packets match the Mac and the phone', async () => {
  for (const c of of('keys')) {
    const made = await keys(...[c.key, c.session, c.phoneRandom, c.laptopRandom].map(unhex));
    assert.deepEqual([hex(made.phone), hex(made.laptop)], [c.phoneKey, c.laptopKey]);
  }
  for (const c of of('comeback')) {
    const made = await comeback(...[c.key, c.session, c.phoneRandom, c.laptopRandom].map(unhex));
    assert.deepEqual([hex(made.session), hex(made.key)], [c.newSession, c.newKey]);
  }
  for (const c of of('seal')) {
    assert.equal(hex(await (await cipher(unhex(c.key), c.counter)).seal(unhex(c.plain))), c.sealed);
    assert.equal(hex(await (await cipher(unhex(c.key), c.counter)).open(unhex(c.sealed))), c.plain);
    await assert.rejects((await cipher(unhex(c.key), c.counter + 1)).open(unhex(c.sealed)));
  }
});

test('the code and the messages match the Mac and the phone', () => {
  const c = of('pairing').find(c => c.browserName);
  const link = new Link({});
  Object.assign(link, { session: unhex(c.session), key: unhex(c.key), name: c.browserName, port: c.port });
  assert.equal(link.code, c.code);

  const incoming = ['hello', 'config', 'video', 'pong', 'bye'];
  for (const c of of('message')) {
    const got = parse(unhex(c.hex));
    if (c.type === 'ping') assert.equal(hex(ping(c.sentUs)), c.hex);
    else if (c.type === 'control') assert.equal(hex(control(c.op)), c.hex);
    else if (!incoming.includes(c.type)) assert.equal(got, null, c.name);
    else for (const [name, value] of Object.entries(got)) {
      assert.deepEqual(value instanceof Uint8Array ? hex(value) : value, c[name], `${c.name}: ${name}`);
    }
  }
  assert.equal(hex(BYE), '08');
  // Laptop-to-phone messages are not read here, so a short ping is simply not ours.
  for (const c of of('badMessage').filter(c => !c.hex.startsWith('04'))) {
    assert.throws(() => parse(unhex(c.hex)), c.name);
  }
  for (const c of of('clock')) {
    const clock = new Clock();
    for (const sample of c.samples) clock.add(...sample);
    assert.equal(clock.laptopUs(c.phoneUs), c.laptopUs);
  }
});

/** Plays the phone: it speaks first, as PhoneLinkClient.kt does. */
class FakePhone {
  constructor() {
    this.received = [];
    this.key = new Uint8Array(32);
    this.random = Uint8Array.from({ length: 16 }, (_, i) => i);
    this.socket = { readyState: 1, send: data => this.take(new Uint8Array(data)), close() {} };
  }
  push(data) { this.socket.onmessage?.({ data: Uint8Array.from(data).buffer }); }
  greet(session, version = 1) { this.session = session; this.push([0x52, 0x43, 0x41, 0x4d, version, ...session, ...this.random]); }
  async take(data) {
    this.queue = (this.queue ?? Promise.resolve()).then(async () => {
      if (!this.incoming) {
        const theirs = data.slice(5);
        const pair = await keys(this.key, this.session, this.random, theirs);
        this.next = await comeback(this.key, this.session, this.random, theirs);
        this.outgoing = await cipher(pair.phone);
        this.incoming = await cipher(pair.laptop);
        await this.say([1, ...new TextEncoder().encode('Pixel')]);
      } else this.received.push(await this.incoming.open(data));
    });
  }
  async say(plain) { this.push(await this.outgoing.seal(Uint8Array.from(plain))); }
  drop() { this.socket.readyState = 3; this.socket.onclose?.(); }
}

function laptop(options = {}) {
  const phones = [], reports = [], pictures = { config: [], shown: [] };
  const link = new Link({
    pictures: { configure: c => pictures.config.push(c), video: (...v) => pictures.shown.push(v) },
    report: r => reports.push(r), retry: 5,
    open: url => { const phone = new FakePhone(); phone.url = url; phones.push(phone); return phone.socket; },
    ...options,
  });
  return { link, phones, reports, pictures, last: () => reports.at(-1) };
}

async function pair(l) {
  l.link.start();
  const phone = l.phones[0];
  phone.key = l.link.key;
  phone.greet(l.link.session);
  await until(() => l.last().state === 'connected', 'connected');
  return phone;
}

test('a phone pairs, sends pictures, switches, and returns without the code', async () => {
  const l = laptop();
  const phone = await pair(l);
  assert.match(phone.url, /^ws:\/\/recedit-[0-9a-f]{8}\.local:\d+\/camera$/);
  assert.equal(l.last().deviceName, 'Pixel');
  await until(() => phone.received.length > 1, 'laptop hello and key frame request');
  assert.equal(new TextDecoder().decode(phone.received[0].slice(1)), 'Browser');
  assert.equal(hex(phone.received[1]), '060100000000');
  for (const type of ['config', 'video']) await phone.say(unhex(of('message').find(c => c.type === type).hex));
  await until(() => l.pictures.shown.length === 1, 'picture');
  assert.equal(l.pictures.config[0].rotation, 90);
  assert.equal(l.pictures.shown[0][1], true);
  l.link.switchCamera();
  await until(() => phone.received.some(m => hex(m) === '060200000000'), 'switch');

  const first = l.link.id, before = l.phones.length;
  phone.drop();
  await until(() => l.last().state === 'reconnecting', 'reconnecting');
  await until(() => l.phones.length > before, 'second call');
  const again = l.phones.at(-1);
  assert.equal(again.url, phone.url);
  again.key = phone.next.key;
  again.greet(phone.next.session);
  await until(() => l.last().state === 'connected', 'back');
  assert.equal(l.last().cameraId, first, 'the same camera');
  await again.say([8]);
  await until(() => l.last().state === 'lost', 'goodbye');
  const calls = l.phones.length;
  await sleep(40);
  assert.equal(l.phones.length, calls, 'no more calls after a goodbye');
});

test('strangers and old codes are refused, and a code runs out', async () => {
  const l = laptop({ lifetime: 400 });
  l.link.start();
  l.phones[0].greet(new Uint8Array(8));
  await until(() => l.phones.length === 2, 'another try');
  l.phones[1].key = new Uint8Array(32);
  l.phones[1].greet(l.link.session);
  await until(() => l.phones.length === 3, 'a third try');
  assert.equal(l.reports.filter(r => r.state === 'connected').length, 0);
  l.phones[2].greet(l.link.session, 2);
  await until(() => /Reload this page/.test(l.last().message), 'newer phone');
  await until(() => l.last().state === 'expired', 'expired');

  const used = laptop();
  const phone = await pair(used);
  const old = { session: phone.session, key: phone.key };
  const before = used.phones.length;
  phone.drop();
  await until(() => used.phones.length > before, 'call after the drop');
  const thief = used.phones.at(-1);
  thief.key = old.key;
  thief.greet(old.session);
  await sleep(50);
  assert.equal(used.last().state, 'reconnecting', 'the used code opens nothing');
  used.link.end();
});

test('a silent phone counts as dropped, and gives up after the time', async () => {
  const l = laptop({ silence: 50, lifetime: 600 });
  await pair(l);
  await until(() => l.last().state === 'reconnecting', 'silence');
  await until(() => l.last().state === 'lost', 'gave up');
  await l.link.stop();
});

test('pictures leave a fixed time after capture and never go back', async () => {
  let now = 0;
  const out = [], closed = [];
  const frame = id => ({ id, close: () => closed.push(id) });
  const pacer = new Pacer(f => out.push(f.id), () => now);
  pacer.add(frame('a'), 0);
  assert.deepEqual(out, ['a']);
  pacer.delayUs = 40_000;
  pacer.add(frame('b'), 10_000);
  assert.deepEqual(out, ['a'], 'waits');
  await until(() => out.length === 2, 'b');
  now = 100_000;
  pacer.add(frame('late'), 5_000);
  assert.deepEqual([out, closed], [['a', 'b'], ['late']]);
  pacer.add(frame('c'), 90_000);
  pacer.clear();
  assert.deepEqual(closed, ['late', 'c']);
});

test('decoding waits for a full picture and starts again after damage', () => {
  let asked = 0;
  const decoders = [];
  globalThis.VideoDecoder = class {
    constructor(init) { this.init = init; this.chunks = []; decoders.push(this); }
    configure(config) { this.config = config; }
    decode(chunk) { this.chunks.push(chunk.type); }
    close() { this.closed = true; }
  };
  globalThis.EncodedVideoChunk = class { constructor(init) { Object.assign(this, init); } };
  const pictures = new Pictures(() => {}, () => asked++);
  const config = parse(unhex(of('message').find(c => c.type === 'config').hex));
  const data = new Uint8Array(4);
  pictures.video(data, true, 1);
  assert.equal(decoders.length, 0, 'nothing before the format is known');
  pictures.configure(config);
  pictures.video(data, false, 1);
  pictures.video(data, true, 2);
  pictures.video(data, false, 3);
  assert.deepEqual(decoders[0].chunks, ['key', 'delta']);
  assert.equal(decoders[0].config.codec, 'avc1.42c01f');
  assert.equal(hex(decoders[0].config.description), '0142c01fffe1000a6742c01fda01405b901001000468ce3c80');
  decoders[0].init.error();
  assert.equal(asked, 1);
  pictures.video(data, false, 4);
  assert.equal(decoders.length, 1);
  pictures.video(data, true, 5);
  assert.equal(decoders.length, 2);
  // A recording keeps its size: a quarter turn waits, half a turn does not.
  pictures.locked = true;
  pictures.configure({ ...config, rotation: 0 });
  assert.equal(pictures.rotation, 90);
  pictures.configure({ ...config, rotation: 270 });
  assert.equal(pictures.rotation, 270);

  // The other camera is on, but pictures from before the switch keep their own angle.
  const shown = [];
  pictures.show = (frame, rotation) => shown.push([frame.timestamp, rotation]);
  pictures.configure({ ...config, rotation: 90 });
  pictures.video(data, false, 6);
  pictures.configure({ ...config, rotation: 270 });
  pictures.video(data, false, 7);
  for (const timestamp of [6, 7]) decoders.at(-1).init.output({ timestamp, close() {} });
  assert.deepEqual(shown, [[6, 90], [7, 270]]);
  pictures.close();
});
