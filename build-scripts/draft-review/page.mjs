// The text of a page as its Markdown source gave it, and the DOM pieces that
// the review and the text editor share.

// An element whose text is a paragraph of its own.
export const BLOCKS = 'p,li,h1,h2,h3,h4,h5,h6,pre,td,th,dt,dd,figcaption,blockquote';
// Text in the content that does not come from the body of the source.
export const NOT_SOURCE = '.info,.ai-disclosure,.review-ui,.gallery__controls,.race__label,.race__clock,button,script,style,template';

// The text that `content` shows, and the text nodes that hold it, each with
// the offset of its text and the block that it is in. Two blocks never share
// a word: a line break stands between them even when the page has no white
// space there.
export function pageText(content) {
  const nodes = [];
  let text = '';
  let block = null;
  const walker = document.createTreeWalker(content, NodeFilter.SHOW_TEXT);
  for (let node = walker.nextNode(); node; node = walker.nextNode()) {
    const parent = node.parentElement;
    if (parent.closest(NOT_SOURCE)) continue;
    const owner = parent.closest(BLOCKS);
    if (owner !== block && text) text += '\n';
    block = owner;
    nodes.push({ node, start: text.length, block });
    text += node.data;
  }
  return { text, nodes };
}

// The two functions below change text nodes at and after an offset only, so
// that `nodes` stays right for every offset before it: call them from the end
// of the page to its start.

// Wraps the text of a range in elements that `wrapper` makes, one for each
// text node that the range is in.
export function wrapRange(nodes, [start, end], wrapper) {
  const made = [];
  for (let k = nodes.length - 1; k >= 0; k--) {
    const { node, start: at } = nodes[k];
    if (at >= end) continue;
    if (at + node.length <= start) break;
    const to = Math.min(end - at, node.length), from = Math.max(start - at, 0);
    if (to < node.length) node.splitText(to);
    const piece = from > 0 ? node.splitText(from) : node;
    const wrap = wrapper();
    piece.replaceWith(wrap);
    wrap.append(piece);
    made.unshift(wrap);
  }
  return made;
}

// Puts an element at an offset of the text, after the text before it.
export function insertAt(content, nodes, offset, element) {
  const k = nodes.findLastIndex(n => n.start < offset);
  if (k < 0) return content.prepend(element);
  const { node, start } = nodes[k];
  const local = Math.min(offset - start, node.length);
  if (local === node.length) node.after(element);
  else node.splitText(local).before(element);
}

export function make(tag, className, text) {
  const element = document.createElement(tag);
  element.className = className;
  if (text !== undefined) element.textContent = text;
  return element;
}

export function button(label, className, title, onClick) {
  const element = make('button', `review-button ${className}`, label);
  element.type = 'button';
  element.title = title;
  element.addEventListener('click', event => { event.stopPropagation(); onClick(); });
  return element;
}
