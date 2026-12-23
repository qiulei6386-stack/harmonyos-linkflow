import type { RoutingFallbackPolicy } from '../common/SplitScopeFingerprint';
import { CONSERVATIVE_BROWSER_BUNDLE, SplitScopeFingerprint } from '../common/SplitScopeFingerprint';
import { SplitTunnelMode } from '../common/ProbeModels';

export type ServiceAccessForm = 'web_or_shared_container' | 'native_verified' | 'native_unverified';

export interface ServiceRuleItem {
  id: string;
  groupId: string;
  titleZh: string;
  subtitleZh: string;
  iconKey: string;
  accessForm: ServiceAccessForm;
  domains: Array<string>;
  domainSuffixes: Array<string>;
  ipCidrs: Array<string>;
  dependencyServiceIds: Array<string>;
  sharedCdnNoteZh: string;
}

export interface ServiceGroupDefinition {
  id: string;
  titleZh: string;
  subtitleZh: string;
  iconKey: string;
  category: string;
  requiresSharedContainerNotice: boolean;
  sharedContainerNoticeZh: string;
  services: Array<ServiceRuleItem>;
}

export interface ServiceGroupsDocument {
  schemaVersion: number;
  packVersion: string;
  groups: Array<ServiceGroupDefinition>;
}

export interface ServiceOutboundAssignment {
  serviceId: string;
  profileId: string;
  profileName: string;
  outboundTag: string;
  dnsServerTag: string;
}

export interface SmartRoutingSelection {
  routingPolicy: RoutingFallbackPolicy;
  enabledServiceIds: Array<string>;
  userDirectDomains: Array<string>;
  userProxyDomains: Array<string>;
  /** Exact-host user direct rules (Clash DOMAIN semantics: matches host only, not subdomains). */
  userDirectExactDomains?: Array<string>;
  /** Exact-host user proxy rules (Clash DOMAIN semantics: matches host only, not subdomains). */
  userProxyExactDomains?: Array<string>;
  enableIpv6Rules: boolean;
  /** Optional directory containing active verified cn_domains.json & cn_ip.json for sing-box local rule_set. */
  activeRuleSetDir?: string;
  /** Optional per-service custom node outbound assignments (e.g. LinkedIn -> US node, Google Photos -> SG node). */
  serviceOutboundAssignments?: Array<ServiceOutboundAssignment>;
}

export interface RoutingEvaluationResult {
  target: string;
  outbound: 'direct' | 'proxy';
  /** Exact sing-box outbound tag ('direct', 'proxy', or 'proxy_node_<id>' when routed to a per-app dedicated node). */
  outboundTag?: string;
  dnsServer: 'dns-direct' | 'dns-remote';
  /** Exact sing-box DNS server tag ('dns-direct', 'dns-remote', or 'dns-remote-<node>'). */
  dnsServerTag?: string;
  assignedProfileId?: string;
  assignedProfileName?: string;
  priorityLayer:
    | 'user_direct_exception'
    | 'user_proxy_exception'
    | 'lan_private'
    | 'designated_service'
    | 'simple_smart_domain'
    | 'cn_direct_domain'
    | 'cn_direct_ip'
    | 'fallback_direct'
    | 'fallback_proxy';
  matchedDetail: string;
  caveatZh: string;
}

export type CompiledRuleMatchKind = 'domain' | 'domain_suffix' | 'ip_cidr';

export interface CompiledServiceMatchRule {
  kind: CompiledRuleMatchKind;
  pattern: string;
  labelCount: number;
  cidrPrefixLen: number;
  isPinnedAssignment: boolean;
  serviceId: string;
  serviceTitleZh: string;
  profileId: string;
  profileName: string;
  outboundTag: string;
  dnsServerTag: string;
  sharedCdnNoteZh: string;
  conflictingServiceNotes: Array<string>;
}

export interface CompiledServiceRuleBucket {
  kind: CompiledRuleMatchKind;
  outboundTag: string;
  dnsServerTag: string;
  patterns: Array<string>;
}

export interface CompiledServiceRulePlan {
  domainRules: Array<CompiledServiceMatchRule>;
  ipRules: Array<CompiledServiceMatchRule>;
  domainBuckets: Array<CompiledServiceRuleBucket>;
  ipBuckets: Array<CompiledServiceRuleBucket>;
  hasNonPrimaryOutbound: boolean;
}

export interface ResolvedOutboundTags {
  outboundTag: string;
  dnsServerTag: string;
}

export interface ServiceSelectionResolution {
  explicitIds: Array<string>;
  effectiveIds: Array<string>;
  autoIncludedDependencyIds: Array<string>;
  domains: Array<string>;
  domainSuffixes: Array<string>;
  ipCidrs: Array<string>;
  sharedContainerWarnings: Array<string>;
  sharedCdnNotes: Array<string>;
}

export interface ServiceDirectOverrideAnalysis {
  totalRuleDomains: number;
  overriddenRuleDomains: Array<string>;
  remainingProxyDomains: Array<string>;
  conflictingDirectDomains: Array<string>;
  conflictingDirectSuffixDomains?: Array<string>;
  conflictingDirectExactDomains?: Array<string>;
  overrideSeverity: 'none' | 'partial' | 'full';
}

export const SERVICE_GROUP_OPENAI_ID: string = 'group_openai';
export const SERVICE_GROUP_GOOGLE_ID: string = 'group_google';
export const SERVICE_GROUP_SOCIAL_ID: string = 'group_social_community';
export const SERVICE_GROUP_OVERSEAS_APPS_ID: string = 'group_overseas_apps';
export const SERVICE_GROUP_MEDIA_ID: string = 'group_media_streaming';
export const SERVICE_GROUP_AI_SERVICES_ID: string = 'group_ai_services';
export const SERVICE_GROUP_WORK_DEV_ID: string = 'group_work_dev';
export const SERVICE_GROUP_COMMERCE_KNOWLEDGE_ID: string = 'group_commerce_knowledge';

// Names of the local network, and those under which routers show their settings. They go directly, and the core asks the
// network's own resolver for them first. The core has the same list (core/mini-box/directdns).
export const BUILTIN_LAN_DOMAIN_SUFFIXES: Array<string> = [
  'local',
  'lan',
  'home.arpa',
  'localhost',
  'internal',
  'localdomain',
  'tplogin.cn',
  'melogin.cn',
  'falogin.cn',
  'miwifi.com',
  'tendawifi.com',
  'wifi.cmcc',
  'tplinkwifi.net',
  'tplinklogin.net',
  'routerlogin.net',
  'routerlogin.com',
  'router.asus.com',
  'asusrouter.com',
  'homerouter.cpe',
  'mywifiext.net',
  'fritz.box'
];

export const BUILTIN_CN_DOH_SUFFIXES: Array<string> = [
  'alidns.com',
  'doh.pub',
  'dot.pub',
  'doh.360.cn',
  'dns.233py.com'
];

export const BUILTIN_OVERSEAS_DOH_DOMAINS: Array<string> = [
  'dns.google',
  'dns.google.com',
  'cloudflare-dns.com',
  'mozilla.cloudflare-dns.com',
  'one.one.one.one',
  'dns.quad9.net'
];

/**
 * Fallback minimal CN suffixes used ONLY when cn_domains.json is not yet loaded from disk/rawfile.
 * In production, RulePackManager loads the full MIT v2fly cn_domains.json (6397+ suffixes + 296 exact)
 * and MIT gaoyifan/china-operator-ip cn_ip.json (4106 IPv4 + 1346 IPv6 CIDRs).
 */
export const FALLBACK_CORE_CN_SUFFIXES: Array<string> = [
  'cn', 'xn--fiqs8s', 'xn--fiqz9s',
  'alidns.com', 'doh.pub', 'dot.pub', 'doh.360.cn',
  'huawei.com', 'hicloud.com', 'harmonyos.com', 'dbankcdn.com', 'vmall.com', 'honor.com',
  'qq.com', 'weixin.qq.com', 'wechat.com', 'tencent.com', 'gtimg.com', 'qcloud.com', 'myqcloud.com',
  'taobao.com', 'tmall.com', 'alipay.com', 'alipayobjects.com', 'alicdn.com', 'aliyun.com', 'alibaba.com',
  'goofish.com', 'xianyu.com', 'alipan.com', 'aliyundrive.com', 'dingtalk.com', 'yuque.com',
  'baidu.com', 'bdstatic.com', 'bcebos.com',
  'bilibili.com', 'hdslb.com', 'bilivideo.com',
  'jd.com', '360buyimg.com', 'meituan.com', 'dianping.com', 'ele.me', 'pinduoduo.com', 'yangkeduo.com',
  'douyin.com', 'bytedance.com', 'byteimg.com', 'toutiao.com', 'volcengine.com', 'doubao.com', 'larkoffice.com',
  'xiaohongshu.com', 'xhscdn.com', 'kuaishou.com', 'kwimgs.com', 'yximgs.com',
  'iqiyi.com', 'youku.com', 'mgtv.com', 'huya.com', 'douyu.com',
  '163.com', '126.com', 'netease.com', 'weibo.com', 'sohu.com', 'ifeng.com', 'zhihu.com', 'douban.com',
  'csdn.net', 'cnblogs.com', 'oschina.net', 'gitee.com',
  'deepseek.com', 'kimi.com', 'amap.com', 'autonavi.com', 'ctrip.com', 'qunar.com', 'didi.com', 'xiaojukeji.com',
  'sf-express.com', 'cainiao.com', 'zto.com',
  'xiaomi.com', 'mi.com', 'miui.com', 'oppo.com', 'vivo.com', 'dji.com', 'byd.com', 'nio.com',
  'mihoyo.com', 'miyoushe.com', 'taptap.com', 'eastmoney.com', 'xueqiu.com', 'pingan.com',
  'cmbchina.com', 'ccb.com', 'abchina.com', 'unionpay.com', 'ximalaya.com', 'qidian.com',
  '58.com', 'lianjia.com', 'ke.com', 'suning.com', 'dewu.com', '123pan.com', 'qiniu.com', 'upyun.com'
];

export const FALLBACK_CORE_CN_CIDRS: Array<string> = [
  '1.0.1.0/24', '1.2.4.0/24', '14.0.0.0/8', '27.0.0.0/8', '36.0.0.0/8',
  '39.96.0.0/12', '42.0.0.0/8', '47.92.0.0/14', '58.0.0.0/8', '59.32.0.0/11',
  '60.0.0.0/8', '61.128.0.0/10', '101.0.0.0/8', '106.0.0.0/8', '110.0.0.0/8',
  '111.0.0.0/8', '112.0.0.0/8', '113.0.0.0/8', '114.0.0.0/8', '115.0.0.0/8',
  '116.0.0.0/8', '117.0.0.0/8', '118.0.0.0/8', '119.0.0.0/8', '120.0.0.0/8',
  '121.0.0.0/8', '122.0.0.0/8', '123.0.0.0/8', '124.0.0.0/8', '125.0.0.0/8',
  '180.64.0.0/10', '182.0.0.0/8', '183.0.0.0/8', '202.96.0.0/12', '210.0.0.0/10',
  '211.64.0.0/10', '218.0.0.0/8', '219.128.0.0/10', '220.160.0.0/11',
  '221.0.0.0/8', '222.0.0.0/8', '223.0.0.0/8',
  '2400:3200::/32', '2402:4e00::/32', '2408:8000::/20', '2409:8000::/20',
  '240e::/18', '240c::/28'
];

// One effective family per destination. Both members are null for a non-IP.
interface RouteAddress {
  v4: number | null;
  v6: Array<number> | null;
}

export class SmartRoutingRules {
  // The same exact set governs the switch, previews and both TUN configuration builders.
  public static simpleSmartBundles(): Array<string> {
    return ['com.easy.hmos.abroad', 'com.droi.tong', CONSERVATIVE_BROWSER_BUNDLE];
  }

  public static isSimpleSmartScope(mode: SplitTunnelMode, policy: RoutingFallbackPolicy, trusted: Array<string>): boolean {
    if (mode !== SplitTunnelMode.ALLOW_LIST || policy !== 'overseas_proxy' || !Array.isArray(trusted)) {
      return false;
    }
    const apps: Array<string> = SmartRoutingRules.simpleSmartBundles();
    return trusted.length === apps.length && apps.every((name: string): boolean => trusted.indexOf(name) >= 0);
  }

  // Name-only matches before IP-based DNS re-evaluation. Never claim a shared IP,
  // a whole API/CDN provider or a user's service toggle. Explicit rules win first.
  public static simpleSmartDomainSuffixes(): Array<string> {
    return [
      'google.com', 'oauth2.googleapis.com', 'translate.googleapis.com', 'translate-pa.googleapis.com',
      'photos.googleapis.com', 'photosdata-pa.googleapis.com', 'www.gstatic.com', 'ssl.gstatic.com',
      'youtube.com', 'youtu.be', 'youtube-nocookie.com', 'youtubei.googleapis.com', 'youtube.googleapis.com',
      'ytimg.com', 'googlevideo.com', 'chatgpt.com', 'openai.com', 'oaistatic.com', 'oaiusercontent.com'
    ];
  }

