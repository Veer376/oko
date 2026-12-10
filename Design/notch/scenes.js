// Every state the product can be in, and what each surface shows in it.
// The list mirrors the app: AgentActivityPhase, the notch's cues and requests
// (IslandCore), and the conversation panel's own states. Content is sample
// data; the structure is the contract.
//
// A scene is: which expression the eyes wear, what the notch shows compact
// (mode, glyph, cue), what its thread holds when expanded (blocks), what its
// composer's primary button means, and what the panel shows.
//
// Both surfaces show the whole conversation, not just the current turn: what
// you say next often depends on what it said last, so that stays on screen.

export const EARLIER = 'What is taking up space in Downloads?';
export const EARLIER_ANSWER = '<p>Mostly installers and screenshots: <strong>3.1 GB</strong> of old <code>.dmg</code> files and 214 screenshots. The rest is small.</p>';
export const REQUEST = 'Tidy up my Downloads folder and tell me what you moved.';
export const FOLLOW_UP = 'Leave the screenshots where they are.';
export const ANSWER = '<p>Done. I moved <strong>14 files</strong> into three folders:</p><ul><li>Images: 6</li><li>Invoices: 5</li><li>Installers: 3</li></ul><p>Two looked unfinished, so I left them where they were: <code>draft-v3.key</code> and <code>notes.txt</code>. Nothing was deleted.</p>';
export const PARTIAL = '<p>I moved <strong>6 images</strong> into Images and was starting on the invoices when you stopped me. Nothing else has been touched.</p>';

// Explicit user attachments. Context captured for the agent is not a row item.
export const EXAMPLE_ATTACHMENTS = [
  { id: 'screenshot', kind: 'screenshot', name: 'Screenshot.png', previewImage: new URL('./fixtures/screenshot.svg', import.meta.url).href, previewDescription: 'Sample Xcode window showing a build error.' },
  { id: 'image', kind: 'image', name: 'reference.png', previewImage: new URL('./fixtures/reference.svg', import.meta.url).href, previewDescription: 'Sample interface reference showing two window layouts.' },
  { id: 'file', kind: 'file', name: 'build.log', previewText: "Build target OkoDemo\nCompile StatusView.swift\n\nStatusView.swift:5:14\nerror: Cannot find 'status' in scope\n\n    Text(status)\n         ^~~~~~\n\nBuild failed — 1 error" },
];

// The running tool picks how the eyes work, here as in the app. Keys are the rig's gestures.
export const TOOLS = {
  read: ['file', 'Reading', 'Downloads · 214 items'],
  search: ['search', 'Searching', 'installers older than 30 days'],
  type: ['terminal', 'Running', 'ls -la ~/Downloads'],
  compare: ['file', 'Comparing', 'invoice-0412.pdf · invoice-0412 (1).pdf'],
  point: ['pointer', 'Using Finder', 'Move 14 items'],
  write: ['file', 'Writing', 'Tidy-up notes.md'],
  run: ['terminal', 'Running', 'mv *.dmg Installers/'],
  think: ['tool', 'Thinking', ''],
};

const ACCESS = { title: 'Downloads', detail: 'Oko wants to move 14 files into three folders.', reason: 'You asked it to tidy this folder.', resource: 'Folder · ~/Downloads · read and write', command: 'mv ~/Downloads/*.dmg ~/Downloads/Installers/', pending: 2 };
// One open or clipboard read, named the way the person would say it. Nothing here is a command.
const CLIPBOARD = { ask: 'Read your clipboard?', detail: 'Oko will see the text or files you last copied.', durations: 'once' };
const SITE = { ask: 'Open youtube.com?', detail: 'In your browser.', address: 'https://www.youtube.com/watch?v=2u0mJ4Jy3WM', durations: 'once' };
const QUESTION = { title: 'Where should the installers go?', options: [['A new Installers folder', 'Inside Downloads'], ['Applications', 'With the apps they install'], ['The Trash', 'They can be downloaded again']], text: 'Somewhere else' };
const done = [['file', 'Read Downloads', '214 items'], ['terminal', 'Listed by kind', 'ls -la ~/Downloads']];
const worked = ['activity', { state: 'worked', time: '12s', rows: [...done, ['pointer', 'Moved 14 items', 'Finder']] }];

