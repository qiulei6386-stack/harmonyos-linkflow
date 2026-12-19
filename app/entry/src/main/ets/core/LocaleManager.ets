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
  /** `{n}` = number of saved nodes in the subscription (not affected by list filters). */
  profilesTestSubscriptionCount: string;
  profilesTestSubscriptionHint: string;
  /** `{n}` = number of nodes the list currently shows. */
  profilesTestFilteredCount: string;
  profilesTestFilteredHint: string;
  profilesTestFilteredScope: string;
  profilesBatchOffline: string;
  /** Placeholders: `{scope}` `{done}` `{total}` `{ok}`. */
  profilesBatchProgress: string;
  /** Placeholders: `{scope}` `{ok}` `{total}` `{timeout}` `{failed}`. */
  profilesBatchDone: string;
  nodePickerSearchPlaceholder: string;
  nodePickerAllSources: string;
  nodePickerManualSource: string;
  nodePickerFavoritesOnly: string;
  nodePickerFollowPrimaryTitle: string;
  nodePickerFollowPrimaryDesc: string;
  nodePickerUseAction: string;
  nodePickerAssignedBadge: string;
  nodePickerPrimaryBadge: string;
  nodePickerFavoriteBadge: string;
  nodePickerNoSavedNodes: string;
  nodePickerNoMatch: string;
  nodePickerClearFilters: string;
  /** Placeholders: `{n}` matching nodes, `{total}` saved nodes. */
  nodePickerMatchCount: string;
  /** `{n}` = matching nodes not rendered. */
  nodePickerMoreHidden: string;
  nodePickerUntested: string;
  /** `{n}` = older tunnel-verified latency in ms, shown only as an old record. */
  nodePickerStaleVerified: string;
  /** `{n}` = older port-check latency in ms, shown only as an old record. */
  nodePickerStaleTcp: string;
  /** Placeholders: `{owner}` app or rule name, `{node}` node name. */
  nodePickerPickA11y: string;
  /** Placeholder: `{owner}` app or rule name. */
  nodePickerFollowA11y: string;
  splitFavOnlyToggle: string;
  /** `{n}` = number of starred apps. */
  splitFavCount: string;
  splitFavAdd: string;
  splitFavRemove: string;
  splitFavMarked: string;
  /** Placeholder: `{app}` app name. */
  splitFavAddA11y: string;
  /** Placeholder: `{app}` app name. */
  splitFavRemoveA11y: string;
  splitFavEmpty: string;
  /** Placeholder: `{q}` search text. */
  splitFavEmptyForQuery: string;
  splitFavListHint: string;
  splitFavSaveFailed: string;
  profilesImportFromFileBtn: string;
  profilesImportFileHint: string;
  profilesImportFileReading: string;
  /** Placeholders: `{file}` file name, `{n}` importable nodes. */
  profilesImportFileLoaded: string;
  /** Placeholders: `{file}` file name, `{reason}` parser explanation. */
  profilesImportFileInvalid: string;
  /** Placeholders: `{file}` file name, `{host}` masked host. */
  profilesImportFileNeedsFetch: string;
  profilesImportFileUnchanged: string;
  profilesImportFileErrType: string;
  profilesImportFileErrTooLarge: string;
  profilesImportFileErrEmpty: string;
  profilesImportFileErrNotText: string;
  profilesImportFileErrRead: string;
  profilesImportFileErrPicker: string;
  subCheckSwitchTitle: string;
  subCheckSwitchDesc: string;
  subCheckIntervalTitle: string;
  /** `{n}` = hours. */
  subCheckIntervalHours: string;
  /** `{n}` = days. */
  subCheckIntervalDays: string;
  /** `{time}` = clock text. */
  subCheckLastChecked: string;
  subCheckNeverChecked: string;
  /** `{time}` = clock text. */
  subCheckNextEarliest: string;
  subCheckDueNow: string;
  /** `{time}` = clock text. */
  subCheckBackoffUntil: string;
  subCheckForegroundOnly: string;
  /** `{interval}` = interval label. */
  subCheckSaved: string;
  subCheckTurnedOff: string;
  subCheckSaveFailed: string;
  subCheckNeedsSavedUrl: string;
  profilesAvailableOnly: string;
  splitTitle: string;
  simpleSmartHint: string;
  simpleSmartUnverified: string;
  simpleSmartReview: string;
  simpleSmartApps: string;
  simpleSmartRules: string;
  simpleSmartEnableTitle: string;
  simpleSmartEnableBody: string;
  simpleSmartDisableTitle: string;
  simpleSmartBrowserBody: string;
  simpleSmartConfirmOn: string;
  simpleSmartConfirmOff: string;
  simpleSmartCancel: string;
  simpleSmartReconnect: string;
  simpleSmartNoChange: string;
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
  diagSaving: string;
  /** `{file}` = chosen file name, `{size}` = saved size. */
  diagSaveDone: string;
  diagSaveCancelled: string;
  /** `{written}` / `{total}` = bytes. */
  diagSaveIncomplete: string;
  diagSaveErrPicker: string;
  diagSaveErrWrite: string;
  diagSaveErrTooLarge: string;
  diagSaveErrBuild: string;
  diagSaveBlocked: string;
  /** `{n}` = preview length in characters. */
  diagPreviewTruncatedNote: string;
  failoverTitle: string;
  failoverDesc: string;
  failoverSwitchLabel: string;
  failoverCandidatesTitle: string;
  failoverCandidatesEmpty: string;
  failoverAddCandidate: string;
  /** `{n}` = maximum number of backup nodes. */
  failoverAddListTitle: string;
  failoverMoveUp: string;
  failoverMoveDown: string;
  failoverRemove: string;
  failoverPinLabel: string;
  failoverPinDesc: string;
  /** `{name}` = node name. */
  failoverCurrentNode: string;
  failoverNeedCandidate: string;
  failoverSaveFailed: string;
  /** `{n}` = maximum number of backup nodes. */
  failoverTooMany: string;
  /** `{to}` = backup node name. */
  failoverSwitchingNow: string;
  failoverSwitchDone: string;
  failoverSwitchFailedKeep: string;
  failoverStateOff: string;
  failoverStatePinned: string;
  /** `{n}` = switches per window. */
  failoverStateStoppedTooMany: string;
  failoverStateOffline: string;
  /** `{time}` = earliest next switch. */
  failoverStateCooldown: string;
  failoverStateNoCandidate: string;
  failoverStateStopped: string;
  failoverStateNotConnected: string;
  failoverStateNeedsUser: string;
  failoverStateNotNode: string;
  failoverStateRepairing: string;
  failoverStateSwitching: string;
  /** `{n}` / `{total}` = failed checks / threshold. */
  failoverStateWatching: string;
  failoverStateHealthy: string;
  failoverLastSwitchNone: string;
  /** `{time}`, `{from}`, `{to}`, `{reason}`. */
  failoverLastSwitchOk: string;
  failoverLastSwitchFailed: string;
  failoverReasonExhausted: string;
  /** `{n}` = failed checks in a row. */
  failoverReasonRepeated: string;
  failoverAttemptFailedGeneric: string;
  failoverStateScope: string;
  failoverStateDedicated: string;
  failoverAddFirstHint: string;
  failoverOnlyPrimaryHint: string;
  failoverCannotAddCurrent: string;
  failoverOpenProfilesToAdd: string;
  failoverAutoDisabledNoBackup: string;
  failoverCurrentPrimaryBadge: string;
  /** `{to}`, `{current}` */
  failoverRollbackPersistPaused: string;
  failoverContextUnverifiedPaused: string;
  failoverStatePausedNeedReview: string;
  failoverStateWatchingUnverified: string;
  failoverAddSearchPlaceholder: string;
  failoverShowMoreCandidates: string;
  failoverWidgetChooseNode: string;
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
  smartPickFastestBtn: string;
  smartPickCancelBtn: string;
  smartPickRunning: string;
  smartPickBlockedByPin: string;
  smartPickResultVerified: string;
  smartPickResultTcpOnly: string;
  smartPickResultAlreadyOptimal: string;
  smartPickNoUsable: string;
  smartPickOffline: string;
  smartPickDebounced: string;
  smartPickCancelled: string;
  smartPickDedicatedPreservedNote: string;
  smartPickOptInTitle: string;
  smartPickOptInDesc: string;
  smartPickSaveFailed: string;
  // Rule pack standalone local update (Item 9)
  rulePackRemoteUnconfigured: string;
  rulePackImportLocalBtn: string;
  rulePackImportingBtn: string;
  rulePackPreviewTitle: string;
  rulePackPreviewConfirmBtn: string;
  rulePackPreviewCancelBtn: string;
  rulePackVersionUpgrade: string;
  rulePackVersionSame: string;
  rulePackVersionDowngrade: string;
  rulePackDowngradeWarn: string;
  rulePackReconnectNeededNote: string;
  rulePackRemovedServicesWarn: string;
  rulePackImportCancelled: string;
  rulePackUpdatedPendingReconnect: string;
  // Optional IPv6 dual-stack (Item 10)
  ipv6DualStackTitle: string;
  ipv6DualStackDesc: string;
  ipv6DualStackPendingReconnect: string;
  ipv6DualStackSaveFailed: string;
  // Clash proxy groups (Item 11)
  clashGroupsSectionTitle: string;
  clashGroupsActiveBadge: string;
  clashGroupsActivateBtn: string;
  clashGroupsDeactivateBtn: string;
  clashGroupsUnsupportedTitle: string;
  clashGroupsPendingReconnectNote: string;
  clashGroupsDedicatedPriorityNote: string;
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
  profilesTestSubscriptionCount: '测本订阅 {n} 个',
  profilesTestSubscriptionHint: '测这个订阅里已保存的全部节点，包括还没测过和上次失败的，不受搜索和“仅看可用”影响。只检查端口能否连上，不代表代理可用。',
  profilesTestFilteredCount: '测当前筛选 {n} 个',
  profilesTestFilteredHint: '只测列表里现在显示的节点。只检查端口能否连上，不代表代理可用。',
  profilesTestFilteredScope: '当前筛选',
  profilesBatchOffline: '现在没有可用网络，无法测速。',
  profilesBatchProgress: '正在测「{scope}」{done}/{total} · 端口可连 {ok} 个（只检查端口，不代表代理可用）',
  profilesBatchDone: '「{scope}」测完：端口可连 {ok}/{total}，超时 {timeout}，失败 {failed}。这只说明端口能连上，代理是否可用要实际连接后才知道。',
  nodePickerSearchPlaceholder: '搜索节点名称或地区',
  nodePickerAllSources: '全部来源',
  nodePickerManualSource: '手动添加',
  nodePickerFavoritesOnly: '只看收藏',
  nodePickerFollowPrimaryTitle: '跟随当前主节点（默认）',
  nodePickerFollowPrimaryDesc: '不单独固定节点，随首页当前主节点一起切换',
  nodePickerUseAction: '选用',
  nodePickerAssignedBadge: '已指定',
  nodePickerPrimaryBadge: '当前主节点',
  nodePickerFavoriteBadge: '收藏',
  nodePickerNoSavedNodes: '还没有已保存的节点，请先在「配置」页添加节点。',
  nodePickerNoMatch: '没有符合条件的节点，可以清空搜索和筛选再找。',
  nodePickerClearFilters: '清空筛选',
  nodePickerMatchCount: '符合 {n} 个，共 {total} 个',
  nodePickerMoreHidden: '还有 {n} 个没显示，输入名称或地区缩小范围',
  nodePickerUntested: '还没测过',
  nodePickerStaleVerified: '旧记录：之前验证过 {n} ms，最近端口连不上',
  nodePickerStaleTcp: '旧记录：之前端口可连 {n} ms，最近验证失败',
  nodePickerPickA11y: '为 {owner} 选用节点 {node}',
  nodePickerFollowA11y: '{owner} 跟随当前主节点',
  splitFavOnlyToggle: '只看收藏',
  splitFavCount: '已收藏 {n} 个',
  splitFavAdd: '收藏',
  splitFavRemove: '取消收藏',
  splitFavMarked: '已收藏',
  splitFavAddA11y: '收藏 {app}，方便以后快速找到。只影响收藏列表，不改变哪些应用走 VPN。',
  splitFavRemoveA11y: '取消收藏 {app}。只影响收藏列表，不改变哪些应用走 VPN。',
  splitFavEmpty: '还没有收藏的应用。点开应用卡片，再点右上角的星标就能收藏。',
  splitFavEmptyForQuery: '收藏里没有符合“{q}”的应用。',
  splitFavListHint: '收藏只是方便查找，不会改变哪些应用走 VPN。',
  splitFavSaveFailed: '保存收藏失败，已恢复原样，请稍后再试。',
  profilesImportFromFileBtn: '从文件导入',
  profilesImportFileHint: '选一个 .txt、.yaml、.yml 或 .json 文件。文件里的网址不会自动打开，保存前会先让你预览。',
  profilesImportFileReading: '正在读取所选文件…',
  profilesImportFileLoaded: '已读取「{file}」，识别到 {n} 条可导入的节点，请核对预览后确认保存。',
  profilesImportFileInvalid: '「{file}」里没有识别到可导入的节点：{reason}',
  profilesImportFileNeedsFetch: '「{file}」里是一个订阅网址（{host}）。不会自动联网；确认下方保存选项后，点“读取订阅并预览”才会请求。',
  profilesImportFileUnchanged: '已保存的配置没有变化。',
  profilesImportFileErrType: '只能选 .txt、.yaml、.yml 或 .json 文件。',
  profilesImportFileErrTooLarge: '文件超过 2 MB 上限，没有读取。',
  profilesImportFileErrEmpty: '文件是空的，没有可导入的内容。',
  profilesImportFileErrNotText: '文件不是可读的文本，可能已损坏，或不是配置文件。',
  profilesImportFileErrRead: '读取文件失败，请确认文件还在，然后重试。',
  profilesImportFileErrPicker: '无法打开系统文件选择器，请稍后重试。',
  subCheckSwitchTitle: '打开应用时自动检查更新',
  subCheckSwitchDesc: '默认关闭。只在你打开应用并且联网时检查，有变动会先给你看差异，由你确认。',
  subCheckIntervalTitle: '检查间隔',
  subCheckIntervalHours: '{n} 小时',
  subCheckIntervalDays: '{n} 天',
  subCheckLastChecked: '上次检查：{time}',
  subCheckNeverChecked: '还没有检查过',
  subCheckNextEarliest: '最早下次检查：{time}（需要打开应用）',
  subCheckDueNow: '已到检查时间，下次打开应用并联网时会检查',
  subCheckBackoffUntil: '上次检查失败，{time} 之前不会再试',
  subCheckForegroundOnly: '不会在后台联网检查。',
  subCheckSaved: '已保存：打开应用时每 {interval} 检查一次，有变动会先让你确认。',
  subCheckTurnedOff: '已关闭这个订阅的自动检查。',
  subCheckSaveFailed: '没能保存设置，开关和间隔都已恢复原样，请稍后再试。',
  subCheckNeedsSavedUrl: '这个订阅没有保存更新地址，无法自动检查。重新导入并选择保存地址后再开启。',
  profilesAvailableOnly: '仅看可用',
  splitTitle: '智能分流',
  simpleSmartHint: '仅出境易、卓易通和华为浏览器按网站自动分流。',
  simpleSmartUnverified: '暂时无法确认实际范围',
  simpleSmartReview: '有修改待确认，请打开高级设置',
  simpleSmartApps: '应用与节点',
  simpleSmartRules: '网站与规则',
  simpleSmartEnableTitle: '开启智能分流？',
  simpleSmartEnableBody: '仅出境易、卓易通和华为浏览器按网站自动分流，其他应用直连。容器内的后台请求也会参与。',
  simpleSmartDisableTitle: '关闭智能分流？',
  simpleSmartBrowserBody: '关闭后只让华为浏览器参与分流，其他应用直连。',
  simpleSmartConfirmOn: '确认开启',
  simpleSmartConfirmOff: '确认关闭',
  simpleSmartCancel: '取消',
  simpleSmartReconnect: '重新连接并生效',
  simpleSmartNoChange: '设置未改变，请重试。',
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
  diagExportedReady: '诊断报告已保存',
  diagShowPreview: '查看脱敏预览 ▾',
  diagHidePreview: '收起预览 ▴',
  diagPrivacyFooter: '报告只含连接状态、计数和错误代码，不含节点地址、密钥、设备标识、应用名单和访问记录。保存位置由你选择，不会自动上传。',
  diagSaving: '正在打开系统保存窗口…',
  diagSaveDone: '已保存到你选择的文件「{file}」（{size}）。',
  diagSaveCancelled: '已取消保存，没有写入任何文件。',
  diagSaveIncomplete: '文件只写入了一部分（{written}/{total} 字节），这个文件不能用。请重新保存，最好换个位置。',
  diagSaveErrPicker: '无法打开系统保存窗口，请稍后重试。',
  diagSaveErrWrite: '写入所选文件失败，请换个位置重试。',
  diagSaveErrTooLarge: '报告超过大小上限，没有保存。',
  diagSaveErrBuild: '没能生成诊断报告，没有保存任何文件。请稍后再试。',
  diagSaveBlocked: '报告里发现疑似地址或标识，为保护隐私已停止保存。',
  diagPreviewTruncatedNote: '这里只预览前 {n} 个字符，保存的文件是完整报告。',
  failoverTitle: '节点故障自动切换',
  failoverDesc: '当前节点在原地多次自动修复后仍连不上时，按你排好的顺序换到备用节点。断网时只等网络恢复，不会换节点；不会改成直连，也不会改动分流范围、应用专用节点和域名例外。只在 App 运行时生效，不额外唤醒手机。',
  failoverSwitchLabel: '自动换备用节点',
  failoverCandidatesTitle: '备用节点（从上往下依次尝试）',
  failoverCandidatesEmpty: '还没有备用节点。先添加至少一个，才能开启。',
  failoverAddCandidate: '添加备用节点',
  failoverAddListTitle: '点节点名加入备用列表（最多 {n} 个）',
  failoverMoveUp: '上移',
  failoverMoveDown: '下移',
  failoverRemove: '移除',
  failoverPinLabel: '固定当前节点',
  failoverPinDesc: '打开后暂停自动切换，一直用当前节点。',
  failoverCurrentNode: '当前节点：{name}',
  failoverNeedCandidate: '请先添加至少一个备用节点，再开启自动切换。',
  failoverSaveFailed: '保存失败，已恢复原设置，请稍后再试。',
  failoverTooMany: '备用节点最多 {n} 个，请先移除一个。',
  failoverSwitchingNow: '当前节点连不上，正在换到备用节点「{to}」…',
  failoverSwitchDone: '已自动换到备用节点「{to}」。',
  failoverSwitchFailedKeep: '备用节点「{to}」也没连上，已恢复原来的节点选择。',
  failoverStateOff: '自动切换未开启。',
  failoverStatePinned: '已固定当前节点，自动切换已暂停。',
  failoverStateStoppedTooMany: '短时间内已自动切换 {n} 次，已暂停自动切换。请检查网络或节点后手动选择。',
  failoverStateOffline: '没有网络，等网络恢复后再判断，不会换节点。',
  failoverStateCooldown: '刚切换过，{time} 前不会再自动切换，避免来回换。',
  failoverStateNoCandidate: '没有可用的备用节点（都刚失败过或已删除），保持当前选择不变。',
  failoverStateStopped: '你已断开连接，自动切换不会自行连接。',
  failoverStateNotConnected: '未连接，自动切换暂不工作。',
  failoverStateNeedsUser: '需要你处理（例如重新授权），自动切换不会代替你操作。',
  failoverStateNotNode: '这次失败不是节点问题（例如配置或授权），换节点也解决不了。',
  failoverStateRepairing: '正在原节点上自动修复，修不好才会换节点。',
  failoverStateSwitching: '正在换到备用节点…',
  failoverStateWatching: '正在留意当前节点：连续 {n}/{total} 次检测失败。',
  failoverStateHealthy: '当前节点工作正常。',
  failoverLastSwitchNone: '还没有自动切换过。',
  failoverLastSwitchOk: '上次自动切换：{time} 从「{from}」换到「{to}」。原因：{reason}',
  failoverLastSwitchFailed: '上次尝试：{time} 从「{from}」换到「{to}」没有成功，原来的选择已保留。原因：{reason}',
  failoverReasonExhausted: '原节点多次自动修复后仍连不上',
  failoverReasonRepeated: '连续 {n} 次检测都连不通原节点',
  failoverAttemptFailedGeneric: '备用节点没有连上',
  failoverStateScope: '分流范围需要先确认，自动切换没有连接新节点。',
  failoverStateDedicated: '应用专用节点和备用节点有冲突，自动切换没有连接新节点。',
  failoverAddFirstHint: '先添加一个备用节点（不能与当前主节点相同），开关才会启用。',
  failoverOnlyPrimaryHint: '当前列表里只剩正在使用的主节点，请再添加一个其他节点作为备用，开关才会启用。',
  failoverCannotAddCurrent: '不能把当前主节点选作自己的备用节点，请选择其他节点。',
  failoverOpenProfilesToAdd: '前往配置页添加节点',
  failoverAutoDisabledNoBackup: '已没有与当前主节点不同的可用备用节点，自动切换已自动关闭。',
  failoverCurrentPrimaryBadge: '当前主节点（不会自切）',
  failoverRollbackPersistPaused: '备用节点「{to}」未连上，且恢复原节点选择保存失败；当前仍停留在「{current}」，已暂停自动切换，请手动确认节点。',
  failoverContextUnverifiedPaused: '无法核实当前生效的分流范围、专用节点、域名例外、DNS 或规则版本，已暂停自动切换，未应用待生效改动，也未改动分流范围或回退直连。',
  failoverStatePausedNeedReview: '自动切换已暂停，请检查节点选择与分流状态后再手动处理。',
  failoverStateWatchingUnverified: '已连接，待端到端验证后确认可用',
  failoverAddSearchPlaceholder: '搜索可添加的备用节点',
  failoverShowMoreCandidates: '显示更多节点（剩余 {n} 个）',
  failoverWidgetChooseNode: '选择节点',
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
  diagIpv6CoverageTitle: 'IPv6 覆盖说明',
  smartPickFastestBtn: '智能优选',
  smartPickCancelBtn: '取消优选',
  smartPickRunning: '正在智能优选 {done}/{total} · 端口可连 {ok} 个…',
  smartPickBlockedByPin: '已开启“固定当前节点”，未执行智能优选覆盖。',
  smartPickResultVerified: '已按新鲜端到端验证记录优选「{name}」({ms}ms)。',
  smartPickResultTcpOnly: '已优选「{name}」(TCP {ms}ms，仅端口可达，未验证端到端代理可用性)。',
  smartPickResultAlreadyOptimal: '当前节点「{name}」已是优选结果 ({ms}ms)，保持不变。',
  smartPickNoUsable: '暂无可用节点（超时 {timeout}、失败 {failed}、过期 {stale}），未修改当前选择。',
  smartPickOffline: '当前无可用物理网络，无法执行智能优选测速。',
  smartPickDebounced: '操作过于频繁，请稍后再点智能优选。',
  smartPickCancelled: '已取消智能优选，不会修改当前节点。',
  smartPickDedicatedPreservedNote: '已保留 {n} 个应用专用节点绑定不受影响。',
  smartPickOptInTitle: '手动连接前智能优选节点',
  smartPickOptInDesc: '默认关闭。仅在你手动点连接且未固定当前节点时，优先参考新鲜的端到端成功记录；不会自动修改应用专用节点。',
  smartPickSaveFailed: '保存智能优选设置失败，已恢复原状态。',
  rulePackRemoteUnconfigured: '暂未配置可信在线规则更新源（留待后续接入），不会自动联网；支持从本机导入校验规则包并一键回滚。',
  rulePackImportLocalBtn: '导入本地规则包',
  rulePackImportingBtn: '正在校验规则包…',
  rulePackPreviewTitle: '规则包差异预览（确认后才替换）',
  rulePackPreviewConfirmBtn: '确认替换规则包',
  rulePackPreviewCancelBtn: '取消',
  rulePackVersionUpgrade: '版本升级',
  rulePackVersionSame: '同版本替换',
  rulePackVersionDowngrade: '版本降级',
  rulePackDowngradeWarn: '注意：候选规则包版本低于当前版本，请确认后再替换。',
  rulePackReconnectNeededNote: '当前正在连接中，确认替换后不会中断现有隧道，新规则将在下次重新连接后生效。',
  rulePackRemovedServicesWarn: '注意：新规则包不再包含 {n} 个你已启用的网站服务，请核对后再确认。',
  rulePackImportCancelled: '已取消选择本地规则包，当前规则未改动。',
  rulePackUpdatedPendingReconnect: '规则包已更新（v{ver}），当前连接继续按原规则运行，重连后生效。',
  ipv6DualStackTitle: '可选 IPv6 双栈（默认关闭）',
  ipv6DualStackDesc: '默认关闭（仅 IPv4 隧道）。开启后尝试同时在系统 VPN 隧道、sing-box 与 DNS 启用 IPv6；若设备或内核不支持将明确提示并保持原配置，不静默绕过规则。',
  ipv6DualStackPendingReconnect: 'IPv6 双栈设置已保存，将在下次重新连接后生效。',
  ipv6DualStackSaveFailed: '保存 IPv6 双栈设置失败，已恢复原状态。',
  clashGroupsSectionTitle: 'Clash 策略组',
  clashGroupsActiveBadge: '当前路由策略',
  clashGroupsActivateBtn: '作为主路由策略',
  clashGroupsDeactivateBtn: '改回单节点模式',
  clashGroupsUnsupportedTitle: '以下策略组无法等价执行（未导入，不会自动直连）：',
  clashGroupsPendingReconnectNote: '策略组选择已保存，重新连接后将按新策略路由。',
  clashGroupsDedicatedPriorityNote: '已配置的应用专用节点仍保持最高优先级，不被主策略组覆盖。'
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
  profilesTestSubscriptionCount: '測本訂閱 {n} 個',
  profilesTestSubscriptionHint: '測這個訂閱裡已儲存的全部節點，包括還沒測過和上次失敗的，不受搜尋和「僅看可用」影響。只檢查連接埠能否連上，不代表代理可用。',
  profilesTestFilteredCount: '測目前篩選 {n} 個',
  profilesTestFilteredHint: '只測清單裡現在顯示的節點。只檢查連接埠能否連上，不代表代理可用。',
  profilesTestFilteredScope: '目前篩選',
  profilesBatchOffline: '現在沒有可用網路，無法測速。',
  profilesBatchProgress: '正在測「{scope}」{done}/{total} · 連接埠可連 {ok} 個（只檢查連接埠，不代表代理可用）',
  profilesBatchDone: '「{scope}」測完：連接埠可連 {ok}/{total}，逾時 {timeout}，失敗 {failed}。這只說明連接埠能連上，代理是否可用要實際連線後才知道。',
  nodePickerSearchPlaceholder: '搜尋節點名稱或地區',
  nodePickerAllSources: '全部來源',
  nodePickerManualSource: '手動新增',
  nodePickerFavoritesOnly: '只看收藏',
  nodePickerFollowPrimaryTitle: '跟隨目前主節點（預設）',
  nodePickerFollowPrimaryDesc: '不單獨固定節點，隨首頁目前主節點一起切換',
  nodePickerUseAction: '選用',
  nodePickerAssignedBadge: '已指定',
  nodePickerPrimaryBadge: '目前主節點',
  nodePickerFavoriteBadge: '收藏',
  nodePickerNoSavedNodes: '還沒有已儲存的節點，請先在「設定」頁新增節點。',
  nodePickerNoMatch: '沒有符合條件的節點，可以清空搜尋和篩選再找。',
  nodePickerClearFilters: '清空篩選',
  nodePickerMatchCount: '符合 {n} 個，共 {total} 個',
  nodePickerMoreHidden: '還有 {n} 個沒顯示，輸入名稱或地區縮小範圍',
  nodePickerUntested: '還沒測過',
  nodePickerStaleVerified: '舊紀錄：之前驗證過 {n} ms，最近連接埠連不上',
  nodePickerStaleTcp: '舊紀錄：之前連接埠可連 {n} ms，最近驗證失敗',
  nodePickerPickA11y: '為 {owner} 選用節點 {node}',
  nodePickerFollowA11y: '{owner} 跟隨目前主節點',
  splitFavOnlyToggle: '只看收藏',
  splitFavCount: '已收藏 {n} 個',
  splitFavAdd: '收藏',
  splitFavRemove: '取消收藏',
  splitFavMarked: '已收藏',
  splitFavAddA11y: '收藏 {app}，方便之後快速找到。只影響收藏清單，不改變哪些應用走 VPN。',
  splitFavRemoveA11y: '取消收藏 {app}。只影響收藏清單，不改變哪些應用走 VPN。',
  splitFavEmpty: '還沒有收藏的應用。點開應用卡片，再點右上角的星號就能收藏。',
  splitFavEmptyForQuery: '收藏裡沒有符合「{q}」的應用。',
  splitFavListHint: '收藏只是方便查找，不會改變哪些應用走 VPN。',
  splitFavSaveFailed: '儲存收藏失敗，已恢復原樣，請稍後再試。',
  profilesImportFromFileBtn: '從檔案匯入',
  profilesImportFileHint: '選一個 .txt、.yaml、.yml 或 .json 檔案。檔案裡的網址不會自動開啟，儲存前會先讓你預覽。',
  profilesImportFileReading: '正在讀取所選檔案…',
  profilesImportFileLoaded: '已讀取「{file}」，辨識到 {n} 筆可匯入的節點，請核對預覽後確認儲存。',
  profilesImportFileInvalid: '「{file}」裡沒有辨識到可匯入的節點：{reason}',
  profilesImportFileNeedsFetch: '「{file}」裡是一個訂閱網址（{host}）。不會自動連網；確認下方儲存選項後，點「讀取訂閱並預覽」才會請求。',
  profilesImportFileUnchanged: '已儲存的設定沒有變化。',
  profilesImportFileErrType: '只能選 .txt、.yaml、.yml 或 .json 檔案。',
  profilesImportFileErrTooLarge: '檔案超過 2 MB 上限，沒有讀取。',
  profilesImportFileErrEmpty: '檔案是空的，沒有可匯入的內容。',
  profilesImportFileErrNotText: '檔案不是可讀的文字，可能已損毀，或不是設定檔。',
  profilesImportFileErrRead: '讀取檔案失敗，請確認檔案還在，然後重試。',
  profilesImportFileErrPicker: '無法開啟系統檔案選擇器，請稍後重試。',
  subCheckSwitchTitle: '開啟應用時自動檢查更新',
  subCheckSwitchDesc: '預設關閉。只在你開啟應用並且連網時檢查，有變動會先給你看差異，由你確認。',
  subCheckIntervalTitle: '檢查間隔',
  subCheckIntervalHours: '{n} 小時',
  subCheckIntervalDays: '{n} 天',
  subCheckLastChecked: '上次檢查：{time}',
  subCheckNeverChecked: '還沒有檢查過',
  subCheckNextEarliest: '最早下次檢查：{time}（需要開啟應用）',
  subCheckDueNow: '已到檢查時間，下次開啟應用並連網時會檢查',
  subCheckBackoffUntil: '上次檢查失敗，{time} 之前不會再試',
  subCheckForegroundOnly: '不會在背景連網檢查。',
  subCheckSaved: '已儲存：開啟應用時每 {interval} 檢查一次，有變動會先讓你確認。',
  subCheckTurnedOff: '已關閉這個訂閱的自動檢查。',
  subCheckSaveFailed: '沒能儲存設定，開關和間隔都已恢復原樣，請稍後再試。',
  subCheckNeedsSavedUrl: '這個訂閱沒有儲存更新網址，無法自動檢查。重新匯入並選擇儲存網址後再開啟。',
  profilesAvailableOnly: '僅看可用',
  splitTitle: '智慧分流',
  simpleSmartHint: '僅出境易、卓易通和華為瀏覽器依網站自動分流。',
  simpleSmartUnverified: '暫時無法確認實際範圍',
  simpleSmartReview: '有變更待確認，請開啟進階設定',
  simpleSmartApps: '應用與節點',
  simpleSmartRules: '網站與規則',
  simpleSmartEnableTitle: '開啟智慧分流？',
  simpleSmartEnableBody: '僅出境易、卓易通和華為瀏覽器依網站自動分流，其他應用程式直連。容器內的背景請求也會參與。',
  simpleSmartDisableTitle: '關閉智慧分流？',
  simpleSmartBrowserBody: '關閉後只有華為瀏覽器參與分流，其他應用程式直連。',
  simpleSmartConfirmOn: '確認開啟',
  simpleSmartConfirmOff: '確認關閉',
  simpleSmartCancel: '取消',
  simpleSmartReconnect: '重新連線並生效',
  simpleSmartNoChange: '設定未變更，請再試一次。',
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
  diagExportedReady: '診斷報告已儲存',
  diagShowPreview: '檢視預覽 ▾',
  diagHidePreview: '收合預覽 ▴',
  diagPrivacyFooter: '報告只含連線狀態、計數和錯誤代碼，不含節點位址、金鑰、裝置識別碼、應用程式名單和瀏覽記錄。儲存位置由你選擇，不會自動上傳。',
  diagSaving: '正在開啟系統儲存視窗…',
  diagSaveDone: '已儲存到你選擇的檔案「{file}」（{size}）。',
  diagSaveCancelled: '已取消儲存，沒有寫入任何檔案。',
  diagSaveIncomplete: '檔案只寫入了一部分（{written}/{total} 位元組），這個檔案不能用。請重新儲存，最好換個位置。',
  diagSaveErrPicker: '無法開啟系統儲存視窗，請稍後重試。',
  diagSaveErrWrite: '寫入所選檔案失敗，請換個位置重試。',
  diagSaveErrTooLarge: '報告超過大小上限，沒有儲存。',
  diagSaveErrBuild: '沒能產生診斷報告，沒有儲存任何檔案。請稍後再試。',
  diagSaveBlocked: '報告裡發現疑似位址或識別碼，為保護隱私已停止儲存。',
  diagPreviewTruncatedNote: '這裡只預覽前 {n} 個字元，儲存的檔案是完整報告。',
  failoverTitle: '節點故障自動切換',
  failoverDesc: '目前節點在原地多次自動修復後仍連不上時，依你排好的順序換到備用節點。斷網時只等網路恢復，不會換節點；不會改成直連，也不會改動分流範圍、應用程式專用節點和網域例外。只在 App 執行時生效，不額外喚醒手機。',
  failoverSwitchLabel: '自動換備用節點',
  failoverCandidatesTitle: '備用節點（由上往下依序嘗試）',
  failoverCandidatesEmpty: '還沒有備用節點。先新增至少一個，才能開啟。',
  failoverAddCandidate: '新增備用節點',
  failoverAddListTitle: '點節點名稱加入備用清單（最多 {n} 個）',
  failoverMoveUp: '上移',
  failoverMoveDown: '下移',
  failoverRemove: '移除',
  failoverPinLabel: '固定目前節點',
  failoverPinDesc: '開啟後暫停自動切換，一直使用目前節點。',
  failoverCurrentNode: '目前節點：{name}',
  failoverNeedCandidate: '請先新增至少一個備用節點，再開啟自動切換。',
  failoverSaveFailed: '儲存失敗，已恢復原設定，請稍後再試。',
  failoverTooMany: '備用節點最多 {n} 個，請先移除一個。',
  failoverSwitchingNow: '目前節點連不上，正在換到備用節點「{to}」…',
  failoverSwitchDone: '已自動換到備用節點「{to}」。',
  failoverSwitchFailedKeep: '備用節點「{to}」也沒連上，已恢復原本的節點選擇。',
  failoverStateOff: '自動切換未開啟。',
  failoverStatePinned: '已固定目前節點，自動切換已暫停。',
  failoverStateStoppedTooMany: '短時間內已自動切換 {n} 次，已暫停自動切換。請檢查網路或節點後手動選擇。',
  failoverStateOffline: '沒有網路，等網路恢復後再判斷，不會換節點。',
  failoverStateCooldown: '剛切換過，{time} 前不會再自動切換，避免來回切換。',
  failoverStateNoCandidate: '沒有可用的備用節點（都剛失敗過或已刪除），維持目前選擇不變。',
  failoverStateStopped: '你已中斷連線，自動切換不會自行連線。',
  failoverStateNotConnected: '未連線，自動切換暫不運作。',
  failoverStateNeedsUser: '需要你處理（例如重新授權），自動切換不會代替你操作。',
  failoverStateNotNode: '這次失敗不是節點問題（例如設定或授權），換節點也解決不了。',
  failoverStateRepairing: '正在原節點上自動修復，修不好才會換節點。',
  failoverStateSwitching: '正在換到備用節點…',
  failoverStateWatching: '正在留意目前節點：連續 {n}/{total} 次檢測失敗。',
  failoverStateHealthy: '目前節點運作正常。',
  failoverLastSwitchNone: '還沒有自動切換過。',
  failoverLastSwitchOk: '上次自動切換：{time} 從「{from}」換到「{to}」。原因：{reason}',
  failoverLastSwitchFailed: '上次嘗試：{time} 從「{from}」換到「{to}」沒有成功，原本的選擇已保留。原因：{reason}',
  failoverReasonExhausted: '原節點多次自動修復後仍連不上',
  failoverReasonRepeated: '連續 {n} 次檢測都連不通原節點',
  failoverAttemptFailedGeneric: '備用節點沒有連上',
  failoverStateScope: '分流範圍需要先確認，自動切換沒有連接新節點。',
  failoverStateDedicated: '應用程式專用節點和備用節點有衝突，自動切換沒有連接新節點。',
  failoverAddFirstHint: '請先新增一個備用節點（不能與目前主節點相同），開關才會啟用。',
  failoverOnlyPrimaryHint: '目前清單裡只剩正在使用的主節點，請再新增一個其他節點作為備用，開關才會啟用。',
  failoverCannotAddCurrent: '不能把目前主節點選作自己的備用節點，請選擇其他節點。',
  failoverOpenProfilesToAdd: '前往設定頁新增節點',
  failoverAutoDisabledNoBackup: '已沒有與目前主節點不同的可用備用節點，自動切換已自動關閉。',
  failoverCurrentPrimaryBadge: '目前主節點（不會自切）',
  failoverRollbackPersistPaused: '備用節點「{to}」未連上，且恢復原節點選擇儲存失敗；目前仍停留在「{current}」，已暫停自動切換，請手動確認節點。',
  failoverContextUnverifiedPaused: '無法核實目前生效的分流範圍、專用節點、網域例外、DNS 或規則版本，已暫停自動切換，未套用待生效改動，也未改動分流範圍或退回直連。',
  failoverStatePausedNeedReview: '自動切換已暫停，請檢查節點選擇與分流狀態後再手動處理。',
  failoverStateWatchingUnverified: '已連線，待端到端驗證後確認可用',
  failoverAddSearchPlaceholder: '搜尋可新增的備用節點',
  failoverShowMoreCandidates: '顯示更多節點（剩餘 {n} 個）',
  failoverWidgetChooseNode: '選擇節點',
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
  diagIpv6CoverageTitle: 'IPv6 覆蓋說明',
  smartPickFastestBtn: '智慧優選',
  smartPickCancelBtn: '取消優選',
  smartPickRunning: '正在智慧優選 {done}/{total} · 連接埠可連 {ok} 個…',
  smartPickBlockedByPin: '已開啟「固定目前節點」，未執行智慧優選覆蓋。',
  smartPickResultVerified: '已依新鮮端到端驗證紀錄優選「{name}」({ms}ms)。',
  smartPickResultTcpOnly: '已優選「{name}」(TCP {ms}ms，僅連接埠可達，未驗證端到端代理可用性)。',
  smartPickResultAlreadyOptimal: '目前節點「{name}」已是優選結果 ({ms}ms)，保持不變。',
  smartPickNoUsable: '暫無可用節點（逾時 {timeout}、失敗 {failed}、過期 {stale}），未修改目前選擇。',
  smartPickOffline: '目前無可用實體網路，無法執行智慧優選測速。',
  smartPickDebounced: '操作過於頻繁，請稍後再點智慧優選。',
  smartPickCancelled: '已取消智慧優選，不會修改目前節點。',
  smartPickDedicatedPreservedNote: '已保留 {n} 個應用專用節點綁定不受影響。',
  smartPickOptInTitle: '手動連線前智慧優選節點',
  smartPickOptInDesc: '預設關閉。僅在你手動點連線且未固定目前節點時，優先參考新鮮的端到端成功紀錄；不會自動修改應用專用節點。',
  smartPickSaveFailed: '儲存智慧優選設定失敗，已恢復原狀態。',
  rulePackRemoteUnconfigured: '暫未設定可信線上規則更新來源（留待後續接入），不會自動連網；支援從本機匯入校驗規則包並一鍵回滾。',
  rulePackImportLocalBtn: '匯入本機規則包',
  rulePackImportingBtn: '正在校驗規則包…',
  rulePackPreviewTitle: '規則包差異預覽（確認後才替換）',
  rulePackPreviewConfirmBtn: '確認替換規則包',
  rulePackPreviewCancelBtn: '取消',
  rulePackVersionUpgrade: '版本升級',
  rulePackVersionSame: '同版本替換',
  rulePackVersionDowngrade: '版本降級',
  rulePackDowngradeWarn: '注意：候選規則包版本低於目前版本，請確認後再替換。',
  rulePackReconnectNeededNote: '目前正在連線中，確認替換後不會中斷現有隧道，新規則將在下次重新連線後生效。',
  rulePackRemovedServicesWarn: '注意：新規則包不再包含 {n} 個你已啟用的網站服務，請核對後再確認。',
  rulePackImportCancelled: '已取消選擇本機規則包，目前規則未改動。',
  rulePackUpdatedPendingReconnect: '規則包已更新（v{ver}），目前連線繼續按原規則運行，重連後生效。',
  ipv6DualStackTitle: '可選 IPv6 雙棧（預設關閉）',
  ipv6DualStackDesc: '預設關閉（僅 IPv4 隧道）。開啟後嘗試同時在系統 VPN 隧道、sing-box 與 DNS 啟用 IPv6；若裝置或核心不支援將明確提示並保持原設定，不靜默繞過規則。',
  ipv6DualStackPendingReconnect: 'IPv6 雙棧設定已儲存，將在下次重新連線後生效。',
  ipv6DualStackSaveFailed: '儲存 IPv6 雙棧設定失敗，已恢復原狀態。',
  clashGroupsSectionTitle: 'Clash 策略組',
  clashGroupsActiveBadge: '目前路由策略',
  clashGroupsActivateBtn: '作為主路由策略',
  clashGroupsDeactivateBtn: '改回單節點模式',
  clashGroupsUnsupportedTitle: '以下策略組無法等價執行（未匯入，不會自動直連）：',
  clashGroupsPendingReconnectNote: '策略組選擇已儲存，重新連線後將依新策略路由。',
  clashGroupsDedicatedPriorityNote: '已設定的應用專用節點仍保持最高優先順序，不被主策略組覆蓋。'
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
  profilesTestSubscriptionCount: 'Test all {n} in subscription',
  profilesTestSubscriptionHint: 'Tests every saved node in this subscription, including untested and previously failed ones. Search and "Reachable Only" do not limit it. This only checks that the port answers, not that the proxy works.',
  profilesTestFilteredCount: 'Test {n} shown',
  profilesTestFilteredHint: 'Tests only the nodes the list shows now. This only checks that the port answers, not that the proxy works.',
  profilesTestFilteredScope: 'Current filter',
  profilesBatchOffline: 'No network right now, so nodes cannot be tested.',
  profilesBatchProgress: 'Testing "{scope}" {done}/{total} · {ok} ports answered (port check only, not proof the proxy works)',
  profilesBatchDone: '"{scope}" tested: {ok}/{total} ports answered, {timeout} timed out, {failed} failed. This only shows the port answers; connect to confirm the proxy works.',
  nodePickerSearchPlaceholder: 'Search node name or region',
  nodePickerAllSources: 'All sources',
  nodePickerManualSource: 'Added manually',
  nodePickerFavoritesOnly: 'Favorites only',
  nodePickerFollowPrimaryTitle: 'Follow the main node (default)',
  nodePickerFollowPrimaryDesc: 'No fixed node here; it switches together with the main node on Home',
  nodePickerUseAction: 'Use',
  nodePickerAssignedBadge: 'Assigned',
  nodePickerPrimaryBadge: 'Main node',
  nodePickerFavoriteBadge: 'Favorite',
  nodePickerNoSavedNodes: 'No saved nodes yet. Add one on the Profiles page first.',
  nodePickerNoMatch: 'No node matches. Clear the search and filters to see more.',
  nodePickerClearFilters: 'Clear filters',
  nodePickerMatchCount: '{n} match, {total} saved',
  nodePickerMoreHidden: '{n} more not shown. Type a name or region to narrow down.',
  nodePickerUntested: 'Not tested yet',
  nodePickerStaleVerified: 'Old record: verified at {n} ms earlier; the port stopped answering since',
  nodePickerStaleTcp: 'Old record: port answered in {n} ms earlier; verification failed since',
  nodePickerPickA11y: 'Use node {node} for {owner}',
  nodePickerFollowA11y: '{owner} follows the main node',
  splitFavOnlyToggle: 'Favorites only',
  splitFavCount: '{n} starred',
  splitFavAdd: 'Star',
  splitFavRemove: 'Unstar',
  splitFavMarked: 'Starred',
  splitFavAddA11y: 'Star {app} to find it quickly later. This only changes the favorites list, not which apps use the VPN.',
  splitFavRemoveA11y: 'Unstar {app}. This only changes the favorites list, not which apps use the VPN.',
  splitFavEmpty: 'No starred apps yet. Open an app card and tap the star in its top right corner.',
  splitFavEmptyForQuery: 'No starred app matches "{q}".',
  splitFavListHint: 'Starring is only for finding apps faster. It does not change which apps use the VPN.',
  splitFavSaveFailed: 'Could not save the favorite. Nothing was changed; please try again later.',
  profilesImportFromFileBtn: 'Import from file',
  profilesImportFileHint: 'Pick one .txt, .yaml, .yml or .json file. Web addresses inside it are never opened automatically, and you get a preview before anything is saved.',
  profilesImportFileReading: 'Reading the selected file…',
  profilesImportFileLoaded: 'Read "{file}": {n} nodes can be imported. Check the preview, then confirm to save.',
  profilesImportFileInvalid: 'No importable node was found in "{file}": {reason}',
  profilesImportFileNeedsFetch: '"{file}" contains a subscription address ({host}). Nothing is requested automatically; check the save options below, then tap "Fetch & Preview" to request it.',
  profilesImportFileUnchanged: 'Your saved profiles were not changed.',
  profilesImportFileErrType: 'Only .txt, .yaml, .yml or .json files can be picked.',
  profilesImportFileErrTooLarge: 'The file is larger than the 2 MB limit and was not read.',
  profilesImportFileErrEmpty: 'The file is empty, so there is nothing to import.',
  profilesImportFileErrNotText: 'The file is not readable text. It may be damaged or not a profile file.',
  profilesImportFileErrRead: 'The file could not be read. Check that it still exists and try again.',
  profilesImportFileErrPicker: 'The system file picker could not be opened. Please try again later.',
  subCheckSwitchTitle: 'Check for updates while the app is open',
  subCheckSwitchDesc: 'Off by default. It only checks while you have the app open and are online. Changes are shown to you first and need your confirmation.',
  subCheckIntervalTitle: 'Check every',
  subCheckIntervalHours: '{n} h',
  subCheckIntervalDays: '{n} days',
  subCheckLastChecked: 'Last checked: {time}',
  subCheckNeverChecked: 'Not checked yet',
  subCheckNextEarliest: 'Earliest next check: {time} (the app must be open)',
  subCheckDueNow: 'Due now. It is checked the next time the app is open and online.',
  subCheckBackoffUntil: 'The last check failed. No retry before {time}.',
  subCheckForegroundOnly: 'Nothing is checked in the background.',
  subCheckSaved: 'Saved: checked every {interval} while the app is open. Changes need your confirmation first.',
  subCheckTurnedOff: 'Automatic checks are off for this subscription.',
  subCheckSaveFailed: 'The setting could not be saved. The switch and the interval are back to what they were; please try again later.',
  subCheckNeedsSavedUrl: 'The update address of this subscription was not saved, so it cannot be checked automatically. Import it again and choose to save the address.',
  profilesAvailableOnly: 'Reachable Only',
  splitTitle: 'Smart Routing',
  simpleSmartHint: 'Route only EasyAbroad, DroiTong and Huawei Browser by website.',
  simpleSmartUnverified: 'Cannot verify which apps are covered yet',
  simpleSmartReview: 'Open Advanced to confirm your changes',
  simpleSmartApps: 'Apps & Nodes',
  simpleSmartRules: 'Websites & Rules',
  simpleSmartEnableTitle: 'Turn on Smart Routing?',
  simpleSmartEnableBody: 'Route only EasyAbroad, DroiTong and Huawei Browser by website, including background requests inside the containers. Other apps connect directly.',
  simpleSmartDisableTitle: 'Turn off Smart Routing?',
  simpleSmartBrowserBody: 'Only Huawei Browser will use routing. Other apps will connect directly.',
  simpleSmartConfirmOn: 'Turn On',
  simpleSmartConfirmOff: 'Turn Off',
  simpleSmartCancel: 'Cancel',
  simpleSmartReconnect: 'Reconnect & Apply',
  simpleSmartNoChange: 'Settings are unchanged. Please try again.',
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
  diagExportedReady: 'Diagnostics report saved',
  diagShowPreview: 'Preview Report ▾',
  diagHidePreview: 'Hide Preview ▴',
  diagPrivacyFooter: 'The report holds only connection states, counts and error codes. It never contains server addresses, keys, device identifiers, app lists or visited content. You choose where it is saved, and it is never uploaded.',
  diagSaving: 'Opening the system save window…',
  diagSaveDone: 'Saved to "{file}" ({size}), the file you chose.',
  diagSaveCancelled: 'Saving was cancelled. No file was written.',
  diagSaveIncomplete: 'Only part of the file was written ({written} of {total} bytes), so it cannot be used. Please save again, ideally to another location.',
  diagSaveErrPicker: 'The system save window could not be opened. Please try again later.',
  diagSaveErrWrite: 'Could not write to the chosen file. Please try another location.',
  diagSaveErrTooLarge: 'The report is larger than the size limit and was not saved.',
  diagSaveErrBuild: 'The diagnostics report could not be created, so nothing was saved. Please try again later.',
  diagSaveBlocked: 'Something that looks like an address or identifier was found in the report, so saving was stopped to protect your privacy.',
  diagPreviewTruncatedNote: 'Only the first {n} characters are previewed here; the saved file holds the complete report.',
  failoverTitle: 'Automatic backup node',
  failoverDesc: 'When the current node still cannot connect after several automatic repairs, LinkFlow switches to your backup nodes in the order you set. Without a network it only waits and never switches. It never goes direct and never changes your split scope, per-app nodes or domain exceptions. It works only while the app is running and never wakes the phone.',
  failoverSwitchLabel: 'Switch to a backup node automatically',
  failoverCandidatesTitle: 'Backup nodes (tried from top to bottom)',
  failoverCandidatesEmpty: 'No backup nodes yet. Add at least one to turn this on.',
  failoverAddCandidate: 'Add backup node',
  failoverAddListTitle: 'Tap a node to add it (up to {n})',
  failoverMoveUp: 'Move up',
  failoverMoveDown: 'Move down',
  failoverRemove: 'Remove',
  failoverPinLabel: 'Keep the current node',
  failoverPinDesc: 'Pauses automatic switching and stays on the current node.',
  failoverCurrentNode: 'Current node: {name}',
  failoverNeedCandidate: 'Add at least one backup node before turning on automatic switching.',
  failoverSaveFailed: 'Could not save. The previous settings were kept; please try again later.',
  failoverTooMany: 'You can have up to {n} backup nodes. Remove one first.',
  failoverSwitchingNow: 'The current node cannot be reached. Switching to backup node "{to}"…',
  failoverSwitchDone: 'Switched to backup node "{to}" automatically.',
  failoverSwitchFailedKeep: 'Backup node "{to}" did not connect either. Your previous node choice was restored.',
  failoverStateOff: 'Automatic switching is off.',
  failoverStatePinned: 'The current node is kept; automatic switching is paused.',
  failoverStateStoppedTooMany: 'Switched {n} times in a short while, so automatic switching is paused. Check your network or nodes and choose one yourself.',
  failoverStateOffline: 'No network. Waiting for it to come back; nodes are not switched meanwhile.',
  failoverStateCooldown: 'Just switched. No further automatic switch before {time}, to avoid switching back and forth.',
  failoverStateNoCandidate: 'No backup node is available right now (all failed recently or were deleted). Your current choice is kept.',
  failoverStateStopped: 'You disconnected, so automatic switching will not connect on its own.',
  failoverStateNotConnected: 'Not connected; automatic switching is idle.',
  failoverStateNeedsUser: 'Your action is needed (for example, allowing the VPN again). Automatic switching will not do it for you.',
  failoverStateNotNode: 'This failure is not caused by the node (for example settings or permission), so switching would not help.',
  failoverStateRepairing: 'Repairing the current node automatically; it switches only if that does not help.',
  failoverStateSwitching: 'Switching to a backup node…',
  failoverStateWatching: 'Watching the current node: {n} of {total} checks failed in a row.',
  failoverStateHealthy: 'The current node works normally.',
  failoverLastSwitchNone: 'No automatic switch yet.',
  failoverLastSwitchOk: 'Last automatic switch: {time} from "{from}" to "{to}". Reason: {reason}',
  failoverLastSwitchFailed: 'Last attempt: {time} from "{from}" to "{to}" did not succeed; the previous choice was kept. Reason: {reason}',
  failoverReasonExhausted: 'the previous node still could not connect after several automatic repairs',
  failoverReasonRepeated: '{n} checks in a row could not reach the previous node',
  failoverAttemptFailedGeneric: 'the backup node did not connect',
  failoverStateScope: 'the split scope must be confirmed first, so no new node was connected',
  failoverStateDedicated: 'a per-app node conflicts with the backup node, so no new node was connected',
  failoverAddFirstHint: 'Add a backup node first (different from the current primary node) to enable this switch.',
  failoverOnlyPrimaryHint: 'Only the current primary node is in the backup list. Add another node first to enable this switch.',
  failoverCannotAddCurrent: 'You cannot add the current primary node as its own backup. Choose another node.',
  failoverOpenProfilesToAdd: 'Open Profiles to add a node',
  failoverAutoDisabledNoBackup: 'No backup node different from the current primary remains, so automatic switching was turned off.',
  failoverCurrentPrimaryBadge: 'Current primary (skipped)',
  failoverRollbackPersistPaused: 'Backup node "{to}" failed to connect and restoring the previous node failed to save. Current selection stays "{current}". Automatic switching is paused until you review.',
  failoverContextUnverifiedPaused: 'Could not verify the active split scope, per-app nodes, domain rules, DNS, or rule pack version. Automatic switching is paused without applying pending edits or changing scope.',
  failoverStatePausedNeedReview: 'Automatic switching is paused until you review your node and split settings.',
  failoverStateWatchingUnverified: 'Connected (awaiting end-to-end verification)',
  failoverAddSearchPlaceholder: 'Search backup nodes to add',
  failoverShowMoreCandidates: 'Show more nodes ({n} remaining)',
  failoverWidgetChooseNode: 'Choose node',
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
  diagIpv6CoverageTitle: 'IPv6 Coverage Scope',
  smartPickFastestBtn: 'Smart Pick',
  smartPickCancelBtn: 'Cancel Pick',
  smartPickRunning: 'Smart picking {done}/{total} · {ok} port reachable…',
  smartPickBlockedByPin: 'Current node is pinned; smart selection skipped.',
  smartPickResultVerified: 'Selected "{name}" ({ms}ms) from fresh end-to-end verified record.',
  smartPickResultTcpOnly: 'Selected "{name}" (TCP {ms}ms, port reachable only; end-to-end proxy not yet verified).',
  smartPickResultAlreadyOptimal: 'Current node "{name}" is already optimal ({ms}ms).',
  smartPickNoUsable: 'No usable node found (timeout {timeout}, failed {failed}, expired {stale}); current selection kept.',
  smartPickOffline: 'No physical network available for smart node selection.',
  smartPickDebounced: 'Too frequent; please wait a moment before running smart selection again.',
  smartPickCancelled: 'Smart selection cancelled; current node unchanged.',
  smartPickDedicatedPreservedNote: 'Preserved {n} per-app dedicated node binding(s).',
  smartPickOptInTitle: 'Smart-Pick Fastest Before Manual Connect',
  smartPickOptInDesc: 'Off by default. Only on your manual Connect tap (when current node is not pinned), prefers fresh end-to-end verified records and never changes per-app dedicated nodes.',
  smartPickSaveFailed: 'Failed to save smart-pick preference; restored previous value.',
  rulePackRemoteUnconfigured: 'No trusted online rule update source is configured yet (reserved for future integration). LinkFlow never auto-fetches rules; import a local verified rule pack or roll back in one tap.',
  rulePackImportLocalBtn: 'Import Local Rule Pack',
  rulePackImportingBtn: 'Verifying Rule Pack…',
  rulePackPreviewTitle: 'Rule Pack Diff Preview (Confirm to Apply)',
  rulePackPreviewConfirmBtn: 'Confirm Replace Pack',
  rulePackPreviewCancelBtn: 'Cancel',
  rulePackVersionUpgrade: 'Upgrade',
  rulePackVersionSame: 'Same Version',
  rulePackVersionDowngrade: 'Downgrade',
  rulePackDowngradeWarn: 'Caution: Candidate pack version is older than the active version. Confirm carefully.',
  rulePackReconnectNeededNote: 'VPN is currently active. Replacing updates disk rules safely without dropping the tunnel; reconnect to apply.',
  rulePackRemovedServicesWarn: 'Caution: Candidate pack removes {n} enabled website service(s). Review before confirming.',
  rulePackImportCancelled: 'Local rule pack import cancelled; active rules unchanged.',
  rulePackUpdatedPendingReconnect: 'Rule pack updated to v{ver}. Current tunnel keeps previous rules until reconnect.',
  ipv6DualStackTitle: 'Optional IPv6 Dual-Stack (Off by Default)',
  ipv6DualStackDesc: 'Off by default (IPv4-only tunnel). When enabled, attempts IPv6 across system VPN tunnel, sing-box, and DNS; if unsupported by device/kernel, reports honestly and keeps existing config without bypassing rules.',
  ipv6DualStackPendingReconnect: 'IPv6 dual-stack setting saved; reconnect to apply.',
  ipv6DualStackSaveFailed: 'Failed to save IPv6 dual-stack setting; restored previous value.',
  clashGroupsSectionTitle: 'Clash Proxy Groups',
  clashGroupsActiveBadge: 'Active Route Strategy',
  clashGroupsActivateBtn: 'Use as Primary Route',
  clashGroupsDeactivateBtn: 'Back to Single Node',
  clashGroupsUnsupportedTitle: 'Unsupported groups (NOT imported, never auto-direct):',
  clashGroupsPendingReconnectNote: 'Proxy group selection saved; reconnect to apply.',
  clashGroupsDedicatedPriorityNote: 'Per-app dedicated node bindings always keep priority over the primary Clash group.'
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

  /** Fills the `{n}` count placeholder of a localized label. */
  public static fillCount(template: string, count: number): string {
    return template.split('{n}').join(String(count));
  }

  /** Fills `{name}` placeholders; `names[i]` is replaced by `values[i]`. */
  public static fillTemplate(template: string, names: Array<string>, values: Array<string>): string {
    let out: string = template;
    for (let i = 0; i < names.length && i < values.length; i++) {
      out = out.split(`{${names[i]}}`).join(values[i]);
    }
    return out;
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
