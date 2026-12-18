import type { PresetCategoryId } from '../common/PresetCatalog';
import type { DiscoveredNativeApp, VerifiedAppIdentityRecord } from './SplitTunnelStore';
import { DEFAULT_CONSERVATIVE_BUNDLE } from './SplitTunnelStore';

export interface HarmonyAppProbeSpec {
  stableId: string;
  displayName: string;
  category: PresetCategoryId;
  bundleName: string;
  iconKey: string;
  probeSchemes: Array<string>;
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
  isSharedContainer: boolean;
  sourceNoteZh: string;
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
 * - Uses ONLY public module.json5 `querySchemes` (total <= 50, well within API 26 limit) +
 *   `bundleManager.canOpenLink(scheme://)` — zero privileged permissions (`GET_BUNDLE_INFO_PRIVILEGED`,
 *   `GET_INSTALLED_BUNDLE_LIST`, `MANAGE_VPN` are strictly forbidden).
 * - Uses ONLY HarmonyOS NEXT official bundleNames cross-verified against official Tencent/Huawei SDK docs
 *   and real HarmonyOS NEXT device scans (NEVER guesses Android package names such as com.tencent.mm,
 *   com.tencent.mobileqq, com.whatsapp, or com.twitter.android).
 * - Overseas presence probes intentionally keep `bundleName: ''` so they detect on-device installation
 *   presence honestly (to highlight installed apps and populate "当前走代理的 App" in whole-device App mode)
 *   WITHOUT ever injecting guessed Android packages into HarmonyOS VpnConfig.
 * - NEVER fabricates installed status: an app is marked installed ONLY when the device's own
 *   `canOpenLink` returns `true` for that app's dedicated public scheme (plus verified system Huawei Browser).
 * - NEVER treats generic `canOpenLink('https://...')` as proof of Huawei Browser identity.
 */
export class HarmonyNativeAppProbeCatalog {
  public static readonly MAX_QUERY_SCHEMES_LIMIT: number = 50;