/// The conversation so far. Every state after a first request begins with it.
const past = [['say', EARLIER], ['answer', EARLIER_ANSWER, ['copy', 'speak']]];
const turn = [...past, ['say', REQUEST]];
const insertionRequest = ['say', 'Put a short recap into my open note.'];
const insertionDraft = 'Grouped 14 downloads into Images, Invoices, and Installers. Left two unfinished files where they were.';
const noteIcon = new URL('./fixtures/note-app.svg', import.meta.url).href;

function insertion(label, eyes, cue, status, note, act) {
  const blocks = [insertionRequest, ['draft', { text: insertionDraft, status, tone: cue.tone, icon: cue.tone === 'info' ? 'check' : cue.icon }]];
  return { group: 'insert', label, eyes, act, note, island: { mode: 'cue', cue, blocks }, panel: { blocks } };
}

export const GROUPS = [
  ['turn', 'A voice turn'], ['needs', 'It needs you'], ['steer', 'Changing course'],
  ['fail', 'When it goes wrong'], ['quiet', 'Quiet arrivals'], ['insert', 'Text insertion'], ['type', 'Typing instead'],
];

export const BURST_GROUPS = [
  ['Insertion', [
    ['inserted', 'Confirmed · app icon'], ['inserted-fallback', 'Confirmed · fallback'],
    ['insert-unconfirmed', 'Unconfirmed · check the field'], ['insert-failed', 'Failed · draft kept'],
  ]],
  ['Requests & replies', [
    ['access', 'Permission request'], ['question', 'User question'], ['arrived', 'Silent typed reply'],
  ]],
  ['Interruption & failures', [
    ['interrupted', 'Work or recording stopped'], ['failed', 'Agent request failed'],
    ['voice', 'Voice input failed'], ['speech', 'Speech output failed'],
  ]],
];

