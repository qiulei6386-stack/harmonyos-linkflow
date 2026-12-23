#!/usr/bin/env python3
"""Builds and verifies LinkFlow's offline App Search Catalog by merging:
  1. Locked 120-base Round 5 archive: docs/stage2-app-search-candidates.json
     (12 categories, 120 base candidates, 176 base aliases, 18 exactMatchExamples)
  2. Versioned overseas supplement: third_party/catalog/overseas-app-catalog-supplement.json
     (11 additional mainstream overseas apps + traditional/simplified/domain aliases)
  3. Native reference map below (requires explicit opt-in, no automatic scope change)

Strictly enforces:
- 100% preservation of all 120 base candidates & their stableIds (cand_001_..cand_120_).
- ZERO guessed Android package names; ONLY device-verified HarmonyOS bundleName(s) are marked 'device_verified'.
- Honest disambiguation metadata for QQ vs QQ Music/Browser/Mail/TIM, WeChat vs WeCom/WeRead,
  WhatsApp vs WhatsApp Business/Facebook/Instagram/Threads, Messenger vs Signal/Facebook,
  X vs Grok, TikTok vs Douyin, Amazon vs Prime Video/Twitch/AWS.
"""

from __future__ import annotations

import argparse
import hashlib
import json
import re
import sys
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parent.parent
SRC_CANDIDATES = REPO_ROOT / "docs" / "stage2-app-search-candidates.json"
SRC_SUPPLEMENT = REPO_ROOT / "third_party" / "catalog" / "overseas-app-catalog-supplement.json"
SRC_PRESETS = REPO_ROOT / "third_party" / "catalog" / "LinkFlow-HarmonyOS-presets.json"
SRC_SERVICE_GROUPS = REPO_ROOT / "app" / "entry" / "src" / "main" / "resources" / "rawfile" / "rules" / "service_groups.json"
OUT_RAWFILE = REPO_ROOT / "app" / "entry" / "src" / "main" / "resources" / "rawfile" / "rules" / "app_search_catalog.json"
OUT_PRESETS_MANIFEST = REPO_ROOT / "app" / "entry" / "src" / "main" / "resources" / "rawfile" / "rules" / "harmonyos_presets_manifest.json"
OUT_ETS = REPO_ROOT / "app" / "entry" / "src" / "main" / "ets" / "core" / "AppSearchCatalogData.ets"
OUT_BUNDLES_ETS = REPO_ROOT / "app" / "entry" / "src" / "main" / "ets" / "core" / "CatalogBundleNames.ets"

CATALOG_VERSION = "2026.12.18-r4"

# Explicit pinyin full + initials for Chinese/mixed names so offline search works cleanly without external libraries.
PINYIN_MAP: dict[str, tuple[str, str]] = {
    "QQ": ("qq", "qq"),
    "微信": ("weixin", "wx"),
    "企业微信": ("qiyeweixin", "qywx"),
    "TIM": ("tim", "tim"),
    "QQ轻聊版": ("qqqingliaoban", "qqqlb"),
    "Telegram": ("telegram", "tg"),
    "WhatsApp": ("whatsapp", "wa"),
    "Signal": ("signal", "sg"),
    "LINE": ("line", "ln"),
    "Discord": ("discord", "dc"),
    "微博": ("weibo", "wb"),
    "小红书": ("xiaohongshu", "xhs"),
    "知乎": ("zhihu", "zh"),
    "百度贴吧": ("baidutieba", "bdtb"),
    "豆瓣": ("douban", "db"),
    "X": ("x", "x"),
    "Facebook": ("facebook", "fb"),
    "Instagram": ("instagram", "ig"),
    "Threads": ("threads", "th"),
    "Reddit": ("reddit", "rd"),
    "哔哩哔哩": ("bilibili", "blbl"),
    "抖音": ("douyin", "dy"),
    "快手": ("kuaishou", "ks"),
    "腾讯视频": ("tengxunshipin", "txsp"),
    "爱奇艺": ("aiqiyi", "aqy"),
    "优酷": ("youku", "yk"),
    "YouTube": ("youtube", "yt"),
    "YouTube Music": ("youtubemusic", "ytm"),
    "Netflix": ("netflix", "nf"),
    "TikTok": ("tiktok", "tt"),
    "QQ音乐": ("qqyinyue", "qqyy"),
    "网易云音乐": ("wangyiyunyinyue", "wyyyy"),
    "酷狗音乐": ("kugouyinyue", "kgyy"),
    "酷我音乐": ("kuwoyinyue", "kwyy"),
    "Spotify": ("spotify", "sp"),
    "Apple Music": ("applemusic", "am"),
    "喜马拉雅": ("ximalaya", "xmly"),
    "微信读书": ("weixindushu", "wxds"),
    "番茄小说": ("fanqiexiaoshuo", "fqxs"),
    "起点读书": ("qidiandushu", "qdds"),
    "ChatGPT": ("chatgpt", "gpt"),
    "Gemini": ("gemini", "gm"),
    "Claude": ("claude", "cl"),
    "Microsoft Copilot": ("microsoftcopilot", "cp"),
    "Perplexity": ("perplexity", "pplx"),
    "DeepSeek": ("deepseek", "ds"),
    "豆包": ("doubao", "db"),
    "Kimi": ("kimi", "km"),
    "千问": ("qianwen", "qw"),
    "Google 搜索": ("googlesousuo", "ggss"),
    "华为浏览器": ("huaweiliulanqi", "hwllq"),
    "Chrome": ("chrome", "ch"),
    "Microsoft Edge": ("microsoftedge", "edge"),
    "Firefox": ("firefox", "ff"),
    "QQ浏览器": ("qqliulanqi", "qqllq"),
    "UC浏览器": ("ucliulanqi", "ucllq"),
    "QQ邮箱": ("qqyouxiang", "qqyx"),
    "Gmail": ("gmail", "gm"),
    "Outlook": ("outlook", "ol"),
    "网易邮箱大师": ("wangyiyouxiangdashi", "wyyxds"),
    "钉钉": ("dingding", "dd"),
    "飞书": ("feishu", "fs"),
    "腾讯会议": ("tengxunhuiyi", "txhy"),
    "腾讯文档": ("tengxunwendang", "txwd"),
    "WPS Office": ("wpsoffice", "wps"),
    "Microsoft Teams": ("microsoftteams", "ms"),
    "Zoom Workplace": ("zoomworkplace", "zm"),
    "Slack": ("slack", "sl"),
    "Notion": ("notion", "nt"),
    "Google Meet": ("googlemeet", "gmeet"),
    "百度网盘": ("baiduwangpan", "bdwp"),
    "阿里云盘": ("aliyunpan", "alyp"),
    "夸克": ("kuake", "kk"),
    "OneDrive": ("onedrive", "od"),
    "Google Drive": ("googledrive", "gd"),
    "Google Docs": ("googledocs", "gdocs"),
    "Google Sheets": ("googlesheets", "gsheets"),
    "Google Slides": ("googleslides", "gslides"),
    "Google Photos": ("googlephotos", "gphotos"),
    "Dropbox": ("dropbox", "dbx"),
    "高德地图": ("gaodeditu", "gddt"),
    "百度地图": ("baiduditu", "bddt"),
    "腾讯地图": ("tengxunditu", "txdt"),
    "花瓣地图": ("huabanditu", "hbdt"),
    "Google Maps": ("googlemaps", "gmaps"),
    "滴滴出行": ("didichuxing", "ddcx"),
    "铁路12306": ("tielu12306", "tl12306"),
    "携程旅行": ("xiechenglvxing", "xclx"),
    "飞猪旅行": ("feizhulvxing", "fzlx"),
    "航旅纵横": ("hanglvzongheng", "hlzh"),
    "淘宝": ("taobao", "tb"),
    "京东": ("jingdong", "jd"),
    "拼多多": ("pinduoduo", "pdd"),
    "天猫": ("tianmao", "tm"),
    "闲鱼": ("xianyu", "xy"),
    "美团": ("meituan", "mt"),
    "大众点评": ("dazhongdianping", "dzdp"),
    "饿了么": ("eleme", "elm"),
    "支付宝": ("zhifubao", "zfb"),
    "云闪付": ("yunshanfu", "ysf"),
    "GitHub": ("github", "gh"),
    "GitLab": ("gitlab", "gl"),
    "Google 翻译": ("googlefanyi", "ggfy"),
    "Google 日历": ("googlerili", "ggrl"),
    "Google Play 商店": ("googleplayshangdian", "gp"),
    "Google Keep": ("googlekeep", "gkeep"),
    "Google Earth": ("googleearth", "gearth"),
    "Google News": ("googlenews", "gnews"),
    "Google TV": ("googletv", "gtv"),
    "Google Classroom": ("googleclassroom", "gclass"),
    "Steam": ("steam", "st"),
    "Twitch": ("twitch", "tw"),
    "QQ游戏": ("qqyouxi", "qqyx"),
    "王者荣耀": ("wangzherongyao", "wzry"),
    "和平精英": ("hepingjingying", "hpjy"),
    "原神": ("yuanshen", "ys"),
    "TapTap": ("taptap", "tt"),
    "今日头条": ("jinritoutiao", "jrtt"),
    "腾讯新闻": ("tengxunxinwen", "txxw"),
    "百度": ("baidu", "bd"),
}

