// Compatibility shim: delegates to recedit_storage.js, recedit_mp4.js, and recedit_media.js.
// Kept so existing references to recorder.js remain harmless.
if (!globalThis.recedit) {
  console.warn('RECedit media scripts must load before recorder.js');
}
