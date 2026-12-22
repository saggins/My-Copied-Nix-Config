'use strict';
// The print library: a plain folder tree, no database.
//
//   <root>/<id>/print.json      metadata (see newPrint())
//   <root>/<id>/files/<name>    the saved STL / STEP / 3MF / SCAD / photos
//
// Everything is plain files so the whole root can later be mirrored to WebDAV as-is.

const fs = require('node:fs/promises');
const fssync = require('node:fs');
const path = require('node:path');
const crypto = require('node:crypto');
const zip = require('./zip');

const SCHEMA = 1;
const PRINT_JSON = 'print.json';
const FILES_DIR = 'files';

const MODEL_EXT = new Set(['.stl', '.step', '.stp', '.3mf', '.obj', '.amf', '.scad', '.sc', '.f3d', '.gcode', '.bgcode']);
const SLICER_EXT = new Set(['.stl', '.step', '.stp', '.3mf', '.obj', '.amf', '.gcode', '.bgcode']);
const IMAGE_EXT = new Set(['.png', '.jpg', '.jpeg', '.webp', '.gif']);
const RESULTS = ['good', 'ok', 'fail'];

const today = () => new Date().toISOString().slice(0, 10);
const now = () => new Date().toISOString();
const uid = () => crypto.randomUUID().slice(0, 8);

function slugify(name) {
  const s = String(name)
    .normalize('NFKD')
    .replace(/[̀-ͯ]/g, '')
    .toLowerCase()
    .replace(/[^a-z0-9]+/g, '-')
    .replace(/^-+|-+$/g, '')
    .slice(0, 60);
  return s || 'print';
}

function fileKind(name) {
  const ext = path.extname(name).toLowerCase();
  if (IMAGE_EXT.has(ext)) return 'image';
  if (ext === '.3mf') return 'project';
  if (ext === '.gcode' || ext === '.bgcode') return 'gcode';
  if (ext === '.scad' || ext === '.sc' || ext === '.f3d') return 'source';
  if (MODEL_EXT.has(ext)) return 'model';
  return 'other';
}

const canSlice = (name) => SLICER_EXT.has(path.extname(name).toLowerCase());

function newVersion(fields = {}) {
  return {
    id: uid(),
    label: fields.label || 'v1',
    date: fields.date || today(),
    notes: fields.notes || '',
    files: [],
  };
}

function newPrint(fields = {}) {
  const ts = now();
  return {
    schema: SCHEMA,
    id: fields.id,
    name: fields.name || 'Untitled print',
    created: ts,
    updated: ts,
    tags: fields.tags || [],
    source: fields.source || '', // URL (Printables, Thingiverse, ...)
    projectDir: fields.projectDir || '', // e.g. ~/cad-projects/killswitch-umm
    material: fields.material || '',
    preset: fields.preset || '',
    notes: fields.notes || '', // what we changed to make it good: tolerances, gaps, settings
    versions: [newVersion({ label: fields.versionLabel })],
    log: [], // {id, date, version, count, result, notes}
  };
}

/** Fill defaults and drop unknown shapes so a hand-edited print.json still loads. */
function normalize(p, id) {
  const base = newPrint({ id });
  const out = { ...base, ...p, id, schema: SCHEMA };
  out.tags = Array.isArray(out.tags) ? out.tags.map(String).filter(Boolean) : [];
  out.versions = Array.isArray(out.versions) && out.versions.length ? out.versions : [newVersion()];
  out.versions = out.versions.map((v) => ({
    id: v.id || uid(),
    label: v.label || 'v1',
    date: v.date || today(),
    notes: v.notes || '',
    files: Array.isArray(v.files)
      ? v.files.map((f) => (typeof f === 'string' ? { name: f } : f)).filter((f) => f && f.name)
          .map((f) => ({ name: f.name, added: f.added || today(), note: f.note || '', size: f.size || 0 }))
      : [],
  }));
  out.log = Array.isArray(out.log)
    ? out.log.map((e) => ({
        id: e.id || uid(),
        date: e.date || today(),
        version: e.version || '',
        count: Math.max(1, Number(e.count) || 1),
        result: RESULTS.includes(e.result) ? e.result : 'good',
        notes: e.notes || '',
      }))
    : [];
  for (const k of ['name', 'source', 'projectDir', 'material', 'preset', 'notes', 'created', 'updated']) {
    out[k] = out[k] == null ? '' : String(out[k]);
  }
  return out;
}

