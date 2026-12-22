'use strict';
/* global vault */

// ---------- tiny DOM helper ----------
function h(tag, attrs = {}, ...children) {
  const el = document.createElement(tag);
  for (const [k, v] of Object.entries(attrs)) {
    if (v == null || v === false) continue;
    if (k === 'class') el.className = v;
    else if (k === 'dataset') Object.assign(el.dataset, v);
    else if (k.startsWith('on')) el.addEventListener(k.slice(2).toLowerCase(), v);
    else if (k === 'value' || (k in el && typeof v !== 'string')) el[k] = v; // textarea ignores a value attribute
    else el.setAttribute(k, v);
  }
  for (const c of children.flat()) {
    if (c == null || c === false) continue;
    el.append(c.nodeType ? c : document.createTextNode(String(c)));
  }
  return el;
}
const $ = (sel) => document.querySelector(sel);
const today = () => new Date().toISOString().slice(0, 10);
const fmtSize = (n) => (n >= 1e6 ? `${(n / 1e6).toFixed(1)} MB` : n >= 1e3 ? `${Math.round(n / 1e3)} kB` : `${n} B`);
const kindOf = (name) => {
  const ext = name.toLowerCase().split('.').pop();
  if (['png', 'jpg', 'jpeg', 'webp', 'gif'].includes(ext)) return 'photo';
  if (ext === '3mf') return '3mf';
  if (['gcode', 'bgcode'].includes(ext)) return 'gcode';
  if (['scad', 'sc', 'f3d'].includes(ext)) return 'cad';
  if (['stl', 'step', 'stp', 'obj', 'amf'].includes(ext)) return ext;
  return 'file';
};
const sliceable = (name) => ['stl', 'step', 'stp', '3mf', 'obj', 'amf', 'gcode', 'bgcode'].includes(name.toLowerCase().split('.').pop());
const nextLabel = (label) => {
  const m = /^(.*?)(\d+)$/.exec(label || '');
  return m ? `${m[1]}${Number(m[2]) + 1}` : `${label || 'v'} 2`;
};

let toastTimer;
function toast(msg) {
  const t = $('#toast');
  t.textContent = msg;
  t.hidden = false;
  clearTimeout(toastTimer);
  toastTimer = setTimeout(() => (t.hidden = true), 2600);
}
const fail = (err) => {
  console.error(err);
  toast(`Error: ${err.message || err}`);
};

// ---------- state ----------
const state = {
  prints: [],
  selectedId: null,
  print: null,
  query: '',
  tag: null,
  queue: new Map(), // "id/name" -> {id, name}
  settings: null,
  covers: new Map(), // id -> dataURL|null, keyed with updated stamp
};

// ---------- list ----------
async function refreshList() {
  state.prints = await vault.library.list();
  renderList();
}

function visiblePrints() {
  const q = state.query.trim().toLowerCase();
  return state.prints.filter((p) => {
    if (state.tag && !p.tags.includes(state.tag)) return false;
    if (!q) return true;
    return [p.name, p.material, ...p.tags].join(' ').toLowerCase().includes(q);
  });
}

function renderList() {
  const ul = $('#print-list');
  ul.replaceChildren();
  for (const p of visiblePrints()) {
    const thumb = h('div', { class: 'thumb' }, '▣');
    loadCover(p.id, p.updated).then((url) => {
      if (url) thumb.replaceWith(h('img', { class: 'thumb', src: url, alt: '' }));
    });
    const sub = [];
    if (p.latestVersion) sub.push(p.latestVersion);
    sub.push(p.times ? `printed ${p.times}×` : 'not printed yet');
    if (p.last) sub.push(p.last);
    ul.append(
      h(
        'li',
        { class: p.id === state.selectedId ? 'selected' : '', onClick: () => select(p.id) },
        thumb,
        h('div', {}, h('div', { class: 'title' }, p.name), h('div', { class: 'sub' }, sub.map((s) => h('span', {}, s))))
      )
    );
  }
  // tag chips
  const tags = [...new Set(state.prints.flatMap((p) => p.tags))].sort();
  $('#tag-filter').replaceChildren(
    ...tags.map((t) =>
      h('span', { class: `tag ${state.tag === t ? 'active' : ''}`, onClick: () => { state.tag = state.tag === t ? null : t; renderList(); } }, t)
    )
  );
}

