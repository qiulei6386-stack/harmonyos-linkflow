<p align="center">
  <img src="docs/assets/icon.png" width="88" alt="LinkFlow">
</p>
<h1 align="center">LinkFlow</h1>
<p align="center"><strong>A native VPN client for HarmonyOS 7.0</strong></p>
<p align="center">
  <a href="README.md">简体中文</a> · English · <a href="https://qiulei6386-stack.github.io/harmonyos-linkflow/en/">Website</a> · <a href="https://github.com/qiulei6386-stack/harmonyos-linkflow/tree/develop">Source</a> · <a href="https://github.com/qiulei6386-stack/harmonyos-linkflow/releases/tag/v1.0.0-beta.1">Release notes</a>
</p>

LinkFlow is an open-source HarmonyOS VPN client combining a native ArkTS and ArkUI interface with the sing-box networking core. Choose which apps use the VPN, then let website rules decide which requests go directly to their destination and which use your proxy. For example, you can enable split tunneling in Huawei Browser while leaving other apps on their usual network.

**[v1.0.0-beta.1](https://github.com/qiulei6386-stack/harmonyos-linkflow/releases/tag/v1.0.0-beta.1) is a source-only prerelease.** Build and sign the app locally. LinkFlow includes no installer, servers or subscription service. Bring a configuration you have permission to use.

## On a HarmonyOS device

<table>
  <tr><th>Home</th><th>Split tunneling</th><th>Settings</th></tr>
  <tr>
    <td align="center" width="33%"><img src="docs/assets/home.png" alt="Connection status on the LinkFlow home screen"></td>
    <td align="center" width="33%"><img src="docs/assets/routing.png" alt="App selection on the split tunneling screen"></td>
    <td align="center" width="33%"><img src="docs/assets/settings.png" alt="LinkFlow settings"></td>
  </tr>
</table>

These are cropped screenshots from a physical HarmonyOS device. The app currently uses Simplified Chinese.

## Using LinkFlow

1. **Import a profile.** Paste a single link, offline subscription data or an HTTPS subscription URL. Review the parsed entries before saving.
2. **Choose apps.** Search by name or alias, or select a preset manually. Include only selected apps, exclude them, or confirm that the VPN should cover all apps.
3. **Set routing rules.** Use automatic website rules within that scope or send all selected apps through your proxy. A website rule alone does not select the native app with the same name.
4. **Connect and monitor.** Check the scope on the home screen before connecting. View session time and traffic totals, then adjust low-power mode and automatic reconnection in Settings.

## What we tested

In [device tests with 97 anonymized records](https://github.com/qiulei6386-stack/harmonyos-linkflow/tree/develop/tests/stage2/2026-12-19-state-routing), the domestic test site saw the same exit address in Huawei Browser as we toggled the VPN. The overseas test site's exit changed with the toggle. The home screen correctly showed a disconnected state after three normal disconnects and two cold starts following forced stops.

[Separate tests of 出境易 and 卓易通](https://github.com/qiulei6386-stack/harmonyos-linkflow/tree/develop/tests/stage2/2026-12-19-host-routing) confirmed proxy traffic from both container hosts. The exit path of each app inside a container still needs individual verification. Extended screen-off and unplugged battery comparisons are pending.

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
