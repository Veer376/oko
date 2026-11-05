import { MAX_IMAGE_BYTES } from '../shared/resource-limits.js';
/** Validates emitted image bytes; never trusts caller-declared MIME alone. */
export function imageOutput(
  value: string | Uint8Array | { bytes: Uint8Array; mimeType?: string },
): { type: 'image'; mimeType: string; data: string } {
  let bytes: Buffer;
  let declaredType: string | undefined;
  if (typeof value === 'string') {
    // Reject oversized base64 input before applying the data-URL regex or decoding.
    if (value.length > 4 * Math.ceil(MAX_IMAGE_BYTES / 3) + 32)
      throw new Error('Image exceeds byte limit');
    const match = /^data:(image\/(?:png|jpeg|webp));base64,([A-Za-z0-9+/]*={0,2})$/.exec(value);
    if (!match || match[2]!.length % 4 !== 0) {
      throw new Error(
        'emitImage requires PNG/JPEG/WebP bytes or a base64 data URL; file and network URLs need a host asset resolver',
      );
    }
    if (match[2]!.length > 4 * Math.ceil(MAX_IMAGE_BYTES / 3))
      throw new Error('Image exceeds byte limit');
    declaredType = match[1];
    bytes = Buffer.from(match[2]!, 'base64');
  } else {
    const raw = ArrayBuffer.isView(value) ? value : value?.bytes;
    if (
      !raw ||
      !ArrayBuffer.isView(raw) ||
      Object.prototype.toString.call(raw) !== '[object Uint8Array]'
    ) {
      throw new Error('emitImage expects image bytes, a data URL, or {bytes, mimeType}');
    }
    if (raw.byteLength > MAX_IMAGE_BYTES) throw new Error('Image exceeds byte limit');
    bytes = Buffer.from(raw.buffer, raw.byteOffset, raw.byteLength);
    declaredType = 'mimeType' in value ? value.mimeType : undefined;
  }
  if (bytes.byteLength > MAX_IMAGE_BYTES) throw new Error('Image exceeds byte limit');
  const mimeType = bytes.subarray(0, 8).equals(Buffer.from([137, 80, 78, 71, 13, 10, 26, 10]))
    ? 'image/png'
    : bytes[0] === 255 && bytes[1] === 216 && bytes[2] === 255
      ? 'image/jpeg'
      : bytes.toString('ascii', 0, 4) === 'RIFF' && bytes.toString('ascii', 8, 12) === 'WEBP'
        ? 'image/webp'
        : undefined;
  if (!mimeType || (declaredType !== undefined && declaredType !== mimeType)) {
    throw new Error(
      'emitImage requires recognized PNG/JPEG/WebP bytes matching the declared MIME type',
    );
  }
  return { type: 'image', mimeType, data: bytes.toString('base64') };
}
