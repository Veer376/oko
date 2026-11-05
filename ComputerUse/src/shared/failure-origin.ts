/** Closed, low-cardinality origin metadata; never pass exception messages or evaluated source here. */
export const failureKinds = [
  'source_syntax',
  'repl_transform',
  'js_exception',
  'js_rejection',
  'facade_validation',
  'native_refusal',
  'native_uncertain',
  'deadline',
  'worker_failure',
  'unclassified',
] as const;
export const failureStages = [
  'transform',
  'compile',
  'execute',
  'settle',
  'facade',
  'native',
  'worker',
  'unknown',
] as const;

export type FailureKind = (typeof failureKinds)[number];
export type FailureStage = (typeof failureStages)[number];
export type FailureOrigin = Readonly<{ kind: FailureKind; stage: FailureStage }>;

const validStages: Readonly<Record<FailureKind, readonly FailureStage[]>> = {
  source_syntax: ['transform', 'compile'],
  repl_transform: ['transform', 'compile'],
  js_exception: ['execute'],
  js_rejection: ['settle'],
  facade_validation: ['facade'],
  native_refusal: ['native'],
  native_uncertain: ['native'],
  deadline: ['execute', 'worker'],
  worker_failure: ['worker'],
  unclassified: ['unknown'],
};

/** Read only own data descriptors: no inherited values, getters or arbitrary strings. */
export function normalizeFailureOrigin(value: unknown): FailureOrigin | undefined {
  try {
    if (!value || typeof value !== 'object') return;
    const kind = Object.getOwnPropertyDescriptor(value, 'kind')?.value;
    const stage = Object.getOwnPropertyDescriptor(value, 'stage')?.value;
    if (
      typeof kind !== 'string' ||
      typeof stage !== 'string' ||
      !(failureKinds as readonly string[]).includes(kind) ||
      !(failureStages as readonly string[]).includes(stage) ||
      !validStages[kind as FailureKind].includes(stage as FailureStage)
    )
      return;
    return { kind: kind as FailureKind, stage: stage as FailureStage };
  } catch {
    return;
  }
}
