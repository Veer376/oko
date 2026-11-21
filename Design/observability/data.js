// Made-up turn records for the observability study. Nothing here is real use or real pricing.
//
// Each record has the shape the Diagnostics Viewer server will build from Oko's journal
// (docs/diagnostics/DASHBOARD_PLAN.md, slice 2). Times are milliseconds from the start of
// the turn: key-down for a voice turn, the moment of sending for a typed one.
//
//   { id, at, source, build, mode, model, effort, outcome, stopReason?, failure?,
//     text: { question, answer, expired } ,
//     voice: { keyUpMS, transcribedMS } | null,
//     prep:  { startMS, captureMS, encodeMS, buildMS },          // durations after startMS
//     calls: [{ index, startMS, connectMS, sentMS, createdMS, firstOutputMS, firstTextMS, lastTextMS,
//               finishedMS, transport, reused, retries, images, sent: { instructions, history,
//               screenshots, commandOutput }, tokens: { input, cached, cacheWrite, output, reasoning },
//               returned, searches: [{ startMS, endMS, query }], text }],   // call times relative to startMS
//     commands: [{ callIndex, consent: { askedMS, answeredMS, answer } | null, startMS, endMS,
//                  exitCode, outputBytes, cut, command, output }],
//     answer: { shownMS } | null, actions: [{ kind, target, ok, atMS }],
//     speech: { startMS, firstAudioMS, endMS } | null,
//     evidence: { expected: [event], missing: [{ event, cause }] } }

export const NOW = Date.parse('2026-11-20T17:30:00Z'); // 11 pm in Bengaluru

/** Study prices per million tokens. Not OpenAI's prices; the real table is checked in with its source. */
export const PRICES = {
  'gpt-6.2-sol': { input: 1.25, output: 10, cachedRate: 0.05, writeRate: 1.25 },
  'gpt-6.2-astra': { input: 2.5, output: 20, cachedRate: 0.05, writeRate: 1.25 },
};

export const BUILDS = [
  { id: 'b41', name: 'Build 41 · every screenshot', at: Date.parse('2026-11-12T00:00:00Z') },
  { id: 'b42', name: 'Build 42 · latest screenshot only', at: Date.parse('2026-11-17T04:30:00Z') },
];

export const CAUSES = {
  notRecorded: 'Never recorded on this code path',
  dropped: 'Dropped: writer health was above zero',
  retention: 'Removed by retention',
  quit: 'The app quit mid-turn: the launch has no clean stop',
};

function rng(seed) {
  return () => { seed |= 0; seed = (seed + 0x6D2B79F5) | 0; let t = Math.imul(seed ^ (seed >>> 15), 1 | seed);
    t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t; return ((t ^ (t >>> 14)) >>> 0) / 4294967296; };
}
const random = rng(20261120);
const between = (lo, hi) => Math.round(lo + random() * (hi - lo));
const skewed = (lo, hi) => Math.round(lo + random() ** 2.2 * (hi - lo));
const pick = list => list[Math.floor(random() * list.length)];
const hex = () => Array.from({ length: 8 }, () => '0123456789abcdef'[Math.floor(random() * 16)]).join('');

