import { ConnectionState, SplitTunnelMode } from '../common/ProbeModels';
import type { AppThemeMode } from '../core/AppSettingsStore';
import type { ConnectionVerificationStage } from '../core/ConnectionDiagnostics';

export interface ThemePalette {
  isDark: boolean;
  bgCanvas: string;
  bgCard: string;
  bgCardSubtle: string;
  bgElevated: string;
  bgInput: string;
  borderHairline: string;
  borderSubtle: string;
  dividerColor: string;
  cardShadow: string;
  tabBarBg: string;
  tabPillBg: string;
  segmentedTrackBg: string;
  segmentedActiveBg: string;
  primaryBlue: string;
  buttonBlue: string;
  glowBlue: string;
  activeBlueBg: string;
  connectingBg: string;
  heroGradStart: string;
  heroGradEnd: string;
  heroIdleStart: string;
  heroIdleEnd: string;
  heroOuterGlow: string;
  heroMidGlow: string;
  iconWellBlueBg: string;
  iconWellGreenBg: string;
  iconWellPurpleBg: string;
  iconWellAmberBg: string;
  txAccent: string;
  successGreen: string;
  successBg: string;
  warnAmber: string;
  warnBg: string;
  warnBorder: string;
  errorRed: string;
  errorBg: string;
  errorBorder: string;
  textPrimary: string;
  textSecondary: string;
  textMuted: string;
  textHint: string;
  textOnAccent: string;
  haloActive: string;
  haloIdle: string;
  shadowActive: string;
  shadowIdle: string;
  chartGrid: string;
  chartAxis: string;
  chartRxStroke: string;
  chartRxFill: string;
  chartRxFillTop: string;
  chartRxFillBottom: string;
  chartTxStroke: string;
  chartTxFill: string;
  chartTxFillTop: string;
  chartTxFillBottom: string;
  chartEmptyScrim: string;
  statusBarContent: string;
  navBarContent: string;
}

/**
 * Unified flagship layout rhythm & radius grid shared across all 6 HarmonyOS ArkUI screens.
 * Keeps horizontal margins, card elevation, inner wells, pills, and >=44vp touch targets consistent.
 */
export class ThemeMetrics {
  public static readonly PAGE_H: number = 16;
  public static readonly HEADER_TOP: number = 10;
  public static readonly HEADER_BOTTOM: number = 10;
  public static readonly SECTION_GAP: number = 14;
  public static readonly CARD_GAP: number = 12;
  public static readonly CARD_PAD: number = 16;
  public static readonly CARD_PAD_COMPACT: number = 14;
  public static readonly CARD_RADIUS: number = 18;
  public static readonly INNER_RADIUS: number = 12;
  public static readonly PILL_RADIUS: number = 10;
  public static readonly TOUCH_MIN: number = 44;
  public static readonly ICON_WELL: number = 36;
  public static readonly ICON_WELL_RADIUS: number = 11;
  public static readonly SCROLL_BOTTOM: number = 24;
}

export class ThemeColors {
  public static readonly BG_CANVAS: string = '#0B1018';
  public static readonly BG_CARD: string = '#121A26';
  public static readonly BG_ELEVATED: string = '#1A2536';
  public static readonly BORDER_SUBTLE: string = '#25344A';

  public static readonly PRIMARY_BLUE: string = '#2F80FF';
  public static readonly BUTTON_BLUE: string = '#1E6FFF';
  public static readonly GLOW_BLUE: string = '#4DA3FF';
  public static readonly ACTIVE_BLUE_BG: string = '#132A4A';

  public static readonly SUCCESS_GREEN: string = '#22C55E';
  public static readonly SUCCESS_BG: string = '#0F291E';
  public static readonly WARN_AMBER: string = '#F59E0B';
  public static readonly WARN_BG: string = '#2B200E';
  public static readonly ERROR_RED: string = '#EF4444';
  public static readonly ERROR_BG: string = '#2D1418';

