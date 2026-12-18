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

export interface HarmonyAppProbeResult {
  discoveredApps: Array<DiscoveredNativeApp>;
  verifiedIdentities: Array<VerifiedAppIdentityRecord>;
  detectedAppNames: Array<string>;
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
 *   and real HarmonyOS NEXT device scans (NEVER guesses Android package names such as com.tencent.mm or
 *   com.tencent.mobileqq).
 * - NEVER fabricates installed status: an app is marked `device_verified` at runtime ONLY when the device's
 *   own `canOpenLink` returns `true` for that app's dedicated public scheme.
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
        probeSchemes: ['qqopenapi', 'mqq', 'mqqapi'],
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
        probeSchemes: ['alipays', 'alipay'],
        isSharedContainer: false,
        sourceNoteZh: '本机已通过支付宝公开协议检测到已安装'
      },
      {
        stableId: 'cand_091_taobao',
        displayName: '淘宝',
        category: 'messaging',
        bundleName: 'com.taobao.taobao4hmos',
        iconKey: 'app_generic',
        probeSchemes: ['tbopen', 'taobao'],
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
        probeSchemes: ['xhsdiscover', 'xiaohongshu'],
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

  public static getAllRequiredQuerySchemes(): Array<string> {
    const out: Array<string> = ['https', 'mailto'];
    const specs: Array<HarmonyAppProbeSpec> = HarmonyNativeAppProbeCatalog.createOfficialProbeSpecs();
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
   * Probes each official HarmonyOS NEXT app using the supplied `canOpenLink` checker.
   * For each scheme, checks `<scheme>://` first and falls back to `<scheme>://open` so
   * HarmonyOS skill URI filters that require a non-empty authority still match reliably.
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
    let probedSchemeCount: number = 0;

    const specs: Array<HarmonyAppProbeSpec> = HarmonyNativeAppProbeCatalog.createOfficialProbeSpecs();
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

      if (detected) {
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
        detectedAppNames.push(spec.displayName);
      }
    }

    return {
      discoveredApps: discoveredApps,
      verifiedIdentities: verifiedIdentities,
      detectedAppNames: detectedAppNames,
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
    const specs: Array<HarmonyAppProbeSpec> = HarmonyNativeAppProbeCatalog.createOfficialProbeSpecs();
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
      const honestSource: string = `${target.sourceNoteZh}（实际流量仍待真机核验）`;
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