BATCH1_NAMES = {
    "WhatsApp",
    "QQ",
    "微信",
    "企业微信",
    "TIM",
    "QQ邮箱",
    "QQ音乐",
    "QQ浏览器",
    "华为浏览器",
    "Facebook",
    "X",
    "Messenger",
    "Instagram",
    "Threads",
    "Reddit",
    "Telegram",
    "ChatGPT",
    "Gemini",
    "Claude",
    "Grok",
    "Google 搜索",
    "Gmail",
    "YouTube",
    "Google Maps",
    "Google Photos",
    "Google Drive",
    "Google Docs",
    "Google Sheets",
    "Google Slides",
    "Google 日历",
    "Google 翻译",
    "Google Meet",
}

# STRICTLY ONLY HarmonyOS 7.0 device-verified bundleName(s). ZERO guessed Android package names!
DEVICE_VERIFIED_BUNDLES: dict[str, tuple[str, str]] = {
    "华为浏览器": ("com.huawei.hmos.browser", "HarmonyOS 7.0 API 26 第 1-5 轮真机实测核验"),
}

# Observed via HDC on a single authorised HarmonyOS 7.0 device (enabled release).
# Never auto-resolve a dormant exception or assume installation on another phone.
NATIVE_REFERENCE_BUNDLES: dict[str, str] = {
    "QQ": "com.tencent.mqq",
    "微信": "com.tencent.wechat",
}

# Non-spillover isolated service rule IDs (never links QQ -> all Tencent or WhatsApp -> all Meta!).
LINKED_SERVICES: dict[str, list[str]] = {
    # Social & Community
    "Facebook": ["facebook_core"],
    "X": ["x_twitter_core"],
    "Instagram": ["instagram_core"],
    "Threads": ["threads_core"],
    "Reddit": ["reddit_core"],
    # Messaging
    "WhatsApp": ["whatsapp_core"],
    "Telegram": ["telegram_core"],
    "Signal": ["signal_core"],
    "Discord": ["discord_core"],
    "LINE": ["line_core"],
    # Media & Music
    "TikTok": ["tiktok_core"],
    "YouTube": ["google_youtube"],
    "YouTube Music": ["google_youtube"],
    "Netflix": ["netflix_core"],
    "Twitch": ["twitch_core"],
    "Spotify": ["spotify_core"],
    "Apple Music": ["apple_music_core"],
    # AI & Search
    "ChatGPT": ["openai_chatgpt_web", "openai_api_core", "openai_assets_voice"],
    "Gemini": ["google_gemini"],
    "Claude": ["claude_core"],
    "Microsoft Copilot": ["copilot_core"],
    "Perplexity": ["perplexity_core"],
    "Google 搜索": ["google_search"],
    # Google Suite
    "Gmail": ["google_gmail"],
    "Google Maps": ["google_maps"],
    "Google Photos": ["google_photos"],
    "Google Drive": ["google_drive"],
    "Google Docs": ["google_workspace_docs"],
    "Google Sheets": ["google_workspace_docs"],
    "Google Slides": ["google_workspace_docs"],
    "Google Keep": ["google_workspace_docs"],
    "Google Classroom": ["google_workspace_docs"],
    "Google Earth": ["google_maps"],
    "Google News": ["google_search"],
    "Google 日历": ["google_calendar"],
    "Google 翻译": ["google_translate"],
    "Google Meet": ["google_meet"],
    "Google Play 商店": ["google_play"],
    "Google TV": ["google_play", "google_youtube"],
    # Mail, Work, Cloud & Dev
    "Outlook": ["outlook_core"],
    "Microsoft Teams": ["teams_core"],
    "Slack": ["slack_core"],
    "Zoom Workplace": ["zoom_core"],
    "Notion": ["notion_core"],
    "Dropbox": ["dropbox_core"],
    "OneDrive": ["onedrive_core"],
    "GitHub": ["github_core"],
    "GitLab": ["gitlab_core"],
    # Games
    "Steam": ["steam_core"],
}

# Domestic services that use CN IPs/domains and thus conflict if forced to VPN inside shared CN-direct TUN.
DOMESTIC_CN_OVERLAP_NAMES = {
    "QQ", "微信", "企业微信", "TIM", "QQ轻聊版",
    "微博", "小红书", "知乎", "百度贴吧", "豆瓣",
    "哔哩哔哩", "抖音", "快手", "腾讯视频", "爱奇艺", "优酷",
    "QQ音乐", "网易云音乐", "酷狗音乐", "酷我音乐", "喜马拉雅", "微信读书", "番茄小说", "起点读书",
    "DeepSeek", "豆包", "Kimi", "千问",
    "QQ浏览器", "UC浏览器", "QQ邮箱", "网易邮箱大师",
    "钉钉", "飞书", "腾讯会议", "腾讯文档", "WPS Office",
    "百度网盘", "阿里云盘", "夸克",
    "高德地图", "百度地图", "腾讯地图", "花瓣地图", "滴滴出行", "铁路12306", "携程旅行", "飞猪旅行", "航旅纵横",
    "淘宝", "京东", "拼多多", "天猫", "闲鱼", "美团", "大众点评", "饿了么", "支付宝", "云闪付",
    "QQ游戏", "王者荣耀", "和平精英", "原神", "TapTap", "今日头条", "腾讯新闻", "百度",
}

