// Lightweight pure-JS ISO BMFF (MP4) muxer for WebCodecs EncodedVideoChunk (H.264/avcC)
// and EncodedAudioChunk (AAC/esds). Generates genuine, spec-compliant MP4 files locally
// without FFmpeg, remote services, or WebM-renamed-to-MP4 hacks.
globalThis.FrameCastMp4Muxer = (() => {
  function u32(v) {
    return new Uint8Array([(v >>> 24) & 255, (v >>> 16) & 255, (v >>> 8) & 255, v & 255]);
  }
  function i32(v) { return u32(v | 0); }
  function u16(v) { return new Uint8Array([(v >>> 8) & 255, v & 255]); }
  function str(s) { return new Uint8Array([...s].map(c => c.charCodeAt(0))); }
  function concat(...arrays) {
    const total = arrays.reduce((n, a) => n + a.byteLength, 0);
    const out = new Uint8Array(total);
    let offset = 0;
    for (const a of arrays) {
      out.set(a instanceof Uint8Array ? a : new Uint8Array(a), offset);
      offset += a.byteLength;
    }
    return out;
  }
  function box(type, ...payloads) {
    const body = concat(...payloads);
    return concat(u32(8 + body.byteLength), str(type), body);
  }
  function fullBox(type, version, flags, ...payloads) {
    return box(
      type,
      new Uint8Array([version & 255, (flags >>> 16) & 255, (flags >>> 8) & 255, flags & 255]),
      ...payloads,
    );
  }

  function createMuxer({ width, height, fps = 30, sampleRate = 48000, channels = 2, hasAudio = true }) {
    const videoSamples = []; // { data: Uint8Array, timestampUs, durationUs, key }
    const audioSamples = []; // { data: Uint8Array, timestampUs, durationUs }
    let videoDescription = null; // avcC box bytes from WebCodecs VideoEncoder meta
    let audioDescription = null; // AudioSpecificConfig bytes from WebCodecs AudioEncoder meta

    const videoTimescale = 90000;
    const audioTimescale = sampleRate;
    const defaultVideoDelta = Math.round(videoTimescale / Math.max(1, fps));

    return {
      addVideoChunk(chunk, meta) {
        if (meta?.decoderConfig?.description && !videoDescription) {
          videoDescription = new Uint8Array(meta.decoderConfig.description);
        }
        const buf = new Uint8Array(chunk.byteLength);
        chunk.copyTo(buf);
        videoSamples.push({
          data: buf,
          timestampUs: chunk.timestamp,
          durationUs: chunk.duration || Math.round(1e6 / fps),
          key: chunk.type === 'key',
        });
      },
      addAudioChunk(chunk, meta) {
        if (!hasAudio) return;
        if (meta?.decoderConfig?.description && !audioDescription) {
          audioDescription = new Uint8Array(meta.decoderConfig.description);
        }
        const buf = new Uint8Array(chunk.byteLength);
        chunk.copyTo(buf);
        audioSamples.push({
          data: buf,
          timestampUs: chunk.timestamp,
          durationUs: chunk.duration || Math.round((1024 / sampleRate) * 1e6),
        });
      },
      finalize() {
        const useAudio = hasAudio && audioSamples.length > 0;
        const ftyp = box('ftyp', str('isom'), u32(0x200), str('isom'), str('iso2'), str('avc1'), str('mp41'));

        // Lay out chunks inside mdat sequentially (video chunks, then audio chunks).
        const mdatChunks = [];
        let cursor = 0;
        const videoOffsets = [];
        for (const s of videoSamples) {
          videoOffsets.push(cursor);
          mdatChunks.push(s.data);
          cursor += s.data.byteLength;
        }
        const audioOffsets = [];
        if (useAudio) {
          for (const s of audioSamples) {
            audioOffsets.push(cursor);
            mdatChunks.push(s.data);
            cursor += s.data.byteLength;
          }
        }
        const mdatPayloadSize = cursor;
        const mdatHeaderSize = 8;

        const videoDurTicks = videoSamples.reduce(
          (sum, s) => sum + Math.max(1, Math.round((s.durationUs / 1e6) * videoTimescale)),
          0,
        ) || defaultVideoDelta;
        const videoDurMs = Math.round((videoDurTicks / videoTimescale) * 1000);
        const audioDurTicks = useAudio
          ? audioSamples.reduce(
              (sum, s) => sum + Math.max(1, Math.round((s.durationUs / 1e6) * audioTimescale)),
              0,
            )
          : 0;
        const audioDurMs = useAudio ? Math.round((audioDurTicks / audioTimescale) * 1000) : 0;
        const movieTimescale = 1000;
        const movieDuration = Math.max(videoDurMs, audioDurMs, 1);

        function buildStts(samples, timescale, fallbackDelta) {
          const entries = [];
          for (const s of samples) {
            const delta = Math.max(1, Math.round((s.durationUs / 1e6) * timescale)) || fallbackDelta;
            if (entries.length && entries[entries.length - 1].delta === delta) {
              entries[entries.length - 1].count++;
            } else {
              entries.push({ count: 1, delta });
            }
          }
          const parts = [u32(entries.length)];
          for (const e of entries) parts.push(u32(e.count), u32(e.delta));
          return fullBox('stts', 0, 0, ...parts);
        }

        function buildStsz(samples) {
          const parts = [u32(0), u32(samples.length)];
          for (const s of samples) parts.push(u32(s.data.byteLength));
          return fullBox('stsz', 0, 0, ...parts);
        }

        function buildStsc() {
          return fullBox('stsc', 0, 0, u32(1), u32(1), u32(1), u32(1));
        }

        function buildStco(offsets, baseOffset) {
          const parts = [u32(offsets.length)];
          for (const off of offsets) parts.push(u32(baseOffset + off));
          return fullBox('stco', 0, 0, ...parts);
        }

        function buildStss(samples) {
          const keys = [];
          for (let i = 0; i < samples.length; i++) {
            if (samples[i].key) keys.push(i + 1);
          }
          if (!keys.length) keys.push(1);
          const parts = [u32(keys.length)];
          for (const k of keys) parts.push(u32(k));
          return fullBox('stss', 0, 0, ...parts);
        }

        function buildEsds(asc) {
          const config = asc && asc.byteLength ? asc : new Uint8Array([0x11, 0x90]); // AAC-LC 48kHz stereo
          const decSpecific = concat(new Uint8Array([0x05, config.byteLength]), config);
          const decConfigPayload = concat(
            new Uint8Array([0x40, 0x15, 0x00, 0x00, 0x00]),
            u32(192000),
            u32(192000),
            decSpecific,
          );
          const decConfig = concat(new Uint8Array([0x04, decConfigPayload.byteLength]), decConfigPayload);
          const slConfig = new Uint8Array([0x06, 0x01, 0x02]);
          const esPayload = concat(
            u16(2),
            new Uint8Array([0x00]),
            decConfig,
            slConfig,
          );
          const esDesc = concat(new Uint8Array([0x03, esPayload.byteLength]), esPayload);
          return fullBox('esds', 0, 0, esDesc);
        }

        function buildMoov(mdatDataStart) {
          const matrix = concat(
            u32(0x00010000), u32(0), u32(0),
            u32(0), u32(0x00010000), u32(0),
            u32(0), u32(0), u32(0x40000000),
          );
          const mvhd = fullBox(
            'mvhd', 0, 0,
            u32(0), u32(0),
            u32(movieTimescale),
            u32(movieDuration),
            u32(0x00010000),
            u16(0x0100),
            new Uint8Array(10),
            matrix,
            new Uint8Array(24),
            u32(useAudio ? 3 : 2),
          );

          // Video track
          const avcC = videoDescription ? box('avcC', videoDescription) : new Uint8Array(0);
          const avc1 = box(
            'avc1',
            new Uint8Array(6),
            u16(1),
            new Uint8Array(16),
            u16(width),
            u16(height),
            u32(0x00480000),
            u32(0x00480000),
            u32(0),
            u16(1),
            new Uint8Array(32),
            u16(0x0018),
            i32(-1).subarray(2),
            avcC,
          );
          const vStbl = box(
            'stbl',
            fullBox('stsd', 0, 0, u32(1), avc1),
            buildStts(videoSamples, videoTimescale, defaultVideoDelta),
            buildStss(videoSamples),
            buildStsc(),
            buildStsz(videoSamples),
            buildStco(videoOffsets, mdatDataStart),
          );
          const vMinf = box(
            'minf',
            fullBox('vmhd', 0, 1, u16(0), u16(0), u16(0), u16(0)),
            box('dinf', fullBox('dref', 0, 0, u32(1), fullBox('url ', 0, 1))),
            vStbl,
          );
          const vMdia = box(
            'mdia',
            fullBox('mdhd', 0, 0, u32(0), u32(0), u32(videoTimescale), u32(videoDurTicks), u16(0x55c4), u16(0)),
            fullBox('hdlr', 0, 0, u32(0), str('vide'), new Uint8Array(12), str('FrameCast Video\0')),
            vMinf,
          );
          const vTrak = box(
            'trak',
            fullBox(
              'tkhd', 0, 3,
              u32(0), u32(0), u32(1), u32(0), u32(videoDurMs),
              new Uint8Array(8), u16(0), u16(0), u16(0), u16(0),
              matrix,
              u32(width << 16), u32(height << 16),
            ),
            vMdia,
          );

          const tracks = [vTrak];
          if (useAudio) {
            const mp4a = box(
              'mp4a',
              new Uint8Array(6),
              u16(1),
              new Uint8Array(8),
              u16(channels),
              u16(16),
              u16(0),
              u16(0),
              u32(sampleRate << 16),
              buildEsds(audioDescription),
            );
            const aStbl = box(
              'stbl',
              fullBox('stsd', 0, 0, u32(1), mp4a),
              buildStts(audioSamples, audioTimescale, 1024),
              buildStsc(),
              buildStsz(audioSamples),
              buildStco(audioOffsets, mdatDataStart),
            );
            const aMinf = box(
              'minf',
              fullBox('smhd', 0, 0, u16(0), u16(0)),
              box('dinf', fullBox('dref', 0, 0, u32(1), fullBox('url ', 0, 1))),
              aStbl,
            );
            const aMdia = box(
              'mdia',
              fullBox('mdhd', 0, 0, u32(0), u32(0), u32(audioTimescale), u32(audioDurTicks), u16(0x55c4), u16(0)),
              fullBox('hdlr', 0, 0, u32(0), str('soun'), new Uint8Array(12), str('FrameCast Audio\0')),
              aMinf,
            );
            tracks.push(box(
              'trak',
              fullBox(
                'tkhd', 0, 3,
                u32(0), u32(0), u32(2), u32(0), u32(audioDurMs),
                new Uint8Array(8), u16(0), u16(0), u16(0x0100), u16(0),
                matrix,
                u32(0), u32(0),
              ),
              aMdia,
            ));
          }
          return box('moov', mvhd, ...tracks);
        }

        // Two-pass moov offset calculation so stco points to exact mdat bytes.
        const dummyMoov = buildMoov(0);
        const mdatDataStart = ftyp.byteLength + dummyMoov.byteLength + mdatHeaderSize;
        const moov = buildMoov(mdatDataStart);
        const mdatHeader = concat(u32(mdatHeaderSize + mdatPayloadSize), str('mdat'));
        return new Blob([ftyp, moov, mdatHeader, ...mdatChunks], { type: 'video/mp4' });
      },
    };
  }

  return { createMuxer };
})();