const QUESTIONS = {
  answer: ['Rewrite this paragraph so it sounds friendlier', 'What does this error mean?', 'Summarize this page in three lines',
    'Is this email asking me for anything?', 'Explain this chart to me', 'Translate this message to Hindi',
    'What should I reply to this?', 'Shorten this bio to two sentences', 'What is this function doing?'],
  search: ['What is the weather in Bengaluru this weekend?', 'When does the Apple event start in IST?',
    'What is the latest Swift version?', 'Who won the match last night?', 'How far is Mysuru from here by train?'],
  command: ['Find the invoice PDF from October', 'How much space is left on my disk?', 'Which of my repos have uncommitted changes?',
    'Open the folder I downloaded yesterday', 'List the screenshots I took today'],
};
// Answers and commands are paired with QUESTIONS by position.
const ANSWERS = {
  answer: ['Here is a friendlier version: "Thanks for the quick turnaround. I have two small notes and then we are good to go."',
    'It means the app tried to read a file that is not there. The path in the message still points to the old folder name.',
    'The page announces a new timetable from December 1. Morning trains run every 20 minutes, and weekend fares drop by 10%.',
    'Yes. Priya asks you to confirm Thursday’s venue by tomorrow noon.', 'Sign-ups rose steadily until October, then fell by about a third in November.',
    'कल सुबह की मीटिंग दस बजे है।', 'Thank them for the update and ask whether Friday still works for the review.',
    'Designer and engineer in Bengaluru. Builds calm tools for busy people.', 'It retries the request up to three times and waits longer after each failure.'],
  search: ['Mostly sunny on Saturday at 29°, with a chance of light rain on Sunday evening.', 'It starts at 10:30 pm IST on Tuesday.',
    'The newest release on swift.org came out last month.', 'India won by six wickets.', 'About two hours. Trains leave at 11 am and 2:15 pm.'],
  command: ['Found it: Invoice-2026-10.pdf in Documents/Bills. The total is ₹18,450, due on November 25.', '141 GB is free, about 31% of the disk.',
    'One: Projects has a changed index.html and a new notes file.', 'Opened Downloads. The newest item is Q4-plan.key.',
    'You took three screenshots today, the latest at 4:02 pm.'],
};
const COMMANDS = [
  ['mdfind -onlyin ~/Documents "kMDItemFSName == \'*nvoice*.pdf\'"', '/Users/you/Documents/Bills/Invoice-2026-10.pdf\n/Users/you/Documents/Bills/Invoice-2026-09.pdf'],
  ['df -h /', 'Filesystem     Size   Used  Avail Capacity\n/dev/disk3s1  460Gi  301Gi  141Gi    69%'],
  ['git -C ~/Projects status --short', ' M site/index.html\n?? notes/standup.md'],
  ['ls -t ~/Downloads | head -5', 'Q4-plan.key\nboarding-pass.pdf\nphotos-goa.zip\nreceipt-1121.pdf\ninstaller.dmg'],
  ['mdfind -onlyin ~/Desktop "kMDItemIsScreenCapture == 1"', 'Screenshot 2026-11-20 at 10.12.44.png\nScreenshot 2026-11-20 at 13.40.02.png\nScreenshot 2026-11-20 at 16.02.19.png'],
];
const SEARCHES = ['weather Bengaluru weekend', 'Apple event time IST', 'Swift latest release', 'match result last night', 'Bengaluru to Mysuru train time'];

/** One model call, times relative to its own start. `slow` adds to the stage it names. */
function call(index, { images, oldBuild, toolOutput = 0, returned, searches = 0, query, writeLong = false, coldCache = false, slow = {} }) {
  const reused = !(index === 1 && random() < 0.08);
  const connectMS = reused ? between(0, 4) : between(80, 160);
  const screenshots = images * (oldBuild ? between(560_000, 720_000) : between(150_000, 240_000));
  const sent = { instructions: 36_800, history: between(2_000, 26_000) + (index - 1) * 1_800, screenshots, commandOutput: toolOutput };
  const bytes = sent.instructions + sent.history + sent.screenshots + sent.commandOutput;
  const sentMS = connectMS + Math.round(bytes / (oldBuild ? 2_100 : 1_500)) + between(40, 120) + (slow.upload || 0); // bytes per ms
  const createdMS = sentMS + between(180, 520) + (slow.accept || 0);
  let firstOutputMS = createdMS + skewed(500, 2_200) + Math.round(toolOutput / 40) + (slow.think || 0);
  const searchList = [];
  for (let s = 0; s < searches; s += 1) {
    const startMS = firstOutputMS - between(250, 450); const endMS = startMS + between(1_500, 3_800) + (slow.search || 0);
    searchList.push({ startMS, endMS, query: query ?? pick(SEARCHES) });
    firstOutputMS = endMS + between(400, 1_100);
  }
  const answers = returned !== 'command';
  const firstTextMS = answers ? firstOutputMS + between(20, 90) : null;
  const lastTextMS = answers ? firstTextMS + (writeLong ? between(2_400, 4_200) : skewed(300, 1_900)) : null;
  const finishedMS = (lastTextMS ?? firstOutputMS + between(120, 380)) + between(20, 70);
  const imageTokens = images * (oldBuild ? 4_900 : 1_300);
  const input = 9_300 + Math.round(sent.history / 4) + imageTokens + Math.round(toolOutput / 4);
  const cached = coldCache ? 0 : Math.min(input - 600, oldBuild ? Math.round(input * between(55, 80) / 100) : 7_936 + Math.round(sent.history / 4.6));
  const cacheWrite = coldCache ? Math.round(input * 0.7) : between(0, 1_400);
  const reasoning = between(0, 260);
  const output = (answers ? (writeLong ? between(500, 900) : between(80, 420)) : between(40, 110)) + reasoning;
  return { index, connectMS, sentMS, createdMS, firstOutputMS, firstTextMS, lastTextMS, finishedMS,
    transport: 'socket', reused, retries: 0, images, sent,
    socketTiming: { metadataMS: createdMS - 120, preInferenceMS: 160, totalMS: finishedMS - createdMS + 160 },
    tokens: { input, cached, cacheWrite, output, reasoning }, returned, searches: searchList,
    text: answers ? null : 'Checking with a command first.' };
}

