// The phone camera link, version 1, for the web app. Runs in a worker, so a busy page or a hidden
// tab does not disturb the picture. Same rules as PhoneLinkProtocol.swift and .kt; all three are
// checked by test/fixtures/phone_link_v1.json.
//
// The phone listens and this side connects, because a web page cannot accept connections.
globalThis.RECeditPhoneLink = (() => {
  const VERSION = 1;
  const MAGIC = [0x52, 0x43, 0x41, 0x4d]; // RCAM
  const LIFETIME_MS = 120000; // how long a code works, and how long a dropped phone may return
  const SILENCE_MS = 4000;
  const text = new TextEncoder();

  const bytes = (...parts) => {
    const all = new Uint8Array(parts.reduce((n, p) => n + p.length, 0));
    let at = 0;
    for (const part of parts) { all.set(part, at); at += part.length; }
    return all;
  };
  const hex = data => Array.from(data, b => b.toString(16).padStart(2, '0')).join('');
  const random = count => crypto.getRandomValues(new Uint8Array(count));

  async function derive(secret, salt, info, count) {
    const key = await crypto.subtle.importKey('raw', secret, 'HKDF', false, ['deriveBits']);
    return new Uint8Array(await crypto.subtle.deriveBits(
      { name: 'HKDF', hash: 'SHA-256', salt, info }, key, count * 8));
  }

  // One key per direction, so both sides can count from zero.
  async function keys(secret, session, phoneRandom, laptopRandom) {
    const all = await derive(secret, bytes(phoneRandom, laptopRandom),
      bytes(text.encode('recedit-camera v1'), session), 64);
    return { phone: all.slice(0, 32), laptop: all.slice(32) };
  }

  // What a phone uses to come back after a dropped link, instead of the code.
  async function comeback(secret, session, phoneRandom, laptopRandom) {
    const all = await derive(secret, bytes(phoneRandom, laptopRandom),
      bytes(text.encode('recedit-comeback v1'), session), 40);
    return { session: all.slice(0, 8), key: all.slice(8) };
  }

  // The counter is never sent: a repeated, missing or changed packet fails to open.
  async function cipher(raw, counter = 0) {
    const key = await crypto.subtle.importKey('raw', raw, 'AES-GCM', false, ['encrypt', 'decrypt']);
    const nonce = () => {
      const iv = new Uint8Array(12);
      new DataView(iv.buffer).setBigUint64(4, BigInt(counter++));
      return { name: 'AES-GCM', iv };
    };
    return {
      seal: async plain => new Uint8Array(await crypto.subtle.encrypt(nonce(), key, plain)),
      open: async sealed => new Uint8Array(await crypto.subtle.decrypt(nonce(), key, sealed)),
    };
  }

  const message = (type, size, fill) => {
    const data = new Uint8Array(1 + size);
    data[0] = type;
    fill?.(new DataView(data.buffer));
    return data;
  };
  const ping = us => message(4, 8, v => v.setBigInt64(1, BigInt(us)));
  const control = op => message(6, 5, v => v.setUint8(1, op));
  const BYE = message(8, 0);

  // Null for a type this version does not know. Throws for damaged messages.
  function parse(data) {
    const view = new DataView(data.buffer, data.byteOffset, data.byteLength);
    const number = at => Number(view.getBigInt64(at));
    switch (view.getUint8(0)) {
      case 1: return { type: 'hello', text: new TextDecoder().decode(data.subarray(1, 201)) };
      case 2: {
        const [width, height, rotation, size] = [1, 3, 5, 7].map(at => view.getUint16(at));
        const sps = data.slice(9, 9 + size), rest = view.getUint16(9 + size);
        const pps = data.slice(11 + size, 11 + size + rest);
        if (![0, 90, 180, 270].includes(rotation) || width < 16 || width > 4096 || height < 16 || height > 4096 ||
            !size || !rest || pps.length !== rest) throw new Error('Damaged message from the phone.');
        return { type: 'config', width, height, rotation, sps, pps };
      }
      case 3: return { type: 'video', number: view.getUint32(1), captureUs: number(5),
        key: view.getUint8(13) === 1, data: data.subarray(14) };
      case 5: return { type: 'pong', sentUs: number(1), phoneUs: number(9) };
      case 8: return { type: 'bye' };
      default: return null;
    }
  }

  // Converts phone clock times to this computer's. The fastest reply has the smallest error.
  class Clock {
    samples = [];
    add(sent, phone, received) {
      if (received < sent) return;
      if (this.samples.length === 40) this.samples.shift();
      this.samples.push([received - sent, phone - (sent + Math.trunc((received - sent) / 2))]);
    }
    laptopUs(phoneUs) {
      if (!this.samples.length) return null;
      return phoneUs - this.samples.reduce((a, b) => (b[0] < a[0] ? b : a))[1];
    }
  }

  // Lets each picture out a fixed time after it was taken, so an uneven Wi-Fi does not show.
  class Pacer {
    delayUs = 0;
    waiting = new Set();
    constructor(out, now) { this.out = out; this.now = now; }
    add(frame, captureUs) {
      const entry = { frame, captureUs };
      const wait = (captureUs + this.delayUs - this.now()) / 1000;
      const release = () => {
        this.waiting.delete(entry);
        if (captureUs <= (this.last ?? -Infinity)) { frame.close(); return; }
        this.last = captureUs;
        this.out(frame);
      };
      if (wait <= 1) { release(); return; }
      this.waiting.add(entry);
      entry.timer = setTimeout(release, wait);
    }
    clear() {
      for (const { timer, frame } of this.waiting) { clearTimeout(timer); frame.close(); }
      this.waiting.clear();
      this.last = undefined;
    }
  }

  // Decodes, turns upright and hands pictures out.
  class Pictures {
    rotation = 0;
    locked = false;
    needsKey = true;
    turns = new Map(); // capture time -> rotation, for pictures inside the decoder
    constructor(out, askForKey) {
      this.out = out;
      this.askForKey = askForKey;
      this.pacer = new Pacer(picture => this.show(picture.frame, picture.rotation), Link.nowUs);
      // The recorder needs pictures while the phone is away.
      this.holder = setInterval(() => {
        if (this.canvas && performance.now() - this.shown > 400) this.emit();
      }, 200);
    }
    configure({ rotation, width, height, sps, pps }) {
      // A recording has one size. Half a turn keeps it.
      if (!this.locked || rotation % 180 === this.rotation % 180) this.rotation = rotation;
      const description = bytes([1, sps[1], sps[2], sps[3], 0xff, 0xe1, sps.length >> 8, sps.length & 255], sps,
        [1, pps.length >> 8, pps.length & 255], pps);
      const same = this.config && hex(this.config.description) === hex(description);
      this.config = { codec: 'avc1.' + hex(sps.subarray(1, 4)), codedWidth: width, codedHeight: height,
        description, optimizeForLatency: true };
      if (!same) this.closeDecoder();
    }
    video(data, key, captureUs) {
      if (!this.config || (this.needsKey && !key)) return;
      try {
        if (!this.decoder) {
          const decoder = new VideoDecoder({
            output: frame => {
              if (decoder !== this.decoder) { frame.close(); return; }
              // The two cameras of a phone are turned differently. A picture keeps the angle it was
              // taken with, although the other camera may already be on when it is shown.
              const time = frame.timestamp, rotation = this.turns.get(time) ?? this.rotation;
              for (const old of this.turns.keys()) if (old <= time) this.turns.delete(old);
              this.pacer.add({ frame, rotation, close: () => frame.close() }, time);
            },
            error: () => { if (decoder === this.decoder) this.damaged(); },
          });
          this.decoder = decoder;
          decoder.configure(this.config);
        }
        this.turns.set(captureUs, this.rotation);
        this.decoder.decode(new EncodedVideoChunk({ type: key ? 'key' : 'delta', timestamp: captureUs, data }));
        this.needsKey = false;
      } catch { this.damaged(); }
    }
    // A damaged picture spoils the ones that depend on it. Start again from a full one.
    damaged() { this.closeDecoder(); this.askForKey(); }
    closeDecoder() {
      const old = this.decoder;
      this.decoder = null;
      this.needsKey = true;
      this.turns.clear();
      try { old?.close(); } catch {}
    }
    show(frame, rotation) {
      const side = rotation % 180 !== 0;
      const w = side ? frame.displayHeight : frame.displayWidth, h = side ? frame.displayWidth : frame.displayHeight;
      if (!this.canvas) {
        this.canvas = new OffscreenCanvas(w, h);
        this.ctx = this.canvas.getContext('2d', { alpha: false });
      }
      if (this.canvas.width !== w) this.canvas.width = w;
      if (this.canvas.height !== h) this.canvas.height = h;
      if (this.size !== `${w}x${h}`) { this.size = `${w}x${h}`; this.resized?.(w, h); }
      this.ctx.setTransform(1, 0, 0, 1, w / 2, h / 2);
      this.ctx.rotate(rotation * Math.PI / 180);
      this.ctx.drawImage(frame, -frame.displayWidth / 2, -frame.displayHeight / 2);
      frame.close();
      this.emit();
    }
    emit() {
      this.shown = performance.now();
      this.out(new VideoFrame(this.canvas, { timestamp: Math.round(this.shown * 1000) }));
    }
    close() { clearInterval(this.holder); this.pacer.clear(); this.closeDecoder(); }
  }

  /** One pairing: shows a code, waits for the phone, and lets it return after a drop. */
  class Link {
    static nowUs() { return Math.round(performance.now() * 1000); }

    constructor({ report, pictures, laptop = 'Browser', open = url => new WebSocket(url),
      lifetime = LIFETIME_MS, silence = SILENCE_MS, retry = 1000 }) {
      Object.assign(this, { report, pictures, laptop, open, lifetime, silence, retry });
      this.session = random(8);
      this.key = random(32);
      this.id = 'phone:' + hex(this.session);
      this.name = 'recedit-' + hex(random(4));
      this.port = 49152 + (new DataView(random(2).buffer).getUint16(0) & 16383);
    }

    get code() {
      const key = btoa(String.fromCharCode(...this.key)).replaceAll('+', '-').replaceAll('/', '_').replaceAll('=', '');
      return `recedit://camera?v=${VERSION}&s=${hex(this.session)}&k=${key}&n=${this.name}&p=${this.port}`;
    }

    start() {
      this.report({ state: 'waiting', code: this.code, expiresInMs: this.lifetime });
      this.search();
    }

    /** Tries until the phone answers, or the time is over. */
    search() {
      const turn = this.turn = (this.turn ?? 0) + 1;
      clearTimeout(this.deadline);
      this.deadline = setTimeout(() => {
        if (turn !== this.turn || this.connected) return;
        const was = this.device;
        this.end();
        this.report(was ? this.lost(was) : { state: 'expired' });
      }, this.lifetime);
      this.dial(turn);
    }

    lost(device) {
      return { state: 'lost', deviceName: device,
        message: 'The phone disconnected. Show a new code to connect it again.' };
    }

    dial(turn) {
      if (turn !== this.turn) return;
      let done = false;
      const failed = () => {
        if (done) return;
        done = true;
        clearTimeout(limit);
        try { socket?.close(); } catch {}
        if (socket && socket === this.socket) this.socket = null;
        if (turn === this.turn) setTimeout(() => this.dial(turn), this.retry);
      };
      // Generous: the browser may be asking the user for permission.
      const limit = setTimeout(failed, 20000);
      let socket;
      try { socket = this.open(`ws://${this.name}.local:${this.port}/camera`); } catch { failed(); return; }
      this.socket = socket;
      socket.binaryType = 'arraybuffer';
      const peer = { step: 0 };
      let queue = Promise.resolve();
      // In order, although every step waits for the browser's cryptography.
      socket.onmessage = event => {
        queue = queue.then(async () => {
          if (turn !== this.turn || socket !== this.socket) return;
          await this.receive(new Uint8Array(event.data), peer, socket);
          if (peer.step === 2 && !done) { done = true; clearTimeout(limit); }
        }).catch(() => { if (done) this.dropped(turn); else failed(); });
      };
      socket.onclose = socket.onerror = () => { queue = queue.then(() => { if (done) this.dropped(turn); else failed(); }); };
    }

    async receive(data, peer, socket) {
      if (peer.step === 0) {
        if (data.length !== 29 || MAGIC.some((b, i) => data[i] !== b) || hex(data.subarray(5, 13)) !== hex(this.session)) {
          throw new Error('Not the phone that scanned the code.');
        }
        const ours = random(16), theirs = data.slice(13);
        socket.send(bytes(MAGIC, [VERSION], ours));
        if (data[4] !== VERSION) {
          const place = data[4] > VERSION ? 'Reload this page to update RECedit' : 'Update RECedit on your phone';
          this.report({ state: 'waiting', code: this.code, message: place + ', then scan again.' });
          throw new Error('Other version');
        }
        const pair = await keys(this.key, this.session, theirs, ours);
        peer.comeback = await comeback(this.key, this.session, theirs, ours);
        peer.incoming = await cipher(pair.phone);
        this.outgoing = await cipher(pair.laptop);
        peer.step = 1;
        return;
      }
      // Opening it proves that this phone read the code.
      const next = parse(await peer.incoming.open(data));
      this.heard = performance.now();
      if (peer.step === 1) {
        if (next?.type !== 'hello') throw new Error('Unexpected first message.');
        peer.step = 2;
        this.accept(next.text, peer.comeback);
        return;
      }
      if (next?.type === 'config') this.pictures.configure(next);
      else if (next?.type === 'video') {
        const now = Link.nowUs();
        // Never later than now: a wrong clock must not freeze the picture.
        const time = Math.min(this.clock.laptopUs(next.captureUs) ?? now, now);
        this.pictures.video(next.data, next.key, time);
      } else if (next?.type === 'pong') this.clock.add(next.sentUs, next.phoneUs, Link.nowUs());
      else if (next?.type === 'bye') {
        const device = this.device;
        this.end();
        this.report(this.lost(device));
      }
    }

    accept(name, comeback) {
      clearTimeout(this.deadline);
      if (!this.device) {
        this.device = name.replace(/[\u0000-\u001f\u007f]/g, '').trim().slice(0, 60) || 'Phone';
        // The code is used up. Only this phone knows how to return.
        ({ session: this.session, key: this.key } = comeback);
      }
      this.connected = true;
      this.clock = new Clock();
      this.pictures.needsKey = true;
      this.send(bytes([1], text.encode(this.laptop)));
      const turn = this.turn;
      this.pinger = setInterval(() => {
        if (performance.now() - this.heard > this.silence) this.dropped(turn);
        else this.send(ping(Link.nowUs()));
      }, 250);
      this.send(control(1));
      this.report({ state: 'connected', cameraId: this.id, deviceName: this.device });
    }

    // In order: the counter in each packet must match the order on the wire.
    send(data) {
      const { socket, outgoing } = this;
      this.sending = (this.sending ?? Promise.resolve()).then(async () => {
        const sealed = await outgoing.seal(data);
        if (socket?.readyState === 1) socket.send(sealed);
      }).catch(() => {});
      return this.sending;
    }

    switchCamera() { if (this.connected) this.send(control(2)); }

    disconnectSocket() {
      clearInterval(this.pinger);
      this.connected = false;
      const old = this.socket;
      this.socket = null;
      if (old) { old.onmessage = old.onclose = old.onerror = null; try { old.close(); } catch {} }
    }

    dropped(turn) {
      if (turn !== this.turn || !this.connected) return;
      this.disconnectSocket();
      this.report({ state: 'reconnecting', cameraId: this.id, deviceName: this.device });
      this.search();
    }

    end() {
      this.turn = (this.turn ?? 0) + 1;
      clearTimeout(this.deadline);
      this.disconnectSocket();
    }

    /** The user stopped here. */
    async stop() {
      if (this.connected) await Promise.race([this.send(BYE), new Promise(r => setTimeout(r, 300))]);
      this.end();
    }
  }

  return { Link, Pictures, Pacer, Clock, keys, comeback, cipher, parse, ping, control, BYE };
})();

if (typeof WorkerGlobalScope !== 'undefined' && globalThis instanceof WorkerGlobalScope) {
  const { Link, Pictures } = globalThis.RECeditPhoneLink;
  let link = null, writer = null;
  const pictures = new Pictures(
    frame => { if (writer) writer.write(frame).catch(() => {}); else frame.close(); },
    () => link?.send(globalThis.RECeditPhoneLink.control(1)),
  );
  pictures.resized = (width, height) => globalThis.postMessage({ size: { width, height } });
  globalThis.onmessage = async ({ data }) => {
    switch (data.do) {
      case 'start':
        writer = data.output.getWriter();
        link = new Link({ report: status => globalThis.postMessage(status), pictures, laptop: data.laptop });
        link.start();
        break;
      case 'switch': link?.switchCamera(); break;
      case 'lock': pictures.locked = data.on; break;
      case 'delay': pictures.pacer.delayUs = data.ms * 1000; break;
      case 'leave': await link?.stop(); break;
      case 'stop':
        await link?.stop();
        pictures.close();
        globalThis.postMessage({ closed: true });
        break;
    }
  };
}
