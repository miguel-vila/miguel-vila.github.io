// Run with: node --test build-scripts/draft-review/
import assert from 'node:assert/strict';
import { test } from 'node:test';
import { alignment, applied, changes, commonPairs, discarded, edited, locate } from './diff.mjs';

const summary = (oldText, newText) =>
  changes(oldText, newText).map(c => [oldText.slice(...c.old), newText.slice(...c.new)]);

test('changes: what is replaced by what', async t => {
  const cases = [
    { name: 'the same text', old: 'One two.', new: 'One two.', expected: [] },
    { name: 'other line breaks only', old: 'One two\nthree four.', new: 'One\ntwo three\nfour.', expected: [] },
    { name: 'a word', old: 'A bio-tech firm.', new: 'A biotech firm.', expected: [['bio-tech', 'biotech']] },
    {
      name: 'two places in one sentence are one change',
      old: 'I read others by him, and this is new.',
      new: 'I read other books by him. This one is new.',
      expected: [['others by him, and this', 'other books by him. This one']],
    },
    {
      name: 'two sentences are two changes',
      old: 'It falls short. Men require more.',
      new: 'It gives little. Men need more.',
      expected: [['falls short', 'gives little'], ['require', 'need']],
    },
    {
      name: 'a removed sentence takes the space before it',
      old: 'One. Two three. Four.',
      new: 'One. Four.',
      expected: [[' Two three.', '']],
    },
    {
      name: 'an added paragraph takes the blank line before it',
      old: 'One.\n\nThree.',
      new: 'One.\n\nTwo.\n\nThree.',
      expected: [['', '\n\nTwo.']],
    },
    {
      name: 'removed words at the start take the space after them',
      old: 'Well, one two.',
      new: 'one two.',
      expected: [['Well, ', '']],
    },
    {
      name: 'two list items are two changes',
      old: '- one apple\n- two pears\n',
      new: '- one orange\n- two plums\n',
      expected: [['apple', 'orange'], ['pears', 'plums']],
    },
    {
      name: 'two lines of the front matter are two changes',
      old: '---\ntitle: Old\ntags: a\n---\nText.',
      new: '---\ntitle: New\ntags: b\n---\nText.',
      expected: [['Old', 'New'], ['a', 'b']],
    },
  ];
  for (const c of cases) {
    await t.test(c.name, () => assert.deepEqual(summary(c.old, c.new), c.expected));
  }
});

const staged = [
  '---', 'title: A year', '---', '',
  'I stayed 3 weeks in Oaxaca, so staying appealed to me. A place being a',
  'destination did not seem enough.', '',
  '- [Backrooms](https://example.com/a_(b)): This was a good idea, but poorly',
  '  executed. I think the ingredients sounded interesting.',
  '- Second item ✨ stays.', '',
  'The end. I am still digesting it.', '',
].join('\n');
const file = [
  '---', 'title: My year', '---', '',
  'I stayed 3 weeks in Oaxaca: a place being a destination is not enough for',
  'me. So staying appealed to me.', '',
  '- [Backrooms](https://example.com/a_(b)): This had a good idea, but the movie',
  '  does not use it.',
  '- Second item ✨ stays.', '', 'A new paragraph.', '',
  'The end.', '',
].join('\n');

test('every change applied in turn leaves no change', () => {
  let text = staged;
  for (let left = changes(text, file); left.length; left = changes(text, file)) {
    text = applied(text, file, left[0]);
  }
  assert.deepEqual(changes(text, file), []);
  assert.notEqual(text, staged);
});

test('every change discarded in turn leaves no change', () => {
  let text = file;
  for (let left = changes(staged, text); left.length; left = changes(staged, text)) {
    text = discarded(staged, text, left[left.length - 1]);
  }
  assert.deepEqual(changes(staged, text), []);
});

test('a change applied alone leaves the other changes as they were', () => {
  const before = summary(staged, file);
  const text = applied(staged, file, changes(staged, file)[1]);
  assert.deepEqual(summary(text, file), [before[0], ...before.slice(2)]);
});

test('changes: the front matter is marked', () => {
  assert.deepEqual(changes(staged, file).map(c => c.inFrontMatter), [true, false, false, false, false, false]);
});

test('edited: other words in the place of a change', async t => {
  const cases = [
    { name: 'of a replacement', old: 'A red car.', new: 'A blue car.', words: ' green ', expected: 'A green car.' },
    { name: 'of a removal', old: 'One. Two. Three.', new: 'One. Three.', words: 'Zwei.', expected: 'One. Zwei. Three.' },
    { name: 'no words removes the new text', old: 'A car.', new: 'A red car.', words: '', expected: 'A car.' },
  ];
  for (const c of cases) {
    await t.test(c.name, () => {
      const [change] = changes(c.old, c.new);
      assert.equal(edited(c.old, c.new, change, c.words), c.expected);
    });
  }
});

test('commonPairs', async t => {
  const cases = [
    { name: 'nothing in common', a: 'ab', b: 'cd', expected: [] },
    { name: 'an item removed', a: 'abc', b: 'ac', expected: [[0, 0], [2, 1]] },
    { name: 'items added', a: 'ac', b: 'xabcy', expected: [[0, 1], [1, 3]] },
    { name: 'an empty list', a: '', b: 'abc', expected: [] },
  ];
  for (const c of cases) {
    await t.test(c.name, () => assert.deepEqual(commonPairs([...c.a], [...c.b]), c.expected));
  }
  await t.test('lists that are too different', () => {
    const a = Array.from({ length: 3000 }, (_, i) => `a${i}`);
    const b = Array.from({ length: 3000 }, (_, i) => `b${i}`);
    assert.equal(commonPairs(a, b), null);
  });
});

test('locate: where the page shows a range of the source', async t => {
  const source = 'See <img alt="the law"> [Zeus\'s law](https://example.com/law) and the rule.';
  const page = 'See Zeus’s law and the rule.';
  const found = alignment(source, page);
  const cases = [
    { name: 'the text of a link', part: "Zeus's law", expected: 'Zeus’s law' },
    { name: 'words after markup', part: 'the rule', expected: 'the rule' },
    { name: 'what the page does not show is a point after the word before', part: 'https://example.com/law', expected: '' },
  ];
  for (const c of cases) {
    await t.test(c.name, () => {
      const start = source.indexOf(c.part);
      const [from, to] = locate(found, [start, start + c.part.length]);
      assert.equal(page.slice(from, to), c.expected);
    });
  }
  await t.test('the point is after the text of the link', () => {
    const start = source.indexOf('https');
    assert.deepEqual(locate(found, [start, start + 5]), [page.indexOf(' and'), page.indexOf(' and')]);
  });
});
