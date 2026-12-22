'use strict';
const { app, BrowserWindow, ipcMain, dialog, shell } = require('electron');
const path = require('node:path');
const os = require('node:os');
const fs = require('node:fs/promises');
const fssync = require('node:fs');
const { spawn } = require('node:child_process');
const { Library, canSlice } = require('./lib/library');

const SMOKE = process.argv.includes('--smoke-test');

// ---------- settings (userData/settings.json) ----------
const defaultSettings = () => ({
  libraryPath: path.join(os.homedir(), 'Prints'),
  // Command line split on spaces; the queued files are appended.
  // Flatpak PrusaSlicer 3 beta: "flatpak run com.prusa3d.PrusaSlicer"
  slicerCommand: process.env.PRINT_VAULT_SLICER || 'prusa-slicer',
  // Reserved for the WebDAV mirror of libraryPath (not implemented yet).
  webdav: { url: '', username: '', remotePath: '/Prints' },
});

function settingsFile() {
  return path.join(app.getPath('userData'), 'settings.json');
}
function loadSettings() {
  try {
    return { ...defaultSettings(), ...JSON.parse(fssync.readFileSync(settingsFile(), 'utf8')) };
  } catch {
    return defaultSettings();
  }
}
async function saveSettings(s) {
  await fs.mkdir(app.getPath('userData'), { recursive: true });
  await fs.writeFile(settingsFile(), JSON.stringify(s, null, 2) + '\n');
  return s;
}

const expandHome = (p) => (p.startsWith('~') ? path.join(os.homedir(), p.slice(1)) : p);

let settings;
let library;
function useLibrary() {
  library = new Library(expandHome(settings.libraryPath));
  return library;
}

// ---------- window ----------
function createWindow() {
  const win = new BrowserWindow({
    width: 1280,
    height: 820,
    minWidth: 900,
    minHeight: 600,
    title: 'Print Vault',
    icon: path.join(__dirname, 'icon.png'),
    autoHideMenuBar: true,
    webPreferences: {
      preload: path.join(__dirname, 'preload.js'),
      contextIsolation: true,
      nodeIntegration: false,
      sandbox: true,
    },
  });
  win.loadFile(path.join(__dirname, 'renderer', 'index.html'));
  win.webContents.setWindowOpenHandler(({ url }) => {
    if (/^https?:/.test(url)) shell.openExternal(url);
    return { action: 'deny' };
  });

  if (SMOKE) {
    let failed = false;
    win.webContents.on('console-message', (_e, level, message) => {
      if (level >= 3) {
        failed = true;
        console.error('[renderer error]', message);
      }
    });
    win.webContents.on('did-finish-load', () => {
      setTimeout(async () => {
        const state = await win.webContents.executeJavaScript('window.__printVaultReady === true').catch(() => false);
        // PRINT_VAULT_SCREENSHOT=/path.png: select the first print (or run PRINT_VAULT_SCREENSHOT_JS) and capture.
        if (process.env.PRINT_VAULT_SCREENSHOT) {
          const js = process.env.PRINT_VAULT_SCREENSHOT_JS || 'document.querySelector("#print-list li")?.click()';
          await win.webContents.executeJavaScript(js).catch((e) => console.error('screenshot js', e));
          await new Promise((r) => setTimeout(r, 800));
          const img = await win.webContents.capturePage();
          await fs.writeFile(process.env.PRINT_VAULT_SCREENSHOT, img.toPNG());
        }
        console.log(state && !failed ? 'smoke ok' : 'smoke FAILED');
        app.exit(state && !failed ? 0 : 1);
      }, 1500);
    });
  }
  return win;
}

// ---------- IPC ----------
const fileFilters = [
  { name: 'Models and projects', extensions: ['stl', 'step', 'stp', '3mf', 'obj', 'amf', 'scad', 'sc', 'f3d', 'gcode', 'bgcode'] },
  { name: 'Images', extensions: ['png', 'jpg', 'jpeg', 'webp'] },
  { name: 'All files', extensions: ['*'] },
];

