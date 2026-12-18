#!/usr/bin/env python3
"""
Builds and verifies the offline versioned LinkFlow smart-routing rule pack
for sing-box v1.14.9 (GPL-3.0-or-later) from MIT-licensed upstream datasets:
  1. v2fly/domain-list-community (MIT License)
  2. gaoyifan/china-operator-ip (MIT License)

Outputs to app/entry/src/main/resources/rawfile/rules/:
  - cn_domains.json      (sing-box PlainRuleSet v3: CN direct domains & domestic DoH)
  - cn_ip.json           (sing-box PlainRuleSet v3: BGP-verified CN IPv4 + IPv6 CIDRs)
  - service_groups.json  (structured ChatGPT/OpenAI + Google Suite service groups)
  - manifest.json        (version, pinned upstream SHAs, MIT notices, counts, SHA-256)

Usage:
  python3 scripts/build_routing_rule_pack.py --upstream-dir /tmp/lf_upstream
  python3 scripts/build_routing_rule_pack.py --verify
"""

import argparse
import hashlib
import ipaddress
import json
import pathlib
import re
import sys
from typing import Dict, List, Set, Tuple

REPO_ROOT = pathlib.Path(__file__).resolve().parent.parent
RULES_DIR = REPO_ROOT / "app" / "entry" / "src" / "main" / "resources" / "rawfile" / "rules"
LICENSES_DIR = REPO_ROOT / "third_party" / "licenses"

PACK_VERSION = "2026.12.18-r1"
BUILT_AT_UTC = "2026-12-18T00:20:00Z"

V2FLY_COMMIT = "a66d7331c93a0268eb9517b57ca288d1e05f9722"
CHINA_IP_COMMIT = "7d63891590b4c2547c00cdaacc9870c8f2f42599"

DOMAIN_LABEL_RE = re.compile(r"^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?(?:\.[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?)*$")


def is_valid_domain_or_tld(value: str) -> bool:
    v = value.strip().lower().rstrip(".")
    if not v or len(v) > 253:
        return False
    return bool(DOMAIN_LABEL_RE.match(v))


def parse_v2fly_file(
    path: pathlib.Path,
    exclude_attrs: Set[str],
    require_no_not_cn: bool = False,
) -> Tuple[Set[str], Set[str]]:
    full_domains: Set[str] = set()
    suffix_domains: Set[str] = set()
    if not path.is_file():
        return full_domains, suffix_domains

    for raw_line in path.read_text(encoding="utf-8").splitlines():
        line = raw_line.split("#", 1)[0].strip()
        if not line or line.startswith("include:"):
            continue
        parts = line.split()
        token = parts[0]
        attrs = {p[1:].lower() for p in parts[1:] if p.startswith("@")}

        if any(a in exclude_attrs for a in attrs):
            continue
        if require_no_not_cn and ("!cn" in attrs):
            continue

        if token.startswith("regexp:") or token.startswith("keyword:"):
            continue
        if token.startswith("full:"):
            dom = token[5:].strip().lower().rstrip(".")
            if is_valid_domain_or_tld(dom):
                full_domains.add(dom)
        elif token.startswith("domain:"):
            dom = token[7:].strip().lower().rstrip(".")
            if is_valid_domain_or_tld(dom):
                suffix_domains.add(dom)
        else:
            dom = token.strip().lower().rstrip(".")
            if is_valid_domain_or_tld(dom):
                suffix_domains.add(dom)
    return full_domains, suffix_domains


def parse_cidr_file(path: pathlib.Path, expected_version: int) -> List[str]:
    cidrs: List[str] = []
    seen: Set[str] = set()
    for raw_line in path.read_text(encoding="utf-8").splitlines():
        line = raw_line.split("#", 1)[0].strip()
        if not line:
            continue
        net = ipaddress.ip_network(line, strict=False)
        if net.version != expected_version:
            continue
        norm = str(net)
        if norm not in seen:
            seen.add(norm)
            cidrs.append(norm)
    return cidrs


def fold_redundant_suffixes(suffixes: Set[str], fulls: Set[str]) -> Tuple[List[str], List[str]]:
    """Removes subdomains already covered by a shorter suffix to keep rule files compact and fast."""
    ordered = sorted(suffixes, key=lambda d: (d.count("."), d))
    kept_suffixes: Set[str] = set()
    for dom in ordered:
        labels = dom.split(".")
        covered = False
        for i in range(1, len(labels)):
            parent = ".".join(labels[i:])
            if parent in kept_suffixes:
                covered = True
                break
        if not covered:
            kept_suffixes.add(dom)

    kept_fulls: Set[str] = set()
    for dom in fulls:
        if dom in kept_suffixes:
            continue
        labels = dom.split(".")
        covered = False
        for i in range(1, len(labels)):
            parent = ".".join(labels[i:])
            if parent in kept_suffixes:
                covered = True
                break
        if not covered:
            kept_fulls.add(dom)

    return sorted(kept_fulls), sorted(kept_suffixes)