  // BEGIN_GENERATED_BUILTIN_SERVICE_GROUPS
  public static createBuiltinServiceGroups(): ServiceGroupsDocument {
    return {
      schemaVersion: 1,
      packVersion: "2026.12.18-r3",
      groups: [
        {
          id: "group_openai",
          titleZh: "ChatGPT / OpenAI",
          subtitleZh: "网页对话、API、静态资源与语音服务（按域名与分流 DNS 生效）",
          iconKey: "svc_openai",
          category: "ai_tools",
          requiresSharedContainerNotice: true,
          sharedContainerNoticeZh: "ChatGPT 在鸿蒙侧通常通过华为浏览器或共享容器访问；启用本服务组后，仅命中 OpenAI 相关域名走代理，共享容器中的其他国内网页仍按直连策略处理。",
          services: [
            {
              id: "openai_chatgpt_web",
              groupId: "group_openai",
              titleZh: "ChatGPT 网页与对话",
              subtitleZh: "主站对话、SearchGPT 与 Sora 网页入口",
              iconKey: "svc_openai",
              accessForm: "web_or_shared_container",
              domains: [],
              domainSuffixes: ["chat.com", "chatgpt.com", "chatgpt.site", "searchgpt.com", "sora.com"],
              ipCidrs: [],
              dependencyServiceIds: ["openai_assets_voice"],
              sharedCdnNoteZh: "部分入口依托 Cloudflare 边缘节点；若浏览器开启独立加密 DNS（DoH）+ ECH 隐藏 SNI，纯域名规则可能无法识别。"
            },
            {
              id: "openai_api_core",
              groupId: "group_openai",
              titleZh: "OpenAI 核心与 API",
              subtitleZh: "OpenAI 主域、认证接口与开发者 API",
              iconKey: "svc_openai",
              accessForm: "web_or_shared_container",
              domains: [],
              domainSuffixes: ["crixet.com", "openai.com", "openai.org", "openaifoundation.org", "openaimerge.com"],
              ipCidrs: [],
              dependencyServiceIds: ["openai_assets_voice"],
              sharedCdnNoteZh: ""
            },
            {
              id: "openai_assets_voice",
              groupId: "group_openai",
              titleZh: "静态资源、CDN 与实时语音",
              subtitleZh: "对话附件、前端脚本与 LiveKit 语音通道",
              iconKey: "svc_openai",
              accessForm: "web_or_shared_container",
              domains: ["auth0.openai.com", "openaiapi-site.azureedge.net", "openaiassets.blob.core.windows.net", "openaicom-api-bdcpf8c6d2e9atf6.z01.azurefd.net", "openaicom.imgix.net", "openaicomproductionae4b.blob.core.windows.net", "production-openaicom-storage.azureedge.net"],
              domainSuffixes: ["chatgpt.livekit.cloud", "host.livekit.cloud", "oaistatic.com", "oaistatsig.com", "oaiusercontent.com", "openai.com.cdn.cloudflare.net", "turn.livekit.cloud"],
              ipCidrs: [],
              dependencyServiceIds: [],
              sharedCdnNoteZh: "依赖 Azure / Cloudflare CDN 资源域名；勾选 ChatGPT 主服务时会自动联动本必要资源项。"
            },
          ]
        },
        {
          id: "group_google",
          titleZh: "Google 全家桶",
          subtitleZh: "涵盖 Gemini、搜索、Gmail、YouTube、地图、相册、Drive、文档/表格/演示、日历、翻译、Meet、Play 与账号资源",
          iconKey: "svc_google",
          category: "google_suite",
          requiresSharedContainerNotice: true,
          sharedContainerNoticeZh: "Google 各项服务在鸿蒙上多通过华为浏览器、PWA 或兼容共享容器访问；启用后会按域名与分流 DNS 路由所选服务，并自动联动 Google 账号与必要基础资源。",
          services: [
            {
              id: "google_gemini",
              groupId: "group_google",
              titleZh: "Gemini 与 AI Studio",
              subtitleZh: "Gemini 对话、AI Studio、NotebookLM 与 DeepMind",
              iconKey: "svc_gemini",
              accessForm: "web_or_shared_container",
              domains: ["ai.google.dev", "aicode.clients.google.com", "aicode.clients6.google.com", "alkalicore-pa.clients.google.com", "alkalicore-pa.clients6.google.com", "alkalimakersuite-pa.clients.google.com", "alkalimakersuite-pa.clients6.google.com", "antigravity-pa.googleapis.com", "antigravity.googleapis.com", "antigravity.static.usercontent.goog", "appsgenaiserver-pa.clients.google.com", "appsgenaiserver-pa.clients6.google.com", "appsgenaiserver-pa.googleapis.com", "cloudaicompanion.googleapis.com", "cloudcode-pa.googleapis.com", "daily-cloudcode-pa.googleapis.com", "geminiweb-pa.clients.google.com", "geminiweb-pa.clients6.google.com", "notebooklm-pa.googleapis.com", "notebooklm.googleapis.com", "webchannel-alkalimakersuite-pa.clients.google.com", "webchannel-alkalimakersuite-pa.clients6.google.com"],
              domainSuffixes: ["ai.studio", "aicode.googleapis.com", "aida.googleapis.com", "aisandbox-pa.googleapis.com", "aistudio.google.com", "antigravity-unleash.goog", "antigravity.google", "antigravity.google.com", "bard.google.com", "deepmind.com", "deepmind.google", "flow.google", "flow.google.com", "g.ai", "geller-pa.googleapis.com", "gemini.google", "gemini.google.com", "gemini.gstatic.com", "gemma.ai", "generativeai.google", "generativelanguage.googleapis.com", "jules.google", "jules.google.com", "labs.google", "labs.google.com", "labstailwind.pa.googleapis.com", "makersuite.google.com", "notebook.google", "notebook.google.com", "notebooklm.google", "notebooklm.google.com", "opal.google", "opal.google.com", "proactivebackend-pa.googleapis.com", "robinfrontend-pa.googleapis.com", "stitch.withgoogle.com"],
              ipCidrs: [],
              dependencyServiceIds: ["google_account_assets"],
              sharedCdnNoteZh: "依赖 Google 账号登录与 gstatic/googleapis 资源。"
            },
            {
              id: "google_search",
              groupId: "group_google",
              titleZh: "Google 搜索",
              subtitleZh: "网页搜索、学术搜索、新闻与趋势",
              iconKey: "svc_google_search",
              accessForm: "web_or_shared_container",
              domains: [],
              domainSuffixes: ["books.google.com", "g.co", "goo.gl", "google.ca", "google.co.jp", "google.co.kr", "google.co.uk", "google.com", "google.com.au", "google.com.hk", "google.com.sg", "google.com.tw", "google.de", "google.dev", "google.fr", "news.google.com", "patents.google.com", "scholar.google.com", "trends.google.com"],
              ipCidrs: [],
              dependencyServiceIds: ["google_account_assets"],
              sharedCdnNoteZh: ""
            },
            {
              id: "google_gmail",
              groupId: "group_google",
              titleZh: "Gmail 邮件",
              subtitleZh: "Gmail 网页与 SMTP/IMAP/附件服务",
              iconKey: "svc_gmail",
              accessForm: "web_or_shared_container",
              domains: [],
              domainSuffixes: ["gmail.com", "googlemail.com", "imap.gmail.com", "inbox.google.com", "mail-attachment.googleusercontent.com", "mail.google.com", "pop.gmail.com", "smtp.gmail.com"],
              ipCidrs: [],
              dependencyServiceIds: ["google_account_assets"],
              sharedCdnNoteZh: "支持网页与支持 IMAP/SMTP 端口转发的邮件客户端。"
            },
            {
              id: "google_youtube",
              groupId: "group_google",
              titleZh: "YouTube 视频",
              subtitleZh: "YouTube 主站、音视频流（googlevideo）与封面资源",
              iconKey: "svc_youtube",
              accessForm: "web_or_shared_container",
              domains: ["yt3.googleusercontent.com"],
              domainSuffixes: ["ggpht.com", "googlevideo.com", "wide-youtube.l.google.com", "withyoutube.com", "youtu.be", "youtube", "youtube-3rd-party.com", "youtube-nocookie.com", "youtube-ui.l.google.com", "youtube.ae", "youtube.al", "youtube.am", "youtube.at", "youtube.az", "youtube.ba", "youtube.be", "youtube.bg", "youtube.bh", "youtube.bo", "youtube.by", "youtube.ca", "youtube.cat", "youtube.ch", "youtube.cl", "youtube.co", "youtube.co.ae", "youtube.co.at", "youtube.co.cr", "youtube.co.hu", "youtube.co.id", "youtube.co.il", "youtube.co.in", "youtube.co.jp", "youtube.co.ke", "youtube.co.kr", "youtube.co.ma", "youtube.co.nz", "youtube.co.th", "youtube.co.tz", "youtube.co.ug", "youtube.co.uk", "youtube.co.ve", "youtube.co.za", "youtube.co.zw", "youtube.com", "youtube.com.ar", "youtube.com.au", "youtube.com.az", "youtube.com.bd", "youtube.com.bh", "youtube.com.bo", "youtube.com.br", "youtube.com.by", "youtube.com.co", "youtube.com.do", "youtube.com.ec", "youtube.com.ee", "youtube.com.eg", "youtube.com.es", "youtube.com.gh", "youtube.com.gr", "youtube.com.gt", "youtube.com.hk", "youtube.com.hn", "youtube.com.hr", "youtube.com.jm", "youtube.com.jo", "youtube.com.kw", "youtube.com.lb", "youtube.com.lv", "youtube.com.ly", "youtube.com.mk", "youtube.com.mt", "youtube.com.mx", "youtube.com.my", "youtube.com.ng", "youtube.com.ni", "youtube.com.om", "youtube.com.pa", "youtube.com.pe", "youtube.com.ph", "youtube.com.pk", "youtube.com.pt", "youtube.com.py", "youtube.com.qa", "youtube.com.ro", "youtube.com.sa", "youtube.com.sg", "youtube.com.sv", "youtube.com.tn", "youtube.com.tr", "youtube.com.tw", "youtube.com.ua", "youtube.com.uy", "youtube.com.ve", "youtube.cr", "youtube.cz", "youtube.de", "youtube.dk", "youtube.ee", "youtube.es", "youtube.fi", "youtube.fr", "youtube.ge", "youtube.googleapis.com", "youtube.gr", "youtube.gt", "youtube.hk", "youtube.hr", "youtube.hu", "youtube.ie", "youtube.in", "youtube.iq", "youtube.is", "youtube.it", "youtube.jo", "youtube.jp", "youtube.kr", "youtube.kz", "youtube.la", "youtube.lk", "youtube.lt", "youtube.lu", "youtube.lv", "youtube.ly", "youtube.ma", "youtube.md", "youtube.me", "youtube.mk", "youtube.mn", "youtube.mx", "youtube.my", "youtube.ng", "youtube.ni", "youtube.nl", "youtube.no", "youtube.pa", "youtube.pe", "youtube.ph", "youtube.pk", "youtube.pl", "youtube.pr", "youtube.pt", "youtube.qa", "youtube.ro", "youtube.rs", "youtube.ru", "youtube.sa", "youtube.se", "youtube.sg", "youtube.si", "youtube.sk", "youtube.sn", "youtube.soy", "youtube.sv", "youtube.tn", "youtube.tv", "youtube.ua", "youtube.ug", "youtube.uy", "youtube.vn", "youtubeeducation.com", "youtubeembeddedplayer.googleapis.com", "youtubefanfest.com", "youtubegaming.com", "youtubego.co.id", "youtubego.co.in", "youtubego.com", "youtubego.com.br", "youtubego.id", "youtubego.in", "youtubei.googleapis.com", "youtubekids.com", "youtubemobilesupport.com", "yt.be", "ytimg.com"],
              ipCidrs: [],
              dependencyServiceIds: ["google_account_assets"],
              sharedCdnNoteZh: "QUIC/HTTP3 与视频流域名（googlevideo.com）均已纳入规则。"
            },
            {
              id: "google_maps",
              groupId: "group_google",
              titleZh: "Google 地图",
              subtitleZh: "地图瓦片、路线查询、街景与 Earth",
              iconKey: "svc_google_maps",
              accessForm: "web_or_shared_container",
              domains: [],
              domainSuffixes: ["earth.google.com", "khms0.google.com", "khms1.google.com", "maps.google.com", "maps.googleapis.com", "maps.gstatic.com", "mt0.google.com", "mt1.google.com", "mt2.google.com", "mt3.google.com", "streetviewpixels-pa.googleapis.com", "waze.com"],
              ipCidrs: [],
              dependencyServiceIds: ["google_account_assets"],
              sharedCdnNoteZh: ""
            },
            {
              id: "google_photos",
              groupId: "group_google",
              titleZh: "Google 相册",
              subtitleZh: "云端相册浏览、缩略图与照片同步接口",
              iconKey: "svc_google_photos",
              accessForm: "web_or_shared_container",
              domains: ["lh3.googleusercontent.com", "lh4.googleusercontent.com", "lh5.googleusercontent.com", "lh6.googleusercontent.com"],
              domainSuffixes: ["photos.google.com", "photos.googleapis.com", "photosdata-pa.googleapis.com", "photoslibrary.googleapis.com", "picasa.com", "picasaweb.google.com"],
              ipCidrs: [],
              dependencyServiceIds: ["google_account_assets"],
              sharedCdnNoteZh: ""
            },
            {
              id: "google_drive",
              groupId: "group_google",
              titleZh: "Google Drive 云盘",
              subtitleZh: "云端硬盘文件浏览、下载与对象存储",
              iconKey: "svc_google_drive",
              accessForm: "web_or_shared_container",
              domains: [],
              domainSuffixes: ["clients6.google.com", "drive.google.com", "drive.usercontent.google.com", "drivefrontend-pa.clients6.google.com", "storage.cloud.google.com", "storage.googleapis.com"],
              ipCidrs: [],
              dependencyServiceIds: ["google_account_assets"],
              sharedCdnNoteZh: ""
            },
            {
              id: "google_workspace_docs",
              groupId: "group_google",
              titleZh: "Google 文档 / 表格 / 演示",
              subtitleZh: "Docs、Sheets、Slides、Forms、Classroom 与 Workspace 协作",
              iconKey: "svc_google_docs",
              accessForm: "web_or_shared_container",
              domains: [],
              domainSuffixes: ["classroom.google.com", "contacts.google.com", "docs.google.com", "docs.new", "drawings.google.com", "forms.google.com", "forms.new", "keep.google.com", "sheets.google.com", "sheets.new", "sites.google.com", "slides.google.com", "slides.new", "workspace.google.com"],
              ipCidrs: [],
              dependencyServiceIds: ["google_account_assets"],
              sharedCdnNoteZh: ""
            },
            {
              id: "google_calendar",
              groupId: "group_google",
              titleZh: "Google 日历",
              subtitleZh: "日历行程与 Tasks 同步",
              iconKey: "svc_google_calendar",
              accessForm: "web_or_shared_container",
              domains: [],
              domainSuffixes: ["cal.new", "calendar.app.google", "calendar.google.com", "tasks.google.com"],
              ipCidrs: [],
              dependencyServiceIds: ["google_account_assets"],
              sharedCdnNoteZh: ""
            },
            {
              id: "google_translate",
              groupId: "group_google",
              titleZh: "Google 翻译",
              subtitleZh: "网页翻译与文本/接口服务",
              iconKey: "svc_google_translate",
              accessForm: "web_or_shared_container",
              domains: [],
              domainSuffixes: ["translate-pa.googleapis.com", "translate.goog", "translate.google.com", "translate.googleapis.com"],
              ipCidrs: [],
              dependencyServiceIds: ["google_account_assets"],
              sharedCdnNoteZh: ""
            },
            {
              id: "google_meet",
              groupId: "group_google",
              titleZh: "Google Meet 会议",
              subtitleZh: "视频会议信令与 STUN 连通域名",
              iconKey: "svc_google_meet",
              accessForm: "web_or_shared_container",
              domains: [],
              domainSuffixes: ["meet.google.com", "meet.new", "meetings.googleapis.com", "stun.l.google.com", "stun1.l.google.com", "stun2.l.google.com", "stun3.l.google.com", "stun4.l.google.com"],
              ipCidrs: [],
              dependencyServiceIds: ["google_account_assets"],
              sharedCdnNoteZh: "音视频实时媒体流依赖节点 UDP 转发支持。"
            },
            {
              id: "google_play",
              groupId: "group_google",
              titleZh: "Google Play 与 Google TV",
              subtitleZh: "Google Play 网页商店、应用图标资源与 Google TV 网页入口",
              iconKey: "svc_google",
              accessForm: "web_or_shared_container",
              domains: ["android.clients.google.com", "play-lh.googleusercontent.com"],
              domainSuffixes: ["play.google.com", "play.googleapis.com", "tv.google.com"],
              ipCidrs: [],
              dependencyServiceIds: ["google_account_assets"],
              sharedCdnNoteZh: "仅覆盖 Google Play / Google TV 网页与接口域名，自动联动 Google 账号基础资源。"
            },
            {
              id: "google_account_assets",
              groupId: "group_google",
              titleZh: "Google 账号与必要基础资源",
              subtitleZh: "登录鉴权、OAuth、gstatic/googleapis 静态资源与 Google DoH",
              iconKey: "svc_google",
              accessForm: "web_or_shared_container",
              domains: [],
              domainSuffixes: ["1e100.net", "accounts.google.com", "android.com", "apis.google.com", "appspot.com", "blogspot.com", "chrome.com", "chromium.org", "dns.google", "dns.google.com", "firebaseapp.com", "firebaseio.com", "g.page", "ggpht.com", "goog", "google", "googleapis.com", "googleblog.com", "googleusercontent.com", "googlezip.net", "gstatic.com", "gvt0.com", "gvt1.com", "gvt2.com", "gvt3.com", "myaccount.google.com", "oauth2.googleapis.com", "pki.goog", "recaptcha.net", "web.app", "withgoogle.com"],
              ipCidrs: ["8.8.8.8/32", "8.8.4.4/32", "2001:4860:4860::8888/128", "2001:4860:4860::8844/128"],
              dependencyServiceIds: [],
              sharedCdnNoteZh: "作为任意 Google 子服务的必要依赖项自动联动；其中 googleapis.com/gstatic.com 为多站点共享前端资源域名。"
            },
          ]
        },
        {
          id: "group_social_community",
          titleZh: "海外社交与社区",
          subtitleZh: "Facebook、X (Twitter)、Messenger、Instagram、Threads、Reddit、Snapchat、LinkedIn、Pinterest、Bluesky",
          iconKey: "svc_smart",
          category: "social_community",
          requiresSharedContainerNotice: true,
          sharedContainerNoticeZh: "仅影响浏览器里的对应社交网站，不影响独立 App；各产品按独立域名隔离，避免误波及同厂商其他产品。",
          services: [
            {
              id: "facebook_core",
              groupId: "group_social_community",
              titleZh: "Facebook 网站",
              subtitleZh: "主站、登录、短链与图片视频资源（facebook.com / fb.com / fb.me / fbcdn.net / fbsbx.com）",
              iconKey: "app_generic",
              accessForm: "web_or_shared_container",
              domains: [],
              domainSuffixes: ["facebook.com", "facebook.net", "fb.com", "fb.me", "fbcdn.net", "fbsbx.com"],
              ipCidrs: [],
              dependencyServiceIds: [],
              sharedCdnNoteZh: "仅覆盖 Facebook 网站及核心图片视频资源（fbcdn.net），不自动勾选 Instagram、Threads、WhatsApp 或 Messenger 主站；注：Meta 部分网页媒体共用了 fbcdn.net。"
            },
            {
              id: "messenger_core",
              groupId: "group_social_community",
              titleZh: "Messenger 网站",
              subtitleZh: "Facebook Messenger 独立网页聊天气泡与短链（messenger.com / m.me / msngr.com）",
              iconKey: "app_generic",
              accessForm: "web_or_shared_container",
              domains: ["static.xx.fbcdn.net"],
              domainSuffixes: ["m.me", "messenger.com", "msngr.com"],
              ipCidrs: [],
              dependencyServiceIds: [],
              sharedCdnNoteZh: "独立于 Facebook 主站与 Signal；Messenger 网页版首次登录可能跳转 facebook.com 验证，如需网页登录可一并启用 Facebook 网站。"
            },
            {
              id: "x_twitter_core",
              groupId: "group_social_community",
              titleZh: "X (Twitter) 网站",
              subtitleZh: "主站、旧推特域名、短链 t.co 与图片视频流（x.com / twitter.com / twimg.com）",
              iconKey: "app_generic",
              accessForm: "web_or_shared_container",
              domains: [],
              domainSuffixes: ["periscope.tv", "pscp.tv", "t.co", "tweetdeck.com", "twimg.com", "twitter.com", "twttr.com", "x.com"],
              ipCidrs: [],
              dependencyServiceIds: [],
              sharedCdnNoteZh: "同时覆盖 x.com 与旧域名 twitter.com、短链 t.co 及图片视频 CDN（pbs/video.twimg.com）；不包含独立服务 Grok（grok.com / x.ai）。"
            },
            {
              id: "instagram_core",
              groupId: "group_social_community",
              titleZh: "Instagram 网站",
              subtitleZh: "主站、Reels 视频、图片资源与短链（instagram.com / cdninstagram.com / ig.me）",
              iconKey: "app_generic",
              accessForm: "web_or_shared_container",
              domains: [],
              domainSuffixes: ["cdninstagram.com", "ig.me", "instagr.am", "instagram.com"],
              ipCidrs: [],
              dependencyServiceIds: [],
              sharedCdnNoteZh: "独立于 Facebook、Threads 与 WhatsApp；不会波及 Meta 其他产品主站。"
            },
            {
              id: "threads_core",
              groupId: "group_social_community",
              titleZh: "Threads 网站",
              subtitleZh: "Threads 网页主站与串文浏览（threads.net / threads.com）",
              iconKey: "app_generic",
              accessForm: "web_or_shared_container",
              domains: [],
              domainSuffixes: ["threads.com", "threads.net"],
              ipCidrs: [],
              dependencyServiceIds: [],
              sharedCdnNoteZh: "独立于 Instagram 与 Facebook；若网页登录跳转 Instagram 账号或加载图片，可按需同时启用 Instagram 网站。"
            },
            {
              id: "reddit_core",
              groupId: "group_social_community",
              titleZh: "Reddit 网站",
              subtitleZh: "主站、登录、图片与视频托管（reddit.com / redd.it / redditmedia.com / redditstatic.com）",
              iconKey: "app_generic",
              accessForm: "web_or_shared_container",
              domains: [],
              domainSuffixes: ["redd.it", "reddit.com", "redditinc.com", "redditmedia.com", "redditstatic.com", "redditstatus.com"],
              ipCidrs: [],
              dependencyServiceIds: [],
              sharedCdnNoteZh: "涵盖主站、旧版 old.reddit.com、图床 i.redd.it 与视频流 v.redd.it，不波及第三方外链站点。"
            },
            {
              id: "snapchat_core",
              groupId: "group_social_community",
              titleZh: "Snapchat 网站",
              subtitleZh: "网页版、登录与媒体资源（snapchat.com / snap.com / sc-cdn.net / sc-static.net）",
              iconKey: "app_generic",
              accessForm: "web_or_shared_container",
              domains: [],
              domainSuffixes: ["bitmoji.com", "sc-cdn.net", "sc-gw.com", "sc-jpl.com", "sc-prod.net", "sc-static.net", "snap.com", "snapchat.com", "snapkit.co"],
              ipCidrs: [],
              dependencyServiceIds: [],
              sharedCdnNoteZh: "仅覆盖 Snapchat 及 Bitmoji 网页资源域名。"
            },
            {
              id: "linkedin_core",
              groupId: "group_social_community",
              titleZh: "LinkedIn 领英网站",
              subtitleZh: "主站、个人主页、静态资源与短链（linkedin.com / licdn.com / lnkd.in）",
              iconKey: "app_generic",
              accessForm: "web_or_shared_container",
              domains: [],
              domainSuffixes: ["licdn.com", "linkedin.com", "lnkd.in", "slideshare.net"],
              ipCidrs: [],
              dependencyServiceIds: [],
              sharedCdnNoteZh: "仅覆盖 LinkedIn 相关域名，不波及微软其他服务。"
            },
            {
              id: "pinterest_core",
              groupId: "group_social_community",
              titleZh: "Pinterest 网站",
              subtitleZh: "主站、灵感图库与短链（pinterest.com / pinimg.com / pin.it）",
              iconKey: "app_generic",
              accessForm: "web_or_shared_container",
              domains: [],
              domainSuffixes: ["pin.it", "pinimg.com", "pinterest.ca", "pinterest.co.uk", "pinterest.com", "pinterest.de", "pinterest.fr", "pinterest.jp"],
              ipCidrs: [],
              dependencyServiceIds: [],
              sharedCdnNoteZh: "覆盖主站与 pinimg.com 图片资源。"
            },
            {
              id: "bluesky_core",
              groupId: "group_social_community",
              titleZh: "Bluesky 网站",
              subtitleZh: "主站、社交网络与静态资源（bsky.app / bsky.social / bsky.network）",
              iconKey: "app_generic",
              accessForm: "web_or_shared_container",
              domains: [],
              domainSuffixes: ["blueskyweb.xyz", "bsky.app", "bsky.network", "bsky.social"],
              ipCidrs: [],
              dependencyServiceIds: [],
              sharedCdnNoteZh: "覆盖 Bluesky 官方主站与 bsky.social / bsky.network 节点。"
            },
          ]
        },
        {
          id: "group_overseas_apps",
          titleZh: "海外即时通讯",
          subtitleZh: "独立域名隔离规则：WhatsApp、Telegram、Signal、Discord、LINE",
          iconKey: "app_whatsapp",
          category: "overseas_apps",
          requiresSharedContainerNotice: true,
          sharedContainerNoticeZh: "经浏览器访问网页版或原生客户端已纳入范围时，仅命中以下独立通讯域名走 VPN，不波及同厂商其他站点。",
          services: [
            {
              id: "whatsapp_core",
              groupId: "group_overseas_apps",
              titleZh: "WhatsApp（独立隔离规则）",
              subtitleZh: "仅覆盖 whatsapp.com / whatsapp.net / wa.me，不波及 Facebook / Instagram / Meta 其余域名",
              iconKey: "app_whatsapp",
              accessForm: "web_or_shared_container",
              domains: [],
              domainSuffixes: ["g.whatsapp.net", "wa.me", "web.whatsapp.com", "whatsapp.com", "whatsapp.net"],
              ipCidrs: [],
              dependencyServiceIds: [],
              sharedCdnNoteZh: "明确区分 WhatsApp 普通版、WhatsApp Business 商业版、网页版（web.whatsapp.com）与共享容器；不波及 Facebook / Instagram / Threads。"
            },
            {
              id: "telegram_core",
              groupId: "group_overseas_apps",
              titleZh: "Telegram 网站与消息",
              subtitleZh: "Telegram 网页版、短链与核心数据中心地址段（telegram.org / t.me / telegra.ph）",
              iconKey: "svc_smart",
              accessForm: "web_or_shared_container",
              domains: [],
              domainSuffixes: ["t.me", "tdesktop.com", "telegra.ph", "telegram.me", "telegram.org", "telesco.pe", "tg.dev", "tx.me"],
              ipCidrs: ["91.108.4.0/22", "91.108.8.0/22", "91.108.12.0/22", "91.108.16.0/22", "91.108.20.0/22", "91.108.56.0/22", "149.154.160.0/20", "2001:67c:4e8::/48", "2001:b28:f23d::/48", "2001:b28:f23f::/48"],
              dependencyServiceIds: [],
              sharedCdnNoteZh: "包含 Telegram 官方直连 IP 段以适配 MTProto 直连流量。"
            },
            {
              id: "signal_core",
              groupId: "group_overseas_apps",
              titleZh: "Signal 网站与服务",
              subtitleZh: "Signal 官方主站与通讯域名（signal.org / whispersystems.org / signal.me）",
              iconKey: "app_generic",
              accessForm: "web_or_shared_container",
              domains: [],
              domainSuffixes: ["signal.art", "signal.group", "signal.link", "signal.me", "signal.org", "signal.tube", "whispersystems.org"],
              ipCidrs: [],
              dependencyServiceIds: [],
              sharedCdnNoteZh: "独立于 Facebook Messenger；仅覆盖 Signal 官方域名。"
            },
            {
              id: "discord_core",
              groupId: "group_overseas_apps",
              titleZh: "Discord 网站",
              subtitleZh: "主站、邀请链接、语音信令与媒体附件（discord.com / discord.gg / discordapp.net）",
              iconKey: "app_generic",
              accessForm: "web_or_shared_container",
              domains: [],
              domainSuffixes: ["dis.gd", "discord.co", "discord.com", "discord.gg", "discord.media", "discord.new", "discordapp.com", "discordapp.net", "discordcdn.com", "discordstatus.com"],
              ipCidrs: [],
              dependencyServiceIds: [],
              sharedCdnNoteZh: "覆盖 Discord 网页版、图片附件与语音信令域名；实时语音依赖节点 UDP 支持。"
            },
            {
              id: "line_core",
              groupId: "group_overseas_apps",
              titleZh: "LINE 网站与服务",
              subtitleZh: "主站、贴图媒体与短链（line.me / line-apps.com / line-scdn.net / linecorp.com）",
              iconKey: "app_generic",
              accessForm: "web_or_shared_container",
              domains: [],
              domainSuffixes: ["lin.ee", "line-apps.com", "line-cdn.net", "line-scdn.net", "line.me", "linecorp.com"],
              ipCidrs: [],
              dependencyServiceIds: [],
              sharedCdnNoteZh: "仅覆盖 LINE 相关域名，不影响其他通讯应用。"
            },
          ]
        },
        {
          id: "group_media_streaming",
          titleZh: "海外影音与音乐",
          subtitleZh: "TikTok、Netflix、Twitch、Spotify、Disney+、Prime Video、Apple Music",
          iconKey: "svc_youtube",
          category: "media_streaming",
          requiresSharedContainerNotice: true,
          sharedContainerNoticeZh: "仅覆盖以下海外流媒体网站的独立域名与音视频流，不波及国内抖音或无关站点。",
          services: [
            {
              id: "tiktok_core",
              groupId: "group_media_streaming",
              titleZh: "TikTok 国际版网站",
              subtitleZh: "国际版主站与视频流（tiktok.com / tiktokv.com / tiktokcdn.com / musical.ly）",
              iconKey: "app_generic",
              accessForm: "web_or_shared_container",
              domains: [],
              domainSuffixes: ["ibytedtos.com", "ibyteimg.com", "ipstatp.com", "muscdn.com", "musical.ly", "tik-tokapi.com", "tiktok.com", "tiktokcdn-eu.com", "tiktokcdn-us.com", "tiktokcdn.com", "tiktokv.com", "ttwstatic.com"],
              ipCidrs: [],
              dependencyServiceIds: [],
              sharedCdnNoteZh: "严格隔离国际版 TikTok 域名，绝不包含国内抖音（douyin.com）或今日头条域名。"
            },
            {
              id: "netflix_core",
              groupId: "group_media_streaming",
              titleZh: "Netflix 网站",
              subtitleZh: "主站、视频分片与测速（netflix.com / nflxvideo.net / nflximg.net / fast.com）",
              iconKey: "app_generic",
              accessForm: "web_or_shared_container",
              domains: [],
              domainSuffixes: ["fast.com", "netflix.com", "netflix.net", "nflxext.com", "nflximg.com", "nflximg.net", "nflxso.net", "nflxvideo.net"],
              ipCidrs: [],
              dependencyServiceIds: [],
              sharedCdnNoteZh: "能否解锁地区片库取决于所选 VPN 节点出口地区。"
            },
            {
              id: "twitch_core",
              groupId: "group_media_streaming",
              titleZh: "Twitch 直播网站",
              subtitleZh: "直播主站、视频流与封面资源（twitch.tv / ttvnw.net / jtvnw.net / twitchcdn.net）",
              iconKey: "app_generic",
              accessForm: "web_or_shared_container",
              domains: [],
              domainSuffixes: ["ext-twitch.tv", "jtvnw.net", "ttvnw.net", "twitch.tv", "twitchcdn.net", "twitchsvc.net"],
              ipCidrs: [],
              dependencyServiceIds: [],
              sharedCdnNoteZh: "独立于 Amazon 购物与 AWS 云服务。"
            },
            {
              id: "spotify_core",
              groupId: "group_media_streaming",
              titleZh: "Spotify 网站",
              subtitleZh: "网页播放器、音频流与封面（spotify.com / scdn.co / spotifycdn.com / spoti.fi）",
              iconKey: "app_generic",
              accessForm: "web_or_shared_container",
              domains: ["audio-ak-spotify-com.akamaized.net"],
              domainSuffixes: ["byspotify.com", "pscdn.co", "scdn.co", "spoti.fi", "spotify.com", "spotifycdn.com", "spotifycdn.net"],
              ipCidrs: [],
              dependencyServiceIds: [],
              sharedCdnNoteZh: "仅精确匹配 Spotify 音频主域与专用加速主机，不扩大到通用 Akamai CDN。"
            },
            {
              id: "disney_plus_core",
              groupId: "group_media_streaming",
              titleZh: "Disney+ 网站",
              subtitleZh: "主站、登录鉴权与流媒体分发（disneyplus.com / bamgrid.com / dssott.com）",
              iconKey: "app_generic",
              accessForm: "web_or_shared_container",
              domains: [],
              domainSuffixes: ["bamgrid.com", "disney-plus.net", "disneyplus.com", "disneystreaming.com", "dssott.com", "hotstar.com", "starott.com"],
              ipCidrs: [],
              dependencyServiceIds: [],
              sharedCdnNoteZh: "可用地区片库取决于所选 VPN 节点出口地区。"
            },
            {
              id: "prime_video_core",
              groupId: "group_media_streaming",
              titleZh: "Prime Video 网站",
              subtitleZh: "亚马逊流媒体主站与视频分发（primevideo.com / aiv-cdn.net / pv-cdn.net）",
              iconKey: "app_generic",
              accessForm: "web_or_shared_container",
              domains: [],
              domainSuffixes: ["aiv-cdn.net", "aiv-delivery.net", "amazonvideo.com", "primevideo.com", "pv-cdn.net"],
              ipCidrs: [],
              dependencyServiceIds: [],
              sharedCdnNoteZh: "独立于 Amazon 电商主站与 AWS；若网页登录跳转 amazon.com，可按需同时启用 Amazon 网站。"
            },
            {
              id: "apple_music_core",
              groupId: "group_media_streaming",
              titleZh: "Apple Music 网站",
              subtitleZh: "网页播放器、音频流与曲库接口（music.apple.com / streamingaudio.itunes.apple.com）",
              iconKey: "app_generic",
              accessForm: "web_or_shared_container",
              domains: ["aod.itunes.apple.com", "audio-ssl.itunes.apple.com", "audio.itunes.apple.com", "is1-ssl.mzstatic.com", "is2-ssl.mzstatic.com", "is3-ssl.mzstatic.com", "is4-ssl.mzstatic.com", "is5-ssl.mzstatic.com", "mvod.itunes.apple.com", "streamingaudio.itunes.apple.com"],
              domainSuffixes: ["music.apple.com"],
              ipCidrs: [],
              dependencyServiceIds: [],
              sharedCdnNoteZh: "严格限定在 Apple Music 专属主机名，不扩大到整个 apple.com 或 iCloud 域名。"
            },
          ]
        },
        {
          id: "group_ai_services",
          titleZh: "海外 AI 工具（Claude / Grok / Copilot / Perplexity）",
          subtitleZh: "独立 AI 网页与对话接口规则（ChatGPT 与 Gemini 见各自专属服务组）",
          iconKey: "svc_openai",
          category: "ai_services",
          requiresSharedContainerNotice: true,
          sharedContainerNoticeZh: "仅影响浏览器里的对应 AI 网站；各 AI 厂商严格隔离，互不串扰。",
          services: [
            {
              id: "claude_core",
              groupId: "group_ai_services",
              titleZh: "Claude 网站",
              subtitleZh: "Anthropic Claude 对话主站、附件与开发者接口（claude.ai / anthropic.com）",
              iconKey: "app_generic",
              accessForm: "web_or_shared_container",
              domains: [],
              domainSuffixes: ["anthropic.com", "clau.de", "claude.ai", "claude.com", "claudeusercontent.com"],
              ipCidrs: [],
              dependencyServiceIds: [],
              sharedCdnNoteZh: "仅覆盖 Claude / Anthropic 官方域名。"
            },
            {
              id: "grok_core",
              groupId: "group_ai_services",
              titleZh: "Grok (xAI) 网站",
              subtitleZh: "Grok 独立网页与 xAI 接口（grok.com / x.ai）",
              iconKey: "app_generic",
              accessForm: "web_or_shared_container",
              domains: [],
              domainSuffixes: ["grok.com", "x.ai"],
              ipCidrs: [],
              dependencyServiceIds: [],
              sharedCdnNoteZh: "独立于 X (x.com)；若通过 X 账号登录或站内使用 Grok，可一并启用 X (Twitter) 网站。"
            },
            {
              id: "copilot_core",
              groupId: "group_ai_services",
              titleZh: "Microsoft Copilot 网站",
              subtitleZh: "Copilot 网页对话与 GitHub Copilot 接口（copilot.microsoft.com / githubcopilot.com）",
              iconKey: "app_generic",
              accessForm: "web_or_shared_container",
              domains: ["edgeservices.bing.com", "sydney.bing.com"],
              domainSuffixes: ["copilot.cloud.microsoft", "copilot.github.com", "copilot.microsoft.com", "githubcopilot.com"],
              ipCidrs: [],
              dependencyServiceIds: [],
              sharedCdnNoteZh: "仅限定 Copilot 专属子域，不扩大到整个 microsoft.com 或普通必应搜索。"
            },
            {
              id: "perplexity_core",
              groupId: "group_ai_services",
              titleZh: "Perplexity 网站",
              subtitleZh: "Perplexity AI 网页搜索与短链（perplexity.ai / pplx.ai）",
              iconKey: "app_generic",
              accessForm: "web_or_shared_container",
              domains: ["pplx-res.cloudinary.com"],
              domainSuffixes: ["perplexity.ai", "pplx.ai"],
              ipCidrs: [],
              dependencyServiceIds: [],
              sharedCdnNoteZh: "仅精确覆盖 Perplexity 官方域名与专用图片主机，不扩大到通用 Cloudinary CDN。"
            },
          ]
        },
        {
          id: "group_work_dev",
          titleZh: "海外办公、云盘与开发",
          subtitleZh: "Outlook、Teams、Slack、Zoom、Notion、Dropbox、OneDrive、GitHub、GitLab",
          iconKey: "svc_smart",
          category: "work_dev",
          requiresSharedContainerNotice: true,
          sharedContainerNoticeZh: "仅覆盖对应办公、云盘与代码托管网站域名，不扩大到整家微软或通用云平台。",
          services: [
            {
              id: "outlook_core",
              groupId: "group_work_dev",
              titleZh: "Outlook 邮箱网站",
              subtitleZh: "Outlook / Hotmail 网页邮箱与附件（outlook.com / outlook.live.com / hotmail.com）",
              iconKey: "app_generic",
              accessForm: "web_or_shared_container",
              domains: ["attachments.office.net", "res.cdn.office.net", "smtp.office365.com"],
              domainSuffixes: ["hotmail.com", "outlook.com", "outlook.live.com", "outlook.office.com", "outlook.office365.com"],
              ipCidrs: [],
              dependencyServiceIds: [],
              sharedCdnNoteZh: "严格限定在 Outlook / Hotmail 邮箱域名，不扩大到整个 microsoft.com 或 OneDrive。"
            },
            {
              id: "teams_core",
              groupId: "group_work_dev",
              titleZh: "Microsoft Teams 网站",
              subtitleZh: "Teams 网页协作与会议域名（teams.microsoft.com / teams.live.com / teams.cloud.microsoft）",
              iconKey: "app_generic",
              accessForm: "web_or_shared_container",
              domains: ["statics.teams.cdn.office.net"],
              domainSuffixes: ["lync.com", "skype.com", "teams.cdn.office.net", "teams.cloud.microsoft", "teams.live.com", "teams.microsoft.com"],
              ipCidrs: [],
              dependencyServiceIds: [],
              sharedCdnNoteZh: "仅限定 Teams / Skype 会议相关域名，不扩大到整家微软。"
            },
            {
              id: "slack_core",
              groupId: "group_work_dev",
              titleZh: "Slack 网站",
              subtitleZh: "工作区主站、实时消息与文件资源（slack.com / slack-edge.com / slack-files.com）",
              iconKey: "app_generic",
              accessForm: "web_or_shared_container",
              domains: [],
              domainSuffixes: ["slack-core.com", "slack-edge.com", "slack-files.com", "slack-imgs.com", "slack-msgs.com", "slack-redir.net", "slack.com", "slackb.com"],
              ipCidrs: [],
              dependencyServiceIds: [],
              sharedCdnNoteZh: "仅覆盖 Slack 官方工作区与附件域名。"
            },
            {
              id: "zoom_core",
              groupId: "group_work_dev",
              titleZh: "Zoom 会议网站",
              subtitleZh: "Zoom 网页会议与静态资源（zoom.us / zoom.com / zoomcdn.com）",
              iconKey: "app_generic",
              accessForm: "web_or_shared_container",
              domains: [],
              domainSuffixes: ["zoom.com", "zoom.us", "zoomcdn.com", "zoomgov.com"],
              ipCidrs: [],
              dependencyServiceIds: [],
              sharedCdnNoteZh: "音视频会议流畅度依赖所选节点的 UDP 与低延迟支持。"
            },
            {
              id: "notion_core",
              groupId: "group_work_dev",
              titleZh: "Notion 网站",
              subtitleZh: "Notion 网页笔记、站点与静态资源（notion.so / notion.site / notion.com）",
              iconKey: "app_generic",
              accessForm: "web_or_shared_container",
              domains: [],
              domainSuffixes: ["notion-static.com", "notion.com", "notion.new", "notion.site", "notion.so"],
              ipCidrs: [],
              dependencyServiceIds: [],
              sharedCdnNoteZh: "仅覆盖 Notion 官方域名。"
            },
            {
              id: "dropbox_core",
              groupId: "group_work_dev",
              titleZh: "Dropbox 云盘网站",
              subtitleZh: "网页云盘、下载内容与短链（dropbox.com / dropboxusercontent.com / db.tt）",
              iconKey: "app_generic",
              accessForm: "web_or_shared_container",
              domains: [],
              domainSuffixes: ["db.tt", "dropbox.com", "dropboxapi.com", "dropboxbusiness.com", "dropboxstatic.com", "dropboxusercontent.com"],
              ipCidrs: [],
              dependencyServiceIds: [],
              sharedCdnNoteZh: "仅覆盖 Dropbox 相关域名。"
            },
            {
              id: "onedrive_core",
              groupId: "group_work_dev",
              titleZh: "OneDrive 云盘网站",
              subtitleZh: "OneDrive / SharePoint 网页与短链（onedrive.com / onedrive.live.com / 1drv.ms）",
              iconKey: "app_generic",
              accessForm: "web_or_shared_container",
              domains: ["my.microsoftpersonalcontent.com", "storage.live.com"],
              domainSuffixes: ["1drv.com", "1drv.ms", "onedrive.com", "onedrive.live.com", "sharepoint.com", "sharepointonline.com"],
              ipCidrs: [],
              dependencyServiceIds: [],
              sharedCdnNoteZh: "独立于 Outlook 与 Teams，不扩大到整个 microsoft.com。"
            },
            {
              id: "github_core",
              groupId: "group_work_dev",
              titleZh: "GitHub 开发与代码托管",
              subtitleZh: "主站、Raw 内容、静态资源与容器镜像（github.com / githubusercontent.com / ghcr.io）",
              iconKey: "svc_smart",
              accessForm: "web_or_shared_container",
              domains: [],
              domainSuffixes: ["ghcr.io", "github.blog", "github.com", "github.dev", "github.io", "githubassets.com", "githubusercontent.com"],
              ipCidrs: [],
              dependencyServiceIds: [],
              sharedCdnNoteZh: "仅覆盖 GitHub 相关域名，不影响国内代码托管平台。"
            },
            {
              id: "gitlab_core",
              groupId: "group_work_dev",
              titleZh: "GitLab 开发网站",
              subtitleZh: "GitLab 官方托管、Pages 与静态资源（gitlab.com / gitlab.io / gitlab-static.net）",
              iconKey: "app_generic",
              accessForm: "web_or_shared_container",
              domains: [],
              domainSuffixes: ["gitlab-static.net", "gitlab.com", "gitlab.io", "gitlab.net"],
              ipCidrs: [],
              dependencyServiceIds: [],
              sharedCdnNoteZh: "仅覆盖官方 gitlab.com 托管服务，不影响自建私网实例。"
            },
          ]
        },
        {
          id: "group_commerce_knowledge",
          titleZh: "海外游戏、购物与百科",
          subtitleZh: "Steam、Amazon、eBay、Wikipedia 维基百科",
          iconKey: "svc_smart",
          category: "commerce_knowledge",
          requiresSharedContainerNotice: true,
          sharedContainerNoticeZh: "仅覆盖对应网站主域与图片资源，不波及通用 AWS / CDN 或国内电商站点。",
          services: [
            {
              id: "steam_core",
              groupId: "group_commerce_knowledge",
              titleZh: "Steam 商店与社区网站",
              subtitleZh: "商店、社区、登录与图片资源（steampowered.com / steamcommunity.com / steamstatic.com）",
              iconKey: "app_generic",
              accessForm: "web_or_shared_container",
              domains: [],
              domainSuffixes: ["s.team", "steam-chat.com", "steamcommunity.com", "steamdb.info", "steamgames.com", "steampowered.com", "steamstatic.com", "steamusercontent.com"],
              ipCidrs: [],
              dependencyServiceIds: [],
              sharedCdnNoteZh: "聚焦 Steam 商店、社区与登录；不包含游戏大文件下载域（steamcontent.com），避免意外消耗节点流量。"
            },
            {
              id: "amazon_core",
              groupId: "group_commerce_knowledge",
              titleZh: "Amazon 亚马逊网站",
              subtitleZh: "欧美日新亚马逊商城、短链与商品图片（amazon.com / amazon.co.jp / amzn.to）",
              iconKey: "app_generic",
              accessForm: "web_or_shared_container",
              domains: [],
              domainSuffixes: ["amazon.ca", "amazon.co.jp", "amazon.co.uk", "amazon.com", "amazon.com.au", "amazon.de", "amazon.fr", "amazon.sg", "amzn.eu", "amzn.to", "images-amazon.com", "media-amazon.com", "ssl-images-amazon.com"],
              ipCidrs: [],
              dependencyServiceIds: [],
              sharedCdnNoteZh: "仅覆盖亚马逊海外商城及商品图床；绝不包含通用 AWS（amazonaws.com），且与 Prime Video / Twitch 独立隔离。"
            },
            {
              id: "ebay_core",
              groupId: "group_commerce_knowledge",
              titleZh: "eBay 网站",
              subtitleZh: "海外 eBay 商城与商品图片（ebay.com / ebayimg.com / ebaystatic.com）",
              iconKey: "app_generic",
              accessForm: "web_or_shared_container",
              domains: [],
              domainSuffixes: ["ebay.ca", "ebay.co.uk", "ebay.com", "ebay.com.au", "ebay.de", "ebay.jp", "ebaydesc.com", "ebayimg.com", "ebayrtm.com", "ebaystatic.com"],
              ipCidrs: [],
              dependencyServiceIds: [],
              sharedCdnNoteZh: "仅覆盖 eBay 官方商城与图片静态域。"
            },
            {
              id: "wikipedia_core",
              groupId: "group_commerce_knowledge",
              titleZh: "Wikipedia 维基百科",
              subtitleZh: "维基百科、Wikimedia 图库与姊妹百科（wikipedia.org / wikimedia.org / wikidata.org）",
              iconKey: "app_generic",
              accessForm: "web_or_shared_container",
              domains: [],
              domainSuffixes: ["mediawiki.org", "w.wiki", "wikibooks.org", "wikidata.org", "wikimedia.org", "wikinews.org", "wikipedia.org", "wikiquote.org", "wikisource.org", "wikiversity.org", "wikivoyage.org", "wiktionary.org", "wmflabs.org"],
              ipCidrs: [],
              dependencyServiceIds: [],
              sharedCdnNoteZh: "同时覆盖多语言维基百科正文与 upload.wikimedia.org 图片资源。"
            },
          ]
        },
      ]
    };
  }
  // END_GENERATED_BUILTIN_SERVICE_GROUPS

