// Run with: node --test build-scripts/draft-review/
import assert from 'node:assert/strict';
import { test } from 'node:test';
import { sourceEdits, walk } from './edits.mjs';

// The edit of a page that shows `shown`: in the block with the text `block`,
// `from` became `to`.
const edit = (shown, block, from, to) => {
  const start = shown.indexOf(block);
  assert.ok(start >= 0 && block.includes(from), 'the case names text that is not there');
  return { start, end: start + block.length, after: block.replace(from, to) };
};

test('sourceEdits: an edit of the page in its Markdown', async t => {
  const link = 'See [the docs](https://example.com/a_(b)) now.';
  const list = '- [Backrooms](https://example.com): This had a good\n  idea.\n- Next item.\n';
  const listShown = 'Backrooms: This had a good\nidea.\nNext item.';
  const cases = [
    { name: 'a word', source: 'A red car.\n', shown: 'A red car.', block: 'A red car.', from: 'red', to: 'blue', expected: 'A blue car.\n' },
    { name: 'a word of a link stays in the link', source: link, shown: 'See the docs now.', block: 'See the docs now.', from: 'docs', to: 'manual', expected: 'See [the manual](https://example.com/a_(b)) now.' },
    { name: 'words after a link go after the link', source: link, shown: 'See the docs now.', block: 'See the docs now.', from: 'docs now', to: 'docs right now', expected: 'See [the docs](https://example.com/a_(b)) right now.' },
    { name: 'letters added to a word in emphasis stay in the emphasis', source: 'A *big* car.', shown: 'A big car.', block: 'A big car.', from: 'big', to: 'bigger', expected: 'A *bigger* car.' },
    { name: 'words after emphasis go after it', source: '**Bold** text.', shown: 'Bold text.', block: 'Bold text.', from: 'Bold', to: 'Bold new', expected: '**Bold** new text.' },
    { name: 'a curly apostrophe of the page stays as it was typed', source: "I don't know.", shown: 'I don’t know.', block: 'I don’t know.', from: 'don’t', to: 'doesn’t', expected: "I doesn't know." },
    { name: 'a sentence at the end of a paragraph', source: 'One. Two.\n\nNext.', shown: 'One. Two.\nNext.', block: 'One. Two.', from: 'Two.', to: 'Two. Three!', expected: 'One. Two. Three!\n\nNext.' },
    { name: 'removed words', source: 'A very red car.', shown: 'A very red car.', block: 'A very red car.', from: 'very ', to: '', expected: 'A red car.' },
    { name: 'a line of a quote', source: '> first line\n> second line\n', shown: 'first line\nsecond line', block: 'first line\nsecond line', from: 'second', to: 'third', expected: '> first line\n> third line\n' },
    { name: 'a list item over two lines', source: list, shown: listShown, block: 'Backrooms: This had a good\nidea.', from: 'good', to: 'great', expected: list.replace('good', 'great') },
    { name: 'the first word of a list item', source: list, shown: listShown, block: 'Next item.', from: 'Next', to: 'The next', expected: list.replace('Next', 'The next') },
    { name: 'the first word after an opening quote', source: '"Hello there," he said.', shown: '“Hello there,” he said.', block: '“Hello there,” he said.', from: 'Hello', to: 'Well, hello', expected: '"Well, hello there," he said.' },
    { name: 'a heading', source: '## Old title\n\nText.', shown: 'Old title\nText.', block: 'Old title', from: 'Old', to: 'New', expected: '## New title\n\nText.' },
    { name: 'text with a character outside the basic plane', source: "It doesn't matter ✨ much.", shown: 'It doesn’t matter ✨ much.', block: 'It doesn’t matter ✨ much.', from: 'much', to: 'more', expected: "It doesn't matter ✨ more." },
    { name: 'after an ellipsis that Pandoc made', source: '(...) she said so.', shown: '(…) she said so.', block: '(…) she said so.', from: 'she', to: 'he', expected: '(...) he said so.' },
    { name: 'every word of a heading', source: 'Text.\n\n### Non-Fiction\n\nMore text.', shown: 'Text.\nNon-Fiction\nMore text.', block: 'Non-Fiction', from: 'Non-Fiction', to: 'Essays', expected: 'Text.\n\n### Essays\n\nMore text.' },
    { name: 'every word of a paragraph', source: 'One.\n\nTwo three.\n\nFour.', shown: 'One.\nTwo three.\nFour.', block: 'Two three.', from: 'Two three', to: 'Else', expected: 'One.\n\nElse.\n\nFour.' },
    { name: 'a word that the address of its link also has', source: 'My [VO2 max](https://example.com/VO2_max) is low.', shown: 'My VO2 max is low.', block: 'My VO2 max is low.', from: 'max is', to: 'max now is', expected: 'My [VO2 max](https://example.com/VO2_max) now is low.' },
    { name: 'a word that the front matter also has', source: '---\ntitle: This\n---\n\nThis is it.', shown: 'This is it.', block: 'This is it.', from: 'This', to: 'That', expected: '---\ntitle: This\n---\n\nThat is it.' },
    { name: 'punctuation', source: 'One, two.', shown: 'One, two.', block: 'One, two.', from: 'One,', to: 'One;', expected: 'One; two.' },
  ];
  for (const c of cases) {
    await t.test(c.name, () => {
      assert.deepEqual(sourceEdits(c.source, c.shown, [edit(c.shown, c.block, c.from, c.to)]), { source: c.expected });
    });
  }
});

test('sourceEdits: two places of a block, and two blocks', () => {
  const source = 'A red car and a [blue](https://example.com) bike.\n\nThe end.';
  const shown = 'A red car and a blue bike.\nThe end.';
  const first = { start: 0, end: 26, after: 'A green car and a blue boat.' };
  const second = { start: 27, end: 35, after: 'The very end.' };
  assert.deepEqual(sourceEdits(source, shown, [first, second]),
    { source: 'A green car and a [blue](https://example.com) boat.\n\nThe very end.' });
});

test('sourceEdits: what it refuses', async t => {
  const source = 'See [the docs](https://example.com) now.\n\nOne two three.';
  const shown = 'See the docs now.\nOne two three.';
  const cases = [
    { name: 'words that take a link away with them', edits: [edit(shown, 'See the docs now.', 'the docs now', 'everything')], expected: { failed: [0] } },
    { name: 'no edit is made when one fails', edits: [edit(shown, 'One two three.', 'two', '2'), edit(shown, 'See the docs now.', 'the docs now', 'all')], expected: { failed: [1] } },
  ];
  for (const c of cases) {
    await t.test(c.name, () => assert.deepEqual(sourceEdits(source, shown, c.edits), c.expected));
  }
});

test('walk: the Markdown of each character of the page', async t => {
  await t.test('markup is passed over', () => {
    const path = walk('a b', '*a* [b](https://example.com)');
    assert.deepEqual([[...path.from], [...path.to], path.markup], [[1, 3, 5], [2, 4, 6], [[0, 1], [2, 3], [4, 5]]]);
  });
  await t.test('other text is not', () => assert.equal(walk('a c', 'a b'), null));
});
