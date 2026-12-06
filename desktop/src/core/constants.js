const GITHUB_OWNER = 'VinceVega01';
const GITHUB_REPO = 'Folio';
const REPOSITORY_URL = `https://github.com/${GITHUB_OWNER}/${GITHUB_REPO}`;
const RELEASES_PAGE_URL = `${REPOSITORY_URL}/releases`;
const LATEST_RELEASE_API_URL = `https://api.github.com/repos/${GITHUB_OWNER}/${GITHUB_REPO}/releases/latest`;
const FEEDBACK_URL = 'https://forms.gle/VXrBhvydxaypX7k47';

const CATEGORY_COLORS = {
  pink: { key: 'pink', displayName: 'Pink', hex: '#e64773' },
  blue: { key: 'blue', displayName: 'Blau', hex: '#3d80d9' },
  purple: { key: 'purple', displayName: 'Violett', hex: '#8c57e0' },
  orange: { key: 'orange', displayName: 'Orange', hex: '#d96b29' },
  amber: { key: 'amber', displayName: 'Bernstein', hex: '#eb9e1f' },
  teal: { key: 'teal', displayName: 'Türkis', hex: '#2ea8b8' },
  green: { key: 'green', displayName: 'Grün', hex: '#5cbd3d' },
  emerald: { key: 'emerald', displayName: 'Smaragd', hex: '#38a66b' },
  brown: { key: 'brown', displayName: 'Braun', hex: '#9e754d' },
  gray: { key: 'gray', displayName: 'Grau', hex: '#7a808a' },
  red: { key: 'red', displayName: 'Rot', hex: '#d63d3d' },
  indigo: { key: 'indigo', displayName: 'Indigo', hex: '#575cd6' }
};

const BUILT_IN_CATEGORIES = [
  {
    id: 'manga',
    name: 'Manga',
    shortName: 'Manga',
    symbolName: 'sparkles.rectangle.stack',
    colorKey: 'pink',
    isBuiltIn: true
  },
  {
    id: 'roman',
    name: 'Roman',
    shortName: 'Roman',
    symbolName: 'book.closed',
    colorKey: 'blue',
    isBuiltIn: true
  },
  {
    id: 'fantasy_scifi',
    name: 'Fantasy & Sci-Fi',
    shortName: 'Fantasy/Sci-Fi',
    symbolName: 'wand.and.stars',
    colorKey: 'purple',
    isBuiltIn: true
  },
  {
    id: 'krimi_thriller',
    name: 'Krimi & Thriller',
    shortName: 'Krimi/Thriller',
    symbolName: 'magnifyingglass',
    colorKey: 'orange',
    isBuiltIn: true
  },
  {
    id: 'comic',
    name: 'Comic & Graphic Novel',
    shortName: 'Comic',
    symbolName: 'rectangle.grid.2x2',
    colorKey: 'amber',
    isBuiltIn: true
  },
  {
    id: 'light_novel',
    name: 'Light Novel',
    shortName: 'Light Novel',
    symbolName: 'text.book.closed',
    colorKey: 'teal',
    isBuiltIn: true
  },
  {
    id: 'kinderbuch',
    name: 'Kinderbuch',
    shortName: 'Kinderbuch',
    symbolName: 'teddybear',
    colorKey: 'green',
    isBuiltIn: true
  },
  {
    id: 'sachbuch',
    name: 'Sachbuch & Ratgeber',
    shortName: 'Sachbuch',
    symbolName: 'lightbulb',
    colorKey: 'emerald',
    isBuiltIn: true
  },
  {
    id: 'biografie_geschichte',
    name: 'Biografie & Geschichte',
    shortName: 'Biografie',
    symbolName: 'clock.arrow.circlepath',
    colorKey: 'brown',
    isBuiltIn: true
  },
  {
    id: 'sonstiges',
    name: 'Sonstiges',
    shortName: 'Sonstiges',
    symbolName: 'books.vertical',
    colorKey: 'gray',
    isBuiltIn: true
  }
];

const CURATED_SYMBOLS = [
  'folder', 'star.fill', 'heart.fill', 'bookmark.fill',
  'book.closed', 'books.vertical', 'sparkles', 'flame.fill',
  'bolt.fill', 'moon.stars.fill', 'sun.max.fill', 'leaf.fill',
  'globe.europe.africa', 'graduationcap.fill', 'paintpalette.fill', 'music.note',
  'film', 'gamecontroller.fill', 'cpu', 'wrench.and.screwdriver.fill',
  'theatermasks.fill', 'crown.fill', 'pawprint.fill', 'gift.fill'
];

const BOOK_ORDER_STORES = [
  {
    id: 'amazon',
    displayName: 'Amazon.de',
    shortName: 'Amazon',
    subtitle: 'Schnelle Suche (Bücher), Neu & Gebraucht'
  },
  {
    id: 'thalia',
    displayName: 'Thalia.de',
    shortName: 'Thalia',
    subtitle: 'Deutscher Buchhandel & Filialabholung'
  },
  {
    id: 'hugendubel',
    displayName: 'Hugendubel.de',
    shortName: 'Hugendubel',
    subtitle: 'Deutscher Buchhandel'
  },
  {
    id: 'medimops',
    displayName: 'Medimops (Gebraucht)',
    shortName: 'Medimops',
    subtitle: 'Ideal für vergriffene & günstige Bände'
  },
  {
    id: 'genialokal',
    displayName: 'Genialokal (Buchladen)',
    shortName: 'Buchladen',
    subtitle: 'Lokale Buchhandlungen unterstützen'
  }
];

const LOOKUP_STATUS_LABELS = {
  resolved: 'Erkannt',
  pending: 'Lädt …',
  needs_review: 'Prüfen',
  manual: 'Manuell'
};

module.exports = {
  GITHUB_OWNER,
  GITHUB_REPO,
  REPOSITORY_URL,
  RELEASES_PAGE_URL,
  LATEST_RELEASE_API_URL,
  FEEDBACK_URL,
  CATEGORY_COLORS,
  BUILT_IN_CATEGORIES,
  CURATED_SYMBOLS,
  BOOK_ORDER_STORES,
  LOOKUP_STATUS_LABELS
};