  public static createOfficialProbeSpecs(): Array<HarmonyAppProbeSpec> {
    return [
      {
        stableId: 'cand_002_weixin',
        displayName: '微信',
        category: 'messaging',
        bundleName: 'com.tencent.wechat',
        iconKey: 'app_wechat',
        probeSchemes: ['weixin', 'wxopensdk'],
        isSharedContainer: false,
        sourceNoteZh: '本机已通过微信公开协议检测到已安装（官方鸿蒙微信）'
      },
      {
        stableId: 'cand_001_qq',
        displayName: 'QQ',
        category: 'messaging',
        bundleName: 'com.tencent.mqq',
        iconKey: 'app_qq',
        probeSchemes: ['qqopenapi', 'mqq'],
        isSharedContainer: false,
        sourceNoteZh: '本机已通过 QQ 公开协议检测到已安装（官方鸿蒙 QQ）'
      },
      {
        stableId: 'cand_003_qiyeweixin',
        displayName: '企业微信',
        category: 'messaging',
        bundleName: 'com.tencent.wework.hmos',
        iconKey: 'app_wecom',
        probeSchemes: ['wxwork'],
        isSharedContainer: false,
        sourceNoteZh: '本机已通过企业微信公开协议检测到已安装'
      },
      {
        stableId: 'cand_099_zhifubao',
        displayName: '支付宝',
        category: 'messaging',
        bundleName: 'com.alipay.mobile.client',
        iconKey: 'app_generic',
        probeSchemes: ['alipays'],
        isSharedContainer: false,
        sourceNoteZh: '本机已通过支付宝公开协议检测到已安装'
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
        probeSchemes: ['amapuri'],
        isSharedContainer: false,
        sourceNoteZh: '本机已通过高德地图公开协议检测到已安装'
      },
      {
        stableId: 'cand_082_baiduditu',
        displayName: '百度地图',
        category: 'maps',
        bundleName: 'com.baidu.hmmap',
        iconKey: 'app_generic',
        probeSchemes: ['baidumap'],
        isSharedContainer: false,
        sourceNoteZh: '本机已通过百度地图公开协议检测到已安装'
      },
      {
        stableId: 'cand_083_tengxunditu',
        displayName: '腾讯地图',
        category: 'maps',
        bundleName: 'com.tencent.mapohos',
        iconKey: 'app_generic',
        probeSchemes: ['qqmap'],
        isSharedContainer: false,
        sourceNoteZh: '本机已通过腾讯地图公开协议检测到已安装'
      },
      {
        stableId: 'cand_084_huabanditu',
        displayName: '花瓣地图',
        category: 'maps',
        bundleName: 'com.huawei.hmos.maps.app',
        iconKey: 'app_generic',
        probeSchemes: ['petalmaps'],
        isSharedContainer: false,
        sourceNoteZh: '本机已通过花瓣地图公开协议检测到已安装'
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
        category: 'google_suite',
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

  public static createAllProbeSpecs(): Array<HarmonyAppProbeSpec> {
    return HarmonyNativeAppProbeCatalog.createOfficialProbeSpecs().concat(
      HarmonyNativeAppProbeCatalog.createOverseasPresenceProbeSpecs()
    );
  }

  public static getAllRequiredQuerySchemes(): Array<string> {
    const out: Array<string> = ['https', 'mailto'];
    const specs: Array<HarmonyAppProbeSpec> = HarmonyNativeAppProbeCatalog.createAllProbeSpecs();
    for (let i = 0; i < specs.length; i++) {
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
   * Probes official HarmonyOS NEXT native apps (with verified bundleName) AND top overseas
   * presence-only apps (with bundleName='') using `canOpenLink`.
   * Returns BOTH installed apps (deepened & interactive) and not-detected probed apps (greyed out).
   */
  public static probeInstalledApps(canOpenFn: (link: string) => boolean): HarmonyAppProbeResult {
    const discoveredApps: Array<DiscoveredNativeApp> = [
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
    ];
    const verifiedIdentities: Array<VerifiedAppIdentityRecord> = [];
    const detectedAppNames: Array<string> = [];
    const detectedStableIds: Array<string> = ['cand_051_huaweiliulanqi'];
    const probedPresenceItems: Array<ProbedAppPresenceItem> = [
      {
        stableId: 'cand_051_huaweiliulanqi',
        displayName: '华为浏览器',
        category: 'browser',
        bundleName: DEFAULT_CONSERVATIVE_BUNDLE,
        iconKey: 'app_hmos_browser',
        installedOnDevice: true,
        hasVerifiedBundle: true,
        isSharedContainer: true,
        sourceNoteZh: '系统内置华为浏览器（已核验）'
      }
    ];
    let probedSchemeCount: number = 0;

    const specs: Array<HarmonyAppProbeSpec> = HarmonyNativeAppProbeCatalog.createAllProbeSpecs();
    for (let i = 0; i < specs.length; i++) {
      const spec: HarmonyAppProbeSpec = specs[i];
      let detected: boolean = false;
      for (let j = 0; j < spec.probeSchemes.length; j++) {
        const scheme: string = spec.probeSchemes[j].trim();
        if (scheme.length === 0) {
          continue;
        }
        probedSchemeCount += 1;
        let hit: boolean = false;
        try {
          hit = canOpenFn(`${scheme}://`);
        } catch (_err1) {
          hit = false;
        }
        if (!hit) {
          try {
            hit = canOpenFn(`${scheme}://open`);
          } catch (_err2) {
            hit = false;
          }
        }
        if (hit) {
          detected = true;
          break;
        }
      }

      const hasVerifiedBundle: boolean = spec.bundleName.trim().length > 0;
      probedPresenceItems.push({
        stableId: spec.stableId,
        displayName: spec.displayName,
        category: spec.category,
        bundleName: spec.bundleName,
        iconKey: spec.iconKey,
        installedOnDevice: detected,
        hasVerifiedBundle: hasVerifiedBundle,
        isSharedContainer: spec.isSharedContainer,
        sourceNoteZh: detected
          ? spec.sourceNoteZh
          : '本机未检测到公开打开入口'
      });

      if (detected) {
        if (detectedStableIds.indexOf(spec.stableId) < 0) {
          detectedStableIds.push(spec.stableId);
        }
        if (detectedAppNames.indexOf(spec.displayName) < 0) {
          detectedAppNames.push(spec.displayName);
        }
        if (hasVerifiedBundle) {
          verifiedIdentities.push({
            stableId: spec.stableId,
            bundleName: spec.bundleName,
            sourceZh: `${spec.sourceNoteZh}（实际流量仍待真机核验）`
          });
          discoveredApps.push({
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
          });
        }
      }
    }

    return {
      discoveredApps: discoveredApps,
      verifiedIdentities: verifiedIdentities,
      detectedAppNames: detectedAppNames,
      detectedStableIds: detectedStableIds,
      probedPresenceItems: probedPresenceItems,
      probedSchemeCount: probedSchemeCount
    };
  }

  /**
   * On-demand single-candidate check using normal third-party canOpenLink permission.
   * Never marks query failure or false as "not installed" — always keeps unknown honest.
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
    if (target === null) {
      return {
        stableId: stableId,
        displayName: '',
        status: 'unsupported_candidate',
        bundleName: '',
        identityRecord: null,
        discoveredApp: null,
        messageZh: '该条目暂无可查询的鸿蒙公开链接协议，本机安装状态未知。'
      };
    }

    let hadQueryError: boolean = false;
    let detected: boolean = false;
    for (let j = 0; j < target.probeSchemes.length; j++) {
      const scheme: string = target.probeSchemes[j].trim();
      if (scheme.length === 0) {
        continue;
      }
      let hit: boolean = false;
      try {
        hit = canOpenFn(`${scheme}://`);
      } catch (_err1) {
        hadQueryError = true;
        hit = false;
      }
      if (!hit) {
        try {
          hit = canOpenFn(`${scheme}://open`);
        } catch (_err2) {
          hadQueryError = true;
          hit = false;
        }
      }
      if (hit) {
        detected = true;
        break;
      }
    }

    if (detected) {
      const hasBundle: boolean = target.bundleName.trim().length > 0;
      const honestSource: string = `${target.sourceNoteZh}（实际流量仍待真机核验）`;
      if (!hasBundle) {
        return {
          stableId: target.stableId,
          displayName: target.displayName,
          status: 'detected_presence_only',
          bundleName: '',
          identityRecord: null,
          discoveredApp: null,
          messageZh: `已在本机检测到 ${target.displayName} 应用。请开启「让手机上全部 App 用 VPN」，该 App 即可自动按规则走代理（无需手填包名）。`
        };
      }
      return {
        stableId: target.stableId,
        displayName: target.displayName,
        status: 'detected',
        bundleName: target.bundleName,
        identityRecord: {
          stableId: target.stableId,
          bundleName: target.bundleName,
          sourceZh: honestSource
        },
        discoveredApp: {
          id: `detected_${target.stableId}`,
          displayName: target.displayName,
          subtitleZh: honestSource,
          category: target.category,
          bundleName: target.bundleName,
          iconKey: target.iconKey,
          verificationStatus: 'device_verified',
          availability: 'verified_selectable',
          unavailableReasonZh: '',
          linkedServiceIds: [],
          isSharedContainer: target.isSharedContainer
        },
        messageZh: `已在本机检测到 ${target.displayName}，分流范围未变。请另选联网方式并确认。`
      };
    }

    if (hadQueryError) {
      return {
        stableId: target.stableId,
        displayName: target.displayName,
        status: 'permission_or_error_unknown',
        bundleName: '',
        identityRecord: null,
        discoveredApp: null,
        messageZh: `查询 ${target.displayName} 时系统返回受限或异常，本机安装状态仍为未知。`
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
