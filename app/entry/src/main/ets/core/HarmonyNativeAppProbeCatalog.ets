import type { PresetCategoryId } from '../common/PresetCatalog';
import type { VerifiedAppIdentityRecord } from './AppSearchEngine';
import type { DiscoveredNativeApp } from './SplitTunnelStore';
import { DEFAULT_CONSERVATIVE_BUNDLE } from './SplitTunnelStore';

export type VisibilityEntryStatus = 'entry_reachable' | 'not_found' | 'query_failed' | 'no_probe';

export type ProbeEvidenceKind =
  | 'vendor_documented_url'
  | 'vendor_documented_scheme'
  | 'project_review_clue'
  | 'none';

export interface HarmonyAppProbeSpec {
  stableId: string;
  displayName: string;
  category: PresetCategoryId;
  bundleName: string;
  iconKey: string;
  /** Vendor/Huawei documented full URLs tried verbatim BEFORE generic scheme:// checks. */
  documentedProbeUrls?: Array<string>;
  probeSchemes: Array<string>;
  probeEvidenceKind?: ProbeEvidenceKind;
  probeSourceUrl?: string;
  /** Only true for previously HDC/device-verified native references (never for raw preset/clue entries). */
  trustedForOptInProbe?: boolean;
  isSharedContainer: boolean;
  sourceNoteZh: string;
}

export interface ProbedAppPresenceItem {
  stableId: string;
  displayName: string;
  category: PresetCategoryId;
  bundleName: string;
  iconKey: string;
  installedOnDevice: boolean;
  hasVerifiedBundle: boolean;
  canIndependentlySplit?: boolean;
  isSharedContainer: boolean;
  entryStatus: VisibilityEntryStatus;
  probeEvidenceKind?: ProbeEvidenceKind;
  matchedProbeUrl?: string;
  probeSourceUrl?: string;
  sourceNoteZh: string;
}

export interface SingleSpecProbeOutput {
  presence: ProbedAppPresenceItem;
  verifiedIdentity: VerifiedAppIdentityRecord | null;
  discoveredApp: DiscoveredNativeApp | null;
  probedSchemeCount: number;
}

export interface HarmonyAppProbeResult {
  discoveredApps: Array<DiscoveredNativeApp>;
  verifiedIdentities: Array<VerifiedAppIdentityRecord>;
  detectedAppNames: Array<string>;
  detectedStableIds: Array<string>;
  probedPresenceItems: Array<ProbedAppPresenceItem>;
  probedSchemeCount: number;
}

/**
 * Pure, testable HarmonyOS NEXT / HarmonyOS 7.0 (API 26) lawful app-visibility probe registry.
 *
 * Design & Compliance Guarantees:
 * - Uses ONLY public module.json5 `querySchemes` (active conservative cap 50; API 21+ doc ceiling 200 pending
 *   DevEco Studio 26 SDK verification) + `bundleManager.canOpenLink(scheme://)` — zero privileged permissions
 *   (`GET_BUNDLE_INFO_PRIVILEGED`, `GET_INSTALLED_BUNDLE_LIST`, `MANAGE_VPN` are strictly forbidden).
 * - Uses ONLY HarmonyOS NEXT official bundleNames cross-verified against official Tencent/Huawei SDK docs
 *   and real HarmonyOS NEXT device scans (NEVER guesses Android package names such as com.tencent.mm,
 *   com.tencent.mobileqq, com.whatsapp, or com.twitter.android).
 * - Compatibility container presets (出境易 / 卓易通) have empty `bundleName` and empty `probeSchemes`
 *   so they report structured `no_probe` instead of relying on third-party clues or guessed schemes.
 * - Overseas presence probes intentionally keep `bundleName: ''` so they detect on-device entry reachability
 *   honestly WITHOUT ever injecting guessed Android packages into HarmonyOS VpnConfig.
 * - NEVER fabricates installed status: an app is marked `entry_reachable` ONLY when the device's own
 *   `canOpenLink` returns `true` for that app's dedicated public scheme (plus verified system Huawei Browser).
 * - Distinguishes `entry_reachable`, `not_found`, `query_failed`, and `no_probe` cleanly.
 * - NEVER treats generic `canOpenLink('https://...')` as proof of Huawei Browser identity.
 */
export class HarmonyNativeAppProbeCatalog {
  public static readonly API20_QUERY_SCHEMES_LIMIT: number = 50;
  /** Documented API 21+ ceiling; keep active cap conservative until verified against local DevEco 26 SDK docs. */
  public static readonly API21_PLUS_DOC_QUERY_SCHEMES_LIMIT: number = 200;
  public static readonly MAX_QUERY_SCHEMES_LIMIT: number = HarmonyNativeAppProbeCatalog.API20_QUERY_SCHEMES_LIMIT;

