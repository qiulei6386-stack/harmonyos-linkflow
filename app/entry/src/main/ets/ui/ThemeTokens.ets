import { ConnectionState, SplitTunnelMode } from '../common/ProbeModels';
import type { AppThemeMode } from '../core/AppSettingsStore';
import type { ConnectionVerificationStage } from '../core/ConnectionDiagnostics';

export interface ThemePalette {
  isDark: boolean;
  bgCanvas: string;
  bgCard: string;
  bgElevated: string;
  bgInput: string;
  borderSubtle: string;
  primaryBlue: string;
  buttonBlue: string;
  glowBlue: string;
  activeBlueBg: string;
  connectingBg: string;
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
  chartTxStroke: string;
  chartTxFill: string;
  chartEmptyScrim: string;
  statusBarContent: string;
  navBarContent: string;
}

export class ThemeColors {
  public static readonly BG_CANVAS: string = '#0B1018';
  public static readonly BG_CARD: string = '#131B26';
  public static readonly BG_ELEVATED: string = '#1A2433';
  public static readonly BORDER_SUBTLE: string = '#233044';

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
    bgCard: '#131B26',
    bgElevated: '#1A2433',
    bgInput: '#0E1520',
    borderSubtle: '#233044',
    primaryBlue: '#2F80FF',
    buttonBlue: '#1D63EB',
    glowBlue: '#4DA3FF',
    activeBlueBg: '#132A4A',
    connectingBg: '#11223B',
    txAccent: '#7C8CFF',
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
    haloActive: '#384DA3FF',
    haloIdle: '#26233044',
    shadowActive: '#772F80FF',
    shadowIdle: '#331E6FFF',
    chartGrid: '#233044',
    chartAxis: '#94A3B8',
    chartRxStroke: '#2F80FF',
    chartRxFill: 'rgba(47, 128, 255, 0.22)',
    chartTxStroke: '#7C8CFF',
    chartTxFill: 'rgba(124, 140, 255, 0.14)',
    chartEmptyScrim: '#CC0B1018',
    statusBarContent: '#F8FAFC',
    navBarContent: '#94A3B8'
  };

  public static readonly LIGHT_PALETTE: ThemePalette = {
    isDark: false,
    bgCanvas: '#F4F7FB',
    bgCard: '#FFFFFF',
    bgElevated: '#EEF2F7',
    bgInput: '#F8FAFC',
    borderSubtle: '#D6DFEB',
    primaryBlue: '#1D63EB',
    buttonBlue: '#1A5FE0',
    glowBlue: '#1D4ED8',
    activeBlueBg: '#E8F1FF',
    connectingBg: '#EDF4FF',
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
    haloActive: '#331E6FFF',
    haloIdle: '#1F94A3B8',
    shadowActive: '#3D1E6FFF',
    shadowIdle: '#1F0F172A',
    chartGrid: '#E2E8F0',
    chartAxis: '#475569',
    chartRxStroke: '#1D63EB',
    chartRxFill: 'rgba(29, 99, 235, 0.16)',
    chartTxStroke: '#4F46E5',
    chartTxFill: 'rgba(79, 70, 229, 0.12)',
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

  public static stateDisplayTitle(state: ConnectionState): string {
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
