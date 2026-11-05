/** Limits below the Swift transport's 16 MiB maximum frame. */
export const MAX_EXECUTION_MS = 90_000;
export const MAX_CODE_BYTES = 256 * 1024;
export const MAX_TEXT_ITEM_BYTES = 128 * 1024;
export const MAX_TEXT_OUTPUT_BYTES = 1024 * 1024;
export const MAX_IMAGE_BYTES = 2 * 1024 * 1024;
export const MAX_IMAGE_OUTPUT_BYTES = 4 * 1024 * 1024;
export const MAX_IPC_BYTES = 12 * 1024 * 1024;
export const MAX_RESULT_BYTES = 8 * 1024 * 1024;
export const MAX_RPC_REQUEST_BYTES = 1024 * 1024;
export const MAX_WORKER_OLD_SPACE_MB = 256;
export const MAX_WORKER_RSS_BYTES = 512 * 1024 * 1024;

export function boundedWireBytes(value: unknown): number {
  const wire = JSON.stringify(value);
  if (wire === undefined) throw new Error('IPC payload is not serializable');
  return Buffer.byteLength(wire, 'utf8');
}
