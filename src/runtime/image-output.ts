/** Validates emitted image bytes; never trusts caller-declared MIME alone. */
export function imageOutput(
  value: string | Uint8Array | { bytes: Uint8Array; mimeType?: string },
): { type: 'image'; mimeType: string; data: string } {
  let bytes: Buffer;
  let declaredType: string | undefined;
  if (typeof value === 'string') {
    const match = /^data:(image\/(?:png|jpeg|webp));base64,([A-Za-z0-9+/]*={0,2})$/.exec(value);
    if (!match || match[2]!.length % 4 !== 0) {
      throw new Error(
        'emitImage requires PNG/JPEG/WebP bytes or a base64 data URL; file and network URLs need a host asset resolver',
      );
    }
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
    bytes = Buffer.from(raw.buffer, raw.byteOffset, raw.byteLength);
    declaredType = 'mimeType' in value ? value.mimeType : undefined;
  }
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
