// The review of a page's Markdown source, in the page: each change that is
// not staged is a note beside the text that it changed, with buttons to stage
// it (Apply), to take it back (Discard) or to reword it (Edit). "Edit text"
// makes the text of the page editable in place (editor.mjs).
//
// serve.py adds this script to the page and holds the source. This script
// decides what a change is (diff.mjs) and asks the server to replace the
// staged text or the file as a whole.
import { alignment, applied, changes, discarded, edited, locate } from './diff.mjs';
import { openEditor } from './editor.mjs';
import { sourceEdits } from './edits.mjs';
import { BLOCKS, button, insertAt, make, pageText, wrapRange } from './page.mjs';

const content = document.querySelector('#content');
const page = location.pathname;
const POLL_MS = 2000;
// How long a change of the file waits for the preview to build the page again.
const BUILD_MS = 15000;
const stored = name => `review:${name}:${page}`;

// ------------------------------------------------------------- the server

async function request(path, options) {
  try {
    const response = await fetch(path, options);
    const body = await response.json().catch(() => ({}));
    if (response.ok) return { ok: body };
    return { error: body.error || `The review server answered ${response.status}.`, conflict: response.status === 409 };
  } catch {
    return { error: 'The review server does not answer.' };
  }
}
const read = () => request(`/__review/source?page=${encodeURIComponent(page)}`);
const put = (what, text) => request(`/__review/${what}`, {
  method: 'PUT',
  headers: { 'Content-Type': 'application/json' },
  body: JSON.stringify({ page, version: state.source.version, text }),
});

// --------------------------------------------------------------- the state

const state = {
  source: null,   // the source as the server last gave it
  shown: null,    // the `page` of the source that this document was built from
  items: [],      // the changes on the page: { change, id, marks, anchor, card }
  staged: 0,      // how many changes are staged and not committed
  current: -1,    // the index of the change that the keys act on
  busy: false,    // a request is on its way
  editing: null,  // the open text editor and the text that it opened
  waitingSince: 0, // when the file changed and the page did not yet
  failure: '',    // why the last action did nothing, when it did nothing
  down: '',       // why the server gave no source, when it did not
  stale: false,   // the file changed and the preview did not build the page again
  notices: [],    // what the page cannot show about this source
};

// ------------------------------------------------------------ small pieces

const flat = text => text.replace(/\s+/g, ' ');
// A link in text that did not change shows as its text, and a long run of it
// shows as its two ends.
function shortened(text) {
  const plain = flat(text).replace(/\[([^[\]]+)\]\((?:[^()\s]|\([^()\s]*\))*\)/g, '$1');
  return plain.length > 90 ? `${plain.slice(0, 40)} … ${plain.slice(-40)}` : plain;
}

function diffOf(change) {
  const box = make('div', 'review-diff');
  for (const part of change.parts) {
    if (part.same) {
      box.append(shortened(part.new));
      continue;
    }
    // The white space at the ends of a run stays outside its colour.
    const sides = [['del', part.old], ['ins', part.new]].filter(([, text]) => text.trim());
    if (sides.some(([, text]) => /^\s/.test(text))) box.append(' ');
    sides.forEach(([tag, text], k) => box.append(k ? ' ' : '', make(tag, '', flat(text).trim())));
    if (sides.some(([, text]) => /\s$/.test(text))) box.append(' ');
  }
  return box;
}

const placeOf = item => (item.marks[0] || item.anchor).getBoundingClientRect();

// ---------------------------------------------------------------- the notes

const wide = window.matchMedia('(min-width: 1000px)');
const gutter = make('div', 'review-gutter review-ui');
const pill = make('div', 'review-pill review-ui');

function clearPage() {
  gutter.remove();
  content.querySelectorAll('.review-anchor, .review-notes').forEach(element => element.remove());
  content.querySelectorAll('mark.review-change').forEach(mark => {
    const parent = mark.parentNode;
    mark.replaceWith(...mark.childNodes);
    parent.normalize();
  });
}

// Marks the text of each change in the page, from the last to the first.
function markChanges() {
  const front = state.items.filter(item => item.change.inFrontMatter);
  const inText = state.items.filter(item => !item.change.inFrontMatter);
  const { text, nodes } = pageText(content);
  const where = inText.length ? alignment(state.source.file, text) : null;
  for (const item of [...inText].reverse()) {
    const range = where ? locate(where, item.change.new) : [0, 0];
    item.marks = wrapRange(nodes, range, () => {
      const mark = make('mark', 'review-change');
      mark.dataset.change = item.id;
      return mark;
    });
    if (item.marks.length) item.marks[0].before(item.anchor);
    else insertAt(content, nodes, range[0], item.anchor);
  }
  if (front.length) {
    const line = make('div', 'review-notes review-front review-ui', 'Front matter ');
    line.append(...front.map(item => item.anchor));
    const rule = content.querySelector(':scope > hr');
    if (rule) rule.after(line); else content.prepend(line);
  }
  return where !== null || !inText.length;
}

