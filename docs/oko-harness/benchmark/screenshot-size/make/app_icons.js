// osascript -l JavaScript app_icons.js <folder>: this Mac's own app icons as 176 px PNGs, for the Dock and the Stage Manager strip.
ObjC.import('AppKit');
const APPS = {
  Finder: '/System/Library/CoreServices/Finder.app', Safari: '/System/Cryptexes/App/System/Applications/Safari.app', Mail: '/System/Applications/Mail.app',
  Messages: '/System/Applications/Messages.app', Maps: '/System/Applications/Maps.app', Photos: '/System/Applications/Photos.app',
  FaceTime: '/System/Applications/FaceTime.app', Calendar: '/System/Applications/Calendar.app', Contacts: '/System/Applications/Contacts.app',
  Reminders: '/System/Applications/Reminders.app', Notes: '/System/Applications/Notes.app', Music: '/System/Applications/Music.app',
  Podcasts: '/System/Applications/Podcasts.app', News: '/System/Applications/News.app', Preview: '/System/Applications/Preview.app',
  'System Settings': '/System/Applications/System Settings.app', Terminal: '/System/Applications/Utilities/Terminal.app',
  Freeform: '/System/Applications/Freeform.app', Numbers: '/Applications/Numbers Creator Studio.app', Keynote: '/Applications/Keynote Creator Studio.app',
  Xcode: '/Applications/Xcode.app', Chrome: '/Applications/Google Chrome.app', TextEdit: '/System/Applications/TextEdit.app',
  'App Store': '/System/Applications/App Store.app', Weather: '/System/Applications/Weather.app',
  Trash: '/System/Library/CoreServices/CoreTypes.bundle/Contents/Resources/TrashIcon.icns',
  Folder: '/System/Library/CoreServices/CoreTypes.bundle/Contents/Resources/GenericFolderIcon.icns',
  Document: '/System/Library/CoreServices/CoreTypes.bundle/Contents/Resources/GenericDocumentIcon.icns',
};
function run([folder]) {
  let done = 0;
  for (const [name, path] of Object.entries(APPS)) {
    const image = path.endsWith('.icns') ? $.NSImage.alloc.initWithContentsOfFile(path) : $.NSWorkspace.sharedWorkspace.iconForFile(path);
    if (!image || image.isNil()) continue;
    const bitmap = $.NSBitmapImageRep.alloc.initWithBitmapDataPlanesPixelsWidePixelsHighBitsPerSampleSamplesPerPixelHasAlphaIsPlanarColorSpaceNameBytesPerRowBitsPerPixel(
      null, 176, 176, 8, 4, true, false, $.NSDeviceRGBColorSpace, 0, 0);
    $.NSGraphicsContext.saveGraphicsState;
    $.NSGraphicsContext.setCurrentContext($.NSGraphicsContext.graphicsContextWithBitmapImageRep(bitmap));
    image.drawInRect($.NSMakeRect(0, 0, 176, 176));
    $.NSGraphicsContext.restoreGraphicsState;
    bitmap.representationUsingTypeProperties($.NSBitmapImageFileTypePNG, $()).writeToFileAtomically(`${folder}/${name}.png`, true);
    done += 1;
  }
  return `${done} icons`;
}
