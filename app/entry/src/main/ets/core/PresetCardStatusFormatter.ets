import { ConnectionState } from '../common/ProbeModels';

export type PresetCardStatusTone = 'active' | 'pending' | 'warn' | 'muted';

export interface PresetCardStatusInput {
  displayName: string;
  selected: boolean;
  appliedInActiveSession: boolean;
  entryStatus: 'entry_reachable' | 'not_found' | 'query_failed' | 'no_probe';
  isConnected: boolean;
  hasVerifiedReceipt: boolean;
  hasPendingChanges: boolean;
  requiresScopeConfirmation: boolean;
  isVerifyingConnection: boolean;
  isReattachTimedOut: boolean;
  isContainerHost: boolean;
  connectionState?: ConnectionState;
}

export interface PresetCardStatusOutput {
  primaryStatusText: string;
  tone: PresetCardStatusTone;
  detailNote: string;
  nextStepText: string;
  accessibilityLabel: string;
}

/**
 * Single source of truth for per-app / per-container-host single-status presentation.
 * Shared directly by SplitTunnelStore (data layer), SplitPlainLanguagePresenter, and SplitTunnelTabView
 * so main lists NEVER duplicate status concatenation or stack multiple pills side-by-side.
 *
 * Guarantees:
 * - Emits ONE clear primary status ("已选择，连接后生效" / "已为X开启分流" / "已修改，重连后生效" /
 *   "未能确认，请重新检查" / "正在核对连接" / "待确认范围" / "已检测到入口" / "未选择").
 * - Immediately clears active status labels on disconnect.
 * - Strictly separates selection, applied rules, installation visibility, verified traffic, and container limits in detailNote.
 * - Zero forbidden normal-page technical jargon.
 */
export class PresetCardStatusFormatter {
  public static format(input: PresetCardStatusInput): PresetCardStatusOutput {
    const name: string = input.displayName.trim().length > 0 ? input.displayName.trim() : '该应用';
    const liveVerified: boolean = input.isConnected && input.hasVerifiedReceipt && !input.isVerifyingConnection;

    let primaryStatusText: string = '未选择';
    let tone: PresetCardStatusTone = 'muted';
    let nextStepText: string = '点击勾选即可加入分流';

    if (input.isVerifyingConnection && (input.selected || input.appliedInActiveSession)) {
      primaryStatusText = '正在核对连接';
      tone = 'pending';
      nextStepText = '核对完成后将自动更新当前状态';
    } else if (
      (input.isReattachTimedOut || (input.isConnected && !input.hasVerifiedReceipt && !input.isVerifyingConnection)) &&
      (input.selected || input.appliedInActiveSession)
    ) {
      primaryStatusText = '未能确认，请重新检查';
      tone = 'warn';
      nextStepText = '请点击「重新检查」，或安全断开后重新连接';
    } else if (liveVerified) {
      if (input.appliedInActiveSession && input.selected) {
        if (input.hasPendingChanges) {
          primaryStatusText = '已修改，重连后生效';
          tone = 'warn';
          nextStepText = '请点击上方「重新连接并生效」';
        } else {
          primaryStatusText = `已为${name}开启分流`;
          tone = 'active';
          nextStepText = '可随时取消勾选，或切换下方分流方式';
        }
      } else if (input.selected && !input.appliedInActiveSession) {
        if (input.requiresScopeConfirmation) {
          primaryStatusText = '待确认范围';
          tone = 'warn';
          nextStepText = '请先在上方确认应用范围';
        } else {
          primaryStatusText = '已修改，重连后生效';
          tone = 'warn';
          nextStepText = '请点击上方「重新连接并生效」';
        }
      } else if (!input.selected && input.appliedInActiveSession) {
        primaryStatusText = '已修改，重连后生效';
        tone = 'warn';
        nextStepText = '请点击上方「重新连接并生效」以移出该应用';
      } else if (input.entryStatus === 'entry_reachable') {
        primaryStatusText = '已检测到入口';
        tone = 'active';
        nextStepText = '点击勾选即可加入分流';
      } else {
        primaryStatusText = '未选择';
        tone = 'muted';
        nextStepText = '点击勾选即可加入分流';
      }
    } else if (input.selected) {
      // Disconnected / transitioning / failed: NEVER retain active labels!
      if (input.requiresScopeConfirmation) {
        primaryStatusText = '待确认范围';
        tone = 'warn';
        nextStepText = '请先在上方确认应用范围';
      } else if (input.connectionState === ConnectionState.DISCONNECTING) {
        primaryStatusText = '正在断开';
        tone = 'pending';
        nextStepText = '正在结束当前连接';
      } else if (
        input.connectionState === ConnectionState.CONNECTING ||
        input.connectionState === ConnectionState.RETRYING
      ) {
        primaryStatusText = '连接中，稍后生效';
        tone = 'pending';
        nextStepText = '连接建立完成后会自动生效';
      } else {
        primaryStatusText = '已选择，连接后生效';
        tone = 'pending';
        nextStepText = '前往首页点击连接即可生效';
      }
    } else if (input.entryStatus === 'entry_reachable') {
      primaryStatusText = '已检测到入口';
      tone = 'active';
      nextStepText = '点击勾选即可加入分流';
    }

    let installNote: string = '系统可能查不到安装状态，仍可手动选择。';
    if (input.entryStatus === 'entry_reachable') {
      installNote = '已检测到本机打开入口。';
    } else if (input.entryStatus === 'query_failed') {
      installNote = '系统暂时无法查询安装状态，仍可手动选择。';
    } else if (input.entryStatus === 'not_found') {
      installNote = '系统暂未查到打开入口，仍可手动选择；如本机未安装，系统可能拒绝连接。';
    }

    let detailNote: string = installNote;
    if (input.isContainerHost) {
      if (liveVerified && input.appliedInActiveSession && input.selected && !input.hasPendingChanges) {
        detailNote = `${installNote}分流规则已应用，实际流量覆盖尚未单独验证；容器内部分应用或独立进程可能不走当前分流。`;
      } else {
        detailNote = `${installNote}容器内部分应用或独立进程可能不走当前分流；不会影响未勾选的其他普通应用。`;
      }
    } else if (liveVerified && input.appliedInActiveSession && input.selected && !input.hasPendingChanges) {
      detailNote = `${installNote}分流规则已应用，实际流量是否走 VPN 尚未单独验证。`;
    } else if (input.selected) {
      detailNote = `${installNote}连接或重连后才会应用此规则，实际流量覆盖需连网后核实。`;
    }

    return {
      primaryStatusText: primaryStatusText,
      tone: tone,
      detailNote: detailNote,
      nextStepText: nextStepText,
      accessibilityLabel: `${name}，${primaryStatusText}。${nextStepText}`
    };
  }
}
