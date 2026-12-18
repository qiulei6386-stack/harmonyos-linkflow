# LinkFlow 海外常用应用与网站分流覆盖矩阵

> **规则包版本**：`v2026.12.18-r3`（构建时间 `2026-12-18T12:50:00Z`）  
> **搜索目录版本**：`v2026.12.18-r2`（`131` 条候选 = `120` 锁定基础候选 + `11` 海外高频补充候选；`292` 条中英/简称/旧称/繁简别名；`60` 条可关联本地网站服务规则；`1` 条已真机核验鸿蒙身份）  
> **适用平台**：HarmonyOS 7.0（API 26）普通第三方应用权限（**零特权权限、零猜测 Android 包名、零上传清单/搜索词、零手动输入包名**）

---

## 1. 严格分层原则：网站规则 vs 原生 App 身份

| 能力维度 | 当前状态 | 界面诚实提示 |
|---|---|---|
| **本地离线搜索与别名识别** | 已在离线目录支持中英文、简称、旧称、繁简体（`臉書`/`推特網`/`領英`/`維基百科` 等）、全半角（`Ｘ`/`ＦＢ`）、大小写与单字精确置顶（`X`/`x`/`Ｘ` 仅命中 `X`）。 | 无需填写包名；未收录时仅可本地备忘或生成不含设备信息的匿名建议草稿。 |
| **浏览器内网站分流（域名 + 分流 DNS）** | 已在本地离线规则包 `service_groups.json` 中内置 **8 个服务组、55 项独立网站服务规则**，由 `ProfileConfigManager` 编译为真实 sing-box `lf-services-proxy` 规则集与远端加密 DNS 规则；同时内置完整递归解析的 **6397 后缀 + 296 精确国内域名** 与 **4106 IPv4 + 1346 IPv6 中国大陆 BGP 段**，并启用 sing-box v1.14.9 `evaluate` + `match_response (lf-cn-ip)` + `respond` 兜底识别未收录长尾国内网站。 | 当系统仅包含华为浏览器时，明确显示「**只影响浏览器里的 `<应用名>` 网站，不影响 `<应用名>` 应用**」，绝不宣称整款 App 已生效。 |
| **原生 HarmonyOS App 身份分流** | **仅 `华为浏览器`（`com.huawei.hmos.browser`）为真机实测 `device_verified`**。其余所有国内外应用（含 Facebook、X、Messenger、Instagram、Threads、Reddit、QQ、微信、WhatsApp 等）在未获授权真机实测核验前**均保持 `unverified_candidate`（`verifiedBundleName: ""`）**。 | 原生 App 尚未核验时，绝不伪造已安装或已整包分流；对有网站规则的海外应用提供清晰的「仅网站用 VPN」能力，对无网站规则且未核验的国内应用明确显示「暂时无法识别这个应用，设置还没生效」。 |
| **真实代理流量验证** | 本仓库本轮自动化测试均在离线环境通过真实 ArkTS 配置生成与规则路由模拟完成。**搜索命中或网页能打开不等于真机真实走代理**。 | 真实代理出口与端到端流量验证全部标注为**待 HarmonyOS 7.0 真机验证**。 |

---

## 2. 规则包与目录版本、校验和与可再分发来源

### 2.1 离线规则包（`app/entry/src/main/resources/rawfile/rules/`）

| 文件 | 大小（字节） | SHA-256 | 来源与许可证 |
|---|---:|---|---|
| `cn_domains.json` | `103502` | `820174485b0e98ea4823775674a35b77e7f4d88bd1bcc49e7b758df6dfb75407` | `v2fly/domain-list-community`（MIT，`cn` 完整递归展开 `tld-cn` + `geolocation-cn` 全部 159+ 传递 `include:` + 精选 `@cn` 国内 CDN 节点 + 现代高频国内站点补充，共 **6397 后缀 + 296 精确域名**，严格排除海外服务与公共 CDN 根域） |
| `cn_ip.json` | `98470` | `aa3dd643b36c4e9d8f3147f2eb3bd62a8eb7091c1e35cf047073db63996d3ddd` | `gaoyifan/china-operator-ip`（MIT，提交 `cb603198`，**4106 IPv4 + 1346 IPv6** 中国大陆 BGP 路由段） |
| `service_groups.json` | `56271` | `ad98afba2544055bad61018b33e96c08a082c9aaa6918f314164a6eee48a31c3` | LinkFlow GPL-3.0-or-later 精选独立服务规则（8 组 55 项，结合 `v2fly/domain-list-community` MIT 社区清单整理，所有规则均零公共 CDN 泛化、零国内域名重叠） |

