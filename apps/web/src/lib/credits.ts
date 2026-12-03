/**
 * Every work that appears in the site's app screenshots (static/shots). Screenshots may only show works listed
 * here: public domain, or under a Creative Commons licence that allows it. Keep this in sync with
 * scripts/gen-shots.mjs.
 */
export type Credit = {
  title: string;
  year: string;
  author: string;
  licence: string;
  licenceUrl: string | null;
  url: string;
  note?: string;
};

const ccBy = (v: string) => `https://creativecommons.org/licenses/by/${v}/`;

export const credits: { group: string; items: Credit[] }[] = [
  {
    group: 'Comics',
    items: [
      {
        title: 'Pepper&Carrot',
        year: '2014–',
        author: 'David Revoy',
        licence: 'CC BY 4.0',
        licenceUrl: ccBy('4.0'),
        url: 'https://www.peppercarrot.com',
        note: 'Episode art, pages and covers. French, Japanese, Spanish, German, Italian, Portuguese and Russian translations by the Pepper&Carrot community.',
      },
      {
        title: 'Little Nemo in Slumberland',
        year: '1905',
        author: 'Winsor McCay',
        licence: 'Public domain',
        licenceUrl: null,
        url: 'https://commons.wikimedia.org/wiki/Category:Little_Nemo_in_Slumberland,_1905',
        note: 'Sunday pages from the New York Herald, scans from Wikimedia Commons.',
      },
      {
        title: 'Dream of the Rarebit Fiend',
        year: '1905',
        author: 'Winsor McCay',
        licence: 'Public domain',
        licenceUrl: null,
        url: 'https://commons.wikimedia.org/wiki/File:Dream_of_the_Rarebit_Fiend_1905-01-28.jpg',
      },
      {
        title: 'Krazy Kat',
        year: '1913–1944',
        author: 'George Herriman',
        licence: 'Public domain',
        licenceUrl: null,
        url: 'https://commons.wikimedia.org/wiki/File:Krazy_Kat_and_Ignatz_1.png',
      },
      {
        title: 'Buster Brown',
        year: '1902',
        author: 'R. F. Outcault',
        licence: 'Public domain',
        licenceUrl: null,
        url: 'https://commons.wikimedia.org/wiki/File:Buster_Brown_et_Tige.png',
      },
      {
        title: 'Mutt and Jeff',
        year: '1918',
        author: 'Bud Fisher',
        licence: 'Public domain',
        licenceUrl: null,
        url: 'https://commons.wikimedia.org/wiki/File:MuttandJeffAdvertisement.jpg',
      },
    ],
  },
  {
    group: 'Films (Blender open movies)',
    items: [
      {
        title: 'Big Buck Bunny',
        year: '2008',
        author: 'Blender Foundation (Sacha Goedegebure)',
        licence: 'CC BY 3.0',
        licenceUrl: ccBy('3.0'),
        url: 'https://peach.blender.org',
        note: 'Played from Mux’s public HLS test stream. Subtitle line from OpenSubtitles.',
      },
      {
        title: 'Sintel',
        year: '2010',
        author: 'Blender Foundation (Colin Levy)',
        licence: 'CC BY 3.0',
        licenceUrl: ccBy('3.0'),
        url: 'https://durian.blender.org',
      },
      {
        title: 'Tears of Steel',
        year: '2012',
        author: 'Blender Foundation (Ian Hubert)',
        licence: 'CC BY 3.0',
        licenceUrl: ccBy('3.0'),
        url: 'https://mango.blender.org',
      },
      {
        title: 'Elephants Dream',
        year: '2006',
        author: 'Orange Open Movie Project, Blender Foundation (Bassam Kurdali)',
        licence: 'CC BY 2.5',
        licenceUrl: ccBy('2.5'),
        url: 'https://orange.blender.org',
      },
      {
        title: 'Cosmos Laundromat: First Cycle',
        year: '2015',
        author: 'Blender Institute (Mathieu Auvray)',
        licence: 'CC BY 4.0',
        licenceUrl: ccBy('4.0'),
        url: 'https://studio.blender.org/films/cosmos-laundromat/',
      },
      {
        title: 'Spring',
        year: '2019',
        author: 'Blender Animation Studio (Andy Goralczyk)',
        licence: 'CC BY 4.0',
        licenceUrl: ccBy('4.0'),
        url: 'https://studio.blender.org/films/spring/',
      },
      {
        title: 'Sprite Fright',
        year: '2021',
        author: 'Blender Studio (Matthew Luhn, Hjalti Hjálmarsson)',
        licence: 'CC BY 4.0',
        licenceUrl: ccBy('4.0'),
        url: 'https://studio.blender.org/films/sprite-fright/',
      },
      {
        title: 'Caminandes: Llama Drama',
        year: '2013',
        author: 'Blender Foundation (Pablo Vazquez)',
        licence: 'CC BY 3.0',
        licenceUrl: ccBy('3.0'),
        url: 'https://www.caminandes.com',
      },
    ],
  },
];
