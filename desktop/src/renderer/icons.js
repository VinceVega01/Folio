window.FolioIcons = {
  symbolMap: {
    'sparkles.rectangle.stack': '✨',
    'book.closed': '📕',
    'wand.and.stars': '🪄',
    'magnifyingglass': '🔍',
    'rectangle.grid.2x2': '💬',
    'text.book.closed': '📖',
    'teddybear': '🧸',
    'lightbulb': '💡',
    'clock.arrow.circlepath': '🏛',
    'books.vertical': '📚',
    'folder': '📁',
    'star.fill': '⭐',
    'heart.fill': '❤️',
    'bookmark.fill': '🔖',
    'sparkles': '✨',
    'flame.fill': '🔥',
    'bolt.fill': '⚡',
    'moon.stars.fill': '🌙',
    'sun.max.fill': '☀️',
    'leaf.fill': '🍃',
    'globe.europe.africa': '🌍',
    'graduationcap.fill': '🎓',
    'paintpalette.fill': '🎨',
    'music.note': '🎵',
    'film': '🎬',
    'gamecontroller.fill': '🎮',
    'cpu': '💻',
    'wrench.and.screwdriver.fill': '🔧',
    'theatermasks.fill': '🎭',
    'crown.fill': '👑',
    'pawprint.fill': '🐾',
    'gift.fill': '🎁'
  },
  get(symbolName) {
    return this.symbolMap[symbolName] || '📚';
  }
};