/** Derived numbers shown in lists. */
function stats(p) {
  const times = p.log.reduce((n, e) => n + e.count, 0);
  const last = p.log.map((e) => e.date).sort().at(-1) || '';
  const files = p.versions.reduce((n, v) => n + v.files.length, 0);
  const latest = p.versions.at(-1);
  return { times, last, files, latestVersion: latest ? latest.label : '' };
}

class Library {
  constructor(root) {
    this.root = root;
  }

  dir(id) {
    return path.join(this.root, id);
  }
  filesDir(id) {
    return path.join(this.dir(id), FILES_DIR);
  }
  filePath(id, name) {
    // Names are stored flat; refuse anything that escapes files/.
    if (name !== path.basename(name)) throw new Error('bad file name');
    return path.join(this.filesDir(id), name);
  }

  async ensure() {
    await fs.mkdir(this.root, { recursive: true });
  }

  async ids() {
    await this.ensure();
    const entries = await fs.readdir(this.root, { withFileTypes: true });
    const ids = [];
    for (const e of entries) {
      if (!e.isDirectory() || e.name.startsWith('.')) continue;
      if (fssync.existsSync(path.join(this.root, e.name, PRINT_JSON)) || (await this.adoptFolder(e.name))) ids.push(e.name);
    }
    return ids.sort();
  }

  /**
   * A folder made by hand in the library (no print.json) becomes a print named after the
   * folder: loose files move into files/ and are listed in its first version. Returns false
   * for an empty folder, which is left alone.
   */
  async adoptFolder(dirName) {
    const dir = this.dir(dirName);
    const loose = (await fs.readdir(dir, { withFileTypes: true })).filter((e) => e.isFile() && !e.name.startsWith('.'));
    let inFiles = [];
    try {
      inFiles = (await fs.readdir(this.filesDir(dirName), { withFileTypes: true })).filter((e) => e.isFile() && !e.name.startsWith('.'));
    } catch {
      /* no files/ yet */
    }
    if (!loose.length && !inFiles.length) return false;
    await fs.mkdir(this.filesDir(dirName), { recursive: true });
    for (const e of loose) {
      const name = await this.uniqueFileName(dirName, e.name);
      await fs.rename(path.join(dir, e.name), this.filePath(dirName, name));
    }
    const p = newPrint({ id: dirName, name: dirName.replace(/[_-]+/g, ' ') });
    await this.write(p);
    await this.adoptOrphans(dirName);
    return true;
  }

  async get(id) {
    const raw = await fs.readFile(path.join(this.dir(id), PRINT_JSON), 'utf8');
    return normalize(JSON.parse(raw), id);
  }

  async list() {
    const out = [];
    for (const id of await this.ids()) {
      try {
        const p = await this.get(id);
        out.push({ id, name: p.name, tags: p.tags, material: p.material, updated: p.updated, ...stats(p) });
      } catch (err) {
        out.push({ id, name: id, tags: [], broken: String(err.message), times: 0, last: '', files: 0 });
      }
    }
    return out.sort((a, b) => (b.updated || '').localeCompare(a.updated || ''));
  }

  async write(p) {
    p.updated = now();
    const dir = this.dir(p.id);
    await fs.mkdir(path.join(dir, FILES_DIR), { recursive: true });
    const tmp = path.join(dir, `.${PRINT_JSON}.tmp`);
    await fs.writeFile(tmp, JSON.stringify(p, null, 2) + '\n');
    await fs.rename(tmp, path.join(dir, PRINT_JSON));
    return p;
  }

  async uniqueId(name) {
    const base = slugify(name);
    let id = base;
    for (let i = 2; fssync.existsSync(this.dir(id)); i++) id = `${base}-${i}`;
    return id;
  }

  async create(fields) {
    await this.ensure();
    const id = await this.uniqueId(fields.name || 'print');
    return this.write(newPrint({ ...fields, id }));
  }

  /** Save edits from the UI. Files are managed through importFiles/removeFile, so keep them. */
  async save(incoming) {
    const current = await this.get(incoming.id);
    const p = normalize({ ...current, ...incoming, created: current.created }, current.id);
    const byId = new Map(current.versions.map((v) => [v.id, v]));
    p.versions = p.versions.map((v) => ({ ...v, files: byId.has(v.id) ? byId.get(v.id).files : [] }));
    // Files that belonged to a version the UI deleted are moved to the last remaining one.
    const kept = new Set(p.versions.map((v) => v.id));
    for (const v of current.versions) {
      if (!kept.has(v.id) && v.files.length) p.versions.at(-1).files.push(...v.files);
    }
    return this.write(p);
  }

  async rename(id, name) {
    const p = await this.get(id);
    p.name = name;
    return this.write(p);
  }

