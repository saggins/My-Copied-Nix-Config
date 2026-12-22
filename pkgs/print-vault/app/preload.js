'use strict';
const { contextBridge, ipcRenderer, webUtils } = require('electron');

const call = (channel) => async (...args) => {
  const r = await ipcRenderer.invoke(channel, ...args);
  if (!r.ok) throw new Error(r.error);
  return r.value;
};

contextBridge.exposeInMainWorld('vault', {
  settings: { get: call('settings:get'), set: call('settings:set') },
  library: {
    list: call('library:list'),
    get: call('library:get'),
    create: call('library:create'),
    save: call('library:save'),
    delete: call('library:delete'),
    importFiles: call('library:importFiles'),
    removeFile: call('library:removeFile'),
    cover: call('library:cover'),
    openFolder: call('library:openFolder'),
  },
  dialog: { pickFiles: call('dialog:pickFiles'), pickDir: call('dialog:pickDir') },
  slicer: { open: call('slicer:open') },
  files: {
    export: call('files:export'),
    saveAs: call('files:saveAs'),
    reveal: call('files:reveal'),
    open: call('files:open'),
  },
  openExternal: call('shell:openExternal'),
  // Dropped File objects no longer carry .path in current Electron; resolve them here,
  // one File at a time (a FileList does not survive the context bridge).
  pathFor: (file) => webUtils.getPathForFile(file),
});