  public static createOfficialProbeSpecs(): Array<HarmonyAppProbeSpec> {
    return [
      {
        stableId: 'cand_002_weixin',
        displayName: '微信',
        category: 'messaging',
        bundleName: 'com.tencent.wechat',
        iconKey: 'app_wechat',
        probeSchemes: ['weixin', 'wxopensdk'],
        probeEvidenceKind: 'vendor_documented_scheme',
        probeSourceUrl: 'https://developers.weixin.qq.com/doc/oplatform/Mobile_App/Access_Guide/ohos.html',
        trustedForOptInProbe: true,
        isSharedContainer: false,
        sourceNoteZh: '本机已通过微信公开协议检测到打开入口（官方鸿蒙微信）'
      },
      {
        stableId: 'cand_001_qq',
        displayName: 'QQ',
        category: 'messaging',
        bundleName: 'com.tencent.mqq',
        iconKey: 'app_qq',
        probeSchemes: ['qqopenapi', 'mqq'],
        probeEvidenceKind: 'project_review_clue',
        trustedForOptInProbe: true,
        isSharedContainer: false,
        sourceNoteZh: '本机已通过 QQ 公开协议检测到打开入口（官方鸿蒙 QQ）'
      },
      {
        stableId: 'cand_003_qiyeweixin',
        displayName: '企业微信',
        category: 'messaging',
        bundleName: 'com.tencent.wework.hmos',
        iconKey: 'app_wecom',
        probeSchemes: ['wxwork'],
        probeEvidenceKind: 'project_review_clue',
        isSharedContainer: false,
        sourceNoteZh: '本机已通过企业微信项目复核链接检测到打开入口（未自动升格为已验证）'
      },
      {
        stableId: 'cand_099_zhifubao',
        displayName: '支付宝',
        category: 'messaging',
        bundleName: 'com.alipay.mobile.client',
        iconKey: 'app_generic',
        probeSchemes: ['alipays'],
        probeEvidenceKind: 'vendor_documented_scheme',
        probeSourceUrl: 'https://developer.huawei.com/consumer/cn/blog/topic/03187482638660190',
        isSharedContainer: false,
        sourceNoteZh: '本机已通过支付宝公开协议检测到打开入口（未自动升格为已验证）'
      },
      {
        stableId: 'cand_091_taobao',
        displayName: '淘宝',
        category: 'messaging',
        bundleName: 'com.taobao.taobao4hmos',
        iconKey: 'app_generic',
        probeSchemes: ['tbopen'],
        isSharedContainer: false,
        sourceNoteZh: '本机已通过淘宝公开协议检测到已安装'
      },
      {
        stableId: 'cand_022_douyin',
        displayName: '抖音',
        category: 'video',
        bundleName: 'com.ss.hm.ugc.aweme',
        iconKey: 'app_generic',
        probeSchemes: ['snssdk1128'],
        isSharedContainer: false,
        sourceNoteZh: '本机已通过抖音公开协议检测到已安装'
      },
      {
        stableId: 'cand_012_xiaohongshu',
        displayName: '小红书',
        category: 'messaging',
        bundleName: 'com.xingin.xhs_hos',
        iconKey: 'app_generic',
        probeSchemes: ['xhsdiscover'],
        isSharedContainer: false,
        sourceNoteZh: '本机已通过小红书公开协议检测到已安装'
      },
      {
        stableId: 'cand_021_bilibili',
        displayName: '哔哩哔哩',
        category: 'video',
        bundleName: 'yylx.danmaku.bili',
        iconKey: 'app_generic',
        probeSchemes: ['bilibili'],
        isSharedContainer: false,
        sourceNoteZh: '本机已通过哔哩哔哩公开协议检测到已安装'
      },
      {
        stableId: 'cand_081_gaodeditu',
        displayName: '高德地图',
        category: 'maps',
        bundleName: 'com.amap.hmapp',
        iconKey: 'app_generic',
        documentedProbeUrls: ['amapuri://com.amap.hmapp/open'],
        probeSchemes: ['amapuri'],
        probeEvidenceKind: 'vendor_documented_url',
        probeSourceUrl: 'https://lbs.amap.com/api/amap-mobile/gettingstarted',
        isSharedContainer: false,
        sourceNoteZh: '本机已通过高德地图官方链接检测到打开入口（未自动升格为已验证）'
      },
      {
        stableId: 'cand_082_baiduditu',
        displayName: '百度地图',
        category: 'maps',
        bundleName: 'com.baidu.hmmap',
        iconKey: 'app_generic',
        documentedProbeUrls: ['baidumap://map/show'],
        probeSchemes: ['baidumap'],
        probeEvidenceKind: 'vendor_documented_url',
        probeSourceUrl: 'https://lbsyun.baidu.com/docs/webapi/mapadjustment/uri/harmony',
        isSharedContainer: false,
        sourceNoteZh: '本机已通过百度地图官方链接检测到打开入口（未自动升格为已验证）'
      },
      {
        stableId: 'cand_083_tengxunditu',
        displayName: '腾讯地图',
        category: 'maps',
        bundleName: 'com.tencent.mapohos',
        iconKey: 'app_generic',
        probeSchemes: ['qqmap'],
        probeEvidenceKind: 'project_review_clue',
        isSharedContainer: false,
        sourceNoteZh: '本机已通过腾讯地图项目复核链接检测到打开入口（未自动升格为已验证）'
      },
      {
        stableId: 'cand_084_huabanditu',
        displayName: '花瓣地图',
        category: 'maps',
        bundleName: 'com.huawei.hmos.maps.app',
        iconKey: 'app_generic',
        documentedProbeUrls: ['maps://navigation'],
        probeSchemes: ['maps', 'petalmaps'],
        probeEvidenceKind: 'vendor_documented_url',
        probeSourceUrl: 'https://developer.huawei.com/consumer/cn/doc/harmonyos-faqs/faqs-ability-142/',
        isSharedContainer: false,
        sourceNoteZh: '本机已通过花瓣地图华为官方链接检测到打开入口（未自动升格为已验证）'
      },
      {
        stableId: 'cand_092_jingdong',
        displayName: '京东',
        category: 'messaging',
        bundleName: 'com.jd.hm.mall',
        iconKey: 'app_generic',
        probeSchemes: ['openapp.jdmobile'],
        isSharedContainer: false,
        sourceNoteZh: '本机已通过京东公开协议检测到已安装'
      },
      {
        stableId: 'cand_093_pinduoduo',
        displayName: '拼多多',
        category: 'messaging',
        bundleName: 'com.xunmeng.pinduoduo.hos',
        iconKey: 'app_generic',
        probeSchemes: ['pinduoduo'],
        isSharedContainer: false,
        sourceNoteZh: '本机已通过拼多多公开协议检测到已安装'
      },
      {
        stableId: 'cand_096_meituan',
        displayName: '美团',
        category: 'messaging',
        bundleName: 'com.sankuai.hmeituan',
        iconKey: 'app_generic',
        probeSchemes: ['imeituan'],
        isSharedContainer: false,
        sourceNoteZh: '本机已通过美团公开协议检测到已安装'
      },
      {
        stableId: 'cand_097_dazhongdianping',
        displayName: '大众点评',
        category: 'messaging',
        bundleName: 'com.sankuai.dianping',
        iconKey: 'app_generic',
        probeSchemes: ['dianping'],
        isSharedContainer: false,
        sourceNoteZh: '本机已通过大众点评公开协议检测到已安装'
      },
      {
        stableId: 'cand_095_xianyu',
        displayName: '闲鱼',
        category: 'messaging',
        bundleName: 'com.taobao.idlefish4ohos',
        iconKey: 'app_generic',
        probeSchemes: ['fleamarket'],
        isSharedContainer: false,
        sourceNoteZh: '本机已通过闲鱼公开协议检测到已安装'
      },
      {
        stableId: 'cand_011_weibo',
        displayName: '微博',
        category: 'messaging',
        bundleName: 'com.sina.weibo.stage',
        iconKey: 'app_generic',
        probeSchemes: ['sinaweibo'],
        isSharedContainer: false,
        sourceNoteZh: '本机已通过微博公开协议检测到已安装'
      },
      {
        stableId: 'cand_013_zhihu',
        displayName: '知乎',
        category: 'messaging',
        bundleName: 'com.zhihu.hmos',
        iconKey: 'app_generic',
        probeSchemes: ['zhihu'],
        isSharedContainer: false,
        sourceNoteZh: '本机已通过知乎公开协议检测到已安装'
      },
      {
        stableId: 'cand_023_kuaishou',
        displayName: '快手',
        category: 'video',
        bundleName: 'com.kuaishou.hmapp',
        iconKey: 'app_generic',
        probeSchemes: ['kwai'],
        isSharedContainer: false,
        sourceNoteZh: '本机已通过快手公开协议检测到已安装'
      },
      {
        stableId: 'cand_024_tengxunshipin',
        displayName: '腾讯视频',
        category: 'video',
        bundleName: 'com.tencent.videohm',
        iconKey: 'app_generic',
        probeSchemes: ['tenvideo'],
        isSharedContainer: false,
        sourceNoteZh: '本机已通过腾讯视频公开协议检测到已安装'
      },
      {
        stableId: 'cand_025_aiqiyi',
        displayName: '爱奇艺',
        category: 'video',
        bundleName: 'com.qiyi.video.hmy',
        iconKey: 'app_generic',
        probeSchemes: ['iqiyi'],
        isSharedContainer: false,
        sourceNoteZh: '本机已通过爱奇艺公开协议检测到已安装'
      },
      {
        stableId: 'cand_031_qqyinyue',
        displayName: 'QQ音乐',
        category: 'video',
        bundleName: 'com.tencent.hm.qqmusic',
        iconKey: 'app_generic',
        probeSchemes: ['qqmusic'],
        isSharedContainer: false,
        sourceNoteZh: '本机已通过 QQ音乐公开协议检测到已安装'
      },
      {
        stableId: 'cand_037_ximalaya',
        displayName: '喜马拉雅',
        category: 'video',
        bundleName: 'com.ximalaya.ting.xmharmony',
        iconKey: 'app_generic',
        probeSchemes: ['ximalaya'],
        isSharedContainer: false,
        sourceNoteZh: '本机已通过喜马拉雅公开协议检测到已安装'
      },
      {
        stableId: 'cand_062_feishu',
        displayName: '飞书',
        category: 'messaging',
        bundleName: 'com.ss.feishu',
        iconKey: 'app_generic',
        probeSchemes: ['lark'],
        isSharedContainer: false,
        sourceNoteZh: '本机已通过飞书公开协议检测到已安装'
      },
      {
        stableId: 'cand_065_wpsoffice',
        displayName: 'WPS Office',
        category: 'ai_tools',
        bundleName: 'cn.wps.mobileoffice.hap',
        iconKey: 'app_generic',
        probeSchemes: ['wpsoffice'],
        isSharedContainer: false,
        sourceNoteZh: '本机已通过 WPS 公开协议检测到已安装'
      },
      {
        stableId: 'cand_047_doubao',
        displayName: '豆包',
        category: 'ai_tools',
        bundleName: 'com.larus.nova.hm',
        iconKey: 'app_generic',
        probeSchemes: ['doubao'],
        isSharedContainer: false,
        sourceNoteZh: '本机已通过豆包公开协议检测到已安装'
      },
      {
        stableId: 'cand_118_jinritoutiao',
        displayName: '今日头条',
        category: 'video',
        bundleName: 'com.ss.hm.article.news',
        iconKey: 'app_generic',
        probeSchemes: ['snssdk143'],
        isSharedContainer: false,
        sourceNoteZh: '本机已通过今日头条公开协议检测到已安装'
      },
      {
        stableId: 'cand_086_didichuxing',
        displayName: '滴滴出行',
        category: 'maps',
        bundleName: 'com.sdu.didi.hmos.psnger',
        iconKey: 'app_generic',
        probeSchemes: ['diditaxi'],
        isSharedContainer: false,
        sourceNoteZh: '本机已通过滴滴出行公开协议检测到已安装'
      },
      {
        stableId: 'cand_087_tielu12306',
        displayName: '铁路12306',
        category: 'maps',
        bundleName: 'com.chinarailway.ticketingHM',
        iconKey: 'app_generic',
        probeSchemes: ['cn12306'],
        isSharedContainer: false,
        sourceNoteZh: '本机已通过铁路12306公开协议检测到已安装'
      },
      {
        stableId: 'cand_120_baidu',
        displayName: '百度',
        category: 'browser',
        bundleName: 'com.baidu.baiduapp',
        iconKey: 'app_generic',
        probeSchemes: ['baiduboxapp'],
        isSharedContainer: true,
        sourceNoteZh: '本机已通过百度公开协议检测到已安装'
      },
      {
        stableId: 'cand_056_ucliulanqi',
        displayName: 'UC浏览器',
        category: 'browser',
        bundleName: 'com.uc.mobile',
        iconKey: 'app_generic',
        probeSchemes: ['ucbrowser'],
        isSharedContainer: true,
        sourceNoteZh: '本机已通过 UC浏览器公开协议检测到已安装'
      }
    ];
  }