### 2.2 离线应用搜索目录

- **基础锁定清单**：`docs/stage2-app-search-candidates.json`（保留 Round 5 原始归档 `120` 候选、`12` 分类、`176` 基础别名、`18` 条精确示例，**未修改**）
- **海外补充清单**：`third_party/catalog/overseas-app-catalog-supplement.json`（新增 `11` 条海外高频条目 `cand_121_messenger`～`cand_131_wikipedia`，并为现有 `32` 条海外候选补齐繁简/旧称/常用缩写与 `linkedServiceIds`）
- **生成产物**：`app/entry/src/main/resources/rawfile/rules/app_search_catalog.json` 与 `app/entry/src/main/ets/core/AppSearchCatalogData.ets`（经 `scripts/build_app_search_catalog.py --verify` 强制校验一致性）

---

## 3. 首批核心海外服务覆盖矩阵（6 项必保）

| 应用名称 | 搜索关键词与别名（支持中英/简称/旧称/繁简/全半角） | 目录 ID | 关联网站服务 ID | 覆盖核心域名（主站 / 登录 / 图床视频） | 隔离边界与反例 | 原生鸿蒙身份 | 验证状态 |
|---|---|---|---|---|---|---|---|
| **Facebook** | `Facebook`, `脸书`, `臉書`, `FB`, `ＦＢ`, `脸书网`, `Meta Facebook`, `facebook.com` | `cand_017_facebook` | `facebook_core` | `facebook.com`, `fb.com`, `fb.me`, `facebook.net`, `fbcdn.net`, `fbsbx.com` | 独立于 Messenger、Instagram、Threads、WhatsApp；不含 `meta.com` 整厂泛化 | `unverified_candidate`（待真机核验） | 离线搜索 + 真实配置生成 + 路由/DNS 回归通过；真机待验 |
| **X** | `X`, `x`, `Ｘ`（**单字精确置顶，零误命中**）, `Twitter`, `推特`, `推特网`, `推特網`, `小蓝鸟`, `x.com`, `twitter.com` | `cand_016_x` | `x_twitter_core` | `x.com`, `twitter.com`, `t.co`, `twimg.com`, `tweetdeck.com`, `twitpic.com`, `periscope.tv`, `pscp.tv` | 兼容旧 Twitter 域名与图片视频域名；独立于 `grok.com` / `x.ai` | `unverified_candidate`（待真机核验） | 离线搜索 + 真实配置生成 + 路由/DNS 回归通过；真机待验 |
| **Messenger** | `Messenger`, `Facebook Messenger`, `FB Messenger`, `脸书聊天`, `臉書聊天`, `messenger.com` | `cand_121_messenger` | `messenger_core` | `messenger.com`, `m.me`, `msngr.com` | 独立条目，搜索 `Messenger` 置顶命中（不再误首命 `Signal`）；搜 `Signal Messenger` 仍置顶命中 `Signal`；不波及 Facebook/IG/WhatsApp | `unverified_candidate`（待真机核验） | 离线搜索 + 真实配置生成 + 路由/DNS 回归通过；真机待验 |
| **Instagram** | `Instagram`, `IG`, `Ins`, `照片墙`, `照片牆`, `instagram.com` | `cand_018_instagram` | `instagram_core` | `instagram.com`, `cdninstagram.com`, `instagr.am`, `ig.me` | 覆盖主站与 Reels/图片 CDN；独立于 Facebook、Threads、WhatsApp | `unverified_candidate`（待真机核验） | 离线搜索 + 真实配置生成 + 路由/DNS 回归通过；真机待验 |
| **Threads** | `Threads`, `Meta Threads`, `串文`, `threads.net`, `threads.com` | `cand_019_threads` | `threads_core` | `threads.net`, `threads.com` | 独立于 Instagram 与 Facebook；网页若跳转 IG 账号登录/图床，说明按需同启 IG | `unverified_candidate`（待真机核验） | 离线搜索 + 真实配置生成 + 路由/DNS 回归通过；真机待验 |
| **Reddit** | `Reddit`, `红迪`, `红迪网`, `紅迪`, `reddit.com` | `cand_020_reddit` | `reddit_core` | `reddit.com`, `redd.it`, `redditmedia.com`, `redditstatic.com`, `redditinc.com`, `redditstatus.com` | 覆盖 `old.reddit.com`、`i.redd.it` 图床与 `v.redd.it` 视频；不波及第三方外链 | `unverified_candidate`（待真机核验） | 离线搜索 + 真实配置生成 + 路由/DNS 回归通过；真机待验 |

