const MANGA_PUBLISHERS = [
  'carlsen manga', 'tokyopop', 'egmont manga', 'ema', 'kazé', 'kaze',
  'crunchyroll', 'altraverse', 'panini manga', 'manga cult', 'hayabusa',
  'dokico', 'dani books', 'shonen jump', 'viz media', 'kodansha',
  'shueisha', 'shogakukan', 'square enix', 'hakusensha', 'seven seas',
  'yen press', 'vertical', 'tokyopop deutschland', 'papertoons', 'manlin', 'chinabooks'
];

const CHILDRENS_PUBLISHERS = [
  'oetinger', 'friedrich oetinger', 'ravensburger', 'thienemann', 'esslinger',
  'loewe', 'arsedition', 'ars edition', 'coppenrath', 'nordsüd', 'nordsued',
  'minedition', 'bohem', 'tulipan', 'moritz', 'magellan', 'ueberreuter',
  'dtv junior', 'carlsen kinderbuch', 'beltz & gelberg', 'beltz und gelberg',
  'fischer sauerländer', 'sauerländer', 'cbj', 'cbt', 'kosmos kinder',
  'schneiderbuch', 'tessloff', 'was ist was', 'gerstenberg', 'kinderbuchverlag'
];

const CHILDRENS_KEYWORDS = [
  'bilderbuch', 'kinderbuch', 'jugendbuch', 'erstleser', 'leseanfänger',
  'vorlesebuch', 'pappbilderbuch', 'kinder- und jugendliteratur',
  'ab 3 jahren', 'ab 4 jahren', 'ab 5 jahren', 'ab 6 jahren',
  'ab 7 jahren', 'ab 8 jahren', 'ab 9 jahren', 'ab 10 jahren',
  'sachbuch für kinder', 'wimmelbuch', 'märchenbuch', 'children\'s book', 'picture book'
];

function classify({
  title = '',
  subtitle = '',
  publisher = '',
  subjects = [],
  ddc = '',
  dnbGroup = ''
} = {}) {
  const pubLower = String(publisher || '').toLowerCase();
  const titleLower = `${title} ${subtitle}`.toLowerCase();
  const subjLower = (Array.isArray(subjects) ? subjects : []).join(' | ').toLowerCase();
  const combined = `${titleLower} ${subjLower} ${pubLower}`;

  // 1. Light Novel
  if (
    combined.includes('light novel') ||
    subjLower.includes('light novels') ||
    (pubLower.includes('dokico') && titleLower.includes('novel')) ||
    (pubLower.includes('j-novel'))
  ) {
    return 'light_novel';
  }

  // 2. Manga
  if (
    subjLower.includes('manga') ||
    titleLower.includes('(manga)') ||
    MANGA_PUBLISHERS.some((p) => pubLower.includes(p)) ||
    (combined.includes('shonen') || combined.includes('shojo') || combined.includes('seinen') || combined.includes('josei') || combined.includes('manhwa') || combined.includes('manhua'))
  ) {
    return 'manga';
  }

  // 3. Comic & Graphic Novel
  if (
    subjLower.includes('comic') ||
    subjLower.includes('graphic novel') ||
    titleLower.includes('graphic novel') ||
    pubLower.includes('splitter') ||
    pubLower.includes('panini comics') ||
    pubLower.includes('ehapa') ||
    pubLower.includes('marvel') ||
    pubLower.includes('dc comics') ||
    pubLower.includes('reprodukt') ||
    pubLower.includes('avant-verlag') ||
    combined.includes('asterix') ||
    combined.includes('lustiges taschenbuch') ||
    combined.includes('tim und struppi')
  ) {
    return 'comic';
  }

  // 4. Kinderbuch (including DNB Sachgruppe K)
  if (
    String(dnbGroup || '').toUpperCase().startsWith('K') ||
    CHILDRENS_PUBLISHERS.some((p) => pubLower.includes(p)) ||
    CHILDRENS_KEYWORDS.some((k) => combined.includes(k))
  ) {
    return 'kinderbuch';
  }

  // 5. Fantasy & Sci-Fi
  if (
    subjLower.includes('fantasy') ||
    subjLower.includes('science fiction') ||
    subjLower.includes('science-fiction') ||
    subjLower.includes('sci-fi') ||
    subjLower.includes('dystop') ||
    subjLower.includes('high fantasy') ||
    subjLower.includes('urban fantasy') ||
    pubLower.includes('hobbit presse') ||
    pubLower.includes('tor ') ||
    pubLower.includes('piper fantasy')
  ) {
    return 'fantasy_scifi';
  }

  // 6. Krimi & Thriller
  if (
    subjLower.includes('krimi') ||
    subjLower.includes('kriminal') ||
    subjLower.includes('thriller') ||
    subjLower.includes('mystery') ||
    subjLower.includes('detektiv') ||
    subjLower.includes('crime') ||
    titleLower.includes('krimi') ||
    titleLower.includes('thriller')
  ) {
    return 'krimi_thriller';
  }

  // 7. Biografie & Geschichte
  if (
    subjLower.includes('biografie') ||
    subjLower.includes('biographie') ||
    subjLower.includes('biography') ||
    subjLower.includes('autobiograf') ||
    subjLower.includes('memoi') ||
    subjLower.includes('geschichte') ||
    subjLower.includes('history') ||
    String(ddc || '').startsWith('9')
  ) {
    return 'biografie_geschichte';
  }

  // 8. Sachbuch & Ratgeber
  const ddcFirst = String(ddc || '').trim()[0];
  if (
    ['0', '1', '2', '3', '4', '5', '6', '7'].includes(ddcFirst) ||
    subjLower.includes('ratgeber') ||
    subjLower.includes('sachbuch') ||
    subjLower.includes('lehrbuch') ||
    subjLower.includes('fachbuch') ||
    subjLower.includes('programmierung') ||
    subjLower.includes('kochen') ||
    subjLower.includes('psychologie') ||
    subjLower.includes('wirtschaft') ||
    subjLower.includes('medizin') ||
    subjLower.includes('nonfiction') ||
    subjLower.includes('non-fiction') ||
    pubLower.includes('o\'reilly') ||
    pubLower.includes('rheinwerk') ||
    pubLower.includes('springer') ||
    pubLower.includes('hanser fachbuch')
  ) {
    return 'sachbuch';
  }

  // 9. Roman / Belletristik (including DNB Sachgruppe B & DDC 8xx)
  if (
    String(dnbGroup || '').toUpperCase().startsWith('B') ||
    String(ddc || '').startsWith('8') ||
    subjLower.includes('roman') ||
    subjLower.includes('belletristik') ||
    subjLower.includes('fiction') ||
    subjLower.includes('erzählung') ||
    subjLower.includes('novelle') ||
    subjLower.includes('literatur')
  ) {
    return 'roman';
  }

  return 'sonstiges';
}

module.exports = {
  classify
};