async function loadCover(id, stamp) {
  const key = `${id}@${stamp}`;
  if (state.covers.has(key)) return state.covers.get(key);
  const url = await vault.library.cover(id).catch(() => null);
  state.covers.set(key, url);
  return url;
}

// ---------- selection / saving ----------
async function select(id) {
  state.selectedId = id;
  state.print = id ? await vault.library.get(id).catch((e) => (fail(e), null)) : null;
  renderList();
  renderDetail();
}

let saveTimer;
function scheduleSave() {
  clearTimeout(saveTimer);
  saveTimer = setTimeout(saveNow, 500);
}
async function saveNow() {
  clearTimeout(saveTimer);
  if (!state.print) return;
  try {
    const saved = await vault.library.save(state.print);
    state.print.updated = saved.updated;
    await refreshList();
  } catch (e) {
    fail(e);
  }
}
/** After a structural change the library returns the fresh print; swap it in and redraw. */
function replacePrint(p) {
  state.print = p;
  renderDetail();
  refreshList();
}

// ---------- detail ----------
function renderDetail() {
  const p = state.print;
  $('#empty').hidden = !!p;
  const root = $('#print');
  root.hidden = !p;
  if (!p) return;
  root.replaceChildren();

  const bind = (obj, key, el, transform = (v) => v) => {
    el.addEventListener('input', () => {
      obj[key] = transform(el.value);
      scheduleSave();
    });
    return el;
  };
  const st = {
    times: p.log.reduce((n, e) => n + e.count, 0),
    last: p.log.map((e) => e.date).sort().at(-1),
  };

  // header
  const cover = h('div', { class: 'cover placeholder' }, 'Add a photo (or a sliced G-code) and it shows here');
  loadCover(p.id, p.updated).then((url) => url && cover.replaceWith(h('img', { class: 'cover', src: url, alt: '' })));
  root.append(
    h(
      'div',
      { class: 'head' },
      h(
        'div',
        {},
        bind(p, 'name', h('input', { class: 'name', type: 'text', value: p.name, placeholder: 'Print name' })),
        h(
          'div',
          { class: 'stats' },
          h('span', {}, 'Printed ', h('b', {}, `${st.times}×`)),
          st.last && h('span', {}, 'last ', h('b', {}, st.last)),
          h('span', {}, 'added ', h('b', {}, p.created.slice(0, 10))),
          h('span', { class: 'spacer' }),
          h('button', { class: 'small', onClick: () => vault.library.openFolder(p.id).catch(fail) }, 'Open folder'),
          h('button', { class: 'small danger', onClick: deletePrint }, 'Delete…')
        ),
        h(
          'div',
          { class: 'facts' },
          h('label', {}, 'Material', bind(p, 'material', h('input', { type: 'text', value: p.material, placeholder: 'Overture PLA' }))),
          h('label', {}, 'Slicer preset', bind(p, 'preset', h('input', { type: 'text', value: p.preset, placeholder: '0.20 mm NORMAL Klipper' }))),
          h('label', {}, 'Tags (comma separated)', bind(p, 'tags', h('input', { type: 'text', value: p.tags.join(', ') }), (v) => v.split(',').map((s) => s.trim()).filter(Boolean))),
          h('label', {}, 'CAD project folder', bind(p, 'projectDir', h('input', { type: 'text', value: p.projectDir, placeholder: '~/cad-projects/…' }))),
          h(
            'label',
            {},
            'Source link ',
            p.source && h('button', { class: 'link small', onClick: () => vault.openExternal(p.source).catch(fail) }, 'open ↗'),
            bind(p, 'source', h('input', { type: 'text', value: p.source, placeholder: 'https://www.printables.com/…' }))
          )
        )
      ),
      cover
    )
  );

  // notes
  root.append(
    h('h3', {}, 'What made it good'),
    bind(p, 'notes', h('textarea', { rows: 6, value: p.notes, placeholder: 'Tolerances, gaps, XY compensation, orientation, supports… anything you changed from the original so the next print is right first time.' }))
  );

  // versions
  root.append(
    h(
      'h3',
      {},
      'Versions & files ',
      h('button', { class: 'small', onClick: addVersion }, '+ Version')
    ),
    ...p.versions.map((v, i) => renderVersion(p, v, i, bind))
  );

  // print log
  root.append(
    h('h3', {}, 'Print log ', h('button', { class: 'small', onClick: addLog }, '+ Log a print')),
    renderLog(p, bind)
  );
}