ICON_MAP: dict[str, str] = {
    "华为浏览器": "app_hmos_browser",
    "QQ": "app_qq",
    "TIM": "app_qq",
    "QQ轻聊版": "app_qq",
    "QQ音乐": "app_qq",
    "QQ浏览器": "app_qq",
    "QQ邮箱": "app_qq",
    "QQ游戏": "app_qq",
    "微信": "app_wechat",
    "微信读书": "app_wechat",
    "企业微信": "app_wecom",
    "WhatsApp": "app_whatsapp",
    "ChatGPT": "svc_openai",
    "Gemini": "svc_gemini",
    "Google 搜索": "svc_google_search",
    "Gmail": "svc_gmail",
    "YouTube": "svc_youtube",
    "YouTube Music": "svc_youtube",
    "Google Maps": "svc_google_maps",
    "Google Photos": "svc_google_photos",
    "Google Drive": "svc_google_drive",
    "Google Docs": "svc_google_docs",
    "Google Sheets": "svc_google_docs",
    "Google Slides": "svc_google_docs",
    "Google 日历": "svc_google_calendar",
    "Google 翻译": "svc_google_translate",
    "Google Meet": "svc_google_meet",
    "Google Play 商店": "svc_google",
    "Google Keep": "svc_google",
    "Google Earth": "svc_google",
    "Google News": "svc_google",
    "Google TV": "svc_google",
    "Google Classroom": "svc_google",
}

DISAMBIGUATION_NOTES: dict[str, str] = {
    "QQ": "仅针对 QQ 主客户端；不联动 QQ音乐、QQ浏览器、QQ邮箱、TIM、微信或整个腾讯域。",
    "微信": "仅针对微信主客户端；不联动企业微信、微信读书或腾讯其他应用。",
    "企业微信": "独立于个人版微信；搜索“微信”不会自动勾选企业微信。",
    "WhatsApp": "WhatsApp 普通版（区别于 WhatsApp Business 商业版、WhatsApp 网页版及共享容器）；不联动 Facebook / Instagram / Threads / Messenger。",
    "Facebook": "仅针对 Facebook 网站规则；独立于 Instagram、Threads、WhatsApp 与 Messenger，不自动联动 Meta 其他产品。",
    "X": "覆盖 X 主站（x.com）与旧推特域名（twitter.com / t.co / twimg.com）；独立于 Grok（grok.com / x.ai）。",
    "Instagram": "仅针对 Instagram 网站规则；独立于 Facebook、Threads 与 WhatsApp。",
    "Threads": "仅针对 Threads 网站规则；独立于 Instagram 与 Facebook。",
    "Reddit": "仅针对 Reddit 网站及图片视频资源域，不波及第三方外链站点。",
    "Signal": "独立加密通讯应用 Signal（区别于 Facebook Messenger）。",
    "TikTok": "仅针对海外版 TikTok 网站域名；严格隔离国内抖音（douyin.com）与今日头条。",
    "Apple Music": "仅针对 Apple Music 专属网页与流媒体域名，不扩大到整个 apple.com 或 iCloud。",
    "Microsoft Copilot": "仅针对 Copilot 专属子域，不扩大到整个 microsoft.com 或普通必应。",
    "Outlook": "仅针对 Outlook / Hotmail 邮箱网站域名，不扩大到整家微软或 OneDrive。",
    "Microsoft Teams": "仅针对 Teams 会议与协作网站域名，不扩大到整家微软。",
    "OneDrive": "仅针对 OneDrive / SharePoint 云盘域名，不扩大到 Outlook 或整家微软。",
    "QQ音乐": "独立于 QQ 主客户端，勾选 QQ 不会联动 QQ音乐。",
    "QQ浏览器": "独立浏览器宿主，勾选 QQ 不会联动 QQ浏览器。",
    "QQ邮箱": "独立邮箱客户端，勾选 QQ 不会联动 QQ邮箱。",
    "TIM": "独立办公通讯客户端，区别于标准版 QQ。",
    "微信读书": "独立阅读客户端，勾选微信不会联动微信读书。",
    "华为浏览器": "HarmonyOS 7.0 真机已验证原生浏览器（共享网页容器，容器内网页受服务规则与国内直连分流）。",
    "ChatGPT": "通过 OpenAI 独立服务域名与分流 DNS 生效（鸿蒙独立原生客户端尚未核验）。",
    "Gemini": "通过 Google Gemini 独立服务域名与分流 DNS 生效（自动联动 Google 账号基础资源）。",
}

DEVELOPER_NOTES: dict[str, str] = {
    "QQ": "腾讯 · 即时通讯",
    "微信": "腾讯 · 即时通讯",
    "企业微信": "腾讯 · 企业协作",
    "TIM": "腾讯 · 轻办公通讯",
    "QQ轻聊版": "腾讯 · 轻量版",
    "QQ音乐": "腾讯音乐 · 独立影音应用",
    "QQ浏览器": "腾讯 · 浏览器共享容器",
    "QQ邮箱": "腾讯 · 独立邮箱",
    "QQ游戏": "腾讯 · 游戏大厅",
    "微信读书": "腾讯 · 独立阅读应用",
    "WhatsApp": "WhatsApp 普通版（非商业版）",
    "Facebook": "Meta · 海外社交（独立网站规则）",
    "X": "X (原 Twitter) · 海外社交",
    "Instagram": "Meta · 海外社交（独立网站规则）",
    "Threads": "Meta · 海外社交（独立网站规则）",
    "Reddit": "Reddit · 海外社区",
    "Signal": "Signal · 加密通讯（区别于 Facebook Messenger）",
    "华为浏览器": "华为 · 系统原生浏览器",
    "ChatGPT": "OpenAI · AI 服务",
    "Gemini": "Google · AI 服务",
    "Claude": "Anthropic · AI 服务",
}


def make_stable_id(idx: int, name: str, pinyin_full: str) -> str:
    slug = "".join(ch if ch.isalnum() else "_" for ch in pinyin_full.lower()).strip("_")
    while "__" in slug:
        slug = slug.replace("__", "_")
    return f"cand_{idx + 1:03d}_{slug}"


def merge_unique_aliases(base_aliases: list[str], extra_aliases: list[str]) -> list[str]:
    seen: set[str] = set()
    out: list[str] = []
    for a in list(base_aliases) + list(extra_aliases):
        cleaned = a.strip()
        if not cleaned:
            continue
        key = cleaned.lower()
        if key not in seen:
            seen.add(key)
            out.append(cleaned)
    return out


