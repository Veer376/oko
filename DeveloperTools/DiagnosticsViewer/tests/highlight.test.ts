import { test } from 'node:test';
import assert from 'node:assert/strict';
import { tokenizeJavaScript } from '../src/highlight.ts';

test('JavaScript highlighting preserves code and recognizes tokens after identifiers and whitespace', () => {
  const source = 'const x = 42;\nawait cua.getApp("ChatGPT"); // note';
  const tokens = tokenizeJavaScript(source);
  assert.equal(tokens.map(t=>t.token).join(''), source);
  assert.deepEqual(tokens.filter(t=>t.kind==='keyword').map(t=>t.token),['const','await']);
  assert.deepEqual(tokens.filter(t=>t.kind==='number').map(t=>t.token),['42']);
  assert.deepEqual(tokens.filter(t=>t.kind==='string').map(t=>t.token),['"ChatGPT"']);
  assert.deepEqual(tokens.filter(t=>t.kind==='comment').map(t=>t.token),['// note']);
});

test('JavaScript highlighting does not evaluate, omit, or merge arbitrary content', () => {
  const source = 'await run(`template ${value}`);\n/* comment */\nconst n=0;';
  const tokens = tokenizeJavaScript(source);
  assert.equal(tokens.map(t=>t.token).join(''), source);
  assert.equal(tokens.find(t=>t.token.startsWith('`'))?.kind,'string');
  assert.equal(tokens.find(t=>t.token.startsWith('/*'))?.kind,'comment');
});
