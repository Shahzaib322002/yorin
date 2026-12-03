/**
 * The theme palettes, ported 1:1 from `apps/ios/App/Theme/AppTheme.swift` (TachiyomiJ2K's themes plus
 * Aidoku and Blue Tako), with one desktop addition: `yorin`, the Crescent O brand palette, as the default.
 * Shaped so it can later be generated from `contracts/design/tokens.json`.
 */

export type Palette = {
  primary: string;
  secondary: string;
  onPrimary: string;
  background: string;
  onSurface: string;
};

export type PaletteId =
  | 'yorin'
  | 'tachiyomi'
  | 'aidoku'
  | 'springAndDusk'
  | 'strawberries'
  | 'tealAndSapphire'
  | 'lavender'
  | 'tokyoNight'
  | 'tako'
  | 'blueTako'
  | 'yinAndYang'
  | 'lime'
  | 'yotsuba';

export type PaletteDef = {
  id: PaletteId;
  lightName: string;
  darkName: string;
  light: Palette;
  /** Absent when the theme is light only (Yotsuba). */
  dark?: Palette;
};

const p = (primary: string, secondary: string, onPrimary: string, background: string, onSurface: string) => ({
  primary,
  secondary,
  onPrimary,
  background,
  onSurface,
});

export const palettes: PaletteDef[] = [
  {
    id: 'yorin',
    lightName: 'Moonlit',
    darkName: 'Night ring',
    light: p('#3436A0', '#1E1F55', '#FFFFFF', '#F6F1E6', '#16173A'),
    dark: p('#FFC27A', '#F3EAD3', '#1E1F55', '#0F1030', '#F6F1E6'),
  },
  {
    id: 'tachiyomi',
    lightName: 'White',
    darkName: 'Dark',
    light: p('#1C67E9', '#0D2F68', '#FFFFFF', '#F2F2F2', '#000000'),
    dark: p('#3399FF', '#CCE5FF', '#071D39', '#1C1C1D', '#FFFFFF'),
  },
  {
    id: 'aidoku',
    lightName: 'Aidoku',
    darkName: 'Aidoku',
    light: p('#FF2D55', '#8C1A30', '#FFFFFF', '#F2F2F7', '#000000'),
    dark: p('#FF375F', '#FFB3C1', '#FFFFFF', '#000000', '#FFFFFF'),
  },
  {
    id: 'springAndDusk',
    lightName: 'Spring blossom',
    darkName: 'Midnight dusk',
    light: p('#C43C97', '#4C163A', '#FFFFFF', '#F7F4F8', '#000000'),
    dark: p('#F02475', '#FFC1DA', '#370318', '#16151D', '#FFFFFF'),
  },
  {
    id: 'strawberries',
    lightName: 'Strawberry daiquiri',
    darkName: 'Chocolate strawberries',
    light: p('#D52946', '#68101F', '#FFFFFF', '#F2F2F2', '#000000'),
    dark: p('#CC4444', '#F9BAB2', '#FFFFFF', '#1A1716', '#FFFFFF'),
  },
  {
    id: 'tealAndSapphire',
    lightName: 'Teal & turquoise',
    darkName: 'Sapphire dusk',
    light: p('#05B1A4', '#12524B', '#000000', '#E8F2F2', '#000000'),
    dark: p('#589AB8', '#B5EBFF', '#02212C', '#14191B', '#FFFFFF'),
  },
  {
    id: 'lavender',
    lightName: 'Lavender',
    darkName: 'Violet',
    light: p('#7B46AF', '#4D2078', '#EDE2FF', '#EDE2FF', '#000000'),
    dark: p('#A177FF', '#C3A8FD', '#111129', '#111129', '#FFFFFF'),
  },
  {
    id: 'tokyoNight',
    lightName: 'Tokyo light',
    darkName: 'Tokyo night',
    light: p('#007197', '#006A83', '#FFFFFF', '#E1E2E7', '#000000'),
    dark: p('#82AAFF', '#C8F3FF', '#1B1D2B', '#222436', '#FFFFFF'),
  },
  {
    id: 'tako',
    lightName: 'Tako',
    darkName: 'Tako',
    light: p('#66577E', '#3F2B49', '#F3B375', '#F2EDF7', '#000000'),
    dark: p('#F3B375', '#F4D1AF', '#242431', '#21212E', '#FFFFFF'),
  },
  {
    id: 'blueTako',
    lightName: 'Blue Tako',
    darkName: 'Blue Tako',
    light: p('#2F5FA8', '#1B3A6B', '#D6E8FF', '#EBF0F8', '#000000'),
    dark: p('#6AA8FF', '#BFDBFF', '#0B1E3A', '#1E2332', '#FFFFFF'),
  },
  {
    id: 'yinAndYang',
    lightName: 'Yang',
    darkName: 'Yin',
    light: p('#000000', '#000000', '#FFFFFF', '#F2F2F2', '#000000'),
    dark: p('#FFFFFF', '#FFFFFF', '#000000', '#1C1C1D', '#FFFFFF'),
  },
  {
    id: 'lime',
    lightName: 'Lime time',
    darkName: 'Flat lime',
    light: p('#12803B', '#065124', '#FFFFFF', '#E9EFEB', '#000000'),
    dark: p('#7CF7A5', '#CBFFE0', '#043314', '#202125', '#FFFFFF'),
  },
  {
    id: 'yotsuba',
    lightName: 'Yotsuba',
    darkName: 'Yotsuba',
    light: p('#AE3200', '#4E1E0A', '#FFFFFF', '#F2F2F2', '#000000'),
  },
];

export function paletteDef(id: PaletteId): PaletteDef {
  return palettes.find((d) => d.id === id) ?? palettes[0]!;
}

/** The palette for one mode, as `AppTheme.palette(dark:amoled:)`: light-only themes stay light. */
export function resolvePalette(id: PaletteId, dark: boolean, black = false): Palette {
  const def = paletteDef(id);
  const base = dark && def.dark ? def.dark : def.light;
  return dark && black ? { ...base, background: '#000000' } : base;
}
