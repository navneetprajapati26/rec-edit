// FrameCast Web Media Engine
// Provides browser-native capture, independent MediaRecorder streams, background-safe recording,
// live composited preview, synchronized multi-source editor playback, Web Audio analysis &
// silence detection, arbitrary-timestamp frame extraction, and WebCodecs MP4 (or WebM) export.
globalThis.framecast = (() => {
  const storage = () => globalThis.FrameCastStorage;
  const DEFAULT_FPS = 30;

  // Capture & recording state (completely independent of Flutter UI frames / visibility).
  const activeStreams = new Map(); // 'screen' | 'camera' | 'microphone' -> MediaStream
  let session = null; // active recording session
  let currentPreviewLayout = null;
  let previewState = 'idle'; // idle | preparing | previewing | recording | finalizing | playback | failed
  let previewSurfaceEl = null;
  let micAudioCtx = null;
  let micAnalyser = null;
  let micMeterTimer = null;
  let micLevel = 0;
  let selectedDevices = { camera: '', microphone: '', screen: '' };
  let includeSystemAudio = false;
  let lastVisibilityState = document.visibilityState;

  // Editor state
  let editorSurfaceEl = null;
  let editorProject = null;
  let editorEdit = null;
  let editorUrls = []; // tracked Object URLs to revoke on close
  let editorMedia = {}; // { screen: HTMLVideoElement, camera: HTMLVideoElement, microphone: HTMLAudioElement, composite: HTMLVideoElement }
  let editorCanvas = null;
  let editorCtx = null;
  let editorPlaying = false;
  let editorPositionMs = 0;
  let editorSpeed = 1.0;
  let editorMuted = false;
  let editorPreviewHeight = 720;
  let editorClockRaf = null;
  let editorLastTick = 0;
  let editorBgImage = null;
  let editorBgId = null;
  let editorPreviewOverride = null;
  let editorError = '';
  let editorSaveError = '';
  let editorSavedRevision = 0;
  let editorPendingRevision = 0;
  let lastExportMeta = {};
  let exportProgress = 0;
  let exportCancelled = false;
  let activeAnalyses = new Map(); // operationId -> { progress, cancelled }
  let cachedWaveforms = new Map(); // projectId -> number[]
  let hiddenExtractMedia = new Map(); // projectId:kind -> { el, url }
  let testTimer = null;
  let testTick = 0;

  // Visibility & lifecycle warnings (never pause MediaRecorder on tab switch!).
  document.addEventListener('visibilitychange', () => {
    lastVisibilityState = document.visibilityState;
    if (session) {
      session.project.visibilityEvents = session.project.visibilityEvents || [];
      session.project.visibilityEvents.push({
        state: lastVisibilityState,
        atMs: Math.round(performance.now() - session.origin),
      });
    }
    if (editorPlaying && editorCanvas) {
      // Keep media playing; canvas simply skips unneeded paints while hidden.
      if (document.visibilityState === 'visible') drawEditorFrame();
    }
  });

  window.addEventListener('beforeunload', (e) => {
    if (session) {
      e.preventDefault();
      e.returnValue = 'Recording is still active. Closing this tab will stop and may interrupt your recording.';
    }
  });

  // ---- Capabilities detection ----
  async function detectCapabilities() {
    const hasMedia = !!navigator.mediaDevices;
    const screenCapture = !!(hasMedia && navigator.mediaDevices.getDisplayMedia && globalThis.MediaRecorder);
    const cameraCapture = !!(hasMedia && navigator.mediaDevices.getUserMedia && globalThis.MediaRecorder);
    const microphoneCapture = !!(hasMedia && navigator.mediaDevices.getUserMedia && globalThis.MediaRecorder);
    const webCodecs = !!(globalThis.VideoEncoder && globalThis.AudioEncoder && globalThis.EncodedVideoChunk && globalThis.EncodedAudioChunk);
    let h264Encoding = false;
    let aacEncoding = false;
    let hevcEncoding = false;
    if (webCodecs) {
      try {
        const res = await VideoEncoder.isConfigSupported({
          codec: 'avc1.42001f',
          width: 1280,
          height: 720,
          framerate: 30,
          bitrate: 4_000_000,
        });
        h264Encoding = !!res?.supported;
      } catch {
        h264Encoding = false;
      }
      try {
        const res = await AudioEncoder.isConfigSupported({
          codec: 'mp4a.40.2',
          sampleRate: 48000,
          numberOfChannels: 2,
          bitrate: 192_000,
        });
        aacEncoding = !!res?.supported;
      } catch {
        aacEncoding = false;
      }
      try {
        const res = await VideoEncoder.isConfigSupported({
          codec: 'hvc1.1.6.L120.90',
          width: 1920,
          height: 1080,
          framerate: 30,
          bitrate: 10_000_000,
        });
        hevcEncoding = !!res?.supported;
      } catch {
        hevcEncoding = false;
      }
    }
    const videoCodecs = [];
    const audioCodecs = [];
    const containers = [];
    if (globalThis.MediaRecorder) {
      if (MediaRecorder.isTypeSupported('video/webm;codecs=vp9')) { videoCodecs.push('VP9'); containers.push('WebM'); }
      if (MediaRecorder.isTypeSupported('video/webm;codecs=vp8')) { if (!videoCodecs.includes('VP8')) videoCodecs.push('VP8'); if (!containers.includes('WebM')) containers.push('WebM'); }
      if (MediaRecorder.isTypeSupported('video/mp4')) { if (!containers.includes('MP4')) containers.push('MP4'); }
      if (MediaRecorder.isTypeSupported('audio/webm;codecs=opus')) audioCodecs.push('Opus');
      if (MediaRecorder.isTypeSupported('audio/mp4')) audioCodecs.push('AAC');
    }
    if (h264Encoding && !videoCodecs.includes('H.264')) videoCodecs.unshift('H.264');
    if (aacEncoding && !audioCodecs.includes('AAC')) audioCodecs.unshift('AAC');
    if (h264Encoding && aacEncoding && !containers.includes('MP4')) containers.unshift('MP4');

    const webgl = probeWebglOnce();
    const opfs = !!navigator.storage?.getDirectory;
    const indexedDb = !!globalThis.indexedDB;
    const fileSystemPicker = typeof globalThis.showDirectoryPicker === 'function';
    const exportFormats = [];
    if (h264Encoding && aacEncoding) exportFormats.push('MP4 (H.264/AAC via WebCodecs)');
    if (globalThis.MediaRecorder && (MediaRecorder.isTypeSupported('video/webm;codecs=vp9') || MediaRecorder.isTypeSupported('video/webm'))) {
      exportFormats.push('WebM');
    }
    return JSON.stringify({
      screenCapture,
      cameraCapture,
      microphoneCapture,
      simultaneousCapture: screenCapture && cameraCapture && microphoneCapture,
      supportedVideoCodecs: videoCodecs,
      supportedAudioCodecs: audioCodecs,
      supportedContainers: containers,
      supportedExportFormats: exportFormats,
      h264Encoding,
      hevcEncoding,
      hardwareAcceleration: h264Encoding,
      maxRecordingHeight: h264Encoding ? 1080 : 720,
      maxRecordingFps: 30,
      browserStorage: indexedDb || opfs,
      persistentDirectoryAccess: fileSystemPicker,
      embeddedMcpServer: false,
      mcpBridgeAvailable: typeof globalThis.WebSocket === 'function',
      webglAvailable: webgl,
      webCodecsAvailable: webCodecs,
      nativeFrameExtraction: true,
      supportsOpfs: opfs,
      supportsIndexedDb: indexedDb,
      supportsFileSystemPicker: fileSystemPicker,
    });
  }

  // ---- Codec selection ----
  function bestMime(kind) {
    if (!globalThis.MediaRecorder) return undefined;
    const list = kind === 'microphone'
      ? ['audio/webm;codecs=opus', 'audio/mp4', 'audio/webm']
      : ['video/webm;codecs=vp9', 'video/webm;codecs=vp8', 'video/mp4;codecs=avc1', 'video/webm', 'video/mp4'];
    return list.find(t => MediaRecorder.isTypeSupported(t));
  }

  let cachedWebglSupport = null;
  function probeWebglOnce() {
    if (cachedWebglSupport !== null) return cachedWebglSupport;
    try {
      const c = document.createElement('canvas');
      c.width = 1;
      c.height = 1;
      const gl = c.getContext('webgl2') || c.getContext('webgl');
      cachedWebglSupport = !!gl;
      // Release probe context immediately so CanvasKit doesn't hit WebGL context limits.
      if (gl) {
        try {
          gl.getExtension('WEBGL_lose_context')?.loseContext();
        } catch {}
      }
      c.width = 0;
      c.height = 0;
    } catch {
      cachedWebglSupport = false;
    }
    return cachedWebglSupport;
  }

  let sampleQueue = Promise.resolve();
  let sampleCanvas = null;
  let sampleCtx = null;
  const thumbCache = new Map();
  const MAX_THUMB_CACHE = 80;

  function cacheThumbnail(key, value) {
    if (thumbCache.has(key)) thumbCache.delete(key);
    thumbCache.set(key, value);
    if (thumbCache.size > MAX_THUMB_CACHE) {
      const oldest = thumbCache.keys().next().value;
      thumbCache.delete(oldest);
    }
  }

  function clearProjectHiddenMedia(id) {
    const prefix = `${id}:`;
    for (const [k, entry] of hiddenExtractMedia.entries()) {
      if (k.startsWith(prefix)) {
        try { entry.el.pause(); entry.el.src = ''; } catch {}
        try { URL.revokeObjectURL(entry.url); } catch {}
        hiddenExtractMedia.delete(k);
      }
    }
    for (const k of thumbCache.keys()) {
      if (k.startsWith(prefix)) thumbCache.delete(k);
    }
  }

  function isStreamLive(kind) {
    const s = activeStreams.get(kind);
    return !!(s && s.getTracks().some(t => t.readyState === 'live'));
  }

  // ---- Permissions & Device Discovery ----
  async function checkPermissions() {
    const map = { camera: 'notDetermined', microphone: 'notDetermined', screenRecording: 'notDetermined' };
    if (navigator.permissions?.query) {
      for (const [k, name] of [['camera', 'camera'], ['microphone', 'microphone']]) {
        try {
          const status = await navigator.permissions.query({ name });
          map[k] = status.state === 'granted' ? 'granted' : status.state === 'denied' ? 'denied' : 'notDetermined';
        } catch {
          // Safari/Firefox may reject certain permission names.
        }
      }
    }
    if (isStreamLive('camera')) map.camera = 'granted';
    if (isStreamLive('microphone')) map.microphone = 'granted';
    if (isStreamLive('screen')) map.screenRecording = 'granted';
    else if (navigator.mediaDevices?.getDisplayMedia) map.screenRecording = 'notGranted';
    else map.screenRecording = 'restricted';
    return JSON.stringify(map);
  }

  async function requestPermission(kind) {
    if (kind === 'camera') {
      if (!isStreamLive('camera')) {
        const s = await navigator.mediaDevices.getUserMedia({
          video: { width: { ideal: 1280 }, height: { ideal: 720 }, frameRate: { ideal: DEFAULT_FPS } },
          audio: false,
        });
        attachEndedHandler('camera', s);
        activeStreams.set('camera', s);
      }
      renderStudioPreview();
      return 'granted';
    }
    if (kind === 'microphone') {
      if (!isStreamLive('microphone')) {
        const s = await navigator.mediaDevices.getUserMedia({
          audio: { echoCancellation: true, noiseSuppression: true, sampleRate: 48000 },
          video: false,
        });
        attachEndedHandler('microphone', s);
        activeStreams.set('microphone', s);
        startMicMeter(s);
      }
      return 'granted';
    }
    if (kind === 'screenRecording') {
      if (!navigator.mediaDevices?.getDisplayMedia) return 'restricted';
      try {
        // Call getDisplayMedia directly inside the user's Request click gesture
        // and retain the live stream so preview/recording won't prompt twice.
        const old = activeStreams.get('screen');
        if (old) old.getTracks().forEach(t => t.stop());
        const s = await navigator.mediaDevices.getDisplayMedia({
          video: {
            frameRate: { ideal: DEFAULT_FPS, max: DEFAULT_FPS },
            cursor: 'always',
          },
          audio: includeSystemAudio,
        });
        attachEndedHandler('screen', s);
        activeStreams.set('screen', s);
        renderStudioPreview();
        return 'granted';
      } catch (e) {
        if (e?.name === 'NotAllowedError' || e?.name === 'AbortError') return 'notGranted';
        throw e;
      }
    }
    return 'notDetermined';
  }

  async function listDevices() {
    const cameras = [];
    const microphones = [];
    const displays = [];
    const windows = [];
    let screenError = null;
    try {
      if (navigator.mediaDevices?.enumerateDevices) {
        const list = await navigator.mediaDevices.enumerateDevices();
        for (const d of list) {
          if (d.kind === 'videoinput') {
            cameras.push({ id: d.deviceId || `cam-${cameras.length}`, name: d.label || `Camera ${cameras.length + 1}` });
          } else if (d.kind === 'audioinput') {
            microphones.push({ id: d.deviceId || `mic-${microphones.length}`, name: d.label || `Microphone ${microphones.length + 1}` });
          }
        }
      }
    } catch (e) {
      screenError = e?.message || String(e);
    }
    if (isStreamLive('screen')) {
      const vt = activeStreams.get('screen').getVideoTracks()[0];
      displays.push({ id: 'browser-display', name: vt?.label || 'Shared Screen' });
    } else if (navigator.mediaDevices?.getDisplayMedia) {
      displays.push({ id: 'browser-display', name: 'Browser picker (Screen / Window / Tab)' });
    } else {
      screenError = 'Screen capture is unavailable in this browser. Try desktop Chrome or Edge over HTTPS/localhost.';
    }
    return JSON.stringify({ cameras, microphones, displays, windows, screenDiscoveryError: screenError });
  }

  // ---- Microphone meter ----
  function startMicMeter(stream) {
    stopMicMeter();
    try {
      const AudioCtx = globalThis.AudioContext || globalThis.webkitAudioContext;
      if (!AudioCtx) return;
      micAudioCtx = new AudioCtx();
      const src = micAudioCtx.createMediaStreamSource(stream);
      micAnalyser = micAudioCtx.createAnalyser();
      micAnalyser.fftSize = 256;
      src.connect(micAnalyser);
      const data = new Uint8Array(micAnalyser.frequencyBinCount);
      micMeterTimer = setInterval(() => {
        if (!micAnalyser) return;
        micAnalyser.getByteTimeDomainData(data);
        let sum = 0;
        for (let i = 0; i < data.length; i++) {
          const n = (data[i] - 128) / 128;
          sum += n * n;
        }
        micLevel = Math.min(1, Math.sqrt(sum / data.length) * 3.5);
      }, 60);
    } catch {
      micLevel = 0;
    }
  }

  function stopMicMeter() {
    if (micMeterTimer) { clearInterval(micMeterTimer); micMeterTimer = null; }
    if (micAudioCtx) { try { micAudioCtx.close(); } catch {} micAudioCtx = null; }
    micAnalyser = null;
    micLevel = 0;
  }

  // ---- Live studio composited preview ----
  function hexColor(hex) {
    if (!hex) return '#0D1721';
    return hex.startsWith('#') ? hex : `#${hex}`;
  }

  function applyLayerStyle(el, layer, canvasW, canvasH, isCamera) {
    if (!layer || !layer.visible) {
      el.style.display = 'none';
      return;
    }
    el.style.display = 'block';
    el.style.position = 'absolute';
    el.style.left = `${(layer.x / canvasW) * 100}%`;
    el.style.top = `${(layer.y / canvasH) * 100}%`;
    el.style.width = `${(layer.width / canvasW) * 100}%`;
    el.style.height = `${(layer.height / canvasH) * 100}%`;
    el.style.objectFit = layer.fill ? 'cover' : 'contain';
    el.style.objectPosition = 'center center';
    el.style.minWidth = '0';
    el.style.minHeight = '0';
    el.style.maxWidth = 'none';
    el.style.maxHeight = 'none';
    el.style.zIndex = isCamera ? '2' : '1';
    el.style.opacity = layer.opacity ?? 1;
    el.style.boxSizing = 'border-box';
    el.style.background = hexColor(layer.matte || '0D1721');
    if (layer.padding) {
      el.style.padding = `${(layer.padding / canvasW) * 100}cqw`;
    } else {
      el.style.padding = '0';
    }
    if (layer.shape === 'circle') {
      el.style.borderRadius = '9999px';
    } else if (layer.shape === 'rectangle') {
      el.style.borderRadius = '0px';
    } else {
      el.style.borderRadius = `${((layer.radius ?? 32) / canvasW) * 100}cqw`;
    }
    if (layer.border && layer.border > 0) {
      el.style.border = `${Math.max(1, (layer.border / canvasW) * 100)}cqw solid ${hexColor(layer.borderColor || 'FFFFFF')}`;
    } else {
      el.style.border = 'none';
    }
    el.style.transform = isCamera && layer.mirror ? 'scaleX(-1)' : 'none';
  }

  function renderStudioPreview() {
    if (!previewSurfaceEl) return;
    const layout = currentPreviewLayout || storage().defaultTutorialLayout();
    const cw = layout.width || 1920;
    const ch = layout.height || 1080;
    previewSurfaceEl.style.position = 'relative';
    previewSurfaceEl.style.width = '100%';
    previewSurfaceEl.style.height = '100%';
    previewSurfaceEl.style.overflow = 'hidden';
    previewSurfaceEl.style.containerType = 'inline-size';
    if (layout.gradient) {
      previewSurfaceEl.style.background = `linear-gradient(135deg, ${hexColor(layout.color)}, ${hexColor(layout.gradient)})`;
    } else {
      previewSurfaceEl.style.background = hexColor(layout.color);
    }

    // Reuse existing video elements where possible so streams stay smooth on layout updates.
    for (const kind of ['screen', 'camera']) {
      const stream = activeStreams.get(kind);
      let vid = previewSurfaceEl.querySelector(`video[data-kind="${kind}"]`);
      if (!stream) {
        if (vid) vid.remove();
        continue;
      }
      if (!vid) {
        vid = document.createElement('video');
        vid.dataset.kind = kind;
        vid.autoplay = true;
        vid.muted = true;
        vid.playsInline = true;
        previewSurfaceEl.appendChild(vid);
      }
      if (vid.srcObject !== stream) vid.srcObject = stream;
      applyLayerStyle(vid, layout[kind], cw, ch, kind === 'camera');
    }
  }

  function attachPreview(element, kind) {
    if (kind === 'editor') {
      editorSurfaceEl = element;
      editorSurfaceEl.style.cssText = 'position:relative;width:100%;height:100%;overflow:hidden;background:#0D1721;';
      if (!editorCanvas) {
        editorCanvas = document.createElement('canvas');
        editorCtx = editorCanvas.getContext('2d');
      }
      editorCanvas.style.cssText = 'width:100%;height:100%;display:block;object-fit:contain;';
      editorSurfaceEl.replaceChildren(editorCanvas);
      drawEditorFrame();
    } else {
      previewSurfaceEl = element;
      renderStudioPreview();
    }
  }

  // ---- Start/Stop Preview & Capture ----
  async function startPreview(configJson) {
    const config = JSON.parse(configJson);
    if (config.layoutJson) currentPreviewLayout = JSON.parse(config.layoutJson);
    previewState = 'preparing';
    const captureH = config.captureHeight || 1080;
    try {
      // Reuse already-captured screen stream from Request button when live;
      // otherwise request via browser picker (requires user gesture).
      if (config.sourceId && navigator.mediaDevices?.getDisplayMedia && !isStreamLive('screen')) {
        const stream = await navigator.mediaDevices.getDisplayMedia({
          video: {
            frameRate: { ideal: DEFAULT_FPS, max: DEFAULT_FPS },
            cursor: 'always',
          },
          audio: includeSystemAudio,
        });
        attachEndedHandler('screen', stream);
        activeStreams.set('screen', stream);
      }
      // Request or reuse camera stream.
      if (config.cameraId && config.cameraId !== 'none' && navigator.mediaDevices?.getUserMedia && !isStreamLive('camera')) {
        const constraints = {
          video: {
            deviceId: config.cameraId.startsWith('cam-') ? undefined : { ideal: config.cameraId },
            width: { ideal: 1280 },
            height: { ideal: 720 },
            frameRate: { ideal: DEFAULT_FPS },
          },
          audio: false,
        };
        const stream = await navigator.mediaDevices.getUserMedia(constraints);
        attachEndedHandler('camera', stream);
        activeStreams.set('camera', stream);
      }
      // Request or reuse microphone stream independently (never duplicated!).
      if (config.microphoneId && config.microphoneId !== 'none' && navigator.mediaDevices?.getUserMedia && !isStreamLive('microphone')) {
        const constraints = {
          audio: {
            deviceId: config.microphoneId.startsWith('mic-') ? undefined : { ideal: config.microphoneId },
            echoCancellation: true,
            noiseSuppression: true,
            sampleRate: 48000,
          },
          video: false,
        };
        const stream = await navigator.mediaDevices.getUserMedia(constraints);
        attachEndedHandler('microphone', stream);
        activeStreams.set('microphone', stream);
        startMicMeter(stream);
      }
      if (activeStreams.size === 0) {
        throw new Error('No media sources could be captured. Check browser permissions.');
      }
      previewState = 'previewing';
      renderStudioPreview();
      return 1; // virtual texture ID for Flutter HtmlElementView
    } catch (e) {
      previewState = 'idle';
      throw e;
    }
  }

  function attachEndedHandler(kind, stream) {
    for (const track of stream.getTracks()) {
      track.onended = () => {
        activeStreams.delete(kind);
        if (kind === 'microphone') stopMicMeter();
        if (session) {
          session.interrupted = true;
          session.project.interruptions = session.project.interruptions || [];
          session.project.interruptions.push({
            kind,
            reason: 'track_ended',
            atMs: Math.round(performance.now() - session.origin),
          });
        }
        renderStudioPreview();
      };
    }
  }

  async function stopPreview() {
    if (session) return;
    stopAllStreams();
    previewState = 'idle';
    renderStudioPreview();
  }

  function stopAllStreams() {
    stopMicMeter();
    for (const stream of activeStreams.values()) {
      stream.getTracks().forEach(t => t.stop());
    }
    activeStreams.clear();
  }

  function updatePreviewLayout(layoutJson) {
    currentPreviewLayout = JSON.parse(layoutJson);
    renderStudioPreview();
  }

  // ---- Independent Multi-Stream Recording (background-safe!) ----
  async function startRecording() {
    if (session) throw new Error('Recording is already active.');
    if (!activeStreams.size) throw new Error('Start a preview and select sources first.');
    const id = crypto.randomUUID();
    const nowSec = Date.now() / 1000;
    const layout = currentPreviewLayout ? structuredClone(currentPreviewLayout) : storage().defaultTutorialLayout();
    const project = {
      id,
      name: `Recording ${new Date().toLocaleString()}`,
      version: 2,
      created: nowSec,
      modified: nowSec,
      duration: 0,
      width: layout.width || 1920,
      height: layout.height || 1080,
      fps: DEFAULT_FPS,
      channels: activeStreams.has('microphone') ? 1 : 0,
      audioRate: 48000,
      flattened: !activeStreams.has('camera') || !activeStreams.has('screen'),
      trash: false,
      status: 'recording',
      bytes: 0,
      sources: [],
      initialLayout: structuredClone(layout),
      trackIDs: {},
      edit: {
        ranges: [[0, 1000]],
        volume: 1.0,
        muted: false,
        markers: [],
        layout,
      },
    };
    const origin = performance.now();
    const run = { project, origin, recorders: [], finished: [], interrupted: false, failure: null };
    session = run;
    previewState = 'recording';

    try {
      await storage().saveProject(project);
      for (const [kind, stream] of activeStreams) {
        if (!stream.getTracks().some(t => t.readyState === 'live')) continue;
        const mimeType = bestMime(kind);
        const options = mimeType ? { mimeType } : {};
        if (kind !== 'microphone') {
          options.videoBitsPerSecond = kind === 'screen' ? 6_000_000 : 2_500_000;
        } else {
          options.audioBitsPerSecond = 128_000;
        }
        const recorder = new MediaRecorder(stream, options);
        const actualMime = recorder.mimeType || mimeType || (kind === 'microphone' ? 'audio/webm' : 'video/webm');
        const ext = actualMime.includes('mp4') ? 'mp4' : 'webm';
        const trackSettings = stream.getTracks()[0]?.getSettings?.() || {};
        const source = {
          id: `${id}-${kind}`,
          kind,
          mime: actualMime,
          codec: actualMime,
          fileName: `${kind}.${ext}`,
          relativePath: `Media/${kind}.${ext}`,
          storage: 'pending',
          offsetMs: Math.round(performance.now() - origin),
          durationMs: 0,
          bytes: 0,
          width: trackSettings.width || null,
          height: trackSettings.height || null,
          fps: trackSettings.frameRate ? Math.round(trackSettings.frameRate) : null,
        };
        project.sources.push(source);
        project.trackIDs[kind] = source.id;
        let index = 0;
        let pending = Promise.resolve();
        recorder.ondataavailable = (event) => {
          if (!event.data || event.data.size === 0) return;
          const chunkIdx = index++;
          source.bytes += event.data.size;
          project.bytes += event.data.size;
          pending = pending.then(async () => {
            const res = await storage().writeChunk(id, kind, chunkIdx, event.data, actualMime);
            source.storage = res.storage;
            source.fileName = res.fileName;
            source.relativePath = `Media/${res.fileName}`;
          }).catch((err) => {
            run.failure = err;
            if (recorder.state !== 'inactive') {
              try { recorder.stop(); } catch {}
            }
          });
        };
        recorder.onerror = () => { run.interrupted = true; };
        run.finished.push(new Promise((resolve) => {
          recorder.onstop = () => {
            source.durationMs = Math.max(0, Math.round(performance.now() - origin - source.offsetMs));
            pending.then(resolve, resolve);
          };
        }));
        recorder.start(1000); // Flush chunks every ~1s to OPFS/IndexedDB.
        run.recorders.push(recorder);
      }
      await storage().saveProject(project);
    } catch (e) {
      run.interrupted = true;
      await stopRecording();
      throw e;
    }
  }

  async function stopRecording() {
    const run = session;
    if (!run) return JSON.stringify({ path: '', durationMs: 0 });
    previewState = 'finalizing';
    try {
      for (const r of run.recorders) {
        if (r.state !== 'inactive') {
          try { r.stop(); } catch {}
        }
      }
      await Promise.all(run.finished);
      const totalDuration = Math.max(
        1000,
        run.project.sources.reduce((m, s) => Math.max(m, Math.round(s.offsetMs + s.durationMs)), 0),
      );
      run.project.duration = totalDuration;
      run.project.modified = Date.now() / 1000;
      run.project.edit.ranges = [[0, totalDuration]];
      run.project.status = run.failure ? 'interrupted' : 'ready';
      // Estimate sync skew diagnostic across tracks.
      const offsets = run.project.sources.map(s => s.offsetMs);
      run.project.syncDiagnostics = {
        maxOffsetDiffMs: offsets.length ? Math.max(...offsets) - Math.min(...offsets) : 0,
        interrupted: run.interrupted,
      };
      await storage().saveProject(run.project);
      if (run.failure) throw run.failure;
      previewState = 'playback';
      return JSON.stringify({
        path: `web://projects/${run.project.id}/Media/sources`,
        projectId: run.project.id,
        durationMs: totalDuration,
      });
    } finally {
      stopAllStreams();
      session = null;
      renderStudioPreview();
    }
  }

  function getRecordingStatus() {
    return JSON.stringify({
      state: previewState,
      durationMs: session ? Math.round(performance.now() - session.origin) : 0,
      textureId: activeStreams.size > 0 ? 1 : null,
      level: micLevel,
    });
  }

  // ---- Timeline Range Arithmetic ----
  function totalEditedMs(ranges) {
    return (ranges || []).reduce((s, r) => s + Math.max(0, r[1] - r[0]), 0);
  }
  function sourceAtEdited(ranges, editedMs) {
    let offset = Math.max(0, editedMs);
    for (const r of ranges) {
      const len = r[1] - r[0];
      if (offset < len) return r[0] + offset;
      offset -= len;
    }
    return ranges.length ? ranges[ranges.length - 1][1] : editedMs;
  }

  // ---- Editor Playback Engine ----
  async function openProject(id) {
    await closeProject();
    const project = await storage().getProject(id);
    if (!project) throw new Error('Project not found.');
    editorProject = project;
    editorEdit = structuredClone(editorPreviewOverride || project.edit);
    editorPositionMs = 0;
    editorPlaying = false;
    editorError = '';
    editorSaveError = '';
    editorSavedRevision = 0;
    editorPendingRevision = 0;
    editorMedia = {};
    editorUrls = [];

    for (const s of project.sources || []) {
      const blob = await storage().readMediaBlob(id, s.kind, s);
      if (!blob) continue;
      const url = URL.createObjectURL(blob);
      editorUrls.push(url);
      if (s.kind === 'microphone') {
        const audio = document.createElement('audio');
        audio.preload = 'auto';
        audio.src = url;
        editorMedia.microphone = audio;
      } else {
        const video = document.createElement('video');
        video.preload = 'auto';
        video.muted = s.kind !== 'composite';
        video.playsInline = true;
        video.src = url;
        await waitMetadata(video);
        editorMedia[s.kind] = video;
        // Fix reported duration if MediaRecorder duration exceeded metadata.
        if (Number.isFinite(video.duration) && video.duration > 0) {
          const actualMs = Math.round(video.duration * 1000);
          if (actualMs > 0 && Math.abs(actualMs - (s.durationMs || 0)) > 500) {
            s.durationMs = actualMs;
          }
        }
      }
    }
    await ensureBgImage();
    seekEditorMedia(0);
    drawEditorFrame();
    return JSON.stringify({ project, texture: 2 });
  }

  function waitMetadata(el) {
    if (el.readyState >= 1) return Promise.resolve();
    return new Promise((resolve) => {
      const done = () => {
        el.removeEventListener('loadedmetadata', done);
        el.removeEventListener('error', done);
        resolve();
      };
      el.addEventListener('loadedmetadata', done);
      el.addEventListener('error', done);
      setTimeout(done, 4000);
    });
  }

  async function ensureBgImage() {
    const id = editorEdit?.layout?.imageID || null;
    if (id === editorBgId) return;
    editorBgId = id;
    editorBgImage = null;
    if (!id) return;
    const url = await storage().getBackgroundUrl(id);
    if (!url) return;
    editorUrls.push(url);
    const img = new Image();
    img.src = url;
    await new Promise(resolve => { img.onload = resolve; img.onerror = resolve; });
    editorBgImage = img;
  }

  function seekElement(el, targetSec) {
    if (!el || !Number.isFinite(targetSec)) return;
    const clamped = Math.max(0, Number.isFinite(el.duration) ? Math.min(targetSec, Math.max(0, el.duration - 0.01)) : targetSec);
    if (Math.abs(el.currentTime - clamped) > 0.04) {
      try { el.currentTime = clamped; } catch {}
    }
  }

  function seekEditorMedia(editedMs) {
    if (!editorEdit) return;
    const ranges = editorPreviewOverride?.ranges || editorEdit.ranges || [[0, editorProject?.duration || 1000]];
    const dur = totalEditedMs(ranges);
    editorPositionMs = Math.max(0, Math.min(dur, editedMs));
    const srcMs = sourceAtEdited(ranges, editorPositionMs);
    for (const s of editorProject?.sources || []) {
      const el = editorMedia[s.kind];
      if (!el) continue;
      const offset = s.offsetMs || 0;
      seekElement(el, Math.max(0, (srcMs - offset) / 1000));
    }
  }

  function drawRoundedRectPath(ctx, x, y, w, h, r) {
    const radius = Math.min(r, w / 2, h / 2);
    ctx.beginPath();
    ctx.moveTo(x + radius, y);
    ctx.arcTo(x + w, y, x + w, y + h, radius);
    ctx.arcTo(x + w, y + h, x, y + h, radius);
    ctx.arcTo(x, y + h, x, y, radius);
    ctx.arcTo(x, y, x + w, y, radius);
    ctx.closePath();
  }

  function drawLayerToCanvas(ctx, mediaEl, frame, scale) {
    if (!frame || !frame.visible || !mediaEl) return;
    const vw = mediaEl.videoWidth || mediaEl.width || 0;
    const vh = mediaEl.videoHeight || mediaEl.height || 0;
    if (!vw || !vh) return;
    const x = frame.x * scale;
    const y = frame.y * scale;
    const w = frame.width * scale;
    const h = frame.height * scale;
    const pad = (frame.padding || 0) * scale;
    const ix = x + pad;
    const iy = y + pad;
    const iw = Math.max(1, w - pad * 2);
    const ih = Math.max(1, h - pad * 2);
    const crop = frame.crop || [0, 0, 0, 0];
    const sx = vw * crop[0];
    const sy = vh * crop[1];
    const sw = Math.max(1, vw * (1 - crop[0] - crop[2]));
    const sh = Math.max(1, vh * (1 - crop[1] - crop[3]));

    ctx.save();
    ctx.globalAlpha = frame.opacity ?? 1;
    if (frame.shape === 'circle') {
      ctx.beginPath();
      ctx.arc(x + w / 2, y + h / 2, Math.min(w, h) / 2, 0, Math.PI * 2);
      ctx.closePath();
    } else if (frame.shape === 'rectangle') {
      ctx.beginPath();
      ctx.rect(x, y, w, h);
    } else {
      drawRoundedRectPath(ctx, x, y, w, h, (frame.radius ?? 32) * scale);
    }
    ctx.clip();
    ctx.fillStyle = hexColor(frame.matte || '0D1721');
    ctx.fillRect(x, y, w, h);

    // Compute aspect-fit or aspect-fill destination box.
    const srcAspect = sw / sh;
    const dstAspect = iw / ih;
    let dx = ix, dy = iy, dw = iw, dh = ih;
    if (frame.fill) {
      if (srcAspect > dstAspect) {
        dw = ih * srcAspect;
        dx = ix + (iw - dw) / 2;
      } else {
        dh = iw / srcAspect;
        dy = iy + (ih - dh) / 2;
      }
    } else {
      if (srcAspect > dstAspect) {
        dh = iw / srcAspect;
        dy = iy + (ih - dh) / 2;
      } else {
        dw = ih * srcAspect;
        dx = ix + (iw - dw) / 2;
      }
    }
    if (frame.mirror) {
      ctx.translate(ix + iw / 2, iy + ih / 2);
      ctx.scale(-1, 1);
      ctx.translate(-(ix + iw / 2), -(iy + ih / 2));
    }
    ctx.drawImage(mediaEl, sx, sy, sw, sh, dx, dy, dw, dh);
    ctx.restore();

    if (frame.border && frame.border > 0) {
      ctx.save();
      ctx.lineWidth = frame.border * scale;
      ctx.strokeStyle = hexColor(frame.borderColor || 'FFFFFF');
      if (frame.shape === 'circle') {
        ctx.beginPath();
        ctx.arc(x + w / 2, y + h / 2, Math.min(w, h) / 2, 0, Math.PI * 2);
      } else if (frame.shape === 'rectangle') {
        ctx.beginPath();
        ctx.rect(x, y, w, h);
      } else {
        drawRoundedRectPath(ctx, x, y, w, h, (frame.radius ?? 32) * scale);
      }
      ctx.stroke();
      ctx.restore();
    }
  }

  function renderComposition(ctx, width, height, layout, sourcesMap, bgImg) {
    const cw = layout.width || 1920;
    const ch = layout.height || 1080;
    const scale = Math.min(width / cw, height / ch);
    ctx.save();
    if (layout.gradient) {
      const grad = ctx.createLinearGradient(0, 0, width, height);
      grad.addColorStop(0, hexColor(layout.color));
      grad.addColorStop(1, hexColor(layout.gradient));
      ctx.fillStyle = grad;
    } else {
      ctx.fillStyle = hexColor(layout.color);
    }
    ctx.fillRect(0, 0, width, height);
    if (bgImg && bgImg.complete && bgImg.naturalWidth > 0) {
      ctx.drawImage(bgImg, 0, 0, width, height);
    }
    if (sourcesMap.composite) {
      const fullFrame = { x: 0, y: 0, width: cw, height: ch, fill: false, radius: 0, shape: 'rectangle', visible: true };
      drawLayerToCanvas(ctx, sourcesMap.composite, fullFrame, scale);
    } else {
      if (sourcesMap.screen) drawLayerToCanvas(ctx, sourcesMap.screen, layout.screen, scale);
      if (sourcesMap.camera) drawLayerToCanvas(ctx, sourcesMap.camera, layout.camera, scale);
    }
    ctx.restore();
  }

  function drawEditorFrame() {
    if (!editorCanvas || !editorCtx || !editorEdit) return;
    const layout = editorEdit.layout || storage().defaultTutorialLayout();
    const cw = layout.width || 1920;
    const ch = layout.height || 1080;
    const targetH = editorPreviewHeight;
    const targetW = Math.round((cw / ch) * targetH);
    if (editorCanvas.width !== targetW || editorCanvas.height !== targetH) {
      editorCanvas.width = targetW;
      editorCanvas.height = targetH;
    }
    renderComposition(editorCtx, targetW, targetH, layout, editorMedia, editorBgImage);
  }

  function startEditorLoop() {
    stopEditorLoop();
    editorLastTick = performance.now();
    const tick = () => {
      if (!editorPlaying || !editorProject) return;
      const now = performance.now();
      const dt = (now - editorLastTick) * editorSpeed;
      editorLastTick = now;
      const ranges = editorPreviewOverride?.ranges || editorEdit.ranges || [[0, editorProject.duration]];
      const dur = totalEditedMs(ranges);
      editorPositionMs = Math.min(dur, editorPositionMs + dt);
      if (editorPositionMs >= dur) {
        pauseEditor();
        editorPositionMs = dur;
        drawEditorFrame();
        return;
      }
      // Keep media elements synchronized across cuts!
      const srcMs = sourceAtEdited(ranges, editorPositionMs);
      for (const s of editorProject.sources || []) {
        const el = editorMedia[s.kind];
        if (!el) continue;
        const target = Math.max(0, (srcMs - (s.offsetMs || 0)) / 1000);
        if (Math.abs(el.currentTime - target) > 0.18) {
          try { el.currentTime = target; } catch {}
        }
        el.playbackRate = editorSpeed;
        if (el.tagName === 'AUDIO' || s.kind === 'composite') {
          el.muted = editorMuted || !!editorEdit.muted;
          el.volume = Math.max(0, Math.min(1, editorEdit.volume ?? 1));
        }
      }
      if (document.visibilityState === 'visible') drawEditorFrame();
      editorClockRaf = requestAnimationFrame(tick);
    };
    editorClockRaf = requestAnimationFrame(tick);
  }

  function stopEditorLoop() {
    if (editorClockRaf) { cancelAnimationFrame(editorClockRaf); editorClockRaf = null; }
  }

  function pauseEditor() {
    editorPlaying = false;
    stopEditorLoop();
    for (const el of Object.values(editorMedia)) {
      try { el.pause(); } catch {}
    }
  }

  async function editorCommand(action, value) {
    if (action === 'playPause') {
      if (editorPlaying) {
        pauseEditor();
      } else {
        editorPlaying = true;
        const ranges = editorPreviewOverride?.ranges || editorEdit?.ranges || [[0, editorProject?.duration || 1000]];
        if (editorPositionMs >= totalEditedMs(ranges)) seekEditorMedia(0);
        for (const el of Object.values(editorMedia)) {
          el.playbackRate = editorSpeed;
          if (el.tagName === 'AUDIO') {
            el.muted = editorMuted || !!editorEdit?.muted;
            el.volume = Math.max(0, Math.min(1, editorEdit?.volume ?? 1));
          }
          try { await el.play(); } catch {}
        }
        startEditorLoop();
      }
    } else if (action === 'seek') {
      pauseEditor();
      seekEditorMedia(value);
      setTimeout(drawEditorFrame, 40);
    } else if (action === 'rate') {
      editorSpeed = Math.max(0.25, Math.min(4, value || 1));
      for (const el of Object.values(editorMedia)) el.playbackRate = editorSpeed;
    } else if (action === 'mute') {
      editorMuted = value > 0.5;
      for (const el of Object.values(editorMedia)) {
        if (el.tagName === 'AUDIO' || el === editorMedia.composite) el.muted = editorMuted || !!editorEdit?.muted;
      }
    } else if (action === 'fullscreen') {
      if (document.fullscreenElement) await document.exitFullscreen();
      else if (editorSurfaceEl?.requestFullscreen) await editorSurfaceEl.requestFullscreen();
    } else if (action === 'revealExport' || action === 'openExport') {
      // Handled by browser download UI; no OS Finder on Web.
    }
  }

  async function updateEdit(id, editJson, revision) {
    if (!editorProject || editorProject.id !== id) return;
    editorEdit = JSON.parse(editJson);
    editorPendingRevision = revision;
    editorProject.edit = editorEdit;
    editorProject.modified = Date.now() / 1000;
    await ensureBgImage();
    drawEditorFrame();
  }

  async function saveProject() {
    if (!editorProject) return;
    try {
      await storage().saveProject(editorProject);
      editorSavedRevision = editorPendingRevision;
      editorSaveError = '';
    } catch (e) {
      editorSaveError = e?.message || String(e);
      throw e;
    }
  }

  async function closeProject() {
    pauseEditor();
    if (editorProject?.id) clearProjectHiddenMedia(editorProject.id);
    for (const url of editorUrls) {
      try { URL.revokeObjectURL(url); } catch {}
    }
    editorUrls = [];
    editorMedia = {};
    editorProject = null;
    editorEdit = null;
    editorPreviewOverride = null;
    editorBgImage = null;
    editorBgId = null;
  }

  function editorStatus() {
    return JSON.stringify({
      position: Math.round(editorPositionMs),
      playing: editorPlaying,
      saved: editorSavedRevision,
      progress: exportProgress,
      saveError: editorSaveError,
      error: editorError,
    });
  }

  // ---- Import Video & Background ----
  function pickFile(accept) {
    return new Promise((resolve) => {
      const input = document.createElement('input');
      input.type = 'file';
      input.accept = accept;
      input.onchange = () => resolve(input.files?.[0] || null);
      input.oncancel = () => resolve(null);
      input.click();
    });
  }

  async function importMovie() {
    const file = await pickFile('video/*,.mp4,.webm,.mov,.m4v');
    if (!file) return null;
    const probeUrl = URL.createObjectURL(file);
    const video = document.createElement('video');
    video.preload = 'metadata';
    video.src = probeUrl;
    const ok = await new Promise((resolve) => {
      video.onloadedmetadata = () => resolve(true);
      video.onerror = () => resolve(false);
      setTimeout(() => resolve(false), 5000);
    });
    const w = video.videoWidth || 1920;
    const h = video.videoHeight || 1080;
    const durMs = Math.max(1000, Math.round((video.duration || 0) * 1000));
    URL.revokeObjectURL(probeUrl);
    if (!ok) {
      throw new Error(`Browser cannot decode "${file.name}" (${file.type || 'unknown format'}). Try H.264 MP4 or WebM.`);
    }
    const id = crypto.randomUUID();
    const ext = file.name.split('.').pop() || 'mp4';
    const saved = await storage().saveMediaBlob(id, 'composite', file, `composite.${ext}`);
    const nowSec = Date.now() / 1000;
    const layout = storage().defaultTutorialLayout();
    const project = {
      id,
      name: file.name.replace(/\.[^.]+$/, ''),
      version: 2,
      created: nowSec,
      modified: nowSec,
      duration: durMs,
      width: w,
      height: h,
      fps: 30,
      channels: 1,
      audioRate: 48000,
      flattened: true,
      trash: false,
      status: 'ready',
      bytes: file.size,
      sources: [{
        id: `${id}-composite`,
        kind: 'composite',
        mime: file.type || 'video/mp4',
        codec: file.type || 'video/mp4',
        fileName: saved.fileName,
        relativePath: `Media/${saved.fileName}`,
        storage: saved.storage,
        offsetMs: 0,
        durationMs: durMs,
        bytes: file.size,
        width: w,
        height: h,
      }],
      edit: {
        ranges: [[0, durMs]],
        volume: 1.0,
        muted: false,
        markers: [],
        layout,
      },
    };
    await storage().saveProject(project);
    return id;
  }

  async function chooseBackground() {
    const file = await pickFile('image/*');
    if (!file) return null;
    return storage().saveBackground(file, file.name);
  }

  // ---- Audio Analysis & Silence Detection (Web Audio API) ----
  async function decodeAudioSamples(projectId) {
    const project = await storage().getProject(projectId);
    if (!project) return null;
    const src = (project.sources || []).find(s => s.kind === 'microphone') ||
      (project.sources || []).find(s => s.kind === 'composite');
    if (!src) return null;
    const blob = await storage().readMediaBlob(projectId, src.kind, src);
    if (!blob) return null;
    const AudioCtx = globalThis.AudioContext || globalThis.webkitAudioContext;
    if (!AudioCtx) return null;
    const ctx = new AudioCtx();
    try {
      const buf = await blob.arrayBuffer();
      const decoded = await ctx.decodeAudioData(buf);
      return { buffer: decoded, offsetMs: src.offsetMs || 0 };
    } finally {
      try { await ctx.close(); } catch {}
    }
  }

  async function getWaveform(projectId) {
    if (cachedWaveforms.has(projectId)) return JSON.stringify(cachedWaveforms.get(projectId));
    try {
      const decoded = await decodeAudioSamples(projectId);
      if (!decoded) return JSON.stringify([]);
      const ch0 = decoded.buffer.getChannelData(0);
      const buckets = 300;
      const step = Math.max(1, Math.floor(ch0.length / buckets));
      const peaks = [];
      for (let i = 0; i < buckets; i++) {
        let maxSq = 0;
        const start = i * step;
        const end = Math.min(ch0.length, start + step);
        for (let j = start; j < end; j += Math.max(1, Math.floor(step / 64))) {
          const v = ch0[j] * ch0[j];
          if (v > maxSq) maxSq = v;
        }
        peaks.push(Math.min(1, maxSq));
      }
      cachedWaveforms.set(projectId, peaks);
      return JSON.stringify(peaks);
    } catch {
      return JSON.stringify([]);
    }
  }

  async function analyzeAudio(requestJson) {
    const req = JSON.parse(requestJson);
    const op = { progress: 0, cancelled: false };
    activeAnalyses.set(req.operation, op);
    try {
      const decoded = await decodeAudioSamples(req.projectId);
      if (!decoded) return JSON.stringify([]);
      const { buffer, offsetMs } = decoded;
      const ch0 = buffer.getChannelData(0);
      const sr = buffer.sampleRate;
      const windowMs = 50;
      const windowSamples = Math.max(1, Math.floor((sr * windowMs) / 1000));
      const quiet = [];
      const spans = req.spans || [];
      let totalWindows = 0;
      for (const s of spans) totalWindows += Math.ceil((s.end - s.start) / windowMs);
      let done = 0;
      let floorDb = req.threshold;
      if (req.adaptive) {
        const sampleDbs = [];
        for (let i = 0; i < ch0.length; i += windowSamples * 4) {
          let sum = 0;
          const end = Math.min(ch0.length, i + windowSamples);
          for (let j = i; j < end; j++) sum += ch0[j] * ch0[j];
          const rms = Math.sqrt(sum / Math.max(1, end - i));
          sampleDbs.push(rms > 1e-6 ? 20 * Math.log10(rms) : -90);
        }
        sampleDbs.sort((a, b) => a - b);
        const p15 = sampleDbs[Math.floor(sampleDbs.length * 0.15)] ?? -60;
        floorDb = Math.max(req.threshold, p15 + 6);
      }

      for (const span of spans) {
        let runStart = null;
        let runDbSum = 0;
        let runCount = 0;
        for (let t = span.start; t < span.end; t += windowMs) {
          if (op.cancelled) return JSON.stringify([]);
          const audioMs = Math.max(0, t - offsetMs);
          const s0 = Math.floor((audioMs / 1000) * sr);
          const s1 = Math.min(ch0.length, s0 + windowSamples);
          let sum = 0;
          for (let j = s0; j < s1; j++) sum += ch0[j] * ch0[j];
          const rms = s1 > s0 ? Math.sqrt(sum / (s1 - s0)) : 0;
          const db = rms > 1e-6 ? 20 * Math.log10(rms) : -90;
          if (db < floorDb) {
            if (runStart === null) { runStart = t; runDbSum = 0; runCount = 0; }
            runDbSum += db;
            runCount++;
          } else if (runStart !== null) {
            const dur = t - runStart;
            if (dur >= req.minimum) {
              const cutStart = runStart + req.before;
              const cutEnd = t - req.after - (req.pause || 0);
              if (cutEnd > cutStart) {
                quiet.push({
                  start: runStart, end: t, duration: dur,
                  dbfs: runDbSum / Math.max(1, runCount),
                  cutStart, cutEnd,
                });
              }
            }
            runStart = null;
          }
          done++;
          if (done % 10 === 0) op.progress = Math.min(1, done / Math.max(1, totalWindows));
        }
        if (runStart !== null && span.end - runStart >= req.minimum) {
          const cutStart = runStart + req.before;
          const cutEnd = span.end - req.after - (req.pause || 0);
          if (cutEnd > cutStart) {
            quiet.push({
              start: runStart, end: span.end, duration: span.end - runStart,
              dbfs: runDbSum / Math.max(1, runCount),
              cutStart, cutEnd,
            });
          }
        }
      }
      op.progress = 1;
      return JSON.stringify(quiet);
    } finally {
      activeAnalyses.delete(req.operation);
    }
  }

  // ---- Frame Extraction (independent of active playhead!) ----
  async function getHiddenMedia(projectId, kind, sourceMeta) {
    const key = `${projectId}:${kind}`;
    if (hiddenExtractMedia.has(key)) return hiddenExtractMedia.get(key).el;
    const blob = await storage().readMediaBlob(projectId, kind, sourceMeta);
    if (!blob) return null;
    const url = URL.createObjectURL(blob);
    const el = document.createElement('video');
    el.muted = true;
    el.playsInline = true;
    el.preload = 'auto';
    el.src = url;
    await waitMetadata(el);
    hiddenExtractMedia.set(key, { el, url });
    return el;
  }

  async function seekAndWait(el, timeSec) {
    const clamped = Math.max(0, Number.isFinite(el.duration) ? Math.min(timeSec, Math.max(0, el.duration - 0.02)) : timeSec);
    if (Math.abs(el.currentTime - clamped) < 0.01 && el.readyState >= 2) return;
    await new Promise((resolve) => {
      const done = () => {
        el.removeEventListener('seeked', done);
        resolve();
      };
      el.addEventListener('seeked', done);
      try { el.currentTime = clamped; } catch { resolve(); }
      setTimeout(resolve, 1500);
    });
  }

  function meanLumaChange(prev, curr) {
    if (!prev || !curr || prev.length !== curr.length) return 0;
    let total = 0;
    const pixels = curr.length / 4;
    for (let i = 0; i < curr.length; i += 4) {
      const l1 = 0.299 * prev[i] + 0.587 * prev[i + 1] + 0.114 * prev[i + 2];
      const l2 = 0.299 * curr[i] + 0.587 * curr[i + 1] + 0.114 * curr[i + 2];
      total += Math.abs(l2 - l1);
    }
    return total / (pixels * 255);
  }

  async function runSampleFrames(id, editJson, source, timesJson, width, height, png, quality, measure) {
    const project = await storage().getProject(id);
    if (!project) return JSON.stringify([]);
    const edit = JSON.parse(editJson);
    const times = JSON.parse(timesJson);
    const layout = edit.layout || storage().defaultTutorialLayout();
    const cw = layout.width || 1920;
    const ch = layout.height || 1080;
    const scale = Math.min(width / cw, height / ch);
    const outW = Math.max(16, Math.round(cw * scale));
    const outH = Math.max(16, Math.round(ch * scale));
    if (!sampleCanvas) {
      sampleCanvas = document.createElement('canvas');
      sampleCtx = sampleCanvas.getContext('2d', { willReadFrequently: true });
    }
    sampleCanvas.width = outW;
    sampleCanvas.height = outH;
    const canvas = sampleCanvas;
    const ctx = sampleCtx;
    const sourcesMap = {};
    for (const s of project.sources || []) {
      if (s.kind === 'microphone') continue;
      if (source === 'webcam' && s.kind !== 'camera') continue;
      if (source === 'screen' && s.kind !== 'screen' && s.kind !== 'composite') continue;
      const el = await getHiddenMedia(id, s.kind, s);
      if (el) sourcesMap[s.kind] = { el, offsetMs: s.offsetMs || 0 };
    }
    const results = [];
    let prevData = null;
    for (const t of times) {
      const srcMs = source === 'composite' ? sourceAtEdited(edit.ranges || [[0, project.duration]], t) : t;
      for (const [k, info] of Object.entries(sourcesMap)) {
        await seekAndWait(info.el, Math.max(0, (srcMs - info.offsetMs) / 1000));
      }
      if (source === 'composite') {
        const map = {};
        for (const [k, info] of Object.entries(sourcesMap)) map[k] = info.el;
        renderComposition(ctx, outW, outH, layout, map, editorBgImage);
      } else {
        const entry = source === 'webcam' ? sourcesMap.camera : (sourcesMap.screen || sourcesMap.composite);
        if (entry && entry.el.videoWidth && entry.el.videoHeight) {
          const vw = entry.el.videoWidth;
          const vh = entry.el.videoHeight;
          const fit = Math.min(width / vw, height / vh);
          const sw = Math.max(16, Math.round(vw * fit));
          const sh = Math.max(16, Math.round(vh * fit));
          if (canvas.width !== sw || canvas.height !== sh) {
            canvas.width = sw;
            canvas.height = sh;
          }
          ctx.fillStyle = '#0D1721';
          ctx.fillRect(0, 0, sw, sh);
          ctx.drawImage(entry.el, 0, 0, sw, sh);
        } else {
          ctx.fillStyle = '#0D1721';
          ctx.fillRect(0, 0, canvas.width, canvas.height);
        }
      }
      let change = 0;
      if (measure) {
        const data = ctx.getImageData(0, 0, canvas.width, canvas.height).data;
        change = meanLumaChange(prevData, data);
        prevData = data;
      }
      const dataUrl = canvas.toDataURL(png ? 'image/png' : 'image/jpeg', quality || 0.85);
      const base64 = dataUrl.substring(dataUrl.indexOf(',') + 1);
      results.push({ image: base64, actualMs: t, width: canvas.width, height: canvas.height, change });
    }
    return JSON.stringify(results);
  }

  // Serialize frame extraction so concurrent thumbnail calls never fight over the same <video> element or thrash GPU canvases.
  function sampleFrames(id, editJson, source, timesJson, width, height, png, quality, measure) {
    const job = sampleQueue.then(
      () => runSampleFrames(id, editJson, source, timesJson, width, height, png, quality, measure),
      () => runSampleFrames(id, editJson, source, timesJson, width, height, png, quality, measure),
    );
    sampleQueue = job.catch(() => {});
    return job;
  }

  async function thumbnail(id, timeMs) {
    const bucket = timeMs < 0 ? -1 : Math.round(timeMs / 250);
    const cacheKey = `${id}:${bucket}`;
    if (thumbCache.has(cacheKey)) return thumbCache.get(cacheKey);
    const project = await storage().getProject(id);
    if (!project) return '';
    const t = timeMs < 0 ? Math.min(500, Math.max(0, (project.duration || 1) - 1)) : timeMs;
    const raw = await sampleFrames(id, JSON.stringify(project.edit), 'composite', JSON.stringify([t]), 320, 180, false, 0.72, false);
    const list = JSON.parse(raw);
    if (!list.length) return '';
    const url = `data:image/jpeg;base64,${list[0].image}`;
    cacheThumbnail(cacheKey, url);
    return url;
  }

  // ---- Export (WebCodecs MP4 primary, honest WebM fallback) ----
  async function exportMovie(optionsJson, filename) {
    if (!editorProject || !editorEdit) throw new Error('Open a project first.');
    const opt = JSON.parse(optionsJson);
    exportProgress = 0;
    exportCancelled = false;
    const ranges = opt.rangeJson ? JSON.parse(opt.rangeJson) : (editorEdit.ranges || [[0, editorProject.duration]]);
    const totalMs = totalEditedMs(ranges);
    if (totalMs <= 0) throw new Error('Nothing to export.');

    const layout = editorEdit.layout || storage().defaultTutorialLayout();
    const cw = layout.width || 1920;
    const ch = layout.height || 1080;
    const factor = (opt.height || 1080) / Math.min(cw, ch);
    const outW = Math.max(2, Math.round((cw * factor) / 2) * 2);
    const outH = Math.max(2, Math.round((ch * factor) / 2) * 2);
    const fps = opt.fps || 30;
    const bitrate = Math.max(1_000_000, (opt.mbps || 12) * 1_000_000);
    const includeAudio = !opt.omitAudio && editorProject.channels > 0;
    const safeName = (filename || editorProject.name || 'FrameCast').replace(/[/\\:]/g, '-');

    const canWebCodecsMp4 = !!(globalThis.VideoEncoder && globalThis.FrameCastMp4Muxer);
    let h264Supported = false;
    let aacSupported = false;
    if (canWebCodecsMp4) {
      try {
        h264Supported = !!(await VideoEncoder.isConfigSupported({
          codec: 'avc1.42001f', width: outW, height: outH, framerate: fps, bitrate,
        }))?.supported;
      } catch {}
      if (includeAudio && globalThis.AudioEncoder) {
        try {
          aacSupported = !!(await AudioEncoder.isConfigSupported({
            codec: 'mp4a.40.2', sampleRate: 48000, numberOfChannels: 2, bitrate: 192_000,
          }))?.supported;
        } catch {}
      }
    }

    let blob;
    let ext;
    let formatLabel;
    if (h264Supported) {
      blob = await exportWithWebCodecs({ outW, outH, fps, bitrate, ranges, totalMs, layout, includeAudio: includeAudio && aacSupported });
      ext = 'mp4';
      formatLabel = 'MP4 (H.264' + (includeAudio && aacSupported ? '/AAC' : '') + ')';
    } else {
      blob = await exportWithWebMRecorder({ outW, outH, fps, bitrate, ranges, totalMs, layout });
      ext = 'webm';
      formatLabel = 'WebM (fallback — H.264 WebCodecs unavailable)';
    }

    if (exportCancelled || !blob) return null;
    const finalName = `${safeName}.${ext}`;

    // Save with File System Access API when supported, else browser download.
    let savedLocation = finalName;
    if (globalThis.showSaveFilePicker) {
      try {
        const fh = await globalThis.showSaveFilePicker({
          suggestedName: finalName,
          types: [{ description: formatLabel, accept: ext === 'mp4' ? { 'video/mp4': ['.mp4'] } : { 'video/webm': ['.webm'] } }],
        });
        const w = await fh.createWritable();
        await w.write(blob);
        await w.close();
        savedLocation = fh.name || finalName;
      } catch (e) {
        if (e?.name === 'AbortError') return null;
        triggerDownload(blob, finalName);
      }
    } else {
      triggerDownload(blob, finalName);
    }

    exportProgress = 1;
    lastExportMeta = {
      path: savedLocation,
      format: formatLabel,
      bytes: blob.size,
      durationMs: totalMs,
      width: outW,
      height: outH,
      fps,
    };
    return savedLocation;
  }

  async function exportWithWebCodecs({ outW, outH, fps, bitrate, ranges, totalMs, layout, includeAudio }) {
    const muxer = globalThis.FrameCastMp4Muxer.createMuxer({
      width: outW, height: outH, fps, sampleRate: 48000, channels: 2, hasAudio: includeAudio,
    });
    const canvas = document.createElement('canvas');
    canvas.width = outW;
    canvas.height = outH;
    const ctx = canvas.getContext('2d');
    const sourcesMap = {};
    for (const s of editorProject.sources || []) {
      if (s.kind === 'microphone') continue;
      const el = await getHiddenMedia(editorProject.id, s.kind, s);
      if (el) sourcesMap[s.kind] = { el, offsetMs: s.offsetMs || 0 };
    }
    const videoEncoder = new VideoEncoder({
      output: (chunk, meta) => muxer.addVideoChunk(chunk, meta),
      error: (err) => { editorError = err?.message || String(err); },
    });
    videoEncoder.configure({
      codec: 'avc1.42001f',
      width: outW,
      height: outH,
      framerate: fps,
      bitrate,
    });

    const totalFrames = Math.max(1, Math.ceil((totalMs / 1000) * fps));
    const frameDurUs = Math.round(1e6 / fps);
    for (let i = 0; i < totalFrames; i++) {
      if (exportCancelled) {
        try { videoEncoder.close(); } catch {}
        return null;
      }
      const editedMs = (i * 1000) / fps;
      const srcMs = sourceAtEdited(ranges, editedMs);
      const map = {};
      for (const [k, info] of Object.entries(sourcesMap)) {
        await seekAndWait(info.el, Math.max(0, (srcMs - info.offsetMs) / 1000));
        map[k] = info.el;
      }
      renderComposition(ctx, outW, outH, layout, map, editorBgImage);
      const vf = new VideoFrame(canvas, { timestamp: i * frameDurUs, duration: frameDurUs });
      videoEncoder.encode(vf, { keyFrame: i % (fps * 2) === 0 });
      vf.close();
      exportProgress = (i + 1) / (totalFrames * (includeAudio ? 1.15 : 1.0));
      if (i % 8 === 0) await new Promise(r => setTimeout(r, 0));
    }
    await videoEncoder.flush();
    videoEncoder.close();

    if (includeAudio) {
      const decoded = await decodeAudioSamples(editorProject.id);
      if (decoded && !exportCancelled) {
        const audioEncoder = new AudioEncoder({
          output: (chunk, meta) => muxer.addAudioChunk(chunk, meta),
          error: (err) => { editorError = err?.message || String(err); },
        });
        audioEncoder.configure({ codec: 'mp4a.40.2', sampleRate: 48000, numberOfChannels: 2, bitrate: 192_000 });
        const sr = 48000;
        const srcBuf = decoded.buffer;
        const srcSr = srcBuf.sampleRate;
        const chL = srcBuf.getChannelData(0);
        const chR = srcBuf.numberOfChannels > 1 ? srcBuf.getChannelData(1) : chL;
        const gain = editorEdit.muted ? 0 : (editorEdit.volume ?? 1);
        const chunkFrames = 1024;
        let outCursor = 0;
        for (const r of ranges) {
          const rStart = Math.max(0, r[0] - decoded.offsetMs);
          const rEnd = Math.max(rStart, r[1] - decoded.offsetMs);
          const framesInRange = Math.floor(((rEnd - rStart) / 1000) * sr);
          for (let f = 0; f < framesInRange; f += chunkFrames) {
            if (exportCancelled) break;
            const count = Math.min(chunkFrames, framesInRange - f);
            const planar = new Float32Array(count * 2);
            for (let k = 0; k < count; k++) {
              const srcIdx = Math.min(chL.length - 1, Math.floor(((rStart / 1000) + (f + k) / sr) * srcSr));
              planar[k] = srcIdx >= 0 ? chL[srcIdx] * gain : 0;
              planar[count + k] = srcIdx >= 0 ? chR[srcIdx] * gain : 0;
            }
            const audioData = new AudioData({
              format: 'f32-planar',
              sampleRate: sr,
              numberOfFrames: count,
              numberOfChannels: 2,
              timestamp: Math.round((outCursor / sr) * 1e6),
              data: planar,
            });
            audioEncoder.encode(audioData);
            audioData.close();
            outCursor += count;
          }
        }
        await audioEncoder.flush();
        audioEncoder.close();
      }
    }
    return muxer.finalize();
  }

  async function exportWithWebMRecorder({ outW, outH, fps, bitrate, ranges, totalMs, layout }) {
    const canvas = document.createElement('canvas');
    canvas.width = outW;
    canvas.height = outH;
    const ctx = canvas.getContext('2d');
    const sourcesMap = {};
    for (const s of editorProject.sources || []) {
      if (s.kind === 'microphone') continue;
      const el = await getHiddenMedia(editorProject.id, s.kind, s);
      if (el) sourcesMap[s.kind] = { el, offsetMs: s.offsetMs || 0 };
    }
    const stream = canvas.captureStream(fps);
    const mime = bestMime('screen') || 'video/webm';
    const recorder = new MediaRecorder(stream, { mimeType: mime, videoBitsPerSecond: bitrate });
    const chunks = [];
    recorder.ondataavailable = (e) => { if (e.data.size > 0) chunks.push(e.data); };
    const stopped = new Promise(r => { recorder.onstop = r; });
    recorder.start(250);
    const totalFrames = Math.max(1, Math.ceil((totalMs / 1000) * fps));
    for (let i = 0; i < totalFrames; i++) {
      if (exportCancelled) break;
      const srcMs = sourceAtEdited(ranges, (i * 1000) / fps);
      const map = {};
      for (const [k, info] of Object.entries(sourcesMap)) {
        await seekAndWait(info.el, Math.max(0, (srcMs - info.offsetMs) / 1000));
        map[k] = info.el;
      }
      renderComposition(ctx, outW, outH, layout, map, editorBgImage);
      exportProgress = (i + 1) / totalFrames;
      await new Promise(r => setTimeout(r, Math.round(1000 / fps)));
    }
    recorder.stop();
    await stopped;
    return exportCancelled ? null : new Blob(chunks, { type: mime });
  }

  function triggerDownload(blob, filename) {
    const url = URL.createObjectURL(blob);
    const a = document.createElement('a');
    a.href = url;
    a.download = filename;
    a.click();
    setTimeout(() => URL.revokeObjectURL(url), 60000);
  }

  // ---- Project Library CRUD ----
  async function manage(id, action, name) {
    if (action === 'duplicate') {
      const copy = await storage().duplicateProject(id);
      return copy.id;
    }
    if (action === 'deletePermanently') {
      await storage().deleteProjectPermanently(id);
      return id;
    }
    if (action === 'recover') {
      const recovered = await storage().recoverProject(id);
      return recovered.id;
    }
    const project = await storage().getProject(id);
    if (!project) throw new Error('Project not found.');
    if (action === 'rename') project.name = name;
    else if (action === 'trash') project.trash = true;
    else if (action === 'restore') project.trash = false;
    else if (action === 'reveal') {
      // No Finder on Web; export portable project metadata manifest as download.
      triggerDownload(
        new Blob([JSON.stringify(project, null, 2)], { type: 'application/json' }),
        `${project.name || id}-project.json`,
      );
      return id;
    }
    project.modified = Date.now() / 1000;
    await storage().saveProject(project);
    return id;
  }

  async function downloadSource(id, kind) {
    const project = await storage().getProject(id);
    const source = (project?.sources || []).find(s => s.kind === kind);
    const blob = await storage().readMediaBlob(id, kind, source);
    if (!blob) throw new Error('No saved media found for this source.');
    const ext = (blob.type || source?.mime || '').includes('mp4') ? 'mp4' : 'webm';
    triggerDownload(blob, `${project?.name || id}-${kind}.${ext}`);
  }

  return {
    detectCapabilities,
    checkPermissions,
    requestPermission,
    listDevices,
    attachPreview,
    startPreview,
    stopPreview,
    updatePreviewLayout,
    startRecording,
    stopRecording,
    getRecordingStatus,
    setIncludeSystemAudio(v) { includeSystemAudio = !!v; },
    listProjects: async () => JSON.stringify(await storage().listProjects()),
    openProject,
    updateEdit,
    saveProject,
    closeProject,
    editorCommand,
    editorStatus,
    previewQuality(h) { editorPreviewHeight = h || 720; drawEditorFrame(); },
    previewRanges(id, editJson) { editorPreviewOverride = editJson ? JSON.parse(editJson) : null; seekEditorMedia(0); drawEditorFrame(); },
    manage,
    importMovie,
    chooseBackground,
    backgroundPath: async (id) => (await storage().getBackgroundUrl(id)) || '',
    storage: async (action) => JSON.stringify(await storage().inspectStorage(action)),
    requestPersistentStorage: async () => await storage().requestPersistentStorage(),
    clearCache: async () => await storage().clearCache(),
    preferences: () => JSON.stringify(storage().getPreferences()),
    setPreferences: (json) => storage().setPreferences(JSON.parse(json)),
    thumbnail,
    waveform: getWaveform,
    analyzeAudio,
    analysisProgress: (op) => activeAnalyses.get(op)?.progress ?? 1,
    cancelAnalysis: (op) => { if (activeAnalyses.has(op)) activeAnalyses.get(op).cancelled = true; },
    sampleFrames,
    exportMovie,
    cancelExport: () => { exportCancelled = true; },
    exportMetadata: () => JSON.stringify(lastExportMeta),
    downloadSource,
    startTestTimer() { testTick = 0; clearInterval(testTimer); testTimer = setInterval(() => { testTick++; }, 1000); },
    stopTestTimer() { clearInterval(testTimer); testTimer = null; },
    getTestTick: () => testTick,
  };
})();
