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
import sys
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parent.parent
SRC_CANDIDATES = REPO_ROOT / "docs" / "stage2-app-search-candidates.json"
SRC_SUPPLEMENT = REPO_ROOT / "third_party" / "catalog" / "overseas-app-catalog-supplement.json"
SRC_SERVICE_GROUPS = REPO_ROOT / "app" / "entry" / "src" / "main" / "resources" / "rawfile" / "rules" / "service_groups.json"
OUT_RAWFILE = REPO_ROOT / "app" / "entry" / "src" / "main" / "resources" / "rawfile" / "rules" / "app_search_catalog.json"
OUT_ETS = REPO_ROOT / "app" / "entry" / "src" / "main" / "ets" / "core" / "AppSearchCatalogData.ets"

CATALOG_VERSION = "2026.12.18-r3"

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
        out_entries.append({
            "stableId": make_stable_id(next_idx, name, py_full),
            "name": name,
            "category": cat,
            "aliases": merge_unique_aliases(se.get("aliases", []), []),
            "pinyinFull": py_full,
            "pinyinInitials": py_init,
            "priorityBatch": int(se.get("priorityBatch", 2)),
            "iconKey": se.get("iconKey", "app_generic"),
            "developerZh": se.get("developerZh", cat),
            "variantType": "web_service" if linked else "native_app",
            "identityStatus": "unverified_candidate",
            "verifiedBundleName": "",
            "identitySourceZh": "尚未在授权 HarmonyOS 7.0 真机核验真实 bundleName",
            "linkedServiceIds": linked,
            "hasCnOverlapRisk": False,
            "disambiguationNoteZh": se.get(
                "disambiguationNoteZh",
                f"仅针对“{name}”单项；不自动联动同厂商其他应用或共享容器。"
            ),
        })
        next_idx += 1

    assert len(categories_ordered) == 12, f"Expected 12 categories, got {len(categories_ordered)}"
    combined_sha256 = hashlib.sha256(
        SRC_CANDIDATES.read_bytes() + b"\n" + SRC_SUPPLEMENT.read_bytes()
        + b"\n" + json.dumps(NATIVE_REFERENCE_BUNDLES, sort_keys=True).encode("utf-8")
    ).hexdigest()
    total_aliases = sum(len(item["aliases"]) for item in out_entries)
    linked_count = sum(1 for item in out_entries if len(item["linkedServiceIds"]) > 0)

    return {
        "schemaVersion": 1,
        "catalogVersion": CATALOG_VERSION,
        "sourceDoc": "docs/stage2-app-search-candidates.json + third_party/catalog/overseas-app-catalog-supplement.json + NATIVE_REFERENCE_BUNDLES",
        "sourceSha256": combined_sha256,
        "baseCandidateCount": 120,
        "baseAliasCount": base_alias_count,
        "candidateCount": len(out_entries),
        "categoryCount": len(categories_ordered),
        "aliasCount": total_aliases,
        "linkedWebsiteServiceCount": linked_count,
        "categories": categories_ordered,
        "entries": out_entries,
        "exactMatchExamples": examples,
    }


def render_ets(doc: dict) -> str:
    lines: list[str] = [
        "// AUTO-GENERATED from docs/stage2-app-search-candidates.json + third_party/catalog/overseas-app-catalog-supplement.json + NATIVE_REFERENCE_BUNDLES",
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
        if "referenceBundleName" in item:
            lines.append(f"      referenceBundleName: {json.dumps(item['referenceBundleName'])},")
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


def main() -> int:
    parser = argparse.ArgumentParser(description="Build or verify LinkFlow offline App Search Catalog")
    parser.add_argument("--verify", action="store_true", help="Verify generated catalog & ArkTS parity without overwriting")
    args = parser.parse_args()

    doc = build_catalog()
    expected_json = json.dumps(doc, ensure_ascii=False, indent=2) + "\n"
    expected_ets = render_ets(doc)

    if args.verify:
        errors: list[str] = []
        if not OUT_RAWFILE.is_file() or OUT_RAWFILE.read_text(encoding="utf-8") != expected_json:
            errors.append(f"{OUT_RAWFILE} is missing or out of sync with catalog sources")
        if not OUT_ETS.is_file() or OUT_ETS.read_text(encoding="utf-8") != expected_ets:
            errors.append(f"{OUT_ETS} is missing or out of sync with catalog sources")
        references = {i["name"]: i["referenceBundleName"] for i in doc["entries"] if "referenceBundleName" in i}
        if references != NATIVE_REFERENCE_BUNDLES or len(set(references.values())) != len(references):
            errors.append("Missing or ambiguous native reference mapping")
        # Guarantee ZERO guessed Android package names!
        for item in doc["entries"]:
            b = item["verifiedBundleName"]
            if item["identityStatus"] == "device_verified":
                if b != "com.huawei.hmos.browser":
                    errors.append(f"Unexpected unverified bundle marked device_verified: {item['name']} -> {b}")
            elif b != "":
                errors.append(f"Unverified candidate must have empty verifiedBundleName: {item['name']} -> {b}")
        if errors:
            print("APP SEARCH CATALOG VERIFICATION FAILED:")
            for e in errors:
                print(f"  - {e}")
            return 1
        print(
            f"APP SEARCH CATALOG VERIFIED: {doc['categoryCount']} categories, "
            f"{doc['candidateCount']} candidates (120 base + {doc['candidateCount'] - 120} overseas), "
            f"{doc['aliasCount']} aliases, {doc['linkedWebsiteServiceCount']} website-linked, "
            f"{len(doc['exactMatchExamples'])} examples, 1 device_verified bundle, {len(references)} opt-in native references, 0 guessed Android packages."
        )
        return 0

    OUT_RAWFILE.parent.mkdir(parents=True, exist_ok=True)
    OUT_RAWFILE.write_text(expected_json, encoding="utf-8")
    OUT_ETS.write_text(expected_ets, encoding="utf-8")
    print(
        f"GENERATED APP SEARCH CATALOG ({doc['catalogVersion']}): "
        f"{doc['categoryCount']} categories, {doc['candidateCount']} candidates, "
        f"{doc['aliasCount']} aliases, {doc['linkedWebsiteServiceCount']} website-linked."
    )
    return 0


if __name__ == "__main__":
    sys.exit(main())
