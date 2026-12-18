#!/usr/bin/env python3
"""
Builds and verifies the offline versioned LinkFlow smart-routing rule pack
for sing-box v1.14.9 (GPL-3.0-or-later) from MIT-licensed upstream datasets:
  1. v2fly/domain-list-community (MIT License)
  2. gaoyifan/china-operator-ip (MIT License)

Outputs to app/entry/src/main/resources/rawfile/rules/:
  - cn_domains.json      (sing-box PlainRuleSet v3: CN direct domains & domestic DoH)
  - cn_ip.json           (sing-box PlainRuleSet v3: BGP-verified CN IPv4 + IPv6 CIDRs)
  - service_groups.json  (structured isolated overseas service groups: OpenAI, Google,
                          Social/Community, Messaging, Media/Music, AI, Work/Dev, Commerce/Knowledge)
  - manifest.json        (version, pinned upstream SHAs, MIT notices, counts, SHA-256)

Also generates app/entry/src/main/ets/core/BuiltinServiceGroupsData.ets so runtime
fallback rules stay 100% in parity with rawfile/rules/service_groups.json.

Usage:
  python3 scripts/build_routing_rule_pack.py --upstream-dir /tmp/lf_upstream
  python3 scripts/build_routing_rule_pack.py --refresh-services-only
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
SMART_ROUTING_RULES_ETS = REPO_ROOT / "app" / "entry" / "src" / "main" / "ets" / "core" / "SmartRoutingRules.ets"
BEGIN_MARKER = "  // BEGIN_GENERATED_BUILTIN_SERVICE_GROUPS"
END_MARKER = "  // END_GENERATED_BUILTIN_SERVICE_GROUPS"

PACK_VERSION = "2026.12.18-r3"
BUILT_AT_UTC = "2026-12-18T12:50:00Z"

V2FLY_COMMIT = "a66d7331c93a0268eb9517b57ca288d1e05f9722"
CHINA_IP_COMMIT = "cb6031980f38fc022c47711a9a02b4020e1e52e7"

DOMAIN_LABEL_RE = re.compile(r"^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?(?:\.[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?)*$")

# Generic third-party public CDN suffixes that MUST NEVER be placed in any service's domainSuffixes
# (prevents spilling a single service rule across unrelated websites).
FORBIDDEN_SHARED_PUBLIC_CDNS: Set[str] = {
    "cloudflare.com",
    "cloudflare.net",
    "akamai.net",
    "akamaized.net",
    "cloudfront.net",
    "fastly.net",
    "amazonaws.com",
    "azureedge.net",
    "azurefd.net",
    "cloudinary.com",
    "imgix.net",
    "edgekey.net",
    "edgesuite.net",
}

# Blanket multinational / public-CDN root domains that MUST NOT be added verbatim to cn_domains.json
# (China-localized @cn subdomains such as cn.bing.com or appleid.cdn-apple.com remain allowed).
FORBIDDEN_BLANKET_CN_ROOTS: Set[str] = FORBIDDEN_SHARED_PUBLIC_CDNS | {
    "akamai.com",
    "globalsign.com",
    "recaptcha.net",
    "apple.com",
    "microsoft.com",
    "live.com",
    "bing.com",
    "icloud.com",
    "google.com",
    "gstatic.com",
    "googleapis.com",
    "v2ex.com",
}

# Curated v2fly lists whose explicit @cn-tagged entries represent China mainland CDN / localized endpoints.
SAFE_V2FLY_AT_CN_LISTS: Tuple[str, ...] = (
    "apple",
    "itunes",
    "apple-dev",
    "apple-pki",
    "microsoft",
    "azure",
    "bing",
    "steam",
    "aws-cn",
    "cloudflare-cn",
    "alibabacloud",
    "category-game-platforms-download",
    "category-ntp-cn",
    "category-ip-geo-detect",
    "connectivity-check",
)


def is_valid_domain_or_tld(value: str) -> bool:
    v = value.strip().lower().rstrip(".")
    if not v or len(v) > 253:
        return False
    return bool(DOMAIN_LABEL_RE.match(v))


def is_overseas_protected(dom: str, overseas_reserved: Set[str]) -> bool:
    """Returns True if `dom` equals or is a subdomain of any reserved overseas service domain,
    or equals a forbidden blanket multinational/public-CDN root."""
    norm = dom.strip().lower().rstrip(".")
    if not norm:
        return True
    if norm in FORBIDDEN_BLANKET_CN_ROOTS:
        return True
    parts = norm.split(".")
    for i in range(len(parts)):
        candidate = ".".join(parts[i:])
        if candidate in overseas_reserved:
            return True
    return False


def parse_v2fly_list_raw(
    path: pathlib.Path,
) -> Tuple[List[Tuple[str, Set[str], Set[str]]], List[Tuple[str, str, Set[str]]]]:
    """Parses a single v2fly/domain-list-community list file into (inclusions, entries)."""
    inclusions: List[Tuple[str, Set[str], Set[str]]] = []
    entries: List[Tuple[str, str, Set[str]]] = []
    if not path.is_file():
        return inclusions, entries

    for raw_line in path.read_text(encoding="utf-8").splitlines():
        line = raw_line.split("#", 1)[0].strip()
        if not line:
            continue
        if line.startswith("include:"):
            parts = line[8:].strip().split()
            if not parts:
                continue
            src = parts[0].strip().lower()
            must_attrs: Set[str] = set()
            ban_attrs: Set[str] = set()
            for tok in parts[1:]:
                if tok.startswith("@-"):
                    ban_attrs.add(tok[2:].lower())
                elif tok.startswith("@"):
                    must_attrs.add(tok[1:].lower())
            inclusions.append((src, must_attrs, ban_attrs))
            continue

        parts = line.split()
        token = parts[0]
        attrs = {p[1:].lower() for p in parts[1:] if p.startswith("@")}

        if token.startswith("regexp:") or token.startswith("keyword:"):
            continue
        if token.startswith("full:"):
            dom = token[5:].strip().lower().rstrip(".")
            if is_valid_domain_or_tld(dom):
                entries.append(("full", dom, attrs))
        elif token.startswith("domain:"):
            dom = token[7:].strip().lower().rstrip(".")
            if is_valid_domain_or_tld(dom):
                entries.append(("domain", dom, attrs))
        else:
            dom = token.strip().lower().rstrip(".")
            if is_valid_domain_or_tld(dom):
                entries.append(("domain", dom, attrs))
    return inclusions, entries


def resolve_v2fly_tree(
    data_dir: pathlib.Path,
    list_name: str,
    memo: Dict[str, List[Tuple[str, str, Set[str]]]],
) -> List[Tuple[str, str, Set[str]]]:
    """Recursively resolves a v2fly/domain-list-community list following all `include:`
    directives and `@attr` / `@-attr` attribute filters (matching upstream dlc semantics)."""
    key = list_name.strip().lower()
    if key in memo:
        return memo[key]
    memo[key] = []  # cycle guard
    inclusions, entries = parse_v2fly_list_raw(data_dir / key)
    out: List[Tuple[str, str, Set[str]]] = list(entries)
    for src, must_attrs, ban_attrs in inclusions:
        for kind, dom, attrs in resolve_v2fly_tree(data_dir, src, memo):
            if must_attrs and not must_attrs.issubset(attrs):
                continue
            if ban_attrs and (ban_attrs & attrs):
                continue
            out.append((kind, dom, attrs))
    memo[key] = out
    return out


def parse_v2fly_file(
    path: pathlib.Path,
    exclude_attrs: Set[str],
    require_no_not_cn: bool = False,
) -> Tuple[Set[str], Set[str]]:
    full_domains: Set[str] = set()
    suffix_domains: Set[str] = set()
    if not path.is_file():
        return full_domains, suffix_domains

    _, entries = parse_v2fly_list_raw(path)
    for kind, dom, attrs in entries:
        if any(a in exclude_attrs for a in attrs):
            continue
        if require_no_not_cn and ("!cn" in attrs):
            continue
        if kind == "full":
            full_domains.add(dom)
        else:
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


def build_curated_overseas_groups() -> List[dict]:
    """
    Curated isolated non-spillover overseas website service groups aligned with MIT
    v2fly/domain-list-community domain classifications.

    Strict isolation principles:
    - Separate Facebook, Messenger, Instagram, Threads, and WhatsApp (never blanket Meta!).
    - Separate X/Twitter from Grok/xAI (never mix x.com and grok.com!).
    - Separate TikTok strictly from domestic Douyin/ByteDance domains.
    - Separate Amazon shopping, Prime Video, and Twitch (never blanket amazonaws.com!).
    - Separate Copilot, Outlook, Teams, OneDrive, LinkedIn (never blanket microsoft.com!).
    - Scope Apple Music strictly to Apple Music web/API/streaming hosts (never blanket apple.com!).
    - Never include generic third-party public CDNs (cloudflare.net/akamai.net/cloudfront.net/etc.).
    """
    return [
        {
            "id": "group_social_community",
            "titleZh": "海外社交与社区",
            "subtitleZh": "Facebook、X (Twitter)、Messenger、Instagram、Threads、Reddit、Snapchat、LinkedIn、Pinterest、Bluesky",
            "iconKey": "svc_smart",
            "category": "social_community",
            "requiresSharedContainerNotice": True,
            "sharedContainerNoticeZh": "仅影响浏览器里的对应社交网站，不影响独立 App；各产品按独立域名隔离，避免误波及同厂商其他产品。",
            "services": [
                {
                    "id": "facebook_core",
                    "groupId": "group_social_community",
                    "titleZh": "Facebook 网站",
                    "subtitleZh": "主站、登录、短链与图片视频资源（facebook.com / fb.com / fb.me / fbcdn.net / fbsbx.com）",
                    "iconKey": "app_generic",
                    "accessForm": "web_or_shared_container",
                    "domains": [],
                    "domainSuffixes": [
                        "facebook.com",
                        "facebook.net",
                        "fb.com",
                        "fb.me",
                        "fbcdn.net",
                        "fbsbx.com",
                    ],
                    "ipCidrs": [],
                    "dependencyServiceIds": [],
                    "sharedCdnNoteZh": "仅覆盖 Facebook 网站及核心图片视频资源（fbcdn.net），不自动勾选 Instagram、Threads、WhatsApp 或 Messenger 主站；注：Meta 部分网页媒体共用了 fbcdn.net。"
                },
                {
                    "id": "messenger_core",
                    "groupId": "group_social_community",
                    "titleZh": "Messenger 网站",
                    "subtitleZh": "Facebook Messenger 独立网页聊天气泡与短链（messenger.com / m.me / msngr.com）",
                    "iconKey": "app_generic",
                    "accessForm": "web_or_shared_container",
                    "domains": ["static.xx.fbcdn.net"],
                    "domainSuffixes": ["m.me", "messenger.com", "msngr.com"],
                    "ipCidrs": [],
                    "dependencyServiceIds": [],
                    "sharedCdnNoteZh": "独立于 Facebook 主站与 Signal；Messenger 网页版首次登录可能跳转 facebook.com 验证，如需网页登录可一并启用 Facebook 网站。"
                },
                {
                    "id": "x_twitter_core",
                    "groupId": "group_social_community",
                    "titleZh": "X (Twitter) 网站",
                    "subtitleZh": "主站、旧推特域名、短链 t.co 与图片视频流（x.com / twitter.com / twimg.com）",
                    "iconKey": "app_generic",
                    "accessForm": "web_or_shared_container",
                    "domains": [],
                    "domainSuffixes": [
                        "periscope.tv",
                        "pscp.tv",
                        "t.co",
                        "tweetdeck.com",
                        "twimg.com",
                        "twitter.com",
                        "twttr.com",
                        "x.com",
                    ],
                    "ipCidrs": [],
                    "dependencyServiceIds": [],
                    "sharedCdnNoteZh": "同时覆盖 x.com 与旧域名 twitter.com、短链 t.co 及图片视频 CDN（pbs/video.twimg.com）；不包含独立服务 Grok（grok.com / x.ai）。"
                },
                {
                    "id": "instagram_core",
                    "groupId": "group_social_community",
                    "titleZh": "Instagram 网站",
                    "subtitleZh": "主站、Reels 视频、图片资源与短链（instagram.com / cdninstagram.com / ig.me）",
                    "iconKey": "app_generic",
                    "accessForm": "web_or_shared_container",
                    "domains": [],
                    "domainSuffixes": ["cdninstagram.com", "ig.me", "instagr.am", "instagram.com"],
                    "ipCidrs": [],
                    "dependencyServiceIds": [],
                    "sharedCdnNoteZh": "独立于 Facebook、Threads 与 WhatsApp；不会波及 Meta 其他产品主站。"
                },
                {
                    "id": "threads_core",
                    "groupId": "group_social_community",
                    "titleZh": "Threads 网站",
                    "subtitleZh": "Threads 网页主站与串文浏览（threads.net / threads.com）",
                    "iconKey": "app_generic",
                    "accessForm": "web_or_shared_container",
                    "domains": [],
                    "domainSuffixes": ["threads.com", "threads.net"],
                    "ipCidrs": [],
                    "dependencyServiceIds": [],
                    "sharedCdnNoteZh": "独立于 Instagram 与 Facebook；若网页登录跳转 Instagram 账号或加载图片，可按需同时启用 Instagram 网站。"
                },
                {
                    "id": "reddit_core",
                    "groupId": "group_social_community",
                    "titleZh": "Reddit 网站",
                    "subtitleZh": "主站、登录、图片与视频托管（reddit.com / redd.it / redditmedia.com / redditstatic.com）",
                    "iconKey": "app_generic",
                    "accessForm": "web_or_shared_container",
                    "domains": [],
                    "domainSuffixes": [
                        "redd.it",
                        "reddit.com",
                        "redditinc.com",
                        "redditmedia.com",
                        "redditstatic.com",
                        "redditstatus.com",
                    ],
                    "ipCidrs": [],
                    "dependencyServiceIds": [],
                    "sharedCdnNoteZh": "涵盖主站、旧版 old.reddit.com、图床 i.redd.it 与视频流 v.redd.it，不波及第三方外链站点。"
                },
                {
                    "id": "snapchat_core",
                    "groupId": "group_social_community",
                    "titleZh": "Snapchat 网站",
                    "subtitleZh": "网页版、登录与媒体资源（snapchat.com / snap.com / sc-cdn.net / sc-static.net）",
                    "iconKey": "app_generic",
                    "accessForm": "web_or_shared_container",
                    "domains": [],
                    "domainSuffixes": [
                        "bitmoji.com",
                        "sc-cdn.net",
                        "sc-gw.com",
                        "sc-jpl.com",
                        "sc-prod.net",
                        "sc-static.net",
                        "snap.com",
                        "snapchat.com",
                        "snapkit.co",
                    ],
                    "ipCidrs": [],
                    "dependencyServiceIds": [],
                    "sharedCdnNoteZh": "仅覆盖 Snapchat 及 Bitmoji 网页资源域名。"
                },
                {
                    "id": "linkedin_core",
                    "groupId": "group_social_community",
                    "titleZh": "LinkedIn 领英网站",
                    "subtitleZh": "主站、个人主页、静态资源与短链（linkedin.com / licdn.com / lnkd.in）",
                    "iconKey": "app_generic",
                    "accessForm": "web_or_shared_container",
                    "domains": [],
                    "domainSuffixes": ["licdn.com", "linkedin.com", "lnkd.in", "slideshare.net"],
                    "ipCidrs": [],
                    "dependencyServiceIds": [],
                    "sharedCdnNoteZh": "仅覆盖 LinkedIn 相关域名，不波及微软其他服务。"
                },
                {
                    "id": "pinterest_core",
                    "groupId": "group_social_community",
                    "titleZh": "Pinterest 网站",
                    "subtitleZh": "主站、灵感图库与短链（pinterest.com / pinimg.com / pin.it）",
                    "iconKey": "app_generic",
                    "accessForm": "web_or_shared_container",
                    "domains": [],
                    "domainSuffixes": [
                        "pin.it",
                        "pinimg.com",
                        "pinterest.ca",
                        "pinterest.co.uk",
                        "pinterest.com",
                        "pinterest.de",
                        "pinterest.fr",
                        "pinterest.jp",
                    ],
                    "ipCidrs": [],
                    "dependencyServiceIds": [],
                    "sharedCdnNoteZh": "覆盖主站与 pinimg.com 图片资源。"
                },
                {
                    "id": "bluesky_core",
                    "groupId": "group_social_community",
                    "titleZh": "Bluesky 网站",
                    "subtitleZh": "主站、社交网络与静态资源（bsky.app / bsky.social / bsky.network）",
                    "iconKey": "app_generic",
                    "accessForm": "web_or_shared_container",
                    "domains": [],
                    "domainSuffixes": ["blueskyweb.xyz", "bsky.app", "bsky.network", "bsky.social"],
                    "ipCidrs": [],
                    "dependencyServiceIds": [],
                    "sharedCdnNoteZh": "覆盖 Bluesky 官方主站与 bsky.social / bsky.network 节点。"
                },
            ],
        },
        {
            "id": "group_overseas_apps",
            "titleZh": "海外即时通讯",
            "subtitleZh": "独立域名隔离规则：WhatsApp、Telegram、Signal、Discord、LINE",
            "iconKey": "app_whatsapp",
            "category": "overseas_apps",
            "requiresSharedContainerNotice": True,
            "sharedContainerNoticeZh": "经浏览器访问网页版或原生客户端已纳入范围时，仅命中以下独立通讯域名走 VPN，不波及同厂商其他站点。",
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
                    "sharedCdnNoteZh": "明确区分 WhatsApp 普通版、WhatsApp Business 商业版、网页版（web.whatsapp.com）与共享容器；不波及 Facebook / Instagram / Threads。"
                },
                {
                    "id": "telegram_core",
                    "groupId": "group_overseas_apps",
                    "titleZh": "Telegram 网站与消息",
                    "subtitleZh": "Telegram 网页版、短链与核心数据中心地址段（telegram.org / t.me / telegra.ph）",
                    "iconKey": "svc_smart",
                    "accessForm": "web_or_shared_container",
                    "domains": [],
                    "domainSuffixes": [
                        "t.me",
                        "tdesktop.com",
                        "telegra.ph",
                        "telegram.me",
                        "telegram.org",
                        "telesco.pe",
                        "tg.dev",
                        "tx.me",
                    ],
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
                        "2001:b28:f23f::/48",
                    ],
                    "dependencyServiceIds": [],
                    "sharedCdnNoteZh": "包含 Telegram 官方直连 IP 段以适配 MTProto 直连流量。"
                },
                {
                    "id": "signal_core",
                    "groupId": "group_overseas_apps",
                    "titleZh": "Signal 网站与服务",
                    "subtitleZh": "Signal 官方主站与通讯域名（signal.org / whispersystems.org / signal.me）",
                    "iconKey": "app_generic",
                    "accessForm": "web_or_shared_container",
                    "domains": [],
                    "domainSuffixes": [
                        "signal.art",
                        "signal.group",
                        "signal.link",
                        "signal.me",
                        "signal.org",
                        "signal.tube",
                        "whispersystems.org",
                    ],
                    "ipCidrs": [],
                    "dependencyServiceIds": [],
                    "sharedCdnNoteZh": "独立于 Facebook Messenger；仅覆盖 Signal 官方域名。"
                },
                {
                    "id": "discord_core",
                    "groupId": "group_overseas_apps",
                    "titleZh": "Discord 网站",
                    "subtitleZh": "主站、邀请链接、语音信令与媒体附件（discord.com / discord.gg / discordapp.net）",
                    "iconKey": "app_generic",
                    "accessForm": "web_or_shared_container",
                    "domains": [],
                    "domainSuffixes": [
                        "dis.gd",
                        "discord.co",
                        "discord.com",
                        "discord.gg",
                        "discord.media",
                        "discord.new",
                        "discordapp.com",
                        "discordapp.net",
                        "discordcdn.com",
                        "discordstatus.com",
                    ],
                    "ipCidrs": [],
                    "dependencyServiceIds": [],
                    "sharedCdnNoteZh": "覆盖 Discord 网页版、图片附件与语音信令域名；实时语音依赖节点 UDP 支持。"
                },
                {
                    "id": "line_core",
                    "groupId": "group_overseas_apps",
                    "titleZh": "LINE 网站与服务",
                    "subtitleZh": "主站、贴图媒体与短链（line.me / line-apps.com / line-scdn.net / linecorp.com）",
                    "iconKey": "app_generic",
                    "accessForm": "web_or_shared_container",
                    "domains": [],
                    "domainSuffixes": [
                        "lin.ee",
                        "line-apps.com",
                        "line-cdn.net",
                        "line-scdn.net",
                        "line.me",
                        "linecorp.com",
                    ],
                    "ipCidrs": [],
                    "dependencyServiceIds": [],
                    "sharedCdnNoteZh": "仅覆盖 LINE 相关域名，不影响其他通讯应用。"
                },
            ],
        },
        {
            "id": "group_media_streaming",
            "titleZh": "海外影音与音乐",
            "subtitleZh": "TikTok、Netflix、Twitch、Spotify、Disney+、Prime Video、Apple Music",
            "iconKey": "svc_youtube",
            "category": "media_streaming",
            "requiresSharedContainerNotice": True,
            "sharedContainerNoticeZh": "仅覆盖以下海外流媒体网站的独立域名与音视频流，不波及国内抖音或无关站点。",
            "services": [
                {
                    "id": "tiktok_core",
                    "groupId": "group_media_streaming",
                    "titleZh": "TikTok 国际版网站",
                    "subtitleZh": "国际版主站与视频流（tiktok.com / tiktokv.com / tiktokcdn.com / musical.ly）",
                    "iconKey": "app_generic",
                    "accessForm": "web_or_shared_container",
                    "domains": [],
                    "domainSuffixes": [
                        "ibytedtos.com",
                        "ibyteimg.com",
                        "ipstatp.com",
                        "muscdn.com",
                        "musical.ly",
                        "tik-tokapi.com",
                        "tiktok.com",
                        "tiktokcdn-eu.com",
                        "tiktokcdn-us.com",
                        "tiktokcdn.com",
                        "tiktokv.com",
                        "ttwstatic.com",
                    ],
                    "ipCidrs": [],
                    "dependencyServiceIds": [],
                    "sharedCdnNoteZh": "严格隔离国际版 TikTok 域名，绝不包含国内抖音（douyin.com）或今日头条域名。"
                },
                {
                    "id": "netflix_core",
                    "groupId": "group_media_streaming",
                    "titleZh": "Netflix 网站",
                    "subtitleZh": "主站、视频分片与测速（netflix.com / nflxvideo.net / nflximg.net / fast.com）",
                    "iconKey": "app_generic",
                    "accessForm": "web_or_shared_container",
                    "domains": [],
                    "domainSuffixes": [
                        "fast.com",
                        "netflix.com",
                        "netflix.net",
                        "nflxext.com",
                        "nflximg.com",
                        "nflximg.net",
                        "nflxso.net",
                        "nflxvideo.net",
                    ],
                    "ipCidrs": [],
                    "dependencyServiceIds": [],
                    "sharedCdnNoteZh": "能否解锁地区片库取决于所选 VPN 节点出口地区。"
                },
                {
                    "id": "twitch_core",
                    "groupId": "group_media_streaming",
                    "titleZh": "Twitch 直播网站",
                    "subtitleZh": "直播主站、视频流与封面资源（twitch.tv / ttvnw.net / jtvnw.net / twitchcdn.net）",
                    "iconKey": "app_generic",
                    "accessForm": "web_or_shared_container",
                    "domains": [],
                    "domainSuffixes": [
                        "ext-twitch.tv",
                        "jtvnw.net",
                        "ttvnw.net",
                        "twitch.tv",
                        "twitchcdn.net",
                        "twitchsvc.net",
                    ],
                    "ipCidrs": [],
                    "dependencyServiceIds": [],
                    "sharedCdnNoteZh": "独立于 Amazon 购物与 AWS 云服务。"
                },
                {
                    "id": "spotify_core",
                    "groupId": "group_media_streaming",
                    "titleZh": "Spotify 网站",
                    "subtitleZh": "网页播放器、音频流与封面（spotify.com / scdn.co / spotifycdn.com / spoti.fi）",
                    "iconKey": "app_generic",
                    "accessForm": "web_or_shared_container",
                    "domains": ["audio-ak-spotify-com.akamaized.net"],
                    "domainSuffixes": [
                        "byspotify.com",
                        "pscdn.co",
                        "scdn.co",
                        "spoti.fi",
                        "spotify.com",
                        "spotifycdn.com",
                        "spotifycdn.net",
                    ],
                    "ipCidrs": [],
                    "dependencyServiceIds": [],
                    "sharedCdnNoteZh": "仅精确匹配 Spotify 音频主域与专用加速主机，不扩大到通用 Akamai CDN。"
                },
                {
                    "id": "disney_plus_core",
                    "groupId": "group_media_streaming",
                    "titleZh": "Disney+ 网站",
                    "subtitleZh": "主站、登录鉴权与流媒体分发（disneyplus.com / bamgrid.com / dssott.com）",
                    "iconKey": "app_generic",
                    "accessForm": "web_or_shared_container",
                    "domains": [],
                    "domainSuffixes": [
                        "bamgrid.com",
                        "disney-plus.net",
                        "disneyplus.com",
                        "disneystreaming.com",
                        "dssott.com",
                        "hotstar.com",
                        "starott.com",
                    ],
                    "ipCidrs": [],
                    "dependencyServiceIds": [],
                    "sharedCdnNoteZh": "可用地区片库取决于所选 VPN 节点出口地区。"
                },
                {
                    "id": "prime_video_core",
                    "groupId": "group_media_streaming",
                    "titleZh": "Prime Video 网站",
                    "subtitleZh": "亚马逊流媒体主站与视频分发（primevideo.com / aiv-cdn.net / pv-cdn.net）",
                    "iconKey": "app_generic",
                    "accessForm": "web_or_shared_container",
                    "domains": [],
                    "domainSuffixes": [
                        "aiv-cdn.net",
                        "aiv-delivery.net",
                        "amazonvideo.com",
                        "primevideo.com",
                        "pv-cdn.net",
                    ],
                    "ipCidrs": [],
                    "dependencyServiceIds": [],
                    "sharedCdnNoteZh": "独立于 Amazon 电商主站与 AWS；若网页登录跳转 amazon.com，可按需同时启用 Amazon 网站。"
                },
                {
                    "id": "apple_music_core",
                    "groupId": "group_media_streaming",
                    "titleZh": "Apple Music 网站",
                    "subtitleZh": "网页播放器、音频流与曲库接口（music.apple.com / streamingaudio.itunes.apple.com）",
                    "iconKey": "app_generic",
                    "accessForm": "web_or_shared_container",
                    "domains": [
                        "aod.itunes.apple.com",
                        "audio-ssl.itunes.apple.com",
                        "audio.itunes.apple.com",
                        "is1-ssl.mzstatic.com",
                        "is2-ssl.mzstatic.com",
                        "is3-ssl.mzstatic.com",
                        "is4-ssl.mzstatic.com",
                        "is5-ssl.mzstatic.com",
                        "mvod.itunes.apple.com",
                        "streamingaudio.itunes.apple.com",
                    ],
                    "domainSuffixes": ["music.apple.com"],
                    "ipCidrs": [],
                    "dependencyServiceIds": [],
                    "sharedCdnNoteZh": "严格限定在 Apple Music 专属主机名，不扩大到整个 apple.com 或 iCloud 域名。"
                },
            ],
        },
        {
            "id": "group_ai_services",
            "titleZh": "海外 AI 工具（Claude / Grok / Copilot / Perplexity）",
            "subtitleZh": "独立 AI 网页与对话接口规则（ChatGPT 与 Gemini 见各自专属服务组）",
            "iconKey": "svc_openai",
            "category": "ai_services",
            "requiresSharedContainerNotice": True,
            "sharedContainerNoticeZh": "仅影响浏览器里的对应 AI 网站；各 AI 厂商严格隔离，互不串扰。",
            "services": [
                {
                    "id": "claude_core",
                    "groupId": "group_ai_services",
                    "titleZh": "Claude 网站",
                    "subtitleZh": "Anthropic Claude 对话主站、附件与开发者接口（claude.ai / anthropic.com）",
                    "iconKey": "app_generic",
                    "accessForm": "web_or_shared_container",
                    "domains": [],
                    "domainSuffixes": [
                        "anthropic.com",
                        "clau.de",
                        "claude.ai",
                        "claude.com",
                        "claudeusercontent.com",
                    ],
                    "ipCidrs": [],
                    "dependencyServiceIds": [],
                    "sharedCdnNoteZh": "仅覆盖 Claude / Anthropic 官方域名。"
                },
                {
                    "id": "grok_core",
                    "groupId": "group_ai_services",
                    "titleZh": "Grok (xAI) 网站",
                    "subtitleZh": "Grok 独立网页与 xAI 接口（grok.com / x.ai）",
                    "iconKey": "app_generic",
                    "accessForm": "web_or_shared_container",
                    "domains": [],
                    "domainSuffixes": ["grok.com", "x.ai"],
                    "ipCidrs": [],
                    "dependencyServiceIds": [],
                    "sharedCdnNoteZh": "独立于 X (x.com)；若通过 X 账号登录或站内使用 Grok，可一并启用 X (Twitter) 网站。"
                },
                {
                    "id": "copilot_core",
                    "groupId": "group_ai_services",
                    "titleZh": "Microsoft Copilot 网站",
                    "subtitleZh": "Copilot 网页对话与 GitHub Copilot 接口（copilot.microsoft.com / githubcopilot.com）",
                    "iconKey": "app_generic",
                    "accessForm": "web_or_shared_container",
                    "domains": ["edgeservices.bing.com", "sydney.bing.com"],
                    "domainSuffixes": [
                        "copilot.cloud.microsoft",
                        "copilot.github.com",
                        "copilot.microsoft.com",
                        "githubcopilot.com",
                    ],
                    "ipCidrs": [],
                    "dependencyServiceIds": [],
                    "sharedCdnNoteZh": "仅限定 Copilot 专属子域，不扩大到整个 microsoft.com 或普通必应搜索。"
                },
                {
                    "id": "perplexity_core",
                    "groupId": "group_ai_services",
                    "titleZh": "Perplexity 网站",
                    "subtitleZh": "Perplexity AI 网页搜索与短链（perplexity.ai / pplx.ai）",
                    "iconKey": "app_generic",
                    "accessForm": "web_or_shared_container",
                    "domains": ["pplx-res.cloudinary.com"],
                    "domainSuffixes": ["perplexity.ai", "pplx.ai"],
                    "ipCidrs": [],
                    "dependencyServiceIds": [],
                    "sharedCdnNoteZh": "仅精确覆盖 Perplexity 官方域名与专用图片主机，不扩大到通用 Cloudinary CDN。"
                },
            ],
        },
        {
            "id": "group_work_dev",
            "titleZh": "海外办公、云盘与开发",
            "subtitleZh": "Outlook、Teams、Slack、Zoom、Notion、Dropbox、OneDrive、GitHub、GitLab",
            "iconKey": "svc_smart",
            "category": "work_dev",
            "requiresSharedContainerNotice": True,
            "sharedContainerNoticeZh": "仅覆盖对应办公、云盘与代码托管网站域名，不扩大到整家微软或通用云平台。",
            "services": [
                {
                    "id": "outlook_core",
                    "groupId": "group_work_dev",
                    "titleZh": "Outlook 邮箱网站",
                    "subtitleZh": "Outlook / Hotmail 网页邮箱与附件（outlook.com / outlook.live.com / hotmail.com）",
                    "iconKey": "app_generic",
                    "accessForm": "web_or_shared_container",
                    "domains": ["attachments.office.net", "res.cdn.office.net", "smtp.office365.com"],
                    "domainSuffixes": [
                        "hotmail.com",
                        "outlook.com",
                        "outlook.live.com",
                        "outlook.office.com",
                        "outlook.office365.com",
                    ],
                    "ipCidrs": [],
                    "dependencyServiceIds": [],
                    "sharedCdnNoteZh": "严格限定在 Outlook / Hotmail 邮箱域名，不扩大到整个 microsoft.com 或 OneDrive。"
                },
                {
                    "id": "teams_core",
                    "groupId": "group_work_dev",
                    "titleZh": "Microsoft Teams 网站",
                    "subtitleZh": "Teams 网页协作与会议域名（teams.microsoft.com / teams.live.com / teams.cloud.microsoft）",
                    "iconKey": "app_generic",
                    "accessForm": "web_or_shared_container",
                    "domains": ["statics.teams.cdn.office.net"],
                    "domainSuffixes": [
                        "lync.com",
                        "skype.com",
                        "teams.cdn.office.net",
                        "teams.cloud.microsoft",
                        "teams.live.com",
                        "teams.microsoft.com",
                    ],
                    "ipCidrs": [],
                    "dependencyServiceIds": [],
                    "sharedCdnNoteZh": "仅限定 Teams / Skype 会议相关域名，不扩大到整家微软。"
                },
                {
                    "id": "slack_core",
                    "groupId": "group_work_dev",
                    "titleZh": "Slack 网站",
                    "subtitleZh": "工作区主站、实时消息与文件资源（slack.com / slack-edge.com / slack-files.com）",
                    "iconKey": "app_generic",
                    "accessForm": "web_or_shared_container",
                    "domains": [],
                    "domainSuffixes": [
                        "slack-core.com",
                        "slack-edge.com",
                        "slack-files.com",
                        "slack-imgs.com",
                        "slack-msgs.com",
                        "slack-redir.net",
                        "slack.com",
                        "slackb.com",
                    ],
                    "ipCidrs": [],
                    "dependencyServiceIds": [],
                    "sharedCdnNoteZh": "仅覆盖 Slack 官方工作区与附件域名。"
                },
                {
                    "id": "zoom_core",
                    "groupId": "group_work_dev",
                    "titleZh": "Zoom 会议网站",
                    "subtitleZh": "Zoom 网页会议与静态资源（zoom.us / zoom.com / zoomcdn.com）",
                    "iconKey": "app_generic",
                    "accessForm": "web_or_shared_container",
                    "domains": [],
                    "domainSuffixes": ["zoom.com", "zoom.us", "zoomcdn.com", "zoomgov.com"],
                    "ipCidrs": [],
                    "dependencyServiceIds": [],
                    "sharedCdnNoteZh": "音视频会议流畅度依赖所选节点的 UDP 与低延迟支持。"
                },
                {
                    "id": "notion_core",
                    "groupId": "group_work_dev",
                    "titleZh": "Notion 网站",
                    "subtitleZh": "Notion 网页笔记、站点与静态资源（notion.so / notion.site / notion.com）",
                    "iconKey": "app_generic",
                    "accessForm": "web_or_shared_container",
                    "domains": [],
                    "domainSuffixes": ["notion-static.com", "notion.com", "notion.new", "notion.site", "notion.so"],
                    "ipCidrs": [],
                    "dependencyServiceIds": [],
                    "sharedCdnNoteZh": "仅覆盖 Notion 官方域名。"
                },
                {
                    "id": "dropbox_core",
                    "groupId": "group_work_dev",
                    "titleZh": "Dropbox 云盘网站",
                    "subtitleZh": "网页云盘、下载内容与短链（dropbox.com / dropboxusercontent.com / db.tt）",
                    "iconKey": "app_generic",
                    "accessForm": "web_or_shared_container",
                    "domains": [],
                    "domainSuffixes": [
                        "db.tt",
                        "dropbox.com",
                        "dropboxapi.com",
                        "dropboxbusiness.com",
                        "dropboxstatic.com",
                        "dropboxusercontent.com",
                    ],
                    "ipCidrs": [],
                    "dependencyServiceIds": [],
                    "sharedCdnNoteZh": "仅覆盖 Dropbox 相关域名。"
                },
                {
                    "id": "onedrive_core",
                    "groupId": "group_work_dev",
                    "titleZh": "OneDrive 云盘网站",
                    "subtitleZh": "OneDrive / SharePoint 网页与短链（onedrive.com / onedrive.live.com / 1drv.ms）",
                    "iconKey": "app_generic",
                    "accessForm": "web_or_shared_container",
                    "domains": ["my.microsoftpersonalcontent.com", "storage.live.com"],
                    "domainSuffixes": [
                        "1drv.com",
                        "1drv.ms",
                        "onedrive.com",
                        "onedrive.live.com",
                        "sharepoint.com",
                        "sharepointonline.com",
                    ],
                    "ipCidrs": [],
                    "dependencyServiceIds": [],
                    "sharedCdnNoteZh": "独立于 Outlook 与 Teams，不扩大到整个 microsoft.com。"
                },
                {
                    "id": "github_core",
                    "groupId": "group_work_dev",
                    "titleZh": "GitHub 开发与代码托管",
                    "subtitleZh": "主站、Raw 内容、静态资源与容器镜像（github.com / githubusercontent.com / ghcr.io）",
                    "iconKey": "svc_smart",
                    "accessForm": "web_or_shared_container",
                    "domains": [],
                    "domainSuffixes": [
                        "ghcr.io",
                        "github.blog",
                        "github.com",
                        "github.dev",
                        "github.io",
                        "githubassets.com",
                        "githubusercontent.com",
                    ],
                    "ipCidrs": [],
                    "dependencyServiceIds": [],
                    "sharedCdnNoteZh": "仅覆盖 GitHub 相关域名，不影响国内代码托管平台。"
                },
                {
                    "id": "gitlab_core",
                    "groupId": "group_work_dev",
                    "titleZh": "GitLab 开发网站",
                    "subtitleZh": "GitLab 官方托管、Pages 与静态资源（gitlab.com / gitlab.io / gitlab-static.net）",
                    "iconKey": "app_generic",
                    "accessForm": "web_or_shared_container",
                    "domains": [],
                    "domainSuffixes": ["gitlab-static.net", "gitlab.com", "gitlab.io", "gitlab.net"],
                    "ipCidrs": [],
                    "dependencyServiceIds": [],
                    "sharedCdnNoteZh": "仅覆盖官方 gitlab.com 托管服务，不影响自建私网实例。"
                },
            ],
        },
        {
            "id": "group_commerce_knowledge",
            "titleZh": "海外游戏、购物与百科",
            "subtitleZh": "Steam、Amazon、eBay、Wikipedia 维基百科",
            "iconKey": "svc_smart",
            "category": "commerce_knowledge",
            "requiresSharedContainerNotice": True,
            "sharedContainerNoticeZh": "仅覆盖对应网站主域与图片资源，不波及通用 AWS / CDN 或国内电商站点。",
            "services": [
                {
                    "id": "steam_core",
                    "groupId": "group_commerce_knowledge",
                    "titleZh": "Steam 商店与社区网站",
                    "subtitleZh": "商店、社区、登录与图片资源（steampowered.com / steamcommunity.com / steamstatic.com）",
                    "iconKey": "app_generic",
                    "accessForm": "web_or_shared_container",
                    "domains": [],
                    "domainSuffixes": [
                        "s.team",
                        "steam-chat.com",
                        "steamcommunity.com",
                        "steamdb.info",
                        "steamgames.com",
                        "steampowered.com",
                        "steamstatic.com",
                        "steamusercontent.com",
                    ],
                    "ipCidrs": [],
                    "dependencyServiceIds": [],
                    "sharedCdnNoteZh": "聚焦 Steam 商店、社区与登录；不包含游戏大文件下载域（steamcontent.com），避免意外消耗节点流量。"
                },
                {
                    "id": "amazon_core",
                    "groupId": "group_commerce_knowledge",
                    "titleZh": "Amazon 亚马逊网站",
                    "subtitleZh": "欧美日新亚马逊商城、短链与商品图片（amazon.com / amazon.co.jp / amzn.to）",
                    "iconKey": "app_generic",
                    "accessForm": "web_or_shared_container",
                    "domains": [],
                    "domainSuffixes": [
                        "amazon.ca",
                        "amazon.co.jp",
                        "amazon.co.uk",
                        "amazon.com",
                        "amazon.com.au",
                        "amazon.de",
                        "amazon.fr",
                        "amazon.sg",
                        "amzn.eu",
                        "amzn.to",
                        "images-amazon.com",
                        "media-amazon.com",
                        "ssl-images-amazon.com",
                    ],
                    "ipCidrs": [],
                    "dependencyServiceIds": [],
                    "sharedCdnNoteZh": "仅覆盖亚马逊海外商城及商品图床；绝不包含通用 AWS（amazonaws.com），且与 Prime Video / Twitch 独立隔离。"
                },
                {
                    "id": "ebay_core",
                    "groupId": "group_commerce_knowledge",
                    "titleZh": "eBay 网站",
                    "subtitleZh": "海外 eBay 商城与商品图片（ebay.com / ebayimg.com / ebaystatic.com）",
                    "iconKey": "app_generic",
                    "accessForm": "web_or_shared_container",
                    "domains": [],
                    "domainSuffixes": [
                        "ebay.ca",
                        "ebay.co.uk",
                        "ebay.com",
                        "ebay.com.au",
                        "ebay.de",
                        "ebay.jp",
                        "ebaydesc.com",
                        "ebayimg.com",
                        "ebayrtm.com",
                        "ebaystatic.com",
                    ],
                    "ipCidrs": [],
                    "dependencyServiceIds": [],
                    "sharedCdnNoteZh": "仅覆盖 eBay 官方商城与图片静态域。"
                },
                {
                    "id": "wikipedia_core",
                    "groupId": "group_commerce_knowledge",
                    "titleZh": "Wikipedia 维基百科",
                    "subtitleZh": "维基百科、Wikimedia 图库与姊妹百科（wikipedia.org / wikimedia.org / wikidata.org）",
                    "iconKey": "app_generic",
                    "accessForm": "web_or_shared_container",
                    "domains": [],
                    "domainSuffixes": [
                        "mediawiki.org",
                        "w.wiki",
                        "wikibooks.org",
                        "wikidata.org",
                        "wikimedia.org",
                        "wikinews.org",
                        "wikipedia.org",
                        "wikiquote.org",
                        "wikisource.org",
                        "wikiversity.org",
                        "wikivoyage.org",
                        "wiktionary.org",
                        "wmflabs.org",
                    ],
                    "ipCidrs": [],
                    "dependencyServiceIds": [],
                    "sharedCdnNoteZh": "同时覆盖多语言维基百科正文与 upload.wikimedia.org 图片资源。"
                },
            ],
        },
    ]


def build_google_play_service() -> dict:
    return {
        "id": "google_play",
        "groupId": "group_google",
        "titleZh": "Google Play 与 Google TV",
        "subtitleZh": "Google Play 网页商店、应用图标资源与 Google TV 网页入口",
        "iconKey": "svc_google",
        "accessForm": "web_or_shared_container",
        "domains": ["android.clients.google.com", "play-lh.googleusercontent.com"],
        "domainSuffixes": ["play.google.com", "play.googleapis.com", "tv.google.com"],
        "ipCidrs": [],
        "dependencyServiceIds": ["google_account_assets"],
        "sharedCdnNoteZh": "仅覆盖 Google Play / Google TV 网页与接口域名，自动联动 Google 账号基础资源。"
    }


def load_v2fly_entries_from_upstream(
    upstream_dir: pathlib.Path,
    list_name: str,
    exclude_attrs: Set[str],
    memo: Dict[str, List[Tuple[str, str, Set[str]]]],
) -> Tuple[Set[str], Set[str]]:
    v2fly_data = upstream_dir / "v2fly" / "data"
    if v2fly_data.is_dir():
        full_set: Set[str] = set()
        suf_set: Set[str] = set()
        for kind, dom, attrs in resolve_v2fly_tree(v2fly_data, list_name, memo):
            if any(a in exclude_attrs for a in attrs):
                continue
            if kind == "full":
                full_set.add(dom)
            else:
                suf_set.add(dom)
        return full_set, suf_set
    return parse_v2fly_file(upstream_dir / f"{list_name}.txt", exclude_attrs=exclude_attrs)


def build_service_groups(upstream_dir: pathlib.Path) -> dict:
    memo: Dict[str, List[Tuple[str, str, Set[str]]]] = {}
    oa_full, oa_suf = load_v2fly_entries_from_upstream(upstream_dir, "openai", {"ads", "telemetry", "cn"}, memo)
    gm_full, gm_suf = load_v2fly_entries_from_upstream(upstream_dir, "google-deepmind", {"ads", "telemetry", "cn"}, memo)
    yt_full, yt_suf = load_v2fly_entries_from_upstream(upstream_dir, "youtube", {"ads", "telemetry", "cn"}, memo)
    gg_full, gg_suf = load_v2fly_entries_from_upstream(upstream_dir, "google", {"ads", "telemetry", "cn"}, memo)

    oa_web_suf = sorted({"chatgpt.com", "chat.com", "chatgpt.site", "searchgpt.com", "sora.com"} & (oa_suf | {"chatgpt.com", "chat.com", "chatgpt.site", "searchgpt.com", "sora.com"}))
    oa_core_suf = sorted({"openai.com", "openai.org", "openaifoundation.org", "openaimerge.com", "crixet.com"} | {
        d for d in oa_suf if d not in set(oa_web_suf) and not d.endswith("livekit.cloud") and "cdn" not in d and d not in {"oaistatic.com", "oaiusercontent.com", "oaistatsig.com"}
    })
    oa_asset_suf = sorted({"oaistatic.com", "oaiusercontent.com", "oaistatsig.com", "openai.com.cdn.cloudflare.net", "chatgpt.livekit.cloud", "host.livekit.cloud", "turn.livekit.cloud"} | {
        d for d in oa_suf if d.endswith("livekit.cloud") or "cdn" in d or d in {"oaistatic.com", "oaiusercontent.com", "oaistatsig.com"}
    })
    oa_asset_full = sorted(oa_full | {"auth0.openai.com"})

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
    yt_full_clean, yt_suf_clean = fold_redundant_suffixes(
        yt_suf | {"youtube.com", "youtu.be", "yt.be", "googlevideo.com", "ytimg.com", "ggpht.com", "youtubei.googleapis.com", "youtube.googleapis.com", "youtube-nocookie.com"},
        yt_full | {"yt3.googleusercontent.com"}
    )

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
        "classroom.google.com", "docs.google.com", "sheets.google.com", "slides.google.com",
        "forms.google.com", "drawings.google.com", "sites.google.com", "keep.google.com",
        "contacts.google.com", "docs.new", "sheets.new", "slides.new", "forms.new", "workspace.google.com"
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

    account_asset_suf = sorted({
        "accounts.google.com", "myaccount.google.com", "oauth2.googleapis.com", "apis.google.com",
        "googleapis.com", "gstatic.com", "googleusercontent.com", "goog", "google",
        "gvt0.com", "gvt1.com", "gvt2.com", "gvt3.com", "g.page", "1e100.net",
        "dns.google", "dns.google.com", "pki.goog", "recaptcha.net", "withgoogle.com",
        "firebaseio.com", "web.app", "firebaseapp.com"
    } | ({d for d in gg_suf if d in {"googleblog.com", "googlezip.net", "gstatic.com", "googleusercontent.com", "googleapis.com", "appspot.com", "blogspot.com", "ggpht.com", "android.com", "chromium.org", "chrome.com"}}))
    account_asset_ips = [
        "8.8.8.8/32",
        "8.8.4.4/32",
        "2001:4860:4860::8888/128",
        "2001:4860:4860::8844/128",
    ]

    groups: List[dict] = [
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
                },
            ],
        },
        {
            "id": "group_google",
            "titleZh": "Google 全家桶",
            "subtitleZh": "涵盖 Gemini、搜索、Gmail、YouTube、地图、相册、Drive、文档/表格/演示、日历、翻译、Meet、Play 与账号资源",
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
                    "subtitleZh": "Docs、Sheets、Slides、Forms、Classroom 与 Workspace 协作",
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
                build_google_play_service(),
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
                },
            ],
        },
    ] + build_curated_overseas_groups()

    return {
        "schemaVersion": 1,
        "packVersion": PACK_VERSION,
        "groups": groups,
    }


def render_smart_routing_builtin_block(service_groups_doc: dict) -> str:
    """Renders strict-ArkTS createBuiltinServiceGroups() body in 100% parity with service_groups.json."""
    lines: List[str] = [
        BEGIN_MARKER,
        "  public static createBuiltinServiceGroups(): ServiceGroupsDocument {",
        "    return {",
        f"      schemaVersion: {service_groups_doc['schemaVersion']},",
        f"      packVersion: {json.dumps(service_groups_doc['packVersion'], ensure_ascii=False)},",
        "      groups: [",
    ]
    for grp in service_groups_doc["groups"]:
        lines.append("        {")
        lines.append(f"          id: {json.dumps(grp['id'], ensure_ascii=False)},")
        lines.append(f"          titleZh: {json.dumps(grp['titleZh'], ensure_ascii=False)},")
        lines.append(f"          subtitleZh: {json.dumps(grp['subtitleZh'], ensure_ascii=False)},")
        lines.append(f"          iconKey: {json.dumps(grp['iconKey'], ensure_ascii=False)},")
        lines.append(f"          category: {json.dumps(grp['category'], ensure_ascii=False)},")
        lines.append(f"          requiresSharedContainerNotice: {'true' if grp['requiresSharedContainerNotice'] else 'false'},")
        lines.append(f"          sharedContainerNoticeZh: {json.dumps(grp['sharedContainerNoticeZh'], ensure_ascii=False)},")
        lines.append("          services: [")
        for svc in grp["services"]:
            lines.append("            {")
            lines.append(f"              id: {json.dumps(svc['id'], ensure_ascii=False)},")
            lines.append(f"              groupId: {json.dumps(svc['groupId'], ensure_ascii=False)},")
            lines.append(f"              titleZh: {json.dumps(svc['titleZh'], ensure_ascii=False)},")
            lines.append(f"              subtitleZh: {json.dumps(svc['subtitleZh'], ensure_ascii=False)},")
            lines.append(f"              iconKey: {json.dumps(svc['iconKey'], ensure_ascii=False)},")
            lines.append(f"              accessForm: {json.dumps(svc['accessForm'], ensure_ascii=False)},")
            lines.append(f"              domains: {json.dumps(svc['domains'], ensure_ascii=False)},")
            lines.append(f"              domainSuffixes: {json.dumps(svc['domainSuffixes'], ensure_ascii=False)},")
            lines.append(f"              ipCidrs: {json.dumps(svc['ipCidrs'], ensure_ascii=False)},")
            lines.append(f"              dependencyServiceIds: {json.dumps(svc['dependencyServiceIds'], ensure_ascii=False)},")
            lines.append(f"              sharedCdnNoteZh: {json.dumps(svc['sharedCdnNoteZh'], ensure_ascii=False)}")
            lines.append("            },")
        lines.append("          ]")
        lines.append("        },")
    lines.append("      ]")
    lines.append("    };")
    lines.append("  }")
    lines.append(END_MARKER)
    return "\n".join(lines)


def sync_smart_routing_ets(service_groups_doc: dict) -> None:
    src = SMART_ROUTING_RULES_ETS.read_text(encoding="utf-8")
    start_idx = src.find(BEGIN_MARKER)
    end_idx = src.find(END_MARKER)
    if start_idx < 0 or end_idx < 0 or end_idx <= start_idx:
        raise RuntimeError("Missing BEGIN/END_GENERATED_BUILTIN_SERVICE_GROUPS markers in SmartRoutingRules.ets")
    new_block = render_smart_routing_builtin_block(service_groups_doc)
    updated = src[:start_idx] + new_block + src[end_idx + len(END_MARKER):]
    SMART_ROUTING_RULES_ETS.write_text(updated, encoding="utf-8")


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

    for src_candidates, dst_name in (
        ((upstream_dir / "v2fly" / "LICENSE", upstream_dir / "v2fly-LICENSE"), "v2fly-domain-list-community-MIT.txt"),
        ((upstream_dir / "china-ip" / "LICENSE", upstream_dir / "china-operator-ip-LICENSE"), "gaoyifan-china-operator-ip-MIT.txt"),
    ):
        for src in src_candidates:
            if src.is_file():
                (LICENSES_DIR / dst_name).write_bytes(src.read_bytes())
                break

    service_groups_doc = build_service_groups(upstream_dir)
    overseas_reserved = collect_overseas_exclusion_domains(service_groups_doc)

    cn_full: Set[str] = set()
    cn_suf: Set[str] = set()

    v2fly_data_dir = upstream_dir / "v2fly" / "data"
    if v2fly_data_dir.is_dir():
        memo: Dict[str, List[Tuple[str, str, Set[str]]]] = {}
        # 1. Full recursive v2fly `cn` (`tld-cn` + `geolocation-cn` and all ~159+ transitive includes)
        for kind, dom, attrs in resolve_v2fly_tree(v2fly_data_dir, "cn", memo):
            if "ads" in attrs or "!cn" in attrs:
                continue
            if kind == "full":
                cn_full.add(dom)
            else:
                cn_suf.add(dom)
        # 2. Safe China-localized @cn entries (Apple CN, Microsoft CN, Steam CN, Bing CN, AWS/Azure/CF CN, etc.)
        for list_name in SAFE_V2FLY_AT_CN_LISTS:
            for kind, dom, attrs in resolve_v2fly_tree(v2fly_data_dir, list_name, memo):
                if "cn" not in attrs or "ads" in attrs or "!cn" in attrs:
                    continue
                if kind == "full":
                    cn_full.add(dom)
                else:
                    cn_suf.add(dom)
    else:
        # Legacy flat upstream layout fallback
        cn_files = [
            upstream_dir / "tld-cn.txt",
            upstream_dir / "geolocation-cn.txt",
        ] + sorted(upstream_dir.glob("cn_*.txt"))
        for f in cn_files:
            ff, sf = parse_v2fly_file(f, exclude_attrs={"ads", "!cn"}, require_no_not_cn=True)
            cn_full |= ff
            cn_suf |= sf

    essential_cn_suffixes = {
        "cn", "xn--fiqs8s", "xn--fiqz9s",
        "dns.alidns.com", "alidns.com", "doh.pub", "dot.pub", "doh.360.cn", "dns.233py.com",
        "huawei.com", "hicloud.com", "harmonyos.com", "dbankcdn.com", "vmall.com", "honor.com",
        "qq.com", "weixin.qq.com", "wechat.com", "tencent.com", "gtimg.com", "qcloud.com", "myqcloud.com", "wecom.work",
        "taobao.com", "tmall.com", "alipay.com", "alipayobjects.com", "antgroup.com", "alicdn.com", "aliyun.com", "alibaba.com",
        "goofish.com", "xianyu.com", "idlefish.com", "alipan.com", "aliyundrive.com", "dingtalk.com", "yuque.com",
        "baidu.com", "bdstatic.com", "bcebos.com", "baidupan.com",
        "bilibili.com", "hdslb.com", "bilivideo.com",
        "jd.com", "360buyimg.com", "meituan.com", "dianping.com", "ele.me", "pinduoduo.com", "yangkeduo.com",
        "douyin.com", "iesdouyin.com", "bytedance.com", "byteimg.com", "toutiao.com", "volcengine.com", "doubao.com", "larkoffice.com",
        "xiaohongshu.com", "xhscdn.com", "kuaishou.com", "kwimgs.com", "yximgs.com",
        "iqiyi.com", "youku.com", "mgtv.com", "huya.com", "douyu.com", "yy.com",
        "163.com", "126.com", "netease.com", "weibo.com", "sina.com.cn", "sohu.com", "ifeng.com", "zhihu.com", "douban.com",
        "csdn.net", "cnblogs.com", "oschina.net", "gitee.com", "segmentfault.com", "nowcoder.com",
        "deepseek.com", "kimi.com", "minimax.chat", "hailuoai.com", "stepfun.com",
        "amap.com", "autonavi.com", "ctrip.com", "qunar.com", "didi.com", "xiaojukeji.com", "udache.com",
        "sf-express.com", "cainiao.com", "zto.com", "kuaidi100.com",
        "xiaomi.com", "mi.com", "miui.com", "oppo.com", "vivo.com", "oneplus.com", "meizu.com", "lenovo.com", "dji.com",
        "byd.com", "nio.com", "lixiang.com", "xiaopeng.com",
        "mihoyo.com", "miyoushe.com", "hypergryph.com", "taptap.com", "4399.com",
        "eastmoney.com", "xueqiu.com", "futunn.com", "pingan.com", "citicbank.com",
        "12306.cn", "12306.com", "cmbchina.com", "icbc.com.cn", "ccb.com", "abchina.com", "boc.cn", "unionpay.com",
        "123pan.com", "123684.com", "123865.com", "lanzn.com", "lanzoui.com", "lanzouy.com", "lanzoux.com",
        "ximalaya.com", "qidian.com", "kugou.com", "58.com", "ke.com", "lianjia.com", "zhipin.com", "51job.com",
        "dangdang.com", "suning.com", "dewu.com", "poizon.com", "qiniu.com", "upyun.com",
    }
    cn_suf |= essential_cn_suffixes

    cn_suf = {d for d in cn_suf if not is_overseas_protected(d, overseas_reserved)}
    cn_full = {d for d in cn_full if not is_overseas_protected(d, overseas_reserved)}

    kept_cn_full, kept_cn_suf = fold_redundant_suffixes(cn_suf, cn_full)

    cn_domains_rule: Dict[str, List[str]] = {"domain_suffix": kept_cn_suf}
    if kept_cn_full:
        cn_domains_rule["domain"] = kept_cn_full
    cn_domains_doc = {
        "version": 3,
        "rules": [cn_domains_rule],
    }

    china_v4_path = upstream_dir / "china-ip" / "china.txt"
    if not china_v4_path.is_file():
        china_v4_path = upstream_dir / "china_v4.txt"
    china_v6_path = upstream_dir / "china-ip" / "china6.txt"
    if not china_v6_path.is_file():
        china_v6_path = upstream_dir / "china_v6.txt"

    cn_v4 = parse_cidr_file(china_v4_path, expected_version=4)
    cn_v6 = parse_cidr_file(china_v6_path, expected_version=6)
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

    sync_smart_routing_ets(service_groups_doc)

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
                "usage": "Full recursive CN direct domains (tld-cn, geolocation-cn with all transitive includes, safe localized @cn endpoints) and OpenAI/Google/YouTube/overseas website service rules"
            },
            {
                "name": "gaoyifan/china-operator-ip",
                "repository": "https://github.com/gaoyifan/china-operator-ip",
                "commitSha": CHINA_IP_COMMIT,
                "license": "MIT",
                "usage": "BGP-verified China mainland IPv4 (china.txt) and IPv6 (china6.txt) CIDR blocks"
            },
            {
                "name": "LinkFlow Curated Isolated Overseas Website Rules",
                "repository": "https://github.com/qiulei6386-stack/harmonyos-linkflow",
                "commitSha": f"curated-{PACK_VERSION}",
                "license": "GPL-3.0-or-later",
                "usage": "Strictly isolated per-service website rules (Facebook, Messenger, X/Twitter, Instagram, Threads, Reddit, Snapchat, LinkedIn, Pinterest, Bluesky, Signal, Discord, LINE, TikTok, Netflix, Twitch, Spotify, Disney+, Prime Video, Apple Music, Claude, Grok, Copilot, Perplexity, Outlook, Teams, Slack, Zoom, Notion, Dropbox, OneDrive, GitLab, Steam, Amazon, eBay, Wikipedia) with zero cross-product or public CDN spillover"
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
    if manifest.get("packVersion") != PACK_VERSION:
        errors.append(f"manifest packVersion {manifest.get('packVersion')} != expected {PACK_VERSION}")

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
        fulls = set(cn_domains["rules"][0].get("domain", []))
        if len(sufs) < 6000:
            errors.append(f"cn_domains.json suffix count too low ({len(sufs)} < 6000); ensure recursive v2fly include resolution was used")

        def covered_by_cn(host: str) -> bool:
            if host in fulls:
                return True
            parts = host.split(".")
            for i in range(len(parts)):
                if ".".join(parts[i:]) in sufs:
                    return True
            return False

        for must_cn in (
            "cn", "qq.com", "taobao.com", "baidu.com", "huawei.com", "weixin.qq.com", "dns.alidns.com", "doh.pub",
            "xiaohongshu.com", "xhscdn.com", "kuaishou.com", "iqiyi.com", "youku.com", "mgtv.com",
            "sohu.com", "ifeng.com", "csdn.net", "cnblogs.com", "gitee.com", "amap.com", "ctrip.com",
            "ele.me", "didi.com", "xiaojukeji.com", "sf-express.com", "cainiao.com",
            "deepseek.com", "doubao.com", "kimi.com", "dingtalk.com", "yuque.com",
            "mihoyo.com", "miyoushe.com", "taptap.com", "eastmoney.com", "xueqiu.com", "futunn.com", "pingan.com",
            "oppo.com", "vivo.com", "honor.com", "byd.com", "nio.com", "ximalaya.com", "qidian.com",
            "58.com", "lianjia.com", "ke.com", "suning.com", "dewu.com", "xianyu.com",
            "alipan.com", "aliyundrive.com", "123pan.com", "cn-hangzhou.aliyuncs.com", "myqcloud.com",
            "volcengine.com", "qiniu.com", "cn.bing.com", "dl.steam.clngaa.com", "appleid.cdn-apple.com",
        ):
            if not covered_by_cn(must_cn):
                errors.append(f"cn_domains.json missing essential CN domain coverage: {must_cn}")
        for forbid in (
            "chatgpt.com", "openai.com", "google.com", "www.gstatic.com", "youtube.com", "gemini.google.com",
            "facebook.com", "x.com", "twitter.com", "instagram.com", "threads.net",
            "reddit.com", "messenger.com", "whatsapp.com", "telegram.org", "discord.com",
            "netflix.com", "spotify.com", "claude.ai", "grok.com", "wikipedia.org",
            "music.apple.com", "github.com", "linkedin.com", "v2ex.com",
        ):
            if covered_by_cn(forbid):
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
    svc_map: Dict[str, dict] = {}
    for g in sg.get("groups", []):
        for s in g.get("services", []):
            sid = s["id"]
            if sid in svc_map:
                errors.append(f"duplicate service id in service_groups.json: {sid}")
            svc_map[sid] = s
            for suf in s.get("domainSuffixes", []):
                if suf.lower() in FORBIDDEN_SHARED_PUBLIC_CDNS:
                    errors.append(f"service '{sid}' must NOT include shared public CDN suffix '{suf}'")

    required_svcs = {
        "openai_chatgpt_web", "openai_api_core", "openai_assets_voice",
        "google_gemini", "google_search", "google_gmail", "google_youtube",
        "google_maps", "google_photos", "google_drive", "google_workspace_docs",
        "google_calendar", "google_translate", "google_meet", "google_play", "google_account_assets",
        "facebook_core", "messenger_core", "x_twitter_core", "instagram_core", "threads_core",
        "reddit_core", "snapchat_core", "linkedin_core", "pinterest_core", "bluesky_core",
        "whatsapp_core", "telegram_core", "signal_core", "discord_core", "line_core",
        "tiktok_core", "netflix_core", "twitch_core", "spotify_core",
        "disney_plus_core", "prime_video_core", "apple_music_core",
        "claude_core", "grok_core", "copilot_core", "perplexity_core",
        "outlook_core", "teams_core", "slack_core", "zoom_core", "notion_core",
        "dropbox_core", "onedrive_core", "github_core", "gitlab_core",
        "steam_core", "amazon_core", "ebay_core", "wikipedia_core",
    }
    missing_svcs = required_svcs - set(svc_map.keys())
    if missing_svcs:
        errors.append(f"service_groups.json missing required services: {sorted(missing_svcs)}")

    # Strict cross-product isolation invariants (Meta, X/Grok, ByteDance, Amazon, Apple, Microsoft)
    isolation_checks: List[Tuple[str, Tuple[str, ...]]] = [
        ("whatsapp_core", ("facebook.com", "instagram.com", "threads.net", "messenger.com", "meta.com", "fbcdn.net")),
        ("facebook_core", ("instagram.com", "cdninstagram.com", "threads.net", "threads.com", "whatsapp.com", "whatsapp.net", "messenger.com", "meta.com")),
        ("messenger_core", ("facebook.com", "instagram.com", "threads.net", "whatsapp.com", "signal.org", "fbcdn.net")),
        ("instagram_core", ("facebook.com", "threads.net", "threads.com", "whatsapp.com", "messenger.com", "meta.com")),
        ("threads_core", ("facebook.com", "instagram.com", "whatsapp.com", "messenger.com", "meta.com")),
        ("x_twitter_core", ("grok.com", "x.ai", "facebook.com")),
        ("grok_core", ("x.com", "twitter.com", "twimg.com")),
        ("tiktok_core", ("douyin.com", "bytedance.com", "toutiao.com", "snssdk.com")),
        ("amazon_core", ("amazonaws.com", "primevideo.com", "twitch.tv")),
        ("prime_video_core", ("amazon.com", "amazonaws.com", "twitch.tv")),
        ("apple_music_core", ("apple.com", "icloud.com")),
        ("outlook_core", ("microsoft.com", "live.com", "onedrive.com")),
        ("copilot_core", ("microsoft.com", "bing.com", "live.com")),
        ("onedrive_core", ("microsoft.com", "outlook.com", "teams.microsoft.com")),
    ]
    for sid, forbidden_list in isolation_checks:
        svc = svc_map.get(sid)
        if svc is None:
            continue
        sufs = {d.lower() for d in svc.get("domainSuffixes", [])}
        for forb in forbidden_list:
            if forb in sufs:
                errors.append(f"{sid} must NOT contain spillover suffix: {forb}")

    # Verify SmartRoutingRules.ets generated block stays 100% in sync with service_groups.json
    expected_block = render_smart_routing_builtin_block(sg)
    sr_txt = SMART_ROUTING_RULES_ETS.read_text(encoding="utf-8") if SMART_ROUTING_RULES_ETS.is_file() else ""
    if expected_block not in sr_txt:
        errors.append("SmartRoutingRules.ets createBuiltinServiceGroups() is out of sync with service_groups.json (run --refresh-services-only)")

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
        f"groups={manifest['stats']['serviceGroupCount']} services={manifest['stats']['serviceItemCount']}"
    )
    return 0


def refresh_services_only() -> None:
    """Updates service_groups.json & SmartRoutingRules.ets offline (preserving pinned MIT
    cn_domains.json & cn_ip.json) and recomputes manifest.json version, upstreams, stats, and SHA-256."""
    manifest_path = RULES_DIR / "manifest.json"
    sg_path = RULES_DIR / "service_groups.json"
    if not manifest_path.is_file() or not sg_path.is_file():
        raise RuntimeError("Cannot refresh services without existing manifest.json and service_groups.json")

    manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
    existing_sg = json.loads(sg_path.read_text(encoding="utf-8"))

    # Preserve existing OpenAI & Google groups (built from pinned v2fly upstream), enrich Google with
    # classroom.google.com + google_play if not already present, and attach all curated overseas groups.
    preserved_groups: List[dict] = []
    for g in existing_sg.get("groups", []):
        gid = g.get("id")
        if gid == "group_openai":
            preserved_groups.append(g)
        elif gid == "group_google":
            g_copy = json.loads(json.dumps(g))
            g_copy["subtitleZh"] = "涵盖 Gemini、搜索、Gmail、YouTube、地图、相册、Drive、文档/表格/演示、日历、翻译、Meet、Play 与账号资源"
            has_play = False
            for s in g_copy.get("services", []):
                if s.get("id") == "google_workspace_docs":
                    sufs = set(s.get("domainSuffixes", []))
                    sufs.add("classroom.google.com")
                    s["domainSuffixes"] = sorted(sufs)
                    s["subtitleZh"] = "Docs、Sheets、Slides、Forms、Classroom 与 Workspace 协作"
                elif s.get("id") == "google_play":
                    has_play = True
            if not has_play:
                # Insert google_play right before google_account_assets
                svcs = g_copy["services"]
                insert_idx = len(svcs)
                for idx, s in enumerate(svcs):
                    if s.get("id") == "google_account_assets":
                        insert_idx = idx
                        break
                svcs.insert(insert_idx, build_google_play_service())
            preserved_groups.append(g_copy)

    merged_sg = {
        "schemaVersion": existing_sg.get("schemaVersion", 1),
        "packVersion": PACK_VERSION,
        "groups": preserved_groups + build_curated_overseas_groups(),
    }
    sg_bytes = (json.dumps(merged_sg, ensure_ascii=False, indent=2) + "\n").encode("utf-8")
    sg_path.write_bytes(sg_bytes)
    sync_smart_routing_ets(merged_sg)

    manifest["packVersion"] = PACK_VERSION
    manifest["builtAtUtc"] = BUILT_AT_UTC
    upstreams = [u for u in manifest.get("upstreams", []) if u.get("name") != "LinkFlow Curated Isolated Overseas Website Rules"]
    upstreams.append({
        "name": "LinkFlow Curated Isolated Overseas Website Rules",
        "repository": "https://github.com/qiulei6386-stack/harmonyos-linkflow",
        "commitSha": f"curated-{PACK_VERSION}",
        "license": "GPL-3.0-or-later",
        "usage": "Strictly isolated per-service website rules (Facebook, Messenger, X/Twitter, Instagram, Threads, Reddit, Snapchat, LinkedIn, Pinterest, Bluesky, Signal, Discord, LINE, TikTok, Netflix, Twitch, Spotify, Disney+, Prime Video, Apple Music, Claude, Grok, Copilot, Perplexity, Outlook, Teams, Slack, Zoom, Notion, Dropbox, OneDrive, GitLab, Steam, Amazon, eBay, Wikipedia) with zero cross-product or public CDN spillover"
    })
    manifest["upstreams"] = upstreams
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
    print(f"REFRESHED SERVICES OFFLINE ({PACK_VERSION}): groups={manifest['stats']['serviceGroupCount']} services={manifest['stats']['serviceItemCount']}")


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
