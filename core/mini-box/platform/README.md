# mini-box platform：宿主适配层说明

本目录是 mini-box 的 Go 宿主适配层（`linkflow.local/mini-box/platform`）。它把七类宿主（iPhone、iPad、安卓手机、安卓平板、Mac、Windows、HarmonyOS）的系统差异收敛成一组纯 Go 的检查和事件规则，供宿主 App（NE / VpnService / Wintun / VpnExtensionAbility）调用。

**验证范围**　已在本机 Go 1.26 环境用合成事件、内存连接与回环套接字跑过离线测试。尚未接入七种操作系统环境逐一验证，不能据此判断真实耗电、后台保活或切网耗时。

## 1. 三层边界

| 层 | 内容 | 本目录是否包含 | 怎么验证 |
|---|---|---|---|
| 纯内核 | `engine.go`、`dns*.go`、`policy/`、`trojan/`、`socks5/`、`udpframe/`、`dnswire/`：流准入、规则、协议 | 否（只读、只调用） | 各包自己的单测 + 根目录 `platform_integration_test.go`（他方编写，本次未改） |
| 系统适配（本目录） | 隧道参数能力校验、出口套接字保护、默认网络事件去重/排序/代际、熄屏/合盖/唤醒、窗口事件、关闭与晚到回调、双核准入 | 是 | 本目录离线单测（loopback 套接字、合成事件，不联网） |
| 真机验证 | 各系统 API 是否按约定回调、保护调用是否真实生效、功耗/内存/FD、锁屏 12 小时 | 否 | 晚上真机安排，见第 8 节 |

本目录**不调用任何系统 API**：不建 TUN、不装路由、不查应用、不读设备信息。系统调用留在宿主 App，本目录只检查宿主是否提供了必需能力，并把它应用到每个套接字和每个事件上。

## 2. 文件

| 文件 | 职责 |
|---|---|
| `platform.go` | 七类宿主档案 `Profile`：隧道 API、保护方式、可接受 MTU 区间、IPv6、按应用范围、分屏、合盖睡眠 |
| `tunnel.go` | `ValidateTunnel`：接口地址、MTU、DNS、路由、按应用范围校验；**只拒绝，不修改**（不会把三应用范围放大成全设备，不会悄悄丢掉 IPv6） |
| `protect.go` | `Dialer`：出口套接字保护、受保护的按需解析、保活策略、保护失败即停止 |
| `network.go` | `NetworkEvent` 与默认网络状态机：去重、旧网络晚到丢失、VPN 接口、非默认网络、`Seq` 乱序丢弃 |
| `session.go` | `Session`：启动即离线、网络/电源/窗口事件、`NetworkFor` 会话代际、`Stamp`、关闭幂等、保护失败停止 |
| `core.go` | `Admit`：用户手选 sing-box / mini-box 后的配置准入，不支持就列原因，**从不换核、从不回落** |
| `*_test.go` | 离线单测（见第 7 节） |

## 3. 七类宿主档案

| 宿主 | 隧道 API | 出口保护 | MTU（应用接受区间） | IPv6 隧道 | 按应用范围 | 分屏/多窗口 | 合盖睡眠 |
|---|---|---|---|---|---|---|---|
| iPhone | NEPacketTunnelProvider | 隐式（系统排除提供者自身流量） | 1280–1500 | 支持 | 否 | 否 | 否 |
| iPad | NEPacketTunnelProvider | 隐式 | 1280–1500 | 支持 | 否 | 是 | 否 |
| 安卓手机 | VpnService | 每个套接字 `protect(fd)` | 1280–1500 | 支持 | 是 | 是 | 否 |
| 安卓平板 | VpnService | 每个套接字 `protect(fd)` | 1280–1500 | 支持 | 是 | 是 | 否 |
| Mac | NEPacketTunnelProvider（系统扩展） | 隐式 | 1280–1500 | 支持 | 否 | 是 | 是 |
| Windows | Wintun | 每个套接字绑定物理接口（IP_UNICAST_IF / IPV6_UNICAST_IF） | 1280–1500 | 支持 | 否 | 是 | 是 |
| HarmonyOS | VpnExtensionAbility | 每个套接字 `VpnConnection.protect` | 1280–1500 | **因设备而异**，需宿主确认 | 是 | 是 | 否 |