  public static readonly TEXT_PRIMARY: string = '#F8FAFC';
  public static readonly TEXT_SECONDARY: string = '#E2E8F0';
  public static readonly TEXT_MUTED: string = '#94A3B8';
  public static readonly TEXT_HINT: string = '#64748B';

  public static readonly DARK_PALETTE: ThemePalette = {
    isDark: true,
    bgCanvas: '#0B1018',
    bgCard: '#121A26',
    bgCardSubtle: '#162030',
    bgElevated: '#1A2536',
    bgInput: '#0E1520',
    borderHairline: '#1E2B3E',
    borderSubtle: '#25344A',
    dividerColor: '#1C283B',
    cardShadow: '#00000000',
    tabBarBg: '#0F1622',
    tabPillBg: '#182C4C',
    segmentedTrackBg: '#0E1521',
    segmentedActiveBg: '#1D63EB',
    primaryBlue: '#2F80FF',
    buttonBlue: '#1D63EB',
    glowBlue: '#5AA8FF',
    activeBlueBg: '#132A4A',
    connectingBg: '#11223B',
    heroGradStart: '#2D7EFF',
    heroGradEnd: '#1554CC',
    heroIdleStart: '#172233',
    heroIdleEnd: '#101826',
    heroOuterGlow: '#1C2F80FF',
    heroMidGlow: '#364DA3FF',
    iconWellBlueBg: '#152A4A',
    iconWellGreenBg: '#102B20',
    iconWellPurpleBg: '#1E2042',
    iconWellAmberBg: '#2E2210',
    txAccent: '#818CF8',
    successGreen: '#22C55E',
    successBg: '#0F291E',
    warnAmber: '#F59E0B',
    warnBg: '#2B200E',
    warnBorder: '#614212',
    errorRed: '#EF4444',
    errorBg: '#2D1418',
    errorBorder: '#6E222A',
    textPrimary: '#F8FAFC',
    textSecondary: '#E2E8F0',
    textMuted: '#94A3B8',
    textHint: '#64748B',
    textOnAccent: '#FFFFFF',
    haloActive: '#424DA3FF',
    haloIdle: '#2625344A',
    shadowActive: '#802F80FF',
    shadowIdle: '#2E1E6FFF',
    chartGrid: '#1F2C40',
    chartAxis: '#94A3B8',
    chartRxStroke: '#388BFF',
    chartRxFill: 'rgba(56, 139, 255, 0.22)',
    chartRxFillTop: 'rgba(56, 139, 255, 0.34)',
    chartRxFillBottom: 'rgba(56, 139, 255, 0.00)',
    chartTxStroke: '#818CF8',
    chartTxFill: 'rgba(129, 140, 248, 0.14)',
    chartTxFillTop: 'rgba(129, 140, 248, 0.24)',
    chartTxFillBottom: 'rgba(129, 140, 248, 0.00)',
    chartEmptyScrim: '#CC0B1018',
    statusBarContent: '#F8FAFC',
    navBarContent: '#94A3B8'
  };

