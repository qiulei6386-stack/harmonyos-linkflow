export type AppLanguagePreference = 'system' | 'zh-Hans' | 'zh-Hant' | 'en';
export type ResolvedAppLocale = 'zh-Hans' | 'zh-Hant' | 'en';

export interface LocalizedStringsBundle {
  locale: ResolvedAppLocale;
  tabHome: string;
  tabProfiles: string;
  tabSplit: string;
  tabSettings: string;
  connectAction: string;
  disconnectAction: string;
  recheckAction: string;
  statusDisconnected: string;
  statusConnecting: string;
  statusConnected: string;
  statusDisconnecting: string;
  statusRetrying: string;
  statusVerifying: string;
  statusActionRequired: string;
  statusFailed: string;
  onboardingEmptyTitle: string;
  onboardingEmptyBody: string;
  onboardingAddConfigButton: string;
  splitSelectedPendingConnect: string;
  splitEditedPendingReconnect: string;
  splitUnverifiedRecheck: string;
  splitAutoModeDesc: string;
  splitSelectedAllVpnDesc: string;
  splitContainerDisclaimer: string;
  errorEmptyAllowList: string;
  errorInvalidDedicatedNode: string;
  notifConnectedTitle: string;
  notifConnectingText: string;
  notifDisconnectingText: string;
  notifDisconnectBtn: string;
  notifReconnectBtn: string;
  languageLabelSystem: string;
  languageLabelZhHans: string;
  languageLabelZhHant: string;
  languageLabelEn: string;
  // Screen headers & core labels across all 6 screens
  homeActiveNodeLabel: string;
  homeSplitScopeLabel: string;
  homeTrafficCardTitle: string;
  homeVerifyAction: string;
  homeLowPowerLabel: string;
  homeDurationLabel: string;
  homeDownloadLabel: string;
  homeUploadLabel: string;
  homeNoDataLabel: string;
  homeOfflineBanner: string;
  profilesTitle: string;
  profilesAddButton: string;
  profilesSearchPlaceholder: string;
  profilesBatchTestAction: string;
  profilesBatchTestCancel: string;
  profilesAvailableOnly: string;
  splitTitle: string;
  splitChooseAppsAction: string;
  splitCustomAppAction: string;
  splitAdvancedAction: string;
  splitReconnectApplyAction: string;
  splitRevertAction: string;
  splitSearchPlaceholder: string;
  settingsTitle: string;
  settingsAppearanceTitle: string;
  settingsLanguageTitle: string;
  settingsBackgroundPowerTitle: string;
  settingsBackupTitle: string;
  settingsPrivacyTitle: string;
  settingsDiagnosticsTitle: string;
  settingsAboutTitle: string;
  settingsThemeSystem: string;
  settingsThemeLight: string;
  settingsThemeDark: string;
  settingsBackupExportBtn: string;
  settingsBackupImportBtn: string;
  statsTitle: string;
  statsBackLabel: string;
  statsDailyTab: string;
  statsWeeklyTab: string;
  statsTotalRx: string;
  statsTotalTx: string;
  statsTotalDuration: string;
  statsNoDataHint: string;
  statsSessionHistoryTitle: string;
  diagTitle: string;
  diagBackLabel: string;
  diagFilterAll: string;
  diagFilterConn: string;
  diagFilterNet: string;
  diagFilterPower: string;
  diagRefreshBtn: string;
  diagExportBtn: string;
  diagEmptyHint: string;
}