def build_catalog() -> dict:
    raw = json.loads(SRC_CANDIDATES.read_text(encoding="utf-8"))
    entries = raw["entries"]
    examples = raw["exactMatchExamples"]

    assert len(entries) == 120, f"Expected 120 locked base candidates, got {len(entries)}"
    base_alias_count = sum(len(e.get("aliases", [])) for e in entries)
    assert base_alias_count == 176, f"Expected 176 locked base aliases, got {base_alias_count}"
    assert len(examples) == 18, f"Expected 18 exactMatchExamples, got {len(examples)}"

    supp = json.loads(SRC_SUPPLEMENT.read_text(encoding="utf-8"))
    extra_alias_map: dict[str, list[str]] = supp.get("additionalAliasesByName", {})
    extra_entries: list[dict] = supp.get("additionalEntries", [])

    # Validate every linkedServiceId exists in service_groups.json!
    sg_doc = json.loads(SRC_SERVICE_GROUPS.read_text(encoding="utf-8"))
    valid_service_ids = {s["id"] for g in sg_doc.get("groups", []) for s in g.get("services", [])}

    categories_ordered: list[str] = []
    seen_names: set[str] = set()
    out_entries: list[dict] = []

    for idx, e in enumerate(entries):
        name = e["name"]
        cat = e["category"]
        if cat not in categories_ordered:
            categories_ordered.append(cat)
        seen_names.add(name.lower())

        py_full, py_init = PINYIN_MAP[name]
        verified_info = DEVICE_VERIFIED_BUNDLES.get(name)
        verified_bundle = verified_info[0] if verified_info else ""
        identity_status = "device_verified" if verified_info else "unverified_candidate"
        identity_source = verified_info[1] if verified_info else "尚未在授权 HarmonyOS 7.0 真机核验真实 bundleName"
        linked = LINKED_SERVICES.get(name, [])
        for sid in linked:
            assert sid in valid_service_ids, f"Candidate '{name}' links unknown serviceId '{sid}'"
        variant = "shared_container" if name in ("华为浏览器", "Chrome", "Microsoft Edge", "Firefox", "QQ浏览器", "UC浏览器") else (
            "web_service" if (linked and not verified_bundle) else "native_app"
        )
        merged_aliases = merge_unique_aliases(e.get("aliases", []), extra_alias_map.get(name, []))
        out_entries.append({
            "stableId": make_stable_id(idx, name, py_full),
            "name": name,
            "category": cat,
            "aliases": merged_aliases,
            "pinyinFull": py_full,
            "pinyinInitials": py_init,
            "priorityBatch": 1 if name in BATCH1_NAMES else 2,
            "iconKey": ICON_MAP.get(name, "app_generic"),
            "developerZh": DEVELOPER_NOTES.get(name, cat),
            "variantType": variant,
            "identityStatus": identity_status,
            "verifiedBundleName": verified_bundle,
            "identitySourceZh": identity_source,
            "linkedServiceIds": linked,
            "hasCnOverlapRisk": name in DOMESTIC_CN_OVERLAP_NAMES,
            "disambiguationNoteZh": DISAMBIGUATION_NOTES.get(
                name,
                f"仅针对“{name}”单项；不自动联动同厂商其他应用或共享容器。"
            ),
        })
        if name in NATIVE_REFERENCE_BUNDLES:
            assert variant == "native_app" and not verified_bundle and not linked
            out_entries[-1]["referenceBundleName"] = NATIVE_REFERENCE_BUNDLES[name]
            out_entries[-1]["identitySourceZh"] = "HarmonyOS 7.0 测试机已核对正式版标识，本机安装及流量状态未知"

    # Append deduplicated supplementary overseas entries starting cleanly at cand_121_...
    next_idx = len(out_entries)
    for se in extra_entries:
        name = se["name"].strip()
        assert name.lower() not in seen_names, f"Duplicate supplementary candidate name: {name}"
        seen_names.add(name.lower())
        cat = se["category"].strip()
        assert cat in categories_ordered, f"Supplementary candidate '{name}' uses unknown category '{cat}'"
        py_full = se["pinyinFull"].strip()
        py_init = se["pinyinInitials"].strip()
        linked = list(se.get("linkedServiceIds", []))
        for sid in linked:
            assert sid in valid_service_ids, f"Supplementary candidate '{name}' links unknown serviceId '{sid}'"
        variant_override = se.get("variantType", "").strip() if isinstance(se.get("variantType"), str) else ""
        if variant_override:
            assert variant_override in ("native_app", "web_service", "shared_container"), (
                f"Supplementary candidate '{name}' uses invalid variantType '{variant_override}'"
            )
            variant = variant_override
        else:
            variant = "web_service" if linked else "native_app"
        clue_bundle = se.get("thirdPartyClueBundleName", "").strip() if isinstance(se.get("thirdPartyClueBundleName"), str) else ""
        clue_source = se.get("clueSourceZh", "").strip() if isinstance(se.get("clueSourceZh"), str) else ""
        entry_obj = {
            "stableId": make_stable_id(next_idx, name, py_full),
            "name": name,
            "category": cat,
            "aliases": merge_unique_aliases(se.get("aliases", []), []),
            "pinyinFull": py_full,
            "pinyinInitials": py_init,
            "priorityBatch": int(se.get("priorityBatch", 2)),
            "iconKey": se.get("iconKey", "app_generic"),
            "developerZh": se.get("developerZh", cat),
            "variantType": variant,
            "identityStatus": "unverified_candidate",
            "verifiedBundleName": "",
            "identitySourceZh": clue_source if clue_source else "尚未在授权 HarmonyOS 7.0 真机核验真实 bundleName",
            "linkedServiceIds": linked,
            "hasCnOverlapRisk": False,
            "disambiguationNoteZh": se.get(
                "disambiguationNoteZh",
                f"仅针对“{name}”单项；不自动联动同厂商其他应用或共享容器。"
            ),
        }
        if clue_bundle:
            entry_obj["thirdPartyClueBundleName"] = clue_bundle
            entry_obj["clueSourceZh"] = clue_source if clue_source else "仅来自第三方线索，尚未获厂商或授权真机核实。"
        out_entries.append(entry_obj)
        next_idx += 1

    # Merge 157 versioned HarmonyOS phone presets (strictly data-only; NEVER auto-verifies or expands VPN scope!)
    presets_doc = json.loads(SRC_PRESETS.read_text(encoding="utf-8"))
    preset_apps: list[dict] = presets_doc["apps"]
    assert len(preset_apps) == 157, f"Expected 157 preset apps, got {len(preset_apps)}"
    exact_bundles = [p["bundleName"] for p in preset_apps]
    assert len(set(exact_bundles)) == 157, "Preset bundleNames must be 157 unique exact strings"
    preset_alias_total = sum(len(p.get("aliases", [])) for p in preset_apps)
    assert preset_alias_total == 246, f"Expected 246 preset aliases, got {preset_alias_total}"
    huawei_doc_count = sum(1 for p in preset_apps if p.get("evidenceLevel") == "华为公开文档")
    third_party_count = sum(1 for p in preset_apps if p.get("evidenceLevel") == "第三方候选")
    assert huawei_doc_count == 89, f"Expected 89 华为公开文档 records, got {huawei_doc_count}"
    assert third_party_count == 68, f"Expected 68 第三方候选 records, got {third_party_count}"

    PRESET_OVERLAP_MAP: dict[str, str] = {
        "hmos_com_easy_hmos_abroad": "cand_132_chujingyi",
        "hmos_com_droi_tong": "cand_133_zhuoyitong",
    }
    PRESET_CATEGORY_MAP: dict[str, str] = {
        "即时通讯": "即时通讯",
        "影音与直播": "影音与直播",
        "购物与生活": "购物与生活",
        "游戏与资讯": "游戏与资讯",
        "地图与出行": "地图与出行",
        "浏览器与邮箱": "浏览器与邮箱",
        "社交与社区": "社交与社区",
        "音乐与阅读": "音乐与阅读",
        "协作与会议": "协作与会议",
        "AI 与搜索": "AI 与搜索",
        "文件与云服务": "文件与云服务",
        "开发与工具": "开发与工具",
        "原生应用": "开发与工具",
        "华为系统应用": "开发与工具",
        "兼容平台宿主": "开发与工具",
        "工具": "开发与工具",
        "音乐": "音乐与阅读",
        "办公软件": "协作与会议",
        "通讯": "即时通讯",
        "旅游": "地图与出行",
        "本地生活": "购物与生活",
        "银行": "购物与生活",
        "图像美化": "影音与直播",
        "汽车资讯": "游戏与资讯",
        "短视频": "影音与直播",
        "视频": "影音与直播",
        "电影票": "购物与生活",
        "招聘": "协作与会议",
        "外卖": "购物与生活",
        "浏览器": "浏览器与邮箱",
        "直播": "影音与直播",
        "K歌": "音乐与阅读",
        "用车": "地图与出行",
        "运动": "购物与生活",
        "翻译": "开发与工具",
        "射击": "游戏与资讯",
        "斗地主": "游戏与资讯",
        "大小": "游戏与资讯",
        "赛车": "游戏与资讯",
    }
    PRESET_PINYIN_MAP: dict[str, tuple[str, str]] = {
        "中国农业银行": ("zhongguonongyeyinhang", "zgnyyh"),
        "中国建设银行": ("zhongguojiansheyinhang", "zgjsyh"),
        "西瓜视频": ("xiguashipin", "xgsp"),
        "中国工商银行": ("zhongguogongshangyinhang", "zggsyh"),
        "交管12123": ("jiaoguan12123", "jg12123"),
        "唯品会": ("weipinhui", "wph"),
        "阿里巴巴": ("alibaba", "albb"),
        "红果免费短剧": ("hongguomianfeiduanju", "hgmfdj"),
        "去哪儿旅行": ("qunaerlvxing", "qnelx"),
        "中国银行": ("zhongguoyinhang", "zgyh"),
        "剪映": ("jianying", "jy"),
        "得物": ("dewu", "dw"),
        "开心消消乐": ("kaixinxiaoxiaole", "kxxxl"),
        "金铲铲之战": ("jinchanchanzhizhan", "jcczz"),
        "地铁跑酷": ("ditiepaoku", "dtpk"),
        "智慧生活": ("zhihuishenghuo", "zhsh"),
        "计算器": ("jisuanqi", "jsq"),
        "日历": ("rili", "rl"),
        "相机": ("xiangji", "xj"),
        "时钟": ("shizhong", "sz"),
        "云空间": ("yunkongjian", "ykj"),
        "文件管理": ("wenjianguanli", "wjgl"),
        "运动健康": ("yundongjiankang", "ydjk"),
        "天际通": ("tianjitong", "tjt"),
        "畅连": ("changlian", "cl"),
        "备忘录": ("beiwanglu", "bwl"),
        "图库": ("tuku", "tk"),
        "玩机技巧": ("wanjijiqiao", "wjjq"),
        "华为商城": ("huaweishangcheng", "hwsc"),
        "华为钱包": ("huaweiqianbao", "hwqb"),
        "华为应用市场": ("huaweiyingyongshichang", "hwyysc"),
        "华为阅读": ("huaweiyuedu", "hwyd"),
        "指南针": ("zhinanzhen", "znz"),
        "游戏中心": ("youxizhongxin", "yxzx"),
        "华为视频": ("huaweishipin", "hwsp"),
        "华为音乐": ("huaweiyinyue", "hwyy"),
        "主题": ("zhuti", "zt"),
        "天气": ("tianqi", "tq"),
        "手机克隆": ("shoujikelong", "sjkl"),
        "电子邮件": ("dianziyoujian", "dzyj"),
        "我的华为": ("wodehuawei", "wdhw"),
        "遥控器": ("yaokongqi", "ykq"),
        "录音机": ("luyinji", "lyj"),
        "小游戏": ("xiaoyouxi", "xyx"),
        "小艺": ("xiaoyi", "xy"),
        "华为笔记": ("huaweibiji", "hwbj"),
        "WeLink": ("welink", "wl"),
        "酷安": ("kuan", "ka"),
        "汽水音乐": ("qishuiyinyue", "qsyy"),
        "扫描全能王": ("saomiaoquannengwang", "smqnw"),
        "企查查": ("qichacha", "qcc"),
        "七猫免费小说": ("qimaomianfeixiaoshuo", "qmmfxs"),
        "小黑盒": ("xiaoheihe", "xhh"),
        "千问办公": ("qianwenbangong", "qwbg"),
        "天眼查": ("tianyancha", "tyc"),
        "国家反诈中心": ("guojiafanzhazhongxin", "gjfzzx"),
        "中国移动": ("zhongguoyidong", "zgyd"),
        "同程旅行": ("tongchenglvxing", "tclx"),
        "个人所得税": ("gerensuodeshui", "grsds"),
        "58同城": ("58tongcheng", "58tc"),
        "邮储银行": ("youchuyinhang", "ycyh"),
        "中国电信": ("zhongguodianxin", "zgdx"),
        "美图秀秀": ("meituxiuxiu", "mtxx"),
        "中国联通": ("zhongguoliantong", "zglt"),
        "招商银行": ("zhaoshangyinhang", "zsyh"),
        "迅雷": ("xunlei", "xl"),
        "懂车帝": ("dongchedi", "dcd"),
        "抖音极速版": ("douyinjisuban", "dyjsb"),
        "芒果TV": ("mangguotv", "mgtv"),
        "大麦": ("damai", "dm"),
        "BOSS直聘": ("bosszhipin", "bosszp"),
        "美团外卖": ("meituanwaimai", "mtwm"),
        "菜鸟": ("cainiao", "cn"),
        "交通银行": ("jiaotongyinhang", "jtyh"),
        "央视频": ("yangshipin", "ysp"),
        "悟空浏览器": ("wukongliulanqi", "wkllq"),
        "咪咕视频": ("migushipin", "mgsp"),
        "全民K歌": ("quanminkge", "qmkg"),
        "哈啰": ("haluo", "hl"),
        "顺丰速运": ("shunfengsuyun", "sfsy"),
        "Keep": ("keep", "keep"),
        "网易有道词典": ("wangyiyoudaocidian", "wyydcd"),
        "虎牙直播": ("huyazhibo", "hyzb"),
        "WorkBuddy": ("workbuddy", "wb"),
        "360浏览器": ("360liulanqi", "360llq"),
        "百度文库": ("baiduwenku", "bdwk"),
        "有道翻译官": ("youdaofanyiguan", "ydfyg"),
        "三角洲行动": ("sanjiaozhouxingdong", "sjzxd"),
        "欢乐斗地主": ("huanledoudizhu", "hlddz"),
        "英雄联盟手游": ("yingxionglianmengshouyou", "yxlmsy"),
        "QQ飞车": ("qqfeiche", "qqfc"),
        "猫途鹰": ("maotuying", "mty"),
        "飞连": ("feilian", "fl"),
    }
    PRESET_DISAMBIGUATION: dict[str, str] = {
        "Keep": "国内健身应用 Keep（com.gotokeep.hm.keep），严格区别于 Google Keep 笔记，不自动联动。",
        "抖音极速版": "国内抖音极速版，严格区别于标准版抖音与海外版 TikTok，不自动联动。",
        "QQ飞车": "独立游戏客户端，不联动 QQ、QQ音乐、QQ浏览器 或 QQ邮箱。",
        "美团外卖": "独立外卖应用，区别于美团主客户端。",
        "淘宝闪购": "与旧名“饿了么”共用 cand_098_eleme（me.ele.eleme），不联动淘宝主客户端。",
        "出境易": "兼容平台宿主（含别名“出镜易”），排除同名元服务、安卓包与桌面快捷方式；识别宿主不能推定全部子应用均走代理。",
        "卓易通": "兼容平台宿主（独立适配，不与出境易混用），排除同名元服务、安卓包与桌面快捷方式；识别宿主不能推定全部子应用均走代理。",
    }

    by_id: dict[str, dict] = {item["stableId"]: item for item in out_entries}
    merged_cand_count = 0
    merged_overlap_count = 0
    added_preset_count = 0
    documented_probe_entries: list[dict] = []
    project_review_entries: list[dict] = []

    for p in preset_apps:
        p_sid = p["stableId"].strip()
        p_bundle = p["bundleName"].strip()
        p_name = p["name"].strip()
        p_role = p.get("role", "原生应用").strip()
        p_cat = p.get("category", "工具").strip()
        p_evidence = p.get("evidenceLevel", "第三方候选").strip()
        p_sources = list(p.get("sources", []))
        p_market = p.get("marketAppId", "").strip()
        p_doc_url = p.get("documentedProbeUrl", "").strip()
        p_probe_src = p.get("probeSource", "").strip()
        p_review_schemes = list(p.get("projectSchemesForReview", []))
        p_aliases = list(p.get("aliases", []))

        assert p.get("defaultSelected", False) is False, f"Preset must NEVER defaultSelected=True: {p_name}"
        assert p.get("initialPresence", "unknown") == "unknown", f"Preset initialPresence must be unknown: {p_name}"
        if p_market:
            assert p_market != p_bundle, f"marketAppId must not equal bundleName for {p_name}"

        if p_doc_url:
            documented_probe_entries.append({
                "stableId": PRESET_OVERLAP_MAP.get(p_sid, p_sid),
                "name": p_name,
                "bundleName": p_bundle,
                "documentedProbeUrl": p_doc_url,
                "probeSource": p_probe_src,
            })
        if p_review_schemes:
            project_review_entries.append({
                "stableId": PRESET_OVERLAP_MAP.get(p_sid, p_sid),
                "name": p_name,
                "bundleName": p_bundle,
                "projectSchemesForReview": p_review_schemes,
            })

        target_id = p_sid if p_sid in by_id else PRESET_OVERLAP_MAP.get(p_sid, "")
        if target_id and target_id in by_id:
            existing = by_id[target_id]
            extra_names = [p_name] if p_name.lower() != existing["name"].lower() else []
            existing["aliases"] = merge_unique_aliases(existing["aliases"], extra_names + p_aliases)
            existing["presetStableId"] = p_sid
            existing["presetBundleName"] = p_bundle
            existing["presetRole"] = p_role
            existing["presetCategory"] = p_cat
            existing["evidenceLevel"] = p_evidence
            existing["presetSources"] = p_sources
            if p_market:
                existing["marketAppId"] = p_market
            if p_doc_url:
                existing["documentedProbeUrl"] = p_doc_url
                existing["probeSource"] = p_probe_src
            if p_review_schemes:
                existing["projectSchemesForReview"] = p_review_schemes
            if target_id == "cand_098_eleme":
                existing["disambiguationNoteZh"] = "旧名“饿了么”与新名“淘宝闪购”共用 cand_098_eleme（me.ele.eleme），不联动淘宝主客户端。"
            elif target_id == "cand_133_zhuoyitong":
                existing["identitySourceZh"] = "华为公开系统图标文档已收录 com.droi.tong；本机安装、独立授权及子应用隔离仍需另行核实。"
                existing["disambiguationNoteZh"] = PRESET_DISAMBIGUATION["卓易通"]
            elif target_id == "cand_132_chujingyi":
                existing["identitySourceZh"] = "com.easy.hmos.abroad 仅来自第三方候选资料；本机安装、独立授权及子应用隔离仍需另行核实。"
                existing["disambiguationNoteZh"] = PRESET_DISAMBIGUATION["出境易"]
            if p_sid in PRESET_OVERLAP_MAP:
                merged_overlap_count += 1
            else:
                merged_cand_count += 1
            continue

        assert p_name in PRESET_PINYIN_MAP, f"Missing pinyin mapping for new preset '{p_name}'"
        py_full, py_init = PRESET_PINYIN_MAP[p_name]
        mapped_cat = PRESET_CATEGORY_MAP.get(p_cat, "开发与工具")
        variant = "shared_container" if p_role in ("浏览器", "兼容平台宿主") else "native_app"
        is_domestic = p_name not in ("WeLink", "WorkBuddy", "猫途鹰")
        new_obj = {
            "stableId": p_sid,
            "name": p_name,
            "category": mapped_cat,
            "aliases": merge_unique_aliases(p_aliases, []),
            "pinyinFull": py_full,
            "pinyinInitials": py_init,
            "priorityBatch": 2,
            "iconKey": "app_generic",
            "developerZh": f"{p_role} · {p_evidence}",
            "variantType": variant,
            "identityStatus": "unverified_candidate",
            "verifiedBundleName": "",
            "presetStableId": p_sid,
            "presetBundleName": p_bundle,
            "presetRole": p_role,
            "presetCategory": p_cat,
            "evidenceLevel": p_evidence,
            "presetSources": p_sources,
            "identitySourceZh": (
                f"华为公开文档已收录（{p_bundle}）；本机安装状态与实际流量仍待核验"
                if p_evidence == "华为公开文档"
                else f"第三方候选资料收录（{p_bundle}）；本机安装状态与实际流量仍待核验"
            ),
            "linkedServiceIds": [],
            "hasCnOverlapRisk": is_domestic,
            "disambiguationNoteZh": PRESET_DISAMBIGUATION.get(
                p_name,
                f"仅针对“{p_name}”单项预设；不自动联动同厂商其他应用、元服务或桌面快捷方式。"
            ),
        }
        if p_market:
            new_obj["marketAppId"] = p_market
        if p_doc_url:
            new_obj["documentedProbeUrl"] = p_doc_url
            new_obj["probeSource"] = p_probe_src
        if p_review_schemes:
            new_obj["projectSchemesForReview"] = p_review_schemes
        out_entries.append(new_obj)
        by_id[p_sid] = new_obj
        added_preset_count += 1

    assert merged_cand_count == 62, f"Expected 62 cand_ merges, got {merged_cand_count}"
    assert merged_overlap_count == 2, f"Expected 2 container overlap merges, got {merged_overlap_count}"
    assert added_preset_count == 93, f"Expected 93 new hmos_ additions, got {added_preset_count}"
    assert len(categories_ordered) == 12, f"Expected 12 categories, got {len(categories_ordered)}"

    combined_sha256 = hashlib.sha256(
        SRC_CANDIDATES.read_bytes() + b"\n" + SRC_SUPPLEMENT.read_bytes()
        + b"\n" + SRC_PRESETS.read_bytes()
        + b"\n" + json.dumps(NATIVE_REFERENCE_BUNDLES, sort_keys=True).encode("utf-8")
    ).hexdigest()
    total_aliases = sum(len(item["aliases"]) for item in out_entries)
    linked_count = sum(1 for item in out_entries if len(item["linkedServiceIds"]) > 0)

    manifest = {
        "schemaVersion": 1,
        "catalogVersion": CATALOG_VERSION,
        "presetSourceFile": "third_party/catalog/LinkFlow-HarmonyOS-presets.json",
        "presetSourceSha256": hashlib.sha256(SRC_PRESETS.read_bytes()).hexdigest(),
        "totalRead": len(preset_apps),
        "uniqueBundleCount": len(set(exact_bundles)),
        "presetAliasCount": preset_alias_total,
        "mixedCaseBundleNames": sorted([b for b in exact_bundles if b != b.lower()]),
        "byEvidence": {
            "华为公开文档": huawei_doc_count,
            "第三方候选": third_party_count,
        },
        "mergedExistingCandIds": merged_cand_count,
        "mergedContainerOverlaps": merged_overlap_count,
        "addedNewEntries": added_preset_count,
        "marketAppIdMetadataOnlyCount": sum(1 for p in preset_apps if p.get("marketAppId")),
        "defaultSelectedCount": 0,
        "initialPresenceAllUnknown": True,
        "documentedProbeUrlCount": len(documented_probe_entries),
        "documentedProbeUrls": documented_probe_entries,
        "projectSchemesForReviewCount": len(project_review_entries),
        "nonAutoDetectableCount": len(preset_apps) - len(project_review_entries),
        "noteZh": "presetBundleName 仅供搜索与身份参考，marketAppId 绝不用于 VPN；非空包名或单次布尔命中绝不自动升格为 device_verified。",
    }

    return {
        "schemaVersion": 1,
        "catalogVersion": CATALOG_VERSION,
        "sourceDoc": "docs/stage2-app-search-candidates.json + third_party/catalog/overseas-app-catalog-supplement.json + third_party/catalog/LinkFlow-HarmonyOS-presets.json + NATIVE_REFERENCE_BUNDLES",
        "sourceSha256": combined_sha256,
        "baseCandidateCount": 120,
        "baseAliasCount": base_alias_count,
        "candidateCount": len(out_entries),
        "categoryCount": len(categories_ordered),
        "aliasCount": total_aliases,
        "linkedWebsiteServiceCount": linked_count,
        "presetMergedCount": merged_cand_count + merged_overlap_count,
        "presetAddedCount": added_preset_count,
        "categories": categories_ordered,
        "entries": out_entries,
        "exactMatchExamples": examples,
    }, manifest


