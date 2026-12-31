// The edit of a Markdown source that an edit of the text of its page asks
// for. No DOM and no network.
//
// The page shows the words of the source without its markup. An edit of the
// page is placed in the source by reading both along each other between two
// words that the page and the source share. Where the two do not agree, or
// where the edit would take markup away, the edit is refused: nothing here
// guesses.
import { alignment, replaceRange, replacements } from './diff.mjs';

const SPACE = /\s/;
const WORD_CHAR = /[\p{L}\p{N}]/u;
// How far before a word the text of its block can start in the source.
const REACH = 400;

// Markdown that shows nothing by itself, at the place where it starts.
const MARKUP = new RegExp([
  /!?\[/,                                             // a link or an image opens
  /\]\((?:[^()\s]|\([^()\s]*\))*(?:\s+"[^"]*")?\)/,   // a link closes, with its address
  /\]\[[^\]\n]*\]|\]/,                                // a reference link closes
  /\{[^{}\n]*\}/,                                     // attributes
  /\*+|_+|~~|`+/,                                     // emphasis and code
  /<!--[\s\S]*?-->|<\/?[a-zA-Z][^<>]*>/,              // HTML
  /(?<=\n[ \t]*)(?:>[ \t]?|[-*+][ \t]+|\d+[.)][ \t]+|#+[ \t]+)/, // a quote line, a list item or a heading starts
  /\\(?=\n)/,                                         // a hard line break
].map(pattern => pattern.source).join('|'), 'y');

// The first character of inline markup that can close: a link, emphasis,
// code, attributes. Not HTML: text added before `</p>` belongs before it.
const CLOSES_INLINE = /[\]*_~`{]/;

// What Pandoc writes for typewriter punctuation.
const TYPED = { '’': ["'"], '‘': ["'"], '“': ['"'], '”': ['"'], '…': ['...'], '–': ['--'], '—': ['---'] };

// How many characters of the Markdown at `at` a character of the page shows.
function shownBy(character, markdown, at) {
  if (markdown[at] === character) return 1;
  if (markdown[at] === '\\' && markdown[at + 1] === character) return 2;
  const typed = (TYPED[character] || []).find(text => markdown.startsWith(text, at));
  return typed ? typed.length : 0;
}

// Reads `shown`, text that a page shows, along the Markdown that it comes
// from, from the offset `start` of the Markdown.
//
// Gives, for each character of `shown`, where its Markdown starts (`from`) and
// ends (`to`), the ranges of Markdown that show nothing (`markup`) and where
// the reading ended (`end`). null when the two do not agree.
export function walk(shown, markdown, start = 0) {
  const from = new Int32Array(shown.length), to = new Int32Array(shown.length);
  const markup = [];
  let at = start;
  const pass = length => { markup.push([at, at + length]); at += length; };
  const markupAt = () => {
    MARKUP.lastIndex = at;
    const found = MARKUP.exec(markdown);
    return found ? found[0].length : 0;
  };
  const spaceAt = () => {
    let end = at;
    while (end < markdown.length && SPACE.test(markdown[end])) end++;
    return end - at;
  };
  for (let k = 0; k < shown.length;) {
    if (SPACE.test(shown[k])) {
      // A run of white space of the page is a run of white space of the
      // Markdown, or nothing: an element can end a line by itself.
      if (!spaceAt() && markupAt()) { pass(markupAt()); continue; }
      from[k] = at;
      at += spaceAt();
      to[k++] = at;
      while (k < shown.length && SPACE.test(shown[k])) { from[k] = at; to[k++] = at; }
      continue;
    }
    const length = shownBy(shown[k], markdown, at);
    if (length) {
      from[k] = at;
      at += length;
      to[k++] = at;
    } else if (markupAt()) pass(markupAt());
    else if (spaceAt()) pass(spaceAt());
    else return null;
  }
  return { from, to, markup, end: at };
}

// A replacement without the characters that its two sides start and end
// with: a word that gets a letter is an added letter.
function trimmed({ old, new: fresh }, before, after) {
  const was = before.slice(...old), now = after.slice(...fresh).replaceAll('\u00A0', ' ');
  let head = 0, tail = 0;
  if (was && now) {
    while (head < was.length && head < now.length && was[head] === now[head]) head++;
    while (tail < was.length - head && tail < now.length - head
      && was[was.length - 1 - tail] === now[now.length - 1 - tail]) tail++;
  }
  return { start: old[0] + head, end: old[1] - tail, text: now.slice(head, now.length - tail) };
}

// Reads `piece` along the source from the nearest offset at or before `last`
// that `accepts` the reading, no further back than `first`.
function readFrom(piece, source, last, first, accepts) {
  for (let at = last; at >= first; at--) {
    const path = walk(piece, source, at);
    if (path && accepts(path)) return path;
  }
  return null;
}