  /**
   * Lawful presence-only probes for top overseas apps (WhatsApp, Telegram, X, Facebook, Instagram,
   * YouTube, ChatGPT, LinkedIn, Google Photos, Gmail, Google Maps, Discord, Reddit).
   *
   * CRITICAL: `bundleName` is intentionally left EMPTY ('') — we NEVER guess Android package names
   * or inject unverified package IDs into HarmonyOS VpnConfig. When `canOpenLink` returns true on
   * this phone, it truthfully marks on-device presence so the UI highlights the installed app and
   * includes it in "当前走代理的 App" under whole-device App VPN (ALL_APPS / BYPASS_LIST).
   */
  public static createOverseasPresenceProbeSpecs(): Array<HarmonyAppProbeSpec> {
    return [
      {
        stableId: 'cand_007_whatsapp',
        displayName: 'WhatsApp',
        category: 'messaging',
        bundleName: '',
        iconKey: 'app_whatsapp',
        probeSchemes: ['whatsapp'],
        isSharedContainer: false,
        sourceNoteZh: '本机已通过公开链接检测到 WhatsApp 应用（开启全部 App 用 VPN 后将按规则走代理）'
      },
      {
        stableId: 'cand_006_telegram',
        displayName: 'Telegram',
        category: 'messaging',
        bundleName: '',
        iconKey: 'app_generic',
        probeSchemes: ['tg'],
        isSharedContainer: false,
        sourceNoteZh: '本机已通过公开链接检测到 Telegram 应用（开启全部 App 用 VPN 后将按规则走代理）'
      },
      {
        stableId: 'cand_016_x',
        displayName: 'X',
        category: 'messaging',
        bundleName: '',
        iconKey: 'app_generic',
        probeSchemes: ['twitter'],
        isSharedContainer: false,
        sourceNoteZh: '本机已通过公开链接检测到 X 应用（开启全部 App 用 VPN 后将按规则走代理）'
      },
      {
        stableId: 'cand_017_facebook',
        displayName: 'Facebook',
        category: 'messaging',
        bundleName: '',
        iconKey: 'app_generic',
        probeSchemes: ['fb'],
        isSharedContainer: false,
        sourceNoteZh: '本机已通过公开链接检测到 Facebook 应用（开启全部 App 用 VPN 后将按规则走代理）'
      },
      {
        stableId: 'cand_018_instagram',
        displayName: 'Instagram',
        category: 'video',
        bundleName: '',
        iconKey: 'app_generic',
        probeSchemes: ['instagram'],
        isSharedContainer: false,
        sourceNoteZh: '本机已通过公开链接检测到 Instagram 应用（开启全部 App 用 VPN 后将按规则走代理）'
      },
      {
        stableId: 'cand_027_youtube',
        displayName: 'YouTube',
        category: 'video',
        bundleName: '',
        iconKey: 'svc_youtube',
        probeSchemes: ['youtube'],
        isSharedContainer: false,
        sourceNoteZh: '本机已通过公开链接检测到 YouTube 应用（开启全部 App 用 VPN 后将按规则走代理）'
      },
      {
        stableId: 'cand_041_chatgpt',
        displayName: 'ChatGPT',
        category: 'ai_tools',
        bundleName: '',
        iconKey: 'svc_openai',
        probeSchemes: ['chatgpt'],
        isSharedContainer: false,
        sourceNoteZh: '本机已通过公开链接检测到 ChatGPT 应用（开启全部 App 用 VPN 后将按规则走代理）'
      },
      {
        stableId: 'cand_123_linkedin',
        displayName: 'LinkedIn',
        category: 'messaging',
        bundleName: '',
        iconKey: 'app_generic',
        probeSchemes: ['linkedin'],
        isSharedContainer: false,
        sourceNoteZh: '本机已通过公开链接检测到 LinkedIn 应用（开启全部 App 用 VPN 后将按规则走代理）'
      },
      {
        stableId: 'cand_079_googlephotos',
        displayName: 'Google Photos',
        category: 'video',
        bundleName: '',
        iconKey: 'svc_google_photos',
        probeSchemes: ['googlephotos'],
        isSharedContainer: false,
        sourceNoteZh: '本机已通过公开链接检测到 Google 相册应用（开启全部 App 用 VPN 后将按规则走代理）'
      },
      {
        stableId: 'cand_058_gmail',
        displayName: 'Gmail',
        category: 'mail',
        bundleName: '',
        iconKey: 'svc_gmail',
        probeSchemes: ['googlegmail'],
        isSharedContainer: false,
        sourceNoteZh: '本机已通过公开链接检测到 Gmail 应用（开启全部 App 用 VPN 后将按规则走代理）'
      },
      {
        stableId: 'cand_085_googlemaps',
        displayName: 'Google Maps',
        category: 'maps',
        bundleName: '',
        iconKey: 'svc_google_maps',
        probeSchemes: ['comgooglemaps'],
        isSharedContainer: false,
        sourceNoteZh: '本机已通过公开链接检测到 Google 地图应用（开启全部 App 用 VPN 后将按规则走代理）'
      },
      {
        stableId: 'cand_010_discord',
        displayName: 'Discord',
        category: 'messaging',
        bundleName: '',
        iconKey: 'app_generic',
        probeSchemes: ['discord'],
        isSharedContainer: false,
        sourceNoteZh: '本机已通过公开链接检测到 Discord 应用（开启全部 App 用 VPN 后将按规则走代理）'
      },
      {
        stableId: 'cand_020_reddit',
        displayName: 'Reddit',
        category: 'messaging',
        bundleName: '',
        iconKey: 'app_generic',
        probeSchemes: ['reddit'],
        isSharedContainer: false,
        sourceNoteZh: '本机已通过公开链接检测到 Reddit 应用（开启全部 App 用 VPN 后将按规则走代理）'
      }
    ];
  }

