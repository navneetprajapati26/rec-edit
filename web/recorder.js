// Compatibility shim: delegates to framecast_storage.js, framecast_mp4.js, and framecast_media.js.
// Kept so existing references to recorder.js remain harmless.
if (!globalThis.framecast) {
  console.warn('FrameCast media scripts must load before recorder.js');
}
