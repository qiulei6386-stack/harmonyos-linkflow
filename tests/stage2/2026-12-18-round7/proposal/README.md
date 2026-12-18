# QQ 和微信原生标识

在一台获授权的 HarmonyOS 7.0 真机上，HDC 已核对启用的正式版 QQ（`com.tencent.mqq`）和微信（`com.tencent.wechat`）。这只证明该机上的标识，不能证明其他设备已安装、安装来源相同或流量已走 VPN。目录生成源为 `scripts/build_app_search_catalog.py` 的 `NATIVE_REFERENCE_BUNDLES`，第五轮候选档案保持原样。

1. 在分流页搜索 QQ、腾讯QQ、微信或 wx，点「使用已核对的标识」。只保存本地标识，不扫描应用、不改变已有范围，也不联动其他产品。已有该应用的待处理规则须先改回自动。默认仍只管理华为浏览器。
2. 另选联网方式。国内直连与全量代理冲突时，现有安全方案会**替换**原范围，可能移除浏览器。请预览并确认，取消会恢复已确认范围，标识仍保留。已确认后若要还原整体范围，请使用恢复卡片。网站规则仍仅作用于受管流量，不能据此认定 WhatsApp、Facebook、X 原生应用已被识别。
3. 运行 `python3 scripts/build_app_search_catalog.py --verify` 和 `node --test tests/stage2/*.test.mjs`。离线测试只验证目录、规则与确认流程。发布前还需在已安装和未安装的设备上分别验证选择、取消、范围回执及实际联网，涉及真实流量时须另获授权。

## 补丁与原版的关系

这里保存的是基于 `00e08c3` 的[原始补丁](./native-qq-wechat.patch)。本轮测试包未含此改动。开发分支单独提交代码、生成目录和回归测试，使用说明移到本页，以保留仓库校验锁定的第五轮文档。已有 `enableReferenceIdentity` 的版本不要重复应用。

在未打补丁的 `00e08c3` 副本中，从仓库根目录运行以下命令可核对代码差异是否适用。排除历史文档后，代码和测试与单独提交的版本一致。

```sh
git apply --check --exclude=docs/stage2-smart-routing.md tests/stage2/2026-12-18-round7/proposal/native-qq-wechat.patch
```