function registerIpc() {
  const h = (channel, fn) =>
    ipcMain.handle(channel, async (_event, ...args) => {
      try {
        return { ok: true, value: await fn(...args) };
      } catch (err) {
        console.error(channel, err);
        return { ok: false, error: err.message || String(err) };
      }
    });

  h('settings:get', () => settings);
  h('settings:set', async (patch) => {
    settings = await saveSettings({ ...settings, ...patch });
    useLibrary();
    return settings;
  });

  h('library:list', () => library.list());
  h('library:get', (id) => library.adoptOrphans(id));
  h('library:create', (fields) => library.create(fields));
  h('library:save', (print) => library.save(print));
  h('library:delete', async (id) => {
    await shell.trashItem(library.dir(id));
    return true;
  });
  h('library:importFiles', (id, versionId, paths, note) => library.importFiles(id, versionId, paths, note));
  h('library:removeFile', (id, name) => library.removeFile(id, name));
  h('library:cover', async (id) => {
    const c = await library.cover(id);
    return c ? `data:${c.mime};base64,${c.data.toString('base64')}` : null;
  });
  h('library:filePath', (id, name) => library.filePath(id, name));
  h('library:openFolder', (id) => shell.openPath(id ? library.dir(id) : library.root));

  h('dialog:pickFiles', async () => {
    const r = await dialog.showOpenDialog({ properties: ['openFile', 'multiSelections'], filters: fileFilters });
    return r.canceled ? [] : r.filePaths;
  });
  h('dialog:pickDir', async (title) => {
    const r = await dialog.showOpenDialog({ title, properties: ['openDirectory', 'createDirectory'] });
    return r.canceled ? null : r.filePaths[0];
  });

  // Open every queued file in one slicer process so they land in the same window / plater.
  h('slicer:open', (refs) => {
    const paths = refs.map((r) => library.filePath(r.id, r.name)).filter(canSlice);
    if (!paths.length) throw new Error('nothing in the queue that a slicer can open');
    const [cmd, ...args] = settings.slicerCommand.trim().split(/\s+/);
    const child = spawn(cmd, [...args, ...paths], { detached: true, stdio: 'ignore' });
    child.on('error', (err) => {
      dialog.showErrorBox('Could not start the slicer', `${settings.slicerCommand}\n\n${err.message}`);
    });
    child.unref();
    return paths.length;
  });

  // "Download": copy queued files to a folder the user picks.
  h('files:export', async (refs) => {
    const r = await dialog.showOpenDialog({ title: 'Export files to…', properties: ['openDirectory', 'createDirectory'] });
    if (r.canceled) return null;
    const dest = r.filePaths[0];
    for (const ref of refs) {
      await fs.copyFile(library.filePath(ref.id, ref.name), path.join(dest, ref.name));
    }
    return dest;
  });
  h('files:saveAs', async (ref) => {
    const r = await dialog.showSaveDialog({ defaultPath: path.join(app.getPath('downloads'), ref.name) });
    if (r.canceled) return null;
    await fs.copyFile(library.filePath(ref.id, ref.name), r.filePath);
    return r.filePath;
  });
  h('files:reveal', (ref) => shell.showItemInFolder(library.filePath(ref.id, ref.name)));
  h('files:open', (ref) => shell.openPath(library.filePath(ref.id, ref.name)));
  h('shell:openExternal', (url) => {
    if (!/^https?:\/\//.test(url)) throw new Error('only http(s) links');
    return shell.openExternal(url);
  });
}

app.whenReady().then(() => {
  settings = loadSettings();
  useLibrary();
  registerIpc();
  createWindow();
  app.on('activate', () => {
    if (BrowserWindow.getAllWindows().length === 0) createWindow();
  });
});

app.on('window-all-closed', () => app.quit());