---

## 4. 其余海外高频服务覆盖矩阵（按场景分组）

> 说明：以下所有海外项当前均处于「**可搜 + 仅支持浏览器网站规则**」，原生鸿蒙身份均为 `unverified_candidate`（仍需在授权 HarmonyOS 7.0 真机单独核验真实身份，绝不猜包名）。

### 4.1 通讯与社交补充

| 应用名称 | 主要搜索词/别名 | 目录 ID | 关联网站服务 ID | 核心覆盖域名 | 隔离说明 |
|---|---|---|---|---|---|
| **WhatsApp** | `WhatsApp`, `WA`, `WhatsApp Web`, `whatsapp.com` | `cand_007_whatsapp` | `whatsapp_core` | `whatsapp.com`, `whatsapp.net`, `wa.me`, `web.whatsapp.com`, `g.whatsapp.net` | 独立于 Facebook/IG/Threads/Messenger |
| **Telegram** | `Telegram`, `电报`, `電報`, `纸飞机`, `紙飛機`, `TG`, `telegram.org` | `cand_006_telegram` | `telegram_core` | `telegram.org`, `telegram.me`, `t.me`, `tdesktop.com`, `telegra.ph`, `telesco.pe`, `tg.dev`, `tx.me` | 仅 Telegram 网页版与短链媒体域名 |
| **Signal** | `Signal`, `Signal Messenger`, `signal.org` | `cand_008_signal` | `signal_core` | `signal.org`, `signal.art`, `signal.group`, `signal.link`, `signal.me`, `signal.tube`, `whispersystems.org` | 搜索 `Signal Messenger` 首命 Signal；搜 `Messenger` 首命 Messenger |
| **Discord** | `Discord`, `DC`, `迪斯科`, `discord.com` | `cand_010_discord` | `discord_core` | `discord.com`, `discord.gg`, `discordapp.com`, `discordapp.net`, `discord.media`, `discordcdn.com` 等 10 项 | 仅 Discord 主站、附件与媒体域 |
| **LINE** | `LINE`, `连我`, `連我`, `line.me` | `cand_009_line` | `line_core` | `line.me`, `line.naver.jp`, `linecorp.com`, `line-apps.com`, `line-cdn.net`, `line-scdn.net`, `lin.ee` | 不包含 Naver 其余服务 |
| **Snapchat** | `Snapchat`, `色拉布`, `阅后即焚`, `snap`, `snapchat.com` | `cand_122_snapchat` | `snapchat_core` | `snapchat.com`, `snap.com`, `sc-cdn.net`, `sc-static.net`, `bitmoji.com` 等 9 项 | 仅覆盖 Snapchat/Bitmoji 域名 |
| **LinkedIn** | `LinkedIn`, `领英`, `領英`, `linkedin.com` | `cand_123_linkedin` | `linkedin_core` | `linkedin.com`, `licdn.com`, `lnkd.in`, `slideshare.net` | 独立于微软其他服务 |
| **Pinterest** | `Pinterest`, `拼趣`, `pinterest.com` | `cand_124_pinterest` | `pinterest_core` | `pinterest.com`, `pinimg.com`, `pin.it`, `pinterest.jp/de/fr/ca/co.uk` | 覆盖主站与图片 CDN |
| **Bluesky** | `Bluesky`, `蓝天`, `藍天`, `bsky`, `bsky.app` | `cand_125_bluesky` | `bluesky_core` | `bsky.app`, `bsky.social`, `bsky.network`, `blueskyweb.xyz` | 仅 Bluesky 官方节点，不含第三方自建 PDS |

