import { Runtime as ProductionRuntime } from '../dist/runtime/runtime.js';

// Evaluator/lifecycle tests use a synthetic pre-authorized window. Binding is
// metadata-only; faults and receipts still come from each test's input provider.
// Real binding/snapshot behavior is covered with UpstreamNativeProvider tests.
export class Runtime extends ProductionRuntime {
  constructor(provider, ...args) {
    super(
      {
        call(method, args, context) {
          if (method === 'get_app')
            return { handle: args.app, pid: 9, windowId: 11, title: 'Fixture', capabilities: {} };
          return provider.call(method, args, context);
        },
        revoke: provider.revoke?.bind(provider),
        close: provider.close?.bind(provider),
      },
      ...args,
    );
  }
}