function renderVersion(p, v, index, bind) {
  const card = h('div', { class: 'version' });
  const versionId = v.id;

  card.append(
    h(
      'div',
      { class: 'vhead' },
      bind(v, 'label', h('input', { class: 'label', type: 'text', value: v.label, title: 'Version label' })),
      bind(v, 'date', h('input', { type: 'date', value: v.date })),
      bind(v, 'notes', h('input', { type: 'text', value: v.notes, placeholder: 'What changed in this version' })),
      h(
        'div',
        { class: 'row' },
        h('button', { class: 'small', onClick: () => importInto(versionId) }, '+ Add files…'),
        p.versions.length > 1 && h('button', { class: 'small danger', title: 'Remove this version (its files move to the last version)', onClick: () => removeVersion(index) }, '✕')
      )
    )
  );

  if (v.files.length) {
    card.append(
      h(
        'ul',
        { class: 'files' },
        v.files.map((f) => {
          const key = `${p.id}/${f.name}`;
          return h(
            'li',
            {},
            h('input', {
              type: 'checkbox',
              title: 'Add to the slicer queue',
              checked: state.queue.has(key),
              disabled: !sliceable(f.name),
              onChange: (e) => {
                if (e.target.checked) state.queue.set(key, { id: p.id, name: f.name });
                else state.queue.delete(key);
                renderQueue();
              },
            }),
            h(
              'div',
              { class: 'fname' },
              h('span', { class: 'kind' }, kindOf(f.name)),
              h('span', { class: 'n', title: f.name }, f.name),
              h('small', {}, `${fmtSize(f.size || 0)} · ${f.added}`),
              bind(f, 'note', h('input', { class: 'fnote', type: 'text', value: f.note, placeholder: 'note' }))
            ),
            h(
              'div',
              { class: 'acts' },
              sliceable(f.name) && h('button', { class: 'small', title: 'Open just this file in the slicer', onClick: () => vault.slicer.open([{ id: p.id, name: f.name }]).then(() => toast('Sent to slicer')).catch(fail) }, 'Slice'),
              h('button', { class: 'small', title: 'Save a copy somewhere', onClick: () => vault.files.saveAs({ id: p.id, name: f.name }).then((d) => d && toast(`Saved to ${d}`)).catch(fail) }, 'Save as…'),
              h('button', { class: 'small', title: 'Show in file manager', onClick: () => vault.files.reveal({ id: p.id, name: f.name }).catch(fail) }, 'Reveal'),
              h('button', { class: 'small danger', title: 'Remove from the vault', onClick: () => removeFile(f.name) }, '✕')
            )
          );
        })
      )
    );
  }
  card.append(h('div', { class: 'dropzone' }, 'Drop STL / STEP / 3MF / photos here to save them into this version'));

  // drag & drop onto the version card
  card.addEventListener('dragover', (e) => { e.preventDefault(); card.classList.add('drop'); });
  card.addEventListener('dragleave', () => card.classList.remove('drop'));
  card.addEventListener('drop', async (e) => {
    e.preventDefault();
    card.classList.remove('drop');
    const paths = droppedPaths(e);
    if (paths.length) await importPaths(versionId, paths);
  });
  return card;
}