- MTU 区间是应用的取值策略，不是实测设备上限。
- “按应用范围：否”的宿主上，带 `Apps` 的隧道参数被拒绝（`per_app_unsupported`），不会退化成全设备隧道。
- HarmonyOS 上 IPv6 地址必须带 `IPv6Confirmed`（宿主在本机确认过 IPv6 隧道可用），否则拒绝（`ipv6_unconfirmed`），不会悄悄丢掉 IPv6。
- 各系统 API 的具体行为（回调顺序、保护是否生效）是宿主义务，**未在本目录验证**。

## 4. 事件契约（宿主怎么调用）

### 4.1 启动

1. `NewDialer(profile, protector, DialerOptions{...})`：得到受保护拨号器，作为引擎 `Direct` 出站和各代理适配器（`trojan.New`、`socks5.New`）的拨号函数。
2. 用它打开引擎（`minibox.Open`）。
3. `Start(profile, spec, Options{Dialer: d, OnStop: ...}, engine)`：校验隧道参数和保护能力，然后**先把引擎置为离线**（`UpdateNetwork("", false)`）。在系统报出第一个默认网络之前，引擎直接返回 `ErrOffline`，不建任何套接字（“首次尚无网络”零拨号）。
4. 在 `Start` 之后注册系统网络回调（各系统注册时会立即报告当前默认网络），或在 `Start` 后自行报告一次。

### 4.2 默认网络事件

宿主把系统回调翻成 `NetworkEvent{Kind, ID, Medium, Default, Seq}`：

- `Default=true` 的 `NetAvailable` / `NetChanged`：“这个网络现在承载默认流量”。与当前网络同一个 → 重复，引擎不动；不同 → 一次切换。
- `NetLost`：只有当前默认网络丢失才让引擎离线；旧网络、次要网络的晚到丢失一律忽略。
- `NetUnavailable`：完全没有网络 → 离线；已离线时再报是重复。
- `Medium=VirtualLink`（本隧道或他人的 VPN 接口）：永不移动引擎。
- `ID` 仅用于生成短令牌（`NetworkToken` 取 SHA-256 前 8 字节），状态机不保存原值。令牌也不应写入对外日志。同一系统句柄跨地址变化时，宿主应将变化信息纳入 `ID`，并用相同身份报告该网络丢失。
- 并发或排队转交时，宿主在系统回调入口调用 `Session.Stamp()` 生成单调递增的 `Seq`。默认网络报告和全局断网才能更新全局顺序。单条物理链路丢失只影响该链路，虚拟接口与次要网络的上线通知不阻挡默认网络更新。若全程使用 `Seq=0`，须严格按系统顺序同步转交。同一会话不得混用两种方式。
- **旧代：** 回调注册时记下 `Session.Generation()`，转交时用 `NetworkFor(gen, ev)`；上一个会话的晚到回调不会移动新会话的引擎（`OtherSession`）。

各系统的映射建议（宿主侧，未验证）：

| 宿主 | 来源 | 映射 |
|---|---|---|
| Android | 跟踪**物理**默认网络（带 `NOT_VPN` + `INTERNET` 的请求，或对隧道排除的 UID 的默认网络）| `onAvailable` → Available；`onCapabilitiesChanged`/`onLinkPropertiesChanged` → Changed；`onLost` → Lost；VPN 传输 → VirtualLink |
| Apple | NE 提供者内的 `NWPathMonitor` | 满足 → Available（ID = 主接口名 + 地址）；不满足 → Unavailable |
| Windows | `NotifyIpInterfaceChange` / `NotifyRouteChange2` 后查一次最佳默认路由（排除 Wintun LUID） | 有 → Available（ID = LUID + 地址）；无 → Unavailable；**必须 Stamp** |
| HarmonyOS | `connection.createNetConnection()` 的 `netAvailable` / `netCapabilitiesChange` / `netConnectionPropertiesChange` / `netLost` / `netUnavailable` | 对应 Available / Changed / Changed / Lost / Unavailable；`netId` 作 ID；VPN 承载 → VirtualLink |

### 4.3 电源与窗口