/** Lays the parts of a turn on one clock and fills in what a projection would derive. */
function turn(spec) {
  const { at, mode = pick(['voice', 'voice', 'typed']), kind, source = 'mine', oldBuild = at < BUILDS[1].at,
    consent = false, stop = null, quit = false, failure = null, calls: callCount, slow = {}, coldCache = false } = spec;
  const question = spec.question ?? pick(QUESTIONS[kind]);
  const qi = QUESTIONS[kind].indexOf(question);
  const query = kind === 'search' ? SEARCHES[qi] : undefined;
  let clock = 0;
  let voice = null;
  if (mode === 'voice') {
    const keyUpMS = spec.keyHeldMS ?? skewed(900, 6_000);
    voice = { keyUpMS, transcribedMS: keyUpMS + between(240, 620) };
    clock = voice.transcribedMS;
  }
  const prep = { startMS: clock, captureMS: between(205, 280), encodeMS: oldBuild ? between(70, 140) : between(28, 60), buildMS: between(8, 26) };
  clock += prep.captureMS + prep.encodeMS + prep.buildMS + (slow.prep || 0);
  const images = oldBuild && source === 'mine' ? Math.min(12, between(1, 13)) : 1;
  const steps = callCount ?? (kind === 'command' ? 2 : 1);
  const calls = []; const commands = [];
  let toolOutput = 0;
  for (let i = 1; i <= steps; i += 1) {
    const last = i === steps;
    const returned = last ? (kind === 'search' ? 'search, answer' : 'answer') : 'command';
    const c = call(i, { images: i === 1 ? images : images, oldBuild, toolOutput, returned, searches: last && kind === 'search' ? 1 : 0, query,
      writeLong: last && (stop || spec.writeLong), coldCache: coldCache && i === 1, slow: i === (spec.slowCall ?? steps) ? slow : {} });
    c.startMS = clock;
    calls.push(c);
    if (last && (quit || failure || stop)) c.socketTiming = null;
    if (quit && i === steps) { c.finishedMS = null; c.firstTextMS = null; c.lastTextMS = null; c.tokens = null; c.endHintMS = c.firstOutputMS + 900; clock += c.endHintMS; break; }
    if (failure && i === steps) { c.createdMS = null; c.firstOutputMS = null; c.firstTextMS = null; c.lastTextMS = null; c.tokens = null;
      c.retries = 3; c.finishedMS = between(14_000, 17_000); clock += c.finishedMS; break; }
    if (stop && last) { c.lastTextMS = c.firstTextMS + stop; c.finishedMS = c.lastTextMS + 30; c.tokens.output = Math.round(c.tokens.output * 0.5); }
    clock += c.finishedMS;
    if (!last) {
      const [command, output] = spec.commands?.[i - 1] ?? spec.command ?? (i === 1 ? COMMANDS[qi] : null) ?? pick(COMMANDS);
      const needsConsent = consent && i === 1;
      const asked = clock + between(10, 30);
      const consentRecord = needsConsent ? { askedMS: asked, answeredMS: asked + (spec.consentMS ?? between(1_800, 6_500)), answer: 'allowed' } : null;
      const startMS = (consentRecord ? consentRecord.answeredMS : clock) + between(4, 14);
      const endMS = startMS + (spec.runMS ?? skewed(25, 1_400));
      const outputBytes = spec.outputBytes ?? between(80, 2_400);
      commands.push({ callIndex: i, consent: consentRecord, startMS, endMS, exitCode: 0, outputBytes, cut: outputBytes > 32_000, command, output });
      toolOutput += outputBytes;
      clock = endMS + between(6, 20);
    }
  }
  const final = calls[calls.length - 1];
  const answered = !quit && !failure && final.firstTextMS != null;
  const answerShownMS = answered ? final.startMS + final.firstTextMS + between(8, 30) : null;
  const finalEnd = final.finishedMS != null ? final.startMS + final.finishedMS : null;
  let speech = null;
  if (answered && mode === 'voice') {
    const startMS = answerShownMS + between(10, 40);
    const firstAudioMS = startMS + between(320, 700);
    speech = { startMS, firstAudioMS, endMS: stop ? finalEnd + 120 : Math.max(firstAudioMS + skewed(1_800, 7_500), finalEnd + 400) };
  }
  const actions = spec.action ? [{ kind: 'open', target: spec.action, ok: true, atMS: finalEnd + between(30, 90) }] : [];
  const totalMS = quit ? null : Math.max(finalEnd ?? clock, speech?.endMS ?? 0, actions[0]?.atMS ?? 0);
  const outcome = quit ? 'unknown' : failure ? 'failed' : stop ? 'stopped' : 'completed';
  const expected = ['interactionStarted', 'runStarted', ...calls.map(c => `harnessModelCall ${c.index}`), 'turnSummary',
    ...(outcome === 'completed' ? ['runCompleted', 'interactionCompleted'] : []),
    ...(voice ? ['shortcutPressed', 'shortcutReleased', 'transcriptionCompleted'] : []), 'sceneCaptureEnded',
    ...commands.flatMap(c => [...(c.consent ? ['harnessConsentRequested', 'harnessConsentResolved'] : []), 'harnessCommandSpawned', 'harnessCommandEnded']),
    ...(speech ? ['speechFirstAudio', 'speechPlaybackCompleted'] : []), ...actions.map(() => 'open')];
  const missing = quit ? [
    { event: `harnessModelCall ${final.index}`, cause: 'quit' }, { event: 'turnSummary', cause: 'quit' }, { event: 'interactionCompleted', cause: 'quit' },
  ] : (spec.missing ?? []);
  return {
    id: hex(), at, source, build: oldBuild ? 'b41' : 'b42', mode, model: spec.model ?? 'gpt-6.2-sol', effort: 'low', outcome,
    stopReason: stop ? 'You pressed Stop' : null, failure,
    text: { question, answer: answered ? (spec.answer ?? ANSWERS[kind][qi] ?? ANSWERS[kind][0]) : null, expired: NOW - at > 24 * 3_600_000 },
    voice, prep, calls, commands, answer: answered ? { shownMS: answerShownMS } : null, actions, speech, totalMS, firstWordMS: answerShownMS,
    evidence: { expected, missing }, scenario: spec.scenario ?? null,
  };
}