  public static readonly LIGHT_PALETTE: ThemePalette = {
    isDark: false,
    bgCanvas: '#F4F7FB',
    bgCard: '#FFFFFF',
    bgCardSubtle: '#F6F9FC',
    bgElevated: '#EDF2F8',
    bgInput: '#F5F8FC',
    borderHairline: '#E6ECF5',
    borderSubtle: '#D4DFED',
    dividerColor: '#EDF1F7',
    cardShadow: '#120F172A',
    tabBarBg: '#FFFFFF',
    tabPillBg: '#E6F0FF',
    segmentedTrackBg: '#E7EEF7',
    segmentedActiveBg: '#1A5FE0',
    primaryBlue: '#1D63EB',
    buttonBlue: '#1A5FE0',
    glowBlue: '#1D4ED8',
    activeBlueBg: '#E8F1FF',
    connectingBg: '#EDF4FF',
    heroGradStart: '#3B8CFF',
    heroGradEnd: '#195CE0',
    heroIdleStart: '#FFFFFF',
    heroIdleEnd: '#F3F7FD',
    heroOuterGlow: '#181D63EB',
    heroMidGlow: '#2E2F80FF',
    iconWellBlueBg: '#E7F0FF',
    iconWellGreenBg: '#E3F8EC',
    iconWellPurpleBg: '#ECEBFF',
    iconWellAmberBg: '#FEF3D7',
    txAccent: '#4F46E5',
    successGreen: '#15803D',
    successBg: '#DCFCE7',
    warnAmber: '#B45309',
    warnBg: '#FEF3C7',
    warnBorder: '#F59E0B',
    errorRed: '#DC2626',
    errorBg: '#FEE2E2',
    errorBorder: '#F87171',
    textPrimary: '#0F172A',
    textSecondary: '#334155',
    textMuted: '#475569',
    textHint: '#64748B',
    textOnAccent: '#FFFFFF',
    haloActive: '#381D63EB',
    haloIdle: '#1F94A3B8',
    shadowActive: '#421D63EB',
    shadowIdle: '#180F172A',
    chartGrid: '#E4EAF3',
    chartAxis: '#475569',
    chartRxStroke: '#1D63EB',
    chartRxFill: 'rgba(29, 99, 235, 0.16)',
    chartRxFillTop: 'rgba(29, 99, 235, 0.26)',
    chartRxFillBottom: 'rgba(29, 99, 235, 0.00)',
    chartTxStroke: '#4F46E5',
    chartTxFill: 'rgba(79, 70, 229, 0.12)',
    chartTxFillTop: 'rgba(79, 70, 229, 0.18)',
    chartTxFillBottom: 'rgba(79, 70, 229, 0.00)',
    chartEmptyScrim: '#EBF4F7FB',
    statusBarContent: '#0F172A',
    navBarContent: '#475569'
  };

  public static getPalette(mode: AppThemeMode): ThemePalette {
    return mode === 'light' ? ThemeColors.LIGHT_PALETTE : ThemeColors.DARK_PALETTE;
  }
}

export class ClientFormatters {
  public static formatBytes(bytes: number): string {
    if (!Number.isFinite(bytes) || bytes < 0) {
      return '0 B';
    }
    if (bytes < 1024) {
      return `${Math.round(bytes)} B`;
    }
    if (bytes < 1048576) {
      return `${(bytes / 1024).toFixed(1)} KB`;
    }
    if (bytes < 1073741824) {
      return `${(bytes / 1048576).toFixed(1)} MB`;
    }
    return `${(bytes / 1073741824).toFixed(2)} GB`;
  }

  public static formatRate(bytesPerSec: number): string {
    if (!Number.isFinite(bytesPerSec) || bytesPerSec <= 0) {
      return '0 B/s';
    }
    return `${ClientFormatters.formatBytes(bytesPerSec)}/s`;
  }

  public static formatDurationHms(durationMs: number): string {
    if (!Number.isFinite(durationMs) || durationMs <= 0) {
      return '00:00:00';
    }
    const totalSec: number = Math.floor(durationMs / 1000);
    const hrs: number = Math.floor(totalSec / 3600);
    const mins: number = Math.floor((totalSec % 3600) / 60);
    const secs: number = totalSec % 60;
    return `${String(hrs).padStart(2, '0')}:${String(mins).padStart(2, '0')}:${String(secs).padStart(2, '0')}`;
  }

  public static formatClockTime(timestampMs: number): string {
    if (timestampMs <= 0) {
      return '--:--:--';
    }
    const d: Date = new Date(timestampMs);
    return `${String(d.getHours()).padStart(2, '0')}:${String(d.getMinutes()).padStart(2, '0')}:${String(d.getSeconds()).padStart(2, '0')}`;
  }