function renderLog(p, bind) {
  const versions = p.versions.map((v) => v.label);
  const rows = [...p.log].sort((a, b) => b.date.localeCompare(a.date));
  return h(
    'table',
    { class: 'log' },
    h('thead', {}, h('tr', {}, h('th', {}, 'Date'), h('th', {}, 'Version'), h('th', {}, 'Count'), h('th', {}, 'Result'), h('th', {}, 'Notes'), h('th'))),
    h(
      'tbody',
      {},
      rows.length
        ? rows.map((e) =>
            h(
              'tr',
              {},
              h('td', { class: 'd' }, bind(e, 'date', h('input', { type: 'date', value: e.date }))),
              h(
                'td',
                { class: 'v' },
                bind(
                  e,
                  'version',
                  h('select', {}, [...new Set([e.version, ...versions])].filter(Boolean).map((l) => h('option', { value: l, selected: l === e.version }, l)))
                )
              ),
              h('td', { class: 'n' }, bind(e, 'count', h('input', { type: 'number', min: 1, value: e.count }), (v) => Math.max(1, Number(v) || 1))),
              h(
                'td',
                { class: 'r' },
                bind(
                  e,
                  'result',
                  h('select', { class: `result-${e.result}`, onChange: (ev) => (ev.target.className = `result-${ev.target.value}`) }, ['good', 'ok', 'fail'].map((r) => h('option', { value: r, selected: r === e.result }, r)))
                )
              ),
              h('td', {}, bind(e, 'notes', h('input', { type: 'text', value: e.notes, placeholder: 'fit, warping, what to change next time…' }))),
              h('td', {}, h('button', { class: 'small danger', onClick: () => removeLog(e.id) }, '✕'))
            )
          )
        : h('tr', {}, h('td', { colspan: 6, class: 'muted' }, 'No prints logged yet.'))
    )
  );
}

// ---------- actions ----------
/** Absolute paths of the files in a drop event (Electron: resolved through the preload, one File at a time). */
function droppedPaths(e) {
  const out = [];
  for (const f of Array.from(e.dataTransfer?.files || [])) {
    try {
      const p = vault.pathFor(f);
      if (p) out.push(p);
    } catch (err) {
      console.error('pathFor', err);
    }
  }
  return out;
}

const stemOf = (p) => p.split('/').pop().replace(/\.[^.]+$/, '').replace(/[_-]+/g, ' ');

/** Ask for a name in the in-app dialog (window.prompt does not exist in Electron). */
function askName(suggested = '') {
  return new Promise((resolve) => {
    const dlg = $('#new-print');
    const form = dlg.querySelector('form');
    const input = $('#new-print-name');
    input.value = suggested;
    let answer = '';
    const onSubmit = () => {
      answer = input.value.trim();
    };
    const onClose = () => {
      form.removeEventListener('submit', onSubmit);
      dlg.removeEventListener('close', onClose);
      resolve(answer);
    };
    form.addEventListener('submit', onSubmit);
    dlg.addEventListener('close', onClose);
    dlg.showModal();
    input.focus();
    input.select();
  });
}
$('#new-print-cancel').addEventListener('click', () => $('#new-print').close('cancel'));

/** Create a print; with `paths`, the files are saved into its first version. */
async function newPrint(paths = []) {
  const name = await askName(paths.length ? stemOf(paths[0]) : '');
  if (!name) return;
  try {
    let p = await vault.library.create({ name });
    if (paths.length) p = await vault.library.importFiles(p.id, p.versions[0].id, paths, '');
    await refreshList();
    await select(p.id);
    if (paths.length) toast(`Saved ${paths.length} file(s) into "${name}"`);
  } catch (e) {
    fail(e);
  }
}

async function deletePrint() {
  const p = state.print;
  if (!confirm(`Move "${p.name}" and all its files to the trash?`)) return;
  try {
    await vault.library.delete(p.id);
    for (const k of [...state.queue.keys()]) if (k.startsWith(`${p.id}/`)) state.queue.delete(k);
    renderQueue();
    await select(null);
    await refreshList();
    toast('Moved to trash');
  } catch (e) {
    fail(e);
  }
}

async function addVersion() {
  await saveNow();
  const p = state.print;
  const last = p.versions.at(-1);
  p.versions.push({ id: crypto.randomUUID().slice(0, 8), label: nextLabel(last.label), date: today(), notes: '', files: [] });
  try {
    replacePrint(await vault.library.save(p));
  } catch (e) {
    fail(e);
  }
}

async function removeVersion(index) {
  const v = state.print.versions[index];
  if (v.files.length && !confirm(`Remove version "${v.label}"? Its ${v.files.length} file(s) move to the last remaining version.`)) return;
  await saveNow();
  state.print.versions.splice(index, 1);
  try {
    replacePrint(await vault.library.save(state.print));
  } catch (e) {
    fail(e);
  }
}

