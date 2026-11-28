// Derived from Playwright (https://github.com/microsoft/playwright),
// Copyright (c) Microsoft Corporation, licensed under the Apache License,
// Version 2.0. Ported to Dart and modified; the modifications are summarized
// in the NOTICE file of this package.
//
// Upstream source: packages/injected/src/storageScript.ts and the
// `serializeAsCallArgument` / `parseEvaluationResultValue` pair of
// packages/isomorphic/utilityScriptSerializers.ts.

/// The in-page half of `storageState` and `setStorageState`.
///
/// A JavaScript expression that evaluates to a function taking the browser
/// name and returning `{ collect, restore }`, upstream's `StorageScript`:
///
/// * `collect({ indexedDB })` reads `localStorage` and, when asked, every
///   IndexedDB database of the origin, store by store, record by record.
/// * `restore(originState)` unregisters the origin's service workers, drops
///   its IndexedDB databases and recreates the ones in [originState], then
///   replaces `sessionStorage` and `localStorage`.
///
/// IndexedDB values are kept as they are when they are plain JSON (objects,
/// arrays, strings, numbers, booleans, null) and otherwise encoded with
/// upstream's serializer, so a `Date`, a typed array or a `Blob`-free
/// structured value survives the round trip and the file stays readable by
/// upstream Playwright.
///
/// Left out on purpose: OPFS (upstream's `opfs` option), which has a quirk per
/// engine and nothing in this port that needs it yet.
const String kStorageScriptSource = r'''
(browserName) => {
  const isFirefox = browserName === 'firefox';
  const global = globalThis;

  const typedArrayConstructors = {
    i8: Int8Array, ui8: Uint8Array, ui8c: Uint8ClampedArray, i16: Int16Array,
    ui16: Uint16Array, i32: Int32Array, ui32: Uint32Array, f32: Float32Array,
    f64: Float64Array, bi64: BigInt64Array, bui64: BigUint64Array,
  };
  const tag = v => { try { return Object.prototype.toString.call(v); } catch (e) { return ''; } };
  const typedArrayToBase64 = array => {
    if ('toBase64' in array) return array.toBase64();
    const bytes = new Uint8Array(array.buffer, array.byteOffset, array.byteLength);
    let binary = '';
    for (let i = 0; i < bytes.length; i++) binary += String.fromCharCode(bytes[i]);
    return btoa(binary);
  };
  const base64ToTypedArray = (base64, Ctor) => {
    const binary = atob(base64);
    const bytes = new Uint8Array(binary.length);
    for (let i = 0; i < binary.length; i++) bytes[i] = binary.charCodeAt(i);
    return new Ctor(bytes.buffer);
  };

  const serialize = (value, visited) => {
    if (typeof value === 'symbol' || Object.is(value, undefined)) return { v: 'undefined' };
    if (Object.is(value, null)) return { v: 'null' };
    if (Object.is(value, NaN)) return { v: 'NaN' };
    if (Object.is(value, Infinity)) return { v: 'Infinity' };
    if (Object.is(value, -Infinity)) return { v: '-Infinity' };
    if (Object.is(value, -0)) return { v: '-0' };
    if (typeof value === 'boolean' || typeof value === 'number' || typeof value === 'string') return value;
    if (typeof value === 'bigint') return { bi: value.toString() };
    if (value instanceof Error || tag(value) === '[object Error]')
      return { e: { n: value.name, m: value.message, s: value.stack || '' } };
    if (value instanceof Date || tag(value) === '[object Date]') return { d: value.toJSON() };
    if (value instanceof URL || tag(value) === '[object URL]') return { u: value.toJSON() };
    if (value instanceof RegExp || tag(value) === '[object RegExp]') return { r: { p: value.source, f: value.flags } };
    for (const [k, Ctor] of Object.entries(typedArrayConstructors)) {
      if (value instanceof Ctor || tag(value) === '[object ' + Ctor.name + ']')
        return { ta: { b: typedArrayToBase64(value), k } };
    }
    if (value instanceof ArrayBuffer || tag(value) === '[object ArrayBuffer]')
      return { ab: { b: typedArrayToBase64(new Uint8Array(value)) } };
    const seen = visited.map.get(value);
    if (seen) return { ref: seen };
    if (Array.isArray(value)) {
      const id = ++visited.lastId;
      visited.map.set(value, id);
      return { a: value.map(item => serialize(item, visited)), id };
    }
    if (typeof value === 'object') {
      const id = ++visited.lastId;
      visited.map.set(value, id);
      const o = [];
      for (const name of Object.keys(value)) {
        let item;
        try { item = value[name]; } catch (e) { continue; }
        o.push({ k: name, v: serialize(item, visited) });
      }
      return { o, id };
    }
    return { v: 'undefined' };
  };

  const parse = (value, refs = new Map()) => {
    if (Object.is(value, undefined)) return undefined;
    if (typeof value !== 'object' || !value) return value;
    if ('ref' in value) return refs.get(value.ref);
    if ('v' in value) {
      switch (value.v) {
        case 'null': return null;
        case 'NaN': return NaN;
        case 'Infinity': return Infinity;
        case '-Infinity': return -Infinity;
        case '-0': return -0;
        default: return undefined;
      }
    }
    if ('d' in value) return new Date(value.d);
    if ('u' in value) return new URL(value.u);
    if ('bi' in value) return BigInt(value.bi);
    if ('e' in value) {
      const error = new Error(value.e.m);
      error.name = value.e.n;
      error.stack = value.e.s;
      return error;
    }
    if ('r' in value) return new RegExp(value.r.p, value.r.f);
    if ('a' in value) {
      const result = [];
      refs.set(value.id, result);
      for (const item of value.a) result.push(parse(item, refs));
      return result;
    }
    if ('o' in value) {
      const result = {};
      refs.set(value.id, result);
      for (const { k, v } of value.o) {
        if (k === '__proto__') continue;
        result[k] = parse(v, refs);
      }
      return result;
    }
    if ('ta' in value) return base64ToTypedArray(value.ta.b, typedArrayConstructors[value.ta.k]);
    if ('ab' in value) return base64ToTypedArray(value.ab.b, Uint8Array).buffer;
    return value;
  };

  const isPlainObject = v => {
    const ctor = v && v.constructor;
    if (isFirefox) {
      const impl = ctor && ctor.toString();
      if (impl && impl.startsWith('function Object() {') && impl.includes('[native code]'))
        return true;
    }
    return ctor === Object;
  };

  // Plain JSON stays as it is, which keeps the file readable; anything else
  // goes through the serializer.
  const isTrivial = value => {
    if (Object.is(value, null) || typeof value === 'string' || typeof value === 'boolean') return true;
    if (typeof value === 'number') return Number.isFinite(value) && !Object.is(value, -0);
    if (Array.isArray(value)) return value.every(isTrivial);
    if (isPlainObject(value)) return Object.keys(value).every(k => isTrivial(value[k]));
    return false;
  };
  const trySerialize = value => isTrivial(value)
    ? { trivial: value }
    : { encoded: serialize(value, { map: new Map(), lastId: 0 }) };

  const idb = request => new Promise((resolve, reject) => {
    request.addEventListener('success', () => resolve(request.result));
    request.addEventListener('error', () => reject(request.error));
  });

  const collectDB = async dbInfo => {
    if (!dbInfo.name) throw new Error('Database name is empty');
    if (!dbInfo.version) throw new Error('Database version is unset');
    const db = await idb(indexedDB.open(dbInfo.name));
    try {
      if (db.objectStoreNames.length === 0)
        return { name: dbInfo.name, version: dbInfo.version, stores: [] };
      const transaction = db.transaction(db.objectStoreNames, 'readonly');
      const stores = await Promise.all([...db.objectStoreNames].map(async storeName => {
        const objectStore = transaction.objectStore(storeName);
        const keys = await idb(objectStore.getAllKeys());
        const records = await Promise.all(keys.map(async key => {
          const record = {};
          if (objectStore.keyPath === null) {
            const { encoded, trivial } = trySerialize(key);
            if (trivial !== undefined) record.key = trivial; else record.keyEncoded = encoded;
          }
          const value = await idb(objectStore.get(key));
          const { encoded, trivial } = trySerialize(value);
          if (trivial !== undefined) record.value = trivial; else record.valueEncoded = encoded;
          return record;
        }));
        const indexes = [...objectStore.indexNames].map(indexName => {
          const index = objectStore.index(indexName);
          return {
            name: index.name,
            keyPath: typeof index.keyPath === 'string' ? index.keyPath : undefined,
            keyPathArray: Array.isArray(index.keyPath) ? index.keyPath : undefined,
            multiEntry: index.multiEntry,
            unique: index.unique,
          };
        });
        return {
          name: storeName,
          records,
          indexes,
          autoIncrement: objectStore.autoIncrement,
          keyPath: typeof objectStore.keyPath === 'string' ? objectStore.keyPath : undefined,
          keyPathArray: Array.isArray(objectStore.keyPath) ? objectStore.keyPath : undefined,
        };
      }));
      return { name: dbInfo.name, version: dbInfo.version, stores };
    } finally {
      db.close();
    }
  };

  const restoreDB = async dbInfo => {
    const openRequest = global.indexedDB.open(dbInfo.name, dbInfo.version);
    openRequest.addEventListener('upgradeneeded', () => {
      const db = openRequest.result;
      for (const store of dbInfo.stores) {
        const objectStore = db.createObjectStore(store.name, {
          autoIncrement: store.autoIncrement,
          keyPath: store.keyPathArray ?? store.keyPath,
        });
        for (const index of store.indexes || [])
          objectStore.createIndex(index.name, index.keyPathArray ?? index.keyPath,
              { unique: index.unique, multiEntry: index.multiEntry });
      }
    });
    const db = await idb(openRequest);
    try {
      if (db.objectStoreNames.length === 0) return;
      const transaction = db.transaction(db.objectStoreNames, 'readwrite');
      await Promise.all(dbInfo.stores.map(async store => {
        const objectStore = transaction.objectStore(store.name);
        await Promise.all((store.records || []).map(record => idb(objectStore.add(
            record.value ?? parse(record.valueEncoded),
            record.key ?? parse(record.keyEncoded)))));
      }));
    } finally {
      db.close();
    }
  };

  const collect = async ({ indexedDB: withIndexedDB }) => {
    const localStorage = Object.keys(global.localStorage)
        .map(name => ({ name, value: global.localStorage.getItem(name) }));
    const result = { localStorage };
    if (withIndexedDB) {
      try {
        const databases = await global.indexedDB.databases();
        result.indexedDB = await Promise.all(databases.map(db => collectDB(db)));
      } catch (e) {
        throw new Error('Unable to serialize IndexedDB: ' + e.message);
      }
    }
    return result;
  };

  const restore = async originState => {
    const registrations = global.navigator.serviceWorker
      ? await global.navigator.serviceWorker.getRegistrations() : [];
    await Promise.all(registrations.map(async r => {
      if (!r.installing && !r.waiting && !r.active)
        r.unregister().catch(() => {});
      else
        await r.unregister().catch(() => {});
    }));
    try {
      const existing = global.indexedDB.databases ? await global.indexedDB.databases() : [];
      for (const db of existing) {
        if (db.name) global.indexedDB.deleteDatabase(db.name);
      }
      await Promise.all(((originState && originState.indexedDB) || []).map(db => restoreDB(db)));
    } catch (e) {
      throw new Error('Unable to restore IndexedDB: ' + e.message);
    }
    global.sessionStorage.clear();
    global.localStorage.clear();
    for (const { name, value } of ((originState && originState.localStorage) || []))
      global.localStorage.setItem(name, value);
    return true;
  };

  return { collect, restore };
}
''';
