#!/usr/bin/env python3
"""Builds and verifies LinkFlow's offline 120-candidate App Search Catalog from
docs/stage2-app-search-candidates.json into ArkTS & rawfile assets.

Strictly enforces:
- 100% parity with docs/stage2-app-search-candidates.json (12 categories, 120 candidates, 176 aliases, 18 examples).
- ZERO guessed Android package names; ONLY device-verified HarmonyOS bundleName(s) are marked 'device_verified'.
- Honest disambiguation metadata for QQ vs QQ Music/Browser/Mail/TIM, WeChat vs WeCom/WeRead,
  WhatsApp vs WhatsApp Business/Web/Shared Container.
"""

from __future__ import annotations

import argparse
import hashlib
import json
import sys
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parent.parent
SRC_CANDIDATES = REPO_ROOT / "docs" / "stage2-app-search-candidates.json"
OUT_RAWFILE = REPO_ROOT / "app" / "entry" / "src" / "main" / "resources" / "rawfile" / "rules" / "app_search_catalog.json"
OUT_ETS = REPO_ROOT / "app" / "entry" / "src" / "main" / "ets" / "core" / "AppSearchCatalogData.ets"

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
    "ChatGPT",
    "Gemini",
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

# Non-spillover isolated service rule IDs (never links QQ -> all Tencent or WhatsApp -> all Meta!).
LINKED_SERVICES: dict[str, list[str]] = {
    "WhatsApp": ["whatsapp_core"],
    "Telegram": ["telegram_core"],
    "GitHub": ["github_core"],
    "ChatGPT": ["openai_chatgpt_web", "openai_api_core", "openai_assets_voice"],
    "Gemini": ["google_gemini"],
    "Google 搜索": ["google_search"],
    "Gmail": ["google_gmail"],
    "YouTube": ["google_youtube"],
    "YouTube Music": ["google_youtube"],
    "Google Maps": ["google_maps"],
    "Google Photos": ["google_photos"],
    "Google Drive": ["google_drive"],
    "Google Docs": ["google_workspace_docs"],
    "Google Sheets": ["google_workspace_docs"],
    "Google Slides": ["google_workspace_docs"],
    "Google Keep": ["google_workspace_docs"],
    "Google Earth": ["google_maps"],
    "Google News": ["google_search"],
    "Google 日历": ["google_calendar"],
    "Google 翻译": ["google_translate"],
    "Google Meet": ["google_meet"],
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
    "WhatsApp": "WhatsApp 普通版（区别于 WhatsApp Business 商业版、WhatsApp 网页版及共享宿主）；不联动 Facebook / Instagram / Threads。",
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
    "华为浏览器": "华为 · 系统原生浏览器",
    "ChatGPT": "OpenAI · AI 服务",
    "Gemini": "Google · AI 服务",
}


def make_stable_id(idx: int, name: str, pinyin_full: str) -> str:
    slug = "".join(ch if ch.isalnum() else "_" for ch in pinyin_full.lower()).strip("_")
    while "__" in slug:
        slug = slug.replace("__", "_")
    return f"cand_{idx + 1:03d}_{slug}"


def build_catalog() -> dict:
    raw = json.loads(SRC_CANDIDATES.read_text(encoding="utf-8"))
    entries = raw["entries"]
    examples = raw["exactMatchExamples"]

    assert len(entries) == 120, f"Expected 120 candidates, got {len(entries)}"
    total_aliases = sum(len(e.get("aliases", [])) for e in entries)
    assert total_aliases == 176, f"Expected 176 aliases, got {total_aliases}"
    assert len(examples) == 18, f"Expected 18 exactMatchExamples, got {len(examples)}"

    categories_ordered: list[str] = []
    out_entries: list[dict] = []
    for idx, e in enumerate(entries):
        name = e["name"]
        cat = e["category"]
        if cat not in categories_ordered:
            categories_ordered.append(cat)
        py_full, py_init = PINYIN_MAP[name]
        verified_info = DEVICE_VERIFIED_BUNDLES.get(name)
        verified_bundle = verified_info[0] if verified_info else ""
        identity_status = "device_verified" if verified_info else "unverified_candidate"
        identity_source = verified_info[1] if verified_info else "尚未在授权 HarmonyOS 7.0 真机核验真实 bundleName"
        linked = LINKED_SERVICES.get(name, [])
        variant = "shared_container" if name in ("华为浏览器", "Chrome", "Microsoft Edge", "Firefox", "QQ浏览器", "UC浏览器") else (
            "web_service" if (linked and not verified_bundle) else "native_app"
        )
        out_entries.append({
            "stableId": make_stable_id(idx, name, py_full),
            "name": name,
            "category": cat,
            "aliases": e.get("aliases", []),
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

    assert len(categories_ordered) == 12, f"Expected 12 categories, got {len(categories_ordered)}"
    source_sha256 = hashlib.sha256(SRC_CANDIDATES.read_bytes()).hexdigest()
    return {
        "schemaVersion": 1,
        "catalogVersion": "2026.12.18-r1",
        "sourceDoc": "docs/stage2-app-search-candidates.json",
        "sourceSha256": source_sha256,
        "candidateCount": len(out_entries),
        "categoryCount": len(categories_ordered),
        "aliasCount": total_aliases,
        "categories": categories_ordered,
        "entries": out_entries,
        "exactMatchExamples": examples,
    }


def render_ets(doc: dict) -> str:
    # Compact, strictly typed ArkTS module (zero any, zero untyped object literals, zero Record<>)
    lines: list[str] = [
        "// AUTO-GENERATED from docs/stage2-app-search-candidates.json by scripts/build_app_search_catalog.py",
        "// DO NOT EDIT BY HAND. Re-run `python3 scripts/build_app_search_catalog.py` after updating source candidates.",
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
    parser = argparse.ArgumentParser()
    parser.add_argument("--verify", action="store_true", help="Verify generated catalog files match source candidates")
    args = parser.parse_args()

    doc = build_catalog()
    raw_json = json.dumps(doc, ensure_ascii=False, indent=2) + "\n"
    ets_src = render_ets(doc)

    if args.verify:
        if not OUT_RAWFILE.is_file() or not OUT_ETS.is_file():
            print("ERROR: Generated app search catalog files missing.", file=sys.stderr)
            return 1
        if OUT_RAWFILE.read_text(encoding="utf-8") != raw_json:
            print(f"ERROR: {OUT_RAWFILE} out of sync with {SRC_CANDIDATES}", file=sys.stderr)
            return 1
        if OUT_ETS.read_text(encoding="utf-8") != ets_src:
            print(f"ERROR: {OUT_ETS} out of sync with {SRC_CANDIDATES}", file=sys.stderr)
            return 1
        print(
            f"APP CATALOG VERIFY PASS: categories={doc['categoryCount']} "
            f"candidates={doc['candidateCount']} aliases={doc['aliasCount']} "
            f"examples={len(doc['exactMatchExamples'])} verifiedBundles={len(DEVICE_VERIFIED_BUNDLES)}"
        )
        return 0

    OUT_RAWFILE.parent.mkdir(parents=True, exist_ok=True)
    OUT_RAWFILE.write_text(raw_json, encoding="utf-8")
    OUT_ETS.write_text(ets_src, encoding="utf-8")
    print(
        f"Built app search catalog: {OUT_RAWFILE.relative_to(REPO_ROOT)} & {OUT_ETS.relative_to(REPO_ROOT)} "
        f"(categories={doc['categoryCount']}, candidates={doc['candidateCount']}, aliases={doc['aliasCount']})"
    )
    return 0


if __name__ == "__main__":
    sys.exit(main())