  public static createDefaultSmartRoutingSelection(): SmartRoutingSelection {
    return {
      routingPolicy: 'overseas_proxy',
      enabledServiceIds: [],
      userDirectDomains: [],
      userProxyDomains: [],
      enableIpv6Rules: true
    };
  }

  public static getAllServiceIdsInGroup(doc: ServiceGroupsDocument, groupId: string): Array<string> {
    const out: Array<string> = [];
    for (let i = 0; i < doc.groups.length; i++) {
      if (doc.groups[i].id === groupId) {
        const svcs = doc.groups[i].services;
        for (let j = 0; j < svcs.length; j++) {
          out.push(svcs[j].id);
        }
        break;
      }
    }
    return out;
  }

  public static getPresetCategoryServiceIds(category: string): Array<string> {
    if (category === 'ai_tools') {
      return ['openai_chatgpt_web', 'openai_api_core', 'openai_assets_voice', 'google_gemini'];
    }
    if (category === 'google_suite') {
      return [
        'google_gemini', 'google_search', 'google_gmail', 'google_youtube',
        'google_maps', 'google_photos', 'google_drive', 'google_workspace_docs',
        'google_calendar', 'google_translate', 'google_meet', 'google_account_assets'
      ];
    }
    if (category === 'mail') {
      return ['google_gmail'];
    }
    if (category === 'maps') {
      return ['google_maps'];
    }
    if (category === 'video') {
      return ['google_youtube', 'google_photos'];
    }
    return [];
  }