function cardOf(item) {
  const card = make('div', 'review-card review-ui');
  card.dataset.change = item.id;
  const actions = make('div', 'review-actions');
  actions.append(
    button('Apply', 'review-apply', 'Stage this change (a)', () => act('apply', item)),
    button('Discard', 'review-discard', 'Put the old text back in the file (d)', () => act('discard', item)),
    button('Edit', 'review-edit', 'Write other words for this change (e)', () => edit(item)),
  );
  card.append(make('span', 'review-number', item.id), diffOf(item.change), actions);
  card.addEventListener('mouseenter', () => light(item, true));
  card.addEventListener('mouseleave', () => light(item, false));
  card.addEventListener('click', () => select(state.items.indexOf(item), 'text'));
  cards.observe(card);
  return card;
}

// Beside the text on a wide screen. On a narrow one, under the block of the
// text that the change is in.
function placeCards() {
  if (!state.items.length) return;
  if (wide.matches) {
    gutter.replaceChildren(...state.items.map(item => item.card));
    content.append(gutter);
    return layout();
  }
  for (const item of state.items) {
    const block = item.anchor.closest(`.review-front,${BLOCKS},table`) || item.anchor;
    let notes = block.nextElementSibling;
    if (block.tagName === 'LI') notes = block.querySelector(':scope > .review-notes');
    if (!notes || !notes.classList.contains('review-notes') || notes.classList.contains('review-front')) {
      notes = make('div', 'review-notes review-ui');
      const inner = block.tagName === 'LI' && block.querySelector(':scope > ul, :scope > ol');
      if (inner) inner.before(notes);
      else if (block.tagName === 'LI') block.append(notes);
      else block.after(notes);
    }
    notes.append(item.card);
  }
}

// A note is level with its text, or under the note before it.
function layout() {
  if (!gutter.isConnected) return;
  const origin = content.getBoundingClientRect().top;
  let free = 0;
  for (const item of state.items) {
    const top = Math.max(placeOf(item).top - origin - 4, free);
    item.card.style.top = `${top}px`;
    free = top + item.card.offsetHeight + 8;
  }
}
const cards = new ResizeObserver(layout);
new ResizeObserver(layout).observe(content);
wide.addEventListener('change', () => { if (state.source) render(); });

function light(item, on) {
  for (const element of [...item.marks, item.anchor, item.card]) element.classList.toggle('review-lit', on);
}

// Makes a change the current one, and brings its other half into view:
// the text when a note was chosen, the note when the text was.
function select(index, bring) {
  state.current = index;
  state.items.forEach((item, k) => {
    for (const element of [...item.marks, item.anchor, item.card]) element.classList.toggle('review-current', k === index);
  });
  const item = state.items[index];
  if (!item || !bring) return;
  if (bring === 'note') return item.card.scrollIntoView({ block: 'nearest', behavior: 'smooth' });
  const place = placeOf(item);
  if (place.top < 80 || place.bottom > window.innerHeight - 140) {
    window.scrollTo({ top: place.top + window.scrollY - window.innerHeight / 3, behavior: 'smooth' });
  }
}

function move(direction) {
  const count = state.items.length;
  if (!count) return;
  const below = state.items.findIndex(item => placeOf(item).top >= 0);
  const first = direction > 0 ? Math.max(below, 0) : (below < 0 ? count : below) - 1;
  select(state.current < 0 ? (first + count) % count : (state.current + direction + count) % count, 'text');
}

function edit(item) {
  if (state.busy || state.waitingSince) return;
  const before = state.source.file.slice(...item.change.new).trim();
  const form = make('form', 'review-editor');
  const area = make('textarea', 'review-area');
  area.value = before;
  area.rows = Math.max(2, Math.ceil(before.length / 36));
  area.setAttribute('aria-label', `The new text of change ${item.id}, as Markdown`);
  const save = make('button', 'review-button review-apply', 'Save');
  save.title = 'Write this text to the file (⌘ Enter)';
  form.append(area, save, button('Cancel', '', 'Keep the text as it is (Esc)', render));
  form.addEventListener('click', event => event.stopPropagation());
  form.addEventListener('submit', event => {
    event.preventDefault();
    if (area.value.trim() === before) render(); else act('edit', item, area.value);
  });
  area.addEventListener('keydown', event => {
    if (event.key === 'Escape') render();
    if (event.key === 'Enter' && (event.metaKey || event.ctrlKey)) form.requestSubmit();
  });
  item.card.querySelector('.review-actions').replaceWith(form);
  area.focus();
}

