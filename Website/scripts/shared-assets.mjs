// Only these design assets and this brand setting are copied to the website repo.
const fonts = 'Packages/Island/Sources/IslandUI/Resources';
export const brandFile = 'Configuration/Brand.xcconfig';
export const sharedAssets = {
  'assets/signature.css': 'Design/signature.css',
  'assets/brand/mark.js': 'Design/brand/mark.js',
  'assets/brand/shapes.js': 'Design/brand/shapes.js',
  'assets/brand/favicon.svg': 'Design/brand/favicon.svg',
  'assets/brand/eyes-small.svg': 'Design/brand/eyes-small.svg',
  // Served at /share-card.png: link previews need a picture at a fixed address.
  'assets/public/share-card.png': 'Design/brand/share-card.png',
  // Served at /install.sh, the address in the install command.
  'assets/public/install.sh': 'scripts/install.sh',
  'assets/eyes/engine.js': 'Design/eyes/engine.js',
  'assets/icons/icons.js': 'Design/icons/icons.js',
  'assets/icons/search-glass.js': 'Design/icons/search-glass.js',
  ...Object.fromEntries(
    ['Geist-Regular.ttf', 'Geist-Medium.ttf', 'Geist-SemiBold.ttf', 'GeistMono-Regular.ttf']
      .map((file) => [`assets/fonts/${file}`, `${fonts}/${file}`]),
  ),
};
export const fontLicense = `${fonts}/Geist-OFL.txt`;
export const installCommand = 'curl -fsSL https://withoko.com/install.sh | bash';
export const pages = ['index.html', 'download/index.html', 'privacy/index.html', 'terms/index.html', 'licenses/index.html'];
