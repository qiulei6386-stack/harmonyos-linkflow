<p align="center">
  <img src="docs/assets/icon.png" width="88" alt="LinkFlow">
</p>
<h1 align="center">LinkFlow</h1>
<p align="center"><strong>A native VPN client for HarmonyOS 7.0</strong></p>
<p align="center">
  <a href="README.md">简体中文</a> · English · <a href="https://qiulei6386-stack.github.io/harmonyos-linkflow/en/">Website</a> · <a href="https://github.com/qiulei6386-stack/harmonyos-linkflow/tree/develop">Source</a> · <a href="https://github.com/qiulei6386-stack/harmonyos-linkflow/releases/tag/v1.0.0-beta.1">Release notes</a>
</p>

LinkFlow is an open-source HarmonyOS VPN client built with ArkTS, ArkUI and sing-box. Turn on **Smart Routing** and connect. LinkFlow automatically chooses a direct connection or a proxy for each website in EasyAbroad (出境易), DroiTong (卓易通) and Huawei Browser. Other apps keep their usual network path. No package names are required.

**[Latest source](https://github.com/qiulei6386-stack/harmonyos-linkflow/tree/develop)** · [Three-app device report](https://github.com/qiulei6386-stack/harmonyos-linkflow/blob/develop/tests/stage2/2026-12-20-smart-routing/three-apps/README.md) · [Unplugged battery report](https://github.com/qiulei6386-stack/harmonyos-linkflow/blob/develop/tests/stage2/2026-12-20-smart-routing/linkflow-unplugged-20261219.md) · Reports in Chinese

The single-switch interface is available on `develop`. The [v1.0.0-beta.1 prerelease](https://github.com/qiulei6386-stack/harmonyos-linkflow/releases/tag/v1.0.0-beta.1) is an earlier source snapshot. Build and sign `develop` locally to try the latest features. LinkFlow provides no installer, proxy servers or subscriptions.

## On a HarmonyOS device

<table>
  <tr><th>Home</th><th>Routing (earlier build)</th><th>Settings</th></tr>
  <tr>
    <td align="center" width="33%"><img src="docs/assets/home.png" alt="Connection status on the LinkFlow home screen"></td>
    <td align="center" width="33%"><img src="docs/assets/routing.png" alt="App selection on an earlier routing screen"></td>
    <td align="center" width="33%"><img src="docs/assets/settings.png" alt="LinkFlow settings"></td>
  </tr>
</table>

These cropped screenshots show an earlier build on a HarmonyOS phone. The current build places app selection and website rules under the gear icon in **Routing**.

## Turn on Smart Routing

1. In **Profiles**, import a configuration or subscription you have permission to use. Review the entries and select a server.
2. Open **Routing**, enable **Smart Routing**, and review the three apps. Background requests from apps inside either container may also be routed.
3. If disconnected, tap **Turn On** and connect from **Home**. If already connected, tap **Reconnect & Apply**.

To select only the browser or edit website rules, open **Advanced** using the gear icon in Routing. When turning Smart Routing off, review which apps will be restored. To disconnect the VPN, use Home.

## Device tests · December 20, 2026

We tested [build `91f12eb`](https://github.com/qiulei6386-stack/harmonyos-linkflow/commit/91f12eb61bbc93e70cbb9a287b5f0e4092322619) on a HarmonyOS phone over Wi-Fi and IPv4. [All 579 offline tests](https://github.com/qiulei6386-stack/harmonyos-linkflow/blob/develop/tests/stage2/2026-12-20-smart-routing/verification.md) also passed. The table covers the device run.

| Check | What we observed |
| --- | --- |
| Three apps at once | In a series of 36 synchronized samples, all three apps had connections in the tunnel in samples 12–14. Sample 12 showed 1 for EasyAbroad, 4 for DroiTong and 19 for Huawei Browser. |
| YouTube, Google and ChatGPT | The tester confirmed YouTube playback in EasyAbroad and a new ChatGPT reply. Google results in Huawei Browser matched a fresh search term. |
| Direct and proxied traffic | During a WeChat refresh, Wi-Fi connections peaked at 32 with zero in the tunnel. In Huawei Browser, PConline saw the same exit throughout. The exit seen by httpbin changed on disconnect and reverted on reconnect. |
| Disconnect and reconnect | In one normal disconnect, the tunnel and VPN extension process were gone after about 1.9 seconds. Home showed the disconnected state. The same three apps were in scope after reconnecting. |

The browser comparison covered two sites. We could not rule out cached responses. Individual apps inside each container still need separate exit checks. There was too little QQ traffic to assess its route.

[Full device report](https://github.com/qiulei6386-stack/harmonyos-linkflow/blob/develop/tests/stage2/2026-12-20-smart-routing/three-apps/README.md) · [36 synchronized samples](https://github.com/qiulei6386-stack/harmonyos-linkflow/blob/develop/tests/stage2/2026-12-20-smart-routing/three-apps/tri-overlap.csv) · [82 observation windows](https://github.com/qiulei6386-stack/harmonyos-linkflow/blob/develop/tests/stage2/2026-12-20-smart-routing/three-apps/tri-summary.csv) · [18 browser checks](https://github.com/qiulei6386-stack/harmonyos-linkflow/blob/develop/tests/stage2/2026-12-20-smart-routing/three-apps/tri-pages.csv)

## Unplugged battery and screen-off observations

**On an earlier build, the phone's battery level fell from 71% to 68% over 8 h 30 min, a drop of 3 percentage points.** We recorded the readings at 22:39 on December 19 and 07:09 on December 20 (UTC+8). The browser showed updated results in the morning. The 4% shown for LinkFlow on each battery screen represents its share of usage in that reporting period. Without a VPN-off comparison or a continuous log, the readings cannot establish the app's extra power use, battery life on the new build or uninterrupted connectivity.

A separate USB-powered phone showed the VPN process and system tunnel in all eight screen-off checks over roughly eight hours. We kept those observations separate from the battery readings.

[Unplugged report](https://github.com/qiulei6386-stack/harmonyos-linkflow/blob/develop/tests/stage2/2026-12-20-smart-routing/linkflow-unplugged-20261219.md) · [Anonymized readings](https://github.com/qiulei6386-stack/harmonyos-linkflow/blob/develop/tests/stage2/2026-12-20-smart-routing/linkflow-unplugged-20261219.csv) · [USB screen-off log](https://github.com/qiulei6386-stack/harmonyos-linkflow/blob/develop/tests/stage2/2026-12-19-wifi-overnight/README.md) · [Build and test index](https://github.com/qiulei6386-stack/harmonyos-linkflow/blob/develop/tests/stage2/2026-12-20-smart-routing/README.md)

Earlier reports cover [disconnects and forced stops](https://github.com/qiulei6386-stack/harmonyos-linkflow/blob/develop/tests/stage2/2026-12-19-state-routing/README.md) and [separate tests of both containers](https://github.com/qiulei6386-stack/harmonyos-linkflow/blob/develop/tests/stage2/2026-12-19-host-routing/README.md). The detailed reports are in Chinese.

## Build from source

Development takes place on [`develop`](https://github.com/qiulei6386-stack/harmonyos-linkflow/tree/develop). The target is HarmonyOS 7.0 (API 26) on ARM64.

```sh
git clone --branch develop https://github.com/qiulei6386-stack/harmonyos-linkflow.git
cd harmonyos-linkflow
```

Follow the [toolchain guide](https://github.com/qiulei6386-stack/harmonyos-linkflow/blob/develop/docs/stage2-architecture-and-toolchain.md) to prepare the pinned ohos-go toolchain and OpenHarmony NDK. Set `OHOS_GO_BIN` to the toolchain's `bin/go` and `OHOS_NDK_HOME` to the NDK's `native` directory. Run `bash scripts/build_libsingbox_ohos.sh`, then open `app/` in DevEco Studio 26.0.0 Release. Configure local signing as described in the [build and verification guide](https://github.com/qiulei6386-stack/harmonyos-linkflow/blob/develop/docs/client-v1-build-and-verification.md). Both guides are in Chinese.

## Contribute

[Open an issue](https://github.com/qiulei6386-stack/harmonyos-linkflow/issues) or submit a pull request against `develop`. Include the OS and app versions, steps to reproduce and expected behavior. Leave out subscription URLs, credentials, certificates, keys, device identifiers and raw logs.

**Developer** qiulei · [860332338@qq.com](mailto:860332338@qq.com)

**License** [GPL-3.0-or-later](https://github.com/qiulei6386-stack/harmonyos-linkflow/blob/develop/LICENSE) · [Third-party notices](https://github.com/qiulei6386-stack/harmonyos-linkflow/blob/develop/THIRD_PARTY_NOTICES.md)
