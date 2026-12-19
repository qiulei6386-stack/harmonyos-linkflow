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
  languageLabelEn: 'English'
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
  languageLabelEn: 'English'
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
  languageLabelEn: 'English'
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