def render_ets(doc: dict) -> str:
    lines: list[str] = [
        "// AUTO-GENERATED from docs/stage2-app-search-candidates.json + third_party/catalog/overseas-app-catalog-supplement.json",
        "// + third_party/catalog/LinkFlow-HarmonyOS-presets.json + NATIVE_REFERENCE_BUNDLES",
        "// by scripts/build_app_search_catalog.py. DO NOT EDIT BY HAND.",
        "",
        "export type CatalogVariantType = 'native_app' | 'web_service' | 'shared_container';",
        "export type CatalogIdentityStatus = 'device_verified' | 'unverified_candidate';",
        "",
        "export interface AppCatalogCandidate {",
        "  stableId: string;",
        "  name: string;",
        "  category: string;",
        "  aliases: Array<string>;",
        "  pinyinFull: string;",
        "  pinyinInitials: string;",
        "  priorityBatch: number;",
        "  iconKey: string;",
        "  developerZh: string;",
        "  variantType: CatalogVariantType;",
        "  identityStatus: CatalogIdentityStatus;",
        "  verifiedBundleName: string;",
        "  referenceBundleName?: string;",
        "  thirdPartyClueBundleName?: string;",
        "  clueSourceZh?: string;",
        "  presetStableId?: string;",
        "  presetBundleName?: string;",
        "  presetRole?: string;",
        "  presetCategory?: string;",
        "  evidenceLevel?: string;",
        "  presetSources?: Array<string>;",
        "  marketAppId?: string;",
        "  documentedProbeUrl?: string;",
        "  probeSource?: string;",
        "  projectSchemesForReview?: Array<string>;",
        "  identitySourceZh: string;",
        "  linkedServiceIds: Array<string>;",
        "  hasCnOverlapRisk: boolean;",
        "  disambiguationNoteZh: string;",
        "}",
        "",
        f"export const APP_CATALOG_VERSION: string = {json.dumps(doc['catalogVersion'], ensure_ascii=False)};",
        f"export const APP_CATALOG_SOURCE_SHA256: string = {json.dumps(doc['sourceSha256'], ensure_ascii=False)};",
        f"export const APP_CATALOG_CATEGORIES: Array<string> = {json.dumps(doc['categories'], ensure_ascii=False)};",
        "",
        "export function createBuiltinAppCatalogCandidates(): Array<AppCatalogCandidate> {",
        "  const items: Array<AppCatalogCandidate> = [",
    ]
    for item in doc["entries"]:
        lines.append("    {")
        lines.append(f"      stableId: {json.dumps(item['stableId'], ensure_ascii=False)},")
        lines.append(f"      name: {json.dumps(item['name'], ensure_ascii=False)},")
        lines.append(f"      category: {json.dumps(item['category'], ensure_ascii=False)},")
        lines.append(f"      aliases: {json.dumps(item['aliases'], ensure_ascii=False)},")
        lines.append(f"      pinyinFull: {json.dumps(item['pinyinFull'], ensure_ascii=False)},")
        lines.append(f"      pinyinInitials: {json.dumps(item['pinyinInitials'], ensure_ascii=False)},")
        lines.append(f"      priorityBatch: {item['priorityBatch']},")
        lines.append(f"      iconKey: {json.dumps(item['iconKey'], ensure_ascii=False)},")
        lines.append(f"      developerZh: {json.dumps(item['developerZh'], ensure_ascii=False)},")
        lines.append(f"      variantType: {json.dumps(item['variantType'], ensure_ascii=False)},")
        lines.append(f"      identityStatus: {json.dumps(item['identityStatus'], ensure_ascii=False)},")
        lines.append(f"      verifiedBundleName: {json.dumps(item['verifiedBundleName'], ensure_ascii=False)},")
        for opt_key in (
            "referenceBundleName",
            "thirdPartyClueBundleName",
            "clueSourceZh",
            "presetStableId",
            "presetBundleName",
            "presetRole",
            "presetCategory",
            "evidenceLevel",
            "presetSources",
            "marketAppId",
            "documentedProbeUrl",
            "probeSource",
            "projectSchemesForReview",
        ):
            if opt_key in item:
                lines.append(f"      {opt_key}: {json.dumps(item[opt_key], ensure_ascii=False)},")
        lines.append(f"      identitySourceZh: {json.dumps(item['identitySourceZh'], ensure_ascii=False)},")
        lines.append(f"      linkedServiceIds: {json.dumps(item['linkedServiceIds'], ensure_ascii=False)},")
        lines.append(f"      hasCnOverlapRisk: {'true' if item['hasCnOverlapRisk'] else 'false'},")
        lines.append(f"      disambiguationNoteZh: {json.dumps(item['disambiguationNoteZh'], ensure_ascii=False)}")
        lines.append("    },")
    lines.append("  ];")
    lines.append("  return items;")
    lines.append("}")
    lines.append("")
    return "\n".join(lines)


