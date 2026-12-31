// RECedit Web Storage — OPFS for large media/chunks + IndexedDB for metadata & index.
// Optional File System Access API directory handle for user-chosen local folders.
globalThis.RECeditStorage = (() => {
  // The browser cannot rename a database or folder, and copying every recording could run
  // out of space. These hidden names stay so that saved projects are still found.
  const FOLDER = 'FrameCast';
  const DB_NAME = 'framecast-db-v2';
  const DB_VERSION = 2;
  const LEGACY_DB_NAME = 'framecast-projects';
  let dbPromise = null;
  let opfsRootPromise = null;
  let customDirHandle = null;

  function openDb() {
    if (dbPromise) return dbPromise;
    dbPromise = new Promise((resolve, reject) => {
      const req = indexedDB.open(DB_NAME, DB_VERSION);
      req.onupgradeneeded = () => {
        const db = req.result;
        if (!db.objectStoreNames.contains('projects')) {
          db.createObjectStore('projects', { keyPath: 'id' });
        }
        if (!db.objectStoreNames.contains('chunks')) {
          db.createObjectStore('chunks');
        }
        if (!db.objectStoreNames.contains('media')) {
          db.createObjectStore('media');
        }
        if (!db.objectStoreNames.contains('backgrounds')) {
          db.createObjectStore('backgrounds');
        }
        if (!db.objectStoreNames.contains('handles')) {
          db.createObjectStore('handles');
        }
        if (!db.objectStoreNames.contains('backups')) {
          db.createObjectStore('backups');
        }
      };
      req.onsuccess = () => resolve(req.result);
      req.onerror = () => reject(req.error);
    });
    return dbPromise;
  }

  async function getOpfsRoot() {
    if (opfsRootPromise) return opfsRootPromise;
    opfsRootPromise = (async () => {
      try {
        if (!navigator.storage?.getDirectory) return null;
        return await navigator.storage.getDirectory();
      } catch {
        return null;
      }
    })();
    return opfsRootPromise;
  }

  async function idbPut(storeName, value, key) {
    const db = await openDb();
    return new Promise((resolve, reject) => {
      const tx = db.transaction(storeName, 'readwrite');
      const store = tx.objectStore(storeName);
      if (key === undefined) store.put(value);
      else store.put(value, key);
      tx.oncomplete = () => resolve();
      tx.onerror = () => reject(tx.error);
      tx.onabort = () => reject(tx.error || new Error('IndexedDB write aborted'));
    });
  }

  async function idbGet(storeName, key) {
    const db = await openDb();
    return new Promise((resolve, reject) => {
      const req = db.transaction(storeName).objectStore(storeName).get(key);
      req.onsuccess = () => resolve(req.result ?? null);
      req.onerror = () => reject(req.error);
    });
  }

  async function idbGetAll(storeName, range) {
    const db = await openDb();
    return new Promise((resolve, reject) => {
      const req = db.transaction(storeName).objectStore(storeName).getAll(range);
      req.onsuccess = () => resolve(req.result || []);
      req.onerror = () => reject(req.error);
    });
  }

  async function idbDelete(storeName, keyOrRange) {
    const db = await openDb();
    return new Promise((resolve, reject) => {
      const tx = db.transaction(storeName, 'readwrite');
      tx.objectStore(storeName).delete(keyOrRange);
      tx.oncomplete = () => resolve();
      tx.onerror = () => reject(tx.error);
    });
  }

  async function getOpfsProjectDir(projectId, create = true) {
    const root = await getOpfsRoot();
    if (!root) return null;
    const fc = await root.getDirectoryHandle(FOLDER, { create });
    const projects = await fc.getDirectoryHandle('Projects', { create });
    const record = await idbGet('projects', projectId);
    return projects.getDirectoryHandle(record?.captureStorage === 'parent' ? record.captureParent : projectId, { create });
  }

  // Media paths are relative to this project's Media directory. Older projects
  // use flat names; combined recordings use Takes/<recording UUID>/<source>.
  async function mediaHandle(projectDir, path, create) {
    const parts = path.split('/');
    if (parts.some(part => !part || part === '.' || part === '..' || part.includes('\\'))) {
      throw new Error('Invalid media path.');
    }
    let dir = await projectDir.getDirectoryHandle('Media', { create });
    for (const part of parts.slice(0, -1)) dir = await dir.getDirectoryHandle(part, { create });
    return dir.getFileHandle(parts.at(-1), { create });
  }

  async function mirrorTake(project) {
    if (!project.takeFolder) return;
    const handle = customDirHandle || await idbGet('handles', 'projectDir');
    if (!handle) return;
    const projects = await handle.getDirectoryHandle('Projects', { create: true });
    const dir = await projects.getDirectoryHandle(project.captureParent || project.id, { create: true });
    for (const source of project.sources) {
      const blob = await readMediaBlob(project.id, source.kind, source);
      if (!blob || blob.size !== source.bytes) throw new Error('Incomplete ' + source.kind + ' recording.');
      const file = await mediaHandle(dir, source.fileName, true);
      const writer = await file.createWritable();
      try {
        await writer.write(blob);
        await writer.close();
      } catch (error) {
        await writer.abort().catch(() => {});
        throw error;
      }
    }
  }

  // Append a recording chunk incrementally to OPFS when supported, else IndexedDB.
  async function writeChunk(projectId, kind, index, blob, mimeType, fileName, previousStorage) {
    fileName ??= kind + ((mimeType || blob.type || '').includes('mp4') ? '.mp4' : '.webm');
    try {
      // Keep the remaining chunks together if OPFS fills up mid-take.
      const dir = previousStorage === 'indexeddb' ? null : await getOpfsProjectDir(projectId, true);
      if (dir) {
        const fileHandle = await mediaHandle(dir, fileName, true);
        const writable = await fileHandle.createWritable({ keepExistingData: index > 0 });
        if (index > 0) {
          const existing = await fileHandle.getFile();
          await writable.seek(existing.size);
        }
        await writable.write(blob);
        await writable.close();
        return { storage: 'opfs', fileName };
      }
    } catch {
      // Fall back cleanly to IndexedDB chunks if OPFS writable fails (e.g. Safari/quota).
    }
    await idbPut('chunks', blob, [projectId, kind, index]);
    return { storage: 'indexeddb', fileName };
  }

  // Browsers know no type for some of these extensions.
  const AUDIO_TYPES = { m4a: 'audio/mp4', mp3: 'audio/mpeg', wav: 'audio/wav', aif: 'audio/aiff', aiff: 'audio/aiff', caf: 'audio/x-caf' };

  async function readMediaBlob(projectId, kind, sourceMeta) {
    const fileName = sourceMeta?.fileName;
    const mimeType = sourceMeta?.mime || AUDIO_TYPES[fileName?.split('.').pop()] || (kind === 'microphone' ? 'audio/webm' : 'video/webm');
    let prefix;
    if (fileName) {
      try {
        const dir = await getOpfsProjectDir(projectId, false);
        if (dir) {
          const fileHandle = await mediaHandle(dir, fileName, false);
          const file = await fileHandle.getFile();
          if (file.size > 0) {
            if (sourceMeta.storage !== 'indexeddb' || !sourceMeta.bytes || file.size === sourceMeta.bytes) {
              return mimeType && !file.type ? new Blob([file], { type: mimeType }) : file;
            }
            prefix = file;
          }
        }
      } catch {
        // Check IndexedDB fallbacks below.
      }
    }
    const stored = await idbGet('media', `${projectId}:${kind}`);
    if (stored) return stored;

    const range = IDBKeyRange.bound([projectId, kind, 0], [projectId, kind, Number.MAX_SAFE_INTEGER]);
    const parts = await idbGetAll('chunks', range);
    if (parts.length > 0) {
      const data = new Blob(prefix ? [prefix, ...parts] : parts, { type: parts[0].type || mimeType });
      if (sourceMeta?.bytes && data.size !== sourceMeta.bytes) throw new Error('Recording chunks are incomplete.');
      return data;
    }
    return null;
  }

  async function saveMediaBlob(projectId, kind, blob, fileName) {
    try {
      const dir = await getOpfsProjectDir(projectId, true);
      if (dir) {
        const fh = await mediaHandle(dir, fileName, true);
        const writable = await fh.createWritable();
        await writable.write(blob);
        await writable.close();
        return { storage: 'opfs', fileName };
      }
    } catch {
      // Fall back to IndexedDB.
    }
    await idbPut('media', blob, `${projectId}:${kind}`);
    return { storage: 'indexeddb', fileName };
  }

  // Atomic project metadata write with previous backup snapshot.
  async function saveProject(project) {
    const existing = await idbGet('projects', project.id);
    if (existing) {
      await idbPut('backups', existing, project.id);
    }
    await idbPut('projects', project);
    try {
      const dir = await getOpfsProjectDir(project.id, true);
      if (dir) {
        const fh = project.captureStorage === 'parent'
          ? await mediaHandle(dir, project.takeFolder + '/take.json', true)
          : await dir.getFileHandle('project.json', { create: true });
        const writable = await fh.createWritable();
        await writable.write(JSON.stringify(project, null, 2));
        await writable.close();
      }
    } catch {
      // IndexedDB remains authoritative if OPFS metadata mirror fails.
    }
    if (customDirHandle && project.captureStorage !== 'parent') {
      try {
        const projectsDir = await customDirHandle.getDirectoryHandle('Projects', { create: true });
        const pDir = await projectsDir.getDirectoryHandle(project.id, { create: true });
        const fh = await pDir.getFileHandle('project.json', { create: true });
        const w = await fh.createWritable();
        await w.write(JSON.stringify(project, null, 2));
        await w.close();
      } catch {
        // Permission may have been revoked; surfaced via storage info.
      }
    }
  }

  // The project JSON as it was before the upgrade to schema v3, written once. It has
  // its own record because saveProject() replaces the normal backup on every save.
  const upgradeKey = id => `${id}:v2-before-v3`;
  async function keepBeforeUpgrade(project) {
    if (await idbGet('backups', upgradeKey(project.id))) return;
    await idbPut('backups', project, upgradeKey(project.id));
  }

  async function getProject(id) {
    return idbGet('projects', id);
  }

  async function listProjects() {
    const list = await idbGetAll('projects');
    // Import any legacy v1 projects created by earlier prototype web/recorder.js.
    try {
      const legacyExists = indexedDB.databases ? (await indexedDB.databases()).some(d => d.name === LEGACY_DB_NAME) : false;
      if (legacyExists) {
        const legacyDb = await new Promise((resolve, reject) => {
          const r = indexedDB.open(LEGACY_DB_NAME, 1);
          r.onsuccess = () => resolve(r.result);
          r.onerror = () => reject(r.error);
        });
        if (legacyDb.objectStoreNames.contains('projects')) {
          const legacyProjects = await new Promise((resolve) => {
            const r = legacyDb.transaction('projects').objectStore('projects').getAll();
            r.onsuccess = () => resolve(r.result || []);
            r.onerror = () => resolve([]);
          });
          for (const lp of legacyProjects) {
            if (!list.some(p => p.id === lp.id)) {
              const converted = migrateLegacyProject(lp);
              list.push(converted);
            }
          }
        }
        legacyDb.close();
      }
    } catch {
      // Ignore legacy migration errors cleanly.
    }
    const ids = new Set(list.map(project => project.id));
    return list.filter(project => !project.captureParent || !ids.has(project.captureParent))
      .map(project => ({ ...project, trash: project.trash === true }))
      .sort((a, b) => (b.modified || b.created || 0) - (a.modified || a.created || 0));
  }

  function migrateLegacyProject(lp) {
    const maxDur = (lp.sources || []).reduce((m, s) => Math.max(m, Math.round(s.elapsedMs || 0)), 0);
    return {
      id: lp.id,
      name: `Web Recording ${new Date(lp.created).toLocaleDateString()}`,
      version: 3,
      tracks: [],
      created: lp.created / 1000,
      modified: lp.created / 1000,
      duration: Math.max(1000, maxDur),
      width: 1920,
      height: 1080,
      fps: 30,
      channels: (lp.sources || []).some(s => s.kind === 'microphone') ? 1 : 0,
      audioRate: 48000,
      flattened: !(lp.sources || []).some(s => s.kind === 'camera'),
      trash: false,
      status: lp.state === 'saved' ? 'ready' : 'interrupted',
      bytes: 0,
      sources: lp.sources || [],
      legacy: true,
      edit: {
        ranges: [[0, Math.max(1000, maxDur)]],
        volume: 1.0,
        muted: false,
        markers: [],
        layout: defaultTutorialLayout(),
      },
    };
  }

  function defaultTutorialLayout() {
    const layer = (x, y, width, height, fill = false) => ({
      x, y, width, height, fill,
      radius: 32, shape: 'rounded', visible: true, mirror: false,
      locked: true, matte: '0D1721', border: 0, borderColor: 'FFFFFF', padding: 0,
    });
    return {
      width: 1920, height: 1080, color: '0D1721',
      screen: layer(6, 8, 1632, 1064, false),
      camera: layer(1646, 810, 262, 262, true),
    };
  }

  async function deleteProjectPermanently(id) {
    const captures = (await idbGetAll('projects')).filter(p => p.captureParent === id && p.id !== id);
    for (const capture of captures) await removeProjectFiles(capture.id);
    await removeProjectFiles(id);
  }

  async function removeProjectFiles(id) {
    await idbDelete('projects', id);
    await idbDelete('backups', id);
    await idbDelete('backups', upgradeKey(id));
    await idbDelete('media', IDBKeyRange.bound(`${id}:`, `${id}:\uffff`));
    await idbDelete('media', `${id}:screen`);
    await idbDelete('media', `${id}:camera`);
    await idbDelete('media', `${id}:microphone`);
    await idbDelete('media', `${id}:composite`);
    for (const kind of ['screen', 'camera', 'microphone', 'composite']) {
      try {
        await idbDelete('chunks', IDBKeyRange.bound([id, kind, 0], [id, kind, Number.MAX_SAFE_INTEGER]));
      } catch {
        // Ignore empty range.
      }
    }
    try {
      const root = await getOpfsRoot();
      if (root) {
        const fc = await root.getDirectoryHandle(FOLDER, { create: false });
        const projects = await fc.getDirectoryHandle('Projects', { create: false });
        await projects.removeEntry(id, { recursive: true });
      }
    } catch {
      // Directory may not exist.
    }
  }

  async function duplicateProject(id) {
    const src = await getProject(id);
    if (!src) throw new Error('Project not found.');
    const copy = structuredClone(src);
    copy.id = crypto.randomUUID();
    copy.name = `${src.name} Copy`;
    copy.created = Date.now() / 1000;
    copy.modified = copy.created;
    for (const s of copy.sources || []) {
      const blob = await readMediaBlob(id, s.kind, s);
      if (blob) {
        const saved = await saveMediaBlob(copy.id, s.kind, blob, s.fileName || `${s.kind}.webm`);
        s.storage = saved.storage;
        s.fileName = saved.fileName;
      }
    }
    for (const asset of copy.assets || []) {
      if (!asset.relativeMediaPath) continue;
      const names = new Set([asset.webTrackFiles?.screen || asset.webTrackFiles?.camera || asset.relativeMediaPath.split('/').pop(), ...Object.values(asset.webTrackFiles || {})]);
      for (const name of names) {
        const blob = await readMediaBlob(id, name, { fileName: name });
        if (!blob) throw new Error('Missing media for ' + asset.label);
        await saveMediaBlob(copy.id, name, blob, name);
      }
    }
    if (copy.customThumbnailPath) {
      const name = copy.customThumbnailPath.split('/').pop();
      const blob = await readMediaBlob(id, name, { fileName: name });
      if (blob) await saveMediaBlob(copy.id, name, blob, name);
      else delete copy.customThumbnailPath;
    }
    await saveProject(copy);
    return copy;
  }

  async function recoverProject(id) {
    const backup = await idbGet('backups', id);
    if (backup) {
      backup.status = 'ready';
      backup.modified = Date.now() / 1000;
      await idbPut('projects', backup);
      return backup;
    }
    const project = await getProject(id);
    if (!project) throw new Error('Project not found.');
    // Validate existing source blobs and mark ready if at least one exists.
    let found = false;
    for (const s of project.sources || []) {
      const blob = await readMediaBlob(id, s.kind, s);
      if (blob && blob.size > 0) found = true;
    }
    if (!found) throw new Error('No recoverable media found for this project.');
    project.status = 'ready';
    project.modified = Date.now() / 1000;
    await saveProject(project);
    return project;
  }

  async function saveBackground(blob, name) {
    const id = crypto.randomUUID();
    await idbPut('backgrounds', { blob, name, type: blob.type || 'image/png' }, id);
    return id;
  }

  async function getBackgroundUrl(id) {
    const entry = await idbGet('backgrounds', id);
    if (!entry?.blob) return null;
    return URL.createObjectURL(entry.blob);
  }

  function getPreferences() {
    try {
      const raw = localStorage.getItem('recedit_preferences') ?? localStorage.getItem('framecast_preferences');
      return raw ? JSON.parse(raw) : {};
    } catch {
      return {};
    }
  }

  function setPreferences(prefs) {
    try {
      localStorage.setItem('recedit_preferences', JSON.stringify(prefs));
    } catch {
      // Ignore quota errors on tiny preferences.
    }
  }

  async function inspectStorage(action = 'inspect') {
    if (action === 'choose' && globalThis.showDirectoryPicker) {
      const handle = await globalThis.showDirectoryPicker({ mode: 'readwrite' });
      customDirHandle = handle;
      await idbPut('handles', handle, 'projectDir');
    } else if (action === 'useDefault') {
      customDirHandle = null;
      await idbDelete('handles', 'projectDir');
    } else if (!customDirHandle) {
      try {
        const stored = await idbGet('handles', 'projectDir');
        if (stored && (await stored.queryPermission({ mode: 'readwrite' })) === 'granted') {
          customDirHandle = stored;
        }
      } catch {
        // Handle unavailable.
      }
    }
    let used = -1, quota = -1, persisted = false;
    try {
      if (navigator.storage?.estimate) {
        const est = await navigator.storage.estimate();
        used = est.usage ?? -1;
        quota = est.quota ?? -1;
      }
      if (navigator.storage?.persisted) {
        persisted = await navigator.storage.persisted();
      }
    } catch {
      // Storage APIs optional.
    }
    const opfs = (await getOpfsRoot()) !== null;
    const free = used >= 0 && quota >= 0 ? Math.max(0, quota - used) : -1;
    return {
      path: customDirHandle
        ? `Local folder: ${customDirHandle.name}`
        : opfs
          ? 'Browser OPFS + IndexedDB'
          : 'Browser IndexedDB',
      used,
      free,
      quota,
      persisted,
      mode: customDirHandle ? 'directory' : opfs ? 'opfs' : 'indexeddb',
      offline: [],
    };
  }

  async function requestPersistentStorage() {
    if (!navigator.storage?.persist) return false;
    try {
      return await navigator.storage.persist();
    } catch {
      return false;
    }
  }

  async function clearCache() {
    try {
      const root = await getOpfsRoot();
      if (root) {
        const fc = await root.getDirectoryHandle(FOLDER, { create: false });
        const projects = await fc.getDirectoryHandle('Projects', { create: false });
        for await (const [, entry] of projects.entries()) {
          if (entry.kind === 'directory') {
            try {
              await entry.removeEntry('Cache', { recursive: true });
            } catch {
              // Ignore missing cache folders.
            }
          }
        }
      }
    } catch {
      // Nothing to clear.
    }
    return true;
  }

  return {
    openDb,
    writeChunk,
    mirrorTake,
    readMediaBlob,
    saveMediaBlob,
    saveProject,
    keepBeforeUpgrade,
    getProject,
    listProjects,
    deleteProjectPermanently,
    duplicateProject,
    recoverProject,
    saveBackground,
    getBackgroundUrl,
    getPreferences,
    setPreferences,
    inspectStorage,
    requestPersistentStorage,
    clearCache,
    defaultTutorialLayout,
    get customDirHandle() { return customDirHandle; },
  };
})();
