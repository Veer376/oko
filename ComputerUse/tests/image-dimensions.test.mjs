import test from 'node:test';
import assert from 'node:assert/strict';
import { imageDimensions } from '../scripts/image-dimensions.mjs';
test('JPEG metadata is skipped and SOF dimensions are read instead of PNG offsets', () => {
  const jpeg = Uint8Array.from([
    255, 216, 255, 224, 0, 16, 74, 70, 73, 70, 0, 1, 1, 0, 0, 72, 0, 72, 0, 0, 255, 194, 0, 8, 8, 2,
    72, 3, 192, 1, 255, 217,
  ]);
  assert.deepEqual(imageDimensions(jpeg), { format: 'jpeg', width: 960, height: 584 });
});
test('PNG byte offsets respect a sliced buffer', () => {
  const storage = new Uint8Array(64),
    png = storage.subarray(8, 40);
  png.set([137, 80, 78, 71, 13, 10, 26, 10]);
  new DataView(png.buffer, png.byteOffset, png.byteLength).setUint32(16, 960);
  new DataView(png.buffer, png.byteOffset, png.byteLength).setUint32(20, 584);
  assert.deepEqual(imageDimensions(png), { format: 'png', width: 960, height: 584 });
});
test('truncated and unsupported images remain unknown', () => {
  assert.throws(
    () => imageDimensions(Uint8Array.from([255, 216, 255, 224, 0, 16, 1])),
    /Truncated/,
  );
  assert.throws(() => imageDimensions(Uint8Array.from([82, 73, 70, 70])), /Unsupported/);
});
