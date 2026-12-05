<script lang="ts" module>
  import ArchiveIcon from '@lucide/svelte/icons/archive';
  import InboxIcon from '@lucide/svelte/icons/inbox';
  import LogOut from '@lucide/svelte/icons/log-out';
  import QrCode from '@lucide/svelte/icons/qr-code';
  import Send from '@lucide/svelte/icons/send';
  import Smartphone from '@lucide/svelte/icons/smartphone';
  import Users from '@lucide/svelte/icons/users';
  import ArrowDown from '@lucide/svelte/icons/arrow-down';
  import ArrowUp from '@lucide/svelte/icons/arrow-up';
  import BookmarkCheck from '@lucide/svelte/icons/bookmark-check';
  import CircleX from '@lucide/svelte/icons/circle-x';
  import EyeOff from '@lucide/svelte/icons/eye-off';
  import FolderPlus from '@lucide/svelte/icons/folder-plus';
  import FolderTree from '@lucide/svelte/icons/folder-tree';
  import Network from '@lucide/svelte/icons/network';
  import Server from '@lucide/svelte/icons/server';
  import Globe from '@lucide/svelte/icons/globe';
  import GripVertical from '@lucide/svelte/icons/grip-vertical';
  import ListChecks from '@lucide/svelte/icons/list-checks';
  import Pencil from '@lucide/svelte/icons/pencil';
  import Puzzle from '@lucide/svelte/icons/puzzle';
  import RotateCcwClock from '@lucide/svelte/icons/rotate-ccw-clock';
  import SquareCheck from '@lucide/svelte/icons/square-check';
  import TriangleAlert from '@lucide/svelte/icons/triangle-exclamation-point';
  import ArrowDownToLine from '@lucide/svelte/icons/arrow-down-to-line';
  import ArrowUpDown from '@lucide/svelte/icons/arrow-up-down';
  import BadgeCheck from '@lucide/svelte/icons/badge-check';
  import Bell from '@lucide/svelte/icons/bell';
  import Book from '@lucide/svelte/icons/book';
  import BookOpen from '@lucide/svelte/icons/book-open';
  import Bookmark from '@lucide/svelte/icons/bookmark';
  import Calendar from '@lucide/svelte/icons/calendar';
  import Check from '@lucide/svelte/icons/check';
  import ChevronDown from '@lucide/svelte/icons/chevron-down';
  import ChevronLeft from '@lucide/svelte/icons/chevron-left';
  import ChevronRight from '@lucide/svelte/icons/chevron-right';
  import CircleCheckBig from '@lucide/svelte/icons/circle-check-big';
  import CirclePause from '@lucide/svelte/icons/circle-pause';
  import CirclePlay from '@lucide/svelte/icons/circle-play';
  import Clapperboard from '@lucide/svelte/icons/clapperboard';
  import Clock from '@lucide/svelte/icons/clock';
  import Cloud from '@lucide/svelte/icons/cloud';
  import Command from '@lucide/svelte/icons/command';
  import Compass from '@lucide/svelte/icons/compass';
  import Copy from '@lucide/svelte/icons/copy';
  import Download from '@lucide/svelte/icons/download';
  import Ellipsis from '@lucide/svelte/icons/ellipsis';
  import ExternalLink from '@lucide/svelte/icons/external-link';
  import Eye from '@lucide/svelte/icons/eye';
  import Film from '@lucide/svelte/icons/film';
  import Flame from '@lucide/svelte/icons/flame';
  import FolderOpen from '@lucide/svelte/icons/folder-open';
  import Gauge from '@lucide/svelte/icons/gauge';
  import Gift from '@lucide/svelte/icons/gift';
  import HardDrive from '@lucide/svelte/icons/hard-drive';
  import Headphones from '@lucide/svelte/icons/headphones';
  import Heart from '@lucide/svelte/icons/heart';
  import House from '@lucide/svelte/icons/house';
  import Info from '@lucide/svelte/icons/info';
  import Keyboard from '@lucide/svelte/icons/keyboard';
  import Languages from '@lucide/svelte/icons/languages';
  import Layers from '@lucide/svelte/icons/layers';
  import LayoutGrid from '@lucide/svelte/icons/layout-grid';
  import LibraryBig from '@lucide/svelte/icons/library-big';
  import Link from '@lucide/svelte/icons/link';
  import List from '@lucide/svelte/icons/list';
  import ListFilter from '@lucide/svelte/icons/list-filter';
  import Lock from '@lucide/svelte/icons/lock';
  import Maximize2 from '@lucide/svelte/icons/maximize-2';
  import Minus from '@lucide/svelte/icons/minus';
  import Monitor from '@lucide/svelte/icons/monitor';
  import Moon from '@lucide/svelte/icons/moon';
  import Palette from '@lucide/svelte/icons/palette';
  import PanelLeft from '@lucide/svelte/icons/panel-left';
  import Pause from '@lucide/svelte/icons/pause';
  import Play from '@lucide/svelte/icons/play';
  import Plus from '@lucide/svelte/icons/plus';
  import Popcorn from '@lucide/svelte/icons/popcorn';
  import RefreshCw from '@lucide/svelte/icons/refresh-cw';
  import Rocket from '@lucide/svelte/icons/rocket';
  import RotateCw from '@lucide/svelte/icons/rotate-cw';
  import Search from '@lucide/svelte/icons/search';
  import Settings from '@lucide/svelte/icons/settings';
  import Share from '@lucide/svelte/icons/share';
  import ShieldCheck from '@lucide/svelte/icons/shield-check';
  import SlidersHorizontal from '@lucide/svelte/icons/sliders-horizontal';
  import Sparkles from '@lucide/svelte/icons/sparkles';
  import Speaker from '@lucide/svelte/icons/speaker';
  import Square from '@lucide/svelte/icons/square';
  import Star from '@lucide/svelte/icons/star';
  import Sun from '@lucide/svelte/icons/sun';
  import Tag from '@lucide/svelte/icons/tag';
  import Trash from '@lucide/svelte/icons/trash';
  import TrendingUp from '@lucide/svelte/icons/trending-up';
  import Tv from '@lucide/svelte/icons/tv';
  import Upload from '@lucide/svelte/icons/upload';
  import User from '@lucide/svelte/icons/user';
  import Volume2 from '@lucide/svelte/icons/volume-2';
  import WandSparkles from '@lucide/svelte/icons/wand-sparkles';
  import X from '@lucide/svelte/icons/x';

  /** One stroke family (Lucide, ISC). Names are ours, so call sites stay stable if an icon changes. */
  export const icons = {
    archive: ArchiveIcon,
    downloads: ArrowDownToLine,
    sort: ArrowUpDown,
    verified: BadgeCheck,
    updates: Bell,
    book: Book,
    manga: BookOpen,
    bookmark: Bookmark,
    calendar: Calendar,
    check: Check,
    'chevron-down': ChevronDown,
    back: ChevronLeft,
    forward: ChevronRight,
    'check-circle': CircleCheckBig,
    'pause-circle': CirclePause,
    'play-circle': CirclePlay,
    movies: Clapperboard,
    clock: Clock,
    cloud: Cloud,
    command: Command,
    discover: Compass,
    copy: Copy,
    download: Download,
    more: Ellipsis,
    external: ExternalLink,
    eye: Eye,
    film: Film,
    flame: Flame,
    folder: FolderOpen,
    gauge: Gauge,
    gift: Gift,
    storage: HardDrive,
    headphones: Headphones,
    heart: Heart,
    home: House,
    info: Info,
    keyboard: Keyboard,
    language: Languages,
    layers: Layers,
    grid: LayoutGrid,
    library: LibraryBig,
    link: Link,
    list: List,
    filter: ListFilter,
    lock: Lock,
    maximize: Maximize2,
    minus: Minus,
    monitor: Monitor,
    moon: Moon,
    palette: Palette,
    sidebar: PanelLeft,
    pause: Pause,
    play: Play,
    plus: Plus,
    popcorn: Popcorn,
    refresh: RefreshCw,
    rocket: Rocket,
    retry: RotateCw,
    search: Search,
    settings: Settings,
    share: Share,
    shield: ShieldCheck,
    sliders: SlidersHorizontal,
    sparkles: Sparkles,
    square: Square,
    star: Star,
    sun: Sun,
    tag: Tag,
    trash: Trash,
    trending: TrendingUp,
    anime: Tv,
    tv: Tv,
    speaker: Speaker,
    volume: Volume2,
    upload: Upload,
    user: User,
    users: Users,
    phone: Smartphone,
    qr: QrCode,
    send: Send,
    inbox: InboxIcon,
    'log-out': LogOut,
    wand: WandSparkles,
    'arrow-down': ArrowDown,
    'arrow-up': ArrowUp,
    'bookmark-check': BookmarkCheck,
    'circle-x': CircleX,
    'eye-off': EyeOff,
    'folder-plus': FolderPlus,
    'folder-tree': FolderTree,
    network: Network,
    server: Server,
    globe: Globe,
    grip: GripVertical,
    'list-checks': ListChecks,
    pencil: Pencil,
    puzzle: Puzzle,
    history: RotateCcwClock,
    'square-check': SquareCheck,
    alert: TriangleAlert,
    close: X,
  } as const;

  export type IconName = keyof typeof icons;
</script>

<script lang="ts">
  let {
    name,
    size = 18,
    stroke = 1.75,
    fill = false,
    class: className = '',
  }: { name: IconName | string; size?: number; stroke?: number; fill?: boolean; class?: string } = $props();

  const Cmp = $derived(icons[name as IconName] ?? Square);
</script>

<Cmp
  {size}
  strokeWidth={stroke}
  class="yorin-icon {className}"
  fill={fill ? 'currentColor' : 'none'}
  aria-hidden="true"
/>