  async uniqueFileName(id, name) {
    const base = path.basename(name);
    const ext = path.extname(base);
    const stem = base.slice(0, base.length - ext.length);
    let candidate = base;
    for (let i = 2; fssync.existsSync(this.filePath(id, candidate)); i++) candidate = `${stem}-${i}${ext}`;
    return candidate;
  }

  /** Copy files from anywhere on disk into the print, attached to one version. */
  async importFiles(id, versionId, sourcePaths, note = '') {
    const p = await this.get(id);
    const version = p.versions.find((v) => v.id === versionId) || p.versions.at(-1);
    await fs.mkdir(this.filesDir(id), { recursive: true });
    for (const src of sourcePaths) {
      const st = await fs.stat(src);
      if (!st.isFile()) continue;
      const name = await this.uniqueFileName(id, src);
      await fs.copyFile(src, this.filePath(id, name));
      version.files.push({ name, added: today(), note, size: st.size });
    }
    return this.write(p);
  }

  async removeFile(id, name) {
    const p = await this.get(id);
    for (const v of p.versions) v.files = v.files.filter((f) => f.name !== name);
    await fs.rm(this.filePath(id, name), { force: true });
    return this.write(p);
  }

  /** Files on disk that no version lists (dropped in by hand or a sync). */
  async orphanFiles(id) {
    const p = await this.get(id);
    const listed = new Set(p.versions.flatMap((v) => v.files.map((f) => f.name)));
    let onDisk = [];
    try {
      onDisk = await fs.readdir(this.filesDir(id));
    } catch {
      return [];
    }
    return onDisk.filter((n) => !listed.has(n) && !n.startsWith('.'));
  }

  async adoptOrphans(id) {
    const orphans = await this.orphanFiles(id);
    if (!orphans.length) return this.get(id);
    const p = await this.get(id);
    const version = p.versions.at(-1);
    for (const name of orphans) {
      const st = await fs.stat(this.filePath(id, name));
      version.files.push({ name, added: today(), note: '', size: st.size });
    }
    return this.write(p);
  }

  /**
   * PNG bytes for a cover image: the first photo in the print, else a thumbnail embedded in a
   * 3MF (Bambu/Orca projects; PrusaSlicer project files have none), else the largest thumbnail
   * PrusaSlicer wrote into a saved G-code file.
   */
  async cover(id) {
    const p = await this.get(id);
    const files = p.versions.flatMap((v) => v.files);
    const photo = files.find((f) => fileKind(f.name) === 'image');
    if (photo) {
      const ext = path.extname(photo.name).toLowerCase().replace('.', '').replace('jpg', 'jpeg');
      return { mime: `image/${ext}`, data: await fs.readFile(this.filePath(id, photo.name)) };
    }
    for (const f of files.filter((f) => path.extname(f.name).toLowerCase() === '.3mf')) {
      try {
        const buf = await fs.readFile(this.filePath(id, f.name));
        const png =
          zip.readEntry(buf, 'Metadata/thumbnail.png') ||
          zip.readEntry(buf, 'Metadata/plate_1.png') ||
          zip.listEntries(buf).filter((e) => /^Metadata\/.*\.png$/i.test(e.name)).map((e) => zip.readEntry(buf, e.name))[0];
        if (png) return { mime: 'image/png', data: png };
      } catch {
        /* not a readable zip: skip */
      }
    }
    for (const f of files.filter((f) => path.extname(f.name).toLowerCase() === '.gcode')) {
      try {
        const png = gcodeThumbnail(await fs.readFile(this.filePath(id, f.name), 'latin1'));
        if (png) return { mime: 'image/png', data: png };
      } catch {
        /* unreadable: skip */
      }
    }
    return null;
  }
}

/** Largest "; thumbnail begin WxH N ... ; thumbnail end" block in PrusaSlicer G-code, as PNG bytes. */
function gcodeThumbnail(text) {
  const re = /^; thumbnail begin (\d+)x(\d+) \d+\r?\n([\s\S]*?)^; thumbnail end/gm;
  let best = null;
  for (const m of text.matchAll(re)) {
    const area = Number(m[1]) * Number(m[2]);
    if (!best || area > best.area) best = { area, b64: m[3].replace(/^; ?/gm, '').replace(/\s+/g, '') };
  }
  return best ? Buffer.from(best.b64, 'base64') : null;
}

module.exports = { Library, SCHEMA, RESULTS, slugify, fileKind, canSlice, newPrint, newVersion, normalize, stats, today, uid, gcodeThumbnail };