def sha256_bytes(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def build_service_groups(upstream_dir: pathlib.Path) -> dict:
    oa_full, oa_suf = parse_v2fly_file(upstream_dir / "openai.txt", exclude_attrs={"ads", "telemetry", "cn"})
    gm_full, gm_suf = parse_v2fly_file(upstream_dir / "google-deepmind.txt", exclude_attrs={"ads", "telemetry", "cn"})
    yt_full, yt_suf = parse_v2fly_file(upstream_dir / "youtube.txt", exclude_attrs={"ads", "telemetry", "cn"})
    gg_full, gg_suf = parse_v2fly_file(upstream_dir / "google.txt", exclude_attrs={"ads", "telemetry", "cn"})

    # Organize OpenAI domains cleanly across 3 expandable sub-items while preserving complete v2fly MIT coverage.
    oa_web_suf = sorted({"chatgpt.com", "chat.com", "chatgpt.site", "searchgpt.com", "sora.com"} & (oa_suf | {"chatgpt.com", "chat.com", "chatgpt.site", "searchgpt.com", "sora.com"}))
    oa_core_suf = sorted({"openai.com", "openai.org", "openaifoundation.org", "openaimerge.com", "crixet.com"} | {
        d for d in oa_suf if d not in set(oa_web_suf) and not d.endswith("livekit.cloud") and "cdn" not in d and d not in {"oaistatic.com", "oaiusercontent.com", "oaistatsig.com"}
    })
    oa_asset_suf = sorted({"oaistatic.com", "oaiusercontent.com", "oaistatsig.com", "openai.com.cdn.cloudflare.net", "chatgpt.livekit.cloud", "host.livekit.cloud", "turn.livekit.cloud"} | {
        d for d in oa_suf if d.endswith("livekit.cloud") or "cdn" in d or d in {"oaistatic.com", "oaiusercontent.com", "oaistatsig.com"}
    })
    oa_asset_full = sorted(oa_full | {"auth0.openai.com"})

    # Google sub-services: complete coverage across Gemini, Search, Gmail, YouTube, Maps, Photos,
    # Drive, Docs/Sheets/Slides, Calendar, Translate, Meet, and Account & Required Assets.
    gemini_suf = sorted(gm_suf | {
        "gemini.google.com", "gemini.google", "gemini.gstatic.com", "bard.google.com",
        "aistudio.google.com", "ai.studio", "makersuite.google.com", "generativelanguage.googleapis.com",
        "deepmind.com", "deepmind.google", "notebooklm.google.com", "notebooklm.google",
        "labs.google", "labs.google.com", "g.ai", "gemma.ai"
    })
    gemini_full = sorted(gm_full | {"ai.google.dev"})

    search_suf = sorted({
        "google.com", "google.com.hk", "google.co.jp", "google.co.uk", "google.de", "google.fr",
        "google.ca", "google.com.sg", "google.com.tw", "google.com.au", "google.co.kr",
        "g.co", "goo.gl", "google.dev", "scholar.google.com", "news.google.com", "trends.google.com",
        "books.google.com", "patents.google.com"
    })
    gmail_suf = sorted({
        "mail.google.com", "gmail.com", "googlemail.com", "inbox.google.com",
        "mail-attachment.googleusercontent.com", "smtp.gmail.com", "imap.gmail.com", "pop.gmail.com"
    })
    yt_full_clean, yt_suf_clean = fold_redundant_suffixes(yt_suf | {"youtube.com", "youtu.be", "yt.be", "googlevideo.com", "ytimg.com", "ggpht.com", "youtubei.googleapis.com", "youtube.googleapis.com", "youtube-nocookie.com"}, yt_full | {"yt3.googleusercontent.com"})

    maps_suf = sorted({
        "maps.google.com", "maps.googleapis.com", "maps.gstatic.com", "earth.google.com",
        "streetviewpixels-pa.googleapis.com", "waze.com", "khms0.google.com", "khms1.google.com",
        "mt0.google.com", "mt1.google.com", "mt2.google.com", "mt3.google.com"
    })
    photos_suf = sorted({
        "photos.google.com", "photos.googleapis.com", "photosdata-pa.googleapis.com",
        "photoslibrary.googleapis.com", "picasaweb.google.com", "picasa.com"
    })
    photos_full = sorted({
        "lh3.googleusercontent.com", "lh4.googleusercontent.com",
        "lh5.googleusercontent.com", "lh6.googleusercontent.com"
    })
    drive_suf = sorted({
        "drive.google.com", "drive.usercontent.google.com", "drivefrontend-pa.clients6.google.com",
        "clients6.google.com", "storage.googleapis.com", "storage.cloud.google.com"
    })
    workspace_suf = sorted({
        "docs.google.com", "sheets.google.com", "slides.google.com", "forms.google.com",
        "drawings.google.com", "sites.google.com", "keep.google.com", "contacts.google.com",
        "docs.new", "sheets.new", "slides.new", "forms.new", "workspace.google.com"
    })
    calendar_suf = sorted({
        "calendar.google.com", "calendar.app.google", "cal.new", "tasks.google.com"
    })
    translate_suf = sorted({
        "translate.google.com", "translate.googleapis.com", "translate-pa.googleapis.com", "translate.goog"
    })
    meet_suf = sorted({
        "meet.google.com", "meet.new", "meetings.googleapis.com",
        "stun.l.google.com", "stun1.l.google.com", "stun2.l.google.com", "stun3.l.google.com", "stun4.l.google.com"
    })

    # Core Google account, auth, OAuth, API, CDN, fonts, gstatic, and DoH/DoT resolvers
    account_asset_suf = sorted({
        "accounts.google.com", "myaccount.google.com", "oauth2.googleapis.com", "apis.google.com",
        "googleapis.com", "gstatic.com", "googleusercontent.com", "goog", "google",
        "gvt0.com", "gvt1.com", "gvt2.com", "gvt3.com", "g.page", "1e100.net",
        "dns.google", "dns.google.com", "pki.goog", "recaptcha.net", "withgoogle.com",
        "firebaseio.com", "web.app", "firebaseapp.com"
    } | ({d for d in gg_suf if d in {"googleblog.com", "googlezip.net", "gstatic.com", "googleusercontent.com", "googleapis.com", "appspot.com", "blogspot.com", "ggpht.com", "gstatic.com", "android.com", "chromium.org", "chrome.com"}}))
    account_asset_ips = [
        "8.8.8.8/32",
        "8.8.4.4/32",
        "2001:4860:4860::8888/128",
        "2001:4860:4860::8844/128",
    ]

    return {
        "schemaVersion": 1,
        "packVersion": PACK_VERSION,
        "groups": [
            {
                "id": "group_openai",
                "titleZh": "ChatGPT / OpenAI",
                "subtitleZh": "网页对话、API、静态资源与语音服务（按域名与分流 DNS 生效）",
                "iconKey": "svc_openai",
                "category": "ai_tools",
                "requiresSharedContainerNotice": True,
                "sharedContainerNoticeZh": "ChatGPT 在鸿蒙侧通常通过华为浏览器或共享容器访问；启用本服务组后，仅命中 OpenAI 相关域名走代理，共享容器中的其他国内网页仍按直连策略处理。",
                "services": [
                    {
                        "id": "openai_chatgpt_web",
                        "groupId": "group_openai",
                        "titleZh": "ChatGPT 网页与对话",
                        "subtitleZh": "主站对话、SearchGPT 与 Sora 网页入口",
                        "iconKey": "svc_openai",
                        "accessForm": "web_or_shared_container",
                        "domains": [],
                        "domainSuffixes": oa_web_suf,
                        "ipCidrs": [],
                        "dependencyServiceIds": ["openai_assets_voice"],
                        "sharedCdnNoteZh": "部分入口依托 Cloudflare 边缘节点；若浏览器开启独立加密 DNS（DoH）+ ECH 隐藏 SNI，纯域名规则可能无法识别。"
                    },
                    {
                        "id": "openai_api_core",
                        "groupId": "group_openai",
                        "titleZh": "OpenAI 核心与 API",
                        "subtitleZh": "OpenAI 主域、认证接口与开发者 API",
                        "iconKey": "svc_openai",
                        "accessForm": "web_or_shared_container",
                        "domains": [],
                        "domainSuffixes": oa_core_suf,
                        "ipCidrs": [],
                        "dependencyServiceIds": ["openai_assets_voice"],
                        "sharedCdnNoteZh": ""
                    },
                    {
                        "id": "openai_assets_voice",
                        "groupId": "group_openai",
                        "titleZh": "静态资源、CDN 与实时语音",
                        "subtitleZh": "对话附件、前端脚本与 LiveKit 语音通道",
                        "iconKey": "svc_openai",
                        "accessForm": "web_or_shared_container",
                        "domains": oa_asset_full,
                        "domainSuffixes": oa_asset_suf,
                        "ipCidrs": [],
                        "dependencyServiceIds": [],
                        "sharedCdnNoteZh": "依赖 Azure / Cloudflare CDN 资源域名；勾选 ChatGPT 主服务时会自动联动本必要资源项。"
                    }
                ]
            },
            {
                "id": "group_google",
                "titleZh": "Google 全家桶",
                "subtitleZh": "涵盖 Gemini、搜索、Gmail、YouTube、地图、相册、Drive、文档/表格/演示、日历、翻译、Meet 与账号资源",
                "iconKey": "svc_google",
                "category": "google_suite",
                "requiresSharedContainerNotice": True,
                "sharedContainerNoticeZh": "Google 各项服务在鸿蒙上多通过华为浏览器、PWA 或兼容共享容器访问；启用后会按域名与分流 DNS 路由所选服务，并自动联动 Google 账号与必要基础资源。",
                "services": [
                    {
                        "id": "google_gemini",
                        "groupId": "group_google",
                        "titleZh": "Gemini 与 AI Studio",
                        "subtitleZh": "Gemini 对话、AI Studio、NotebookLM 与 DeepMind",
                        "iconKey": "svc_gemini",
                        "accessForm": "web_or_shared_container",
                        "domains": gemini_full,
                        "domainSuffixes": gemini_suf,
                        "ipCidrs": [],
                        "dependencyServiceIds": ["google_account_assets"],
                        "sharedCdnNoteZh": "依赖 Google 账号登录与 gstatic/googleapis 资源。"
                    },
                    {
                        "id": "google_search",
                        "groupId": "group_google",
                        "titleZh": "Google 搜索",
                        "subtitleZh": "网页搜索、学术搜索、新闻与趋势",
                        "iconKey": "svc_google_search",
                        "accessForm": "web_or_shared_container",
                        "domains": [],
                        "domainSuffixes": search_suf,
                        "ipCidrs": [],
                        "dependencyServiceIds": ["google_account_assets"],
                        "sharedCdnNoteZh": ""
                    },
                    {
                        "id": "google_gmail",
                        "groupId": "group_google",
                        "titleZh": "Gmail 邮件",
                        "subtitleZh": "Gmail 网页与 SMTP/IMAP/附件服务",
                        "iconKey": "svc_gmail",
                        "accessForm": "web_or_shared_container",
                        "domains": [],
                        "domainSuffixes": gmail_suf,
                        "ipCidrs": [],
                        "dependencyServiceIds": ["google_account_assets"],
                        "sharedCdnNoteZh": "支持网页与支持 IMAP/SMTP 端口转发的邮件客户端。"
                    },
                    {
                        "id": "google_youtube",
                        "groupId": "group_google",
                        "titleZh": "YouTube 视频",
                        "subtitleZh": "YouTube 主站、音视频流（googlevideo）与封面资源",
                        "iconKey": "svc_youtube",
                        "accessForm": "web_or_shared_container",
                        "domains": yt_full_clean,
                        "domainSuffixes": yt_suf_clean,
                        "ipCidrs": [],
                        "dependencyServiceIds": ["google_account_assets"],
                        "sharedCdnNoteZh": "QUIC/HTTP3 与视频流域名（googlevideo.com）均已纳入规则。"
                    },
                    {
                        "id": "google_maps",
                        "groupId": "group_google",
                        "titleZh": "Google 地图",
                        "subtitleZh": "地图瓦片、路线查询、街景与 Earth",
                        "iconKey": "svc_google_maps",
                        "accessForm": "web_or_shared_container",
                        "domains": [],
                        "domainSuffixes": maps_suf,
                        "ipCidrs": [],
                        "dependencyServiceIds": ["google_account_assets"],
                        "sharedCdnNoteZh": ""
                    },
                    {
                        "id": "google_photos",
                        "groupId": "group_google",
                        "titleZh": "Google 相册",
                        "subtitleZh": "云端相册浏览、缩略图与照片同步接口",
                        "iconKey": "svc_google_photos",
                        "accessForm": "web_or_shared_container",
                        "domains": photos_full,
                        "domainSuffixes": photos_suf,
                        "ipCidrs": [],
                        "dependencyServiceIds": ["google_account_assets"],
                        "sharedCdnNoteZh": ""
                    },
                    {
                        "id": "google_drive",
                        "groupId": "group_google",
                        "titleZh": "Google Drive 云盘",
                        "subtitleZh": "云端硬盘文件浏览、下载与对象存储",
                        "iconKey": "svc_google_drive",
                        "accessForm": "web_or_shared_container",
                        "domains": [],
                        "domainSuffixes": drive_suf,
                        "ipCidrs": [],
                        "dependencyServiceIds": ["google_account_assets"],
                        "sharedCdnNoteZh": ""
                    },
                    {
                        "id": "google_workspace_docs",
                        "groupId": "group_google",
                        "titleZh": "Google 文档 / 表格 / 演示",
                        "subtitleZh": "Docs、Sheets、Slides、Forms 与 Workspace 协作",
                        "iconKey": "svc_google_docs",
                        "accessForm": "web_or_shared_container",
                        "domains": [],
                        "domainSuffixes": workspace_suf,
                        "ipCidrs": [],
                        "dependencyServiceIds": ["google_account_assets"],
                        "sharedCdnNoteZh": ""
                    },
                    {
                        "id": "google_calendar",
                        "groupId": "group_google",
                        "titleZh": "Google 日历",
                        "subtitleZh": "日历行程与 Tasks 同步",
                        "iconKey": "svc_google_calendar",
                        "accessForm": "web_or_shared_container",
                        "domains": [],
                        "domainSuffixes": calendar_suf,
                        "ipCidrs": [],
                        "dependencyServiceIds": ["google_account_assets"],
                        "sharedCdnNoteZh": ""
                    },
                    {
                        "id": "google_translate",
                        "groupId": "group_google",
                        "titleZh": "Google 翻译",
                        "subtitleZh": "网页翻译与文本/接口服务",
                        "iconKey": "svc_google_translate",
                        "accessForm": "web_or_shared_container",
                        "domains": [],
                        "domainSuffixes": translate_suf,
                        "ipCidrs": [],
                        "dependencyServiceIds": ["google_account_assets"],
                        "sharedCdnNoteZh": ""
                    },
                    {
                        "id": "google_meet",
                        "groupId": "group_google",
                        "titleZh": "Google Meet 会议",
                        "subtitleZh": "视频会议信令与 STUN 连通域名",
                        "iconKey": "svc_google_meet",
                        "accessForm": "web_or_shared_container",
                        "domains": [],
                        "domainSuffixes": meet_suf,
                        "ipCidrs": [],
                        "dependencyServiceIds": ["google_account_assets"],
                        "sharedCdnNoteZh": "音视频实时媒体流依赖节点 UDP 转发支持。"
                    },
                    {
                        "id": "google_account_assets",
                        "groupId": "group_google",
                        "titleZh": "Google 账号与必要基础资源",
                        "subtitleZh": "登录鉴权、OAuth、gstatic/googleapis 静态资源与 Google DoH",
                        "iconKey": "svc_google",
                        "accessForm": "web_or_shared_container",
                        "domains": [],
                        "domainSuffixes": account_asset_suf,
                        "ipCidrs": account_asset_ips,
                        "dependencyServiceIds": [],
                        "sharedCdnNoteZh": "作为任意 Google 子服务的必要依赖项自动联动；其中 googleapis.com/gstatic.com 为多站点共享前端资源域名。"
                    }
                ]
            },
            {
                "id": "group_overseas_apps",
                "titleZh": "常用境外通讯与开发服务",
                "subtitleZh": "独立域名隔离规则：WhatsApp（不联动 Meta/Facebook/Instagram）、Telegram、GitHub",
                "iconKey": "app_whatsapp",
                "category": "overseas_apps",
                "requiresSharedContainerNotice": True,
                "sharedContainerNoticeZh": "经华为浏览器/共享容器访问网页版或原生客户端已纳入隧道时，仅命中以下独立服务域名走代理，不波及同厂商其他无关站点。",
                "services": [
                    {
                        "id": "whatsapp_core",
                        "groupId": "group_overseas_apps",
                        "titleZh": "WhatsApp（独立隔离规则）",
                        "subtitleZh": "仅覆盖 whatsapp.com / whatsapp.net / wa.me，不波及 Facebook / Instagram / Meta 其余域名",
                        "iconKey": "app_whatsapp",
                        "accessForm": "web_or_shared_container",
                        "domains": [],
                        "domainSuffixes": ["g.whatsapp.net", "wa.me", "web.whatsapp.com", "whatsapp.com", "whatsapp.net"],
                        "ipCidrs": [],
                        "dependencyServiceIds": [],
                        "sharedCdnNoteZh": "明确区分 WhatsApp 普通版、WhatsApp Business 商业版、网页版（web.whatsapp.com）与共享容器；商业版独立客户端需单独核验真实 bundleName 后才可按应用级隔离。"
                    },
                    {
                        "id": "telegram_core",
                        "groupId": "group_overseas_apps",
                        "titleZh": "Telegram（消息与媒体）",
                        "subtitleZh": "Telegram 官方域名与核心数据中心地址段",
                        "iconKey": "svc_smart",
                        "accessForm": "web_or_shared_container",
                        "domains": [],
                        "domainSuffixes": ["t.me", "tdesktop.com", "telegra.ph", "telegram.org", "telesco.pe", "tg.dev", "tx.me"],
                        "ipCidrs": [
                            "91.108.4.0/22",
                            "91.108.8.0/22",
                            "91.108.12.0/22",
                            "91.108.16.0/22",
                            "91.108.20.0/22",
                            "91.108.56.0/22",
                            "149.154.160.0/20",
                            "2001:67c:4e8::/48",
                            "2001:b28:f23d::/48",
                            "2001:b28:f23f::/48"
                        ],
                        "dependencyServiceIds": [],
                        "sharedCdnNoteZh": "包含 Telegram 官方直连 IP 段以适配 MTProto 直连流量。"
                    },
                    {
                        "id": "github_core",
                        "groupId": "group_overseas_apps",
                        "titleZh": "GitHub 开发与代码托管",
                        "subtitleZh": "主站、Raw 内容、静态资源与容器镜像",
                        "iconKey": "svc_smart",
                        "accessForm": "web_or_shared_container",
                        "domains": [],
                        "domainSuffixes": ["ghcr.io", "github.com", "github.dev", "github.io", "githubassets.com", "githubusercontent.com"],
                        "ipCidrs": [],
                        "dependencyServiceIds": [],
                        "sharedCdnNoteZh": "仅覆盖 GitHub 相关域名，不影响国内代码托管平台。"
                    }
                ]
            }
        ]
    }


def collect_overseas_exclusion_domains(service_groups_doc: dict) -> Set[str]:
    out: Set[str] = set()
    for grp in service_groups_doc["groups"]:
        for svc in grp["services"]:
            for d in svc["domains"]:
                out.add(d.lower())
            for d in svc["domainSuffixes"]:
                out.add(d.lower())
    return out


def build_pack(upstream_dir: pathlib.Path) -> None:
    RULES_DIR.mkdir(parents=True, exist_ok=True)
    LICENSES_DIR.mkdir(parents=True, exist_ok=True)

    # Copy MIT upstream licenses cleanly into third_party/licenses/
    for src_name, dst_name in (
        ("v2fly-LICENSE", "v2fly-domain-list-community-MIT.txt"),
        ("china-operator-ip-LICENSE", "gaoyifan-china-operator-ip-MIT.txt"),
    ):
        src = upstream_dir / src_name
        if src.is_file():
            (LICENSES_DIR / dst_name).write_bytes(src.read_bytes())

    # 1. Build structured service_groups.json
    service_groups_doc = build_service_groups(upstream_dir)
    overseas_reserved = collect_overseas_exclusion_domains(service_groups_doc)

    # 2. Build CN direct domains (sing-box PlainRuleSet v3)
    cn_full: Set[str] = set()
    cn_suf: Set[str] = set()

    cn_files = [
        upstream_dir / "tld-cn.txt",
        upstream_dir / "geolocation-cn.txt",
    ] + sorted(upstream_dir.glob("cn_*.txt"))

    for f in cn_files:
        ff, sf = parse_v2fly_file(f, exclude_attrs={"ads", "!cn"}, require_no_not_cn=True)
        cn_full |= ff
        cn_suf |= sf

    # Guarantee essential domestic TLDs, HarmonyOS/Huawei cloud, and domestic DoH/DoT resolvers
    essential_cn_suffixes = {
        "cn", "xn--fiqs8s", "xn--fiqz9s",
        "dns.alidns.com", "alidns.com", "doh.pub", "dot.pub", "doh.360.cn", "dns.233py.com",
        "huawei.com", "hicloud.com", "harmonyos.com", "dbankcdn.com", "vmall.com",
        "qq.com", "weixin.qq.com", "wechat.com", "tencent.com", "gtimg.com",
        "taobao.com", "tmall.com", "alipay.com", "alicdn.com", "aliyun.com", "alibaba.com",
        "baidu.com", "bdstatic.com", "bcebos.com",
        "bilibili.com", "hdslb.com", "bilivideo.com",
        "jd.com", "360buyimg.com", "meituan.com", "dianping.com", "pinduoduo.com",
        "douyin.com", "bytedance.com", "byteimg.com", "toutiao.com",
        "163.com", "126.com", "netease.com", "weibo.com", "sina.com.cn", "zhihu.com", "douban.com",
        "xiaomi.com", "mi.com", "miui.com",
        "12306.cn", "cmbchina.com", "icbc.com.cn", "ccb.com", "abchina.com", "boc.cn", "unionpay.com",
    }
    cn_suf |= essential_cn_suffixes

    # Strip any domain overlapping our designated overseas service groups (e.g., google.cn / googleapis)
    cn_suf = {d for d in cn_suf if d not in overseas_reserved and not d.endswith(".google.com") and not d.endswith(".openai.com")}
    cn_full = {d for d in cn_full if d not in overseas_reserved and not d.endswith(".google.com") and not d.endswith(".openai.com")}

    kept_cn_full, kept_cn_suf = fold_redundant_suffixes(cn_suf, cn_full)

    cn_domains_rule: Dict[str, List[str]] = {"domain_suffix": kept_cn_suf}
    if kept_cn_full:
        cn_domains_rule["domain"] = kept_cn_full
    cn_domains_doc = {
        "version": 3,
        "rules": [cn_domains_rule],
    }

    # 3. Build CN IPv4 + IPv6 CIDRs (sing-box PlainRuleSet v3)
    cn_v4 = parse_cidr_file(upstream_dir / "china_v4.txt", expected_version=4)
    cn_v6 = parse_cidr_file(upstream_dir / "china_v6.txt", expected_version=6)
    if len(cn_v4) < 1000 or len(cn_v6) < 300:
        raise RuntimeError(f"Unexpectedly small CN CIDR dataset: ipv4={len(cn_v4)}, ipv6={len(cn_v6)}")

    cn_ip_doc = {
        "version": 3,
        "rules": [
            {
                "ip_cidr": cn_v4 + cn_v6,
            }
        ],
    }

    # Serialize deterministically (compact JSON for fast HarmonyOS rawfile & sing-box parsing)
    file_payloads: Dict[str, bytes] = {
        "cn_domains.json": (json.dumps(cn_domains_doc, ensure_ascii=False, separators=(",", ":")) + "\n").encode("utf-8"),
        "cn_ip.json": (json.dumps(cn_ip_doc, ensure_ascii=False, separators=(",", ":")) + "\n").encode("utf-8"),
        "service_groups.json": (json.dumps(service_groups_doc, ensure_ascii=False, indent=2) + "\n").encode("utf-8"),
    }

    files_meta: List[dict] = []
    for fname, raw in file_payloads.items():
        (RULES_DIR / fname).write_bytes(raw)
        files_meta.append({
            "name": fname,
            "sizeBytes": len(raw),
            "sha256": sha256_bytes(raw),
        })

    manifest = {
        "schemaVersion": 1,
        "packVersion": PACK_VERSION,
        "builtAtUtc": BUILT_AT_UTC,
        "singBoxRuleSetVersion": 3,
        "upstreams": [
            {
                "name": "v2fly/domain-list-community",
                "repository": "https://github.com/v2fly/domain-list-community",
                "commitSha": V2FLY_COMMIT,
                "license": "MIT",
                "usage": "CN direct domains (tld-cn, geolocation-cn, major domestic services) and OpenAI/Google/YouTube service domain rules"
            },
            {
                "name": "gaoyifan/china-operator-ip",
                "repository": "https://github.com/gaoyifan/china-operator-ip",
                "commitSha": CHINA_IP_COMMIT,
                "license": "MIT",
                "usage": "BGP-verified China mainland IPv4 (china.txt) and IPv6 (china6.txt) CIDR blocks"
            }
        ],
        "stats": {
            "cnDomainSuffixCount": len(kept_cn_suf),
            "cnDomainFullCount": len(kept_cn_full),
            "cnIpv4CidrCount": len(cn_v4),
            "cnIpv6CidrCount": len(cn_v6),
            "serviceGroupCount": len(service_groups_doc["groups"]),
            "serviceItemCount": sum(len(g["services"]) for g in service_groups_doc["groups"]),
        },
        "files": files_meta,
    }
    (RULES_DIR / "manifest.json").write_text(
        json.dumps(manifest, ensure_ascii=False, indent=2) + "\n",
        encoding="utf-8",
    )
    print(f"BUILT LINKFLOW RULE PACK {PACK_VERSION}: {json.dumps(manifest['stats'], ensure_ascii=False)}")


def verify_pack() -> int:
    errors: List[str] = []
    manifest_path = RULES_DIR / "manifest.json"
    if not manifest_path.is_file():
        print(f"VERIFY FAILED: missing {manifest_path}")
        return 1

    manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
    if manifest.get("schemaVersion") != 1 or manifest.get("singBoxRuleSetVersion") != 3:
        errors.append("manifest schemaVersion/singBoxRuleSetVersion invalid")

    expected_files = {"cn_domains.json", "cn_ip.json", "service_groups.json"}
    seen_files: Set[str] = set()
    for entry in manifest.get("files", []):
        fname = entry.get("name", "")
        seen_files.add(fname)
        fpath = RULES_DIR / fname
        if not fpath.is_file():
            errors.append(f"missing rule file: {fname}")
            continue
        raw = fpath.read_bytes()
        if len(raw) != entry.get("sizeBytes"):
            errors.append(f"size mismatch for {fname}: {len(raw)} != {entry.get('sizeBytes')}")
        actual_sha = sha256_bytes(raw)
        if actual_sha != entry.get("sha256"):
            errors.append(f"sha256 mismatch for {fname}: {actual_sha} != {entry.get('sha256')}")

    missing = expected_files - seen_files
    if missing:
        errors.append(f"manifest missing required files: {sorted(missing)}")

    # Verify PlainRuleSet v3 structure for cn_domains.json and cn_ip.json
    cn_domains = json.loads((RULES_DIR / "cn_domains.json").read_text(encoding="utf-8"))
    if cn_domains.get("version") != 3 or not cn_domains.get("rules"):
        errors.append("cn_domains.json must be sing-box PlainRuleSet version 3 with rules")
    else:
        sufs = set(cn_domains["rules"][0].get("domain_suffix", []))
        def covered_by_suffixes(host: str) -> bool:
            parts = host.split(".")
            for i in range(len(parts)):
                if ".".join(parts[i:]) in sufs:
                    return True
            return False
        for must_cn in ("cn", "qq.com", "taobao.com", "baidu.com", "huawei.com", "dns.alidns.com", "doh.pub"):
            if not covered_by_suffixes(must_cn):
                errors.append(f"cn_domains.json missing essential CN domain coverage: {must_cn}")
        for forbid in ("chatgpt.com", "openai.com", "google.com", "youtube.com", "gemini.google.com"):
            if covered_by_suffixes(forbid):
                errors.append(f"cn_domains.json must NOT match overseas service domain: {forbid}")

    cn_ip = json.loads((RULES_DIR / "cn_ip.json").read_text(encoding="utf-8"))
    if cn_ip.get("version") != 3 or not cn_ip.get("rules"):
        errors.append("cn_ip.json must be sing-box PlainRuleSet version 3 with rules")
    else:
        cidrs = cn_ip["rules"][0].get("ip_cidr", [])
        v4_cnt = 0
        v6_cnt = 0
        for c in cidrs:
            try:
                net = ipaddress.ip_network(c, strict=False)
                if net.version == 4:
                    v4_cnt += 1
                else:
                    v6_cnt += 1
            except ValueError:
                errors.append(f"invalid CIDR in cn_ip.json: {c}")
                break
        if v4_cnt < 1000 or v6_cnt < 300:
            errors.append(f"insufficient CN IPv4/IPv6 coverage: v4={v4_cnt}, v6={v6_cnt}")

    sg = json.loads((RULES_DIR / "service_groups.json").read_text(encoding="utf-8"))
    svc_ids = {s["id"] for g in sg.get("groups", []) for s in g.get("services", [])}
    required_svcs = {
        "openai_chatgpt_web", "openai_api_core", "openai_assets_voice",
        "google_gemini", "google_search", "google_gmail", "google_youtube",
        "google_maps", "google_photos", "google_drive", "google_workspace_docs",
        "google_calendar", "google_translate", "google_meet", "google_account_assets",
        "whatsapp_core", "telegram_core", "github_core",
    }
    missing_svcs = required_svcs - svc_ids
    if missing_svcs:
        errors.append(f"service_groups.json missing required services: {sorted(missing_svcs)}")

    # Verify WhatsApp rule isolation (never spills into Facebook/Instagram/Meta)
    for g in sg.get("groups", []):
        for s in g.get("services", []):
            if s.get("id") == "whatsapp_core":
                sufs = set(s.get("domainSuffixes", []))
                for forbidden in ("facebook.com", "instagram.com", "meta.com", "fbcdn.net"):
                    if forbidden in sufs:
                        errors.append(f"whatsapp_core must NOT contain non-WhatsApp domain: {forbidden}")

    for lic in ("v2fly-domain-list-community-MIT.txt", "gaoyifan-china-operator-ip-MIT.txt"):
        if not (LICENSES_DIR / lic).is_file():
            errors.append(f"missing MIT license file: third_party/licenses/{lic}")

    if errors:
        print("RULE PACK VERIFY FAILED:")
        for e in errors:
            print(f"  - {e}")
        return 1

    print(
        f"RULE PACK VERIFY PASSED: version={manifest['packVersion']} "
        f"cnDomains={manifest['stats']['cnDomainSuffixCount']}+{manifest['stats']['cnDomainFullCount']} "
        f"cnIPv4={manifest['stats']['cnIpv4CidrCount']} cnIPv6={manifest['stats']['cnIpv6CidrCount']} "
        f"services={manifest['stats']['serviceItemCount']}"
    )
    return 0


def refresh_services_only() -> None:
    """Updates service_groups.json in-place (preserving existing verified MIT cn_domains.json & cn_ip.json)
    and recomputes manifest.json stats and SHA-256 checksums offline."""
    manifest_path = RULES_DIR / "manifest.json"
    sg_path = RULES_DIR / "service_groups.json"
    if not manifest_path.is_file() or not sg_path.is_file():
        raise RuntimeError("Cannot refresh services without existing manifest.json and service_groups.json")

    manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
    existing_sg = json.loads(sg_path.read_text(encoding="utf-8"))
    fresh_sg = build_service_groups(pathlib.Path("/nonexistent_offline_placeholder"))

    # Preserve existing OpenAI & Google groups (built from pinned v2fly upstream) and append/update group_overseas_apps
    preserved_groups = [g for g in existing_sg.get("groups", []) if g.get("id") != "group_overseas_apps"]
    overseas_groups = [g for g in fresh_sg.get("groups", []) if g.get("id") == "group_overseas_apps"]
    merged_sg = {
        "schemaVersion": existing_sg.get("schemaVersion", 1),
        "packVersion": existing_sg.get("packVersion", PACK_VERSION),
        "groups": preserved_groups + overseas_groups,
    }
    sg_bytes = (json.dumps(merged_sg, ensure_ascii=False, indent=2) + "\n").encode("utf-8")
    sg_path.write_bytes(sg_bytes)

    manifest["stats"]["serviceGroupCount"] = len(merged_sg["groups"])
    manifest["stats"]["serviceItemCount"] = sum(len(g["services"]) for g in merged_sg["groups"])
    new_files = []
    for entry in manifest.get("files", []):
        fname = entry["name"]
        raw = (RULES_DIR / fname).read_bytes()
        new_files.append({
            "name": fname,
            "sizeBytes": len(raw),
            "sha256": sha256_bytes(raw),
        })
    manifest["files"] = new_files
    manifest_path.write_text(json.dumps(manifest, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    print(f"REFRESHED SERVICES OFFLINE: groups={manifest['stats']['serviceGroupCount']} services={manifest['stats']['serviceItemCount']}")


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--upstream-dir", type=pathlib.Path, default=None)
    parser.add_argument("--refresh-services-only", action="store_true")
    parser.add_argument("--verify", action="store_true")
    args = parser.parse_args()

    if args.upstream_dir is not None:
        build_pack(args.upstream_dir)
    elif args.refresh_services_only:
        refresh_services_only()
    if args.verify or args.upstream_dir is not None or args.refresh_services_only:
        return verify_pack()
    parser.print_help()
    return 1


if __name__ == "__main__":
    sys.exit(main())
