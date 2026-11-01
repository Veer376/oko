// Inspect supported native screenshot headers without decoding or executing content.
export function imageDimensions(bytes) {
  if (!(bytes instanceof Uint8Array)) throw new Error('Expected screenshot bytes');
  const u32 = (offset) =>
    new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength).getUint32(offset);
  if (
    bytes.length >= 24 &&
    [137, 80, 78, 71, 13, 10, 26, 10].every((value, index) => bytes[index] === value)
  )
    return { format: 'png', width: u32(16), height: u32(20) };
  if (bytes.length >= 4 && bytes[0] === 255 && bytes[1] === 216) {
    let offset = 2;
    while (offset < bytes.length) {
      if (bytes[offset++] !== 255) throw new Error('Malformed JPEG marker');
      while (bytes[offset] === 255) offset++;
      const marker = bytes[offset++];
      if (marker === 217 || marker === 218) break;
      if (marker === 1 || (marker >= 208 && marker <= 215)) continue;
      if (offset + 2 > bytes.length) break;
      const length = (bytes[offset] << 8) | bytes[offset + 1];
      if (length < 2 || offset + length > bytes.length) throw new Error('Truncated JPEG segment');
      if ([192, 193, 194, 195, 197, 198, 199, 201, 202, 203, 205, 206, 207].includes(marker)) {
        if (length < 7) throw new Error('Truncated JPEG frame');
        return {
          format: 'jpeg',
          width: (bytes[offset + 5] << 8) | bytes[offset + 6],
          height: (bytes[offset + 3] << 8) | bytes[offset + 4],
        };
      }
      offset += length;
    }
    throw new Error('JPEG frame dimensions unavailable');
  }
  throw new Error('Unsupported screenshot encoding; dimensions are unknown');
}