const ZH_HANS_BUNDLE: LocalizedStringsBundle = {
  locale: 'zh-Hans',
  tabHome: '首页',
  tabProfiles: '配置',
  tabSplit: '分流',
  tabSettings: '设置',
  connectAction: '连接',
  disconnectAction: '断开连接',
  recheckAction: '重新检查',
  statusDisconnected: '未连接',
  statusConnecting: '正在连接',
  statusConnected: '已连接',
  statusDisconnecting: '正在断开',
  statusRetrying: '等待恢复',
  statusVerifying: '正在核对连接',
  statusActionRequired: '需您处理',
  statusFailed: '连接失败',
  onboardingEmptyTitle: '尚未添加节点配置',
  onboardingEmptyBody: '粘贴单条节点、订阅正文或扫码导入即可使用。LinkFlow 不内置节点，也不会自动读取剪贴板。',
  onboardingAddConfigButton: '导入配置',
  splitSelectedPendingConnect: '已选择，连接后生效',
  splitEditedPendingReconnect: '已修改，重连后生效',
  splitUnverifiedRecheck: '未能确认，请重新检查',
  splitAutoModeDesc: '按网站自动选择直连或 VPN',
  splitSelectedAllVpnDesc: '所选应用都走 VPN',
  splitContainerDisclaimer: '系统可能查不到安装状态，仍可手动选择。容器内部分应用或独立进程可能不走当前分流。',
  errorEmptyAllowList: '目前没有选择任何应用，已暂停连接，不会自动改为全机代理。',
  errorInvalidDedicatedNode: '指定的分流节点不可用或已删除，请重新选择有效节点，已阻止静默直连。',
  notifConnectedTitle: 'LinkFlow 已连接',
  notifConnectingText: '正在建立安全 VPN 连接',
  notifDisconnectingText: '正在断开连接并释放网络资源',
  notifDisconnectBtn: '断开',
  notifReconnectBtn: '重连',
  languageLabelSystem: '跟随系统',
  languageLabelZhHans: '简体中文',
  languageLabelZhHant: '繁體中文',
  languageLabelEn: 'English',
  homeActiveNodeLabel: '当前节点',
  homeSplitScopeLabel: '应用分流',
  homeTrafficCardTitle: '流量统计',
  homeVerifyAction: '检查连接',
  homeLowPowerLabel: '低功耗省电模式',
  homeDurationLabel: '本次时长',
  homeDownloadLabel: '下行',
  homeUploadLabel: '上行',
  homeNoDataLabel: '暂无数据',
  homeOfflineBanner: '当前无物理网络，恢复后将按设置自动重连',
  profilesTitle: '连接配置',
  profilesAddButton: '导入配置',
  profilesSearchPlaceholder: '搜索节点名称或地区',
  profilesBatchTestAction: '批量测速',
  profilesBatchTestCancel: '停止测速',
  profilesAvailableOnly: '仅看可用',
  splitTitle: '智能分流',
  splitChooseAppsAction: '选择应用',
  splitCustomAppAction: '单独设置应用',
  splitAdvancedAction: '高级设置',
  splitReconnectApplyAction: '重新连接并生效',
  splitRevertAction: '撤销修改',
  splitSearchPlaceholder: '搜应用名、别名或拼音（如 QQ、微信、卓易通）',
  settingsTitle: '设置',
  settingsAppearanceTitle: '外观与显示',
  settingsLanguageTitle: '显示语言',
  settingsBackgroundPowerTitle: '后台与省电',
  settingsBackupTitle: '加密备份与恢复',
  settingsPrivacyTitle: '隐私与数据控制',
  settingsDiagnosticsTitle: '诊断日志',
  settingsAboutTitle: '关于与许可',
  settingsThemeSystem: '跟随系统',
  settingsThemeLight: '白色浅色',
  settingsThemeDark: '深色石墨',
  settingsBackupExportBtn: '加密并保存到文件',
  settingsBackupImportBtn: '从文件选择并预览',
  statsTitle: '流量统计',
  statsBackLabel: '返回',
  statsDailyTab: '日统计',
  statsWeeklyTab: '周统计',
  statsTotalRx: '累计下行',
  statsTotalTx: '累计上行',
  statsTotalDuration: '累计时长',
  statsNoDataHint: '该时段暂无流量记录',
  statsSessionHistoryTitle: '会话记录',
  diagTitle: '诊断日志',
  diagBackLabel: '返回',
  diagFilterAll: '全部',
  diagFilterConn: '连接',
  diagFilterNet: '网络',
  diagFilterPower: '省电与系统',
  diagRefreshBtn: '刷新',
  diagExportBtn: '导出匿名报告',
  diagEmptyHint: '暂无匹配条件的本地脱敏记录'
};