// ------------------------------------------------------------- the actions

// The text of the file before the last change that this page made to it, to
// put back. It is good for as long as the file is what that change made it.
function undoable() {
  const kept = JSON.parse(sessionStorage.getItem(stored('undo')) || 'null');
  return kept && kept.fileId === state.source.fileId ? kept : null;
}

// Asks the server for a replacement and takes the source that it answers
// with. A replacement of the file can be undone.
async function replace(what, text, remember = true) {
  const { file } = state.source;
  state.busy = true;
  paint();
  const result = await put(what, text);
  if (result.ok && what === 'file' && remember) {
    sessionStorage.setItem(stored('undo'), JSON.stringify({ fileId: result.ok.fileId, text: file }));
  }
  state.busy = false;
  state.failure = result.error || '';
  if (result.ok) accept(result.ok);
  else if (result.conflict && !state.editing) refresh();
  else paint();
  return Boolean(result.ok);
}

function act(kind, item, words) {
  if (state.busy || state.waitingSince || state.editing) return;
  const { staged, file } = state.source;
  // The last change takes the file as it is: no difference of white space
  // stays behind between the staged text and the file.
  if (kind === 'apply') replace('staged', state.items.length === 1 ? file : applied(staged, file, item.change));
  else if (kind === 'discard') replace('file', discarded(staged, file, item.change));
  else if (kind === 'edit') replace('file', edited(staged, file, item.change, words));
  else if (kind === 'undo') replace('file', undoable().text, false);
}

// ---------------------------------------------------------- the text editor

function editText() {
  if (state.busy || state.waitingSince || state.editing) return;
  clearPage();
  state.items = [];
  document.documentElement.classList.remove('review-wide');
  const shown = pageText(content);
  state.editing = { shown, ...openEditor(shown) };
  paint();
}

// Writes the edits of the page to the source. The page comes back with them
// as changes to review, when the preview has built it again.
async function saveText() {
  if (state.busy || state.waitingSince) return;
  const { shown, edits, lock } = state.editing;
  const made = edits();
  if (!made.length) return location.reload();
  // The editor stops the watch of the source: this is its first look since.
  const now = await read();
  if (now.error) {
    state.failure = now.error;
    return paint();
  }
  if (now.ok.fileId !== state.source.fileId) {
    state.failure = 'Nothing was saved: the Markdown file changed after this editor opened. Copy what you typed, press Cancel, and make the edits again.';
    return paint();
  }
  state.source = now.ok;
  const result = sourceEdits(state.source.file, shown.text, made);
  if (result.failed) {
    result.failed.forEach(index => made[index].element.classList.add('review-region--refused'));
    state.failure = 'The outlined text was not saved, and nothing else was: the edit takes formatting away, or leaves no word of its block. Undo it here (⌘Z) and make it in the Markdown file.';
    return paint();
  }
  if (await replace('file', result.source)) lock();
}

// Takes a source from the server. The page must be the one that was built
// from its file: when it is not, this waits for the preview to build it.
function accept(source) {
  if (source.page !== state.shown) {
    sessionStorage.setItem(stored('current'), state.current);
    return location.reload();
  }
  if (source.fileId !== state.source.fileId) {
    state.waitingSince ||= Date.now();
    if (Date.now() - state.waitingSince < BUILD_MS) return paint();
    state.stale = true;
  }
  state.editing = null;
  state.waitingSince = 0;
  state.source = source;
  render();
}

async function refresh() {
  // An open editor holds text that a new source would not match.
  if (state.busy || document.hidden || (state.editing && !state.waitingSince)) return;
  const result = await read();
  if (state.busy) return;
  const wasDown = state.down;
  state.down = result.error || '';
  if (result.error) return paint();
  const same = result.ok.version === state.source.version && result.ok.page === state.shown;
  if (!same || state.waitingSince) accept(result.ok);
  else if (wasDown) paint();
}

// Asks again soon while the page is being built, so that it shows at once.
async function watch() {
  await refresh();
  setTimeout(watch, state.waitingSince ? 400 : POLL_MS);
}

// ---------------------------------------------------------------- the page

