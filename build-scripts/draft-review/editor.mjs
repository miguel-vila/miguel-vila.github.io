// Makes the text of a page editable in place: the words and the punctuation
// of each block. No new blocks, no formatting.
import { NOT_SOURCE } from './page.mjs';

function textNodesOf(element) {
  const nodes = [];
  const walker = document.createTreeWalker(element, NodeFilter.SHOW_TEXT);
  for (let node = walker.nextNode(); node; node = walker.nextNode()) {
    if (!node.parentElement.closest(NOT_SOURCE)) nodes.push(node);
  }
  return nodes;
}
const textOf = element => textNodesOf(element).map(node => node.data).join('');

// A browser shows every line break of text that is plain-text editable. The
// line breaks inside a block are those of its Markdown, and a page does not
// show them: they become spaces.
function joinLines(element) {
  for (const node of textNodesOf(element)) {
    const joined = node.data.replace(/\s*\n\s*/g, ' ');
    if (joined !== node.data) node.data = joined;
  }
}

const childOf = (block, node) => {
  let child = node;
  while (child.parentNode !== block) child = child.parentNode;
  return child;
};

// The runs of text of the page that can be edited: the text of a block, or
// the part of it before or after a block inside it. Code is left out.
function regionsOf({ nodes }) {
  const regions = [];
  for (let first = 0; first < nodes.length;) {
    const { block } = nodes[first];
    let last = first;
    while (last + 1 < nodes.length && nodes[last + 1].block === block) last++;
    // The white space around a block inside this one, such as a list in a
    // list item, is text of this block: a region does not reach over it.
    let from = first, to = last;
    while (from < to && !nodes[from].node.data.trim()) from++;
    while (to > from && !nodes[to].node.data.trim()) to--;
    if (block && !block.closest('pre') && nodes[from].node.data.trim()) {
      const range = document.createRange();
      range.setStartBefore(childOf(block, nodes[from].node));
      range.setEndAfter(childOf(block, nodes[to].node));
      regions.push({ range, start: nodes[from].start, end: nodes[to].start + nodes[to].node.length });
    }
    first = last + 1;
  }
  return regions;
}

function insertPlainText(event) {
  event.preventDefault();
  const text = (event.clipboardData || event.dataTransfer).getData('text/plain').replace(/\s+/g, ' ');
  document.execCommand('insertText', false, text);
}

// Opens the text that `pageText` read for editing. Gives `edits()`: for each
// block that changed, the range of the text that it had and the text that it
// has now, with its element. And `lock()`, which ends the editing.
export function openEditor(shown) {
  const open = [];
  for (const { range, start, end } of regionsOf(shown)) {
    const element = document.createElement('span');
    element.className = 'review-region';
    range.surroundContents(element);
    // A block whose text is not what was read is left as it is.
    if (textOf(element) !== shown.text.slice(start, end)) continue;
    joinLines(element);
    const opened = textOf(element);
    try {
      element.contentEditable = 'plaintext-only';
    } catch {
      element.contentEditable = 'true';
    }
    element.spellcheck = true;
    element.addEventListener('keydown', event => { if (event.key === 'Enter') event.preventDefault(); });
    element.addEventListener('paste', insertPlainText);
    element.addEventListener('drop', event => event.preventDefault());
    element.addEventListener('input', () => {
      element.classList.remove('review-region--refused');
      element.classList.toggle('review-region--changed', textOf(element) !== opened);
    });
    open.push({ element, start, end, opened });
  }
  return {
    edits: () => open
      .map(({ element, start, end }) => ({ element, start, end, after: textOf(element) }))
      .filter((edit, k) => edit.after !== open[k].opened),
    lock: () => open.forEach(({ element }) => { element.contentEditable = 'false'; }),
  };
}