### 4.2 视频与流媒体

| 应用名称 | 主要搜索词/别名 | 目录 ID | 关联网站服务 ID | 核心覆盖域名 | 隔离说明 |
|---|---|---|---|---|---|
| **YouTube** / **YouTube Music** | `YouTube`, `油管`, `YT`, `YTB`, `油管网`, `YT Music` | `cand_027_youtube`, `cand_028_youtubemusic` | `google_youtube`（联动 `google_account_assets`） | `youtube.com`, `youtu.be`, `googlevideo.com`, `ytimg.com`, `ggpht.com` 等 | 独立 Google 服务子项 |
| **TikTok** | `TikTok`, `国际版抖音`, `海外抖音`, `國際版抖音`, `tiktok.com` | `cand_030_tiktok` | `tiktok_core` | `tiktok.com`, `tiktokv.com`, `tiktokcdn.com`, `tiktokcdn-us.com`, `musical.ly`, `ibytedtos.com` 等 12 项 | **严格隔离国内抖音（`douyin.com` 保持国内直连）** |
| **Netflix** | `Netflix`, `奈飞`, `网飞`, `網飛`, `奈飛`, `netflix.com` | `cand_029_netflix` | `netflix_core` | `netflix.com`, `netflix.net`, `nflxvideo.net`, `nflximg.net`, `nflximg.com`, `nflxso.net`, `nflxext.com`, `fast.com` | 仅 Netflix 主站与视频分流域 |
| **Twitch** | `Twitch`, `Twitch直播`, `图奇`, `twitch.tv` | `cand_112_twitch` | `twitch_core` | `twitch.tv`, `jtvnw.net`, `ttvnw.net`, `twitchcdn.net`, `twitchsvc.net`, `ext-twitch.tv` | **独立于 Amazon 与 AWS** |
| **Spotify** | `Spotify`, `声田`, `聲田`, `spotify.com` | `cand_035_spotify` | `spotify_core` | `spotify.com`, `scdn.co`, `spotifycdn.com`, `spoti.fi`, `pscdn.co`, `byspotify.com`, `spotifycharts.com` | 仅 Spotify 主站与音频/封面域 |
| **Disney+** | `Disney+`, `Disney Plus`, `disneyplus`, `迪士尼+`, `迪士尼加` | `cand_126_disneyplus` | `disney_plus_core` | `disneyplus.com`, `disney-plus.net`, `bamgrid.com`, `dssott.com`, `disneystreaming.com`, `hotstar.com`, `starott.com` | 仅 Disney+ 流媒体域，不含 Disney 乐园等无关站点 |
| **Prime Video** | `Prime Video`, `Amazon Prime Video`, `亚马逊视频`, `亞馬遜視頻` | `cand_127_primevideo` | `prime_video_core` | `primevideo.com`, `amazonvideo.com`, `aiv-cdn.net`, `aiv-delivery.net`, `pv-cdn.net` | **独立于 Amazon 购物与 AWS** |
| **Apple Music** | `Apple Music`, `苹果音乐`, `蘋果音樂`, `music.apple.com` | `cand_036_applemusic` | `apple_music_core` | `music.apple.com`（精确域名） | **严禁扩大到整个 `apple.com` / iCloud / App Store** |

### 4.3 AI 服务