function render() {
  if (state.editing) return;
  const { source } = state;
  clearPage();
  const found = source.staged === null ? [] : changes(source.staged, source.file);
  const committed = source.staged === null || source.head === null ? [] : changes(source.head, source.staged);
  state.staged = committed ? committed.length : 0;
  state.items = (found || []).map((change, k) => {
    const anchor = make('span', 'review-anchor review-ui');
    anchor.dataset.number = k + 1;
    return { change, id: k + 1, anchor, marks: [] };
  });
  const placed = markChanges();
  for (const item of state.items) item.card = cardOf(item);
  placeCards();
  state.notices = [
    source.staged === null && 'git does not have this file: there is nothing to compare it with.',
    source.staged !== null && !found && 'The file and its staged text are too different to compare.',
    !placed && 'The file and this page are too different: the notes are not beside their text.',
    state.stale && 'The page was not built again after the file changed. Is `site watch` running? The notes can be in the wrong place.',
  ].filter(Boolean);
  document.documentElement.classList.toggle('review-wide', wide.matches && state.items.length > 0);
  select(Math.min(state.current, state.items.length - 1));
  layout();
  paint();
}

// The pill at the corner: what is left to review, what went wrong, and the
// way into and out of the text editor.
function paint() {
  const open = state.items.length;
  const waiting = state.waitingSince > 0;
  const parts = [];
  if (open) parts.push(`${open} ${open === 1 ? 'change' : 'changes'} to review`);
  if (state.staged) parts.push(`${state.staged} staged`);
  pill.replaceChildren();
  if (state.editing) pill.append(make('div', 'review-count', 'Editing the text'));
  else if (parts.length) pill.append(make('div', 'review-count', parts.join(' · ')));
  if (state.editing && !waiting) {
    pill.append(make('div', 'review-keys', 'Words and punctuation only: no new paragraph, no formatting.'));
  } else if (open) {
    pill.append(make('div', 'review-keys', 'j k move · a apply · d discard · e edit'));
  }
  if (waiting) pill.append(make('div', 'review-wait', 'The file changed. Waiting for the preview to build the page again…'));
  for (const text of [state.failure, state.down, ...state.notices]) {
    if (text) pill.append(make('div', 'review-message', text));
  }
  const buttons = make('div', 'review-actions');
  if (state.editing && !waiting) {
    buttons.append(
      button('Save', 'review-apply', 'Write the edits to the Markdown file (⌘ Enter)', saveText),
      button('Cancel', '', 'Drop the edits', () => location.reload()),
    );
  } else if (!waiting) {
    buttons.append(button('Edit text', '', 'Edit the words of this page in place', editText));
    if (undoable()) buttons.append(button('Undo', 'review-undo', 'Put the file back as it was before the last change that this page made (u)', () => act('undo')));
  }
  if (buttons.childNodes.length) pill.append(buttons);
  document.documentElement.classList.toggle('review-busy', state.busy || waiting);
  document.documentElement.classList.toggle('review-editing', Boolean(state.editing));
}

function onKey(event) {
  if (state.editing) {
    if (event.key === 'Enter' && (event.metaKey || event.ctrlKey)) saveText();
    return;
  }
  if (event.metaKey || event.ctrlKey || event.altKey) return;
  if (event.target.closest('input,textarea,select,[contenteditable]')) return;
  const item = state.items[state.current];
  if (event.key === 'j') move(1);
  else if (event.key === 'k') move(-1);
  else if (event.key === 'a' && item) act('apply', item);
  else if (event.key === 'd' && item) act('discard', item);
  else if (event.key === 'e' && item) { event.preventDefault(); edit(item); }
  else if (event.key === 'u' && state.source && undoable()) act('undo');
}

async function start() {
  const first = await read();
  if (!first.ok) return;   // the page has no source, or the server is gone
  state.source = first.ok;
  state.shown = first.ok.page;
  const kept = sessionStorage.getItem(stored('current'));
  sessionStorage.removeItem(stored('current'));
  state.current = kept === null ? -1 : Number(kept);
  document.body.append(pill);
  content.addEventListener('mouseover', event => hover(event, true));
  content.addEventListener('mouseout', event => hover(event, false));
  content.addEventListener('click', event => {
    const item = itemAt(event);
    if (item) select(state.items.indexOf(item), 'note');
  });
  document.addEventListener('keydown', onKey);
  render();
  setTimeout(watch, POLL_MS);
}

const itemAt = event => {
  const mark = event.target.closest('mark.review-change, .review-anchor');
  return mark && state.items[Number(mark.dataset.change || mark.dataset.number) - 1];
};
function hover(event, on) {
  const item = itemAt(event);
  if (item) light(item, on);
}

if (content) start();