function build() {
  const turns = [];
  const day = 86_400_000;
  // Seven days of everyday use, more on weekdays. Bengaluru 9 am – 11 pm is 03:30–17:30 UTC.
  for (let d = 6; d >= 0; d -= 1) {
    const start = Date.parse('2026-11-14T03:30:00Z') + (6 - d) * day;
    const count = d === 0 ? 10 : between(6, 12);
    for (let n = 0; n < count; n += 1) {
      const at = start + between(0, 14 * 3_600_000) - (d === 0 ? 6 * 3_600_000 : 0);
      if (at > NOW - 600_000) continue;
      const kind = pick(['answer', 'answer', 'answer', 'search', 'command', 'command']);
      turns.push(turn({ at, kind, consent: kind === 'command' && random() < 0.35, coldCache: random() < 0.06, calls: kind === 'command' && random() < 0.25 ? 3 : undefined }));
    }
  }
  // The scenarios the plan asks the study to cover, today.
  const today = h => Date.parse('2026-11-20T00:00:00Z') + h * 3_600_000; // UTC hours
  turns.push(turn({ at: today(10.7), scenario: 'Text answer', mode: 'typed', kind: 'answer', question: 'Rewrite this paragraph so it sounds friendlier' }));
  turns.push(turn({ at: today(10.9), scenario: 'Command with consent', mode: 'voice', kind: 'command', consent: true, consentMS: 4_000, runMS: 1_820,
    keyHeldMS: 2_100, question: 'Why is my build failing?', command: ['npm run build --prefix ~/Projects/site 2>&1 | tail -30', 'Error: Cannot find module \'./theme.css\'\n  imported from src/main.ts'],
    answer: 'The build fails because src/main.ts imports ./theme.css, which no longer exists. It was renamed to styles/theme.css yesterday.', slowCall: 1, slow: { upload: 520 } }));
  turns.push(turn({ at: today(11.2), scenario: 'Web search', mode: 'voice', kind: 'search', question: 'What is the weather in Bengaluru this weekend?', slow: { search: 1_400 } }));
  turns.push(turn({ at: today(11.6), scenario: 'Three model calls', mode: 'typed', kind: 'command', calls: 3, outputBytes: 38_400,
    question: 'Find the invoice PDF from October and tell me the total', action: 'Preview', slow: { think: 2_600 },
    commands: [COMMANDS[0], ['pdftotext ~/Documents/Bills/Invoice-2026-10.pdf -', 'TAX INVOICE  No. 2026-10\n…\nTotal payable  ₹18,450.00\nDue date  25 Nov 2026']],
    answer: ANSWERS.command[0] }));
  turns.push(turn({ at: today(12.1), scenario: 'Stopped', mode: 'voice', kind: 'answer', stop: 1_900, question: 'Summarize this long article for me',
    answer: 'The article argues that small teams ship faster when each person owns one thing end to end, and it' }));
  turns.push(turn({ at: today(12.4), scenario: 'Missing evidence', mode: 'voice', kind: 'answer', quit: true, question: 'Open my notes from yesterday\'s standup' }));
  turns.push(turn({ at: today(13.3), scenario: 'Cache miss', mode: 'typed', kind: 'answer', coldCache: true, question: 'What does this error mean?' }));
  turns.push(turn({ at: today(13.8), scenario: 'Failed', mode: 'voice', kind: 'answer', failure: 'Offline (-1009) after 3 retries', question: 'Check my next meeting' }));
  // Benchmark and test launches, kept out of "My use" by their launch kind.
  for (let n = 0; n < 24; n += 1) turns.push(turn({ at: today(15.5) + n * 40_000, source: 'benchmark', mode: 'voice', kind: pick(['answer', 'search', 'command']), question: `Benchmark task C${1 + (n % 6)}, turn ${1 + Math.floor(n / 6)}` }));
  for (let n = 0; n < 6; n += 1) turns.push(turn({ at: today(16.1) + n * 9_000, source: 'test', mode: 'typed', kind: 'answer', question: 'Say ok.' }));
  return turns.sort((a, b) => b.at - a.at);
}

export const TURNS = build();

/** A turn in progress, for the live strip. Stages advance on a timer in the study. */
export const LIVE_STAGES = [
  { label: 'Listening', ms: 1_800 }, { label: 'Preparing', ms: 300 }, { label: 'Model call 1 · uploading', ms: 350 },
  { label: 'Model call 1 · reading and thinking', ms: 1_600 }, { label: 'Running a command', ms: 900 },
  { label: 'Model call 2 · writing', ms: 1_400 }, { label: 'Speaking', ms: 2_400 },
];