def render_bundle_names_ets(doc: dict) -> str:
    """Exact names only, for the VPN extension process: same fields and format rule as AppSearchEngine."""
    names: set[str] = set()
    for item in doc["entries"]:
        for key in ("presetBundleName", "verifiedBundleName", "referenceBundleName"):
            name = (item.get(key) or "").strip()
            if 3 <= len(name) <= 128 and re.fullmatch(r"[a-zA-Z][a-zA-Z0-9_]*(\.[a-zA-Z][a-zA-Z0-9_]*)+", name):
                names.add(name)
    lines = [
        "// AUTO-GENERATED by scripts/build_app_search_catalog.py from the same sources as AppSearchCatalogData.ets.",
        "// DO NOT EDIT BY HAND. The VPN extension checks application names against this list without loading the",
        "// search catalog (names, aliases, pinyin) into its own process.",
        "const CATALOG_BUNDLE_NAMES: Array<string> = [",
    ]
    lines += [f"  {json.dumps(n)}," for n in sorted(names)]
    lines[-1] = lines[-1].rstrip(",")
    lines += [
        "];",
        "",
        "export class CatalogBundleNames {",
        "  public static isKnown(exactBundleName: string): boolean {",
        "    const name: string = exactBundleName.trim();",
        "    return name.length > 0 && CATALOG_BUNDLE_NAMES.indexOf(name) >= 0;",
        "  }",
        "",
        "  public static list(): Array<string> {",
        "    return CATALOG_BUNDLE_NAMES.slice();",
        "  }",
        "}",
        "",
    ]
    return "\n".join(lines)