  /**
   * Compatibility container presets intentionally declare ZERO probeSchemes (no guessed schemes)
   * and empty bundleName (third-party clues are never promoted to verified identities).
   */
  public static createContainerHostProbeSpecs(): Array<HarmonyAppProbeSpec> {
    return [
      {
        stableId: 'cand_132_chujingyi',
        displayName: '出境易',
        category: 'browser',
        bundleName: '',
        iconKey: 'app_generic',
        documentedProbeUrls: [],
        probeSchemes: [],
        probeEvidenceKind: 'none',
        isSharedContainer: true,
        sourceNoteZh: '已收录，暂不能自动确认（暂无可靠授权打开入口；识别宿主亦不能推定全部子应用均走代理）'
      },
      {
        stableId: 'cand_133_zhuoyitong',
        displayName: '卓易通',
        category: 'browser',
        bundleName: '',
        iconKey: 'app_generic',
        documentedProbeUrls: [],
        probeSchemes: [],
        probeEvidenceKind: 'none',
        probeSourceUrl: 'https://developer.huawei.com/consumer/cn/doc/content/icons_designguide_scope_sysicons-0000002801345791/',
        isSharedContainer: true,
        sourceNoteZh: '已收录，暂不能自动确认（华为公开系统图标文档已收录 com.droi.tong，暂无可靠授权打开入口；识别宿主亦不能推定全部子应用均走代理）'
      }
    ];
  }