const ZH_HANT_BUNDLE: LocalizedStringsBundle = {
  locale: 'zh-Hant',
  tabHome: '首頁',
  tabProfiles: '設定檔',
  tabSplit: '分流',
  tabSettings: '設定',
  connectAction: '連線',
  disconnectAction: '中斷連線',
  recheckAction: '重新檢查',
  statusDisconnected: '未連線',
  statusConnecting: '正在連線',
  statusConnected: '已連線',
  statusDisconnecting: '正在中斷',
  statusRetrying: '等待恢復',
  statusVerifying: '正在核對連線',
  statusActionRequired: '需要處理',
  statusFailed: '連線失敗',
  onboardingEmptyTitle: '尚未加入節點設定',
  onboardingEmptyBody: '貼上單條節點、訂閱內容或掃碼匯入即可開始使用。LinkFlow 不內建節點，也不會自動讀取剪貼簿。',
  onboardingAddConfigButton: '匯入設定',
  splitSelectedPendingConnect: '已選擇，連線後生效',
  splitEditedPendingReconnect: '已修改，重新連線後生效',
  splitUnverifiedRecheck: '未能確認，請重新檢查',
  splitAutoModeDesc: '依網站自動選擇直連或 VPN',
  splitSelectedAllVpnDesc: '所選應用程式全部走 VPN',
  splitContainerDisclaimer: '系統可能查不到安裝狀態，仍可手動選擇。容器內部分應用程式或獨立行程可能不走目前分流。',
  errorEmptyAllowList: '目前尚未選擇任何應用程式，已暫停連線，不會自動擴大為全機代理。',
  errorInvalidDedicatedNode: '指定的分流節點無法使用或已刪除，請重新選擇有效節點，已阻止靜默直連。',
  notifConnectedTitle: 'LinkFlow 已連線',
  notifConnectingText: '正在建立安全 VPN 連線',
  notifDisconnectingText: '正在中斷連線並釋放網路資源',
  notifDisconnectBtn: '中斷',
  notifReconnectBtn: '重連',
  languageLabelSystem: '跟隨系統',
  languageLabelZhHans: '简体中文',
  languageLabelZhHant: '繁體中文',
  languageLabelEn: 'English',
  homeActiveNodeLabel: '目前節點',
  homeSplitScopeLabel: '應用分流',
  homeTrafficCardTitle: '流量統計',
  homeVerifyAction: '檢查連線',
  homeLowPowerLabel: '低功耗省電模式',
  homeDurationLabel: '本次時長',
  homeDownloadLabel: '下行',
  homeUploadLabel: '上行',
  homeNoDataLabel: '暫無資料',
  homeOfflineBanner: '目前無實體網路，恢復後將依設定自動重連',
  profilesTitle: '連線設定',
  profilesAddButton: '匯入設定',
  profilesSearchPlaceholder: '搜尋節點名稱或地區',
  profilesBatchTestAction: '批次測速',
  profilesBatchTestCancel: '停止測速',
  profilesAvailableOnly: '僅看可用',
  splitTitle: '智慧分流',
  splitChooseAppsAction: '選擇應用',
  splitCustomAppAction: '單獨設定應用',
  splitAdvancedAction: '進階設定',
  splitReconnectApplyAction: '重新連線並生效',
  splitRevertAction: '撤銷修改',
  splitSearchPlaceholder: '搜尋應用名稱、別名或拼音（如 QQ、微信、卓易通）',
  settingsTitle: '設定',
  settingsAppearanceTitle: '外觀與顯示',
  settingsLanguageTitle: '顯示語言',
  settingsBackgroundPowerTitle: '背景與省電',
  settingsBackupTitle: '加密備份與還原',
  settingsPrivacyTitle: '隱私與資料控制',
  settingsDiagnosticsTitle: '診斷日誌',
  settingsAboutTitle: '關於與授權',
  settingsThemeSystem: '跟隨系統',
  settingsThemeLight: '白色淺色',
  settingsThemeDark: '深色石墨',
  settingsBackupExportBtn: '加密並儲存至檔案',
  settingsBackupImportBtn: '從檔案選擇並預覽',
  statsTitle: '流量統計',
  statsBackLabel: '返回',
  statsDailyTab: '日統計',
  statsWeeklyTab: '週統計',
  statsTotalRx: '累計下行',
  statsTotalTx: '累計上行',
  statsTotalDuration: '累計時長',
  statsNoDataHint: '該時段暫無流量記錄',
  statsSessionHistoryTitle: '連線記錄',
  diagTitle: '診斷日誌',
  diagBackLabel: '返回',
  diagFilterAll: '全部',
  diagFilterConn: '連線',
  diagFilterNet: '網路',
  diagFilterPower: '省電與系統',
  diagRefreshBtn: '重新整理',
  diagExportBtn: '匯出匿名報告',
  diagEmptyHint: '暫無符合條件的本機去識別記錄'
};