  // A rule-pack rollback can remove a service without removing the saved selection. The preview
  // resolver is permissive for editing, but a runtime document must not silently lose a service.
  public static coversRequestedServices(doc: ServiceGroupsDocument, selection: SmartRoutingSelection): boolean {
    const bindings: Array<ServiceOutboundAssignment> = selection.serviceOutboundAssignments ?? [];
    const requested: Set<string> = new Set<string>(selection.enabledServiceIds);
    for (let i = 0; i < bindings.length; i++) {
      const binding: ServiceOutboundAssignment = bindings[i];
      if (typeof binding.profileId !== 'string' || binding.profileId.trim().length === 0) {
        return false;
      }
      requested.add(binding.serviceId);
    }
    if (requested.size === 0) {
      return true;
    }
    const byId: Map<string, ServiceRuleItem> = new Map<string, ServiceRuleItem>();
    for (let g = 0; g < doc.groups.length; g++) {
      const items: Array<ServiceRuleItem> = doc.groups[g].services;
      for (let j = 0; j < items.length; j++) {
        byId.set(items[j].id, items[j]);
      }
    }
    const hasRules = (item: ServiceRuleItem): boolean =>
      item.domains.length + item.domainSuffixes.length + item.ipCidrs.length > 0;
    const ids: Array<string> = Array.from(requested);
    for (let i = 0; i < ids.length; i++) {
      const item: ServiceRuleItem | undefined = byId.get(ids[i]);
      if (item === undefined || !hasRules(item)) {
        return false;
      }
      // Match the one level of dependencies expanded by resolveSelectedServices.
      const deps: Array<string> = item.dependencyServiceIds ?? [];
      for (let j = 0; j < deps.length; j++) {
        const dep: ServiceRuleItem | undefined = byId.get(deps[j]);
        if (dep === undefined || !hasRules(dep)) {
          return false;
        }
      }
    }
    return true;
  }