  public static createAllProbeSpecs(): Array<HarmonyAppProbeSpec> {
    return HarmonyNativeAppProbeCatalog.createOfficialProbeSpecs()
      .concat(HarmonyNativeAppProbeCatalog.createOverseasPresenceProbeSpecs())
      .concat(HarmonyNativeAppProbeCatalog.createContainerHostProbeSpecs());
  }

  public static getAllRequiredQuerySchemes(): Array<string> {
    const out: Array<string> = ['https', 'mailto'];
    const specs: Array<HarmonyAppProbeSpec> = HarmonyNativeAppProbeCatalog.createAllProbeSpecs();
    for (let i = 0; i < specs.length; i++) {
      const docUrls: Array<string> = specs[i].documentedProbeUrls ?? [];
      for (let d = 0; d < docUrls.length; d++) {
        const sepIdx: number = docUrls[d].indexOf('://');
        if (sepIdx > 0) {
          const ds: string = docUrls[d].substring(0, sepIdx).trim().toLowerCase();
          if (ds.length > 0 && out.indexOf(ds) < 0) {
            out.push(ds);
          }
        }
      }
      const schemes: Array<string> = specs[i].probeSchemes;
      for (let j = 0; j < schemes.length; j++) {
        const s: string = schemes[j].trim().toLowerCase();
        if (s.length > 0 && out.indexOf(s) < 0) {
          out.push(s);
        }
      }
    }
    return out;
  }

