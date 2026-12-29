// Reads the pictures of a movie file in order with WebCodecs, so an export does not
// seek a <video> element for every frame. open() returns null for anything it does not
// fully understand; the caller then seeks a <video> element instead.
globalThis.RECeditFrames = (() => {
  const WINDOW = 1 << 20;

  // Small reads from a large file, one window in memory at a time.
  class Reader {
    constructor(blob) { this.blob = blob; this.start = 0; this.bytes = new Uint8Array(0); }
    async at(offset, length) {
      if (offset < this.start || offset + length > this.start + this.bytes.length) {
        this.bytes = new Uint8Array(await this.blob.slice(offset, offset + Math.max(length, WINDOW)).arrayBuffer());
        this.start = offset;
      }
      return this.bytes.subarray(offset - this.start, offset - this.start + length);
    }
  }

  const uint = bytes => bytes.reduce((n, b) => n * 256 + b, 0);
  const text = bytes => String.fromCharCode(...bytes);
  const hex = n => n.toString(16).padStart(2, '0');

  // The colour codes shared by WebM and MP4, or null for HDR and rare spaces.
  function colorSpace(primaries, transfer, matrix, fullRange) {
    const space = {
      primaries: { 1: 'bt709', 5: 'bt470bg', 6: 'smpte170m' }[primaries],
      transfer: { 1: 'bt709', 6: 'smpte170m', 13: 'iec61966-2-1' }[transfer],
      matrix: { 1: 'bt709', 5: 'bt470bg', 6: 'smpte170m' }[matrix],
      fullRange,
    };
    return space.primaries && space.transfer && space.matrix ? space : null;
  }

  // ---- WebM ----
  // A variable-length integer: [value, byte length]. Element ids keep their marker bit.
  function vint(bytes, at, keepMarker) {
    const first = bytes[at];
    if (!first) return null;
    const length = Math.clz32(first) - 23;
    if (at + length > bytes.length) return null;
    let value = keepMarker ? first : first & (0xff >> length);
    let unknown = !keepMarker && value === (0xff >> length);
    for (let i = 1; i < length; i++) {
      value = value * 256 + bytes[at + i];
      unknown &&= bytes[at + i] === 0xff;
    }
    return [unknown ? Infinity : value, length];
  }

  const EBML = { segment: 0x18538067, cluster: 0x1f43b675, info: 0x1549a966, scale: 0x2ad7b1, tracks: 0x1654ae6b,
    entry: 0xae, clusterTime: 0xe7, simpleBlock: 0xa3, blockGroup: 0xa0, block: 0xa1, reference: 0xfb };
  // Elements whose children are read as if they were next to them.
  const OPEN = new Set([EBML.segment, EBML.cluster, EBML.info, EBML.tracks, EBML.blockGroup]);

  function webmTrack(bytes) {
    const track = {};
    const walk = (at, end) => {
      while (at < end) {
        const id = vint(bytes, at, true);
        const size = id && vint(bytes, at + id[1]);
        if (!size) return;
        const from = at + id[1] + size[1];
        const body = bytes.subarray(from, from + size[0]);
        if (id[0] === 0xe0 || id[0] === 0x55b0) walk(from, from + size[0]);
        if (id[0] === 0x55b0) track.color = true;
        if (id[0] === 0x55b1) track.matrix = uint(body);
        if (id[0] === 0x55b9) track.range = uint(body);
        if (id[0] === 0x55ba) track.transfer = uint(body);
        if (id[0] === 0x55bb) track.primaries = uint(body);
        if (id[0] === 0xd7) track.number = uint(body);
        if (id[0] === 0x83) track.type = uint(body);
        if (id[0] === 0x86) track.codec = text(body).replace(/\0+$/, '');
        if (id[0] === 0x6d80) track.encoded = true;
        at = from + size[0];
      }
    };
    walk(0, bytes.length);
    return track;
  }

  async function indexWebm(reader, size) {
    let at = 0, scale = 1e6, clusterTime = 0, video = null, group = null;
    const samples = [];
    while (at < size) {
      const head = await reader.at(at, 12);
      const id = vint(head, 0, true);
      const length = id && vint(head, id[1]);
      if (!length) break; // the recording stopped here
      const from = at + id[1] + length[1];
      if (OPEN.has(id[0])) {
        if (id[0] === EBML.blockGroup) group = null;
        at = from;
        continue;
      }
      if (from + length[0] > size) break;
      if (id[0] === EBML.scale) scale = uint(await reader.at(from, length[0]));
      if (id[0] === EBML.clusterTime) clusterTime = uint(await reader.at(from, length[0]));
      if (id[0] === EBML.entry) {
        const track = webmTrack(await reader.at(from, length[0]));
        if (track.type === 1) {
          if (video) return null;
          video = track;
        }
      }
      if (id[0] === EBML.reference && group) group.key = false;
      if (id[0] === EBML.simpleBlock || id[0] === EBML.block) {
        const block = await reader.at(from, Math.min(length[0], 12));
        const track = vint(block, 0);
        if (video && track[0] === video.number) {
          const flags = block[track[1] + 2];
          if (flags & 0x06) return null; // several frames in one block
          const time = (block[track[1]] << 24 >> 16) | block[track[1] + 1];
          const skip = track[1] + 3;
          const sample = { offset: from + skip, size: length[0] - skip,
            time: Math.round((clusterTime + time) * scale / 1000), key: id[0] === EBML.block || !!(flags & 0x80) };
          samples.push(sample);
          group = sample;
        }
      }
      at = from + length[0];
    }
    if (!video || video.encoded || !samples.length) return null;
    const config = { codec: { V_VP8: 'vp8', V_VP9: 'vp09.00.51.08' }[video.codec] };
    if (video.color) {
      config.colorSpace = colorSpace(video.primaries, video.transfer, video.matrix, video.range === 2);
      if (!config.colorSpace) return null;
    }
    const first = (await reader.at(samples[0].offset, 1))[0];
    if (!config.codec || (video.codec === 'V_VP9' && first & 0x30)) return null; // only 8-bit 4:2:0
    return { config, samples };
  }

  // ---- MP4 and MOV ----
  function boxes(bytes) {
    const view = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength);
    const found = [];
    for (let at = 0; at + 8 <= bytes.length;) {
      const size = view.getUint32(at) || bytes.length - at;
      if (size < 8 || at + size > bytes.length) break;
      found.push({ type: text(bytes.subarray(at + 4, at + 8)), body: bytes.subarray(at + 8, at + size) });
      at += size;
    }
    return found;
  }
  const child = (bytes, ...path) => path.reduce((b, type) => b && boxes(b).find(x => x.type === type)?.body, bytes);

  function mp4Track(trak) {
    const u32 = (b, at) => new DataView(b.buffer, b.byteOffset).getUint32(at);
    const i32 = (b, at) => new DataView(b.buffer, b.byteOffset).getInt32(at);
    // A rotated or scaled picture is left to the browser.
    const header = child(trak, 'tkhd');
    const matrix = header[0] ? 52 : 40;
    const identity = [0x10000, 0, 0, 0, 0x10000, 0, 0, 0, 0x40000000];
    if (identity.some((v, i) => i32(header, matrix + i * 4) !== v)) return null;
    const media = child(trak, 'mdia', 'mdhd');
    const timescale = u32(media, media[0] ? 20 : 12);
    let shift = 0;
    const edits = child(trak, 'edts', 'elst');
    if (edits) {
      if (edits[0] || u32(edits, 4) !== 1 || i32(edits, 12) < 0 || u32(edits, 16) !== 0x10000) return null;
      shift = i32(edits, 12);
    }
    const table = child(trak, 'mdia', 'minf', 'stbl');
    const entries = child(table, 'stsd');
    if (u32(entries, 4) !== 1) return null;
    const entry = boxes(entries.subarray(8))[0];
    if (entry?.type !== 'avc1') return null;
    const extra = boxes(entry.body.subarray(78));
    const avcC = extra.find(b => b.type === 'avcC')?.body;
    const aspect = extra.find(b => b.type === 'pasp')?.body;
    if (!avcC || (aspect && u32(aspect, 0) !== u32(aspect, 4))) return null;
    const config = { codec: 'avc1.' + hex(avcC[1]) + hex(avcC[2]) + hex(avcC[3]), description: avcC.slice() };
    const color = extra.find(b => b.type === 'colr')?.body;
    if (color) {
      const code = at => color[at] * 256 + color[at + 1];
      config.colorSpace = colorSpace(code(4), code(6), code(8), text(color.subarray(0, 4)) === 'nclx' && color[10] > 127);
      if (!config.colorSpace) return null;
    }

    const sizes = child(table, 'stsz');
    const count = u32(sizes, 8);
    const samples = Array.from({ length: count }, (_, i) => ({ size: u32(sizes, 4) || u32(sizes, 12 + i * 4), key: true }));
    const long = child(table, 'co64');
    const chunks = long || child(table, 'stco');
    const runs = child(table, 'stsc');
    let next = 0;
    for (let chunk = 0, run = 0; chunk < u32(chunks, 4) && next < count; chunk++) {
      if (run + 1 < u32(runs, 4) && u32(runs, 8 + (run + 1) * 12) === chunk + 1) run++;
      let offset = long ? u32(chunks, 8 + chunk * 8) * 2 ** 32 + u32(chunks, 12 + chunk * 8) : u32(chunks, 8 + chunk * 4);
      for (let i = u32(runs, 12 + run * 12); i > 0 && next < count; i--) {
        samples[next].offset = offset;
        offset += samples[next++].size;
      }
    }
    // Run-length tables of [sample count, value].
    const each = (table, visit) => {
      for (let i = 0, sample = 0; i < u32(table, 4); i++) {
        for (let n = u32(table, 8 + i * 8); n > 0 && sample < count; n--) visit(samples[sample++], i32(table, 12 + i * 8));
      }
    };
    let time = -shift;
    each(child(table, 'stts'), (sample, delta) => { sample.time = time; time += delta; });
    const reorder = child(table, 'ctts');
    if (reorder) each(reorder, (sample, offset) => { sample.time += offset; });
    const keys = child(table, 'stss');
    if (keys) {
      for (const sample of samples) sample.key = false;
      for (let i = 0; i < u32(keys, 4); i++) samples[u32(keys, 8 + i * 4) - 1].key = true;
    }
    for (const sample of samples) sample.time = Math.round(sample.time * 1e6 / timescale);
    return next === count && count ? { config, samples } : null;
  }

  async function indexMp4(reader, size) {
    let movie = null;
    for (let at = 0; at + 8 <= size;) {
      const head = await reader.at(at, 16);
      let length = uint(head.subarray(0, 4));
      const type = text(head.subarray(4, 8));
      const start = length === 1 ? 16 : 8;
      if (length === 1) length = uint(head.subarray(8, 16));
      if (length === 0) length = size - at;
      if (length < start || type === 'moof') return null; // fragments have no complete index
      if (type === 'moov') movie = (await reader.at(at + start, length - start)).slice();
      at += length;
    }
    if (!movie || child(movie, 'mvex')) return null;
    const video = boxes(movie).filter(b => b.type === 'trak')
      .filter(b => text(child(b.body, 'mdia', 'hdlr').subarray(8, 12)) === 'vide');
    return video.length === 1 ? mp4Track(video[0].body) : null;
  }

  // ---- Decoding ----
  class Cursor {
    constructor(movie) { this.movie = movie; this.reader = new Reader(movie.blob); this.ready = []; this.next = 0; }

    #restart(key) {
      this.close();
      const ready = this.ready = [];
      this.error = null;
      this.ended = false;
      this.decoder = new VideoDecoder({
        output: frame => {
          if (ready !== this.ready || frame.timestamp < this.wanted) frame.close();
          else ready.push(frame);
          this.wake?.();
        },
        error: error => { if (ready === this.ready) this.error = error; this.wake?.(); },
      });
      this.decoder.addEventListener('dequeue', () => this.wake?.());
      this.decoder.configure(this.movie.config);
      this.next = key;
    }

    // The picture shown at `seconds`. It stays valid until the next call.
    async frameAt(seconds) {
      const { samples, shown } = this.movie;
      // File times are rounded, so a frame may start up to a millisecond "late".
      const time = seconds * 1e6 + 1000;
      let low = 0;
      for (let high = shown.length; high - low > 1;) {
        const middle = (low + high) >> 1;
        if (samples[shown[middle]].time <= time) low = middle; else high = middle;
      }
      const index = shown[low];
      const wanted = samples[index].time;
      if (this.ready[0]?.timestamp === wanted) return this.ready[0];
      let key = index;
      while (key > 0 && !(samples[key].key && samples[key].time <= wanted)) key--;
      const back = !this.decoder || wanted < this.wanted;
      this.wanted = wanted;
      if (back || this.next < key) this.#restart(key);
      while (this.ready[0]?.timestamp < wanted) this.ready.shift().close();
      while (!this.ready.length) {
        if (this.error) throw this.error;
        const changed = new Promise(resolve => { this.wake = resolve; });
        if (this.next < samples.length && this.decoder.decodeQueueSize < 8) {
          const sample = samples[this.next++];
          const data = await this.reader.at(sample.offset, sample.size);
          if (data.length < sample.size) throw new Error('Incomplete video file.');
          this.decoder.decode(new EncodedVideoChunk({ type: sample.key ? 'key' : 'delta', timestamp: sample.time, data }));
        } else if (this.next < samples.length) {
          await changed;
        } else if (!this.ended) {
          this.ended = true;
          await this.decoder.flush();
        } else {
          throw new Error('Missing video frame.');
        }
      }
      return this.ready[0];
    }

    close() {
      for (const frame of this.ready) frame.close();
      this.ready = [];
      if (this.decoder && this.decoder.state !== 'closed') this.decoder.close();
      this.decoder = null;
    }
  }

  async function open(blob) {
    if (!globalThis.VideoDecoder) return null;
    try {
      const reader = new Reader(blob);
      const webm = uint(await reader.at(0, 4)) === 0x1a45dfa3;
      const movie = await (webm ? indexWebm : indexMp4)(reader, blob.size);
      if (!movie || !movie.samples[0].key || !(await VideoDecoder.isConfigSupported(movie.config)).supported) return null;
      movie.blob = blob;
      movie.shown = movie.samples.map((_, i) => i).sort((a, b) => movie.samples[a].time - movie.samples[b].time);
      return movie;
    } catch {
      return null;
    }
  }

  // The movies of one export. Clips cut from one file continue on the same decoder.
  function createSession() {
    const movies = new Map(); // file name -> movie or null
    const cursors = new Map(); // clip or source id -> { file, cursor }
    let idle = [];
    return {
      async add(file, load) {
        if (!movies.has(file)) {
          const blob = await load();
          movies.set(file, blob && await open(blob));
        }
        return !!movies.get(file);
      },
      // Lets decoders of clips that ended serve the next ones.
      keep(ids) {
        for (const [id, use] of cursors) {
          if (ids.has(id)) continue;
          cursors.delete(id);
          idle.push(use);
        }
      },
      async frameAt(id, file, seconds) {
        const movie = movies.get(file);
        if (!movie) return null;
        let use = cursors.get(id);
        if (!use) {
          const at = idle.findIndex(x => x.file === file);
          use = at < 0 ? { file, cursor: new Cursor(movie) } : idle.splice(at, 1)[0];
          cursors.set(id, use);
        }
        try {
          return await use.cursor.frameAt(seconds);
        } catch {
          movies.set(file, null); // seek this file from here on
          return null;
        }
      },
      close() {
        for (const { cursor } of [...cursors.values(), ...idle]) cursor.close();
        cursors.clear();
        idle = [];
      },
    };
  }

  return { open, createSession, Cursor };
})();