| 应用名称 | 主要搜索词/别名 | 目录 ID | 关联网站服务 ID | 核心覆盖域名 | 隔离说明 |
|---|---|---|---|---|---|
| **ChatGPT** | `ChatGPT`, `GPT`, `OpenAI`, `OpenAI ChatGPT`, `chatgpt.com` | `cand_041_chatgpt` | `openai_chatgpt_web`, `openai_api_core`, `openai_assets_voice` | `chatgpt.com`, `openai.com`, `oaistatic.com`, `oaiusercontent.com`, `sora.com`, `chat.com` 等 | 独立 OpenAI 组 |
| **Gemini** | `Gemini`, `谷歌双子座`, `Google Gemini`, `gemini.google.com` | `cand_042_gemini` | `google_gemini`（联动 `google_account_assets`） | `gemini.google.com`, `aistudio.google.com`, `generativelanguage.googleapis.com`, `deepmind.google` 等 | 独立于其他 Google 子项 |
| **Claude** | `Claude`, `Anthropic`, `Anthropic Claude`, `claude.ai` | `cand_043_claude` | `claude_core` | `claude.ai`, `claude.com`, `anthropic.com`, `claudeusercontent.com`, `clau.de` | 仅 Anthropic/Claude 专属域 |
| **Grok** | `Grok`, `xAI`, `xAI Grok`, `grok.com`, `x.ai` | `cand_128_grok` | `grok_core` | `grok.com`, `x.ai` | **独立于 X / Twitter**（不强制把 X 全部拉入代理） |
| **Microsoft Copilot** | `Microsoft Copilot`, `Copilot`, `微软副驾驶`, `Bing Chat`, `必应AI` | `cand_044_microsoftcopilot` | `copilot_core` | `copilot.microsoft.com`, `copilot.cloud.microsoft`, `copilot.github.com`, `githubcopilot.com` | **仅限 Copilot 专属子域，绝不扩大到 `microsoft.com` / `bing.com`** |
| **Perplexity** | `Perplexity`, `Perplexity AI`, `pplx`, `perplexity.ai` | `cand_045_perplexity` | `perplexity_core` | `perplexity.ai`, `pplx.ai` | 仅 Perplexity 专属域 |

### 4.4 Google 常用产品（均可按子项独立启停，自动联动 `google_account_assets`）

| 应用名称 | 目录 ID | 关联网站服务 ID | 覆盖范围 |
|---|---|---|---|
| **Google 搜索** / **Google News** | `cand_050_googlesousuo`, `cand_108_googlenews` | `google_search` | `google.com`、各国站、`news.google.com`、`scholar.google.com`、`g.co` 等 |
| **Gmail** | `cand_058_gmail` | `google_gmail` | `mail.google.com`, `gmail.com`, `googlemail.com`, 附件与收发域 |
| **Google Maps** / **Google Earth** | `cand_085_googlemaps`, `cand_107_googleearth` | `google_maps` | `maps.google.com`, `earth.google.com`, 瓦片与定位静态资源 |
| **Google Photos** | `cand_079_googlephotos` | `google_photos` | `photos.google.com`, `photos.googleapis.com`, `picasaweb.google.com` |
| **Google Drive** | `cand_075_googledrive` | `google_drive` | `drive.google.com`, `drive.usercontent.google.com`, `storage.googleapis.com` |
| **Google Docs / Sheets / Slides / Keep / Classroom** | `cand_076`～`cand_078`, `cand_106`, `cand_110` | `google_workspace_docs` | `docs/sheets/slides/forms/keep/classroom.google.com` 等 |
| **Google 日历** | `cand_104_googlerili` | `google_calendar` | `calendar.google.com`, `tasks.google.com`, `cal.new` |
| **Google 翻译** | `cand_103_googlefanyi` | `google_translate` | `translate.google.com`, `translate.goog`, `translate.googleapis.com` |
| **Google Meet** | `cand_070_googlemeet` | `google_meet` | `meet.google.com`, `meet.new`, STUN 媒体节点 |
| **Google Play 商店** / **Google TV** | `cand_105_googleplayshangdian`, `cand_109_googletv` | `google_play`（TV 同时含 `google_youtube`） | `play.google.com`, `play.googleapis.com`, `tv.google.com` |