  /**
   * Builds the ordered probe URL candidates for a single spec:
   * vendor/Huawei documentedProbeUrls verbatim FIRST, then scheme:// and scheme://open.
   * Shared by both batch refresh and single-candidate refresh.
   */
  public static buildProbeUrls(spec: HarmonyAppProbeSpec): Array<string> {
    const urls: Array<string> = [];
    const docUrls: Array<string> = spec.documentedProbeUrls ?? [];
    for (let i = 0; i < docUrls.length; i++) {
      const u: string = docUrls[i].trim();
      if (u.length > 0 && urls.indexOf(u) < 0) {
        urls.push(u);
      }
    }
    for (let j = 0; j < spec.probeSchemes.length; j++) {
      const scheme: string = spec.probeSchemes[j].trim();
      if (scheme.length === 0) {
        continue;
      }
      const rootUrl: string = `${scheme}://`;
      const openUrl: string = `${scheme}://open`;
      if (urls.indexOf(rootUrl) < 0) {
        urls.push(rootUrl);
      }
      if (urls.indexOf(openUrl) < 0) {
        urls.push(openUrl);
      }
    }
    return urls;
  }

  /**
   * Evaluates a single HarmonyAppProbeSpec with structured entry status.
   * NEVER auto-promotes non-empty preset bundleNames or a single boolean canOpenLink hit
   * into device_verified unless the spec is explicitly marked `trustedForOptInProbe === true`
   * (preserved strictly for previously HDC-verified native references QQ & WeChat).
   */
  public static probeSpec(
    spec: HarmonyAppProbeSpec,
    canOpenFn: (link: string) => boolean
  ): SingleSpecProbeOutput {
    const probeUrls: Array<string> = HarmonyNativeAppProbeCatalog.buildProbeUrls(spec);
    let detected: boolean = false;
    let hadQueryError: boolean = false;
    let matchedProbeUrl: string = '';
    const probedCount: number = probeUrls.length;

    for (let i = 0; i < probeUrls.length; i++) {
      const url: string = probeUrls[i];
      let hit: boolean = false;
      try {
        hit = canOpenFn(url);
      } catch (_err) {
        hadQueryError = true;
        hit = false;
      }
      if (hit) {
        detected = true;
        matchedProbeUrl = url;
        break;
      }
    }

    const evidenceKind: ProbeEvidenceKind = spec.probeEvidenceKind ?? (probeUrls.length > 0 ? 'project_review_clue' : 'none');
    const canOptInVerified: boolean = spec.trustedForOptInProbe === true && spec.bundleName.trim().length > 0;
    let entryStatus: VisibilityEntryStatus = 'not_found';
    let sourceNoteZh: string = '未命中公开打开入口（未直接判为未安装）';
    if (probeUrls.length === 0) {
      entryStatus = 'no_probe';
      sourceNoteZh = spec.sourceNoteZh.length > 0
        ? spec.sourceNoteZh
        : '已收录，暂不能自动确认（暂无可靠公开打开入口）';
    } else if (detected) {
      entryStatus = 'entry_reachable';
      sourceNoteZh = spec.sourceNoteZh;
    } else if (hadQueryError) {
      entryStatus = 'query_failed';
      sourceNoteZh = '查询受限或系统返回异常（状态未知，未判为未安装）';
    }

    const presence: ProbedAppPresenceItem = {
      stableId: spec.stableId,
      displayName: spec.displayName,
      category: spec.category,
      bundleName: spec.bundleName,
      iconKey: spec.iconKey,
      installedOnDevice: entryStatus === 'entry_reachable',
      hasVerifiedBundle: canOptInVerified,
      canIndependentlySplit: canOptInVerified && entryStatus === 'entry_reachable',
      isSharedContainer: spec.isSharedContainer,
      entryStatus: entryStatus,
      probeEvidenceKind: evidenceKind,
      matchedProbeUrl: matchedProbeUrl,
      probeSourceUrl: spec.probeSourceUrl ?? '',
      sourceNoteZh: sourceNoteZh
    };

    let verifiedIdentity: VerifiedAppIdentityRecord | null = null;
    let discoveredApp: DiscoveredNativeApp | null = null;
    if (entryStatus === 'entry_reachable' && canOptInVerified) {
      verifiedIdentity = {
        stableId: spec.stableId,
        bundleName: spec.bundleName,
        sourceZh: `${spec.sourceNoteZh}（实际流量仍待真机核验）`,
        verifiedDate: '',
        platformVersion: ''
      };
      discoveredApp = {
        id: `detected_${spec.stableId}`,
        displayName: spec.displayName,
        subtitleZh: `${spec.sourceNoteZh}（实际流量仍待真机核验）`,
        category: spec.category,
        bundleName: spec.bundleName,
        iconKey: spec.iconKey,
        verificationStatus: 'device_verified',
        availability: 'verified_selectable',
        unavailableReasonZh: '',
        linkedServiceIds: [],
        isSharedContainer: spec.isSharedContainer
      };
    }

    return {
      presence: presence,
      verifiedIdentity: verifiedIdentity,
      discoveredApp: discoveredApp,
      probedSchemeCount: probedCount
    };
  }

