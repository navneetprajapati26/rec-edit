// RECedit Web Media Engine
// Provides browser-native capture, independent MediaRecorder streams, background-safe recording,
// live composited preview, synchronized multi-source editor playback, Web Audio analysis &
// silence detection, arbitrary-timestamp frame extraction, and WebCodecs MP4 (or WebM) export.
globalThis.recedit = (() => {
  const storage = () => globalThis.RECeditStorage;
  const DEFAULT_FPS = 30;

  // Capture & recording state (completely independent of Flutter UI frames / visibility).
  const activeStreams = new Map(); // 'screen' | 'camera' | 'microphone' -> MediaStream
  let session = null; // active recording session
  const phone = () => globalThis.RECeditPhone;
  let phoneCamera = null; // { id, stream } while a phone is the camera
  const cameraIsPhone = () => !!phoneCamera && activeStreams.get('camera') === phoneCamera.stream;
  let captureParent = null;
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
  let editorDirty = false; // edits not yet written to storage
  let autosaveTimer = null;
  let editorWrite = Promise.resolve(); // keeps project writes in order
  let lastExportMeta = {};
  let exportProgress = 0;
  let importNotice = ''; // files an import left out, shown once through editorStatus()
  let exportCancelled = false;
  let activeAnalyses = new Map(); // operationId -> { progress, cancelled }
  let cachedWaveforms = new Map(); // projectId -> number[]
  let hiddenExtractMedia = new Map(); // projectId:kind -> { el, url }
  let testTimer = null;
  let testTick = 0;

  // Visibility & lifecycle warnings (never pause MediaRecorder on tab switch!).
  document.addEventListener('visibilitychange', () => {
    lastVisibilityState = document.visibilityState;
    if (lastVisibilityState === 'hidden') flushEditor();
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
    } else if (editorDirty) {
      flushEditor();
      e.preventDefault();
      e.returnValue = 'Your latest edits are still being saved.';
    }
  });
  window.addEventListener('pagehide', () => { flushEditor(); });

  // ---- H.264 profile and level ----
  // H.264 Table A-1 from level 3.1: [level_idc, macroblocks/s, macroblocks/frame, kbit/s].
  // The bitrates are the Baseline/Main limits; High allows 25% more.
  const H264_LEVELS = [
    [31, 108000, 3600, 14000], [32, 216000, 5120, 20000],
    [40, 245760, 8192, 20000], [41, 245760, 8192, 50000], [42, 522240, 8704, 50000],
    [50, 589824, 22080, 135000], [51, 983040, 36864, 240000], [52, 2073600, 36864, 240000],
    [60, 4177920, 139264, 240000], [61, 8355840, 139264, 480000], [62, 16711680, 139264, 800000],
  ];
  const H264_PROFILES = ['6400', '4d00', '4200']; // High, Main, Baseline

  // Lowest level that fits the output, as two hex digits, or null when none does.
  function h264Level(width, height, fps, bitrate) {
    const w = Math.ceil(width / 16);
    const h = Math.ceil(height / 16);
    const level = H264_LEVELS.find(([, perSecond, perFrame, kbps]) =>
      w * h <= perFrame && Math.max(w, h) <= Math.sqrt(perFrame * 8) &&
      w * h * fps <= perSecond && bitrate <= kbps * 1000);
    return level ? level[0].toString(16) : null;
  }

  // The encoder config to use for this output, or null when H.264 is unavailable.
  async function h264Config(width, height, framerate, bitrate) {
    const level = h264Level(width, height, framerate, bitrate);
    if (!level) return null;
    for (const profile of H264_PROFILES) {
      const config = { codec: `avc1.${profile}${level}`, width, height, framerate, bitrate };
      try {
        if ((await VideoEncoder.isConfigSupported(config))?.supported) return config;
      } catch {}
    }
    return null;
  }

  // ---- Capabilities detection ----
  async function detectCapabilities() {
    const hasMedia = !!navigator.mediaDevices;
    const screenCapture = !!(hasMedia && navigator.mediaDevices.getDisplayMedia && globalThis.MediaRecorder);
    const cameraCapture = !!(hasMedia && navigator.mediaDevices.getUserMedia && globalThis.MediaRecorder);
    const microphoneCapture = !!(hasMedia && navigator.mediaDevices.getUserMedia && globalThis.MediaRecorder);
    const phoneUnavailable = phone() ? await phone().unavailable() : 'A phone camera is not available here.';
    const webCodecs = !!(globalThis.VideoEncoder && globalThis.AudioEncoder && globalThis.EncodedVideoChunk && globalThis.EncodedAudioChunk);
    let h264Encoding = false;
    let aacEncoding = false;
    let hevcEncoding = false;
    if (webCodecs) {
      // The default export: 1080p, 30 fps, 14 Mbps.
      h264Encoding = !!(await h264Config(1920, 1080, 30, 14_000_000));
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
      phoneUnavailable,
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
    const paired = phone()?.camera();
    if (paired) cameras.push(paired);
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
    if (kind === 'asset_preview') {
      if (assetPlayer) element.replaceChildren(assetPlayer);
    } else if (kind === 'editor') {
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
    captureParent = config.projectId || null;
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
      // A phone and a local camera never stand in for each other.
      const wantsPhone = !!phone()?.isPhone(config.cameraId);
      if (activeStreams.has('camera') && (wantsPhone || cameraIsPhone()) && phoneCamera?.id !== config.cameraId) {
        activeStreams.get('camera').getTracks().forEach(t => t.stop());
        activeStreams.delete('camera');
      }
      if (wantsPhone && !isStreamLive('camera')) {
        phoneCamera = { id: config.cameraId, stream: phone().stream() };
        attachEndedHandler('camera', phoneCamera.stream);
        activeStreams.set('camera', phoneCamera.stream);
      }
      // Request or reuse camera stream.
      if (!wantsPhone && config.cameraId && config.cameraId !== 'none' && navigator.mediaDevices?.getUserMedia && !isStreamLive('camera')) {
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
      version: PROJECT_VERSION,
      tracks: [],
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
    if (cameraIsPhone()) phone().recording(true);
    const origin = performance.now();
    if (captureParent) { project.captureParent = captureParent; project.captureStorage = 'parent'; }
    if (captureParent || (isStreamLive('screen') && isStreamLive('camera'))) project.takeFolder = 'Takes/' + id;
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
        // Phone pictures leave a fixed time after capture. Its recorder starts and stops that much
        // later too, so its first picture belongs to the same moment as the first sound.
        const late = kind === 'camera' && cameraIsPhone() ? phone().DELAY_MS : 0;
        const trackSettings = { ...(late ? phone().size() : null), ...stream.getTracks()[0]?.getSettings?.() };
        const fileName = (project.takeFolder ? project.takeFolder + '/' : '') + kind + '.' + ext;
        const source = {
          id: `${id}-${kind}`,
          kind,
          mime: actualMime,
          codec: actualMime,
          fileName,
          relativePath: `Media/${fileName}`,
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
            const res = await storage().writeChunk(id, kind, chunkIdx, event.data, actualMime, fileName, source.storage);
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
            source.durationMs = Math.max(0, Math.round(performance.now() - origin - late - source.offsetMs));
            pending.then(resolve, resolve);
          };
        }));
        // Flush chunks every ~1s to OPFS/IndexedDB.
        if (late) {
          run.late = { recorder, ms: late, started: new Promise(resolve => setTimeout(() => {
            source.offsetMs = Math.round(performance.now() - origin - late);
            try { recorder.start(1000); } catch { run.interrupted = true; }
            resolve();
          }, late)) };
        } else {
          recorder.start(1000);
          run.recorders.push(recorder);
        }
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
      if (run.late) {
        await run.late.started;
        await new Promise(resolve => setTimeout(resolve, run.late.ms));
        if (run.late.recorder.state !== 'inactive') run.late.recorder.stop();
        else run.late.recorder.onstop();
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
      let folderWarning;
      try {
        await storage().mirrorTake(run.project);
      } catch (error) {
        folderWarning = 'Recording saved in the browser. Could not copy the take to the selected folder: ' + error.message;
      }
      previewState = 'playback';
      return JSON.stringify({
        path: `web://projects/${run.project.id}/Media/sources`,
        projectId: run.project.id,
        assetId: run.project.id,
        folderWarning,
        durationMs: totalDuration,
      });
    } finally {
      stopAllStreams();
      phone()?.recording(false);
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

  // ---- Timeline tracks (schema v3) ----
  // Same rules as lib/features/editor/domain/track_model.dart, checked by the shared cases
  // in test/fixtures/track_stacking.json. The first video track is the front.
  const PROJECT_VERSION = 3;

  function makeTrack(id, kind, name, suggestedRole, frame) {
    return { id, kind, name, suggestedRole, color: null, locked: false, hidden: false, muted: false,
      solo: false, syncLock: true, height: 56, frame };
  }

  const idKey = id => String(id ?? '').toLowerCase();
  const trackIndex = tracks => new Map(tracks.map(t => [idKey(t.id), t]));

  // Clips that make the picture at `ms`, back to front.
  function pictureClipsAt(tracks, clips, ms) {
    const video = tracks.filter(t => t.kind === 'video');
    const solo = video.some(t => t.solo === true);
    return video.reverse().filter(t => t.hidden !== true && (!solo || t.solo === true)).flatMap(t =>
      clips.filter(c => idKey(c.trackId) === idKey(t.id) && ms >= c.timelineStartMs && ms < c.timelineEndMs &&
        (c.layerOverride || t.frame)?.visible !== false));
  }

  // Hiding a track does not silence it. While an audio track is soloed, only
  // soloed tracks of either kind are heard.
  function audibleClips(tracks, clips) {
    const byId = trackIndex(tracks);
    const solo = tracks.some(t => t.kind === 'audio' && t.solo === true);
    return clips.filter(c => {
      const track = byId.get(idKey(c.trackId));
      return track && !c.muted && (c.volume ?? 0) > 0 && !track.muted && (!solo || track.solo === true);
    });
  }

  function canvasFrame(layout) {
    return { x: 0, y: 0, width: layout.width ?? 1920, height: layout.height ?? 1080, fill: false, radius: 0,
      shape: 'rounded', visible: true, mirror: false, locked: true, matte: '0D1721', border: 0,
      borderColor: 'FFFFFF', padding: 0 };
  }

  // The clip's own frame, else its track's, else the full canvas.
  function resolveClipFrame(clip, track, layout) {
    return clip.layerOverride || { ...(track?.frame || canvasFrame(layout)), fill: clip.fitMode === 'fill' };
  }

  // 32-bit FNV-1a, identical to deterministicUuid() in edit_model.dart.
  function deterministicUuid(seed) {
    const bytes = [seed, '1:' + seed, '2:' + seed, '3:' + seed].flatMap(input => {
      let hash = 0x811c9dc5;
      for (const byte of new TextEncoder().encode(input)) hash = Math.imul(hash ^ byte, 0x01000193) >>> 0;
      return [hash >>> 24, (hash >>> 16) & 255, (hash >>> 8) & 255, hash & 255];
    });
    bytes[6] = (bytes[6] & 0x0f) | 0x50;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    const hex = bytes.map(b => b.toString(16).padStart(2, '0')).join('');
    return [hex.slice(0, 8), hex.slice(8, 12), hex.slice(12, 16), hex.slice(16, 20), hex.slice(20)].join('-');
  }

  // v2 lanes, top to bottom.
  const LANES = { overlay: 'Overlay', camera: 'Camera', screen: 'Screen', main: 'Main', audio: 'Audio' };
  const roleOfLane = lane => lane === 'main' || lane === 'overlay' ? 'video' : lane;

  function laneTrack(projectId, lane, frame) {
    return makeTrack(deterministicUuid(`${projectId}:track:${lane}:1`), lane === 'audio' ? 'audio' : 'video',
      LANES[lane], roleOfLane(lane), frame);
  }

  // Every style field with its default, so equal frames compare equal.
  function normalizedFrame(f) {
    return { x: f.x ?? 0, y: f.y ?? 0, width: f.width ?? 1, height: f.height ?? 1, radius: f.radius ?? 32,
      border: f.border ?? 0, borderColor: f.borderColor ?? 'FFFFFF', matte: f.matte ?? '0D1721',
      padding: f.padding ?? 0, fill: false, mirror: f.mirror ?? false, visible: f.visible ?? true,
      locked: f.locked ?? true, shape: f.shape ?? 'rounded',
      ...(f.opacity != null ? { opacity: f.opacity } : {}), ...(Array.isArray(f.crop) ? { crop: f.crop } : {}) };
  }

  // Gives the track the frame most of its clips use, so a preset can move them
  // together. Clips that differ keep their own; the picture is unchanged.
  function liftFrame(members, laneFrame, layout) {
    const compare = (a, b) => a < b ? -1 : a > b ? 1 : 0;
    const ordered = [...members].sort((a, b) => a.timelineStartMs - b.timelineStartMs || compare(a.id, b.id));
    const uses = new Map(); // normalized frame -> { frame, count, fill }
    const keys = ordered.map(clip => {
      const own = clip.layerOverride;
      const fill = clip.fitMode === 'fill';
      if (own && (own.visible === false || !!own.fill !== fill)) return null;
      const frame = own || laneFrame;
      const key = frame ? JSON.stringify(normalizedFrame(frame)) : '';
      if (!uses.has(key)) uses.set(key, { frame, count: 0, fill });
      uses.get(key).count++;
      return key;
    });
    if (!uses.size) return laneFrame;
    const best = Math.max(...[...uses.values()].map(u => u.count));
    const [winner, { frame, fill }] = [...uses].find(([, u]) => u.count === best);
    ordered.forEach((clip, i) => {
      if (keys[i] === winner) clip.layerOverride = null;
      else if (!clip.layerOverride) {
        clip.layerOverride = { ...structuredClone(laneFrame || canvasFrame(layout)), fill: clip.fitMode === 'fill' };
      }
    });
    return frame ? { ...normalizedFrame(structuredClone(frame)), fill } : null;
  }

  // Rewrites v2 clips in place and returns their tracks, top to bottom.
  //
  // This differs from the Mac migration on purpose: a project must look the same
  // after the upgrade as it did in the browser. The v2 web engine
  //  - drew main, screen, camera, overlay in that order and ignored zIndex between
  //    lanes, so there is always one track per lane in that fixed order;
  //  - gave overlays without a frame the full canvas, not the screen frame;
  //  - used layout.screen and layout.camera as they were, including visible: false;
  //  - always took `fill` from fitMode, even for a clip with its own frame.
  function migrateClipsToTracks(projectId, clips, layout) {
    const tracks = [];
    for (const lane of Object.keys(LANES)) {
      const members = clips.filter(c => c.track === lane);
      if (!members.length) continue;
      for (const clip of members) {
        if (clip.layerOverride) clip.layerOverride.fill = clip.fitMode === 'fill';
        else clip.layerOverride = null;
      }
      const laneFrame = lane === 'screen' || lane === 'camera' ? layout[lane] || null : null;
      const track = laneTrack(projectId, lane, lane === 'audio' ? null : liftFrame(members, laneFrame, layout));
      for (const clip of members) {
        delete clip.track;
        delete clip.zIndex;
        clip.trackId = track.id;
        clip.sourceRole = roleOfLane(lane);
      }
      tracks.push(track);
    }
    return tracks;
  }

  // Upgrades a stored project in memory. Returns false when it is already current.
  function upgradeProject(project) {
    if ((project.version ?? 0) >= PROJECT_VERSION) return false;
    const layout = project.edit?.layout || storage().defaultTutorialLayout();
    const clips = structuredClone(project.clips || project.edit?.clips || []);
    // Only replace the old default inset. Keep explicitly edited frames.
    if (isDefaultInset(layout.camera)) {
      const assets = project.assets || project.edit?.assets || [];
      for (const clip of clips) {
        if (clip.track === 'camera' && !clip.layerOverride && assets.find(a => a.id === clip.assetId)?.kind === 'camera_only') {
          clip.layerOverride = fullCanvasFrame(layout);
        }
      }
    }
    project.version = PROJECT_VERSION;
    project.tracks = migrateClipsToTracks(project.id, clips, layout);
    project.clips = clips;
    if (project.edit) {
      if (project.edit.clips) project.edit.clips = clips;
      project.edit.tracks = project.tracks;
    }
    return true;
  }

  // Reads a project that may not be open, e.g. for a library thumbnail, without saving it.
  async function readProject(id) {
    const project = await storage().getProject(id);
    if (project) upgradeProject(project);
    return project;
  }

  // ---- Editor Playback Engine ----

  // Once a recording's sources are assets, clips own playback, audio and export.
  function legacySources(project) {
    return project?.sourcesAdopted ? [] : project?.sources || [];
  }

  function isDefaultInset(frame) {
    return frame?.x === 1646 && frame.y === 810 && frame.width === 262 && frame.height === 262;
  }
  function fullCanvasFrame(layout) {
    return { ...layout.camera, x: 0, y: 0, width: layout.width, height: layout.height,
      radius: 0, padding: 0, border: 0, shape: 'rectangle', fill: true };
  }

  // A recording made from Home stores only raw `sources`. Give it the same assets
  // and clips as a take recorded inside a project, so later takes join it on the
  // timeline. The source files stay untouched.
  async function adoptSources(project) {
    if (project.sourcesAdopted || project.captureParent || !project.sources?.length) return false;
    if ((project.assets?.length || 0) > 198 || (project.assetFolders?.length || 0) > 99) return false;
    const files = {};
    const tracks = {};
    const byRole = {};
    for (const source of project.sources) {
      const role = { microphone: 'audio', composite: 'main' }[source.kind] || source.kind;
      const blob = await storage().readMediaBlob(project.id, source.kind, source);
      if (!blob) continue;
      const name = source.fileName || source.kind + (blob.type.includes('mp4') ? '.mp4' : '.webm');
      // Clips look media up by file name; IndexedDB recordings are keyed by kind.
      if (source.storage !== 'opfs') await storage().saveMediaBlob(project.id, name, blob, name);
      files[role] = name;
      byRole[role] = source;
      if (role !== 'main') tracks[role] = { trackID: Object.keys(tracks).length + 1, offsetSec: (source.offsetMs || 0) / 1000 };
    }
    const flattened = !!files.main;
    const primary = files.main || files.screen || files.camera;
    if (!primary) return false;

    const edit = project.edit;
    const layout = edit.layout;
    const ranges = (edit.ranges?.length ? edit.ranges : [[0, project.duration]]).filter(r => r[1] > r[0]);
    const kind = flattened ? 'flattened_legacy'
      : files.screen && files.camera ? 'screen_camera' : files.screen ? 'screen_only' : 'camera_only';
    const picture = byRole.main || byRole.screen || byRole.camera;
    const created = project.created || 0;
    const hasAudio = flattened ? project.channels > 0 : !!files.audio;
    // Folder names are limited to 128 UTF-8 bytes.
    let label = (project.name || '').trim() || 'Recording';
    while (new TextEncoder().encode(label).length > 128) label = Array.from(label).slice(0, -1).join('');
    const asset = {
      id: project.id, kind, label, relativeMediaPath: 'Media/' + primary, tracks,
      ...(flattened ? {} : { webTrackFiles: files }),
      channels: hasAudio ? 1 : 0, audioRate: hasAudio ? 48000 : 0,
      width: Math.round(picture.width || project.width || 0), height: Math.round(picture.height || project.height || 0),
      fps: project.fps || 30, mediaDurationMs: Math.max(project.duration || 0, ...ranges.map(r => r[1])),
      createdAt: created, origin: flattened ? 'imported' : 'recorded',
      ...(flattened ? {} : { metadata: { captureMode: kind, initialLayout: project.initialLayout || structuredClone(layout) } }),
    };
    const assets = [asset];
    const folders = [];
    if (kind === 'screen_camera') {
      const camera = cameraSource(asset);
      camera.width = Math.round(byRole.camera.width || asset.width);
      camera.height = Math.round(byRole.camera.height || asset.height);
      asset.metadata.takeCameraId = camera.id;
      asset.folderId = asset.id;
      asset.label = 'Screen';
      assets.push(camera);
      folders.push({ id: asset.id, name: label, createdAt: created });
    }

    const clips = [];
    const groups = [];
    let cursor = 0;
    // A project that already has clips lost this take to an older build. Return it
    // to Assets and leave the current timeline alone.
    if (!project.clips?.length) {
      const visuals = edit.visualClips || [];
      for (const visual of visuals) {
        assets.push({ id: visual.id, kind: visual.origin === 'ai_generated' ? 'ai_video' : 'imported_video',
          label: visual.label || 'Visual Clip', relativeMediaPath: visual.relativeMediaPath,
          mediaDurationMs: visual.mediaDurationMs, width: 0, height: 0, fps: 30, channels: 0, audioRate: 0,
          tracks: {}, createdAt: created, origin: visual.origin || 'imported',
          metadata: { prompt: visual.prompt, transcriptRef: visual.transcriptRef } });
      }
      const frames = {};
      for (const role of Object.keys(files)) {
        // The track holds the recorded frame, so a preset can move the whole take.
        if (role === 'audio' || !layout[role]) continue;
        frames[role] = kind === 'camera_only' && isDefaultInset(layout.camera) ? fullCanvasFrame(layout) : structuredClone(layout[role]);
        frames[role].fill = !!layout[role].fill;
      }
      const lanes = Object.keys(LANES).filter(lane => lane === 'overlay' ? visuals.length : files[lane]);
      project.tracks = lanes.map(lane => laneTrack(project.id, lane, frames[lane] || null));
      const trackIds = Object.fromEntries(lanes.map((lane, i) => [lane, project.tracks[i].id]));
      const roles = flattened ? ['main'] : ['screen', 'camera', 'audio'].filter(role => files[role]);
      ranges.forEach(([start, end], index) => {
        const groupId = roles.length > 1 ? crypto.randomUUID() : null;
        const members = roles.map(role => {
          const sound = role === 'audio' || role === 'main';
          return { id: crypto.randomUUID(), trackId: trackIds[role], sourceRole: roleOfLane(role),
            assetId: role === 'camera' && asset.metadata.takeCameraId ? asset.metadata.takeCameraId : asset.id,
            sourceStartMs: start, sourceEndMs: end, timelineStartMs: cursor, timelineEndMs: cursor + end - start,
            label: null, groupId, muted: !sound, volume: sound ? 1 : 0, // the project's own volume and mute still apply
            fitMode: layout[role]?.fill ? 'fill' : 'fit', layerOverride: null, placeholder: false };
        });
        clips.push(...members);
        if (groupId) groups.push({ id: groupId, name: `Segment ${index + 1}`, clipIds: members.map(c => c.id), color: null, createdAt: created });
        for (const visual of visuals) {
          const from = Math.max(visual.timelineStartMs, start);
          const to = Math.min(visual.timelineEndMs, end);
          if (to <= from) continue;
          const sourceStart = visual.sourceStartMs + from - visual.timelineStartMs;
          clips.push({ id: crypto.randomUUID(), assetId: visual.id, trackId: trackIds.overlay, sourceRole: 'video',
            sourceStartMs: sourceStart, sourceEndMs: sourceStart + to - from,
            timelineStartMs: cursor + from - start, timelineEndMs: cursor + to - start,
            label: visual.label || null, groupId: null, muted: !!visual.muted, volume: visual.volume || 0,
            fitMode: visual.fitMode || 'fit', layerOverride: null, placeholder: false });
        }
        cursor += end - start;
      });
      delete edit.visualClips;
    }

    project.assets = [...assets, ...(project.assets || [])];
    project.assetFolders = [...folders, ...(project.assetFolders || [])];
    if (clips.length) {
      project.clips = clips;
      project.groups = groups;
      project.duration = project.editedDuration = cursor;
    }
    project.flattened = flattened;
    project.sourcesAdopted = true;
    return true;
  }

  async function openProject(id) {
    await closeProject();
    const project = await storage().getProject(id);
    if (!project) throw new Error('Project not found.');
    if (project.version > PROJECT_VERSION) throw new Error('Newer project version. Update RECedit.');
    // Kept outside the project, which is sent to Dart and rewritten on every save.
    if ((project.version ?? 0) < PROJECT_VERSION) await storage().keepBeforeUpgrade(project);
    let migrated = upgradeProject(project);
    if (await adoptSources(project)) migrated = true;
    // Older web builds saved the two source files without Assets-panel entries.
    for (const asset of [...(project.assets || [])]) {
      if (asset.kind !== 'screen_camera' || !asset.webTrackFiles?.camera || asset.metadata?.takeCameraId ||
          project.assetFolders?.some(f => f.id === asset.id)) continue;
      (project.assetFolders ??= []).push({ id: asset.id, name: asset.label, parentId: asset.folderId || null, createdAt: asset.createdAt });
      const camera = cameraSource(asset);
      (asset.metadata ??= {}).takeCameraId = camera.id;
      project.assets.push(camera);
      asset.folderId = asset.id;
      asset.label = 'Screen';
      migrated = true;
    }
    if (migrated) {
      Object.assign(project.edit, { assets: project.assets, tracks: project.tracks || [], clips: project.clips || [], groups: project.groups || [], assetFolders: project.assetFolders || [] });
      await storage().saveProject(project);
    }
    editorProject = project;
    editorEdit = structuredClone(editorPreviewOverride || project.edit);
    editorPositionMs = 0;
    editorPlaying = false;
    editorError = '';
    editorSaveError = '';
    editorSavedRevision = 0;
    editorPendingRevision = 0;
    editorDirty = false;
    editorMedia = {};
    editorUrls = [];

    for (const s of legacySources(project)) {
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
    await prepareClips(project, editorEdit, 'preview');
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

  // Clips own the timeline length, including when all of them were removed.
  function editorLengthMs(ranges) {
    const clips = editorEdit?.clips || [];
    return clips.length || editorProject?.sourcesAdopted
      ? Math.max(0, ...clips.map(c => c.timelineEndMs)) : totalEditedMs(ranges);
  }

  function seekEditorMedia(editedMs) {
    if (!editorEdit) return;
    const ranges = editorPreviewOverride?.ranges || editorEdit.ranges || [[0, editorProject?.duration || 1000]];
    const dur = editorLengthMs(ranges);
    editorPositionMs = Math.max(0, Math.min(dur, editedMs));
    const srcMs = sourceAtEdited(ranges, editorPositionMs);
    for (const s of legacySources(editorProject)) {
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
    const vw = mediaEl.videoWidth || mediaEl.displayWidth || mediaEl.width || 0;
    const vh = mediaEl.videoHeight || mediaEl.displayHeight || mediaEl.height || 0;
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
    // Parked at the very end, hold the last frame instead of going black.
    const last = Math.max(0, ...renderClips(editorProject, editorEdit).map(c => c.timelineEndMs - 1));
    const layers = clipLayers(editorProject, editorEdit, Math.min(editorPositionMs, last), 'preview', editorPlaying);
    drawClipLayers(editorCtx, targetW, targetH, layout, layers);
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
      const dur = editorLengthMs(ranges);
      editorPositionMs = Math.min(dur, editorPositionMs + dt);
      if (editorPositionMs >= dur) {
        pauseEditor();
        editorPositionMs = dur;
        drawEditorFrame();
        return;
      }
      // Keep media elements synchronized across cuts!
      const srcMs = sourceAtEdited(ranges, editorPositionMs);
      for (const s of legacySources(editorProject)) {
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
    for (const entry of clipElements.values()) entry.el.pause?.();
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
        if (editorPositionMs >= editorLengthMs(ranges)) seekEditorMedia(0);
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
    editorDirty = true;
    cachedWaveforms.delete(id);
    if (Array.isArray(editorEdit.clips)) {
      editorEdit.tracks ??= editorProject.tracks || [];
      for (const field of ['assets', 'tracks', 'clips', 'groups', 'assetFolders']) {
        if (editorEdit[field]) editorProject[field] = editorEdit[field];
      }
      editorProject.duration = Math.max(0, ...editorEdit.clips.map(c => c.timelineEndMs));
      editorProject.editedDuration = editorProject.duration;
      editorProject.channels = editorEdit.assets?.some(a => a.channels > 0) ? 2 : 0;
    }
    editorProject.edit = editorEdit;
    editorProject.modified = Date.now() / 1000;
    // Same delay as the Mac editor, so a drag becomes one write.
    clearTimeout(autosaveTimer);
    autosaveTimer = setTimeout(flushEditor, 450);
    await prepareClips(editorProject, editorEdit, 'preview');
    await ensureBgImage();
    drawEditorFrame();
  }

  // Writes the open project. Queued so an older write never lands last.
  function saveProject() {
    clearTimeout(autosaveTimer);
    const write = async () => {
      const project = editorProject;
      if (!project) return;
      const revision = editorPendingRevision;
      editorDirty = false;
      try {
        await storage().saveProject(project);
        if (editorProject === project) {
          editorSavedRevision = Math.max(editorSavedRevision, revision);
          editorSaveError = '';
        }
      } catch (e) {
        if (editorProject === project) {
          editorDirty = true;
          editorSaveError = e?.message || String(e);
        }
        throw e;
      }
    };
    editorWrite = editorWrite.catch(() => {}).then(write);
    return editorWrite;
  }

  // Background save. Failures reach the editor through editorStatus().
  async function flushEditor() {
    if (editorDirty) await saveProject().catch(() => {});
  }

  async function closeProject() {
    pauseEditor();
    await flushEditor();
    await editorWrite.catch(() => {});
    clearTimeout(autosaveTimer);
    editorDirty = false;
    for (const key of clipElements.keys()) dropClip(key);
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
    const notice = importNotice;
    importNotice = '';
    return JSON.stringify({
      position: Math.round(editorPositionMs),
      playing: editorPlaying,
      saved: editorSavedRevision,
      progress: exportProgress,
      saveError: editorSaveError,
      error: editorError || notice,
    });
  }

  // ---- Import Video & Background ----
  function pickFiles(accept, multiple = true) {
    return new Promise((resolve) => {
      const input = document.createElement('input');
      input.type = 'file';
      input.accept = accept;
      input.multiple = multiple;
      input.onchange = () => resolve([...(input.files || [])]);
      input.oncancel = () => resolve([]);
      input.click();
    });
  }
  const pickFile = async accept => (await pickFiles(accept, false))[0] || null;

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
      version: PROJECT_VERSION,
      tracks: [],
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
  async function decodeSound(data) {
    const AudioCtx = globalThis.AudioContext || globalThis.webkitAudioContext;
    if (!AudioCtx) throw new Error('This browser cannot decode audio.');
    const ctx = new AudioCtx();
    try {
      return await ctx.decodeAudioData(data);
    } finally {
      try { await ctx.close(); } catch {}
    }
  }

  // The file with an asset's sound. A separate microphone file starts slightly after the recording does.
  async function assetSound(project, asset) {
    const microphone = asset.webTrackFiles?.audio;
    const name = microphone || asset.relativeMediaPath.split('/').pop();
    const blob = await storage().readMediaBlob(project.id, name, { fileName: name });
    if (!blob) throw new Error('Missing audio for ' + asset.label);
    return { data: await blob.arrayBuffer(), offsetMs: microphone ? (asset.tracks?.audio?.offsetSec || 0) * 1000 : 0 };
  }

  // With `assetId`, the sound of that asset in its own time. Without it, the edited
  // timeline of a project with clips, or the original recording.
  async function decodeAudioSamples(projectId, assetId) {
    const project = editorProject?.id === projectId ? editorProject : await readProject(projectId);
    if (!project) return null;
    if (assetId) {
      const asset = project.assets?.find(a => a.id === assetId);
      if (!asset) throw new Error('Unknown project asset.');
      if (!asset.channels || !asset.relativeMediaPath) throw new Error(`"${asset.label}" has no sound.`);
      const { data, offsetMs } = await assetSound(project, asset);
      return { buffer: await decodeSound(data), offsetMs };
    }
    if ((project.edit?.clips || project.clips)?.length) return mixClipAudio(project);
    const sources = legacySources(project);
    const src = sources.find(s => s.kind === 'microphone') || sources.find(s => s.kind === 'composite');
    if (!src) return null;
    const blob = await storage().readMediaBlob(projectId, src.kind, src);
    if (!blob) return null;
    return { buffer: await decodeSound(await blob.arrayBuffer()), offsetMs: src.offsetMs || 0 };
  }

  const speechJobs = new Map();
  async function speechAvailability(locale) {
    const Recognition = globalThis.SpeechRecognition || globalThis.webkitSpeechRecognition;
    let available = false;
    let reason = 'Speech analysis is not supported in this browser, because it has no on-device speech recognition. It is available in the Mac app.';
    if (Recognition?.available && 'processLocally' in Recognition.prototype) {
      try {
        available = await Recognition.available({ langs: [locale], processLocally: true }) === 'available';
        reason = available ? '' : `Install the on-device speech language pack for ${locale} in your browser.`;
      } catch (error) { reason = String(error); }
    }
    return JSON.stringify({ available, supportsOnDevice: available, authorizationStatus: available ? 'authorized' : 'unavailable', reason });
  }

  async function analyzeSpeech(operation, id, rangesJson, locale, assetId) {
    const status = JSON.parse(await speechAvailability(locale));
    if (!status.available) return JSON.stringify({ ...status, locale, segments: [] });
    if (speechJobs.has(operation)) throw new Error('Speech analysis already running.');
    const Recognition = globalThis.SpeechRecognition || globalThis.webkitSpeechRecognition;
    const job = { cancelled: false, progress: 0, abort: null };
    speechJobs.set(operation, job);
    let context;
    try {
      const decoded = await decodeAudioSamples(id, assetId);
      if (!decoded) throw new Error('No recorded audio available.');
      context = new AudioContext();
      if (context.state !== 'running') {
        throw new Error('Enable audio playback in this tab before transcribing.');
      }
      const segments = [];
      const ranges = JSON.parse(rangesJson);
      for (let i = 0; i < ranges.length; i++) {
        if (job.cancelled) throw new Error('Speech analysis cancelled.');
        const [a, b] = ranges[i];
        const start = Math.max(a, decoded.offsetMs);
        const end = Math.min(b, decoded.offsetMs + decoded.buffer.duration * 1000);
        if (end <= start) continue;
        const source = context.createBufferSource();
        source.buffer = decoded.buffer;
        const destination = context.createMediaStreamDestination();
        source.connect(destination);
        const track = destination.stream.getAudioTracks()[0];
        const recognition = new Recognition();
        recognition.lang = locale;
        recognition.processLocally = true;
        recognition.continuous = true;
        const words = [];
        try {
          await new Promise((resolve, reject) => {
            const timer = setTimeout(() => reject(new Error('Speech analysis timed out.')), end - start + 15000);
            const finish = (error) => {
              clearTimeout(timer);
              if (error) reject(error); else resolve();
            };
            job.abort = () => finish(new Error('Speech analysis cancelled.'));
            recognition.onresult = event => {
              for (let j = event.resultIndex; j < event.results.length; j++) {
                if (event.results[j].isFinal) words.push(event.results[j][0].transcript);
              }
            };
            recognition.onerror = event => finish(new Error(event.error));
            recognition.onend = () => finish();
            recognition.onstart = () => source.start(0, (start - decoded.offsetMs) / 1000, (end - start) / 1000);
            source.onended = () => recognition.stop();
            try { recognition.start(track); } catch (error) { finish(error); }
          });
        } finally {
          job.abort = null;
          source.onended = null;
          recognition.onstart = null;
          recognition.abort();
          source.disconnect();
          track.stop();
        }
        if (words.length) segments.push({ start, end: Math.floor(end), text: words.join(' ').trim() });
        job.progress = (i + 1) / ranges.length;
      }
      return JSON.stringify({ available: true, locale, segments });
    } finally {
      speechJobs.delete(operation);
      if (context) await context.close();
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
      const decoded = await decodeAudioSamples(req.projectId, req.assetId);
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
    const project = await readProject(id);
    if (!project) return JSON.stringify([]);
    const edit = JSON.parse(editJson);
    const times = JSON.parse(timesJson);
    await prepareClips(project, edit, 'sample');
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
    for (const s of source === 'composite' ? legacySources(project) : project.sources || []) {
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
        const layers = clipLayers(project, edit, t, 'sample');
        await Promise.all(layers.filter(l => l.el.tagName === 'VIDEO').map(l => seekAndWait(l.el, l.seconds)));
        drawClipLayers(ctx, outW, outH, layout, layers);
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
    const project = await readProject(id);
    if (!project) return '';
    if (timeMs < 0 && project.customThumbnailPath) return await customThumbnail(id) || '';
    if (project.version > PROJECT_VERSION) return ''; // listed, but this build cannot draw it
    const t = timeMs < 0 ? Math.min(500, Math.max(0, (project.duration || 1) - 1)) : timeMs;
    const raw = await sampleFrames(id, JSON.stringify(project.edit), 'composite', JSON.stringify([t]), 320, 180, false, 0.72, false);
    const list = JSON.parse(raw);
    if (!list.length) return '';
    const url = `data:image/jpeg;base64,${list[0].image}`;
    cacheThumbnail(cacheKey, url);
    return url;
  }

  // ---- Export loudness (ITU-R BS.1770) ----
  // K-weighting: a high shelf for the head, then a high pass. Each row is b0 b1 b2 a1 a2.
  function kWeighting(sampleRate) {
    let k = Math.tan(Math.PI * 1681.974450955533 / sampleRate);
    let q = 0.7071752369554196;
    let a0 = 1 + k / q + k * k;
    const high = 10 ** (3.999843853973347 / 20);
    const mid = high ** 0.4996667741545416;
    const shelf = [(high + mid * k / q + k * k) / a0, 2 * (k * k - high) / a0, (high - mid * k / q + k * k) / a0,
      2 * (k * k - 1) / a0, (1 - k / q + k * k) / a0];
    k = Math.tan(Math.PI * 38.13547087602444 / sampleRate);
    q = 0.5003270373238773;
    a0 = 1 + k / q + k * k;
    return [shelf, [1, -2, 1, 2 * (k * k - 1) / a0, (1 - k / q + k * k) / a0]];
  }

  // Measures sound added piece by piece. Each channel counts fully, as in stereo.
  function loudnessMeter(sampleRate, channelCount) {
    const [s, h] = kWeighting(sampleRate);
    const memory = Array.from({ length: channelCount }, () => [0, 0, 0, 0]);
    const hopFrames = Math.round(sampleRate / 10); // blocks of 400 ms start every 100 ms
    const hops = [];
    let energy = 0;
    let filled = 0;
    let peak = 0;
    const loudness = power => -0.691 + 10 * Math.log10(power);
    const mean = list => list.reduce((sum, v) => sum + v, 0) / list.length;
    return {
      add(channels, start = 0, end = channels[0].length) {
        while (start < end) {
          const stop = Math.min(end, start + hopFrames - filled);
          channels.forEach((samples, c) => {
            let [s1, s2, h1, h2] = memory[c];
            for (let i = start; i < stop; i++) {
              const x = samples[i];
              if (Math.abs(x) > peak) peak = Math.abs(x);
              const y = s[0] * x + s1;
              s1 = s[1] * x - s[3] * y + s2;
              s2 = s[2] * x - s[4] * y;
              const z = h[0] * y + h1;
              h1 = h[1] * y - h[3] * z + h2;
              h2 = h[2] * y - h[4] * z;
              energy += z * z;
            }
            memory[c] = [s1, s2, h1, h2];
          });
          filled += stop - start;
          start = stop;
          if (filled === hopFrames) {
            hops.push(energy / hopFrames);
            energy = filled = 0;
          }
        }
      },
      // Integrated loudness is -Infinity for silence and for less than 400 ms.
      result() {
        const blocks = [];
        for (let i = 3; i < hops.length; i++) blocks.push((hops[i - 3] + hops[i - 2] + hops[i - 1] + hops[i]) / 4);
        const loud = blocks.filter(power => loudness(power) > -70);
        const gate = loud.length ? loudness(mean(loud)) - 10 : 0;
        const kept = loud.filter(power => loudness(power) > gate);
        return { lufs: kept.length ? loudness(mean(kept)) : -Infinity, peak };
      },
    };
  }

  // One constant gain for the whole movie. The peak stays at or below -1 dBFS.
  function loudnessGain(targetLufs, { lufs, peak }) {
    if (!Number.isFinite(lufs) || !peak) return null;
    return Math.min(10 ** ((targetLufs - lufs) / 20), 10 ** (-1 / 20) / peak);
  }

  async function exportGain(decoded, ranges, targetLufs) {
    const volume = editorEdit.muted ? 0 : editorEdit.volume ?? 1;
    if (targetLufs == null || !volume) return volume;
    const { buffer, offsetMs } = decoded;
    const left = buffer.getChannelData(0);
    const channels = [left, buffer.numberOfChannels > 1 ? buffer.getChannelData(1) : left]; // mono plays on both sides
    const meter = loudnessMeter(buffer.sampleRate, 2);
    const frame = ms => Math.min(left.length, Math.max(0, Math.floor((ms - offsetMs) / 1000 * buffer.sampleRate)));
    for (const [a, b] of ranges) {
      for (let at = frame(a); at < frame(b) && !exportCancelled; at += buffer.sampleRate * 10) {
        meter.add(channels, at, Math.min(frame(b), at + buffer.sampleRate * 10));
        await nextTask();
      }
    }
    return loudnessGain(targetLufs, meter.result()) ?? volume;
  }

  // ---- Export (WebCodecs MP4 primary, honest WebM fallback) ----
  // Progress is 1 only once the file is saved, and 0 again after a cancelled or failed export.
  async function exportMovie(optionsJson, filename) {
    let saved = null;
    try {
      saved = await runExport(optionsJson, filename);
      return saved;
    } finally {
      exportProgress = saved ? 1 : 0;
    }
  }

  async function runExport(optionsJson, filename) {
    if (!editorProject || !editorEdit) throw new Error('Open a project first.');
    const opt = JSON.parse(optionsJson);
    exportProgress = 0;
    exportCancelled = false;
    await prepareClips(editorProject, editorEdit, 'export');
    const ranges = opt.rangeJson ? JSON.parse(opt.rangeJson) : (editorEdit.clips?.length || editorProject.sourcesAdopted ? [[0, editorProject.duration]] : editorEdit.ranges || [[0, editorProject.duration]]);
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
    const safeName = (filename || editorProject.name || 'RECedit').replace(/[/\\:]/g, '-');

    const canWebCodecsMp4 = !!(globalThis.VideoEncoder && globalThis.RECeditMp4Muxer);
    let videoConfig = null;
    let aacSupported = false;
    if (canWebCodecsMp4) {
      videoConfig = await h264Config(outW, outH, fps, bitrate);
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
    if (videoConfig && (!includeAudio || aacSupported)) {
      blob = await exportWithWebCodecs({ videoConfig, ranges, totalMs, layout, includeAudio: includeAudio && aacSupported, targetLufs: opt.targetLufs });
      ext = 'mp4';
      formatLabel = 'MP4 (H.264' + (includeAudio && aacSupported ? '/AAC' : '') + ')';
    } else {
      blob = await exportWithWebMRecorder({ outW, outH, fps, bitrate, ranges, totalMs, layout, includeAudio, targetLufs: opt.targetLufs });
      ext = 'webm';
      formatLabel = 'WebM (browser recorder fallback)';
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

  // Lets the page respond. Unlike a timer, it is not slowed down in a background tab.
  function nextTask() {
    if (!globalThis.MessageChannel) return new Promise(r => setTimeout(r, 0));
    return new Promise(resolve => {
      const channel = new MessageChannel();
      channel.port1.onmessage = () => { channel.port1.close(); resolve(); };
      channel.port2.postMessage(0);
    });
  }

  async function openExportFiles(reader, sourcesMap) {
    for (const s of legacySources(editorProject)) {
      if (sourcesMap[s.kind]) await reader.add(s.kind, () => storage().readMediaBlob(editorProject.id, s.kind, s));
    }
    for (const [key, { el, file }] of clipElements) {
      if (key.startsWith(editorProject.id + ':export:') && el.tagName === 'VIDEO') {
        await reader.add(file, () => storage().readMediaBlob(editorProject.id, file, { fileName: file }));
      }
    }
  }

  async function exportWithWebCodecs({ videoConfig, ranges, totalMs, layout, includeAudio, targetLufs }) {
    const { width: outW, height: outH, framerate: fps } = videoConfig;
    const muxer = globalThis.RECeditMp4Muxer.createMuxer({
      width: outW, height: outH, fps, sampleRate: 48000, channels: 2, hasAudio: includeAudio,
    });
    const canvas = document.createElement('canvas');
    canvas.width = outW;
    canvas.height = outH;
    const ctx = canvas.getContext('2d');
    const sourcesMap = {};
    for (const s of legacySources(editorProject)) {
      if (s.kind === 'microphone') continue;
      const el = await getHiddenMedia(editorProject.id, s.kind, s);
      if (el) sourcesMap[s.kind] = { el, offsetMs: s.offsetMs || 0 };
    }
    // Reading the files in order is several times faster than seeking for each frame.
    const reader = globalThis.RECeditFrames?.createSession();
    if (reader) await openExportFiles(reader, sourcesMap);
    const videoEncoder = new VideoEncoder({
      output: (chunk, meta) => muxer.addVideoChunk(chunk, meta),
      error: (err) => { editorError = err?.message || String(err); },
    });
    videoEncoder.configure(videoConfig);

    const totalFrames = Math.max(1, Math.ceil((totalMs / 1000) * fps));
    const frameDurUs = Math.round(1e6 / fps);
    try {
    for (let i = 0; i < totalFrames; i++) {
      if (exportCancelled) {
        try { videoEncoder.close(); } catch {}
        return null;
      }
      const editedMs = (i * 1000) / fps;
      const srcMs = sourceAtEdited(ranges, editedMs);
      const map = {};
      for (const [k, info] of Object.entries(sourcesMap)) {
        const seconds = Math.max(0, (srcMs - info.offsetMs) / 1000);
        map[k] = await reader?.frameAt(k, k, seconds);
        if (map[k]) continue;
        await seekAndWait(info.el, seconds);
        map[k] = info.el;
      }
      renderComposition(ctx, outW, outH, layout, map, editorBgImage);
      await drawExportClips(ctx, outW, outH, layout, srcMs, reader, Object.keys(sourcesMap));
      const vf = new VideoFrame(canvas, { timestamp: i * frameDurUs, duration: frameDurUs });
      videoEncoder.encode(vf, { keyFrame: i % (fps * 2) === 0 });
      vf.close();
      exportProgress = (i + 1) / (totalFrames * (includeAudio ? 1.15 : 1.01));
      do { await nextTask(); } while (videoEncoder.encodeQueueSize > 8);
    }
    await videoEncoder.flush();
    videoEncoder.close();
    } finally {
      reader?.close();
    }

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
        const gain = await exportGain(decoded, ranges, targetLufs);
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

  async function exportWithWebMRecorder({ outW, outH, fps, bitrate, ranges, totalMs, layout, includeAudio, targetLufs }) {
    const canvas = document.createElement('canvas');
    canvas.width = outW;
    canvas.height = outH;
    const ctx = canvas.getContext('2d');
    const sourcesMap = {};
    for (const s of legacySources(editorProject)) {
      if (s.kind === 'microphone') continue;
      const el = await getHiddenMedia(editorProject.id, s.kind, s);
      if (el) sourcesMap[s.kind] = { el, offsetMs: s.offsetMs || 0 };
    }
    const stream = canvas.captureStream(fps);
    const mime = ['video/webm;codecs=vp9,opus', 'video/webm;codecs=vp8,opus', 'video/webm'].find(t => MediaRecorder.isTypeSupported(t));
    if (!mime) throw new Error('Browser cannot export this combination of video and audio codecs.');
    let audioContext;
    let audioSource;
    const decoded = includeAudio ? await decodeAudioSamples(editorProject.id) : null;
    if (includeAudio && !decoded) throw new Error('Could not read project audio.');
    if (decoded) {
      audioContext = new AudioContext();
      await audioContext.resume();
      const destination = audioContext.createMediaStreamDestination();
      const gain = audioContext.createGain();
      gain.gain.value = await exportGain(decoded, ranges, targetLufs);
      gain.connect(destination);
      for (const track of destination.stream.getAudioTracks()) stream.addTrack(track);
      audioSource = { gain, decoded };
    }
    try {
    const recorder = new MediaRecorder(stream, { mimeType: mime, videoBitsPerSecond: bitrate });
    const chunks = [];
    recorder.ondataavailable = (e) => { if (e.data.size > 0) chunks.push(e.data); };
    const stopped = new Promise(r => { recorder.onstop = r; });
    recorder.start(250);
    if (audioSource) {
      let cursor = audioContext.currentTime;
      for (const [a,b] of ranges) {
        const offset = Math.max(0, a - decoded.offsetMs);
        const gap = Math.max(0, decoded.offsetMs - a);
        const length = Math.min((b-a-gap)/1000, decoded.buffer.duration-offset/1000);
        if (length > 0) {
          const source = audioContext.createBufferSource();
          source.buffer = decoded.buffer;
          source.connect(audioSource.gain);
          source.start(cursor+gap/1000, offset/1000, length);
        }
        cursor += (b-a)/1000;
      }
    }
    const started = performance.now();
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
      await drawExportClips(ctx, outW, outH, layout, srcMs);
      exportProgress = (i + 1) / (totalFrames * 1.01);
      await new Promise(r => setTimeout(r, Math.max(0, started + (i+1)*1000/fps - performance.now())));
    }
    recorder.stop();
    await stopped;
    return exportCancelled ? null : new Blob(chunks, { type: mime });
    } finally {
      stream.getTracks().forEach(t => t.stop());
      await audioContext?.close();
    }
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
  async function createContainer(name, layoutJson, scriptText) {
    const layout = layoutJson ? JSON.parse(layoutJson) : storage().defaultTutorialLayout();
    const now = Date.now() / 1000;
    const id = crypto.randomUUID();
    await storage().saveProject({
      id, name: name.trim() || 'Untitled project', trash: false, version: PROJECT_VERSION, created: now, modified: now,
      duration: 0, editedDuration: 0, media: '', flattened: false, status: 'ready',
      width: layout.width, height: layout.height, fps: 30, channels: 0, audioRate: 0,
      initialLayout: layout, assets: [], tracks: [], clips: [], groups: [], sources: [],
      edit: { layout, tracks: [], ranges: [], volume: 1, muted: false },
      ...(scriptText?.trim() ? { script: { text: scriptText, version: 1, updatedAt: now } } : {}),
    });
    return id;
  }

  async function registerAsset(id, asset) {
    const project = editorProject?.id === id ? editorProject : await storage().getProject(id);
    if (!project || (project.assets?.length || 0) >= 200) throw new Error('Cannot add asset to project.');
    const assets = [...(project.assets || []), asset];
    await updateMetadata(id, JSON.stringify({ assets }));
    return JSON.stringify(asset);
  }

  async function finalizeRecording(id, recordingId, label, mode) {
    const recording = await storage().getProject(recordingId);
    if (!recording || recording.captureParent !== id || recording.status !== 'ready') {
      throw new Error('Recording does not belong to this project.');
    }
    const parent = await storage().getProject(id);
    const existing = parent?.assets?.find(a => a.id === recordingId);
    if (existing) return JSON.stringify(takeResponse(parent, existing));
    const files = {};
    const tracks = {};
    for (const source of recording.sources) {
      const role = source.kind === 'microphone' ? 'audio' : source.kind;
      const blob = await storage().readMediaBlob(recordingId, source.kind, source);
      if (!blob) throw new Error('Missing recorded ' + role);
      const ext = blob.type.includes('mp4') ? 'mp4' : 'webm';
      const name = recording.takeFolder ? source.fileName : recordingId + '-' + role + '.' + ext;
      if (recording.captureStorage !== 'parent' || source.storage !== 'opfs') {
        await storage().saveMediaBlob(id, name, blob, name);
      }
      files[role] = name;
      tracks[role] = { trackID: Object.keys(tracks).length + 1, offsetSec: source.offsetMs / 1000 };
    }
    const primary = files.screen || files.camera;
    if (!primary) throw new Error('Recording has no video.');
    const asset = {
      id: recordingId, kind: mode, label, relativeMediaPath: (recording.takeFolder ? 'Media/' : 'Media/Assets/') + primary,
      webTrackFiles: files, tracks, channels: files.audio ? 1 : 0, audioRate: files.audio ? 48000 : 0,
      width: recording.width, height: recording.height, fps: recording.fps || 30,
      mediaDurationMs: recording.duration, createdAt: recording.created, origin: 'recorded',
      metadata: { captureMode: mode, initialLayout: recording.initialLayout },
    };
    if (mode !== 'screen_camera' || !files.camera || !files.screen) return registerAsset(id, asset);
    if ((parent.assets?.length || 0) + 2 > 200 || (parent.assetFolders?.length || 0) >= 100) {
      throw new Error('The project has reached its asset or folder limit. The recorded source files are saved.');
    }
    const folder = { id: recordingId, name: label, createdAt: recording.created };
    const camera = cameraSource(asset);
    const cameraTrack = recording.sources.find(source => source.kind === 'camera');
    camera.width = cameraTrack.width || asset.width;
    camera.height = cameraTrack.height || asset.height;
    asset.metadata.takeCameraId = camera.id;
    asset.folderId = folder.id;
    asset.label = 'Screen';
    const assets = [...parent.assets, asset, camera];
    const assetFolders = [...(parent.assetFolders || []), folder];
    await updateMetadata(id, JSON.stringify({ assets, assetFolders }));
    return JSON.stringify({ ...asset, takeCamera: camera, takeFolder: folder });
  }

  function cameraSource(asset) {
    const name = asset.webTrackFiles.camera;
    return { ...asset, id: crypto.randomUUID(), folderId: asset.id, label: 'Webcam',
      kind: 'camera_only', relativeMediaPath: 'Media/' + name, channels: 0, audioRate: 0,
      tracks: { camera: asset.tracks.camera }, webTrackFiles: { camera: name } };
  }

  function takeResponse(project, asset) {
    const folder = project.assetFolders?.find(f => f.id === asset.id);
    const camera = project.assets?.find(a => a.folderId === asset.id && a.kind === 'camera_only');
    return folder && camera ? { ...asset, takeCamera: camera, takeFolder: folder } : asset;
  }

  let assetPlayer = null;
  let assetPlayerUrl = null;
  function closeAssetPlayer() {
    assetPlayer?.pause();
    assetPlayer?.remove();
    if (assetPlayerUrl) URL.revokeObjectURL(assetPlayerUrl);
    assetPlayer = assetPlayerUrl = null;
  }
  function assetPlayerStatus() {
    return JSON.stringify({
      positionMs: Math.round((assetPlayer?.currentTime || 0)*1000),
      durationMs: Math.round((assetPlayer?.duration || 0)*1000),
      playing: !!assetPlayer && !assetPlayer.paused, muted: !!assetPlayer?.muted,
      volume: assetPlayer?.volume ?? 1, ended: !!assetPlayer?.ended,
      error: assetPlayer?.error?.message || '',
    });
  }
  async function assetPlayerCommand(action, value) {
    if (!assetPlayer) return;
    if (action === 'playPause') { if (assetPlayer.paused) await assetPlayer.play(); else assetPlayer.pause(); }
    if (action === 'pause') assetPlayer.pause();
    if (action === 'mute') assetPlayer.muted = !!value;
    if (action === 'volume') assetPlayer.volume = Math.min(1, Math.max(0, value));
    if (action === 'seek') seekElement(assetPlayer, value/1000);
  }

  async function assetAction(id, assetId, action, time) {
    const project = editorProject?.id === id ? editorProject : await storage().getProject(id);
    const asset = project?.assets?.find(a => a.id === assetId);
    if (!asset) throw new Error('Unknown project asset.');
    if (action === 'delete') {
      if (project.clips?.some(c => c.assetId === assetId)) throw new Error('Remove timeline clips first.');
      await updateMetadata(id, JSON.stringify({ assets: project.assets.filter(a => a.id !== assetId) }));
      return null;
    }
    if (!asset.relativeMediaPath || (action === 'thumbnail' && asset.kind === 'audio')) return null;
    const name = asset.webTrackFiles?.screen || asset.webTrackFiles?.camera || asset.relativeMediaPath.split('/').pop();
    const blob = await storage().readMediaBlob(id, name, { fileName: name });
    if (!blob) throw new Error('Missing media for ' + asset.label);
    if (action === 'preview') {
      closeAssetPlayer();
      assetPlayerUrl = URL.createObjectURL(blob);
      assetPlayer = document.createElement(asset.kind === 'audio' ? 'audio' : 'video');
      assetPlayer.playsInline = true;
      assetPlayer.style.cssText = 'width:100%;height:100%;object-fit:contain';
      assetPlayer.src = assetPlayerUrl;
      await waitMetadata(assetPlayer);
      return JSON.stringify({ textureId: 3, durationMs: asset.mediaDurationMs, width: asset.width, height: asset.height, hasAudio: asset.channels > 0 });
    }
    if (action === 'waveform') {
      if (!asset.channels) return '[]';
      const audioName = asset.webTrackFiles?.audio;
      const audio = audioName ? await storage().readMediaBlob(id, audioName, { fileName: audioName }) : blob;
      const context = new AudioContext();
      try {
        const samples = (await context.decodeAudioData(await audio.arrayBuffer())).getChannelData(0);
        const stride = Math.max(1, Math.ceil(samples.length/240));
        const peaks = [];
        for (let i=0;i<samples.length;i+=stride) {
          let peak = 0;
          for (let j=i;j<Math.min(i+stride,samples.length);j+=Math.max(1,Math.floor(stride/64))) peak=Math.max(peak,Math.abs(samples[j]));
          peaks.push(peak);
        }
        return JSON.stringify(peaks);
      } finally { await context.close(); }
    }
    if (action === 'reveal') { triggerDownload(blob, name.split('/').pop()); return null; }
    const canvas = document.createElement('canvas');
    const factor = Math.min(1, 320 / Math.max(asset.width, asset.height));
    canvas.width = Math.max(1, Math.round(asset.width * factor));
    canvas.height = Math.max(1, Math.round(asset.height * factor));
    if (asset.kind === 'image') {
      const bitmap = await createImageBitmap(blob);
      canvas.getContext('2d').drawImage(bitmap, 0, 0, canvas.width, canvas.height);
      bitmap.close();
    } else {
      const video = await getHiddenMedia(id, name, { fileName: name });
      await seekAndWait(video, Math.max(0, time / 1000));
      canvas.getContext('2d').drawImage(video, 0, 0, canvas.width, canvas.height);
    }
    return canvas.toDataURL('image/jpeg', 0.75);
  }

  // ISO BMFF handler boxes identify audio even when Web Audio cannot decode its codec.
  function hasMovieAudioTrack(buffer, start = 0, end = buffer.byteLength, depth = 0) {
    const view = new DataView(buffer);
    for (let pos = start; pos + 8 <= end;) {
      let size = view.getUint32(pos);
      const type = view.getUint32(pos + 4);
      let header = 8;
      if (size === 1) {
        if (pos + 16 > end) break;
        size = Number(view.getBigUint64(pos + 8));
        header = 16;
      } else if (!size) size = end - pos;
      if (size < header || size > end - pos) break;
      const body = pos + header;
      // hdlr handler_type follows version/flags and pre_defined.
      if (type === 0x68646c72 && body + 12 <= pos + size && view.getUint32(body + 8) === 0x736f756e) return true;
      if (type === [0x6d6f6f76, 0x7472616b, 0x6d646961][depth] && hasMovieAudioTrack(buffer, body, pos + size, depth + 1)) return true;
      pos += size;
    }
    return false;
  }

  const MOVIES = ['mp4', 'mov', 'm4v'];
  const IMAGES = ['png', 'jpg', 'jpeg', 'webp'];
  const SOUNDS = ['m4a', 'mp3', 'wav', 'aif', 'aiff', 'caf'];
  const ASSET_FILES = [...MOVIES, ...IMAGES, ...SOUNDS].map(ext => '.' + ext).join(',');

  // Imports several files, one after another. A file that cannot be used does not stop
  // the others: the editor shows its name and the reason once, through editorStatus().
  async function importAssets(id, providedFiles) {
    const assets = [];
    const failed = [];
    for (const file of providedFiles || await pickFiles(ASSET_FILES)) {
      try { assets.push(JSON.parse(await importAsset(id, file))); }
      catch (error) { failed.push(`${file.name}: ${error?.message || error}`); }
    }
    if (failed.length) {
      const message = 'Could not import ' + failed.join('\n');
      if (!assets.length) throw new Error(message);
      importNotice = message;
    }
    return JSON.stringify(assets);
  }

  // Decoding also finds out whether this browser knows the format.
  async function readSound(file) {
    const url = URL.createObjectURL(file);
    try {
      const { duration, numberOfChannels } = await decodeSound(await file.arrayBuffer());
      const audio = document.createElement('audio');
      audio.src = url;
      await waitMetadata(audio);
      if (!(duration > 0) || !audio.readyState) throw new Error('Not playable.');
      return { duration: Math.max(1, Math.round(duration * 1000)), channels: numberOfChannels };
    } catch {
      throw new Error('This browser cannot read this audio file. Import a copy as MP3, WAV or M4A (AAC).');
    } finally { URL.revokeObjectURL(url); }
  }

  async function importAsset(id, providedFile, options = {}) {
    const file = providedFile || await pickFile(options.visual ? '.mp4,.mov,.m4v' : ASSET_FILES);
    if (!file) return null;
    const ext = file.name.split('.').pop().toLowerCase();
    const image = IMAGES.includes(ext);
    const sound = SOUNDS.includes(ext) && !options.visual;
    if (!MOVIES.includes(ext) && !image && !sound) throw new Error('Unsupported file format.');
    const assetId = crypto.randomUUID();
    const name = assetId + '.' + ext;
    let width, height, duration, channels = 0;
    if (image) {
      const bitmap = await createImageBitmap(file);
      width = bitmap.width; height = bitmap.height; bitmap.close(); duration = 5000;
    } else if (sound) {
      width = height = 0;
      ({ duration, channels } = await readSound(file));
    } else {
      const url = URL.createObjectURL(file);
      try {
        const video = document.createElement('video');
        video.src = url;
        await waitMetadata(video);
        width = video.videoWidth; height = video.videoHeight;
        duration = Math.round(video.duration * 1000);
        if (!width || !height || !Number.isFinite(duration) || duration <= 0) throw new Error('Browser cannot decode this video.');
        const context = new AudioContext();
        const data = await file.arrayBuffer();
        const hasAudio = hasMovieAudioTrack(data);
        try { channels = (await context.decodeAudioData(data)).numberOfChannels; }
        catch {
          if (hasAudio) throw new Error('This browser cannot decode the audio in this movie. Import a copy with AAC audio.');
        }
        finally { await context.close(); }
      } finally { URL.revokeObjectURL(url); }
    }
    if (options.requireOpen && editorProject?.id !== id) throw new Error('Open project changed.');
    await storage().saveMediaBlob(id, name, file, name);
    if (options.visual) {
      return JSON.stringify({ id: assetId, label: options.label || file.name,
        relativeMediaPath: 'Media/Visuals/' + name, mediaDurationMs: duration, sourceStartMs: 0,
        sourceEndMs: duration, timelineStartMs: 0, timelineEndMs: duration,
        muted: true, volume: 0, fitMode: 'fit', origin: options.origin || 'imported',
        prompt: options.prompt, transcriptRef: options.transcriptRef });
    }
    return registerAsset(id, {
      id: assetId, kind: sound ? 'audio' : image ? 'image' : options.origin === 'ai_generated' ? 'ai_video' : 'imported_video', label: options.label || file.name,
      relativeMediaPath: 'Media/Assets/' + name, mediaDurationMs: duration,
      width, height, fps: image || sound ? 0 : 30, channels, audioRate: channels ? 48000 : 0,
      tracks: sound ? { audio: { trackID: 1, offsetSec: 0 } } : {}, createdAt: Date.now() / 1000, origin: options.origin || 'imported',
      metadata: { prompt: options.prompt, transcriptRef: options.transcriptRef, scriptBeatRef: options.scriptBeatRef },
    });
  }

  async function finishUpload(id, mime, bytes, optionsJson) {
    const options = JSON.parse(optionsJson);
    if (editorProject?.id !== id) throw new Error('Open the project first.');
    const target = options.replaceClipId && editorProject.clips?.find(c => c.id === options.replaceClipId);
    if (options.replaceClipId && !target) throw new Error('Clip to replace was removed.');
    const ext = { 'video/mp4':'mp4', 'video/quicktime':'mov','video/x-m4v':'m4v',
      'audio/mp4':'m4a', 'audio/mpeg':'mp3', 'audio/wav':'wav' }[mime];
    const sound = SOUNDS.includes(ext);
    if (target && sound && target.sourceRole !== 'audio') throw new Error('A sound can only replace an audio clip.');
    const file = new File([bytes], (sound ? 'Audio.' : 'Visual.') + ext, { type: mime });
    const result = await importAsset(id, file, { ...options, requireOpen: true });
    if (options.visual) return result;
    const asset = JSON.parse(result);
    let replacedClip;
    if (target) {
      const length = Math.min(target.timelineEndMs-target.timelineStartMs, asset.mediaDurationMs);
      replacedClip = { ...target, assetId: asset.id, placeholder: false, sourceStartMs: 0,
        sourceEndMs: length, timelineEndMs: target.timelineStartMs + length };
      const tracks = editorEdit.tracks || editorProject.tracks || [];
      const clips = editorProject.clips.map(c => c.id === target.id ? replacedClip : c);
      await updateMetadata(id, JSON.stringify({ tracks, clips, edit: { ...editorEdit, tracks, clips } }));
    }
    return JSON.stringify({ asset, replacedClip });
  }

  const clipElements = new Map();
  function dropClip(key) {
    const entry = clipElements.get(key);
    if (!entry) return;
    entry.el.pause?.();
    URL.revokeObjectURL(entry.url);
    clipElements.delete(key);
  }

  function renderClips(project, edit) {
    return [...(edit.clips || project.clips || []),
      ...(edit.visualClips || []).map(clip => ({ ...clip, assetId: clip.id, trackId: VISUALS_TRACK, sourceRole: 'video' }))];
  }

  // Legacy visual clips have no track of their own. They stay in front, on the full canvas.
  const VISUALS_TRACK = 'legacy-visual-clips';
  function renderTracks(project, edit) {
    const tracks = edit.tracks || project.tracks || [];
    return edit.visualClips?.length ? [makeTrack(VISUALS_TRACK, 'video', 'Overlay', 'video', null), ...tracks] : tracks;
  }

  // Clips cut from one file on one track share an element, as only one of them plays at
  // a time. Clips that overlap on a track each get their own.
  function elementKeys(clips, prefix) {
    const keys = new Map();
    const ends = new Map();
    for (const clip of [...clips].sort((a, b) => a.timelineStartMs - b.timelineStartMs)) {
      const base = [idKey(clip.trackId), clip.assetId, clip.sourceRole].join(':');
      const lanes = ends.get(base) || [];
      let lane = lanes.findIndex(end => end <= clip.timelineStartMs);
      if (lane < 0) lane = lanes.length;
      lanes[lane] = clip.timelineEndMs;
      ends.set(base, lanes);
      keys.set(clip, prefix + base + ':' + lane);
    }
    return keys;
  }

  async function prepareClips(project, edit, purpose) {
    const clips = renderClips(project, edit);
    const assets = [...(edit.assets || project.assets || []), ...(edit.visualClips || [])];
    const prefix = project.id + ':' + purpose + ':';
    const keys = elementKeys(clips, prefix);
    const used = new Set(keys.values());
    for (const key of clipElements.keys()) {
      if (key.startsWith(prefix) && !used.has(key)) dropClip(key);
    }
    for (const clip of clips) {
      const key = keys.get(clip);
      if (clipElements.has(key)) continue;
      const asset = assets.find(a => a.id === clip.assetId);
      if (!asset?.relativeMediaPath) continue;
      if (asset.kind === 'audio' && purpose !== 'preview') continue; // no picture; mixClipAudio() reads its sound
      const name = asset.webTrackFiles?.[clip.sourceRole] || asset.webTrackFiles?.screen || asset.webTrackFiles?.camera || asset.relativeMediaPath.split('/').pop();
      const blob = await storage().readMediaBlob(project.id, name, { fileName: name });
      if (!blob) throw new Error('Missing media for ' + asset.label);
      const url = URL.createObjectURL(blob);
      const el = document.createElement({ image: 'img', audio: 'audio' }[asset.kind] || 'video');
      try {
        el.preload = 'auto'; // metadata alone leaves the first frame black
        el.src = url;
        if (asset.kind === 'image') await el.decode();
        else { el.playsInline = true; el.muted = true; await waitMetadata(el); }
        if (purpose === 'preview' && el.tagName === 'VIDEO') {
          el.addEventListener('seeked', drawEditorFrame);
          el.addEventListener('loadeddata', drawEditorFrame);
        }
        clipElements.set(key, { el, url, file: name, offsetMs: (asset.tracks?.[clip.sourceRole]?.offsetSec || 0)*1000 });
      } catch (error) { URL.revokeObjectURL(url); throw error; }
    }
  }

  // Returns the picture at `time`, back to front, and in the preview keeps every
  // seen or heard element in step.
  function clipLayers(project, edit, time, purpose, playing = false) {
    const clips = renderClips(project, edit);
    const tracks = renderTracks(project, edit);
    const byId = trackIndex(tracks);
    const layout = edit.layout || storage().defaultTutorialLayout();
    const picture = pictureClipsAt(tracks, clips, time);
    const shown = new Set(picture);
    const heard = new Set(purpose === 'preview' ? audibleClips(tracks, clips) : []);
    const layers = new Map();
    const keys = elementKeys(clips, project.id + ':' + purpose + ':');
    const active = new Set();
    for (const clip of clips) {
      const entry = clipElements.get(keys.get(clip));
      const el = entry?.el;
      if (!el) continue;
      const current = time >= clip.timelineStartMs && time < clip.timelineEndMs;
      // A hidden track can still be heard, so only stop what is neither.
      if (!current || !(shown.has(clip) || heard.has(clip))) continue;
      active.add(el);
      const seconds = Math.max(0, clip.sourceStartMs + time - clip.timelineStartMs - entry.offsetMs) / 1000;
      if ((el.tagName === 'VIDEO' || el.tagName === 'AUDIO') && purpose === 'preview') {
        // Seeking again before a seek ends would keep a slow layer black while playing.
        if (!(playing && el.seeking) && Math.abs(el.currentTime - seconds) > (playing ? 0.15 : 0.01)) el.currentTime = seconds;
        el.muted = editorMuted || !!edit.muted || !heard.has(clip);
        el.volume = Math.min(1, Math.max(0, (edit.volume ?? 1) * (clip.volume ?? 1)));
        el.playbackRate = editorSpeed;
        if (playing && el.paused) el.play().catch(() => {});
        if (!playing) el.pause();
      }
      layers.set(clip, { clip, el, file: entry.file, seconds, frame: resolveClipFrame(clip, byId.get(idKey(clip.trackId)), layout) });
    }
    for (const key of new Set(keys.values())) {
      const el = clipElements.get(key)?.el;
      if (el && !active.has(el)) el.pause?.();
    }
    return picture.map(clip => layers.get(clip)).filter(layer => layer && layer.el.tagName !== 'AUDIO');
  }

  function drawClipLayers(ctx, width, height, layout, layers) {
    const scale = Math.min(width / layout.width, height / layout.height);
    for (const { el, frame } of layers) {
      if (el.tagName === 'VIDEO' && el.readyState < 2) continue;
      drawLayerToCanvas(ctx, el, { ...frame, visible: true }, scale); // hidden layers are already left out
    }
  }

  // `reader` decodes the files in order. Without it, or for a file it cannot read, elements seek.
  async function drawExportClips(ctx, width, height, layout, time, reader, sourceIds = []) {
    const layers = clipLayers(editorProject, editorEdit, time, 'export');
    reader?.keep(new Set([...sourceIds, ...layers.map(l => l.clip.id)]));
    await Promise.all(layers.filter(l => l.el.tagName === 'VIDEO').map(async l => {
      const frame = await reader?.frameAt(l.clip.id, l.file, l.seconds);
      if (frame) l.el = frame;
      else await seekAndWait(l.el, l.seconds);
    }));
    drawClipLayers(ctx, width, height, layout, layers);
  }

  async function mixClipAudio(project) {
    const edit = project.edit;
    const clips = audibleClips(edit.tracks || project.tracks || [], edit.clips || project.clips || []);
    const assets = edit.assets || project.assets || [];
    const duration = Math.max(0, ...(edit.clips || project.clips || []).map(c => c.timelineEndMs));
    if (!duration) return null;
    const context = new OfflineAudioContext(2, Math.ceil(duration * 48), 48000);
    const buffers = new Map();
    for (const clip of clips) {
      const asset = assets.find(a => a.id === clip.assetId);
      if (!asset?.channels || !asset.relativeMediaPath) continue;
      if (!buffers.has(asset.id)) {
        const { data, offsetMs } = await assetSound(project, asset);
        buffers.set(asset.id, { sound: await context.decodeAudioData(data), late: offsetMs / 1000 });
      }
      const source = context.createBufferSource();
      const { sound, late } = buffers.get(asset.id);
      source.buffer = sound;
      const gain = context.createGain();
      gain.gain.value = clip.volume;
      source.connect(gain).connect(context.destination);
      const from = clip.sourceStartMs / 1000 - late;
      const wait = Math.max(0, -from);
      const length = (clip.sourceEndMs - clip.sourceStartMs) / 1000 - wait;
      if (length > 0) source.start(clip.timelineStartMs / 1000 + wait, from + wait, length);
    }
    return { buffer: await context.startRendering(), offsetMs: 0 };
  }

  async function updateMetadata(id, patchJson) {
    const project = editorProject?.id === id ? editorProject : await storage().getProject(id);
    if (!project) throw new Error('Project not found.');
    const patch = JSON.parse(patchJson);
    thumbCache.delete(id + ':-1');
    const updated = { ...project, ...patch, modified: Date.now() / 1000 };
    await storage().saveProject(updated);
    if (editorProject?.id === id) Object.assign(editorProject, patch, { modified: updated.modified });
    return JSON.stringify(updated);
  }

  async function setThumbnail(id, bytes, mime) {
    if (editorProject?.id !== id) throw new Error('Open the project first.');
    if (!bytes.length || bytes.length > 10 * 1024 * 1024) throw new Error('Invalid thumbnail size.');
    const matches = mime === 'image/png' ? bytes.slice(0, 8).join(',') === '137,80,78,71,13,10,26,10'
      : mime === 'image/jpeg' ? bytes[0] === 255 && bytes[1] === 216 && bytes[2] === 255
      : String.fromCharCode(...bytes.slice(0,4)) === 'RIFF' && String.fromCharCode(...bytes.slice(8,12)) === 'WEBP';
    if (!matches) throw new Error('Image bytes do not match the selected format.');
    const blob = new Blob([bytes], { type: mime });
    const image = await createImageBitmap(blob);
    image.close();
    const extension = { 'image/png': 'png', 'image/jpeg': 'jpg', 'image/webp': 'webp' }[mime];
    const fileName = `thumb-${crypto.randomUUID()}.${extension}`;
    await storage().saveMediaBlob(id, fileName, blob, fileName);
    if (editorProject?.id !== id) throw new Error('Open project changed.');
    return updateMetadata(id, JSON.stringify({ customThumbnailPath: 'Media/Thumbnails/' + fileName }));
  }

  async function setThumbnailFromAsset(id, assetId) {
    if (editorProject?.id !== id) throw new Error('Open the project first.');
    const asset = editorProject.assets?.find(a => a.id.toLowerCase() === assetId.toLowerCase());
    if (!asset) throw new Error('Asset not found.');
    if (asset.kind !== 'image' || !asset.relativeMediaPath) {
      throw new Error('This asset is not an image. Choose a PNG, JPEG or WebP asset.');
    }
    const name = asset.webTrackFiles?.screen || asset.relativeMediaPath.split('/').pop();
    const blob = await storage().readMediaBlob(id, name, { fileName: name });
    if (!blob) throw new Error('Missing media for ' + asset.label);
    if (blob.size > 10 * 1024 * 1024) throw new Error('The image is over 10 MB, which is too large for a thumbnail.');
    const mime = { png: 'image/png', webp: 'image/webp' }[name.split('.').pop().toLowerCase()] || 'image/jpeg';
    return setThumbnail(id, new Uint8Array(await blob.arrayBuffer()), mime);
  }

  async function customThumbnailBlob(id) {
    const project = await storage().getProject(id);
    const name = project?.customThumbnailPath?.split('/').pop();
    if (!name) return null;
    return storage().readMediaBlob(id, name, { fileName: name });
  }

  async function customThumbnail(id) {
    const blob = await customThumbnailBlob(id);
    if (!blob) return null;
    return new Promise((resolve, reject) => {
      const reader = new FileReader();
      reader.onload = () => resolve(reader.result);
      reader.onerror = () => reject(reader.error);
      reader.readAsDataURL(blob);
    });
  }

  async function downloadThumbnail(id, name) {
    let blob = await customThumbnailBlob(id);
    if (!blob) {
      const preview = await thumbnail(id, -1);
      if (!preview) return null;
      blob = await (await fetch(preview)).blob();
    }
    const ext = { 'image/png': 'png', 'image/webp': 'webp', 'image/jpeg': 'jpg' }[blob.type];
    const filename = name.replace(/\.(png|jpe?g|webp)$/i, '') + '.' + (ext || 'jpg');
    triggerDownload(blob, filename);
    return filename;
  }

  async function manage(id, action, name) {
    if (action === 'duplicate') {
      const copy = await storage().duplicateProject(id);
      if (upgradeProject(copy)) await storage().saveProject(copy); // the original keeps the old version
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
    // The open editor autosaves its own copy, so keep that copy's name current.
    if (editorProject?.id === id) Object.assign(editorProject, { name: project.name, trash: project.trash });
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
    speechAvailability, analyzeSpeech,
    speechProgress: op => speechJobs.get(op)?.progress || 0,
    cancelSpeech: op => { const job = speechJobs.get(op); if (job) { job.cancelled = true; job.abort?.(); } },
    finalizeRecording, assetPlayerCommand, assetPlayerStatus, closeAssetPlayer,
    finishUpload, importVisual: id => importAsset(id, null, { visual: true }),
    createContainer, importAsset, importAssets, registerPlaceholder: (id, json) => registerAsset(id, { ...JSON.parse(json), id: crypto.randomUUID(), createdAt: Date.now() / 1000 }), assetAction,
    updateMetadata, setThumbnail, setThumbnailFromAsset, customThumbnail, downloadThumbnail,
    clearThumbnail: id => updateMetadata(id, JSON.stringify({ customThumbnailPath: null })),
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
    loudnessMeter, loudnessGain,
    exportMetadata: () => JSON.stringify(lastExportMeta),
    downloadSource,
    startTestTimer() { testTick = 0; clearInterval(testTimer); testTimer = setInterval(() => { testTick++; }, 1000); },
    stopTestTimer() { clearInterval(testTimer); testTimer = null; },
    getTestTick: () => testTick,
  };
})();
