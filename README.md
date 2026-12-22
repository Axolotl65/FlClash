# FlClash-Horizon

基于上游 [chen08209/FlClash](https://github.com/chen08209/FlClash)（当前同步至 `v0.9.5`）维护的 Horizon 配套多平台客户端，支持 Windows、macOS、Android 与 Linux，供 Horizon 用户登录后自动同步配置、可视化分流与安全使用。

## 目录结构

### 自有定制代码目录

全部 Horizon 业务能力与测试集中收口在以下目录及独立测试文件中：

- `lib/my_plan/`：Horizon 账户会话与引导（`bootstrap.dart`）、设备信任与自动清理（`device_trust.dart`）、配置完整度校验（`profile_integrity.dart`）、动态自动排版分流思维导图（`routing_tree_view.dart`、`routing_mindmap_canvas.dart`）、出站与外部节点管理（`routing_outbound_sheets.dart`）、低流量 Cloudflare 优选（`cf_optimizer.dart`、`cf_optimizer_sheet.dart`）、本机端口与叠加编译（`ports.dart`、`port_state.dart`、`profile_overlay.dart`）、STUN/DNS 隐私自检（`privacy_probe.dart`）、Horizon 更新桥接（`update_bridge.dart`）及独立本地化文案（`l10n.dart`、`routing_strings.dart`、`profile_strings.dart`）
- `test/my_plan/`：对应的单元测试与组件测试套件
- `core/my_plan_profile_base_test.go`：Go Core 层配置叠加、CF 优选覆盖与私有网段防环路保护的独立单元测试

### 最小侵入上游接点清单

`lib/views/about.dart`、`lib/common/constant.dart`、`arb/`、`lib/l10n/`、`lib/common/preferences.dart`、`lib/providers/state.dart`、`lib/providers/state/`、`lib/providers/generated/state.g.dart`、`lib/providers/actions/profiles.dart` 与 `core/profile_base_test.go` 等上游文件均已保持与上游 `v0.9.5` **0 差异**。

相对 `v0.9.5` 仍保留修改的上游接点如下（按类别划分）：

#### 1. Dart 启动、导航与生命周期接点

| 文件路径 | 作用说明 |
| --- | --- |
| `lib/enum/enum.dart` | 在 `PageLabel` 枚举中新增 `myPlan` 页面标识 |
| `lib/common/l10n_labels.dart` | 将 `PageLabel.myPlan` 的展示标签统一映射为 `Horizon` |
| `lib/views/navigation.dart` | 在导航栏 `dashboard` 下挂载 `MyPlanView` 入口 |
| `lib/bootstrap.dart` | 在应用初始化完成后调用 `myPlanBootstrap(container)` 完成端口水合、未信任清理与钩子挂载 |
| `lib/providers/action.dart` | 引入 `device_trust.dart` 与 `profile_overlay.dart` 供 Provider Action 调度 |
| `lib/providers/actions/system.dart` | 在应用退出链路调用 `wipeUntrustedMyPlanProfilesWithRef(ref)` 清理未信任设备配置 |

#### 2. 应用内更新委托接点

| 文件路径 | 作用说明 |
| --- | --- |
| `lib/common/request.dart` | 新增 `UpdateSourceDelegate` 抽象接口与 `Request.updateSource` 委托钩子，接管 `checkForUpdate`、`newestRelease` 与 `downloadVerifiedRelease` |
| `lib/common/app_update.dart` | 新增 `openReleasePageOverride` 钩子，拦截发布页跳转并交由 Horizon 桥接层处理 |

#### 3. 订阅叠加、状态传递与 Core 模型接点

| 文件路径 | 作用说明 |
| --- | --- |
| `lib/models/profile.dart` | 新增 `onProfileResponseHeaders` 回调钩子，在订阅拉取后解析服务端 CF 策略响应头 |
| `lib/models/core.dart` | 新增 `ProfileProxyMeta` 并在 `ProfileBase` 补充 `antiLoopRules` 与 `proxyMeta` 字段 |
| `lib/models/generated/core.freezed.dart` | `core.dart` 模型扩展对应的 Freezed 生成代码 |
| `lib/models/generated/core.g.dart` | `core.dart` 模型扩展对应的 JSON 序列化生成代码 |
| `lib/models/state.dart` | 为 `MakeRealProfileState` 新增可选 `myPlanOverlay` 字段 |
| `lib/models/generated/state.freezed.dart` | `state.dart` 模型扩展对应的 Freezed 生成代码 |
| `lib/common/task.dart` | 在 `_makeRealProfileTask` 中调用 `applyMyPlanOverlayToRawConfig` 应用 Horizon 规则与防环路叠加 |
| `lib/providers/actions/setup.dart` | 在生成运行配置与 `updateConfig` 时注入 `readMyPlanSetupContext` 与 `applyMyPlanModeCoercion` |
| `lib/providers/generated/action.g.dart` | `providers/action.dart` 相关 Riverpod 生成代码同步 |

#### 4. Go Core 核心接点

| 文件路径 | 作用说明 |
| --- | --- |
| `core/protocol.go` | 扩展 `ProfileBase` 与 `ProfileProxyMeta` 结构体，向 Dart 侧透传 `anti-loop-rules` 与 `proxy-meta` |
| `core/profile_base.go` | 提取前置私有网段防环路规则、节点元数据，并支持 `cf-proxy-server-overrides` 覆盖与 `sub-rules` 无损合并 |

#### 5. 构建、发布与仓库维护配置

| 文件路径 | 作用说明 |
| --- | --- |
| `.github/workflows/build.yaml` | 手动触发 Android、Windows、Linux、macOS 构建，汇总安装包与校验清单 |
| `codemagic.yaml` | macOS 手动备用构建配置 |
| `tool/merge_release_manifest.py` | 多平台构建产物合并生成统一 `manifest.json` 与 `SHA256SUMS` 工具 |
| `plugins/rust_api/rust/rust-toolchain.toml` | Rust 工具链版本对齐至 `1.99.1` |
| `.gitignore`、`.gitmodules`、`README.md` | 忽略上游临时 Agent/IDE 配置目录、将公开子模块改为 HTTPS 以便 Codemagic 免 SSH 拉取，并维护本说明文档 |
| 上游模板与元数据清理 | 移除上游自带的 `.github/homebrew_cask_template.rb`、`.github/scripts/*`、`.github/workflows/{issue-gate,pages}.yaml`、`README_zh_CN.md`、`.mcp.json`、`opencode.jsonc` 及 `.agents/` 等编辑/Agent 目录 |

## 主要定制内容

- **账号态登录与防篡改同步**：使用 `X-Client-Channel: flclash` 标识登录 Horizon，自动拉取并同步用户订阅，校验本地配置文件完整度防止被意外篡改。
- **设备信任与自动清理**：「信任本设备，今后自动登录」开关；未信任设备在退出应用或下次启动时，自动销毁本机保存的 Horizon 配置文件与凭据。
- **分节点流量拆解与配额提示**：上下文窗口风格的分节点流量拆解面板，以及三档节点负载与配额门槛着色。
- **低流量两阶段 Cloudflare ASN / CIDR 优选**：内置官方双栈与 Horizon 自定义网段；默认仅执行阶段一轻量探测，可选开启阶段二 Top 3 测速（单节点上限 `<= 1 MB`），并在应用覆盖时保护 XHTTP 拆分下行直连配置。
- **动态可视化分流与网络自检**：支持 15 场景动态自动排版分流导图（分组默认全折叠、状态持久记忆与损坏回退、重心纵向对齐、边端分流防挤叠与多跳路径聚焦高亮）、统一节点出站（`自动 / XHTTP (+5 项传输来源含 HTTP/3) / Mieru`）、外部自定义节点、云端自定义规则、本机端口管理以及 STUN / DNS 隐私自检。

### 应用内更新与仓库隐私机制

- **控制面托管更新**：`myPlanBootstrap` 在启动阶段通过 `request.updateSource = HorizonUpdateBridge(...)` 与 `openReleasePageOverride` 接管全部应用内更新检查（`checkForUpdate` / `newestRelease`）、安装包下载与 SHA-256 校验（`downloadVerifiedRelease`）以及发布页跳转，完全指向已登录的 Horizon 控制面（`/api/v1/user/client-apps/flclash-myplan/update`）。
- **彻底屏蔽上游 GitHub 与 Fork 地址**：客户端运行时不再请求 `api.github.com` 或 `github.com` 检查更新，也不在关于页或任何客户端界面暴露本 Fork 仓库地址，确保私有分发与更新链路闭环可控。

## 开发与发布

默认分支 `horizon` 从独立源码快照开始，维护定制功能和发布。`main` 保留原有历史供参考。后续按需移植源码，不同步上游 Git 历史。开发前用 `git submodule update --init --recursive` 准备固定依赖。涉及内核布局变更的上游版本需单独评估。

当前定制版本为 `0.9.5-horizon.7`。在 Actions 的 build 工作流选择 `horizon`，手动输入与 pubspec.yaml 对应的未使用标签，例如 `v0.9.5-horizon.7`。不要提前创建标签。常规推送不会发版。

`0.9.5-horizon.7` 修复登录后读取套餐时的 401 错误，并修正受管订阅刷新与应用状态。CF 优选结合实际拨号质量与 HTTPS 复核，进阶模式支持按节点选择连接方案和配置拆分方向。

| 平台 | 默认安装包 |
|---|---|
| Android arm64 | APK |
| Windows amd64 | 安装程序 |
| Linux amd64 | AppImage |
| macOS arm64 | DMG |

四端资产汇入同一份草稿，经清单与校验和核对后发布。失败时先检查草稿和已有资产。Android 构建要求在仓库 Secrets 配置 KEYSTORE、KEY_ALIAS、STORE_PASSWORD 和 KEY_PASSWORD，从 `v0.9.5-horizon.6` 开始使用独立的长期签名，密钥库为 PKCS12 格式。发布前核对证书和每份 APK 的签名指纹。从使用旧签名的版本更新时，请先备份配置，卸载旧应用后再安装新版。macOS 临时签名包未公证。Codemagic 只导出手动构建的备用安装包，不上传至 GitHub。Android 构建号随工作流运行序号递增。

## 上游致谢与协议

本项目基于 [chen08209/FlClash](https://github.com/chen08209/FlClash) 修改，沿用 [GPL-3.0](LICENSE) 协议。