  public static resolveSelectedServices(
    doc: ServiceGroupsDocument,
    explicitServiceIds: Array<string>
  ): ServiceSelectionResolution {
    const itemById: Map<string, ServiceRuleItem> = new Map<string, ServiceRuleItem>();
    const groupById: Map<string, ServiceGroupDefinition> = new Map<string, ServiceGroupDefinition>();
    for (let i = 0; i < doc.groups.length; i++) {
      const grp = doc.groups[i];
      groupById.set(grp.id, grp);
      for (let j = 0; j < grp.services.length; j++) {
        itemById.set(grp.services[j].id, grp.services[j]);
      }
    }

    const explicit: Array<string> = [];
    const effectiveSet: Set<string> = new Set<string>();
    const autoDepSet: Set<string> = new Set<string>();

    for (let i = 0; i < explicitServiceIds.length; i++) {
      const id: string = explicitServiceIds[i].trim();
      if (itemById.has(id) && explicit.indexOf(id) < 0) {
        explicit.push(id);
        effectiveSet.add(id);
      }
    }

    // Expand one level of required dependencies (e.g. google_account_assets / openai_assets_voice)
    for (let i = 0; i < explicit.length; i++) {
      const svc: ServiceRuleItem | undefined = itemById.get(explicit[i]);
      if (svc === undefined) {
        continue;
      }
      const dependencies: Array<string> = svc.dependencyServiceIds ?? [];
      for (let k = 0; k < dependencies.length; k++) {
        const depId: string = dependencies[k];
        if (itemById.has(depId) && !effectiveSet.has(depId)) {
          effectiveSet.add(depId);
          autoDepSet.add(depId);
        }
      }
    }

    const domains: Array<string> = [];
    const suffixes: Array<string> = [];
    const cidrs: Array<string> = [];
    const warnings: Array<string> = [];
    const cdnNotes: Array<string> = [];
    const seenGroups: Set<string> = new Set<string>();

    const effectiveList: Array<string> = Array.from(effectiveSet);
    effectiveList.sort((a: string, b: string) => (a < b ? -1 : (a > b ? 1 : 0)));

    for (let i = 0; i < effectiveList.length; i++) {
      const svc: ServiceRuleItem | undefined = itemById.get(effectiveList[i]);
      if (svc === undefined) {
        continue;
      }
      for (let d = 0; d < svc.domains.length; d++) {
        domains.push(svc.domains[d]);
      }
      for (let s = 0; s < svc.domainSuffixes.length; s++) {
        suffixes.push(svc.domainSuffixes[s]);
      }
      for (let c = 0; c < svc.ipCidrs.length; c++) {
        cidrs.push(svc.ipCidrs[c]);
      }
      if (svc.sharedCdnNoteZh.length > 0 && cdnNotes.indexOf(svc.sharedCdnNoteZh) < 0) {
        cdnNotes.push(svc.sharedCdnNoteZh);
      }
      if (!seenGroups.has(svc.groupId)) {
        seenGroups.add(svc.groupId);
        const grp: ServiceGroupDefinition | undefined = groupById.get(svc.groupId);
        if (grp !== undefined && grp.requiresSharedContainerNotice && grp.sharedContainerNoticeZh.length > 0) {
          warnings.push(grp.sharedContainerNoticeZh);
        }
      }
    }

    return {
      explicitIds: explicit,
      effectiveIds: effectiveList,
      autoIncludedDependencyIds: Array.from(autoDepSet),
      domains: SplitScopeFingerprint.normalizeSortedUnique(domains, true),
      domainSuffixes: SplitScopeFingerprint.normalizeSortedUnique(suffixes, true),
      ipCidrs: SplitScopeFingerprint.normalizeSortedUnique(cidrs, false),
      sharedContainerWarnings: warnings,
      sharedCdnNotes: cdnNotes
    };
  }