  public static createBaselineProbeResult(): HarmonyAppProbeResult {
    return {
      discoveredApps: [
        {
          id: 'verified_hmos_browser',
          displayName: '华为浏览器',
          subtitleZh: '真机已核验保守默认基线 · 共享网页容器（HTTPS 可达性不单独代表特定浏览器身份）',
          category: 'browser',
          bundleName: DEFAULT_CONSERVATIVE_BUNDLE,
          iconKey: 'app_hmos_browser',
          verificationStatus: 'device_verified',
          availability: 'verified_selectable',
          unavailableReasonZh: '',
          linkedServiceIds: [],
          isSharedContainer: true
        }
      ],
      verifiedIdentities: [],
      detectedAppNames: [],
      detectedStableIds: ['cand_051_huaweiliulanqi'],
      probedPresenceItems: [
        {
          stableId: 'cand_051_huaweiliulanqi',
          displayName: '华为浏览器',
          category: 'browser',
          bundleName: DEFAULT_CONSERVATIVE_BUNDLE,
          iconKey: 'app_hmos_browser',
          installedOnDevice: true,
          hasVerifiedBundle: true,
          canIndependentlySplit: true,
          isSharedContainer: true,
          entryStatus: 'entry_reachable',
          probeEvidenceKind: 'none',
          matchedProbeUrl: '',
          probeSourceUrl: 'https://developer.huawei.com/consumer/cn/doc/content/icons_designguide_scope_sysicons-0000002801345791/',
          sourceNoteZh: '系统内置华为浏览器（真机已核验基线；不照搬到其他预设）'
        }
      ],
      probedSchemeCount: 0
    };
  }

