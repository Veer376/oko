// The harness owns command processes. Computer Use has its own delivery events.
// Only source-owned terminal events can settle a tool observation.
export function toolBoundary(event: unknown, outcome?: unknown) {
  switch (event) {
    case 'toolReceived': case 'toolAdmitted': case 'computerUseToolStarted':
    case 'harnessConsentRequested': case 'harnessCommandSpawned': return 'started';
    case 'toolCompleted': case 'computerUseToolCompleted': return 'completed';
    case 'toolFailed': case 'computerUseToolFailed': case 'harnessCommandSignalled':
    case 'harnessCommandStatusUnavailable': return 'failed';
    case 'harnessCommandEnded': case 'harnessCommandNotStarted':
      switch (outcome) {
        case 'completed': return 'completed';
        case 'failed': case 'timedOut': return 'failed';
        case 'rejected': return 'rejected';
        case 'cancelled': return 'cancelled';
        default: return undefined;
      }
    default: return undefined;
  }
}
