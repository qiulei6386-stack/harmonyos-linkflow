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
  diagEmptyPrivacySub: string;
  diagExportedReady: string;
  diagShowPreview: string;
  diagHidePreview: string;
  diagPrivacyFooter: string;
  // Home extended labels & authoritative status summaries
  homeMenuOpen: string;
  homeMenuClose: string;
  homeStatusVerifyingDefault: string;
  homeStatusReady: string;
  homeStatusNeedProfile: string;
  homeStatusDisconnecting: string;
  homeStatusConnecting: string;
  homeStatusRetryingOnline: string;
  homeStatusRetryingOffline: string;
  homeStatusReattachTimeout: string;
  homeStatusActionRequired: string;
  homeStatusFailed: string;
  homeStatusVerifiedUsable: string;
  homeStatusVerifyingWeb: string;
  homeStatusIdleNoTraffic: string;
  homeStatusStalledRecovering: string;
  homeStatusConnectedWithReceipt: string;
  homeStatusConnectedSyncing: string;
  homeQuickSwitchTitle: string;
  homeManageProfilesLink: string;
  homeManageSplitLink: string;
  homeViewStatsLink: string;
  // Profiles extended labels
  profilesSortRecent: string;
  profilesSortName: string;
  profilesSortLatency: string;
  profilesRefreshDiffTitle: string;
  profilesRefreshConfirmBtn: string;
  profilesRefreshCancelBtn: string;
  profilesRefreshSelectedRemovedWarn: string;
  profilesChooseBeforeConnecting: string;
  profilesLatencyTesting: string;
  profilesLatencyUnknown: string;
  profilesLatencyVerifiedPrefix: string;
  profilesLatencyTcpUnreachable: string;
  profilesLatencyUnreachable: string;
  profilesEmptyTitle: string;
  profilesEmptySubtitle: string;
  // Split extended labels & local route predictor
  splitConfirmExpandedTitle: string;
  splitConfirmManualTitle: string;
  splitConfirmSubtitle: string;
  splitConfirmApproveBtn: string;
  splitConfirmCancelBtn: string;
  splitConfirmRevertAllBtn: string;
  splitRouteCheckTitle: string;
  splitRouteCheckSubtitle: string;
  splitRouteCheckPlaceholder: string;
  splitRouteCheckBtn: string;
  splitRouteCheckClearBtn: string;
  splitRouteCheckActiveLabel: string;
  splitRouteCheckDraftLabel: string;
  splitRouteCheckDiffBadge: string;
  // Settings extended labels & backup resolution choices
  settingsAllowBgTitle: string;
  settingsAllowBgDesc: string;
  settingsLowPowerTitle: string;
  settingsLowPowerDesc: string;
  settingsAutoReconnectTitle: string;
  settingsAutoReconnectDesc: string;
  settingsViewLogsBtn: string;
  settingsDiagVpnService: string;
  settingsDiagNetPerm: string;
  settingsDiagPowerState: string;
  settingsDiagNotifCard: string;
  settingsDiagQuickSurface: string;
  settingsPrivacySummary: string;
  settingsPrivacyPolicyTitle: string;
  settingsPrivacyPolicyDesc: string;
  settingsExportDiagBtn: string;
  settingsBackupCardTitle: string;
  settingsBackupCardDesc: string;
  settingsBackupSecurityNote: string;
  settingsBackupPassphrasePlaceholder: string;
  settingsBackupMissingNodesTitle: string;
  settingsBackupActionRebind: string;
  settingsBackupActionDisable: string;
  settingsBackupActionFollowPrimary: string;
  settingsBackupNoLocalNodesHint: string;
  settingsBackupConfirmRestoreBtn: string;
  settingsBackupCancelRestoreBtn: string;
  settingsClearHistoryHint: string;
  settingsClearTrafficBtn: string;
  settingsClearLogsBtn: string;
  settingsClearLatencyBtn: string;
  settingsConfirmClearBtn: string;
  settingsCancelBtn: string;
  settingsLicensesTitle: string;
  settingsLicensesDesc: string;
  settingsSystemLimitNote: string;
  settingsCoreEngineFooter: string;
  // TrafficStats extended labels
  statsDailyDurationLabel: string;
  statsWeeklyDurationLabel: string;
  statsActiveTunnelDurationLabel: string;
  statsNoRecordLabel: string;
  statsNoSessionHistory: string;
  statsSessionActiveBadge: string;
  statsChartEmptySub: string;
  statsPrevDay: string;
  statsNextDay: string;
  statsPrevWeek: string;
  statsNextWeek: string;
  // Batch 5 P1 #8 remaining i18n keys (Profiles import/refresh/latency, Settings permissions, Split advanced)
  profilesImportTitle: string;
  profilesCancelBtn: string;
  profilesCancelImportA11y: string;
  profilesPrivacyShieldNote: string;
  profilesQrScanBtn: string;
  profilesQrScanningBtn: string;
  profilesRefreshAffectedAppsNotePrefix: string;
  profilesRefreshAffectedAppsNoteSuffix: string;
  profilesCommitFailedCheckBanner: string;
  profilesLatencyTcpOnlySub: string;
  profilesLatencyVerifiedSub: string;
  profilesLatencyNewerTcpFailedSub: string;
  profilesLatencyNewerVerifiedFailedSub: string;
  settingsPermInternet: string;
  settingsPermNetworkInfo: string;
  settingsPermEntryQuery: string;
  settingsPermVpnNotif: string;
  settingsPermLocalStorage: string;
  settingsPrivacyDocLabel: string;
  splitAdvancedBackA11y: string;
  splitAdvancedSubtitle: string;
  splitPolicyDesignatedDesc: string;
  splitPolicyOverseasDesc: string;
  splitPolicyGlobalDesc: string;
  splitRouteFilterPlaceholder: string;
  splitRouteWebCarrierPrompt: string;
  // Batch 6 i18n keys (Split empty/pending, Profiles masked input/Clash/legacy latency, Settings backup paste/warn, Diag IPv6)
  splitEmptyAppsTitle: string;
  splitEmptyAppsBody: string;
  splitOneClickRevertBtn: string;
  splitResetDefaultBtn: string;
  splitPendingReconnectTitle: string;
  splitPendingPrevStateLabel: string;
  profilesQrScanA11y: string;
  profilesSensitiveMaskedPrefix: string;
  profilesSensitiveMaskedSuffix: string;
  profilesRevealInputBtn: string;
  profilesClearRepasteBtn: string;
  profilesClashPreviewTitle: string;
  profilesClashExpandGroupsPrefix: string;
  profilesClashExpandGroupsSuffix: string;
  profilesClashCollapseGroupsBtn: string;
  profilesLatencyLegacyReview: string;
  profilesLatencyLegacyReviewSub: string;
  settingsBackupHidePasteBtn: string;
  settingsBackupShowPasteBtn: string;
  settingsBackupClearBtn: string;
  settingsBackupPastePlaceholder: string;
  settingsBackupPasteA11y: string;
  settingsBackupPreviewTextBtn: string;
  settingsBackupScopeReconfirmWarn: string;
  diagIpv6CoverageTitle: string;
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
  statsSessionHistoryTitle: '会话历史',
  diagTitle: '诊断日志',
  diagBackLabel: '返回',
  diagFilterAll: '全部',
  diagFilterConn: '连接',
  diagFilterNet: '网络',
  diagFilterPower: '省电与系统',
  diagRefreshBtn: '刷新',
  diagExportBtn: '导出匿名报告',
  diagEmptyHint: '暂无匹配条件的本地脱敏记录',
  diagEmptyPrivacySub: '所有运行日志均在本地自动脱敏，不包含密码、UUID、密钥或订阅链接。',
  diagExportedReady: '已生成匿名脱敏诊断文件',
  diagShowPreview: '查看脱敏预览 ▾',
  diagHidePreview: '收起预览 ▴',
  diagPrivacyFooter: '导出时将自动脱敏，不包含个人身份信息、节点地址、UUID 或敏感内容',
  homeMenuOpen: '打开快捷菜单',
  homeMenuClose: '关闭快捷菜单',
  homeStatusVerifyingDefault: '正在核对系统连接状态，请稍候…',
  homeStatusReady: '已就绪 · 点击上方按钮一键建立安全连接',
  homeStatusNeedProfile: '请先添加您的已授权节点配置',
  homeStatusDisconnecting: '正在断开连接并清理隧道，请稍候',
  homeStatusConnecting: '正在建立 VPN 连接，可随时点击取消',
  homeStatusRetryingOnline: '网络已恢复，正在自动重新连接',
  homeStatusRetryingOffline: '当前无网络连接，已暂停重试等待恢复',
  homeStatusReattachTimeout: '暂未确认系统连接状态，请重新核对或点击安全断开',
  homeStatusActionRequired: '需要完成系统 VPN 授权或确认分流范围（并非断流）',
  homeStatusFailed: '连接未建立或已停止重试，请检查网络或配置后重试',
  homeStatusVerifiedUsable: '已连接，且已确认可以正常联网',
  homeStatusVerifyingWeb: '已连接，正在确认网页是否能正常打开…',
  homeStatusIdleNoTraffic: '已连接，当前空闲暂无业务流量',
  homeStatusStalledRecovering: '检测到网络异常，正在自动尝试恢复',
  homeStatusConnectedWithReceipt: '已连接（分流设置已生效，暂未确认网页是否能正常打开）',
  homeStatusConnectedSyncing: '已连接，正在同步分流状态（暂未确认网页是否能正常打开）',
  homeQuickSwitchTitle: '快捷切换节点',
  homeManageProfilesLink: '管理节点',
  homeManageSplitLink: '调整分流',
  homeViewStatsLink: '查看统计',
  profilesSortRecent: '最近使用',
  profilesSortName: '按名称',
  profilesSortLatency: '按延迟',
  profilesRefreshDiffTitle: '订阅更新差异预览',
  profilesRefreshConfirmBtn: '确认更新订阅',
  profilesRefreshCancelBtn: '取消保留原配置',
  profilesRefreshSelectedRemovedWarn: '这次更新会移除你选中的节点。更新前请先断开或换一个节点。更新后不会自动选择其他节点。',
  profilesChooseBeforeConnecting: '请在「配置」里选择一个节点再连接。',
  profilesLatencyTesting: '检测中',
  profilesLatencyUnknown: '未知',
  profilesLatencyVerifiedPrefix: '已验证',
  profilesLatencyTcpUnreachable: 'TCP 不可达',
  profilesLatencyUnreachable: '不可达',
  profilesEmptyTitle: '还没有保存的节点',
  profilesEmptySubtitle: '点击右上角“导入配置”，粘贴单条链接、机场订阅或扫码即可添加。',
  splitConfirmExpandedTitle: '范围已扩大，请确认后再使用',
  splitConfirmManualTitle: '请确认即将应用的应用范围',
  splitConfirmSubtitle: '确认前请核对最终名单与影响范围，确认后才会保存并在连接/重连时应用：',
  splitConfirmApproveBtn: '确认应用范围',
  splitConfirmCancelBtn: '取消，保持原设置',
  splitConfirmRevertAllBtn: '一键撤回全部手动选择（无损恢复原节点与规则）',
  splitRouteCheckTitle: '会走哪条线路（本地查询）',
  splitRouteCheckSubtitle: '选一个应用并输入域名，仅按本地规则推算线路，不发网络请求、不保存记录。',
  splitRouteCheckPlaceholder: '输入域名或网址（如 translate.google.com 或 baidu.com）',
  splitRouteCheckBtn: '本地查询',
  splitRouteCheckClearBtn: '清空',
  splitRouteCheckActiveLabel: '当前生效方案',
  splitRouteCheckDraftLabel: '当前设置（重连后生效）',
  splitRouteCheckDiffBadge: '与当前生效不同',
  settingsAllowBgTitle: '允许后台运行',
  settingsAllowBgDesc: '在后台维持连接与分流规则（受系统策略限制）；关闭后切至后台将安全断开',
  settingsLowPowerTitle: '低功耗模式',
  settingsLowPowerDesc: '降低后台活跃度与内存占用，熄屏空闲自动降档，减少电量消耗',
  settingsAutoReconnectTitle: '网络切换时自动重连',
  settingsAutoReconnectDesc: '在 Wi-Fi 与移动数据切换后自动恢复连接，无网络时暂停无效拨号',
  settingsViewLogsBtn: '查看日志',
  settingsDiagVpnService: '连接服务',
  settingsDiagNetPerm: '网络权限',
  settingsDiagPowerState: '系统省电状态',
  settingsDiagNotifCard: '通知状态卡片',
  settingsDiagQuickSurface: '桌面卡片与快捷入口',
  settingsPrivacySummary: '节点凭据仅存于系统安全密钥库；绝不自动读取剪贴板、绝不上传已安装应用清单或搜索关键词；订阅更新地址默认不保存。',
  settingsPrivacyPolicyTitle: '隐私说明与权限用途',
  settingsPrivacyPolicyDesc: '查看数据边界、系统权限用途与隐私政策说明',
  settingsExportDiagBtn: '脱敏诊断导出并预览',
  settingsBackupCardTitle: '加密备份与恢复（不含凭据）',
  settingsBackupCardDesc: '导出或恢复主题、语言与分流偏好，默认排除节点凭据、订阅地址与本机密钥',
  settingsBackupSecurityNote: '安全说明：通过系统文件选择器完整保存或打开加密备份文件（PBKDF2-SHA256 + AES-256-GCM）。仅导出可编辑偏好，默认不含节点密码、UUID、服务器地址、订阅链接、设备信息与旧设备范围确认记录。',
  settingsBackupPassphrasePlaceholder: '设置或输入备份口令（至少 8 位）',
  settingsBackupMissingNodesTitle: '本机缺少以下原指定节点，请逐项选择处理方式：',
  settingsBackupActionRebind: '改绑本机节点',
  settingsBackupActionDisable: '停用该项规则',
  settingsBackupActionFollowPrimary: '改为跟随主节点',
  settingsBackupNoLocalNodesHint: '本机暂无可用节点可改绑，可选择“改为跟随主节点”或“停用该项规则”。',
  settingsBackupConfirmRestoreBtn: '确认恢复配置',
  settingsBackupCancelRestoreBtn: '取消保留现状',
  settingsClearHistoryHint: '分项清除本地历史记录（均保留已保存节点与分流设置）',
  settingsClearTrafficBtn: '清除流量与会话',
  settingsClearLogsBtn: '清除诊断日志',
  settingsClearLatencyBtn: '清除延迟记录',
  settingsConfirmClearBtn: '确认清除',
  settingsCancelBtn: '取消',
  settingsLicensesTitle: '开源许可与对应源码',
  settingsLicensesDesc: 'GPL-3.0-or-later · sing-box v1.14.9 · MIT 离线规则包',
  settingsSystemLimitNote: '上述功能的实际可用性取决于 HarmonyOS 的系统策略与设备设置，不提供、也不尝试绕过操作系统的限制。',
  settingsCoreEngineFooter: '核心引擎：sing-box v1.14.9（GPL-3.0-or-later）',
  statsDailyDurationLabel: '当日累计连接时长',
  statsWeeklyDurationLabel: '当周累计连接时长',
  statsActiveTunnelDurationLabel: '本次隧道连续时长',
  statsNoRecordLabel: '暂无记录',
  statsNoSessionHistory: '暂无历史连接会话记录',
  statsSessionActiveBadge: '进行中',
  statsChartEmptySub: '仅记录同会话真实 TUN 转发增量，不生成模拟曲线',
  statsPrevDay: '查看前一天',
  statsNextDay: '查看后一天',
  statsPrevWeek: '查看前一周',
  statsNextWeek: '查看后一周',
  profilesImportTitle: '统一导入连接配置',
  profilesCancelBtn: '取消',
  profilesCancelImportA11y: '取消导入并清空敏感草稿',
  profilesPrivacyShieldNote: '窗口已启用防截屏/任务切换隐私保护；绝不静默读剪贴板、不自动访问链接、不跟随跳转、退出自动清空输入草稿。',
  profilesQrScanBtn: '扫码识别二维码（相机 / 相册）',
  profilesQrScanningBtn: '正在调用系统扫码…',
  profilesRefreshAffectedAppsNotePrefix: '受影响的应用指定节点：',
  profilesRefreshAffectedAppsNoteSuffix: '（确认后若其节点被移除，将自动改回跟随主节点；取消则保留原绑定）',
  profilesCommitFailedCheckBanner: '保存失败，请查看页面顶部提示核对回滚与当前配置状态。',
  profilesLatencyTcpOnlySub: '仅端口握手',
  profilesLatencyVerifiedSub: '实测通道',
  profilesLatencyNewerTcpFailedSub: '最近 TCP 不可达（较早通道记录已过期）',
  profilesLatencyNewerVerifiedFailedSub: '最近通道校验失败（较早端口记录已过期）',
  settingsPermInternet: '• 联网权限（ohos.permission.INTERNET）：仅用于在您主动开启连接后转发所选应用的网络请求，以及在您点击「读取」时单次拉取订阅。',
  settingsPermNetworkInfo: '• 网络状态权限（ohos.permission.GET_NETWORK_INFO）：仅用于感知 Wi-Fi 与移动网络切换、核对系统 VPN 接口状态，实现断网暂停与复网恢复。',
  settingsPermEntryQuery: '• 受限公开入口查询：仅按本机声明清单检测常用应用打开入口，不申请全机应用列表权限，不收集或上传应用清单与搜索词。',
  settingsPermVpnNotif: '• 系统 VPN 与通知授权：均通过系统弹窗由您逐项授权，随时可在系统设置中撤回；未授权或撤权后不会后台自拉起。',
  settingsPermLocalStorage: '• 本地存储与导出：所有节点凭据由系统安全存储加密保存；匿名诊断导出前会自动脱敏，不含账号、密码、UUID、服务器地址或订阅链接。',
  settingsPrivacyDocLabel: '隐私说明文档：',
  splitAdvancedBackA11y: '返回分流页',
  splitAdvancedSubtitle: '会走哪条线路、网站服务组、自定义域名与离线规则包',
  splitPolicyDesignatedDesc: '仅指定服务：仅您勾选的境外服务与自定义代理规则经代理转发，其余流量一律直连。',
  splitPolicyOverseasDesc: '自动选择（国内直连）：局域网、国内域名、国内 IPv4/IPv6 与直连规则直接打开，指定境外服务及未命中直连规则的海外流量经 VPN 与远端加密 DNS 转发。',
  splitPolicyGlobalDesc: '所管应用全部用 VPN：除本地局域网与手动直连网站外，所管应用的其余联网全部走 VPN（扩大范围需重新确认）。',
  splitRouteFilterPlaceholder: '本地筛选应用、浏览器或容器（不留存记录）',
  splitRouteWebCarrierPrompt: '选择实际打开该网站的浏览器或兼容容器：',
  splitEmptyAppsTitle: '还没选好要管理的应用',
  splitEmptyAppsBody: '当前已选应用名单为空，已拒绝连接（绝不会自动改为全部应用）。请至少勾选 1 款应用，或点击下方恢复原设置。',
  splitOneClickRevertBtn: '一键撤回原设置',
  splitResetDefaultBtn: '恢复默认（只管华为浏览器）',
  splitPendingReconnectTitle: '设置已修改，重新连接后才会生效',
  splitPendingPrevStateLabel: '原状态（当前正在生效）',
  profilesQrScanA11y: '扫码识别机场订阅或节点二维码，支持相机和相册图片',
  profilesSensitiveMaskedPrefix: '敏感输入已遮挡保护（共 ',
  profilesSensitiveMaskedSuffix: ' 字符，关闭或退出后自动清空）',
  profilesRevealInputBtn: '显示并编辑原文',
  profilesClearRepasteBtn: '清空重新粘贴',
  profilesClashPreviewTitle: 'Clash 策略组与规则兼容预览',
  profilesClashExpandGroupsPrefix: '展开全部 ',
  profilesClashExpandGroupsSuffix: ' 个策略组 ▾',
  profilesClashCollapseGroupsBtn: '收起部分策略组 ▴',
  profilesLatencyLegacyReview: '历史待复核',
  profilesLatencyLegacyReviewSub: '旧版记录来源未区分，建议重新测速或通道核验',
  settingsBackupHidePasteBtn: '收起文本粘贴恢复 ▴',
  settingsBackupShowPasteBtn: '高级：粘贴完整密文恢复 ▾',
  settingsBackupClearBtn: '清空',
  settingsBackupPastePlaceholder: '粘贴完整加密备份文本，再点下方“校验并预览”',
  settingsBackupPasteA11y: '加密备份密文输入框',
  settingsBackupPreviewTextBtn: '校验并预览文本恢复差异',
  settingsBackupScopeReconfirmWarn: '注意：此备份包含扩大范围或全应用模式。恢复不会沿用旧设备授权，连接前必须在本机重新确认应用范围。',
  diagIpv6CoverageTitle: 'IPv6 覆盖说明'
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
  diagEmptyHint: '暫無符合條件的本機去識別記錄',
  diagEmptyPrivacySub: '所有執行日誌均於本機自動去識別，不含密碼、UUID、金鑰或訂閱連結。',
  diagExportedReady: '已產生匿名去識別診斷檔案',
  diagShowPreview: '檢視預覽 ▾',
  diagHidePreview: '收合預覽 ▴',
  diagPrivacyFooter: '匯出時將自動去識別，不含個人身分資訊、節點位址、UUID 或敏感內容',
  homeMenuOpen: '開啟快捷選單',
  homeMenuClose: '關閉快捷選單',
  homeStatusVerifyingDefault: '正在核對系統連線狀態，請稍候…',
  homeStatusReady: '已就緒 · 點擊上方按鈕一鍵建立安全連線',
  homeStatusNeedProfile: '請先加入您已授權的節點設定',
  homeStatusDisconnecting: '正在中斷連線並清理隧道，請稍候',
  homeStatusConnecting: '正在建立 VPN 連線，可隨時點擊取消',
  homeStatusRetryingOnline: '網路已恢復，正在自動重新連線',
  homeStatusRetryingOffline: '目前無網路連線，已暫停重試等待恢復',
  homeStatusReattachTimeout: '暫未確認系統連線狀態，請重新核對或點擊安全中斷',
  homeStatusActionRequired: '需要完成系統 VPN 授權或確認分流範圍（並非斷線）',
  homeStatusFailed: '連線未建立或已停止重試，請檢查網路或設定後重試',
  homeStatusVerifiedUsable: '已連線，且已確認可正常上網',
  homeStatusVerifyingWeb: '已連線，正在確認網頁是否能正常開啟…',
  homeStatusIdleNoTraffic: '已連線，目前閒置暫無流量',
  homeStatusStalledRecovering: '偵測到網路異常，正在自動嘗試恢復',
  homeStatusConnectedWithReceipt: '已連線（分流設定已生效，暫未確認網頁是否能正常開啟）',
  homeStatusConnectedSyncing: '已連線，正在同步分流狀態（暫未確認網頁是否能正常開啟）',
  homeQuickSwitchTitle: '快捷切換節點',
  homeManageProfilesLink: '管理節點',
  homeManageSplitLink: '調整分流',
  homeViewStatsLink: '檢視統計',
  profilesSortRecent: '最近使用',
  profilesSortName: '依名稱',
  profilesSortLatency: '依延遲',
  profilesRefreshDiffTitle: '訂閱更新差異預覽',
  profilesRefreshConfirmBtn: '確認更新訂閱',
  profilesRefreshCancelBtn: '取消保留原設定',
  profilesRefreshSelectedRemovedWarn: '這次更新會移除你選取的節點。更新前請先中斷連線或更換節點。更新後不會自動選取其他節點。',
  profilesChooseBeforeConnecting: '請在「設定檔」中選取節點再連線。',
  profilesLatencyTesting: '檢測中',
  profilesLatencyUnknown: '未知',
  profilesLatencyVerifiedPrefix: '已驗證',
  profilesLatencyTcpUnreachable: 'TCP 無法連線',
  profilesLatencyUnreachable: '無法連線',
  profilesEmptyTitle: '尚未儲存任何節點',
  profilesEmptySubtitle: '點擊右上角「匯入設定」，貼上單條連結、機場訂閱或掃碼即可加入。',
  splitConfirmExpandedTitle: '範圍已擴大，請確認後再使用',
  splitConfirmManualTitle: '請確認即將套用的應用範圍',
  splitConfirmSubtitle: '確認前請核對最終名單與影響範圍，確認後才會儲存並於連線/重連時套用：',
  splitConfirmApproveBtn: '確認套用範圍',
  splitConfirmCancelBtn: '取消，保持原設定',
  splitConfirmRevertAllBtn: '一鍵撤回全部手動選擇（無損還原原節點與規則）',
  splitRouteCheckTitle: '會走哪條線路（本機查詢）',
  splitRouteCheckSubtitle: '選一個應用並輸入網域，僅依本機規則推算線路，不發網路請求、不儲存記錄。',
  splitRouteCheckPlaceholder: '輸入網域或網址（如 translate.google.com 或 baidu.com）',
  splitRouteCheckBtn: '本機查詢',
  splitRouteCheckClearBtn: '清空',
  splitRouteCheckActiveLabel: '目前生效方案',
  splitRouteCheckDraftLabel: '目前設定（重連後生效）',
  splitRouteCheckDiffBadge: '與目前生效不同',
  settingsAllowBgTitle: '允許背景執行',
  settingsAllowBgDesc: '於背景維持連線與分流規則（受系統策略限制）；關閉後切至背景將安全中斷',
  settingsLowPowerTitle: '低功耗模式',
  settingsLowPowerDesc: '降低背景活躍度與記憶體佔用，鎖屏閒置自動降檔，減少耗電',
  settingsAutoReconnectTitle: '切換網路時自動重連',
  settingsAutoReconnectDesc: '於 Wi-Fi 與行動數據切換後自動恢復連線，無網路時暫停無效撥號',
  settingsViewLogsBtn: '檢視日誌',
  settingsDiagVpnService: '連線服務',
  settingsDiagNetPerm: '網路權限',
  settingsDiagPowerState: '系統省電狀態',
  settingsDiagNotifCard: '通知狀態卡片',
  settingsDiagQuickSurface: '桌面卡片與快捷入口',
  settingsPrivacySummary: '節點憑證僅存於系統安全金鑰庫；絕不自動讀取剪貼簿、絕不上傳已安裝應用清單或搜尋關鍵字；訂閱更新網址預設不儲存。',
  settingsPrivacyPolicyTitle: '隱私說明與權限用途',
  settingsPrivacyPolicyDesc: '檢視資料邊界、系統權限用途與隱私政策說明',
  settingsExportDiagBtn: '去識別診斷匯出並預覽',
  settingsBackupCardTitle: '加密備份與還原（不含憑證）',
  settingsBackupCardDesc: '匯出或還原主題、語言與分流偏好，預設排除節點憑證、訂閱網址與本機金鑰',
  settingsBackupSecurityNote: '安全說明：透過系統檔案選擇器完整儲存或開啟加密備份檔（PBKDF2-SHA256 + AES-256-GCM）。僅匯出可編輯偏好，預設不含節點密碼、UUID、伺服器位址、訂閱連結、裝置資訊與舊裝置範圍確認記錄。',
  settingsBackupPassphrasePlaceholder: '設定或輸入備份口令（至少 8 字元）',
  settingsBackupMissingNodesTitle: '本機缺少以下原指定節點，請逐項選擇處理方式：',
  settingsBackupActionRebind: '改綁本機節點',
  settingsBackupActionDisable: '停用該項規則',
  settingsBackupActionFollowPrimary: '改為跟隨主節點',
  settingsBackupNoLocalNodesHint: '本機尚無可用節點可改綁，可選擇「改為跟隨主節點」或「停用該項規則」。',
  settingsBackupConfirmRestoreBtn: '確認還原設定',
  settingsBackupCancelRestoreBtn: '取消保留現狀',
  settingsClearHistoryHint: '分項清除本機歷史記錄（均保留已儲存節點與分流設定）',
  settingsClearTrafficBtn: '清除流量與連線記錄',
  settingsClearLogsBtn: '清除診斷日誌',
  settingsClearLatencyBtn: '清除延遲記錄',
  settingsConfirmClearBtn: '確認清除',
  settingsCancelBtn: '取消',
  settingsLicensesTitle: '開源授權與對應原始碼',
  settingsLicensesDesc: 'GPL-3.0-or-later · sing-box v1.14.9 · MIT 離線規則包',
  settingsSystemLimitNote: '上述功能的實際可用性取決於 HarmonyOS 的系統策略與裝置設定，不提供、亦不嘗試繞過作業系統限制。',
  settingsCoreEngineFooter: '核心引擎：sing-box v1.14.9（GPL-3.0-or-later）',
  statsDailyDurationLabel: '當日累計連線時長',
  statsWeeklyDurationLabel: '當週累計連線時長',
  statsActiveTunnelDurationLabel: '本次隧道連續時長',
  statsNoRecordLabel: '暫無記錄',
  statsNoSessionHistory: '暫無歷史連線記錄',
  statsSessionActiveBadge: '進行中',
  statsChartEmptySub: '僅記錄同工作階段真實 TUN 轉發增量，不產生模擬曲線',
  statsPrevDay: '檢視前一天',
  statsNextDay: '檢視後一天',
  statsPrevWeek: '檢視前一週',
  statsNextWeek: '檢視後一週',
  profilesImportTitle: '統一匯入連線設定',
  profilesCancelBtn: '取消',
  profilesCancelImportA11y: '取消匯入並清空敏感草稿',
  profilesPrivacyShieldNote: '視窗已啟用防截圖與工作切換隱私保護；絕不靜默讀取剪貼簿、不自動存取連結、不跟隨跳轉，離開即清空輸入草稿。',
  profilesQrScanBtn: '掃碼識別 QR Code（相機 / 相簿）',
  profilesQrScanningBtn: '正在呼叫系統掃碼…',
  profilesRefreshAffectedAppsNotePrefix: '受影響的應用指定節點：',
  profilesRefreshAffectedAppsNoteSuffix: '（確認後若其節點被移除，將自動改回跟隨主節點；取消則保留原綁定）',
  profilesCommitFailedCheckBanner: '儲存失敗，請檢視頁面頂端提示核對回滾與目前設定狀態。',
  profilesLatencyTcpOnlySub: '僅連接埠握手',
  profilesLatencyVerifiedSub: '實測通道',
  profilesLatencyNewerTcpFailedSub: '最近 TCP 不可達（較早通道記錄已過期）',
  profilesLatencyNewerVerifiedFailedSub: '最近通道校驗失敗（較早連接埠記錄已過期）',
  settingsPermInternet: '• 網路權限（ohos.permission.INTERNET）：僅用於在您主動開啟連線後轉發所選應用的網路請求，以及在您點擊「讀取」時單次拉取訂閱。',
  settingsPermNetworkInfo: '• 網路狀態權限（ohos.permission.GET_NETWORK_INFO）：僅用於感知 Wi-Fi 與行動網路切換、核對系統 VPN 介面狀態，實現斷網暫停與復網恢復。',
  settingsPermEntryQuery: '• 受限公開入口查詢：僅依本機宣告清單偵測常用應用開啟入口，不申請全機應用清單權限，不收集或上傳應用清單與搜尋詞。',
  settingsPermVpnNotif: '• 系統 VPN 與通知授權：均透過系統視窗由您逐項授權，隨時可在系統設定中撤回；未授權或撤權後不會在背景自動重啟。',
  settingsPermLocalStorage: '• 本機儲存與匯出：所有節點憑證由系統安全儲存加密保存；匿名診斷匯出前會自動去識別化，不含帳號、密碼、UUID、伺服器位址或訂閱連結。',
  settingsPrivacyDocLabel: '隱私說明文件：',
  splitAdvancedBackA11y: '返回分流頁',
  splitAdvancedSubtitle: '會走哪條線路、網站服務組、自訂網域與離線規則包',
  splitPolicyDesignatedDesc: '僅指定服務：僅您勾選的境外服務與自訂代理規則經代理轉發，其餘流量一律直連。',
  splitPolicyOverseasDesc: '自動選擇（國內直連）：區域網路、國內網域、國內 IPv4/IPv6 與直連規則直接開啟，指定境外服務及未命中直連規則的海外流量經 VPN 與遠端加密 DNS 轉發。',
  splitPolicyGlobalDesc: '所管應用全部用 VPN：除本機區域網路與手動直連網站外，所管應用的其餘連線全部走 VPN（擴大範圍需重新確認）。',
  splitRouteFilterPlaceholder: '本機篩選應用、瀏覽器或容器（不留存記錄）',
  splitRouteWebCarrierPrompt: '選擇實際開啟該網站的瀏覽器或相容容器：',
  splitEmptyAppsTitle: '尚未選好要管理的應用',
  splitEmptyAppsBody: '目前所選應用名單為空，已拒絕連線（絕不會自動改為全部應用）。請至少勾選 1 款應用，或點擊下方恢復原設定。',
  splitOneClickRevertBtn: '一鍵撤回原設定',
  splitResetDefaultBtn: '恢復預設（只管華為瀏覽器）',
  splitPendingReconnectTitle: '設定已修改，重新連線後才會生效',
  splitPendingPrevStateLabel: '原狀態（目前正在生效）',
  profilesQrScanA11y: '掃碼辨識機場訂閱或節點 QR Code，支援相機與相簿圖片',
  profilesSensitiveMaskedPrefix: '敏感輸入已遮罩保護（共 ',
  profilesSensitiveMaskedSuffix: ' 字元，關閉或離開後自動清空）',
  profilesRevealInputBtn: '顯示並編輯原文',
  profilesClearRepasteBtn: '清空重新貼上',
  profilesClashPreviewTitle: 'Clash 策略組與規則相容預覽',
  profilesClashExpandGroupsPrefix: '展開全部 ',
  profilesClashExpandGroupsSuffix: ' 個策略組 ▾',
  profilesClashCollapseGroupsBtn: '收合部分策略組 ▴',
  profilesLatencyLegacyReview: '歷史待覆核',
  profilesLatencyLegacyReviewSub: '舊版紀錄來源未區分，建議重新測速或通道核驗',
  settingsBackupHidePasteBtn: '收合文字貼上還原 ▴',
  settingsBackupShowPasteBtn: '進階：貼上完整密文還原 ▾',
  settingsBackupClearBtn: '清空',
  settingsBackupPastePlaceholder: '貼上完整加密備份文字，再點下方「校驗並預覽」',
  settingsBackupPasteA11y: '加密備份密文輸入框',
  settingsBackupPreviewTextBtn: '校驗並預覽文字還原差異',
  settingsBackupScopeReconfirmWarn: '注意：此備份包含擴大範圍或全應用模式。還原不會沿用舊裝置授權，連線前必須在本機重新確認應用範圍。',
  diagIpv6CoverageTitle: 'IPv6 覆蓋說明'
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
  diagEmptyHint: 'No matching sanitized local records',
  diagEmptyPrivacySub: 'All runtime logs are redacted locally with zero passwords, UUIDs, keys, or subscription URLs.',
  diagExportedReady: 'Sanitized anonymous report created',
  diagShowPreview: 'Preview Report ▾',
  diagHidePreview: 'Hide Preview ▴',
  diagPrivacyFooter: 'Automatically sanitized on export — zero personal info, server hosts, UUIDs, or credentials',
  homeMenuOpen: 'Open quick menu',
  homeMenuClose: 'Close quick menu',
  homeStatusVerifyingDefault: 'Checking system VPN status…',
  homeStatusReady: 'Ready · Tap above to connect securely',
  homeStatusNeedProfile: 'Import an authorized profile to begin',
  homeStatusDisconnecting: 'Disconnecting and cleaning up tunnel…',
  homeStatusConnecting: 'Connecting VPN — tap anytime to cancel',
  homeStatusRetryingOnline: 'Network restored · Reconnecting automatically',
  homeStatusRetryingOffline: 'Offline · Paused reconnect until network returns',
  homeStatusReattachTimeout: 'Could not verify system VPN state — recheck or disconnect safely',
  homeStatusActionRequired: 'VPN authorization or routing scope confirmation required',
  homeStatusFailed: 'Connection failed or retries stopped — check network or profile',
  homeStatusVerifiedUsable: 'Connected · End-to-end access verified',
  homeStatusVerifyingWeb: 'Connected · Checking real web reachability…',
  homeStatusIdleNoTraffic: 'Connected · Idle with no active traffic',
  homeStatusStalledRecovering: 'Network stall detected · Recovering automatically',
  homeStatusConnectedWithReceipt: 'Connected (routing active · web reachability not yet verified)',
  homeStatusConnectedSyncing: 'Connected · Syncing active routing state',
  homeQuickSwitchTitle: 'Quick Switch',
  homeManageProfilesLink: 'Manage',
  homeManageSplitLink: 'Edit Routing',
  homeViewStatsLink: 'Details',
  profilesSortRecent: 'Recent',
  profilesSortName: 'Name',
  profilesSortLatency: 'Latency',
  profilesRefreshDiffTitle: 'Subscription Update Diff',
  profilesRefreshConfirmBtn: 'Confirm Update',
  profilesRefreshCancelBtn: 'Cancel & Keep Current',
  profilesRefreshSelectedRemovedWarn: 'This update removes your selected node. Disconnect or switch nodes first. LinkFlow will not choose a replacement automatically.',
  profilesChooseBeforeConnecting: 'Choose a node in Profiles before connecting.',
  profilesLatencyTesting: 'Testing',
  profilesLatencyUnknown: 'Unknown',
  profilesLatencyVerifiedPrefix: 'Verified',
  profilesLatencyTcpUnreachable: 'TCP Failed',
  profilesLatencyUnreachable: 'Unreachable',
  profilesEmptyTitle: 'No Saved Nodes Yet',
  profilesEmptySubtitle: 'Tap Import to paste a node URI, subscription, or scan a QR code.',
  splitConfirmExpandedTitle: 'Expanded Scope · Please Confirm',
  splitConfirmManualTitle: 'Confirm App Routing Scope',
  splitConfirmSubtitle: 'Review the final app scope and impact before saving and applying on connect/reconnect:',
  splitConfirmApproveBtn: 'Confirm Scope',
  splitConfirmCancelBtn: 'Cancel & Keep Current',
  splitConfirmRevertAllBtn: 'Revert All Manual Selections (Restore Previous Nodes & Rules)',
  splitRouteCheckTitle: 'Predicted Route Check (Local Only)',
  splitRouteCheckSubtitle: 'Pick an app and enter a domain to inspect local routing rules — no network calls, never saved or logged.',
  splitRouteCheckPlaceholder: 'Enter domain or URL (e.g. translate.google.com or baidu.com)',
  splitRouteCheckBtn: 'Predict Route',
  splitRouteCheckClearBtn: 'Clear',
  splitRouteCheckActiveLabel: 'Active Session Route',
  splitRouteCheckDraftLabel: 'Current Settings (After Reconnect)',
  splitRouteCheckDiffBadge: 'Differs from active',
  settingsAllowBgTitle: 'Allow Background Run',
  settingsAllowBgDesc: 'Maintain VPN connection & routing in background (subject to OS policy); disabling disconnects on background',
  settingsLowPowerTitle: 'Low-Power Mode',
  settingsLowPowerDesc: 'Reduces background activity and steps down automatically when screen is off and idle',
  settingsAutoReconnectTitle: 'Auto-Reconnect on Network Switch',
  settingsAutoReconnectDesc: 'Recovers automatically across Wi-Fi / cellular switches and pauses dialing while offline',
  settingsViewLogsBtn: 'View Logs',
  settingsDiagVpnService: 'VPN Service',
  settingsDiagNetPerm: 'Network Permission',
  settingsDiagPowerState: 'System Power Mode',
  settingsDiagNotifCard: 'Status Notification',
  settingsDiagQuickSurface: 'Home Widget & Shortcuts',
  settingsPrivacySummary: 'Node credentials stay inside the HarmonyOS secure vault. LinkFlow never reads clipboard automatically, never uploads installed app lists or search queries, and keeps subscription URL saving OFF by default.',
  settingsPrivacyPolicyTitle: 'Privacy & Permission Usage',
  settingsPrivacyPolicyDesc: 'Review data boundaries, permissions, and privacy policy',
  settingsExportDiagBtn: 'Export & Preview Sanitized Report',
  settingsBackupCardTitle: 'Encrypted Backup & Restore (No Secrets)',
  settingsBackupCardDesc: 'Export or restore theme, language, and routing preferences; excludes node credentials, URLs, and device keys',
  settingsBackupSecurityNote: 'Security note: Uses the system file picker with PBKDF2-SHA256 + AES-256-GCM. Exports editable preferences only — excludes passwords, UUIDs, server hosts, subscription URLs, device IDs, and prior-device scope confirmations.',
  settingsBackupPassphrasePlaceholder: 'Enter backup passphrase (8+ characters)',
  settingsBackupMissingNodesTitle: 'Missing dedicated nodes on this device — choose how to handle each:',
  settingsBackupActionRebind: 'Rebind Local Node',
  settingsBackupActionDisable: 'Disable Rule',
  settingsBackupActionFollowPrimary: 'Follow Primary',
  settingsBackupNoLocalNodesHint: 'No local nodes available for rebinding; choose Follow Primary or Disable Rule.',
  settingsBackupConfirmRestoreBtn: 'Confirm Restore',
  settingsBackupCancelRestoreBtn: 'Cancel & Keep Current',
  settingsClearHistoryHint: 'Clear local history selectively (saved profiles and routing rules are preserved)',
  settingsClearTrafficBtn: 'Clear Traffic & Sessions',
  settingsClearLogsBtn: 'Clear Diagnostic Logs',
  settingsClearLatencyBtn: 'Clear Latency History',
  settingsConfirmClearBtn: 'Confirm Clear',
  settingsCancelBtn: 'Cancel',
  settingsLicensesTitle: 'Open-Source Licenses & Source Code',
  settingsLicensesDesc: 'GPL-3.0-or-later · sing-box v1.14.9 · MIT Offline Rule Packs',
  settingsSystemLimitNote: 'Availability depends on HarmonyOS system policy and device settings; LinkFlow never attempts to bypass OS restrictions.',
  settingsCoreEngineFooter: 'Core engine: sing-box v1.14.9 (GPL-3.0-or-later)',
  statsDailyDurationLabel: 'Daily Connected Time',
  statsWeeklyDurationLabel: 'Weekly Connected Time',
  statsActiveTunnelDurationLabel: 'Current Continuous Tunnel',
  statsNoRecordLabel: 'No record',
  statsNoSessionHistory: 'No recorded sessions yet',
  statsSessionActiveBadge: 'Active',
  statsChartEmptySub: 'Records real same-session TUN forwarding deltas only — no simulated curves',
  statsPrevDay: 'Previous day',
  statsNextDay: 'Next day',
  statsPrevWeek: 'Previous week',
  statsNextWeek: 'Next week',
  profilesImportTitle: 'Import Connection Config',
  profilesCancelBtn: 'Cancel',
  profilesCancelImportA11y: 'Cancel import and clear sensitive draft',
  profilesPrivacyShieldNote: 'Screenshot and task-switcher privacy protection enabled. Never reads clipboard silently, auto-fetches links, or follows redirects; drafts clear on exit.',
  profilesQrScanBtn: 'Scan QR Code (Camera / Gallery)',
  profilesQrScanningBtn: 'Launching system QR scanner...',
  profilesRefreshAffectedAppsNotePrefix: 'Affected per-app node bindings: ',
  profilesRefreshAffectedAppsNoteSuffix: ' (removed nodes revert to primary node after confirmation; cancel keeps current bindings)',
  profilesCommitFailedCheckBanner: 'Save failed. Check the banner above to verify rollback and current configuration.',
  profilesLatencyTcpOnlySub: 'TCP handshake only',
  profilesLatencyVerifiedSub: 'Verified tunnel',
  profilesLatencyNewerTcpFailedSub: 'Latest TCP probe failed (older tunnel result expired)',
  profilesLatencyNewerVerifiedFailedSub: 'Latest tunnel check failed (older TCP result expired)',
  settingsPermInternet: '• Network permission (ohos.permission.INTERNET): Used only to forward selected app traffic after you connect, and for single explicit subscription fetches.',
  settingsPermNetworkInfo: '• Network state permission (ohos.permission.GET_NETWORK_INFO): Used only to detect Wi-Fi/cellular switches and verify system VPN interface state for pause/recovery.',
  settingsPermEntryQuery: '• Limited public entry query: Checks only declared common app entry schemes locally; never requests full installed-app lists or uploads app lists or searches.',
  settingsPermVpnNotif: '• System VPN and notification authorization: Requested explicitly via system prompts and revocable anytime in system settings; never self-restarts when revoked.',
  settingsPermLocalStorage: '• Local storage and export: All node credentials stay encrypted in system secure storage; diagnostic exports are sanitized to strip secrets, UUIDs, hosts, and subscription URLs.',
  settingsPrivacyDocLabel: 'Privacy documentation: ',
  splitAdvancedBackA11y: 'Back to Routing',
  splitAdvancedSubtitle: 'Route predictor, website service groups, custom domains, and offline rule packs',
  splitPolicyDesignatedDesc: 'Selected sites only: only checked overseas services and custom VPN rules use VPN; all other traffic goes direct.',
  splitPolicyOverseasDesc: 'Auto (China Direct): LAN, China domains/IPs, and direct rules go direct; overseas services and unmatched traffic use VPN and remote encrypted DNS.',
  splitPolicyGlobalDesc: 'All managed apps via VPN: all traffic from managed apps uses VPN except LAN and manual direct websites (scope expansion requires confirmation).',
  splitRouteFilterPlaceholder: 'Filter app / browser / container locally...',
  splitRouteWebCarrierPrompt: 'Select the browser or container app opening this website:',
  splitEmptyAppsTitle: 'No apps selected yet',
  splitEmptyAppsBody: 'Your selected app list is empty, so connection is blocked (never silently expanded to all apps). Select at least 1 app or restore your previous settings below.',
  splitOneClickRevertBtn: 'Revert Previous Settings',
  splitResetDefaultBtn: 'Restore Default (Huawei Browser Only)',
  splitPendingReconnectTitle: 'Settings edited — reconnect to apply',
  splitPendingPrevStateLabel: 'Previous state (currently active)',
  profilesQrScanA11y: 'Scan subscription or node QR code using camera or gallery',
  profilesSensitiveMaskedPrefix: 'Sensitive input masked (',
  profilesSensitiveMaskedSuffix: ' chars; cleared automatically when closed)',
  profilesRevealInputBtn: 'Reveal & Edit Text',
  profilesClearRepasteBtn: 'Clear & Paste Again',
  profilesClashPreviewTitle: 'Clash Proxy Groups & Rules Preview',
  profilesClashExpandGroupsPrefix: 'Show All ',
  profilesClashExpandGroupsSuffix: ' Proxy Groups ▾',
  profilesClashCollapseGroupsBtn: 'Collapse Proxy Groups ▴',
  profilesLatencyLegacyReview: 'Legacy · Re-check',
  profilesLatencyLegacyReviewSub: 'Legacy record source unknown; re-test or verify tunnel recommended',
  settingsBackupHidePasteBtn: 'Hide Paste Restore ▴',
  settingsBackupShowPasteBtn: 'Advanced: Paste Full Ciphertext Restore ▾',
  settingsBackupClearBtn: 'Clear',
  settingsBackupPastePlaceholder: 'Paste full encrypted backup text, then tap Verify & Preview below',
  settingsBackupPasteA11y: 'Encrypted backup ciphertext input',
  settingsBackupPreviewTextBtn: 'Verify & Preview Text Restore Diff',
  settingsBackupScopeReconfirmWarn: 'Notice: this backup includes expanded app scope or All Apps mode. Old device confirmations are never imported; you must reconfirm scope locally before connecting.',
  diagIpv6CoverageTitle: 'IPv6 Coverage Scope'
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