  public static isValidDomainRule(raw: string): boolean {
    const cleaned: string = raw.trim().toLowerCase().replace(/^\.+/, '').replace(/\.+$/, '');
    if (cleaned.length === 0 || cleaned.length > 253) {
      return false;
    }
    return /^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?(?:\.[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?)*$/.test(cleaned);
  }

  public static matchesDomainOrSuffix(host: string, exactDomains: Array<string>, suffixes: Array<string>): boolean {
    const h: string = host.trim().toLowerCase().replace(/\.+$/, '');
    if (h.length === 0) {
      return false;
    }
    if (exactDomains.indexOf(h) >= 0) {
      return true;
    }
    for (let i = 0; i < suffixes.length; i++) {
      const suf: string = suffixes[i].toLowerCase().replace(/^\.+/, '').replace(/\.+$/, '');
      if (suf.length === 0) {
        continue;
      }
      if (h === suf || h.endsWith(`.${suf}`)) {
        return true;
      }
    }
    return false;
  }

  private static parseRouteAddress(ip: string): RouteAddress {
    if (ip.indexOf(':') < 0) {
      return { v4: SmartRoutingRules.parseIpv4ToUint32(ip), v6: null };
    }
    // Only the exact 80 zero bits + ffff marker maps to IPv4. Keep NAT64
    // and IPv4-compatible addresses in the native IPv6 coverage check.
    const words: Array<number> | null = SmartRoutingRules.expandIpv6ToWords(ip);
    if (words !== null && words[0] === 0 && words[1] === 0 && words[2] === 0 &&
      words[3] === 0 && words[4] === 0 && words[5] === 0xffff) {
      return { v4: ((words[6] << 16) | words[7]) >>> 0, v6: null };
    }
    return { v4: null, v6: words };
  }

  private static formatIpv4(ip: number): string {
    return [ip >>> 24, (ip >>> 16) & 255, (ip >>> 8) & 255, ip & 255].join('.');
  }

  public static unmapIpv4Target(ip: string): string {
    if (!/^[0:]+ffff:/i.test(ip)) {
      return ip;
    }
    const v4: number | null = SmartRoutingRules.parseRouteAddress(ip).v4;
    return v4 === null ? ip : SmartRoutingRules.formatIpv4(v4);
  }

  public static isPrivateIp(target: string): boolean {
    return SmartRoutingRules.isPrivateAddress(SmartRoutingRules.parseRouteAddress(target.trim()));
  }

  private static isPrivateAddress(ip: RouteAddress): boolean {
    // Match the two cores' private and multicast exceptions. CGNAT stays public.
    if (ip.v4 !== null) {
      const a: number = ip.v4 >>> 24;
      const b: number = (ip.v4 >>> 16) & 255;
      return a === 10 || a === 127 || ip.v4 === 0 || (a === 172 && b >= 16 && b <= 31) ||
        (a === 192 && b === 168) || (a === 169 && b === 254) || (a >= 224 && a <= 239);
    }
    const words: Array<number> | null = ip.v6;
    if (words === null) {
      return false;
    }
    if ((words[0] & 0xfe00) === 0xfc00 || (words[0] & 0xffc0) === 0xfe80 || (words[0] & 0xff00) === 0xff00) {
      return true;
    }
    for (let i = 0; i < 7; i++) {
      if (words[i] !== 0) {
        return false;
      }
    }
    return words[7] <= 1;
  }

  public static parseIpv4ToUint32(ip: string): number | null {
    // Parse a literal, not a user input field. Trimming here could silently
    // accept whitespace inside a mapped IPv6 address or before a CIDR slash.
    const parts: Array<string> = ip.split('.');
    if (parts.length !== 4) {
      return null;
    }
    let val: number = 0;
    for (let i = 0; i < 4; i++) {
      if (!/^(0|[1-9][0-9]{0,2})$/.test(parts[i])) {
        return null;
      }
      const n: number = Number(parts[i]);
      if (n < 0 || n > 255) {
        return null;
      }
      val = ((val << 8) | n) >>> 0;
    }
    return val;
  }

  public static expandIpv6ToWords(ip: string): Array<number> | null {
    let cleaned: string = ip.toLowerCase();
    const lastColon: number = cleaned.lastIndexOf(':');
    if (lastColon < 0) {
      return null;
    }
    if (cleaned.indexOf('.') >= 0) {
      const ipv4: number | null = SmartRoutingRules.parseIpv4ToUint32(cleaned.substring(lastColon + 1));
      if (ipv4 === null) {
        return null;
      }
      cleaned = cleaned.substring(0, lastColon + 1) + (ipv4 >>> 16).toString(16) + ':' + (ipv4 & 0xffff).toString(16);
    }
    const halves: Array<string> = cleaned.split('::');
    if (halves.length > 2) {
      return null;
    }
    const left: Array<string> = halves[0].length > 0 ? halves[0].split(':') : [];
    const right: Array<string> = halves.length === 2 && halves[1].length > 0 ? halves[1].split(':') : [];
    if (halves.length === 1 && left.length !== 8) {
      return null;
    }
    const missing: number = 8 - left.length - right.length;
    if (missing < 0 || (halves.length === 2 && missing === 0)) {
      return null;
    }
    const words: Array<number> = [];
    for (let i = 0; i < left.length; i++) {
      if (!/^[0-9a-f]{1,4}$/.test(left[i])) {
        return null;
      }
      words.push(parseInt(left[i], 16));
    }
    for (let m = 0; m < missing; m++) {
      words.push(0);
    }
    for (let j = 0; j < right.length; j++) {
      if (!/^[0-9a-f]{1,4}$/.test(right[j])) {
        return null;
      }
      words.push(parseInt(right[j], 16));
    }
    return words.length === 8 ? words : null;
  }

  // Only a prefix that includes all 96 marker bits can become an IPv4
  // network. Convert it BEFORE ordering service rules and emitting buckets.
  private static unmapCidr(raw: string): string {
    if (!/^[0:]+ffff:/i.test(raw)) {
      return raw;
    }
    const slash: number = raw.indexOf('/');
    const prefix: string = slash < 0 ? '128' : raw.substring(slash + 1);
    if (!/^[1-9][0-9]{1,2}$/.test(prefix)) {
      return raw;
    }
    const bits: number = Number(prefix) - 96;
    if (bits < 0 || bits > 32) {
      return raw;
    }
    const ip: string = slash < 0 ? raw : raw.substring(0, slash);
    const v4: number | null = SmartRoutingRules.parseRouteAddress(ip).v4;
    if (v4 === null) {
      return raw;
    }
    const mask: number = bits === 0 ? 0 : 0xffffffff << (32 - bits);
    return SmartRoutingRules.formatIpv4((v4 & mask) >>> 0) + '/' + bits.toString();
  }

  public static matchesCidr(ip: string, cidr: string): boolean {
    return SmartRoutingRules.matchesParsedCidr(SmartRoutingRules.parseRouteAddress(ip.trim()), cidr);
  }

  private static matchesParsedCidr(ip: RouteAddress, raw: string): boolean {
    const clean: string = raw.trim();
    const cidr: string = clean.indexOf(':') < 0 ? clean : SmartRoutingRules.unmapCidr(clean);
    const v6: boolean = cidr.indexOf(':') >= 0;
    if (v6 ? ip.v6 === null : ip.v4 === null) {
      return false;
    }
    const slash: number = cidr.indexOf('/');
    const netPart: string = slash < 0 ? cidr : cidr.substring(0, slash);
    const rawPrefix: string = slash < 0 ? (v6 ? '128' : '32') : cidr.substring(slash + 1);
    if (!/^(0|[1-9][0-9]{0,2})$/.test(rawPrefix)) {
      return false;
    }
    const prefixLen: number = Number(rawPrefix);
    const ipV4: number | null = ip.v4;
    const ipV6: Array<number> | null = ip.v6;
    if (ipV4 !== null) {
      const netV4: number | null = SmartRoutingRules.parseIpv4ToUint32(netPart);
      if (netV4 === null || prefixLen > 32) {
        return false;
      }
      if (prefixLen === 0) {
        return true;
      }
      const mask: number = (0xffffffff << (32 - prefixLen)) >>> 0;
      return ((ipV4 & mask) >>> 0) === ((netV4 & mask) >>> 0);
    }

    const netV6: Array<number> | null = SmartRoutingRules.expandIpv6ToWords(netPart);
    if (ipV6 !== null && netV6 !== null && prefixLen <= 128) {
      let rem: number = prefixLen;
      for (let i = 0; i < 8; i++) {
        if (rem <= 0) {
          return true;
        }
        const bits: number = rem >= 16 ? 16 : rem;
        const mask: number = (0xffff << (16 - bits)) & 0xffff;
        if ((ipV6[i] & mask) !== (netV6[i] & mask)) {
          return false;
        }
        rem -= bits;
      }
      return true;
    }
    return false;
  }

  public static matchesAnyCidr(ip: string, cidrs: Array<string>): boolean {
    // A preview can scan thousands of mixed-family rules. Parse this address
    // only once per scan without retaining it across requests.
    return SmartRoutingRules.matchesParsedAny(SmartRoutingRules.parseRouteAddress(ip.trim()), cidrs);
  }

  private static matchesParsedAny(ip: RouteAddress, cidrs: Array<string>): boolean {
    for (let i = 0; i < cidrs.length; i++) {
      if (SmartRoutingRules.matchesParsedCidr(ip, cidrs[i])) {
        return true;
      }
    }
    return false;
  }

  public static buildSafeNodeSuffix(profileId: string): string {
    const cleaned: string = profileId.trim().replace(/[^a-zA-Z0-9_]/g, '_').toLowerCase();
    let h: number = 0x811c9dc5;
    for (let i = 0; i < profileId.length; i++) {
      h ^= profileId.charCodeAt(i);
      h = Math.imul(h, 0x01000193) >>> 0;
    }
    const shortClean: string = cleaned.length > 18 ? cleaned.substring(0, 18) : (cleaned.length > 0 ? cleaned : 'node');
    return `${shortClean}_${h.toString(16).padStart(8, '0')}`;
  }

  public static buildOutboundTagForProfile(profileId: string): string {
    return `proxy_node_${SmartRoutingRules.buildSafeNodeSuffix(profileId)}`;
  }

  public static buildDnsTagForProfile(profileId: string): string {
    return `dns-remote-${SmartRoutingRules.buildSafeNodeSuffix(profileId)}`;
  }

  public static findServiceItemById(doc: ServiceGroupsDocument, serviceId: string): ServiceRuleItem | null {
    for (let g = 0; g < doc.groups.length; g++) {
      const grp: ServiceGroupDefinition = doc.groups[g];
      for (let s = 0; s < grp.services.length; s++) {
        if (grp.services[s].id === serviceId) {
          return grp.services[s];
        }
      }
    }
    return null;
  }

  /**
   * Evaluates a target domain or IPv4/IPv6 address using the exact priority order compiled into sing-box:
   *  1. User direct exception -> direct (dns-direct)
   *  2. User proxy exception  -> proxy  (dns-remote)
   *  3. LAN / Private IPv4+IPv6 & .local -> direct (dns-direct)
   *  4A. Per-service dedicated node assignments (e.g. LinkedIn -> US node, Google Photos -> SG node)
   *  4B. Designated enabled overseas services -> proxy (dns-remote)
   *  5. Domestic CN domains & CN IPv4/IPv6 (in designated_only or overseas_proxy) -> direct (dns-direct)
   *  6. Unmatched fallback:
   *     - designated_only: direct (dns-direct)
   *     - overseas_proxy:  proxy  (dns-remote)
   *     - global_proxy:    proxy  (dns-remote)
   */
  /**
   * Canonical deterministic ordering for per-service outbound assignments.
   * Shared by SmartRoutingRules.evaluateTarget (preview) and ProfileConfigManager.buildSingBoxConfig
   * (route + DNS rules) so shared CDN hosts like static.xx.fbcdn.net resolve to the EXACT same
   * node in preview, sing-box routing, and sing-box DNS regardless of which node is currently
   * selected as primary.
   */
  public static orderServiceOutboundAssignments(
    assignments: Array<ServiceOutboundAssignment>
  ): Array<ServiceOutboundAssignment> {
    const dedupByService: Map<string, ServiceOutboundAssignment> = new Map<string, ServiceOutboundAssignment>();
    for (let i = 0; i < assignments.length; i++) {
      const asg: ServiceOutboundAssignment = assignments[i];
      const sid: string = asg.serviceId.trim();
      const pid: string = asg.profileId.trim();
      if (sid.length === 0 || pid.length === 0 || dedupByService.has(sid)) {
        continue;
      }
      dedupByService.set(sid, {
        serviceId: sid,
        profileId: pid,
        profileName: asg.profileName,
        outboundTag: asg.outboundTag,
        dnsServerTag: asg.dnsServerTag
      });
    }
    const ordered: Array<ServiceOutboundAssignment> = [];
    dedupByService.forEach((v: ServiceOutboundAssignment) => {
      ordered.push(v);
    });
    ordered.sort((a: ServiceOutboundAssignment, b: ServiceOutboundAssignment): number => {
      if (a.serviceId < b.serviceId) {
        return -1;
      }
      if (a.serviceId > b.serviceId) {
        return 1;
      }
      return 0;
    });
    return ordered;
  }

  public static countDomainLabels(raw: string): number {
    const cleaned: string = raw.trim().toLowerCase().replace(/^\.+/, '').replace(/\.+$/, '');
    if (cleaned.length === 0) {
      return 0;
    }
    return cleaned.split('.').length;
  }

  public static extractCidrPrefixLength(raw: string): number {
    const cidr: string = SmartRoutingRules.unmapCidr(raw);
    const slash: number = cidr.indexOf('/');
    if (slash < 0) {
      return cidr.indexOf(':') >= 0 ? 128 : 32;
    }
    const n: number = Number(cidr.substring(slash + 1));
    return Number.isInteger(n) && n >= 0 ? n : 0;
  }

  public static sortDomainsBySpecificity(items: Array<string>): Array<string> {
    const unique: Array<string> = SplitScopeFingerprint.normalizeSortedUnique(items, true);
    unique.sort((a: string, b: string): number => {
      const la: number = SmartRoutingRules.countDomainLabels(a);
      const lb: number = SmartRoutingRules.countDomainLabels(b);
      if (la !== lb) {
        return lb - la;
      }
      if (a.length !== b.length) {
        return b.length - a.length;
      }
      return a < b ? -1 : (a > b ? 1 : 0);
    });
    return unique;
  }

  private static compareCompiledRules(a: CompiledServiceMatchRule, b: CompiledServiceMatchRule): number {
    const rankOf = (k: CompiledRuleMatchKind): number => {
      if (k === 'domain') {
        return 0;
      }
      if (k === 'domain_suffix') {
        return 1;
      }
      return 2;
    };
    const ra: number = rankOf(a.kind);
    const rb: number = rankOf(b.kind);
    if (ra !== rb) {
      return ra - rb;
    }
    if (a.kind !== 'ip_cidr') {
      if (a.labelCount !== b.labelCount) {
        return b.labelCount - a.labelCount;
      }
      if (a.pattern.length !== b.pattern.length) {
        return b.pattern.length - a.pattern.length;
      }
    } else if (a.cidrPrefixLen !== b.cidrPrefixLen) {
      // CIDR text length depends on compression and host bits, not specificity.
      return b.cidrPrefixLen - a.cidrPrefixLen;
    }
    // Equal specificity: explicit per-service pin beats unpinned default proxy rule.
    if (a.isPinnedAssignment !== b.isPinnedAssignment) {
      return a.isPinnedAssignment ? -1 : 1;
    }
    // Equal specificity & pin state: canonical serviceId ASC (e.g. facebook_core before messenger_core for shared CDN).
    if (a.serviceId !== b.serviceId) {
      return a.serviceId < b.serviceId ? -1 : 1;
    }
    return a.pattern < b.pattern ? -1 : (a.pattern > b.pattern ? 1 : 0);
  }

  private static buildContiguousBuckets(rules: Array<CompiledServiceMatchRule>): Array<CompiledServiceRuleBucket> {
    const buckets: Array<CompiledServiceRuleBucket> = [];
    for (let i = 0; i < rules.length; i++) {
      const r: CompiledServiceMatchRule = rules[i];
      const lastIdx: number = buckets.length - 1;
      if (
        lastIdx >= 0 &&
        buckets[lastIdx].kind === r.kind &&
        buckets[lastIdx].outboundTag === r.outboundTag &&
        buckets[lastIdx].dnsServerTag === r.dnsServerTag
      ) {
        buckets[lastIdx].patterns.push(r.pattern);
      } else {
        buckets.push({
          kind: r.kind,
          outboundTag: r.outboundTag,
          dnsServerTag: r.dnsServerTag,
          patterns: [r.pattern]
        });
      }
    }
    return buckets;
  }

  /**
   * Compiles ALL active Priority 4 service rules (both pinned dedicated nodes and remaining enabled
   * primary-proxy services) into one unified, specificity-sorted order:
   *   1. Exact domain (`domain`) ALWAYS precedes suffix (`domain_suffix`) within the same tier.
   *   2. Suffixes are ordered by label count DESC, then length DESC — so `translate.google.com`,
   *      `photos.google.com`, and `translate.googleapis.com` ALWAYS match before `google.com` / `googleapis.com`.
   *   3. Identical specificity breaks ties by pinned-first, then canonical `serviceId` ASC.
   *   4. Outbound grouping merges ONLY contiguous runs with identical (kind, outboundTag, dnsServerTag)
   *      so rule-set merging can NEVER invert precedence across preview, sing-box route, and sing-box DNS.
   */
  public static compileServiceRulePlan(
    serviceDoc: ServiceGroupsDocument,
    enabledServiceIds: Array<string>,
    assignments: Array<ServiceOutboundAssignment>,
    primaryProfileId: string = '',
    resolveExtraOutbound?: (profileId: string) => ResolvedOutboundTags | null
  ): CompiledServiceRulePlan {
    const orderedAssignments: Array<ServiceOutboundAssignment> = SmartRoutingRules.orderServiceOutboundAssignments(assignments);
    const pinnedServiceIds: Set<string> = new Set<string>();
    const rawDomainRules: Array<CompiledServiceMatchRule> = [];
    const rawIpRules: Array<CompiledServiceMatchRule> = [];

    const pushServiceRules = (
      item: ServiceRuleItem,
      isPinned: boolean,
      profileId: string,
      profileName: string,
      outboundTag: string,
      dnsServerTag: string
    ): void => {
      const doms: Array<string> = SplitScopeFingerprint.normalizeSortedUnique(item.domains, true);
      for (let d = 0; d < doms.length; d++) {
        rawDomainRules.push({
          kind: 'domain',
          pattern: doms[d],
          labelCount: SmartRoutingRules.countDomainLabels(doms[d]),
          cidrPrefixLen: 0,
          isPinnedAssignment: isPinned,
          serviceId: item.id,
          serviceTitleZh: item.titleZh,
          profileId: profileId,
          profileName: profileName,
          outboundTag: outboundTag,
          dnsServerTag: dnsServerTag,
          sharedCdnNoteZh: item.sharedCdnNoteZh,
          conflictingServiceNotes: []
        });
      }
      const sufs: Array<string> = SplitScopeFingerprint.normalizeSortedUnique(item.domainSuffixes, true);
      for (let s = 0; s < sufs.length; s++) {
        rawDomainRules.push({
          kind: 'domain_suffix',
          pattern: sufs[s],
          labelCount: SmartRoutingRules.countDomainLabels(sufs[s]),
          cidrPrefixLen: 0,
          isPinnedAssignment: isPinned,
          serviceId: item.id,
          serviceTitleZh: item.titleZh,
          profileId: profileId,
          profileName: profileName,
          outboundTag: outboundTag,
          dnsServerTag: dnsServerTag,
          sharedCdnNoteZh: item.sharedCdnNoteZh,
          conflictingServiceNotes: []
        });
      }
      const cidrs: Array<string> = SplitScopeFingerprint.normalizeSortedUnique(item.ipCidrs, false);
      for (let c = 0; c < cidrs.length; c++) {
        const prefix: string = SmartRoutingRules.unmapCidr(cidrs[c]);
        rawIpRules.push({
          kind: 'ip_cidr',
          pattern: prefix,
          labelCount: 0,
          cidrPrefixLen: SmartRoutingRules.extractCidrPrefixLength(prefix),
          isPinnedAssignment: isPinned,
          serviceId: item.id,
          serviceTitleZh: item.titleZh,
          profileId: profileId,
          profileName: profileName,
          outboundTag: outboundTag,
          dnsServerTag: dnsServerTag,
          sharedCdnNoteZh: item.sharedCdnNoteZh,
          conflictingServiceNotes: []
        });
      }
    };

    let hasNonPrimary: boolean = false;
    for (let i = 0; i < orderedAssignments.length; i++) {
      const asg: ServiceOutboundAssignment = orderedAssignments[i];
      const item: ServiceRuleItem | null = SmartRoutingRules.findServiceItemById(serviceDoc, asg.serviceId);
      if (item === null) {
        continue;
      }
      let outTag: string = asg.outboundTag;
      let dnsTag: string = asg.dnsServerTag;
      if (primaryProfileId.length > 0 && asg.profileId === primaryProfileId) {
        outTag = 'proxy';
        dnsTag = 'dns-remote';
      } else if (resolveExtraOutbound !== undefined) {
        const resolvedTags: ResolvedOutboundTags | null = resolveExtraOutbound(asg.profileId);
        if (resolvedTags === null) {
          continue;
        }
        outTag = resolvedTags.outboundTag;
        dnsTag = resolvedTags.dnsServerTag;
      }
      if (outTag !== 'proxy' || dnsTag !== 'dns-remote') {
        hasNonPrimary = true;
      }
      pinnedServiceIds.add(asg.serviceId);
      pushServiceRules(item, true, asg.profileId, asg.profileName, outTag, dnsTag);
    }

    const resolvedDefault: ServiceSelectionResolution = SmartRoutingRules.resolveSelectedServices(
      serviceDoc,
      enabledServiceIds
    );
    for (let i = 0; i < resolvedDefault.effectiveIds.length; i++) {
      const sid: string = resolvedDefault.effectiveIds[i];
      if (pinnedServiceIds.has(sid)) {
        continue;
      }
      const item: ServiceRuleItem | null = SmartRoutingRules.findServiceItemById(serviceDoc, sid);
      if (item !== null) {
        pushServiceRules(item, false, '', '', 'proxy', 'dns-remote');
      }
    }

    const dedupSort = (src: Array<CompiledServiceMatchRule>): Array<CompiledServiceMatchRule> => {
      src.sort((a: CompiledServiceMatchRule, b: CompiledServiceMatchRule): number =>
        SmartRoutingRules.compareCompiledRules(a, b)
      );
      const winners: Array<CompiledServiceMatchRule> = [];
      const byKey: Map<string, CompiledServiceMatchRule> = new Map<string, CompiledServiceMatchRule>();
      for (let i = 0; i < src.length; i++) {
        const r: CompiledServiceMatchRule = src[i];
        const key: string = `${r.kind}\u0000${r.pattern}`;
        const existing: CompiledServiceMatchRule | undefined = byKey.get(key);
        if (existing === undefined) {
          byKey.set(key, r);
          winners.push(r);
        } else if (
          existing.outboundTag !== r.outboundTag ||
          (existing.profileId.length > 0 && r.profileId.length > 0 && existing.profileId !== r.profileId)
        ) {
          const note: string = r.profileName.length > 0
            ? `${r.serviceTitleZh}(${r.profileName})`
            : r.serviceTitleZh;
          if (existing.conflictingServiceNotes.indexOf(note) < 0) {
            existing.conflictingServiceNotes.push(note);
          }
        }
      }
      return winners;
    };

    const domainRules: Array<CompiledServiceMatchRule> = dedupSort(rawDomainRules);
    const ipRules: Array<CompiledServiceMatchRule> = dedupSort(rawIpRules);
    return {
      domainRules: domainRules,
      ipRules: ipRules,
      domainBuckets: SmartRoutingRules.buildContiguousBuckets(domainRules),
      ipBuckets: SmartRoutingRules.buildContiguousBuckets(ipRules),
      hasNonPrimaryOutbound: hasNonPrimary
    };
  }

  /**
   * The nodes a compiled plan's assignments really use: each distinct, non-empty node ID of a pinned rule that
   * won its name or address after priority (domainRules, then ipRules), in that order. A node whose services
   * are all shadowed by higher-priority rules does not appear; one serving several services appears once; a
   * later assignment of an already assigned service never produced a rule. The winners do not depend on which
   * node is the primary (priority looks at the pattern, the pin and the service, never at the exit).
   */
  public static winningAssignedProfileIds(plan: CompiledServiceRulePlan): Array<string> {
    const ids: Array<string> = [];
    const collect = (rules: Array<CompiledServiceMatchRule>): void => {
      for (let i = 0; i < rules.length; i++) {
        const pid: string = rules[i].profileId.trim();
        if (rules[i].isPinnedAssignment && pid.length > 0 && ids.indexOf(pid) < 0) {
          ids.push(pid);
        }
      }
    };
    collect(plan.domainRules);
    collect(plan.ipRules);
    return ids;
  }

  public static evaluateTarget(
    target: string,
    selection: SmartRoutingSelection,
    serviceDoc: ServiceGroupsDocument,
    cnFullDomains: Array<string> = [],
    cnDomainSuffixes: Array<string> = FALLBACK_CORE_CN_SUFFIXES,
    cnIpCidrs: Array<string> = FALLBACK_CORE_CN_CIDRS,
    simpleSmartScope: boolean = false
  ): RoutingEvaluationResult {
    const normTarget: string = target.trim().toLowerCase().replace(/\.+$/, '');
    if (normTarget.length === 0) {
      if (selection.routingPolicy === 'designated_only') {
        return {
          target: '',
          outbound: 'direct',
          outboundTag: 'direct',
          dnsServer: 'dns-direct',
          dnsServerTag: 'dns-direct',
          priorityLayer: 'fallback_direct',
          matchedDetail: '无域名/无目标地址：按“仅指定服务”默认策略直连',
          caveatZh: '注：无域名且无目标 IP 时无法匹配服务规则，且域名命中不能推断流量来自具体 App。'
        };
      }
      return {
        target: '',
        outbound: 'proxy',
        outboundTag: 'proxy',
        dnsServer: 'dns-remote',
        dnsServerTag: 'dns-remote',
        priorityLayer: 'fallback_proxy',
        matchedDetail: '无域名/无目标地址：按当前默认策略走代理',
        caveatZh: '注：无域名且无目标 IP 时无法匹配具体服务规则，且域名命中不能推断流量来自具体 App。'
      };
    }

    const address: RouteAddress = SmartRoutingRules.parseRouteAddress(normTarget);
    const isIp: boolean = address.v4 !== null || address.v6 !== null;

    // 1. User direct exception (highest priority; exact DOMAIN first, then longest-label DOMAIN-SUFFIX)
    const sortedDirectExact: Array<string> = selection.userDirectExactDomains !== undefined
      ? SmartRoutingRules.sortDomainsBySpecificity(selection.userDirectExactDomains)
      : [];
    const sortedDirect: Array<string> = SmartRoutingRules.sortDomainsBySpecificity(selection.userDirectDomains);
    if (!isIp && SmartRoutingRules.matchesDomainOrSuffix(normTarget, sortedDirectExact, sortedDirect)) {
      return {
        target: normTarget,
        outbound: 'direct',
        outboundTag: 'direct',
        dnsServer: 'dns-direct',
        dnsServerTag: 'dns-direct',
        priorityLayer: 'user_direct_exception',
        matchedDetail: '命中用户自定义直连例外',
        caveatZh: '注：域名命中仅代表目标规则匹配，不能推断流量来自具体 App。'
      };
    }

    // 2. User proxy exception (exact DOMAIN first, then longest-label DOMAIN-SUFFIX)
    const sortedProxyExact: Array<string> = selection.userProxyExactDomains !== undefined
      ? SmartRoutingRules.sortDomainsBySpecificity(selection.userProxyExactDomains)
      : [];
    const sortedProxy: Array<string> = SmartRoutingRules.sortDomainsBySpecificity(selection.userProxyDomains);
    if (!isIp && SmartRoutingRules.matchesDomainOrSuffix(normTarget, sortedProxyExact, sortedProxy)) {
      return {
        target: normTarget,
        outbound: 'proxy',
        outboundTag: 'proxy',
        dnsServer: 'dns-remote',
        dnsServerTag: 'dns-remote',
        priorityLayer: 'user_proxy_exception',
        matchedDetail: '命中用户自定义代理例外',
        caveatZh: '注：域名命中仅代表目标规则匹配，不能推断流量来自具体 App。'
      };
    }

    // 3. LAN / Private IPv4 & IPv6 & .local
    if (
      (isIp && SmartRoutingRules.isPrivateAddress(address)) ||
      (!isIp && SmartRoutingRules.matchesDomainOrSuffix(normTarget, [], BUILTIN_LAN_DOMAIN_SUFFIXES))
    ) {
      return {
        target: normTarget,
        outbound: 'direct',
        outboundTag: 'direct',
        dnsServer: 'dns-direct',
        dnsServerTag: 'dns-direct',
        priorityLayer: 'lan_private',
        matchedDetail: '局域网 / 私有地址段强制直连',
        caveatZh: ''
      };
    }

    // 4. Unified specificity-ordered service rules (exact domain first, then longest-label suffix,
    //    then longest length, pinned before unpinned, canonical serviceId ASC — identical to buildSingBoxConfig!)
    const rawAssignments: Array<ServiceOutboundAssignment> = selection.serviceOutboundAssignments !== undefined
      ? selection.serviceOutboundAssignments
      : [];
    const rulePlan: CompiledServiceRulePlan = SmartRoutingRules.compileServiceRulePlan(
      serviceDoc,
      selection.enabledServiceIds,
      rawAssignments
    );
    if (!isIp) {
      for (let i = 0; i < rulePlan.domainRules.length; i++) {
        const r: CompiledServiceMatchRule = rulePlan.domainRules[i];
        const hit: boolean = r.kind === 'domain'
          ? normTarget === r.pattern
          : (normTarget === r.pattern || normTarget.endsWith(`.${r.pattern}`));
        if (hit) {
          const overlapNotes: Array<string> = r.conflictingServiceNotes.slice();
          for (let j = i + 1; j < rulePlan.domainRules.length; j++) {
            const lower: CompiledServiceMatchRule = rulePlan.domainRules[j];
            if (lower.serviceId === r.serviceId) {
              continue;
            }
            const lowerHit: boolean = lower.kind === 'domain'
              ? normTarget === lower.pattern
              : (normTarget === lower.pattern || normTarget.endsWith(`.${lower.pattern}`));
            if (
              lowerHit &&
              (lower.outboundTag !== r.outboundTag ||
                (lower.profileId.length > 0 && r.profileId.length > 0 && lower.profileId !== r.profileId))
            ) {
              const lowerNote: string = lower.profileName.length > 0
                ? `${lower.serviceTitleZh}(${lower.profileName})`
                : lower.serviceTitleZh;
              if (overlapNotes.indexOf(lowerNote) < 0) {
                overlapNotes.push(lowerNote);
              }
            }
          }
          const domainNote: string = '（注：域名命中不能推断流量来自具体 App）';
          const caveatParts: Array<string> = [];
          if (overlapNotes.length > 0) {
            caveatParts.push(`共享资源域名（同时匹配 ${r.serviceTitleZh} 与 ${overlapNotes.join('、')}），按统一顺序优先走 ${r.serviceTitleZh} 对应节点，预览、路由与 DNS 保持一致。`);
          } else if (r.sharedCdnNoteZh.length > 0) {
            caveatParts.push(r.sharedCdnNoteZh);
          }
          caveatParts.push(domainNote);
          const isPinned: boolean = r.isPinnedAssignment;
          return {
            target: normTarget,
            outbound: 'proxy',
            outboundTag: r.outboundTag,
            dnsServer: 'dns-remote',
            dnsServerTag: r.dnsServerTag,
            assignedProfileId: isPinned ? r.profileId : undefined,
            assignedProfileName: isPinned ? r.profileName : undefined,
            priorityLayer: 'designated_service',
            matchedDetail: isPinned
              ? `命中指定节点服务规则（${r.serviceTitleZh} -> ${r.profileName}）`
              : `命中已选境外服务规则（${r.serviceTitleZh}）`,
            caveatZh: caveatParts.join(' ')
          };
        }
      }
    } else {
      for (let i = 0; i < rulePlan.ipRules.length; i++) {
        const r: CompiledServiceMatchRule = rulePlan.ipRules[i];
        if (SmartRoutingRules.matchesParsedCidr(address, r.pattern)) {
          const isPinned: boolean = r.isPinnedAssignment;
          return {
            target: normTarget,
            outbound: 'proxy',
            outboundTag: r.outboundTag,
            dnsServer: 'dns-remote',
            dnsServerTag: r.dnsServerTag,
            assignedProfileId: isPinned ? r.profileId : undefined,
            assignedProfileName: isPinned ? r.profileName : undefined,
            priorityLayer: 'designated_service',
            matchedDetail: isPinned
              ? `命中指定节点服务 IP 段（${r.serviceTitleZh} -> ${r.profileName}）`
              : `命中已选境外服务 IP 段（${r.serviceTitleZh}）`,
            caveatZh: r.sharedCdnNoteZh
          };
        }
      }
    }

    // 5. Domestic CN direct rules (active in overseas_proxy and designated_only; bypassed in global_proxy)
    if (selection.routingPolicy !== 'global_proxy') {
      if (!isIp && SmartRoutingRules.matchesDomainOrSuffix(normTarget, cnFullDomains, cnDomainSuffixes)) {
        return {
          target: normTarget,
          outbound: 'direct',
          outboundTag: 'direct',
          dnsServer: 'dns-direct',
          dnsServerTag: 'dns-direct',
          priorityLayer: 'cn_direct_domain',
          matchedDetail: '命中本地版本化国内直连域名规则（MIT v2fly）',
          caveatZh: '注：仅按域名规则直连，域名不代表应用国别；若开启独立 DoH/ECH 或共享 CDN，可能退化为按目标 IP 判断。'
        };
      }
      if (simpleSmartScope && selection.routingPolicy === 'overseas_proxy' && !isIp &&
        SmartRoutingRules.matchesDomainOrSuffix(normTarget, [], SmartRoutingRules.simpleSmartDomainSuffixes())) {
        return {
          target: normTarget,
          outbound: 'proxy',
          outboundTag: 'proxy',
          dnsServer: 'dns-remote',
          dnsServerTag: 'dns-remote',
          priorityLayer: 'simple_smart_domain',
          matchedDetail: '智能分流已识别该网站，优先按域名走 VPN',
          caveatZh: '仅适用于可识别域名的请求，无法推断共享地址上的其他连接。'
        };
      }
      if (isIp && SmartRoutingRules.matchesParsedAny(address, cnIpCidrs)) {
        return {
          target: normTarget,
          outbound: 'direct',
          outboundTag: 'direct',
          dnsServer: 'dns-direct',
          dnsServerTag: 'dns-direct',
          priorityLayer: 'cn_direct_ip',
          matchedDetail: '命中本地版本化国内 BGP IPv4/IPv6 地址规则（MIT china-operator-ip）',
          caveatZh: ''
        };
      }
    }

    // 6. Explicit unmatched fallback
    if (selection.routingPolicy === 'designated_only') {
      return {
        target: normTarget,
        outbound: 'direct',
        outboundTag: 'direct',
        dnsServer: 'dns-direct',
        dnsServerTag: 'dns-direct',
        priorityLayer: 'fallback_direct',
        matchedDetail: '“仅指定服务”模式：未命中指定服务，默认直连',
        caveatZh: '注：若目标通过加密 DNS + ECH 隐藏 SNI 或共享 CDN 纯 IP 访问且未命中服务列表，将按本策略直连。'
      };
    }

    return {
      target: normTarget,
      outbound: 'proxy',
      outboundTag: 'proxy',
      dnsServer: 'dns-remote',
      dnsServerTag: 'dns-remote',
      priorityLayer: 'fallback_proxy',
      matchedDetail: selection.routingPolicy === 'overseas_proxy'
        ? '“智能分流（国内直连）”模式：未命中局域网或国内规则，境外/未识别流量默认走代理'
        : '“全部代理”模式：非局域网流量默认走代理',
      caveatZh: '注：域名与 IP 规则无法 100% 精确判定第三方应用的注册归属国别，且域名命中不能推断流量来自具体 App。'
    };
  }

  /**
   * Analyzes whether higher-priority userDirectDomains (suffix) or userDirectExactDomains (exact)
   * partially or fully override the domains of one or more designated website service rules
   * (priority layer 1 user_direct_exception > layer 4 designated_service).
   *
   * Distinguishes exact vs suffix semantics strictly:
   * - Suffix direct `d` fully covers service domain `s` when `s === d || s.endsWith('.' + d)`,
   *   and partially overrides suffix service domain `s` when `d.endsWith('.' + s)`.
   * - Exact direct `e` NEVER matches subdomains of `e`:
   *   - Against a suffix service domain `s` (covering `s` and `*.s`), exact direct `e === s` or
   *     `e.endsWith('.' + s)` overrides ONLY that exact host (`partial`, leaving `*.s` proxied).
   *   - Against an exact-only service domain `s` (not in `domainSuffixes`), exact direct `e === s`
   *     fully overrides `s`.
   */
  public static analyzeServiceDirectOverrides(
    serviceDoc: ServiceGroupsDocument,
    serviceIds: Array<string>,
    userDirectDomains: Array<string>,
    userDirectExactDomains: Array<string> = []
  ): ServiceDirectOverrideAnalysis {
    const resolved: ServiceSelectionResolution = SmartRoutingRules.resolveSelectedServices(serviceDoc, serviceIds);
    const suffixServiceDomains: Array<string> = SplitScopeFingerprint.normalizeSortedUnique(
      resolved.domainSuffixes,
      true
    );
    const exactOnlyServiceDomains: Array<string> = [];
    const normalizedExactCandidates: Array<string> = SplitScopeFingerprint.normalizeSortedUnique(
      resolved.domains,
      true
    );
    for (let i = 0; i < normalizedExactCandidates.length; i++) {
      if (suffixServiceDomains.indexOf(normalizedExactCandidates[i]) < 0) {
        exactOnlyServiceDomains.push(normalizedExactCandidates[i]);
      }
    }
    const ruleDomains: Array<string> = SplitScopeFingerprint.normalizeSortedUnique(
      exactOnlyServiceDomains.concat(suffixServiceDomains),
      true
    );
    const directSuffixes: Array<string> = SplitScopeFingerprint.normalizeSortedUnique(userDirectDomains, true);
    const directExacts: Array<string> = SplitScopeFingerprint.normalizeSortedUnique(userDirectExactDomains, true);

    if (ruleDomains.length === 0 || (directSuffixes.length === 0 && directExacts.length === 0)) {
      return {
        totalRuleDomains: ruleDomains.length,
        overriddenRuleDomains: [],
        remainingProxyDomains: ruleDomains.slice(),
        conflictingDirectDomains: [],
        conflictingDirectSuffixDomains: [],
        conflictingDirectExactDomains: [],
        overrideSeverity: 'none'
      };
    }

    const overridden: Array<string> = [];
    const remaining: Array<string> = [];
    const conflictingDirects: Array<string> = [];
    const conflictingSuffixes: Array<string> = [];
    const conflictingExacts: Array<string> = [];

    for (let i = 0; i < ruleDomains.length; i++) {
      const svcDom: string = ruleDomains[i];
      const isSuffixServiceRule: boolean = suffixServiceDomains.indexOf(svcDom) >= 0;
      let fullyCoveredByDirect: boolean = false;

      for (let j = 0; j < directSuffixes.length; j++) {
        const directDom: string = directSuffixes[j];
        if (svcDom === directDom || svcDom.endsWith(`.${directDom}`)) {
          fullyCoveredByDirect = true;
          if (conflictingDirects.indexOf(directDom) < 0) {
            conflictingDirects.push(directDom);
          }
          if (conflictingSuffixes.indexOf(directDom) < 0) {
            conflictingSuffixes.push(directDom);
          }
        } else if (isSuffixServiceRule && directDom.endsWith(`.${svcDom}`)) {
          // A specific subdomain suffix inside suffix rule svcDom (e.g. web.whatsapp.com inside whatsapp.com)
          if (conflictingDirects.indexOf(directDom) < 0) {
            conflictingDirects.push(directDom);
          }
          if (conflictingSuffixes.indexOf(directDom) < 0) {
            conflictingSuffixes.push(directDom);
          }
          if (overridden.indexOf(directDom) < 0) {
            overridden.push(directDom);
          }
        }
      }

      for (let k = 0; k < directExacts.length; k++) {
        const exactDom: string = directExacts[k];
        if (!isSuffixServiceRule) {
          // Service entry is exact-only: exact direct matches ONLY when identical
          if (exactDom === svcDom) {
            fullyCoveredByDirect = true;
            if (conflictingDirects.indexOf(exactDom) < 0) {
              conflictingDirects.push(exactDom);
            }
            if (conflictingExacts.indexOf(exactDom) < 0) {
              conflictingExacts.push(exactDom);
            }
          }
        } else if (exactDom === svcDom || exactDom.endsWith(`.${svcDom}`)) {
          // Exact direct host inside a suffix service rule (e.g. exact web.whatsapp.com or exact apex whatsapp.com):
          // overrides ONLY that exact host, NEVER covering other *.svcDom subdomains!
          if (conflictingDirects.indexOf(exactDom) < 0) {
            conflictingDirects.push(exactDom);
          }
          if (conflictingExacts.indexOf(exactDom) < 0) {
            conflictingExacts.push(exactDom);
          }
          if (overridden.indexOf(exactDom) < 0) {
            overridden.push(exactDom);
          }
        }
      }

      if (fullyCoveredByDirect) {
        if (overridden.indexOf(svcDom) < 0) {
          overridden.push(svcDom);
        }
      } else {
        remaining.push(svcDom);
      }
    }

    if (conflictingDirects.length === 0) {
      return {
        totalRuleDomains: ruleDomains.length,
        overriddenRuleDomains: [],
        remainingProxyDomains: remaining,
        conflictingDirectDomains: [],
        conflictingDirectSuffixDomains: [],
        conflictingDirectExactDomains: [],
        overrideSeverity: 'none'
      };
    }

    const isFullOverride: boolean = remaining.length === 0 && resolved.ipCidrs.length === 0;
    return {
      totalRuleDomains: ruleDomains.length,
      overriddenRuleDomains: overridden,
      remainingProxyDomains: remaining,
      conflictingDirectDomains: conflictingDirects,
      conflictingDirectSuffixDomains: conflictingSuffixes,
      conflictingDirectExactDomains: conflictingExacts,
      overrideSeverity: isFullOverride ? 'full' : 'partial'
    };
  }

  public static describePolicyZh(policy: RoutingFallbackPolicy): string {
    if (policy === 'designated_only') {
      return '仅指定服务走代理（其余与未识别流量直连）';
    }
    if (policy === 'overseas_proxy') {
      return '智能分流 · 国内直连（未命中直连的境外与未识别流量默认走代理）';
    }
    return '全部代理（仅局域网与显式直连例外直连）';
  }
}
