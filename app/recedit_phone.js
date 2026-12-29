// The page's side of the phone camera: owns the worker and the video track that it fills.
globalThis.RECeditPhone = (() => {
  // Later pictures than this are not in a recording at the right time. See PhoneCameraSource.swift.
  const DELAY_MS = 500;
  let worker = null;
  let track = null;
  let status = { state: 'idle' };
  let listener = null;
  let recording = false;
  let size = null;

  function report(next) {
    status = next;
    // A recording keeps the last picture, so the worker stays until it ends.
    if (gone() && !recording) close();
    listener?.(JSON.stringify(status));
  }

  const gone = () => ['lost', 'expired', 'idle'].includes(status.state);

  /** Null when it works here, otherwise the reason for the user. */
  async function unavailable() {
    if (!globalThis.isSecureContext || !globalThis.crypto?.subtle) return 'A phone camera needs an HTTPS page.';
    if (!globalThis.MediaStreamTrackGenerator || !globalThis.VideoDecoder || !globalThis.OffscreenCanvas) {
      return 'A phone camera works in Chrome and Edge on a computer.';
    }
    try {
      const { supported } = await VideoDecoder.isConfigSupported({ codec: 'avc1.42e01f', codedWidth: 1280, codedHeight: 720 });
      if (!supported) return 'This browser cannot show the phone’s video.';
    } catch { return 'This browser cannot show the phone’s video.'; }
    return null;
  }

  function browserName() {
    const agent = navigator.userAgent;
    return /Edg\//.test(agent) ? 'Edge' : /Chrome\//.test(agent) ? 'Chrome' : 'Browser';
  }

  function startPairing() {
    close();
    const generator = new MediaStreamTrackGenerator({ kind: 'video' });
    track = generator;
    const mine = worker = new Worker('recedit_phone_worker.js');
    return new Promise((resolve, reject) => {
      mine.onerror = event => { event.preventDefault(); reject(new Error('The phone camera could not start. Reload the page.')); };
      mine.onmessage = ({ data }) => {
        if (mine !== worker) return;
        if (data.size) size = data.size;
        if (!data.state) return;
        report(data);
        resolve(JSON.stringify(data));
      };
      mine.postMessage({ do: 'start', output: generator.writable, laptop: browserName() }, [generator.writable]);
    });
  }

  /** The worker says goodbye to the phone before it ends. */
  function close() {
    const old = worker;
    worker = null;
    if (old) {
      const end = () => old.terminate();
      old.onmessage = ({ data }) => { if (data.closed) end(); };
      old.postMessage({ do: 'stop' });
      setTimeout(end, 1000);
    }
    track?.stop();
    track = null;
    size = null;
  }

  return {
    DELAY_MS,
    unavailable,
    startPairing,
    disconnect() {
      if (recording) worker?.postMessage({ do: 'leave' });
      report({ state: 'idle' });
    },
    switchCamera() { worker?.postMessage({ do: 'switch' }); },
    status: () => JSON.stringify(status),
    listen(callback) { listener = callback; },
    isPhone: id => !!id && id.startsWith('phone:'),
    camera: () => (status.cameraId && (status.state === 'connected' || status.state === 'reconnecting')
      ? { id: status.cameraId, name: status.deviceName } : null),
    /** A copy, because the studio stops its tracks when a preview ends. */
    stream() {
      if (!track || track.readyState !== 'live') throw new Error('The phone is not connected. Show a new code in Media setup.');
      return new MediaStream([track.clone()]);
    },
    /** The upright picture, which the browser does not tell for this kind of track. */
    size: () => size,
    /** While recording the size stays and pictures leave at a fixed time after capture. */
    recording(on) {
      recording = on;
      worker?.postMessage({ do: 'lock', on });
      worker?.postMessage({ do: 'delay', ms: on ? DELAY_MS : 0 });
      if (!on && gone()) close();
    },
  };
})();