### 4.5 办公、网盘、开发、游戏与电商知识

| 应用名称 | 主要搜索词/别名 | 目录 ID | 关联网站服务 ID | 核心覆盖域名 | 隔离说明 |
|---|---|---|---|---|---|
| **Outlook** | `Outlook`, `微软邮箱`, `微軟郵箱`, `Hotmail`, `outlook.com` | `cand_059_outlook` | `outlook_core` | `outlook.com`, `outlook.live.com`, `outlook.office.com`, `outlook.office365.com`, `hotmail.com` | **严禁扩大到 `microsoft.com` 或 `live.com` 整域** |
| **Microsoft Teams** | `Microsoft Teams`, `Teams`, `微软Teams`, `teams.microsoft.com` | `cand_066_microsoftteams` | `teams_core` | `teams.microsoft.com`, `teams.live.com`, `teams.cloud.microsoft`, `teams.cdn.office.net`, `skype.com`, `lync.com` | 仅 Teams 专属域，不波及 Windows 更新 |
| **Slack** | `Slack`, `slack聊天`, `slack.com` | `cand_068_slack` | `slack_core` | `slack.com`, `slack-edge.com`, `slack-files.com`, `slack-imgs.com`, `slack-msgs.com` 等 8 项 | 仅 Slack 主站与消息资源 |
| **Zoom Workplace** | `Zoom Workplace`, `Zoom`, `zoom会议`, `zoom.us` | `cand_067_zoomworkplace` | `zoom_core` | `zoom.us`, `zoom.com`, `zoomcdn.com`, `zoomgov.com` | 仅 Zoom 官网与会议资源 |
| **Notion** | `Notion`, `Notion笔记`, `notion.so` | `cand_069_notion` | `notion_core` | `notion.so`, `notion.site`, `notion.com`, `notion.new`, `notion-static.com` | 仅 Notion 域名 |
| **Dropbox** | `Dropbox`, `Dropbox云盘`, `dropbox.com` | `cand_080_dropbox` | `dropbox_core` | `dropbox.com`, `dropboxstatic.com`, `dropboxusercontent.com`, `dropboxapi.com`, `db.tt` 等 6 项 | 仅 Dropbox 域名 |
| **OneDrive** | `OneDrive`, `微软云盘`, `微軟雲盤`, `onedrive.com` | `cand_074_onedrive` | `onedrive_core` | `onedrive.com`, `onedrive.live.com`, `1drv.com`, `1drv.ms`, `sharepoint.com`, `sharepointonline.com` | **不扩大到 `microsoft.com` 或 `live.com`** |
| **GitHub** | `GitHub`, `GitHub Mobile`, `github.com` | `cand_101_github` | `github_core` | `github.com`, `githubusercontent.com`, `githubassets.com`, `github.io`, `github.dev`, `ghcr.io`, `github.blog` | 覆盖仓库、Raw、Release 静态资产与容器镜像 |
| **GitLab** | `GitLab`, `GitLab Mobile`, `gitlab.com` | `cand_102_gitlab` | `gitlab_core` | `gitlab.com`, `gitlab.io`, `gitlab.net`, `gitlab-static.net` | 仅官方 GitLab 托管域，不波及私有自建域名 |
| **Steam** | `Steam`, `Steam Mobile`, `蒸汽平台国际版`, `steampowered.com` | `cand_111_steam` | `steam_core` | `steampowered.com`, `steamcommunity.com`, `steamstatic.com`, `steamcontent.com`, `steamgames.com`, `s.team` 等 8 项 | **不包含 `steamchina.com`（国内蒸汽平台保持直连）** |
| **Amazon** | `Amazon`, `亚马逊`, `亞馬遜`, `海淘亚马逊`, `amazon.com` | `cand_129_amazon` | `amazon_core` | `amazon.com/.co.jp/.co.uk/.de/.fr/.ca/.com.au`, `ssl-images-amazon.com`, `media-amazon.com`, `amzn.to`, `a.co` | **严禁扩大到 `amazonaws.com`（AWS 公有云）与 Prime Video / Twitch** |
| **eBay** | `eBay`, `易贝`, `易貝`, `ebay.com` | `cand_130_ebay` | `ebay_core` | `ebay.com/.co.uk/.de/.jp/.ca/.com.au`, `ebayimg.com`, `ebaystatic.com`, `ebaydesc.com`, `ebayrtm.com` | 仅 eBay 电商主站与图片资源 |
| **Wikipedia** | `Wikipedia`, `维基百科`, `維基百科`, `维基`, `維基`, `Wiki`, `wikipedia.org` | `cand_131_wikipedia` | `wikipedia_core` | `wikipedia.org`, `wikimedia.org`, `wiktionary.org`, `wikidata.org`, `wikisource.org`, `mediawiki.org`, `w.wiki` 等 13 项 | 仅维基媒体基金会域名 |

