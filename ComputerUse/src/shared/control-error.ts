import { randomUUID } from 'node:crypto';
export const errorCodes = [
  'policy_idle_expired',
  'policy_absolute_expired',
  'policy_expired',
  'authorization_denied',
  'authorization_revoked',
  'app_not_approved',
  'missing_macos_permission',
  'competing_client',
  'native_context_reset',
  'transport_failure',
  'cleanup_unconfirmed',
  'helper_update_required',
  'invalid_policy',
  'invalid_configuration',
  'bootstrap_failure',
  'execution_failed',
] as const;
export const failurePhases = [
  'bootstrap',
  'readiness',
  'authorization',
  'dispatch',
  'evaluation',
  'cleanup',
  'transport',
] as const;
export const cleanupStates = ['not_required', 'pending', 'confirmed', 'unconfirmed'] as const;
export const deliveryStates = ['not_dispatched', 'dispatched', 'unknown'] as const;
export type Delivery = (typeof deliveryStates)[number];
export type ControlBlocker = {
  kind: 'executing_request' | 'registered_connection' | 'desktop_owner' | 'bootstrap';
  pid?: number;
};
export type ControlIssue = {
  blocker?: ControlBlocker;
  code: (typeof errorCodes)[number];
  phase: (typeof failurePhases)[number];
  delivery: Delivery;
  cleanup: (typeof cleanupStates)[number];
  recovery:
    | 'reconnect'
    | 'fresh_observation'
    | 'approve_app'
    | 'grant_macos_permission'
    | 'wait_for_owner'
    | 'inspect_native_retirement'
    | 'update_helper'
    | 'repair_configuration'
    | 'none';
  correlationID: string;
};
export class ControlFailure extends Error {
  constructor(
    message: string,
    readonly issue: ControlIssue,
  ) {
    super(message);
  }
}
export function controlFailure(
  code: ControlIssue['code'],
  phase: ControlIssue['phase'],
  message: string,
  recovery: ControlIssue['recovery'],
  delivery: Delivery = 'not_dispatched',
  cleanup: ControlIssue['cleanup'] = 'not_required',
  blocker?: ControlBlocker,
) {
  return new ControlFailure(message, {
    code,
    phase,
    delivery,
    cleanup,
    recovery,
    correlationID: randomUUID(),
    ...(blocker ? { blocker } : {}),
  });
}
export function issueFromWire(value: unknown): ControlIssue | undefined {
  if (!value || typeof value !== 'object') return;
  const v = value as ControlIssue;
  if (
    !errorCodes.includes(v.code) ||
    !failurePhases.includes(v.phase) ||
    !deliveryStates.includes(v.delivery) ||
    !cleanupStates.includes(v.cleanup) ||
    ![
      'reconnect',
      'fresh_observation',
      'approve_app',
      'grant_macos_permission',
      'wait_for_owner',
      'inspect_native_retirement',
      'update_helper',
      'repair_configuration',
      'none',
    ].includes(v.recovery) ||
    typeof v.correlationID !== 'string' ||
    !/^[-a-f0-9]{36}$/i.test(v.correlationID)
  )
    return;
  let blocker: ControlBlocker | undefined;
  if (v.blocker !== undefined) {
    const b = v.blocker;
    if (
      !b ||
      typeof b !== 'object' ||
      !['executing_request', 'registered_connection', 'desktop_owner', 'bootstrap'].includes(
        b.kind,
      ) ||
      (b.pid !== undefined && (!Number.isSafeInteger(b.pid) || b.pid < 1))
    )
      return;
    blocker = { kind: b.kind, ...(b.pid !== undefined ? { pid: b.pid } : {}) };
  }
  return {
    ...(blocker ? { blocker } : {}),
    code: v.code,
    phase: v.phase,
    delivery: v.delivery,
    cleanup: v.cleanup,
    recovery: v.recovery,
    correlationID: v.correlationID,
  };
}
export function errorResult(error: unknown) {
  const failure =
    error instanceof ControlFailure
      ? error
      : controlFailure(
          'transport_failure',
          'transport',
          'Computer-use request failed; inspect the connection before retrying uncertain input.',
          'reconnect',
          'unknown',
          'unconfirmed',
        );
  return {
    isError: true,
    content: [{ type: 'text' as const, text: failure.message }],
    structuredContent: { error: failure.issue },
  };
}