- `Power(ScreenOff/ScreenOn)` 单独记录屏幕状态，不触发拨号、探测或定时任务。只要屏幕仍关闭或系统尚在挂起，`Sleeping` 就保持为真。
- `Power(LidClosed/SystemSleep)` 之后的第一次 `LidOpened/SystemWake` 返回 `PowerReportNetwork`：宿主**读一次**当前默认网络并 `Network` 上报。没变就是重复、零成本；变了就是睡眠中错过的切换。每次睡眠最多一次，不是循环。
- `UI(Rotated/SplitScreen/WindowResized/UIBackgrounded/UIForegrounded/UIRecreated)`：只计数。隧道活在提供者/服务/扩展里，不随窗口重建；宿主不得在 Activity/窗口生命周期里调用 `Start`/`Close`。

### 4.4 关闭、晚到回调、保护失败

- `Close()` 幂等：引擎只关一次，拨号器同时停止（之后 `ErrDialerStopped`，不再建套接字、不再调用保护）；之后的网络/电源/窗口回调全部忽略（`AfterClose`）。
- **保护失败即停止：** 任何一个套接字（包括解析器的 UDP 套接字）保护失败：该套接字连接前关闭；拨号器永久停止（之后直接 `ErrProtectFailed`，不再建套接字、不再调保护、不走未保护路径重试）；会话立即关闭引擎（现有流一并退役），`OnStop` 只调用一次；宿主拆除系统隧道并告知用户。已停止的拨号器不能再用于新会话。
- 宿主自己的控制钩子（`Base.Control` / `ControlContext`）先于保护执行；钩子自己拒绝不算保护失败，不会停止。

## 5. 借鉴的设计（只取适合宿主层的部分）

| 来源 | 借鉴点 | 本层做法 | 没有做的 |
|---|---|---|---|
| sing-box 切换容差（urltest `tolerance`、默认不打断已有连接） | 小差异不切换 | 只有“默认物理网络身份变化”才切换；同网属性变化、非默认网络、旧网络晚到丢失、VPN 接口、熄屏/睡眠/窗口重建都不切换，长连接不被打断；真切换时旧路径的流只退役一次 | 不做基于时间窗的抖动合并（本层没有定时器） |
| Mihomo 按需检查（`lazy` 健康检查） | 不用就不查 | 本层没有任何后台检查；唯一的检查是睡眠唤醒后读一次默认网络 | 节点健康检查不在本层 |
| Xray 按需解析 | 需要时才解析 | 只有直连流拨向域名时才解析，走配置的解析器且套接字同样受保护；代理流的域名原样交给代理（单测验证本地零查询）；没有受保护解析器时拒绝域名，不交给系统解析器 | 不做预解析、不做解析缓存 |
| WireGuard 按需保活（不配 PersistentKeepalive 时空闲不发包） | 空闲静默 | 拨号器默认关闭 TCP keep-alive 探测（Go 默认每 15 秒一次）；只有宿主显式设置 `KeepAlive>0` 或 `KeepAliveConfig.Enable` 才开启 | 不做应用层心跳 |

## 6. 双核手动切换（`core.go`）

- `Core`：`SingBox` / `MiniBox`，由用户手选；本包没有“自动”核心，也没有任何换核或回落路径。
- `Admit(choice, support, needs)`：按所选核心的能力表检查配置。不支持时返回 `*UnsupportedError`，列出全部缺项，错误文本**不提另一个核心**，由界面提示用户自行决定。
- `MiniBoxSupport()` 只列当前模块里真实存在的能力：
  - Trojan（TCP/UDP）、SOCKS5 CONNECT、明文流；
  - `policy.Rule` 的 domain/suffix/cidr/network/port；
  - 多出口（`Exits`）：规则通过 `Rule.Outbound` 指名其他节点，引擎由 `Outbounds.Extra` 拿到对应出口；与宿主无关，七类宿主相同。

  单测用反射核对 `policy.Rule` 字段和适配器包，能力表与代码漂移会直接失败。
- VLESS REALITY（RAW、Vision、XUDP）是宿主模块 `core/linkflow-singbox/pkg/engine` 链接 sing-box 与 sing-vmess 库实现的适配器，不在本模块内。目前只有 HarmonyOS 宿主构建（`singbox,with_utls`）带有；其他宿主若要提供，需要链接同样的库，并用自己构建的能力表声明。
- sing-box 的能力表由宿主按其构建提供；一个核心的表不能为另一个核心担保。

## 7. 离线测试