// The replacement in the source for a replacement in the text of the page:
// `text` in the place of the range [start, end) of `shown`, inside the range
// `block` of it. `anchors` are the words that the page and the source share.
function inSource(source, shown, anchors, block, { start, end, text }) {
  const inside = anchors.filter(a => a.shown.start >= block.start && a.shown.end <= block.end);
  const left = inside.findLast(a => a.shown.end <= start);
  const right = inside.find(a => a.shown.start >= end);
  const origin = left ? left.shown.start : block.start;
  const piece = shown.slice(origin, right ? right.shown.end : block.end);
  let path = null;
  if (left) {
    path = walk(piece, source, left.source.start);
    if (path && right && path.end !== right.source.end) path = null;
  } else if (right) {
    // The text before the first shared word starts somewhere before that word.
    const first = Math.max(0, right.source.start - REACH);
    path = readFrom(piece, source, right.source.start, first, read => read.end === right.source.end);
  } else if (inside.length) {
    // Every shared word of the block is in the replacement: the block is read
    // as a whole, through the place of one of them.
    const [word] = inside;
    const first = Math.max(0, word.source.start - REACH);
    path = readFrom(piece, source, word.source.start, first, read => read.from[word.shown.start - origin] === word.source.start);
  } else {
    // The block shares no word with the source: it is between the shared
    // words around it.
    const before = anchors.findLast(a => a.shown.end <= block.start);
    const after = anchors.find(a => a.shown.start >= block.end);
    const last = after ? after.source.start : source.length;
    path = readFrom(piece, source, last, before ? before.source.end : 0, read => read.end <= last && read.end > read.from[0]);
  }
  if (!path) return null;

  const a = start - origin, b = end - origin;
  if (b > a) {
    const range = [path.from[a], path.to[b - 1]];
    const takesMarkup = path.markup.some(([from, to]) => from >= range[0] && to <= range[1]);
    return takesMarkup ? null : { start: range[0], end: range[1], text };
  }
  // Added text goes after the text before it. Letters added to the end of a
  // word stay with the word, inside its markup. Other text goes after the
  // inline markup that closes there: after a link, not into it.
  if (a === 0) return { start: path.from[0] ?? path.end, end: path.from[0] ?? path.end, text };
  const continuesWord = WORD_CHAR.test(piece[a - 1]) && WORD_CHAR.test(text[0] || '');
  let at = path.to[a - 1];
  for (const [from, to] of continuesWord ? [] : path.markup) {
    if (from === at && CLOSES_INLINE.test(source[from])) at = to;
  }
  return { start: at, end: at, text };
}

const unpaired = aligned => aligned.inPage.length - aligned.toPage.filter(inPage => inPage >= 0).length;

// The source after the edits of the page: each edit gives the range of the
// text of the page that a block had (`start`, `end`) and the text that the
// block has now (`after`).
//
// Gives { source } with the new source, or { failed } with the indexes of the
// edits that cannot be placed in the source. No edit is made when one fails.
export function sourceEdits(source, shown, edits) {
  const everyEdit = edits.map((_, index) => index);
  const aligned = alignment(source, shown);
  if (!aligned) return { failed: everyEdit };
  const anchors = [];
  aligned.toPage.forEach((inPage, inSourceIndex) => {
    if (inPage >= 0) anchors.push({ shown: aligned.inPage[inPage], source: aligned.inSource[inSourceIndex] });
  });

  const placed = [], failed = [];
  edits.forEach((edit, index) => {
    const before = shown.slice(edit.start, edit.end);
    const pieces = replacements(before, edit.after);
    const found = pieces && pieces
      .map(piece => trimmed(piece, before, edit.after))
      .map(piece => inSource(source, shown, anchors, edit, { ...piece, start: piece.start + edit.start, end: piece.end + edit.start }));
    if (!found || found.includes(null)) failed.push(index);
    else placed.push(...found);
  });
  if (failed.length) return { failed };

  placed.sort((x, y) => y.start - x.start);
  const overlap = placed.some((piece, k) => k > 0 && piece.end > placed[k - 1].start);
  if (overlap) return { failed: everyEdit };
  const edited = placed.reduce((text, piece) => replaceRange(text, [piece.start, piece.end], piece.text), source);

  // The page that the edits ask for must find its words in the new source as
  // well as the page did in the old one.
  const asked = [...edits].sort((x, y) => y.start - x.start)
    .reduce((text, edit) => replaceRange(text, [edit.start, edit.end], edit.after), shown);
  const realigned = alignment(edited, asked);
  if (!realigned || unpaired(realigned) > unpaired(aligned)) return { failed: everyEdit };
  return { source: edited };
}
