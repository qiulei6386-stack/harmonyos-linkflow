import type { RoutingFallbackPolicy } from '../common/SplitScopeFingerprint';
import { SplitScopeFingerprint } from '../common/SplitScopeFingerprint';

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

export interface SmartRoutingSelection {
  routingPolicy: RoutingFallbackPolicy;
  enabledServiceIds: Array<string>;
  userDirectDomains: Array<string>;
  userProxyDomains: Array<string>;
  enableIpv6Rules: boolean;
  /** Optional directory containing active verified cn_domains.json & cn_ip.json for sing-box local rule_set. */
  activeRuleSetDir?: string;
}

export interface RoutingEvaluationResult {
  target: string;
  outbound: 'direct' | 'proxy';
  dnsServer: 'dns-direct' | 'dns-remote';
  priorityLayer:
    | 'user_direct_exception'
    | 'user_proxy_exception'
    | 'lan_private'
    | 'designated_service'
    | 'cn_direct_domain'
    | 'cn_direct_ip'
    | 'fallback_direct'
    | 'fallback_proxy';
  matchedDetail: string;
  caveatZh: string;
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
  overrideSeverity: 'none' | 'partial' | 'full';
}

export const SERVICE_GROUP_OPENAI_ID: string = 'group_openai';
export const SERVICE_GROUP_GOOGLE_ID: string = 'group_google';
export const SERVICE_GROUP_OVERSEAS_APPS_ID: string = 'group_overseas_apps';