| 文件 | 覆盖 |
|---|---|
| `profile_test.go` | 七类档案；隧道参数接受/拒绝矩阵（地址、地址族、IPv6 确认、MTU、DNS、路由、按应用、三应用范围不被放大） |
| `network_test.go` | 首次无网络零动作；1000 轮重复/属性变化/次要网络/VPN 接口/旧网络丢失零打扰；两种切换顺序；`Seq` 乱序丢弃及不打戳对照；旧会话回调不动新引擎；引擎错误只报一次；无效事件；令牌稳定性；并发回调 |
| `handover_order_test.go`、`handover_engine_test.go`、`handover_matrix_test.go` | 乱序组合、引擎连接退役与按需恢复、重复事件、熄屏与系统唤醒交叠、丢失记录容量和有序回放对照 |
| `session_test.go` | 电源/窗口事件零引擎调用；睡眠唤醒只请求一次上报；关闭幂等与晚到回调；`Start` 拒绝条件；不新增 goroutine；代际与戳单调 |
| `protect_test.go` | 每个套接字恰好保护一次（隐式宿主零次）；保护失败后不连接、不重试、不再调保护；缺保护器拒绝；宿主钩子先于保护且不被修改；无受保护解析器拒绝域名；按需解析走受保护 UDP；保护失败停止会话并只通知一次；一个拨号器只服务一个会话 |
| `keepalive_unix_test.go` | （unix）默认 `SO_KEEPALIVE` 关闭，显式设置才开启 |
| `nopoll_test.go` | 非测试代码中没有 `go` 语句、`time` 导入、定时器、`Sleep`、`context.AfterFunc` |
| `core_test.go` | mini-box 只放行已实现能力；拒绝不提另一核心；sing-box 按自己的表；混用能力表与“自动核心”被拒；能力表与代码同步 |
| `engine_test.go` | 真实 mini-box 引擎 + loopback：七类宿主首次无网络零拨号、1000 轮熄屏/窗口/重复网络后长连接仍可用且零额外拨号、睡眠唤醒上报为重复、切换后旧流退役且新流立即可用、晚到丢失与旧戳无网络被忽略、关闭两次后零拨号；保护失败关闭引擎、退役现有流、只通知一次；代理域名不在本地解析、直连域名走受保护解析器 |

全部测试只用 loopback 套接字和合成事件，不访问外网，不读真实节点、凭据或设备数据。

在 Mac 上复核（Go 1.26）：

```bash
cd LinkFlowNext.local.src/core/mini-box && gofmt -l platform && go vet ./platform/... && go test ./platform/... && go test -race ./platform/... && go test ./...
```

`go test -race ./...` 可同时检查根目录引擎集成测试及本目录回调行为。

## 8. 限制与待真机项

1. 各宿主还需验证回调来源、时间顺序和真实物理出口，单元测试无法覆盖平台权限或省电策略。
2. **保活取舍：** 默认关闭 TCP keep-alive 后，空闲连接的 NAT 映射过期要到下次写入或应用自身超时才发现；锁屏 12 小时可用性、恢复后 3 秒内首个成功响应都需真机测。
3. **域名直连：** 每套接字保护的宿主（安卓、HarmonyOS、Windows）必须配置 `Resolvers`（物理网络可达的字面地址 DNS），否则直连域名被拒绝；解析器列表静态，不随网络切换更新。
4. 每个会话最多保留 64 个尚未被更新默认网络报告覆盖的链路丢失记录。超出时，早于或等于已淘汰序号的可疑默认报告按离线处理。后续新报告可以恢复。宿主应在系统明确切网或唤醒后按事件报告最新默认网络，无需轮询。
5. **Windows：** 保护器需把套接字绑定到“当前”物理接口；切换瞬间的绑定失败按保护失败处理（停止会话，宿主重建）。
6. **HarmonyOS：** IPv6 隧道需本机确认；`VpnConnection.protect` 的同步桥接方式由宿主实现。
7. **苹果按应用 VPN** 仅限受管设备，本层按“不支持”处理。
8. **双核准入：** `Needs` 的取值词表需与双核入口对齐；sing-box 能力表由宿主提供，本目录不判断 sing-box 的真实能力。
9. **省电/内存/FD：** 本层只保证不新增 goroutine、定时器、轮询和空闲探测；功耗降低 20%、内存降低 30%、FD 无持续增长都是目标，**尚无实测**。