### 4.6 国内核心应用与已核验基线（对照）

| 应用名称 | 目录 ID | 原生鸿蒙身份 | 网站服务规则 | 当前处理方式 |
|---|---|---|---|---|
| **华为浏览器** | `cand_047_huaweiliulanqi` | **`device_verified`**（`com.huawei.hmos.browser`） | 无（系统浏览器容器） | 默认唯一纳入 VPN 白名单，作为海外网站分流的保守宿主 |
| **QQ** | `cand_001_qq` | `unverified_candidate`（待真机核验） | 无（`linkedServiceIds: []`） | 搜索可命中；未核验前明确提示「暂时无法识别这个应用，设置还没生效」；核验后若设「总是用 VPN」且与国内直连冲突，提供显式预览确认的安全方案 |
| **微信** | `cand_002_weixin` | `unverified_candidate`（待真机核验） | 无 | 搜索可命中；域名 `weixin.qq.com` / `baidu.com` 等在自动模式下始终走 `cn_direct` 直连 |
| **企业微信 / 微信读书 / QQ 音乐 / WhatsApp Business** | `cand_003`～`cand_015` 等 | `unverified_candidate`（待真机核验） | 无 | 独立条目严格消歧，绝不与 QQ / 微信 / WhatsApp 主条目混淆 |

---

## 5. 路由与 DNS 优先级及规则升级安全约束

1. **严格 6 级路由优先级（未改变）**：
   1. 用户手动直连网站（`direct` + `dns-direct`）
   2. 用户手动代理网站（`proxy` + `dns-remote`）
   3. 局域网与私网地址（`direct` + `dns-direct`）
   4. 已启用海外网站服务规则：
      - **4A（按应用指定专用节点）**：用户为特定服务指定独立节点时（例如 `LinkedIn / 领英 → 美国节点`、`Google Photos / Google 相册 → 新加坡节点`），仅将该服务自身域名/IP 编译进独立内联规则集 `lf-svc-node-<n>`（及 `-ip`），同时指向专用出站 `proxy_node_<safeId>` 与对应专用远程 DNS `dns-remote-<safeId>`（`detour: proxy_node_<safeId>`、`domain_resolver: dns-bootstrap`），实现按出口地区就近解析且避免共享依赖（如 `google_account_assets`）串节点。
      - **4B（其余已启用网站服务）**：未单独指定节点的服务及共享登录/静态资源依赖继续走主节点 `lf-services-proxy`（`proxy` + `dns-remote`）。
   5. 国内域名与国内 BGP IPv4/IPv6（`direct` + `dns-direct`）
   6. 其余与未识别流量（按 `designated_only` / `overseas_proxy` / `global_proxy` 策略执行）