  /**
   * Probes official HarmonyOS NEXT native apps, overseas presence-only apps, and no-probe container
   * presets using `canOpenLink`. Clearly separates `entry_reachable`, `not_found`, `query_failed`,
   * `no_probe`, and `canIndependentlySplit`.
   */
  public static probeInstalledApps(canOpenFn: (link: string) => boolean): HarmonyAppProbeResult {
    const result: HarmonyAppProbeResult = HarmonyNativeAppProbeCatalog.createBaselineProbeResult();
    const specs: Array<HarmonyAppProbeSpec> = HarmonyNativeAppProbeCatalog.createAllProbeSpecs();
    for (let i = 0; i < specs.length; i++) {
      const one = HarmonyNativeAppProbeCatalog.probeSpec(specs[i], canOpenFn);
      result.probedSchemeCount += one.probedSchemeCount;
      result.probedPresenceItems.push(one.presence);
      if (one.presence.entryStatus === 'entry_reachable') {
        if (result.detectedStableIds.indexOf(one.presence.stableId) < 0) {
          result.detectedStableIds.push(one.presence.stableId);
        }
        if (result.detectedAppNames.indexOf(one.presence.displayName) < 0) {
          result.detectedAppNames.push(one.presence.displayName);
        }
        if (one.verifiedIdentity !== null) {
          result.verifiedIdentities.push(one.verifiedIdentity);
        }
        if (one.discoveredApp !== null) {
          result.discoveredApps.push(one.discoveredApp);
        }
      }
    }
    return result;
  }

  /**
   * On-demand single-candidate check sharing the EXACT `probeSpec()` implementation with batch refresh.
   * Never marks query failure or false as "not installed", and never auto-verifies raw preset bundles.
   */
  public static probeSingleCandidate(
    stableId: string,
    canOpenFn: (link: string) => boolean
  ): SingleAppProbeResult {
    const specs: Array<HarmonyAppProbeSpec> = HarmonyNativeAppProbeCatalog.createAllProbeSpecs();
    let target: HarmonyAppProbeSpec | null = null;
    for (let i = 0; i < specs.length; i++) {
      if (specs[i].stableId === stableId) {
        target = specs[i];
        break;
      }
    }
    if (target === null || HarmonyNativeAppProbeCatalog.buildProbeUrls(target).length === 0) {
      return {
        stableId: stableId,
        displayName: target !== null ? target.displayName : '',
        status: 'unsupported_candidate',
        bundleName: '',
        identityRecord: null,
        discoveredApp: null,
        messageZh: target !== null && target.sourceNoteZh.length > 0
          ? target.sourceNoteZh
          : '已收录，暂不能自动确认（暂无可靠公开打开入口，本机状态未知）。'
      };
    }

    const one: SingleSpecProbeOutput = HarmonyNativeAppProbeCatalog.probeSpec(target, canOpenFn);
    if (one.presence.entryStatus === 'entry_reachable') {
      if (one.verifiedIdentity !== null && one.discoveredApp !== null) {
        return {
          stableId: target.stableId,
          displayName: target.displayName,
          status: 'detected',
          bundleName: target.bundleName,
          identityRecord: one.verifiedIdentity,
          discoveredApp: one.discoveredApp,
          messageZh: `已在本机检测到 ${target.displayName}，分流范围未变。请另选联网方式并确认。`
        };
      }
      return {
        stableId: target.stableId,
        displayName: target.displayName,
        status: 'detected_presence_only',
        bundleName: '',
        identityRecord: null,
        discoveredApp: null,
        messageZh: `已检测到 ${target.displayName} 的公开打开入口（${one.presence.matchedProbeUrl}）。单次链接命中不自动升格为已验证分流身份，分流范围未变；如需该应用走代理，请确认开启「全部 App 用 VPN」。`
      };
    }

    if (one.presence.entryStatus === 'query_failed') {
      return {
        stableId: target.stableId,
        displayName: target.displayName,
        status: 'permission_or_error_unknown',
        bundleName: '',
        identityRecord: null,
        discoveredApp: null,
        messageZh: `查询 ${target.displayName} 时系统返回受限或异常，本机状态仍为未知。`
      };
    }

    return {
      stableId: target.stableId,
      displayName: target.displayName,
      status: 'unknown_not_openable',
      bundleName: '',
      identityRecord: null,
      discoveredApp: null,
      messageZh: `未检测到 ${target.displayName} 的公开打开入口，本机安装状态未知（未安装或未暴露链接，未直接判为未安装）。`
    };
  }
}

export type SingleAppProbeStatus =
  | 'detected'
  | 'detected_presence_only'
  | 'unknown_not_openable'
  | 'permission_or_error_unknown'
  | 'unsupported_candidate';

export interface SingleAppProbeResult {
  stableId: string;
  displayName: string;
  status: SingleAppProbeStatus;
  bundleName: string;
  identityRecord: VerifiedAppIdentityRecord | null;
  discoveredApp: DiscoveredNativeApp | null;
  messageZh: string;
}
