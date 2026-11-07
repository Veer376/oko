import { z } from 'zod';

/** A host-authenticated shortcut observation, not a browser access grant.
 * Never send to model-facing code, tool arguments or ordinary diagnostics.
 */
export const trustedInvocationSchema = z
  .object({
    invocationID: z.string().uuid(),
    processID: z.number().int().positive(),
    capturedAt: z.string().datetime({ offset: true }),
    processLaunchedAt: z.string().datetime({ offset: true }),
    bundleID: z.literal('com.google.Chrome'),
    url: z
      .string()
      .url()
      .max(4096)
      .refine((value) => /^https?:\/\//.test(value)),
  })
  .strict();
export type TrustedBrowserInvocation = z.infer<typeof trustedInvocationSchema>;
