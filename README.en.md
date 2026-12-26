<p align="center">
  <img src="docs/assets/icon.png" width="88" alt="LinkFlow">
</p>
<h1 align="center">LinkFlow · Open-source HarmonyOS VPN client</h1>
<p align="center">Native HarmonyOS VPN · MINI-BOX and sing-box</p>
<p align="center">
  <a href="README.md">简体中文</a> · English · <a href="https://qiulei6386-stack.github.io/harmonyos-linkflow/en/">Website</a> · <a href="https://qiulei6386-stack.github.io/harmonyos-linkflow/en/guide/">User guide</a> · <a href="https://github.com/qiulei6386-stack/harmonyos-linkflow/tree/develop">Source</a> · <a href="https://github.com/qiulei6386-stack/harmonyos-linkflow/releases">Releases</a>
</p>

LinkFlow is a native VPN client for HarmonyOS 7.0 (API 26) phones, built with ArkTS and ArkUI. The development build supports LinkFlow’s own MINI-BOX engine alongside sing-box.

Turn on **Smart Routing** and connect. Website rules decide whether requests from EasyAbroad (出境易), DroiTong (卓易通) and Huawei Browser go directly to their destination or through a proxy. Other apps keep their usual network path. You don't need to enter package names.

**There is no public installer or app store listing yet.** To try the latest features, [build and sign](#build-from-source) the [`develop` branch](https://github.com/qiulei6386-stack/harmonyos-linkflow/tree/develop) locally. Bring a connection profile you have permission to use. LinkFlow provides no proxy servers or subscriptions.

## MINI-BOX, developed by LinkFlow

On fresh installs of the [development build](https://github.com/qiulei6386-stack/harmonyos-linkflow/commit/82bf1dd7a2809c301849af913f0810859bdc376c), **compatible configurations use MINI-BOX by default**. Auto checks the server, routing rules, assigned exits and backups before connecting. If MINI-BOX cannot handle the full configuration, Auto uses a validated sing-box configuration. Upgrades retain your previous choice. Disconnect to choose Auto, MINI-BOX or sing-box under **Settings → Network engine**.

LinkFlow developed the [MINI-BOX routing logic, DNS cache and exit selection](https://github.com/qiulei6386-stack/harmonyos-linkflow/tree/82bf1dd7a2809c301849af913f0810859bdc376c/core/mini-box) in-house. The standalone Go module uses only its own code and the Go standard library. The app uses gVisor for TCP/IP and [open-source components](https://github.com/qiulei6386-stack/harmonyos-linkflow/blob/82bf1dd7a2809c301849af913f0810859bdc376c/THIRD_PARTY_NOTICES.md) such as sing, sing-shadowsocks2 and quic-go in its [protocol adapters](https://github.com/qiulei6386-stack/harmonyos-linkflow/tree/82bf1dd7a2809c301849af913f0810859bdc376c/core/linkflow-singbox/pkg/engine).

### Test results · December 26, 2026

| Test | Result |
| --- | --- |
| [HarmonyOS phone · earlier build cf5ece5](https://github.com/qiulei6386-stack/harmonyos-linkflow/blob/67a5d893da3d13e6ab85f56ced91adacb71bb5f7/tests/stage2/2026-12-26-mini-tail/device/README.md) | All three public pages responded in Huawei Browser. After restoring the original settings, all 13 samples over 12 minutes with the screen locked showed the same VPN process, a tunnel and the same session receipt. |
| [Smart routing · offline replay](https://github.com/qiulei6386-stack/harmonyos-linkflow/blob/34fd3def7a817f0a6eda57581a4b823ec5906a13/tests/stage2/2026-12-26-mini-default/reroute/README.md) | MINI-BOX routed 296 of 301 domestic samples directly and the other five through the proxy. All 472 overseas samples used the proxy. |
| [TLS tickets enabled · Linux simulation](https://github.com/qiulei6386-stack/harmonyos-linkflow/blob/34fd3def7a817f0a6eda57581a4b823ec5906a13/tests/stage2/2026-12-26-mini-default/performance/README.md) | Across 24 pairs, median page completion time with 40 concurrent requests fell 5.91%. Sequential short connections took 1.15% longer at P95 and 6.09% longer at P99. Changes are medians of paired percentages. |

The phone was on USB power. Overnight reliability and battery use remain unverified. Automatic selection on fresh installs and the latest optimizations have passed [offline checks](https://github.com/qiulei6386-stack/harmonyos-linkflow/blob/34fd3def7a817f0a6eda57581a4b823ec5906a13/tests/stage2/2026-12-26-mini-default/README.md) and still need device testing.

## Versions and test coverage

| Version | Status and evidence |
| --- | --- |
| Beta 2 development build [`2c74f2f`](https://github.com/qiulei6386-stack/harmonyos-linkflow/commit/2c74f2f82340beed7797a4e3a64dcc64e60c521e) | Includes the Smart Routing switch and adds a first-run privacy notice, consent withdrawal and history controls. [All 641 offline tests passed](https://github.com/qiulei6386-stack/harmonyos-linkflow/blob/develop/docs/beta2-privacy-validation.md). The new privacy flow still needs device testing. |
| Smart Routing build [`91f12eb`](https://github.com/qiulei6386-stack/harmonyos-linkflow/commit/91f12eb61bbc93e70cbb9a287b5f0e4092322619) | The [device report](https://github.com/qiulei6386-stack/harmonyos-linkflow/blob/develop/tests/stage2/2026-12-20-smart-routing/three-apps/README.md) shows all three apps in the tunnel at once. The [unplugged battery test](https://github.com/qiulei6386-stack/harmonyos-linkflow/blob/develop/tests/stage2/2026-12-20-smart-routing/linkflow-unplugged-20261219.md) used an earlier build. |
| GitHub prerelease [v1.0.0-beta.1](https://github.com/qiulei6386-stack/harmonyos-linkflow/releases/tag/v1.0.0-beta.1) | An earlier source snapshot only. |

## On a HarmonyOS device

<table>
  <tr><th>Home</th><th>Routing (earlier build)</th><th>Settings</th></tr>
  <tr>
    <td align="center" width="33%"><img src="docs/assets/home.png" alt="Connection status on the LinkFlow home screen"></td>
    <td align="center" width="33%"><img src="docs/assets/routing.png" alt="Selecting apps for the VPN in an earlier build"></td>
    <td align="center" width="33%"><img src="docs/assets/settings.png" alt="Background operation, low power mode and automatic reconnection in LinkFlow"></td>
  </tr>
</table>

These cropped screenshots show an earlier build on a HarmonyOS phone. The current build places app selection and website rules under the gear icon in **Routing**.

## How to set up per-app split tunneling

1. In **Profiles**, choose **Scan QR code** or **Paste to import**. Review the entries and select a server.
2. Open **Routing**, enable **Smart Routing**, and review the three apps. Background requests from apps inside either container may also be routed.
3. If disconnected, tap **Turn On** and connect from **Home**. On first connection, review the system VPN permission prompt. If already connected, tap **Reconnect & Apply**.

To select only the browser or edit website rules, open **Advanced** using the gear icon in Routing. When turning Smart Routing off, review which apps will be restored. To disconnect the VPN, use Home.

**Why do some sites still connect directly?** HarmonyOS determines which apps enter the VPN tunnel. Inside the tunnel, the selected engine applies website rules to each request. See the [guide to importing profiles, routing apps and troubleshooting](https://qiulei6386-stack.github.io/harmonyos-linkflow/en/guide/).

## Privacy and local data

On first launch, Beta 2 lets you read the [privacy policy](https://qiulei6386-stack.github.io/harmonyos-linkflow/privacy.html) and [personal information rights guide](https://qiulei6386-stack.github.io/harmonyos-linkflow/rights.html) offline. Both documents are in Simplified Chinese. Under **Settings → Privacy & Data**, you can clear records or withdraw consent. Withdrawal stops LinkFlow's VPN and keeps saved profiles and records. Manage the system VPN permission separately.

## Device tests · December 20, 2026

We tested [build `91f12eb`](https://github.com/qiulei6386-stack/harmonyos-linkflow/commit/91f12eb61bbc93e70cbb9a287b5f0e4092322619) on a HarmonyOS phone over Wi-Fi and IPv4. [All 579 offline tests](https://github.com/qiulei6386-stack/harmonyos-linkflow/blob/develop/tests/stage2/2026-12-20-smart-routing/verification.md) also passed. The table covers the device run.

| Check | What we observed |
| --- | --- |
| Three apps at once | In a series of 36 synchronized samples, all three apps had connections in the tunnel in samples 12–14. Sample 12 showed 1 for EasyAbroad, 4 for DroiTong and 19 for Huawei Browser. |
| YouTube, Google and ChatGPT | The tester confirmed YouTube playback in EasyAbroad and a new ChatGPT reply. Google results in Huawei Browser matched a fresh search term. |
| Direct and proxied traffic | During a WeChat refresh, Wi-Fi connections peaked at 32 with zero in the tunnel. In Huawei Browser, PConline saw the same exit throughout. The exit seen by httpbin changed on disconnect and reverted on reconnect. |
| Disconnect and reconnect | In one normal disconnect, the tunnel and VPN extension process were gone after about 1.9 seconds. Home showed the disconnected state. The same three apps were in scope after reconnecting. |

The three overlapping samples demonstrate concurrent use. They cannot establish a success rate. The browser comparison covered two sites. We could not rule out cached responses. Individual apps inside each container still need separate exit checks. There was too little QQ traffic to assess its route.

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