const EN_BUNDLE: LocalizedStringsBundle = {
  locale: 'en',
  tabHome: 'Home',
  tabProfiles: 'Profiles',
  tabSplit: 'Routing',
  tabSettings: 'Settings',
  connectAction: 'Connect',
  disconnectAction: 'Disconnect',
  recheckAction: 'Recheck',
  statusDisconnected: 'Disconnected',
  statusConnecting: 'Connecting',
  statusConnected: 'Connected',
  statusDisconnecting: 'Disconnecting',
  statusRetrying: 'Recovering',
  statusVerifying: 'Verifying VPN',
  statusActionRequired: 'Action Required',
  statusFailed: 'Connection Failed',
  onboardingEmptyTitle: 'No Profile Added Yet',
  onboardingEmptyBody: 'Paste a node link, subscription text, or scan a QR code to get started. LinkFlow never bundles nodes or reads your clipboard automatically.',
  onboardingAddConfigButton: 'Import Profile',
  splitSelectedPendingConnect: 'Selected · Active on connect',
  splitEditedPendingReconnect: 'Modified · Reconnect to apply',
  splitUnverifiedRecheck: 'Unverified · Tap to recheck',
  splitAutoModeDesc: 'Auto-select direct or VPN by website',
  splitSelectedAllVpnDesc: 'All selected apps use VPN',
  splitContainerDisclaimer: 'HarmonyOS may not report installation status; manual selection still works. Some apps or isolated processes inside a container may bypass this rule.',
  errorEmptyAllowList: 'No app is selected. Connection was paused to avoid silently routing the whole device.',
  errorInvalidDedicatedNode: 'The assigned per-app node is unavailable or deleted. Select a valid node; silent direct fallback was blocked.',
  notifConnectedTitle: 'LinkFlow Connected',
  notifConnectingText: 'Establishing secure VPN connection',
  notifDisconnectingText: 'Disconnecting and releasing network resources',
  notifDisconnectBtn: 'Disconnect',
  notifReconnectBtn: 'Reconnect',
  languageLabelSystem: 'Follow System',
  languageLabelZhHans: '简体中文',
  languageLabelZhHant: '繁體中文',
  languageLabelEn: 'English',
  homeActiveNodeLabel: 'Active Node',
  homeSplitScopeLabel: 'App Routing',
  homeTrafficCardTitle: 'Traffic Stats',
  homeVerifyAction: 'Verify Link',
  homeLowPowerLabel: 'Low-Power Mode',
  homeDurationLabel: 'Duration',
  homeDownloadLabel: 'Down',
  homeUploadLabel: 'Up',
  homeNoDataLabel: 'No data',
  homeOfflineBanner: 'No physical network. Auto-reconnect will run once online.',
  profilesTitle: 'Profiles',
  profilesAddButton: 'Import',
  profilesSearchPlaceholder: 'Search node name or region',
  profilesBatchTestAction: 'Batch Test',
  profilesBatchTestCancel: 'Cancel Test',
  profilesAvailableOnly: 'Reachable Only',
  splitTitle: 'Smart Routing',
  splitChooseAppsAction: 'Choose Apps',
  splitCustomAppAction: 'Per-App Rule',
  splitAdvancedAction: 'Advanced',
  splitReconnectApplyAction: 'Reconnect & Apply',
  splitRevertAction: 'Revert Changes',
  splitSearchPlaceholder: 'Search app name or alias (QQ, WeChat, EasyAbroad...)',
  settingsTitle: 'Settings',
  settingsAppearanceTitle: 'Appearance',
  settingsLanguageTitle: 'Language',
  settingsBackgroundPowerTitle: 'Background & Power',
  settingsBackupTitle: 'Encrypted Backup & Restore',
  settingsPrivacyTitle: 'Privacy & Data',
  settingsDiagnosticsTitle: 'Diagnostics',
  settingsAboutTitle: 'About & Licenses',
  settingsThemeSystem: 'System',
  settingsThemeLight: 'Light',
  settingsThemeDark: 'Dark',
  settingsBackupExportBtn: 'Encrypt & Save to File',
  settingsBackupImportBtn: 'Select Backup File',
  statsTitle: 'Traffic Stats',
  statsBackLabel: 'Back',
  statsDailyTab: 'Daily',
  statsWeeklyTab: 'Weekly',
  statsTotalRx: 'Total Down',
  statsTotalTx: 'Total Up',
  statsTotalDuration: 'Total Duration',
  statsNoDataHint: 'No recorded traffic in this period',
  statsSessionHistoryTitle: 'Sessions',
  diagTitle: 'Diagnostics',
  diagBackLabel: 'Back',
  diagFilterAll: 'All',
  diagFilterConn: 'VPN',
  diagFilterNet: 'Network',
  diagFilterPower: 'Power & System',
  diagRefreshBtn: 'Refresh',
  diagExportBtn: 'Export Anonymous Report',
  diagEmptyHint: 'No matching sanitized local records'
};