  public static formatDateTimeShort(timestampMs: number): string {
    if (timestampMs <= 0) {
      return '暂无记录';
    }
    const d: Date = new Date(timestampMs);
    return `${d.getMonth() + 1}月${d.getDate()}日 ${String(d.getHours()).padStart(2, '0')}:${String(d.getMinutes()).padStart(2, '0')}`;
  }

  public static stateDisplayTitle(state: ConnectionState, isVerifyingReattach: boolean = false): string {
    if (isVerifyingReattach) {
      return '正在核对连接';
    }
    switch (state) {
      case ConnectionState.CONNECTING:
        return '连接中…';
      case ConnectionState.CONNECTED:
        return '已连接';
      case ConnectionState.DISCONNECTING:
        return '断开中…';
      case ConnectionState.RETRYING:
        return '重试中…';
      case ConnectionState.FAILED:
        return '连接失败';
      case ConnectionState.ACTION_REQUIRED:
        return '需用户操作';
      default:
        return '未连接';
    }
  }

  public static stateAccentColor(state: ConnectionState, mode: AppThemeMode = 'dark'): string {
    const p: ThemePalette = ThemeColors.getPalette(mode);
    switch (state) {
      case ConnectionState.CONNECTED:
        return p.primaryBlue;
      case ConnectionState.CONNECTING:
        return p.glowBlue;
      case ConnectionState.RETRYING:
      case ConnectionState.DISCONNECTING:
        return p.warnAmber;
      case ConnectionState.FAILED:
      case ConnectionState.ACTION_REQUIRED:
        return p.errorRed;
      default:
        return p.borderSubtle;
    }
  }

  public static verificationStageLabel(stage: ConnectionVerificationStage): string {
    switch (stage) {
      case 'VERIFIED_USABLE':
        return '业务连通已验证';
      case 'VERIFYING':
        return '正在验证通道';
      case 'IDLE_NO_TRAFFIC':
        return '已连接 · 当前空闲无流量';
      case 'CONFIRMED_STALLED':
        return '已确认断流 · 正在检查';
      case 'CORE_READY':
        return '核心已就绪 · 待业务验证';
      case 'ESTABLISHING':
        return '正在建立隧道与核心';
      case 'DISCONNECTING':
        return '正在断开并释放隧道';
      case 'ACTION_REQUIRED':
        return '需用户授权或确认';
      case 'FAILED':
        return '连接失败 · 请检查后重试';
      default:
        return '未连接';
    }
  }

  public static verificationStageColor(stage: ConnectionVerificationStage, mode: AppThemeMode = 'dark'): string {
    const p: ThemePalette = ThemeColors.getPalette(mode);
    switch (stage) {
      case 'VERIFIED_USABLE':
        return p.successGreen;
      case 'CONFIRMED_STALLED':
      case 'FAILED':
        return p.errorRed;
      case 'DISCONNECTING':
      case 'ACTION_REQUIRED':
        return p.warnAmber;
      case 'CORE_READY':
      case 'VERIFYING':
      case 'ESTABLISHING':
        return p.glowBlue;
      case 'IDLE_NO_TRAFFIC':
        return p.textMuted;
      default:
        return p.textHint;
    }
  }

  public static splitModeLabel(mode: SplitTunnelMode): string {
    switch (mode) {
      case SplitTunnelMode.ALLOW_LIST:
        return '仅所选应用';
      case SplitTunnelMode.BYPASS_LIST:
        return '绕过所选应用';
      case SplitTunnelMode.ALL_APPS:
        return '全量模式';
      default:
        return '仅所选应用';
    }
  }

  public static powerModeLabel(modeCode: number): string {
    switch (modeCode) {
      case 600:
        return '正常模式';
      case 601:
        return '省电模式';
      case 602:
        return '性能模式';
      case 603:
        return '超级省电';
      default:
        return '正常（受系统策略影响）';
    }
  }
}