def main() -> int:
    parser = argparse.ArgumentParser(description="Build or verify LinkFlow offline App Search Catalog")
    parser.add_argument("--verify", action="store_true", help="Verify generated catalog, preset manifest & ArkTS parity without overwriting")
    args = parser.parse_args()

    doc, manifest = build_catalog()
    expected_json = json.dumps(doc, ensure_ascii=False, indent=2) + "\n"
    expected_manifest = json.dumps(manifest, ensure_ascii=False, indent=2) + "\n"
    expected_ets = render_ets(doc)
    expected_bundles_ets = render_bundle_names_ets(doc)

    if args.verify:
        errors: list[str] = []
        if not OUT_RAWFILE.is_file() or OUT_RAWFILE.read_text(encoding="utf-8") != expected_json:
            errors.append(f"{OUT_RAWFILE} is missing or out of sync with catalog sources")
        if not OUT_PRESETS_MANIFEST.is_file() or OUT_PRESETS_MANIFEST.read_text(encoding="utf-8") != expected_manifest:
            errors.append(f"{OUT_PRESETS_MANIFEST} is missing or out of sync with preset source")
        if not OUT_ETS.is_file() or OUT_ETS.read_text(encoding="utf-8") != expected_ets:
            errors.append(f"{OUT_ETS} is missing or out of sync with catalog sources")
        if not OUT_BUNDLES_ETS.is_file() or OUT_BUNDLES_ETS.read_text(encoding="utf-8") != expected_bundles_ets:
            errors.append(f"{OUT_BUNDLES_ETS} is missing or out of sync with catalog sources")
        references = {i["name"]: i["referenceBundleName"] for i in doc["entries"] if "referenceBundleName" in i}
        if references != NATIVE_REFERENCE_BUNDLES or len(set(references.values())) != len(references):
            errors.append("Missing or ambiguous native reference mapping")
        # Guarantee ZERO guessed Android packages, ZERO clue/preset auto-promotion to device_verified, and marketAppId isolation!
        for item in doc["entries"]:
            b = item["verifiedBundleName"]
            if item["identityStatus"] == "device_verified":
                if b != "com.huawei.hmos.browser":
                    errors.append(f"Unexpected unverified bundle marked device_verified: {item['name']} -> {b}")
            elif b != "":
                errors.append(f"Unverified candidate must have empty verifiedBundleName: {item['name']} -> {b}")
            if item.get("thirdPartyClueBundleName") and (item["identityStatus"] == "device_verified" or b != "" or "referenceBundleName" in item):
                errors.append(f"Clue-only entry must never be promoted to verified/reference: {item['name']}")
            if item.get("marketAppId") and item.get("marketAppId") in (b, item.get("presetBundleName", ""), item.get("referenceBundleName", "")):
                errors.append(f"marketAppId must never be used as bundleName: {item['name']}")
        if errors:
            print("APP SEARCH CATALOG VERIFICATION FAILED:")
            for e in errors:
                print(f"  - {e}")
            return 1
        print(
            f"APP SEARCH CATALOG VERIFIED: {doc['categoryCount']} categories, "
            f"{doc['candidateCount']} candidates (120 base + 13 overseas/container + {manifest['addedNewEntries']} new hmos_), "
            f"{doc['aliasCount']} aliases, {doc['linkedWebsiteServiceCount']} website-linked, "
            f"{manifest['totalRead']} presets merged ({manifest['mergedExistingCandIds']} cand_ + {manifest['mergedContainerOverlaps']} container + {manifest['addedNewEntries']} new), "
            f"{manifest['documentedProbeUrlCount']} documentedProbeUrls, 1 device_verified bundle, {len(references)} opt-in native references, 0 guessed Android packages."
        )
        return 0

    OUT_RAWFILE.parent.mkdir(parents=True, exist_ok=True)
    OUT_RAWFILE.write_text(expected_json, encoding="utf-8")
    OUT_PRESETS_MANIFEST.write_text(expected_manifest, encoding="utf-8")
    OUT_ETS.write_text(expected_ets, encoding="utf-8")
    OUT_BUNDLES_ETS.write_text(expected_bundles_ets, encoding="utf-8")
    print(
        f"GENERATED APP SEARCH CATALOG ({doc['catalogVersion']}): "
        f"{doc['categoryCount']} categories, {doc['candidateCount']} candidates, "
        f"{doc['aliasCount']} aliases, {doc['linkedWebsiteServiceCount']} website-linked, "
        f"{manifest['totalRead']} presets integrated."
    )
    return 0


if __name__ == "__main__":
    sys.exit(main())