export class LocaleManager {
  public static normalizePreference(raw: string | undefined): AppLanguagePreference {
    if (raw === 'system' || raw === 'zh-Hans' || raw === 'zh-Hant' || raw === 'en') {
      return raw;
    }
    return 'system';
  }

  public static resolveLocale(preference: AppLanguagePreference, systemLanguageTag: string = 'zh-Hans-CN'): ResolvedAppLocale {
    if (preference === 'zh-Hans' || preference === 'zh-Hant' || preference === 'en') {
      return preference;
    }
    const lower: string = systemLanguageTag.trim().toLowerCase();
    if (lower.startsWith('en')) {
      return 'en';
    }
    if (
      lower.indexOf('hant') >= 0 ||
      lower.indexOf('zh-tw') >= 0 ||
      lower.indexOf('zh_tw') >= 0 ||
      lower.indexOf('zh-hk') >= 0 ||
      lower.indexOf('zh_hk') >= 0 ||
      lower.indexOf('zh-mo') >= 0 ||
      lower.indexOf('zh_mo') >= 0
    ) {
      return 'zh-Hant';
    }
    return 'zh-Hans';
  }

  public static getBundle(preference: AppLanguagePreference, systemLanguageTag: string = 'zh-Hans-CN'): LocalizedStringsBundle {
    const resolved: ResolvedAppLocale = LocaleManager.resolveLocale(preference, systemLanguageTag);
    if (resolved === 'zh-Hant') {
      return ZH_HANT_BUNDLE;
    }
    if (resolved === 'en') {
      return EN_BUNDLE;
    }
    return ZH_HANS_BUNDLE;
  }

  public static formatAppActiveStatus(appName: string, locale: ResolvedAppLocale): string {
    const clean: string = appName.trim().length > 0 ? appName.trim() : 'App';
    if (locale === 'zh-Hant') {
      return `已為${clean}開啟分流`;
    }
    if (locale === 'en') {
      return `Routing active for ${clean}`;
    }
    return `已为${clean}开启分流`;
  }
}
