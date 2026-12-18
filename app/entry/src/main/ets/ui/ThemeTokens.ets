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
  heroStageIdleTop: string;
  heroStageConnectingTop: string;
  heroStageConnectedTop: string;
  heroStageWarnTop: string;
  heroStageErrorTop: string;
  orbSpecularBorder: string;
  orbPulseWave: string;
  orbConnectedBurst: string;
  orbSweepTrack: string;
  orbPressedTint: string;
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
  public static readonly BG_CARD: string = '#131D2D';
  public static readonly BG_ELEVATED: string = '#1B293E';
  public static readonly BORDER_SUBTLE: string = '#2B3D58';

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
  public static readonly TEXT_MUTED: string = '#9DB0C8';
  public static readonly TEXT_HINT: string = '#6C7F99';

  public static readonly DARK_PALETTE: ThemePalette = {
    isDark: true,
    bgCanvas: '#0B1018',
    bgCard: '#131D2D',
    bgCardSubtle: '#19263A',
    bgElevated: '#1F2F47',
    bgInput: '#0E1624',
    borderHairline: '#23344D',
    borderSubtle: '#2F4362',
    dividerColor: '#213148',
    cardShadow: '#24000000',
    tabBarBg: '#101827',
    tabPillBg: '#1B345C',
    segmentedTrackBg: '#0E1624',
    segmentedActiveBg: '#1D63EB',
    primaryBlue: '#3587FF',
    buttonBlue: '#1D63EB',
    glowBlue: '#63B0FF',
    activeBlueBg: '#152F54',
    connectingBg: '#102646',
    heroGradStart: '#3B90FF',
    heroGradEnd: '#1452CC',
    heroIdleStart: '#1A283D',
    heroIdleEnd: '#111B2B',
    heroOuterGlow: '#263587FF',
    heroMidGlow: '#4A5AA8FF',
    heroStageIdleTop: '#131E32',
    heroStageConnectingTop: '#0E294D',
    heroStageConnectedTop: '#0F2E57',
    heroStageWarnTop: '#2B1F0D',
    heroStageErrorTop: '#2F1219',
    orbSpecularBorder: '#4DFFFFFF',
    orbPulseWave: '#704DA3FF',
    orbConnectedBurst: '#7838BDF8',
    orbSweepTrack: '#223552',
    orbPressedTint: '#26FFFFFF',
    iconWellBlueBg: '#173056',
    iconWellGreenBg: '#102E22',
    iconWellPurpleBg: '#22244B',
    iconWellAmberBg: '#322410',
    txAccent: '#818CF8',
    successGreen: '#22C55E',
    successBg: '#0F291E',
    warnAmber: '#F59E0B',
    warnBg: '#2B200E',
    warnBorder: '#694713',
    errorRed: '#EF4444',
    errorBg: '#2D1418',
    errorBorder: '#75242D',
    textPrimary: '#F8FAFC',
    textSecondary: '#E2E8F0',
    textMuted: '#9DB0C8',
    textHint: '#6C7F99',
    textOnAccent: '#FFFFFF',
    haloActive: '#4D5AA8FF',
    haloIdle: '#33364B6B',
    shadowActive: '#992F80FF',
    shadowIdle: '#3D1E6FFF',
    chartGrid: '#223149',
    chartAxis: '#9DB0C8',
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
    navBarContent: '#9DB0C8'
  };

  public static readonly LIGHT_PALETTE: ThemePalette = {
    isDark: false,
    bgCanvas: '#F4F7FB',
    bgCard: '#FFFFFF',
    bgCardSubtle: '#F2F6FC',
    bgElevated: '#EBF1F9',
    bgInput: '#F5F8FC',
    borderHairline: '#DDE6F3',
    borderSubtle: '#C8D6E8',
    dividerColor: '#E9EFF7',
    cardShadow: '#1A0F172A',
    tabBarBg: '#FFFFFF',
    tabPillBg: '#E4EEFF',
    segmentedTrackBg: '#E6EEF8',
    segmentedActiveBg: '#1A5FE0',
    primaryBlue: '#1D63EB',
    buttonBlue: '#1A5FE0',
    glowBlue: '#1D4ED8',
    activeBlueBg: '#E8F1FF',
    connectingBg: '#E5F0FF',
    heroGradStart: '#3F92FF',
    heroGradEnd: '#1759DE',
    heroIdleStart: '#FFFFFF',
    heroIdleEnd: '#EFF5FD',
    heroOuterGlow: '#221D63EB',
    heroMidGlow: '#3D2F80FF',
    heroStageIdleTop: '#E7EFFB',
    heroStageConnectingTop: '#DCEBFF',
    heroStageConnectedTop: '#D9EBFF',
    heroStageWarnTop: '#FEF3C7',
    heroStageErrorTop: '#FEE2E2',
    orbSpecularBorder: '#85FFFFFF',
    orbPulseWave: '#5C1D63EB',
    orbConnectedBurst: '#662563EB',
    orbSweepTrack: '#D4E2F6',
    orbPressedTint: '#140F172A',
    iconWellBlueBg: '#E5EFFF',
    iconWellGreenBg: '#E1F8EB',
    iconWellPurpleBg: '#EBE9FF',
    iconWellAmberBg: '#FEF2D4',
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
    haloActive: '#421D63EB',
    haloIdle: '#2994A3B8',
    shadowActive: '#521D63EB',
    shadowIdle: '#1F0F172A',
    chartGrid: '#E2E9F3',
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