async function importInto(versionId) {
  const paths = await vault.dialog.pickFiles().catch(fail);
  if (paths && paths.length) await importPaths(versionId, paths);
}
async function importPaths(versionId, paths) {
  await saveNow();
  try {
    replacePrint(await vault.library.importFiles(state.print.id, versionId, paths, ''));
    toast(`Saved ${paths.length} file(s)`);
  } catch (e) {
    fail(e);
  }
}

async function removeFile(name) {
  if (!confirm(`Remove ${name} from the vault? (The file is deleted from the library folder.)`)) return;
  await saveNow();
  try {
    state.queue.delete(`${state.print.id}/${name}`);
    renderQueue();
    replacePrint(await vault.library.removeFile(state.print.id, name));
  } catch (e) {
    fail(e);
  }
}

async function addLog() {
  await saveNow();
  const p = state.print;
  p.log.push({ id: crypto.randomUUID().slice(0, 8), date: today(), version: p.versions.at(-1).label, count: 1, result: 'good', notes: '' });
  try {
    replacePrint(await vault.library.save(p));
  } catch (e) {
    fail(e);
  }
}
async function removeLog(id) {
  await saveNow();
  state.print.log = state.print.log.filter((e) => e.id !== id);
  try {
    replacePrint(await vault.library.save(state.print));
  } catch (e) {
    fail(e);
  }
}

// ---------- queue ----------
function renderQueue() {
  const n = state.queue.size;
  $('#queue').hidden = n === 0;
  $('#queue-count').textContent = `${n} file${n === 1 ? '' : 's'} queued`;
}
$('#btn-slice').addEventListener('click', () =>
  vault.slicer.open([...state.queue.values()]).then((n) => toast(`Opening ${n} file(s) in the slicer`)).catch(fail)
);
$('#btn-export').addEventListener('click', () =>
  vault.files.export([...state.queue.values()]).then((d) => d && toast(`Exported to ${d}`)).catch(fail)
);
$('#btn-queue-clear').addEventListener('click', () => {
  state.queue.clear();
  renderQueue();
  renderDetail();
});

// ---------- settings ----------
async function openSettings() {
  const dlg = $('#settings');
  $('#set-library').value = state.settings.libraryPath;
  $('#set-slicer').value = state.settings.slicerCommand;
  dlg.returnValue = '';
  dlg.showModal();
}
$('#set-library-pick').addEventListener('click', async () => {
  const dir = await vault.dialog.pickDir('Choose the library folder').catch(fail);
  if (dir) $('#set-library').value = dir;
});
$('#settings').addEventListener('close', async () => {
  if ($('#settings').returnValue !== 'save') return;
  try {
    state.settings = await vault.settings.set({ libraryPath: $('#set-library').value.trim(), slicerCommand: $('#set-slicer').value.trim() || 'prusa-slicer' });
    state.covers.clear();
    $('#lib-path').textContent = state.settings.libraryPath;
    await select(null);
    await refreshList();
  } catch (e) {
    fail(e);
  }
});

// ---------- wiring ----------
$('#btn-new').addEventListener('click', () => newPrint());
$('#btn-settings').addEventListener('click', openSettings);
$('#btn-open-lib').addEventListener('click', () => vault.library.openFolder(null).catch(fail));
$('#search').addEventListener('input', (e) => { state.query = e.target.value; renderList(); });
document.addEventListener('keydown', (e) => {
  if (e.ctrlKey && e.key.toLowerCase() === 'n') { e.preventDefault(); newPrint(); }
});
// Dropping files anywhere else must not navigate the window away. A drop on the empty
// state (or anywhere while no print is open) starts a new print from the files.
window.addEventListener('dragover', (e) => e.preventDefault());
window.addEventListener('drop', (e) => {
  e.preventDefault();
  if (e.target.closest && e.target.closest('.version')) return; // handled by the version card
  const paths = droppedPaths(e);
  if (!paths.length) return;
  if (!state.print) newPrint(paths);
  else importPaths(state.print.versions.at(-1).id, paths);
});

(async () => {
  try {
    state.settings = await vault.settings.get();
    $('#lib-path').textContent = state.settings.libraryPath;
    await refreshList();
    renderQueue();
    window.__printVaultReady = true;
  } catch (e) {
    fail(e);
  }
})();
