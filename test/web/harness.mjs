// Loads the real web engine with small browser stand-ins and in-memory storage.
import { readFileSync } from 'node:fs';
import vm from 'node:vm';

const source = readFileSync(new URL('../../web/framecast_media.js', import.meta.url), 'utf8');
export const muxerSource = readFileSync(new URL('../../web/framecast_mp4.js', import.meta.url), 'utf8');
export const sleep = ms => new Promise(resolve => setTimeout(resolve, ms));
export const plain = value => JSON.parse(JSON.stringify(value));

export function element() {
  return { readyState: 4, duration: 60, currentTime: 0, videoWidth: 1280, videoHeight: 720,
    addEventListener() {}, removeEventListener() {}, play: async () => {}, pause() {}, remove() {} };
}

const layer = (x, y, width, height, fill) => ({ x, y, width, height, fill, radius: 32, shape: 'rounded', visible: true });
export const layout = () => ({ width: 1920, height: 1080, color: '0D1721',
  screen: layer(6, 8, 1632, 1064, false), camera: layer(1646, 810, 262, 262, true) });

// `media` is keyed by the name or kind readMediaBlob() receives.
export function engine(projects, media) {
  const listeners = {};
  const db = new Map(projects.map(p => [p.id, structuredClone(p)]));
  const state = { saves: 0, failSaves: false, originals: [], media, listeners, visibility: 'visible' };
  const on = (name, fn) => (listeners[name] ??= []).push(fn);
  const context = vm.createContext({
    console, crypto, structuredClone, TextEncoder, Blob, performance, setTimeout, clearTimeout, setInterval, clearInterval,
    URL: { createObjectURL: () => 'blob:x', revokeObjectURL() {} },
    navigator: {}, window: { addEventListener: on },
    document: { addEventListener: on, createElement: element, get visibilityState() { return state.visibility; } },
    RECeditStorage: {
      defaultTutorialLayout: layout,
      getProject: async id => structuredClone(db.get(id)),
      saveProject: async project => {
        if (state.failSaves) throw new Error('Disk full');
        state.saves++;
        db.set(project.id, structuredClone(project));
      },
      keepBeforeUpgrade: async project => { state.originals.push(structuredClone(project)); },
      readMediaBlob: async (id, key, meta) =>
        media[key] || (meta?.storage === 'opfs' && media[meta.fileName]) || null,
      saveMediaBlob: async (id, key, blob) => { media[key] = blob; return { storage: 'opfs', fileName: key }; },
    },
  });
  vm.runInContext(source, context);
  return { framecast: context.framecast, db, state, context };
}

export const id = '11111111-1111-4111-8111-111111111111';
export const webm = () => new Blob(['x'], { type: 'video/webm' });
export function recording(kinds, { storage = 'opfs', ...extra } = {}) {
  const sources = kinds.map((kind, i) => ({ id: id + '-' + kind, kind, 
    fileName: kind === 'composite' ? 'composite.webm' : `Takes/${id}/${kind}.webm`,
    storage, offsetMs: i * 20, durationMs: 9000, width: 1280, height: 720 }));
  return { id, name: 'Recording 1', version: 3, tracks: [], created: 1, modified: 1, duration: 9000, width: 1920, height: 1080,
    fps: 30, channels: kinds.includes('microphone') ? 1 : 0, flattened: !(kinds.includes('screen') && kinds.includes('camera')),
    status: 'ready', sources, initialLayout: layout(), edit: { ranges: [[0, 9000]], volume: 1, muted: false, layout: layout() }, ...extra };
}
export const opfs = project => Object.fromEntries(project.sources.map(s => [s.fileName, webm()]));