export const SCENES = {
  // --- a voice turn ----------------------------------------------------------
  fresh: {
    group: 'turn', label: 'New conversation', eyes: 'idle',
    note: 'Nothing has been said yet. The notch is bare; hovering it gives a greeting and a place to type.',
    island: { mode: 'rest', blocks: [['hello']] },
    panel: { blocks: [['empty']] },
  },
  rest: {
    group: 'turn', label: 'Rest', eyes: 'idle',
    note: 'Nothing is happening, so the notch shows nothing. Hovering it shows the conversation so far, exactly where you left it.',
    island: { mode: 'rest', blocks: past },
    panel: { blocks: past },
  },
  preparing: {
    group: 'turn', label: 'Mic opening', eyes: 'perk',
    note: 'The shortcut is down and the microphone is starting. It lasts a fraction of a second, but it is never blank.',
    island: { mode: 'live', glyph: 'spin', primary: 'stop', blocks: [...past, ['say', '', { live: true }]] },
    panel: { blocks: past, composer: { mode: 'dictate', text: '', pending: true } },
  },
  listening: {
    group: 'turn', label: 'Listening', eyes: 'listening',
    note: 'Its last answer stays on screen while you talk, because what you say often depends on it. Your words appear below it, at the size they will stay.',
    island: { mode: 'live', glyph: 'bars', primary: 'stop', blocks: [...past, ['say', REQUEST, { live: true }]] },
    panel: { blocks: past, composer: { mode: 'dictate', text: REQUEST, live: true } },
  },
  sending: {
    group: 'turn', label: 'Sending', eyes: 'loading',
    note: 'One face for four internal steps: finishing recognition, preparing, connecting, preparing speech. There is no "Transcribing" label, because nothing useful would be said.',
    island: { primary: 'stop', mode: 'live', glyph: 'spin', blocks: turn },
    panel: { blocks: [...turn, ['activity', { state: 'working', time: '<1s', rows: [] }]], composer: { primary: 'stop' } },
  },
  working: {
    group: 'turn', label: 'Working', eyes: 'working',
    note: 'Thinking with no tool in hand. The eyes look up and away; the notch stays small.',
    island: { primary: 'stop', mode: 'live', glyph: 'thinking', blocks: turn },
    panel: { blocks: [...turn, ['activity', { state: 'working', time: '3s', rows: [] }]], composer: { primary: 'stop' } },
  },
  tool: {
    group: 'turn', label: 'Using a tool', eyes: 'working', tool: 'read', follows: true,
    note: 'The right shoulder names the tool in use, and the eyes work the way that tool does. Only the current action is shown in the notch; the panel keeps the whole list.',
    island: { primary: 'stop', mode: 'live', glyph: 'file', blocks: [...turn, ['tool', 'read']] },
    panel: { blocks: [...turn, ['activity', { state: 'working', time: '8s', rows: done, current: 'read' }]], composer: { primary: 'stop' } },
  },
  speaking: {
    group: 'turn', label: 'Speaking', eyes: 'speaking',
    note: 'It follows real playback, not text arriving. The answer is readable while you hear it, and Stop is always one press away.',
    island: { primary: 'stop', mode: 'live', glyph: 'bars', blocks: [...turn, ['answer', ANSWER, ['copy', 'speaking']]] },
    panel: { blocks: [...turn, worked, ['answer', ANSWER, ['copy', 'speaking']]] },
  },
  done: {
    group: 'turn', label: 'Done', eyes: 'idle', act: 'done',
    note: 'No success badge and no "Done". It simply goes quiet, and the answer stays where you can read it.',
    island: { mode: 'rest', blocks: [...turn, ['answer', ANSWER, ['copy', 'speak']]] },
    panel: { blocks: [...turn, worked, ['answer', ANSWER, ['copy', 'speak']]] },
  },

  // --- it needs you ----------------------------------------------------------
  access: {
    group: 'needs', label: 'Access request', eyes: 'access',
    note: 'Work is paused on your decision. The amber stays until you answer; it never times out into a yes. "This chat" is the prominent choice because it is the narrowest.',
    island: { primary: 'stop', mode: 'cue', cue: { tone: 'warn', title: 'Access', icon: 'lock', detail: 'Oko needs access to Downloads.' }, blocks: [...turn, ['access', ACCESS, true]] },
    panel: { blocks: [...turn, ['activity', { state: 'waiting', time: '6s', rows: done }], ['access', ACCESS]], composer: { primary: 'stop' } },
  },
  clipboard: {
    group: 'needs', label: 'Read the clipboard', eyes: 'access',
    note: 'Reading the clipboard always asks, because it often holds a password or a code copied from somewhere else. "Allow once" is the loud choice; "Always" stops the asking. Saving to the clipboard never asks.',
    island: { primary: 'stop', mode: 'cue', cue: { tone: 'warn', title: 'Clipboard', icon: 'lock', detail: CLIPBOARD.ask }, blocks: [...past, ['say', 'Turn what I copied into a reminder.'], ['access', CLIPBOARD, true]] },
    panel: { blocks: [...past, ['say', 'Turn what I copied into a reminder.'], ['access', CLIPBOARD]], composer: { primary: 'stop' } },
  },
  'open-site': {
    group: 'needs', label: 'Open a website', eyes: 'access',
    note: 'A website asks only when your words didn’t name it, here because it came from a search. Its address is the one thing that leaves the Mac, so it is one click away. Apps, folders, files and Settings never ask.',
    island: { primary: 'stop', mode: 'cue', cue: { tone: 'warn', title: 'Open', icon: 'lock', detail: SITE.ask }, blocks: [...past, ['say', 'Play the Demo Day video from YC.'], ['access', SITE, true]] },
    panel: { blocks: [...past, ['say', 'Play the Demo Day video from YC.'], ['activity', { state: 'waiting', time: '4s', rows: [['search', 'Searched the web', 'YC Demo Day video']] }], ['access', SITE]], composer: { primary: 'stop' } },
  },
  question: {
    group: 'needs', label: 'Question', eyes: 'question',
    note: 'It asks instead of guessing. Options first, your own words always allowed, and Skip is a real answer.',
    island: { primary: 'stop', mode: 'cue', cue: { tone: 'warn', title: 'Question', icon: 'question', detail: QUESTION.title }, blocks: [...turn, ['question', QUESTION, true]] },
    panel: { blocks: [...turn, ['activity', { state: 'waiting', time: '9s', rows: done }], ['question', QUESTION]], composer: { primary: 'stop' } },
  },

  // --- changing course -------------------------------------------------------
  steering: {
    group: 'steer', label: 'New direction', eyes: 'working', tool: 'type', act: 'steer',
    note: 'You can correct it mid-task. Your words join the same turn, and the badge says exactly how far they got: Sending, Delivered, then Ingested.',
    island: { primary: 'stop', mode: 'live', glyph: 'tool', blocks: [...turn, ['say', FOLLOW_UP], ['status', 'Updating direction…']] },
    panel: { blocks: [...turn, ['activity', { state: 'working', time: '9s', rows: done }], ['say', FOLLOW_UP, { badge: 'Delivered' }]], composer: { primary: 'stop' } },
  },
  stopping: {
    group: 'steer', label: 'Stopping', eyes: 'stopping',
    note: 'You pressed Stop and it is winding down. If it takes too long, the same button becomes Force Stop.',
    island: { primary: 'force', mode: 'live', glyph: 'spin', blocks: [...turn, ['status', 'Stopping…']] },
    panel: { blocks: [...turn, ['activity', { state: 'stopping', time: '9s', rows: done }]], composer: { primary: 'force' } },
  },
  interrupted: {
    group: 'steer', label: 'Interrupted', eyes: 'idle', act: 'interrupted',
    note: 'The same neutral cue appears when you stop a turn or cancel a recording. Any partial answer stays available.',
    island: { mode: 'cue', cue: { tone: 'info', title: 'Interrupted', icon: 'stop' }, blocks: [...turn, ['answer', PARTIAL, ['copy', 'speak']]] },
    panel: { blocks: [...turn, ['activity', { state: 'worked', time: '9s', rows: done }], ['answer', PARTIAL, ['copy', 'speak']], ['notice', 'info', 'Interrupted', 'This answer is partial.']] },
  },

  // --- when it goes wrong ----------------------------------------------------
  failed: {
    group: 'fail', label: 'Request failed', eyes: 'failing',
    note: 'One red signal, the cause in plain words, and your request kept. It never offers a fake Retry.',
    island: { mode: 'cue', cue: { tone: 'bad', title: 'Request failed', icon: 'error', detail: 'The local proxy isn’t answering.' }, blocks: [...turn, ['cause', 'The local proxy isn’t answering. Your request is kept; nothing was sent.']] },
    panel: { blocks: [...turn, ['activity', { state: 'failed', time: '2s', rows: [] }], ['notice', 'bad', 'Request failed', 'The local proxy isn’t answering. Your request is kept.', 'Open Settings']] },
  },
  voice: {
    group: 'fail', label: 'Voice unavailable', eyes: 'failing',
    note: 'The microphone could not start. It says why, and never blames permissions for a different problem.',
    island: { mode: 'cue', cue: { tone: 'bad', title: 'Voice unavailable', icon: 'mic-off', detail: 'The microphone is busy.' }, blocks: [...past, ['cause', 'Another app is using the microphone. Nothing was recorded.']] },
    panel: { blocks: [...past, ['notice', 'bad', 'Voice unavailable', 'Another app is using the microphone. You can still type.']] },
  },
  speech: {
    group: 'fail', label: 'Couldn’t speak', eyes: 'failing',
    note: 'The answer exists; only the audio failed. The text stays primary and the failure stays small.',
    island: { mode: 'cue', cue: { tone: 'bad', title: 'Couldn’t speak', icon: 'mute', detail: 'The text answer is still available.' }, blocks: [...turn, ['answer', ANSWER, ['copy', 'speak']]] },
    panel: { blocks: [...turn, worked, ['answer', ANSWER, ['copy', 'speak']], ['notice', 'bad', 'Couldn’t speak this answer', 'The voice service did not respond.', 'Try again']] },
  },

  // --- quiet arrivals --------------------------------------------------------
  arrived: {
    group: 'quiet', label: 'Answer ready', eyes: 'idle', act: 'done',
    note: 'A typed request finished silently while the panel was hidden. Open the notch to read the reply.',
    island: { mode: 'cue', cue: { tone: 'info', title: 'Answer ready', icon: 'bubble', detail: 'Downloads tidied.' }, blocks: [...turn, ['answer', ANSWER, ['copy', 'speak']]] },
    panel: { hidden: true, blocks: [...turn, worked, ['answer', ANSWER, ['copy', 'speak']]] },
  },

  // --- insertion outcomes --------------------------------------------------
  inserted: insertion('Inserted', 'idle',
    { tone: 'info', title: 'Inserted', icon: 'arrow-down', appIcon: noteIcon, detail: 'Destination: Notes.' },
    'Inserted in Notes', 'The app icon identifies the destination. This Notes icon is illustrative. The eyes look down at what they placed.', 'lookDown'),
  'inserted-fallback': insertion('Inserted · fallback', 'idle',
    { tone: 'info', title: 'Inserted', icon: 'arrow-down', detail: 'Destination: Notes.' },
    'Inserted in Notes', 'Show a down arrow when the app icon is unavailable. The result and destination stay the same.', 'lookDown'),
  'insert-unconfirmed': insertion('Check insertion', 'idle',
    { tone: 'warn', title: 'Check insertion', icon: 'warning', detail: 'Oko couldn’t verify the text in Notes.' },
    'Inserted in Notes, please check', 'Amber asks you to verify the field. There is no pending question, and work is not blocked.'),
  'insert-failed': insertion('Couldn’t insert', 'failing',
    { tone: 'bad', title: 'Couldn’t insert', icon: 'error', detail: 'The target field changed. The draft is available to copy.' },
    'Couldn’t insert', 'No text was inserted. The original draft remains available to copy.'),

  // --- typing instead --------------------------------------------------------
  draft: {
    group: 'type', label: 'Draft', eyes: 'idle',
    note: 'You can type in the notch as well as the panel. The send button only exists once there is something to send; during work the same spot is Stop, and with a draft it becomes Steer.',
    island: { mode: 'rest', draft: 'Now rename the screenshots by date', blocks: [...turn, ['answer', ANSWER, ['copy', 'speak']]] },
    panel: { blocks: [...turn, worked, ['answer', ANSWER, ['copy', 'speak']]], composer: { text: 'Now rename the screenshots by date', primary: 'send' } },
  },
  context: {
    group: 'type', label: 'Attachments', eyes: 'idle',
    note: 'Click the icon or filename to preview. The visible × removes the attachment and keeps the draft. /screenshot adds a sample screenshot. Background context stays out of this row.',
    attachments: EXAMPLE_ATTACHMENTS,
    island: { mode: 'rest', blocks: [['say', 'My build failed.'], ['answer', '<p>Can you show me the error?</p>']], draft: 'What is this error about?' },
    panel: { blocks: [['say', 'My build failed.'], ['answer', '<p>Can you show me the error?</p>']], composer: { text: 'What is this error about?' } },
  },
  commands: {
    group: 'type', label: 'Commands', eyes: 'idle',
    note: 'A slash turns the whole notch into the list of commands, the way a request takes it over. Type to filter, Return to run, Escape to go back. In the panel the same list floats above the composer.',
    island: { mode: 'rest', draft: '/', blocks: [...turn, ['answer', ANSWER, ['copy', 'speak']]] },
    panel: { blocks: [...turn, worked, ['answer', ANSWER, ['copy', 'speak']]], composer: { text: '/', menu: [['compose', 'New conversation', 'Start fresh'], ['history', 'History', 'Earlier conversations'], ['tool', 'Tidy folder', 'Skill']] } },
  },
  dictating: {
    group: 'type', label: 'Dictating', eyes: 'listening',
    note: 'The composer’s microphone writes into the draft and does not send. The waveform moves only while the microphone is really capturing.',
    island: { mode: 'live', glyph: 'bars', blocks: [...turn, ['answer', ANSWER, ['copy', 'speak']], ['say', 'Now rename the screenshots by date', { live: true }]] },
    panel: { blocks: [...turn, worked, ['answer', ANSWER, ['copy', 'speak']]], composer: { mode: 'dictate', text: 'Now rename the screenshots by date', live: true } },
  },
};
