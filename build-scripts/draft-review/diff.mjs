// The changes between two versions of a Markdown text, and the place of a
// change in the page that the text renders to. No DOM and no network.
//
// A range is [start, end) in UTF-16 code units, as String.prototype.slice
// counts them. White space is never a change: two texts that differ only in
// their line breaks have no change between them.

const TOKEN = /[\p{L}\p{N}]+(?:['’-][\p{L}\p{N}]+)*|[^\s\p{L}\p{N}]/gu;
const IS_WORD = /^[\p{L}\p{N}]/u;
// The end of a sentence, of a paragraph, of a list item or of a heading.
const BOUNDARY = /[.!?]["”’)\]*_]*\s|\n\s*\n|\n\s*(?:[-*+]|\d+[.)]|#+)\s/;
const FRONT_MATTER = /^---\r?\n[\s\S]*?\r?\n---\r?\n/;
// What a page never shows as text: scripts, styles, comments, tags and the
// addresses of links.
const NOT_TEXT = /<script[\s\S]*?<\/script>|<style[\s\S]*?<\/style>|<!--[\s\S]*?-->|<\/?[a-zA-Z][^<>]*>|\]\((?:[^()\s]|\([^()\s]*\))*(?:\s+"[^"]*")?\)/g;
// Past this many unequal items two lists are not compared: the search keeps
// a table that grows with the square of that number.
const MAX_EDITS = 4000;

// The words and the punctuation marks of a text, each with its range.
export function tokens(text) {
  return [...text.matchAll(TOKEN)].map(m => ({ text: m[0], start: m.index, end: m.index + m[0].length }));
}

// The pairs [i, j] of a longest common subsequence of a and b, in order, or
// null when a and b differ in more than MAX_EDITS items. (Myers, 1986.)
export function commonPairs(a, b) {
  let head = 0;
  while (head < a.length && head < b.length && a[head] === b[head]) head++;
  let tail = 0;
  while (tail < a.length - head && tail < b.length - head
    && a[a.length - 1 - tail] === b[b.length - 1 - tail]) tail++;
  const middle = middlePairs(a.slice(head, a.length - tail), b.slice(head, b.length - tail));
  if (!middle) return null;
  const pairs = [];
  for (let k = 0; k < head; k++) pairs.push([k, k]);
  for (const [i, j] of middle) pairs.push([i + head, j + head]);
  for (let k = tail; k > 0; k--) pairs.push([a.length - k, b.length - k]);
  return pairs;
}

function middlePairs(a, b) {
  const n = a.length, m = b.length;
  const max = Math.min(n + m, MAX_EDITS);
  const zero = max + 1;
  // furthest[zero + k] is the furthest x reached on the diagonal k = x - y.
  const furthest = new Int32Array(2 * max + 3);
  // before[d] holds furthest as it was before round d, for the diagonals
  // -(d - 1), -(d - 3), ..., d - 1 that the round reads.
  const before = [];
  const snapshot = d => {
    const kept = new Int32Array(d + 1);
    for (let k = -(d - 1), at = 0; k <= d - 1; k += 2, at++) kept[at] = furthest[zero + k];
    return kept;
  };
  const down = (row, d, k) => k === -d || (k !== d && row(k - 1) < row(k + 1));
  for (let d = 0; d <= max; d++) {
    before.push(snapshot(d));
    for (let k = -d; k <= d; k += 2) {
      const live = at => furthest[zero + at];
      let x = down(live, d, k) ? live(k + 1) : live(k - 1) + 1;
      let y = x - k;
      while (x < n && y < m && a[x] === b[y]) { x++; y++; }
      furthest[zero + k] = x;
      if (x >= n && y >= m) return walkBack(before, d, n, m, down);
    }
  }
  return null;
}

function walkBack(before, rounds, n, m, down) {
  const pairs = [];
  let x = n, y = m;
  for (let d = rounds; d > 0; d--) {
    const kept = at => before[d][(at + d - 1) / 2];
    const k = x - y;
    const from = down(kept, d, k) ? k + 1 : k - 1;
    const fromX = kept(from), fromY = fromX - from;
    while (x > fromX && y > fromY) pairs.push([--x, --y]);
    x = fromX;
    y = fromY;
  }
  while (x > 0 && y > 0) pairs.push([--x, --y]);
  return pairs.reverse();
}

// The range of the tokens [from, to) of a list, or the point where they
// would be when the list has none of them.
function rangeOf(list, from, to, length) {
  if (to > from) return [list[from].start, list[to - 1].end];
  const at = from > 0 ? list[from - 1].end : list.length ? list[0].start : length;
  return [at, at];
}

// A side that loses all its tokens also loses the white space before them
// (after them at the start of the text), so that no double space stays.
function withSpace(list, from, to, length) {
  const [start, end] = rangeOf(list, from, to, length);
  if (from > 0) return [list[from - 1].end, end];
  return [start, to < list.length ? list[to].start : length];
}

const wordsBetween = (list, from, to) => list.slice(from, to).filter(t => IS_WORD.test(t.text)).length;

export const frontMatterEnd = text => (FRONT_MATTER.exec(text) || [''])[0].length;

// The runs of tokens that differ between two lists of tokens: the tokens
// [a0, a1) of the first list became the tokens [b0, b1) of the second.
function differingRuns(a, b, pairs) {
  const runs = [];
  let i = 0, j = 0;
  for (const [pi, pj] of [...pairs, [a.length, b.length]]) {
    if (pi > i || pj > j) runs.push({ a0: i, a1: pi, b0: j, b1: pj });
    i = pi + 1;
    j = pj + 1;
  }
  return runs;
}

// The range that a run replaces in the old text, and the range that replaces
// it in the new text.
function rangesOf(run, a, b, oldText, newText) {
  const oneSided = run.a0 === run.a1 || run.b0 === run.b1;
  const range = (list, from, to, length) =>
    (oneSided && to > from ? withSpace : rangeOf)(list, from, to, length);
  return { old: range(a, run.a0, run.a1, oldText.length), new: range(b, run.b0, run.b1, newText.length) };
}

// Every place where newText has other tokens than oldText: the range that is
// replaced in the old text (`old`) and the range that replaces it in the new
// text (`new`). null when the texts are too different to compare.
export function replacements(oldText, newText) {
  const a = tokens(oldText), b = tokens(newText);
  const pairs = commonPairs(a.map(t => t.text), b.map(t => t.text));
  return pairs && differingRuns(a, b, pairs).map(run => rangesOf(run, a, b, oldText, newText));
}

// The changes that turn oldText into newText, one for each sentence that
// changed, or null when the texts are too different to compare.
//
// A change has the range that it replaces in the old text (`old`), the range
// that replaces it in the new text (`new`), and `parts`: the runs of text in
// it, each one the same in both texts or different.
export function changes(oldText, newText) {
  const a = tokens(oldText), b = tokens(newText);
  const pairs = commonPairs(a.map(t => t.text), b.map(t => t.text));
  if (!pairs) return null;

  const meta = frontMatterEnd(newText);
  // Whether a sentence ends in the new text between the token before `from`
  // and the token `to`. A line of the front matter is a sentence.
  const sentenceEnds = (from, to) => {
    const gap = newText.slice(from > 0 ? b[from - 1].end : 0, to < b.length ? b[to].start : newText.length);
    return BOUNDARY.test(gap) || (from > 0 && b[from - 1].end < meta && gap.includes('\n'));
  };
  const different = piece => ({ same: false, old: oldText.slice(...piece.old), new: newText.slice(...piece.new) });

  const found = [];
  let before = null;
  for (const next of differingRuns(a, b, pairs)) {
    let run = next;
    const sameSentence = before && !sentenceEnds(before.b1, run.b0);
    // One word or less between two runs of a sentence reads better as part of them.
    if (sameSentence && wordsBetween(b, before.b1, run.b0) <= 1) {
      run = { a0: before.a0, a1: run.a1, b0: before.b0, b1: run.b1 };
      found[found.length - 1].parts.pop();
    }
    const piece = rangesOf(run, a, b, oldText, newText);
    const last = found[found.length - 1];
    if (!sameSentence) {
      found.push({ old: piece.old, new: piece.new, parts: [different(piece)] });
    } else {
      if (run === next) {
        last.parts.push({ same: true, old: oldText.slice(last.old[1], piece.old[0]), new: newText.slice(last.new[1], piece.new[0]) });
      }
      last.parts.push(different(piece));
      last.old = [Math.min(last.old[0], piece.old[0]), piece.old[1]];
      last.new = [Math.min(last.new[0], piece.new[0]), piece.new[1]];
    }
    before = run;
  }
  return found.map(c => ({ ...c, inFrontMatter: c.new[0] < meta }));
}

export const replaceRange = (text, [start, end], by) => text.slice(0, start) + by + text.slice(end);

// The staged text with one change of the file in it.
export const applied = (staged, file, change) => replaceRange(staged, change.old, file.slice(...change.new));

// The file with one of its changes taken back.
export const discarded = (staged, file, change) => replaceRange(file, change.new, staged.slice(...change.old));

// The file with other words as the new text of one of its changes.
export function edited(staged, file, change, words) {
  const was = file.slice(...change.new) || staged.slice(...change.old);
  const text = words.trim();
  return replaceRange(file, change.new, text ? /^\s*/.exec(was)[0] + text : '');
}

// The words of a text, for the comparison of a source with its page. Pandoc
// makes a typewriter apostrophe curly: both are one apostrophe here.
// `hidden` holds ranges of the text, in order, whose words do not count.
function words(text, hidden = []) {
  let next = 0;
  const shown = t => {
    while (next < hidden.length && hidden[next][1] <= t.start) next++;
    return next === hidden.length || t.start < hidden[next][0];
  };
  return tokens(text)
    .filter(t => IS_WORD.test(t.text) && shown(t))
    .map(t => ({ ...t, text: t.text.replaceAll('’', "'") }));
}

// Which word of the page each word of its source is, or null when the two
// are too different to compare. `page` is the text that the page shows.
export function alignment(source, page) {
  // The front matter is not in the body of the page.
  const meta = frontMatterEnd(source);
  const hidden = [[0, meta], ...[...source.matchAll(NOT_TEXT)]
    .filter(m => m.index >= meta)
    .map(m => [m.index, m.index + m[0].length])];
  const inSource = words(source, hidden), inPage = words(page);
  const pairs = commonPairs(inSource.map(w => w.text), inPage.map(w => w.text));
  if (!pairs) return null;
  const toPage = new Int32Array(inSource.length).fill(-1);
  for (const [i, j] of pairs) toPage[i] = j;
  return { inSource, inPage, toPage };
}

// The range in the text of the page that shows a range of the source. When
// the page shows none of it, the point after the last word before it.
export function locate({ inSource, inPage, toPage }, [start, end]) {
  let first = -1, last = -1, before = -1;
  for (let i = 0; i < inSource.length && inSource[i].start < end; i++) {
    if (toPage[i] < 0) continue;
    if (inSource[i].start < start) before = toPage[i];
    else { if (first < 0) first = toPage[i]; last = toPage[i]; }
  }
  if (first >= 0) return [inPage[first].start, inPage[last].end];
  const at = before >= 0 ? inPage[before].end : 0;
  return [at, at];
}