export const BUILTIN_LAN_DOMAIN_SUFFIXES: Array<string> = [
  'local',
  'lan',
  'home.arpa',
  'localhost',
  'internal',
  'localdomain'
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
 * In production, RulePackManager loads the full MIT v2fly cn_domains.json (2800+ suffixes)
 * and MIT gaoyifan/china-operator-ip cn_ip.json (4131 IPv4 + 1292 IPv6 CIDRs).
 */
export const FALLBACK_CORE_CN_SUFFIXES: Array<string> = [
  'cn', 'xn--fiqs8s', 'xn--fiqz9s',
  'alidns.com', 'doh.pub', 'dot.pub', 'doh.360.cn',
  'huawei.com', 'hicloud.com', 'harmonyos.com', 'dbankcdn.com', 'vmall.com',
  'qq.com', 'weixin.qq.com', 'wechat.com', 'tencent.com', 'gtimg.com',
  'taobao.com', 'tmall.com', 'alipay.com', 'alicdn.com', 'aliyun.com', 'alibaba.com',
  'baidu.com', 'bdstatic.com', 'bcebos.com',
  'bilibili.com', 'hdslb.com', 'bilivideo.com',
  'jd.com', '360buyimg.com', 'meituan.com', 'dianping.com', 'pinduoduo.com',
  'douyin.com', 'bytedance.com', 'byteimg.com', 'toutiao.com',
  '163.com', '126.com', 'netease.com', 'weibo.com', 'zhihu.com', 'douban.com',
  'xiaomi.com', 'mi.com', 'miui.com',
  'cmbchina.com', 'ccb.com', 'abchina.com', 'unionpay.com'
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

export class SmartRoutingRules {
  public static createBuiltinServiceGroups(): ServiceGroupsDocument {
    return {
      schemaVersion: 1,
      packVersion: '2026.12.18-r1',
      groups: [
        {
          id: SERVICE_GROUP_OPENAI_ID,
          titleZh: 'ChatGPT / OpenAI',
          subtitleZh: '网页对话、API、静态资源与语音服务（按域名与分流 DNS 生效）',
          iconKey: 'svc_openai',
          category: 'ai_tools',
          requiresSharedContainerNotice: true,
          sharedContainerNoticeZh: 'ChatGPT 在鸿蒙侧通常通过华为浏览器或共享容器访问；启用本服务组后，仅命中 OpenAI 相关域名走代理，共享容器中的其他国内网页仍按直连策略处理。',
          services: [
            {
              id: 'openai_chatgpt_web',
              groupId: SERVICE_GROUP_OPENAI_ID,
              titleZh: 'ChatGPT 网页与对话',
              subtitleZh: '主站对话、SearchGPT 与 Sora 网页入口',
              iconKey: 'svc_openai',
              accessForm: 'web_or_shared_container',
              domains: [],
              domainSuffixes: ['chat.com', 'chatgpt.com', 'chatgpt.site', 'searchgpt.com', 'sora.com'],
              ipCidrs: [],
              dependencyServiceIds: ['openai_assets_voice'],
              sharedCdnNoteZh: '部分入口依托 Cloudflare 边缘节点；若浏览器开启独立加密 DNS（DoH）+ ECH 隐藏 SNI，纯域名规则可能无法识别。'
            },
            {
              id: 'openai_api_core',
              groupId: SERVICE_GROUP_OPENAI_ID,
              titleZh: 'OpenAI 核心与 API',
              subtitleZh: 'OpenAI 主域、认证接口与开发者 API',
              iconKey: 'svc_openai',
              accessForm: 'web_or_shared_container',
              domains: [],
              domainSuffixes: ['crixet.com', 'openai.com', 'openai.org', 'openaifoundation.org', 'openaimerge.com'],
              ipCidrs: [],
              dependencyServiceIds: ['openai_assets_voice'],
              sharedCdnNoteZh: ''
            },
            {
              id: 'openai_assets_voice',
              groupId: SERVICE_GROUP_OPENAI_ID,
              titleZh: '静态资源、CDN 与实时语音',
              subtitleZh: '对话附件、前端脚本与 LiveKit 语音通道',
              iconKey: 'svc_openai',
              accessForm: 'web_or_shared_container',
              domains: [
                'auth0.openai.com',
                'openaiapi-site.azureedge.net',
                'openaiassets.blob.core.windows.net',
                'openaicom-api-bdcpf8c6d2e9atf6.z01.azurefd.net',
                'openaicom.imgix.net',
                'openaicomproductionae4b.blob.core.windows.net',
                'production-openaicom-storage.azureedge.net'
              ],
              domainSuffixes: [
                'chatgpt.livekit.cloud',
                'host.livekit.cloud',
                'oaistatic.com',
                'oaistatsig.com',
                'oaiusercontent.com',
                'openai.com.cdn.cloudflare.net',
                'turn.livekit.cloud'
              ],
              ipCidrs: [],
              dependencyServiceIds: [],
              sharedCdnNoteZh: '依赖 Azure / Cloudflare CDN 资源域名；勾选 ChatGPT 主服务时会自动联动本必要资源项。'
            }
          ]
        },
        {
          id: SERVICE_GROUP_GOOGLE_ID,
          titleZh: 'Google 全家桶',
          subtitleZh: '涵盖 Gemini、搜索、Gmail、YouTube、地图、相册、Drive、文档/表格/演示、日历、翻译、Meet 与账号资源',
          iconKey: 'svc_google',
          category: 'google_suite',
          requiresSharedContainerNotice: true,
          sharedContainerNoticeZh: 'Google 各项服务在鸿蒙上多通过华为浏览器、PWA 或兼容共享容器访问；启用后会按域名与分流 DNS 路由所选服务，并自动联动 Google 账号与必要基础资源。',
          services: [
            {
              id: 'google_gemini',
              groupId: SERVICE_GROUP_GOOGLE_ID,
              titleZh: 'Gemini 与 AI Studio',
              subtitleZh: 'Gemini 对话、AI Studio、NotebookLM 与 DeepMind',
              iconKey: 'svc_gemini',
              accessForm: 'web_or_shared_container',
              domains: [
                'ai.google.dev',
                'alkalicore-pa.clients.google.com',
                'alkalicore-pa.clients6.google.com',
                'alkalimakersuite-pa.clients.google.com',
                'alkalimakersuite-pa.clients6.google.com',
                'appsgenaiserver-pa.clients.google.com',
                'appsgenaiserver-pa.clients6.google.com',
                'appsgenaiserver-pa.googleapis.com',
                'geminiweb-pa.clients.google.com',
                'geminiweb-pa.clients6.google.com',
                'notebooklm-pa.googleapis.com'
              ],
              domainSuffixes: [
                'ai.studio',
                'aistudio.google.com',
                'bard.google.com',
                'deepmind.com',
                'deepmind.google',
                'g.ai',
                'geller-pa.googleapis.com',
                'gemini.google',
                'gemini.google.com',
                'gemini.gstatic.com',
                'gemma.ai',
                'generativeai.google',
                'generativelanguage.googleapis.com',
                'labs.google',
                'labs.google.com',
                'makersuite.google.com',
                'notebooklm.google',
                'notebooklm.google.com',
                'proactivebackend-pa.googleapis.com',
                'robinfrontend-pa.googleapis.com'
              ],
              ipCidrs: [],
              dependencyServiceIds: ['google_account_assets'],
              sharedCdnNoteZh: '依赖 Google 账号登录与 gstatic/googleapis 资源。'
            },
            {
              id: 'google_search',
              groupId: SERVICE_GROUP_GOOGLE_ID,
              titleZh: 'Google 搜索',
              subtitleZh: '网页搜索、学术搜索、新闻与趋势',
              iconKey: 'svc_google_search',
              accessForm: 'web_or_shared_container',
              domains: [],
              domainSuffixes: [
                'books.google.com', 'g.co', 'goo.gl', 'google.ca', 'google.co.jp',
                'google.co.kr', 'google.co.uk', 'google.com', 'google.com.au',
                'google.com.hk', 'google.com.sg', 'google.com.tw', 'google.de',
                'google.dev', 'google.fr', 'news.google.com', 'patents.google.com',
                'scholar.google.com', 'trends.google.com'
              ],
              ipCidrs: [],
              dependencyServiceIds: ['google_account_assets'],
              sharedCdnNoteZh: ''
            },
            {
              id: 'google_gmail',
              groupId: SERVICE_GROUP_GOOGLE_ID,
              titleZh: 'Gmail 邮件',
              subtitleZh: 'Gmail 网页与 SMTP/IMAP/附件服务',
              iconKey: 'svc_gmail',
              accessForm: 'web_or_shared_container',
              domains: [],
              domainSuffixes: [
                'gmail.com', 'googlemail.com', 'imap.gmail.com', 'inbox.google.com',
                'mail-attachment.googleusercontent.com', 'mail.google.com', 'pop.gmail.com', 'smtp.gmail.com'
              ],
              ipCidrs: [],
              dependencyServiceIds: ['google_account_assets'],
              sharedCdnNoteZh: '支持网页与支持 IMAP/SMTP 端口转发的邮件客户端。'
            },
            {
              id: 'google_youtube',
              groupId: SERVICE_GROUP_GOOGLE_ID,
              titleZh: 'YouTube 视频',
              subtitleZh: 'YouTube 主站、音视频流（googlevideo）与封面资源',
              iconKey: 'svc_youtube',
              accessForm: 'web_or_shared_container',
              domains: ['yt3.googleusercontent.com'],
              domainSuffixes: [
                'ggpht.com', 'googlevideo.com', 'withyoutube.com', 'youtu.be',
                'youtube-nocookie.com', 'youtube.com', 'youtube.googleapis.com',
                'youtubei.googleapis.com', 'youtubekids.com', 'yt.be', 'ytimg.com'
              ],
              ipCidrs: [],
              dependencyServiceIds: ['google_account_assets'],
              sharedCdnNoteZh: 'QUIC/HTTP3 与视频流域名（googlevideo.com）均已纳入规则。'
            },
            {
              id: 'google_maps',
              groupId: SERVICE_GROUP_GOOGLE_ID,
              titleZh: 'Google 地图',
              subtitleZh: '地图瓦片、路线查询、街景与 Earth',
              iconKey: 'svc_google_maps',
              accessForm: 'web_or_shared_container',
              domains: [],
              domainSuffixes: [
                'earth.google.com', 'khms0.google.com', 'khms1.google.com', 'maps.google.com',
                'maps.googleapis.com', 'maps.gstatic.com', 'mt0.google.com', 'mt1.google.com',
                'mt2.google.com', 'mt3.google.com', 'streetviewpixels-pa.googleapis.com', 'waze.com'
              ],
              ipCidrs: [],
              dependencyServiceIds: ['google_account_assets'],
              sharedCdnNoteZh: ''
            },
            {
              id: 'google_photos',
              groupId: SERVICE_GROUP_GOOGLE_ID,
              titleZh: 'Google 相册',
              subtitleZh: '云端相册浏览、缩略图与照片同步接口',
              iconKey: 'svc_google_photos',
              accessForm: 'web_or_shared_container',
              domains: [
                'lh3.googleusercontent.com', 'lh4.googleusercontent.com',
                'lh5.googleusercontent.com', 'lh6.googleusercontent.com'
              ],
              domainSuffixes: [
                'photos.google.com', 'photos.googleapis.com',
                'photosdata-pa.googleapis.com', 'photoslibrary.googleapis.com',
                'picasa.com', 'picasaweb.google.com'
              ],
              ipCidrs: [],
              dependencyServiceIds: ['google_account_assets'],
              sharedCdnNoteZh: ''
            },
            {
              id: 'google_drive',
              groupId: SERVICE_GROUP_GOOGLE_ID,
              titleZh: 'Google Drive 云盘',
              subtitleZh: '云端硬盘文件浏览、下载与对象存储',
              iconKey: 'svc_google_drive',
              accessForm: 'web_or_shared_container',
              domains: [],
              domainSuffixes: [
                'clients6.google.com', 'drive.google.com', 'drive.usercontent.google.com',
                'drivefrontend-pa.clients6.google.com', 'storage.cloud.google.com', 'storage.googleapis.com'
              ],
              ipCidrs: [],
              dependencyServiceIds: ['google_account_assets'],
              sharedCdnNoteZh: ''
            },
            {
              id: 'google_workspace_docs',
              groupId: SERVICE_GROUP_GOOGLE_ID,
              titleZh: 'Google 文档 / 表格 / 演示',
              subtitleZh: 'Docs、Sheets、Slides、Forms 与 Workspace 协作',
              iconKey: 'svc_google_docs',
              accessForm: 'web_or_shared_container',
              domains: [],
              domainSuffixes: [
                'contacts.google.com', 'docs.google.com', 'docs.new', 'drawings.google.com',
                'forms.google.com', 'forms.new', 'keep.google.com', 'sheets.google.com',
                'sheets.new', 'sites.google.com', 'slides.google.com', 'slides.new', 'workspace.google.com'
              ],
              ipCidrs: [],
              dependencyServiceIds: ['google_account_assets'],
              sharedCdnNoteZh: ''
            },
            {
              id: 'google_calendar',
              groupId: SERVICE_GROUP_GOOGLE_ID,
              titleZh: 'Google 日历',
              subtitleZh: '日历行程与 Tasks 同步',
              iconKey: 'svc_google_calendar',
              accessForm: 'web_or_shared_container',
              domains: [],
              domainSuffixes: ['cal.new', 'calendar.app.google', 'calendar.google.com', 'tasks.google.com'],
              ipCidrs: [],
              dependencyServiceIds: ['google_account_assets'],
              sharedCdnNoteZh: ''
            },
            {
              id: 'google_translate',
              groupId: SERVICE_GROUP_GOOGLE_ID,
              titleZh: 'Google 翻译',
              subtitleZh: '网页翻译与文本/接口服务',
              iconKey: 'svc_google_translate',
              accessForm: 'web_or_shared_container',
              domains: [],
              domainSuffixes: [
                'translate-pa.googleapis.com', 'translate.goog',
                'translate.google.com', 'translate.googleapis.com'
              ],
              ipCidrs: [],
              dependencyServiceIds: ['google_account_assets'],
              sharedCdnNoteZh: ''
            },
            {
              id: 'google_meet',
              groupId: SERVICE_GROUP_GOOGLE_ID,
              titleZh: 'Google Meet 会议',
              subtitleZh: '视频会议信令与 STUN 连通域名',
              iconKey: 'svc_google_meet',
              accessForm: 'web_or_shared_container',
              domains: [],
              domainSuffixes: [
                'meet.google.com', 'meet.new', 'meetings.googleapis.com',
                'stun.l.google.com', 'stun1.l.google.com', 'stun2.l.google.com',
                'stun3.l.google.com', 'stun4.l.google.com'
              ],
              ipCidrs: [],
              dependencyServiceIds: ['google_account_assets'],
              sharedCdnNoteZh: '音视频实时媒体流依赖节点 UDP 转发支持。'
            },
            {
              id: 'google_account_assets',
              groupId: SERVICE_GROUP_GOOGLE_ID,
              titleZh: 'Google 账号与必要基础资源',
              subtitleZh: '登录鉴权、OAuth、gstatic/googleapis 静态资源与 Google DoH',
              iconKey: 'svc_google',
              accessForm: 'web_or_shared_container',
              domains: [],
              domainSuffixes: [
                '1e100.net', 'accounts.google.com', 'apis.google.com', 'dns.google',
                'dns.google.com', 'firebaseapp.com', 'firebaseio.com', 'g.page',
                'goog', 'google', 'googleapis.com', 'googleusercontent.com',
                'gstatic.com', 'gvt0.com', 'gvt1.com', 'gvt2.com', 'gvt3.com',
                'myaccount.google.com', 'oauth2.googleapis.com', 'pki.goog',
                'recaptcha.net', 'web.app', 'withgoogle.com'
              ],
              ipCidrs: [
                '8.8.8.8/32',
                '8.8.4.4/32',
                '2001:4860:4860::8888/128',
                '2001:4860:4860::8844/128'
              ],
              dependencyServiceIds: [],
              sharedCdnNoteZh: '作为任意 Google 子服务的必要依赖项自动联动；其中 googleapis.com/gstatic.com 为多站点共享前端资源域名。'
            }
          ]
        },
        {
          id: SERVICE_GROUP_OVERSEAS_APPS_ID,
          titleZh: '常用境外通讯与开发服务',
          subtitleZh: '独立域名隔离规则：WhatsApp（不联动 Meta/Facebook/Instagram）、Telegram、GitHub',
          iconKey: 'app_whatsapp',
          category: 'overseas_apps',
          requiresSharedContainerNotice: true,
          sharedContainerNoticeZh: '经华为浏览器/共享容器访问网页版或原生客户端已纳入隧道时，仅命中以下独立服务域名走代理，不波及同厂商其他无关站点。',
          services: [
            {
              id: 'whatsapp_core',
              groupId: SERVICE_GROUP_OVERSEAS_APPS_ID,
              titleZh: 'WhatsApp（独立隔离规则）',
              subtitleZh: '仅覆盖 whatsapp.com / whatsapp.net / wa.me，不波及 Facebook / Instagram / Meta 其余域名',
              iconKey: 'app_whatsapp',
              accessForm: 'web_or_shared_container',
              domains: [],
              domainSuffixes: ['g.whatsapp.net', 'wa.me', 'web.whatsapp.com', 'whatsapp.com', 'whatsapp.net'],
              ipCidrs: [],
              dependencyServiceIds: [],
              sharedCdnNoteZh: '明确区分 WhatsApp 普通版、WhatsApp Business 商业版、网页版（web.whatsapp.com）与共享容器；商业版独立客户端需单独核验真实 bundleName 后才可按应用级隔离。'
            },
            {
              id: 'telegram_core',
              groupId: SERVICE_GROUP_OVERSEAS_APPS_ID,
              titleZh: 'Telegram（消息与媒体）',
              subtitleZh: 'Telegram 官方域名与核心数据中心地址段',
              iconKey: 'svc_smart',
              accessForm: 'web_or_shared_container',
              domains: [],
              domainSuffixes: ['t.me', 'tdesktop.com', 'telegra.ph', 'telegram.org', 'telesco.pe', 'tg.dev', 'tx.me'],
              ipCidrs: [
                '91.108.4.0/22',
                '91.108.8.0/22',
                '91.108.12.0/22',
                '91.108.16.0/22',
                '91.108.20.0/22',
                '91.108.56.0/22',
                '149.154.160.0/20',
                '2001:67c:4e8::/48',
                '2001:b28:f23d::/48',
                '2001:b28:f23f::/48'
              ],
              dependencyServiceIds: [],
              sharedCdnNoteZh: '包含 Telegram 官方直连 IP 段以适配 MTProto 直连流量。'
            },
            {
              id: 'github_core',
              groupId: SERVICE_GROUP_OVERSEAS_APPS_ID,
              titleZh: 'GitHub 开发与代码托管',
              subtitleZh: '主站、Raw 内容、静态资源与容器镜像',
              iconKey: 'svc_smart',
              accessForm: 'web_or_shared_container',
              domains: [],
              domainSuffixes: ['ghcr.io', 'github.com', 'github.dev', 'github.io', 'githubassets.com', 'githubusercontent.com'],
              ipCidrs: [],
              dependencyServiceIds: [],
              sharedCdnNoteZh: '仅覆盖 GitHub 相关域名，不影响国内代码托管平台。'
            }
          ]
        }
      ]
    };
  }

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
      for (let k = 0; k < svc.dependencyServiceIds.length; k++) {
        const depId: string = svc.dependencyServiceIds[k];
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

  public static isPrivateIp(target: string): boolean {
    const t: string = target.trim().toLowerCase();
    // IPv4 private / loopback / CGNAT / link-local
    if (/^(\d{1,3}\.){3}\d{1,3}$/.test(t)) {
      const parts: Array<string> = t.split('.');
      const a: number = Number(parts[0]);
      const b: number = Number(parts[1]);
      if (a === 10 || a === 127 || a === 0) {
        return true;
      }
      if (a === 172 && b >= 16 && b <= 31) {
        return true;
      }
      if (a === 192 && b === 168) {
        return true;
      }
      if (a === 169 && b === 254) {
        return true;
      }
      if (a === 100 && b >= 64 && b <= 127) {
        return true;
      }
      return false;
    }
    // IPv6 loopback / ULA (fc00::/7) / link-local (fe80::/10)
    if (t.indexOf(':') >= 0) {
      return t === '::1' ||
        t.startsWith('fc') ||
        t.startsWith('fd') ||
        t.startsWith('fe8') ||
        t.startsWith('fe9') ||
        t.startsWith('fea') ||
        t.startsWith('feb');
    }
    return false;
  }

  public static parseIpv4ToUint32(ip: string): number | null {
    const parts: Array<string> = ip.trim().split('.');
    if (parts.length !== 4) {
      return null;
    }
    let val: number = 0;
    for (let i = 0; i < 4; i++) {
      if (!/^\d{1,3}$/.test(parts[i])) {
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
    const cleaned: string = ip.trim().toLowerCase();
    if (cleaned.indexOf(':') < 0) {
      return null;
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
    if (missing < 0) {
      return null;
    }
    const words: Array<number> = [];
    for (let i = 0; i < left.length; i++) {
      const v: number = parseInt(left[i], 16);
      if (isNaN(v) || v < 0 || v > 0xffff) {
        return null;
      }
      words.push(v);
    }
    for (let m = 0; m < missing; m++) {
      words.push(0);
    }
    for (let j = 0; j < right.length; j++) {
      const v: number = parseInt(right[j], 16);
      if (isNaN(v) || v < 0 || v > 0xffff) {
        return null;
      }
      words.push(v);
    }
    return words.length === 8 ? words : null;
  }

  public static matchesCidr(ip: string, cidr: string): boolean {
    const slash: number = cidr.indexOf('/');
    if (slash < 0) {
      return ip.trim().toLowerCase() === cidr.trim().toLowerCase();
    }
    const netPart: string = cidr.substring(0, slash);
    const prefixLen: number = Number(cidr.substring(slash + 1));
    if (!Number.isInteger(prefixLen) || prefixLen < 0) {
      return false;
    }
    const ipV4: number | null = SmartRoutingRules.parseIpv4ToUint32(ip);
    const netV4: number | null = SmartRoutingRules.parseIpv4ToUint32(netPart);
    if (ipV4 !== null && netV4 !== null) {
      if (prefixLen > 32) {
        return false;
      }
      if (prefixLen === 0) {
        return true;
      }
      const mask: number = (0xffffffff << (32 - prefixLen)) >>> 0;
      return ((ipV4 & mask) >>> 0) === ((netV4 & mask) >>> 0);
    }

    const ipV6: Array<number> | null = SmartRoutingRules.expandIpv6ToWords(ip);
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
    for (let i = 0; i < cidrs.length; i++) {
      if (SmartRoutingRules.matchesCidr(ip, cidrs[i])) {
        return true;
      }
    }
    return false;
  }

  /**
   * Evaluates a target domain or IPv4/IPv6 address using the exact priority order compiled into sing-box:
   *  1. User direct exception -> direct (dns-direct)
   *  2. User proxy exception  -> proxy  (dns-remote)
   *  3. LAN / Private IPv4+IPv6 & .local -> direct (dns-direct)
   *  4. Designated enabled overseas services -> proxy (dns-remote)
   *  5. Domestic CN domains & CN IPv4/IPv6 (in designated_only or overseas_proxy) -> direct (dns-direct)
   *  6. Unmatched fallback:
   *     - designated_only: direct (dns-direct)
   *     - overseas_proxy:  proxy  (dns-remote)
   *     - global_proxy:    proxy  (dns-remote)
   */
  public static evaluateTarget(
    target: string,
    selection: SmartRoutingSelection,
    serviceDoc: ServiceGroupsDocument,
    cnFullDomains: Array<string> = [],
    cnDomainSuffixes: Array<string> = FALLBACK_CORE_CN_SUFFIXES,
    cnIpCidrs: Array<string> = FALLBACK_CORE_CN_CIDRS
  ): RoutingEvaluationResult {
    const normTarget: string = target.trim().toLowerCase().replace(/\.+$/, '');
    const isIp: boolean = SmartRoutingRules.parseIpv4ToUint32(normTarget) !== null ||
      SmartRoutingRules.expandIpv6ToWords(normTarget) !== null;

    // 1. User direct exception (highest priority)
    if (!isIp && SmartRoutingRules.matchesDomainOrSuffix(normTarget, [], selection.userDirectDomains)) {
      return {
        target: normTarget,
        outbound: 'direct',
        dnsServer: 'dns-direct',
        priorityLayer: 'user_direct_exception',
        matchedDetail: '命中用户自定义直连例外',
        caveatZh: ''
      };
    }

    // 2. User proxy exception
    if (!isIp && SmartRoutingRules.matchesDomainOrSuffix(normTarget, [], selection.userProxyDomains)) {
      return {
        target: normTarget,
        outbound: 'proxy',
        dnsServer: 'dns-remote',
        priorityLayer: 'user_proxy_exception',
        matchedDetail: '命中用户自定义代理例外',
        caveatZh: ''
      };
    }

    // 3. LAN / Private IPv4 & IPv6 & .local
    if (
      (isIp && SmartRoutingRules.isPrivateIp(normTarget)) ||
      (!isIp && SmartRoutingRules.matchesDomainOrSuffix(normTarget, [], BUILTIN_LAN_DOMAIN_SUFFIXES))
    ) {
      return {
        target: normTarget,
        outbound: 'direct',
        dnsServer: 'dns-direct',
        priorityLayer: 'lan_private',
        matchedDetail: '局域网 / 私有地址段强制直连',
        caveatZh: ''
      };
    }

    // 4. Designated enabled overseas services (takes precedence over generic CN/CDN rules!)
    const resolvedSvc: ServiceSelectionResolution = SmartRoutingRules.resolveSelectedServices(
      serviceDoc,
      selection.enabledServiceIds
    );
    if (
      (!isIp && SmartRoutingRules.matchesDomainOrSuffix(normTarget, resolvedSvc.domains, resolvedSvc.domainSuffixes)) ||
      (isIp && SmartRoutingRules.matchesAnyCidr(normTarget, resolvedSvc.ipCidrs))
    ) {
      return {
        target: normTarget,
        outbound: 'proxy',
        dnsServer: 'dns-remote',
        priorityLayer: 'designated_service',
        matchedDetail: `命中已选境外服务规则（共 ${resolvedSvc.effectiveIds.length} 项）`,
        caveatZh: resolvedSvc.sharedCdnNotes.length > 0 ? resolvedSvc.sharedCdnNotes[0] : ''
      };
    }

    // 5. Domestic CN direct rules (active in overseas_proxy and designated_only; bypassed in global_proxy)
    if (selection.routingPolicy !== 'global_proxy') {
      if (!isIp && SmartRoutingRules.matchesDomainOrSuffix(normTarget, cnFullDomains, cnDomainSuffixes)) {
        return {
          target: normTarget,
          outbound: 'direct',
          dnsServer: 'dns-direct',
          priorityLayer: 'cn_direct_domain',
          matchedDetail: '命中本地版本化国内直连域名规则（MIT v2fly）',
          caveatZh: '注：仅按域名规则直连，域名不代表应用国别；若开启独立 DoH/ECH 或共享 CDN，可能退化为按目标 IP 判断。'
        };
      }
      if (isIp && SmartRoutingRules.matchesAnyCidr(normTarget, cnIpCidrs)) {
        return {
          target: normTarget,
          outbound: 'direct',
          dnsServer: 'dns-direct',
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
        dnsServer: 'dns-direct',
        priorityLayer: 'fallback_direct',
        matchedDetail: '“仅指定服务”模式：未命中指定服务，默认直连',
        caveatZh: '注：若目标通过加密 DNS + ECH 隐藏 SNI 或共享 CDN 纯 IP 访问且未命中服务列表，将按本策略直连。'
      };
    }

    return {
      target: normTarget,
      outbound: 'proxy',
      dnsServer: 'dns-remote',
      priorityLayer: 'fallback_proxy',
      matchedDetail: selection.routingPolicy === 'overseas_proxy'
        ? '“智能分流（国内直连）”模式：未命中局域网或国内规则，境外/未识别流量默认走代理'
        : '“全部代理”模式：非局域网流量默认走代理',
      caveatZh: '注：域名与 IP 规则无法 100% 精确判定第三方应用的注册归属国别；若命中共享 CDN 或未收录站点，将按默认兜底策略处理。'
    };
  }

  /**
   * Analyzes whether higher-priority userDirectDomains partially or fully override the domains
   * of one or more designated website service rules (priority layer 1 user_direct_exception > layer 4 designated_service).
   */
  public static analyzeServiceDirectOverrides(
    serviceDoc: ServiceGroupsDocument,
    serviceIds: Array<string>,
    userDirectDomains: Array<string>
  ): ServiceDirectOverrideAnalysis {
    const resolved: ServiceSelectionResolution = SmartRoutingRules.resolveSelectedServices(serviceDoc, serviceIds);
    const ruleDomains: Array<string> = SplitScopeFingerprint.normalizeSortedUnique(
      resolved.domains.concat(resolved.domainSuffixes),
      true
    );
    const directs: Array<string> = SplitScopeFingerprint.normalizeSortedUnique(userDirectDomains, true);

    if (ruleDomains.length === 0 || directs.length === 0) {
      return {
        totalRuleDomains: ruleDomains.length,
        overriddenRuleDomains: [],
        remainingProxyDomains: ruleDomains.slice(),
        conflictingDirectDomains: [],
        overrideSeverity: 'none'
      };
    }

    const overridden: Array<string> = [];
    const remaining: Array<string> = [];
    const conflictingDirects: Array<string> = [];

    for (let i = 0; i < ruleDomains.length; i++) {
      const svcDom: string = ruleDomains[i];
      let fullyCoveredByDirect: boolean = false;

      for (let j = 0; j < directs.length; j++) {
        const directDom: string = directs[j];
        if (svcDom === directDom || svcDom.endsWith(`.${directDom}`)) {
          fullyCoveredByDirect = true;
          if (conflictingDirects.indexOf(directDom) < 0) {
            conflictingDirects.push(directDom);
          }
        } else if (directDom.endsWith(`.${svcDom}`)) {
          // A specific subdomain inside svcDom (e.g. web.whatsapp.com inside whatsapp.com) is forced direct
          if (conflictingDirects.indexOf(directDom) < 0) {
            conflictingDirects.push(directDom);
          }
          if (overridden.indexOf(directDom) < 0) {
            overridden.push(directDom);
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
        overrideSeverity: 'none'
      };
    }

    const isFullOverride: boolean = remaining.length === 0 && resolved.ipCidrs.length === 0;
    return {
      totalRuleDomains: ruleDomains.length,
      overriddenRuleDomains: overridden,
      remainingProxyDomains: remaining,
      conflictingDirectDomains: conflictingDirects,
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