2. **规则升级零静默扩权**：
   - 从 `v2026.12.18-r1` 升级至 `v2026.12.18-r2` 后，新旧用户的 `mode`、`trustedApplications`、`routingPolicy`、`enabledServiceIds` 与 `appExceptions` 保持原样，**绝不自动勾选新增的 37 项海外服务，也不扩大系统白名单**。
   - 用户显式开启任一新服务或扩大应用范围时，必须重新计算规范化范围摘要并展示影响预览，经用户确认才允许连接；取消或改回自动后，`SplitTunnelStore` 与生成的 sing-box 配置中零残留服务 ID。

---

## 6. 按应用指定专用节点（Multi-Outbound Per-App Routing）

- **适用范围**：支持全部 **60 个具备独立网站分流规则的目录条目**（含 `LinkedIn / 领英`、`Google Photos / Google 相册`、`YouTube`、`ChatGPT`、`Gemini`、`Facebook`、`X`、`Instagram`、`Netflix`、`GitHub` 等）。
- **诚实边界（HarmonyOS 7.0 API 26）**：
  - 未核验原生应用身份的纯国产/无网站规则应用（如 `QQ`、`微信`）及共享浏览器容器本身（`华为浏览器`）不可直接指定整款应用专用节点，页面明确提示原因，绝不伪造生效。
  - 在「仅包含华为浏览器」的保守默认范围下，指定节点仅作用于浏览器中对应服务的网站访问（例如浏览器里的领英网站走美国节点、Google 相册走新加坡节点），其余海外流量仍走首页主节点，国内网站仍直连。
- **配置与安全机制**：
  - `SplitTunnelStore` 仅持久化不透明的 `targetProfileId` 与脱敏名称提示，绝不写入服务器地址、端口或凭据；实际连接时由 `ProfileStore.resolveExtraProfilesForRouting()` 实时从平台安全存储（`SecureCredentialVault`）读取并按需生成额外 outbound。
  - 当所选专用节点与当前首页主节点相同时自动去重复用 `proxy`，不产生冗余 outbound 或 DNS；若专用节点在密钥库中缺失或已损坏，连接明确报 `ERR_ASSIGNED_NODE_MISSING`，绝不静默改走其他地区节点。
  - 删除单个节点、整条订阅或订阅更新移除被引用节点时，若会话正在运行会先安全停会话，随后自动将受影响应用改回「跟随当前主节点」并提示用户。
  - 已确认服务仅切换不同地区节点时不触发误报范围扩大确认，同时触发跨进程范围摘要变更，在已连接状态下提供「重新连接并生效 / 撤销修改」。

---

## 7. 尚未验证事项（待 HarmonyOS 7.0 真机验证）

1. **DevEco Studio 26.0.0 Release 编译与真机 UI 巡检**：验证分流页 6 个常用快捷入口（2×3 网格）、「更多应用」展开列表、以及卡片内「指定节点（可选）」与「更换节点」选择器在 320 vp 窄屏、1.5 倍大字及深/浅色主题下无裁切、无重叠。
2. **真实端到端代理流量验证**：在授权真机开启「仅指定网站」模式，逐项打开 `Facebook`、`X`、`Messenger`、`Instagram`、`Threads`、`Reddit` 并由华为浏览器发起非缓存请求，核实出口 IP 与 TUN 双向字节增量，同时核实 `baidu.com` / `weixin.qq.com` 保持国内直连（非仅凭页面能打开判断）。
3. **多节点同时分流真机实测**：在单次 VPN 会话中配置主节点（如日本）+ 领英指定美国节点 + Google 相册指定新加坡节点，实测 sing-box v1.14.9 在 HarmonyOS 7.0 ARM64 上多 outbound 并发运行、各自 GeoDNS 解析出口地区与资源回收（FD / 协程 / 内存）表现。
4. **HarmonyOS 原生应用身份核验**：对 `QQ`、`微信`、`WhatsApp`、`Facebook`、`X`、`Messenger`、`Instagram`、`Threads`、`Reddit` 等应用的鸿蒙原生版本，待真机实测取得官方权威身份证据后再逐项登记 `device_verified`，此前始终保持诚实的 `unverified_candidate` 与网站规则分层提示。

