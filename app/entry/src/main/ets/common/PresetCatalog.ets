export type PresetCategoryId =
  | 'ai_tools'
  | 'browser'
  | 'mail'
  | 'maps'
  | 'video'
  | 'messaging';

export type VerificationStatus =
  | 'unverified'
  | 'official_doc'
  | 'device_verified';

export interface PresetCategoryMeta {
  id: PresetCategoryId;
  titleZh: string;
  subtitleZh: string;
}

export interface PresetAppEntry {
  id: string;
  displayName: string;
  category: PresetCategoryId;
  bundleName: string;
  verificationStatus: VerificationStatus;
  sourceNote: string;
  isFavorite: boolean;
}

export interface PresetCatalogDocument {
  catalogVersion: string;
  updatedAt: string;
  categories: Array<PresetCategoryMeta>;
  entries: Array<PresetAppEntry>;
}

export const DEFAULT_PRESET_CATEGORIES: Array<PresetCategoryMeta> = [
  {
    id: 'ai_tools',
    titleZh: 'AI 工具',
    subtitleZh: 'AI 对话、创作与协作类应用'
  },
  {
    id: 'browser',
    titleZh: '浏览器',
    subtitleZh: '网页浏览与网络访问'
  },
  {
    id: 'mail',
    titleZh: '邮件',
    subtitleZh: '收发邮件与账户同步'
  },
  {
    id: 'maps',
    titleZh: '地图',
    subtitleZh: '地图查询、导航与位置服务'
  },
  {
    id: 'video',
    titleZh: '视频与媒体',
    subtitleZh: '在线视频播放、相册与流媒体服务'
  },
  {
    id: 'messaging',
    titleZh: '通讯',
    subtitleZh: '即时消息、语音与视频通话'
  }
];

export function createInitialPresetCatalog(): PresetCatalogDocument {
  // Never assume Android package names match HarmonyOS bundleNames.
  // Entries stay unverified with empty bundleName until verified from official docs or an authorized test device.
  const entries: Array<PresetAppEntry> = [
    {
      id: 'preset_chatgpt',
      displayName: 'ChatGPT',
      category: 'ai_tools',
      bundleName: '',
      verificationStatus: 'unverified',
      sourceNote: '待核实鸿蒙原生应用是否存在或为兼容容器/网页形态；切勿假设与 Android 包名一致。',
      isFavorite: false
    },
    {
      id: 'preset_gemini',
      displayName: 'Gemini',
      category: 'ai_tools',
      bundleName: '',
      verificationStatus: 'unverified',
      sourceNote: '待核实鸿蒙原生包名与地区可用性。',
      isFavorite: false
    },
    {
      id: 'preset_browser_common',
      displayName: '常见浏览器（按真机核实填入）',
      category: 'browser',
      bundleName: '',
      verificationStatus: 'unverified',
      sourceNote: '支持用户通过合法途径核实后手动填写或从独立目录更新包名。',
      isFavorite: false
    },
    {
      id: 'preset_mail_common',
      displayName: '常用邮件客户端',
      category: 'mail',
      bundleName: '',
      verificationStatus: 'unverified',
      sourceNote: '待在真机核实真实鸿蒙 bundleName。',
      isFavorite: false
    },
    {
      id: 'preset_google_maps',
      displayName: 'Google 地图',
      category: 'maps',
      bundleName: '',
      verificationStatus: 'unverified',
      sourceNote: '待核实是否存在鸿蒙原生版本，未验证前不可下发至 VpnConfig。',
      isFavorite: false
    },
    {
      id: 'preset_google_photos',
      displayName: 'Google 相册',
      category: 'video',
      bundleName: '',
      verificationStatus: 'unverified',
      sourceNote: '用户示例项，待真机核实实际归类与包名。',
      isFavorite: false
    },
    {
      id: 'preset_youtube',
      displayName: 'YouTube',
      category: 'video',
      bundleName: '',
      verificationStatus: 'unverified',
      sourceNote: '待核实鸿蒙生态原生/兼容状态，未核实前明确标注未验证。',
      isFavorite: false
    },
    {
      id: 'preset_messaging_common',
      displayName: '常用即时通讯应用',
      category: 'messaging',
      bundleName: '',
      verificationStatus: 'unverified',
      sourceNote: '待核实真实鸿蒙 bundleName。',
      isFavorite: false
    }
  ];

  const doc: PresetCatalogDocument = {
    catalogVersion: '2026.12.17-stage1',
    updatedAt: '2026-12-17',
    categories: DEFAULT_PRESET_CATEGORIES,
    entries: entries
  };
  return doc;
}

export function filterPresetEntries(
  catalog: PresetCatalogDocument,
  category: PresetCategoryId | 'all',
  query: string
): Array<PresetAppEntry> {
  const normalizedQuery: string = query.trim().toLowerCase();
  const out: Array<PresetAppEntry> = [];
  for (let i = 0; i < catalog.entries.length; i++) {
    const item: PresetAppEntry = catalog.entries[i];
    if (category !== 'all' && item.category !== category) {
      continue;
    }
    if (normalizedQuery.length > 0) {
      const matchName: boolean = item.displayName.toLowerCase().indexOf(normalizedQuery) >= 0;
      const matchBundle: boolean = item.bundleName.toLowerCase().indexOf(normalizedQuery) >= 0;
      if (!matchName && !matchBundle) {
        continue;
      }
    }
    out.push(item);
  }
  return out;
}
