# 兼容处理与清理维护方案

Updated: 2026-12-04. Historical cleanup baseline: `b9297f5`; current runtime contract: FFI ABI v13 / event schema v5.

本记录承接[上一轮清理验收](cleanup-acceptance-2026-09-09.md)，区分本次已清理内容、仍有必要的处理，以及需要先收缩契约才能退役的分支。当前产品事实以[产品能力](product_capabilities.md)和[运行时架构](runtime_architecture.md)为准。下列保留项仍是维护参考；实施与测试部分固定记录 2026-09-09 阶段。文档校准发现的“越界读取”开关接线缺口已在后续 ABI v11 修复，见下文；其他产品决策仍在[人工后续项](manual_followups.md)维护。

## 2026-09-10 Pi 遗留 MCP 与启动重试修复

旧用户配置残留的 `ianvs-task-center` 是已退役任务中心的本地 HTTP MCP 服务。
当前 `pi-acp 0.0.31` 声明不支持 HTTP MCP，因此初始化后的能力检查报错。
自动重试耗尽后，原实现退出 Rust worker；再次连接复用了已关闭的命令队列，
把原始错误覆盖为 `runtime command queue is closed`。

本次按用户授权备份本机配置并移除这一条遗留 MCP，其他配置字段保持不变。
应用不会按服务名称自动删除其他用户的 MCP 配置；旧配置处理说明见[配置指南](configuration.md)。
Rust 在自动重试耗尽后保留命令接收器，允许显式重新启动 Agent，并保留实际失败原因。
显式启动清理上一进程的内存会话状态，持久恢复记录继续保留。

验证：Rust workspace 73 项测试、Clippy，以及 Flutter/FFI 51 项测试通过。
新增回归覆盖重复启动失败仍保留原始 MCP 错误、修正配置后连接并创建会话，
以及显式重试清理失败进程状态而拒绝非法重复启动时不丢失当前会话。
测试使用本地 fixture Agent，没有调用模型服务；Flutter 隔离测试通过在 PATH
中提供现有 `.cargo/bin` 复用本机 Rust 工具链。

macOS Debug 构建和重启通过。真实 Pi 在当前项目目录创建新会话成功，
诊断显示 `sessionReady`、`ACP 1`、`0 MCP`；应用保留在该会话供继续使用。
没有发送真实模型提示，验证范围止于连接、会话创建和会话参数加载。

## 2026-09-10 越界读取开关修复

`filesystem.allow_read_outside_workspace` 已贯穿应用配方、Dart 适配器、FFI launch DTO 和 Rust 文件读取模块。它默认关闭，仅在 read provider 开启时扩大文本读取范围；仍走既有权限决策、大小限制和文件身份复核。写入、终端目录和附件范围没有扩大，受限 AI 助手不获得该权限。

已有配置保存的 `true` 在新运行时加载后会生效；读取关闭时保留选项但不产生读取能力。设置显示该依赖，Runtime 只在读取开启时列出越界读取。ABI 升至 v11，拒绝忽略该选项的旧库。行为说明统一见[配置指南](configuration.md)，原问题不再列为开放待办。

验证覆盖 Rust 的默认拒绝、显式允许、相对路径/符号链接、拒绝审批、文件替换与字节限制；应用集成从实际配置经默认工厂进入真实 Rust/FFI 和 fixture Agent，验证越界读取与工作区内写入各自审批。测试文件见[filesystem_core](../rust/crates/ianvs-acp-core/tests/filesystem_core.rs)、[FFI 集成](../test/rust/ianvs_acp_ffi_integration_test.dart)与[设置表单](../test/ui/agent_config_dialog_test.dart)。

本轮 `make verify` 退出码 0：三个 Dart 工程格式及分析、发布脚本检查、Rust Clippy 通过；Rust 71 项、应用 1,398 项、聊天包 283 项（另有 2 项既有跳过）、示例 2 项测试通过。Rust/Flutter 边界单独运行的 50 项也通过，它们已包含在应用测试中，不重复计数。本轮没有调用真实模型服务，也未进行 macOS 安装或签名发布。

## 2026-09-09 实施记录

- Rust Dart 适配器恢复会话只通过必填的 `onEvent` 投递历史，返回 `AcpSessionRestoreSummary`。删除无人使用的事件列表返回值、列表缓存、无 observer 时的缓存分支，以及跨请求共享的 `_lastRestoreReplayedHistory`。摘要在对应请求完成时生成，保留重复恢复保护、失败清理和流式计数。
- 清理 `mode_changed` 中的 `currentModeId` 字段兜底。当时 ABI v10 的 Rust 控制事件统一产生 `modeId`；会话初始化 `modes.currentModeId` 不变。
- 删除 `WorkspaceInspector.onConfigOptionSelected`、Agent 工具栏的 `onShowDiagnostics` 和不可触发的菜单分支。Inspector 继续打开完整会话参数；侧栏诊断入口保留。
- 工具栏、侧栏及 AppShell 统一使用 `SessionActionAvailability`，删除重复的 `canForkSession` 参数和 OR/fallback 拼接；宿主仍负责计算实际能力。
- 删除无引用的 `DotGridBackground`、`AcpUtf8LineBudgetCheckpoint` 和 `AcpImageDecodeReservation` 宿主别名。共享包的原类型和公开路径不变。
- 根 `desktop_drop` 直接使用仅在测试中，移到 `dev_dependencies`；锁定版本保持 0.7.1。共享包仍将它作为运行依赖。清理根 pubspec/analyzer 的初始化模板说明，保留 Merman/CocoaPods 的必要注释。
- README 按当前设置、诊断和 LLM 菜单更新入口；手工发布清单改为三工程 `make verify`；文档测试保留链接和禁止旧 Dart ACP 运行时回流的约束，删除固定日期、标题列表和整句文案断言。
- 旧设置设计文档标记后继规格；superpowers 历史方案标明原始基线，不再携带重新执行计划的 Agent 指令。历史截图、测试成绩和原计划条目作为记录保留，未冒充本次验收。

## 仍有用途，继续保留

### 1. Keychain 秘密处理与事务回滚

**原因：** [AcpConfigSecretMigrator](../lib/config/acp_config_secret_migrator.dart) 不只是旧文件升级脚本。当前 GUI 保存、配置加载和发现写入也用它解析引用、保存新秘密、更新身份和回滚失败写入；直接删除会破坏现行保存链路。旧明文配置仍可能从备份恢复。

**后续：** 先将持续使用的“秘密准备/提交”与一次性“旧格式导入”明确分层或改名，保留现有事务边界。若将来退役明文导入，应提供显式导入工具和支持版本说明；正常保存的 Keychain 写入、缺失引用报错和回滚不能一并退役。

**验收：** `test/config/acp_config_secret_migrator_test.dart`、`acp_config_store_test.dart`、`secret_store_test.dart`，再完成签名应用的真实 Keychain 保存、缺失项和失败回滚验证。迁移完成必须可从磁盘状态判断，不能依赖“运行过某版”的假设。

### 2. Agent 持久身份和旧名称映射

**原因：** [运行时启动迁移](../rust/crates/ianvs-acp-core/src/runtime.rs) 的 `migrate_agent_identity` 让旧名称下的会话归入稳定身份；[配置引用更新](../lib/config/config_reference_updates.dart) 在当前重命名操作中仍维护关联。只删除别名会让既有会话、模板或引用无法定位。

**后续：** 新写入持续使用稳定 ID。只有在设置、Rust registry、侧栏索引及可导入旧备份都具备明确版本和迁移入口后，才把旧名称查询缩到迁移边界。区分读取旧显示名的升级逻辑与当前重命名所需的引用更新。

**验收：** 配置重命名测试、workspace/sidebar 存储测试、Rust `session_persistence_core` 和 `runtime_e2e`；验证重命名后创建、恢复、关闭和多窗口读取，且没有跨 Agent 误关联。

### 3. MCP 传输限制及权限失败回人工

**原因：** [MCP reviewer](../lib/acp/acp_permission_reviewer.dart) 仍直接使用有界 stdio 和禁止重定向的 HTTP 传输。它们约束请求/响应大小、超时、进程与凭据边界，并非已移除的远程 ACP 实现。reviewer 失败回人工是当前交互语义。

**后续：** 可以统一预算配置或替换底层 MCP 实现，但替代实现必须先覆盖相同约束。不要因为主 Agent 只走本地 stdio 就删除 reviewer 的 HTTP/SSE 能力，也不要把失败回人工改为自动允许。

**验收：** `bounded_mcp_stdio_transport_test.dart`、`no_redirect_mcp_http_transport_test.dart`、`acp_permission_reviewer_test.dart`；覆盖超限、重定向、慢响应、取消和进程退出。

### 4. 协商能力与展示降级

**原因：** 模型/模式回退、附件 resource-link 回退、缺失字段显示及有界预览都有当前消费者。Agent 的可选能力不同，这些判断与旧版本兼容代码不是同一类。已有事件也不能假定总带会话无关的 stderr 身份。

**后续：** 将降级原因集中在能力解析和诊断层；只在客户端明确提高最低协议/Agent 支持要求后删除对应分支。保持 `session/list` 元数据、available commands 与实时 usage/session-info 的区别。

**验收：** capability/prompt policy 测试、会话设置及附件测试、Rust 适配器测试，以及支持的真实 Agent 创建、发送、恢复流程。

### 5. Merman 原生修正和根直接依赖

根应用通过 `ianvs_mermaid` 引入 Merman 0.7.0。macOS 发布校验检查嵌入的 dylib、install name 与签名；Flutter 3.44.8 还报告 irondash_engine_context 和 super_native_extensions 缺少 macOS SPM 支持。保留 CocoaPods，并以插件可解析、原生渲染和发布包验证通过作为迁移条件。

**验收：** 根和 example 各自重新解析依赖、构建 macOS 应用；运行 `make verify-macos`，实际打开包含 Mermaid 的页面。检查 dylib 路径、双架构与签名闭包；仅 `flutter analyze` 通过不足以移除原生修正。

### 6. 仍有消费者的 Acp 类型桥接与包公开接口

**原因：** `AcpInputBudget`、权限和会话设置别名仍被宿主广泛使用，桥接只有一份业务实现。共享包通过公开 barrel 导出的类型和 `MermaidExamplePage` 可能被其他宿主引用，仓库内无调用不代表可删除。

**后续：** 宿主按模块逐步迁到中立 `Chat*` 类型，某个别名全仓无消费者后再删除。共享包的公开路径或导出变更需独立弃用和版本迁移，不与宿主清理混在一起。

**验收：** 应用、包和 example 的分析/测试；公开入口调整还需独立宿主导入检查。无需为删除宿主别名复制测试或更改共享类型语义。

## 需要先完成迁移或明确产品边界的候选

### 7. 配置拼写别名和未知字段保留

**原因：** [配置解析](../lib/config/acp_client_config.dart) 与[保存合并](../lib/config/acp_config_store.dart) 仍接收 snake_case/camelCase 等形式，且保护不由 GUI 管理的模板和扩展字段。旧文件来源和使用比例未知，直接收紧会让整份配置加载失败。

**后续：** 引入明确的配置格式版本和单一读取归一化层；检查别名冲突后转为规范内部形态，新保存写规范字段。迁移需要原子写入、失败回滚和导入旧备份路径。未知字段保留与已知字段别名应分开处理，不能靠删除未知字段实现规范化。

**退役条件：** 旧拼写只出现在版本化导入器，所有生产消费者只读取规范模型；旧文件、重复别名、秘密引用和未来字段的往返测试通过。保留当前版本兼容直到迁移落地。

### 8. 已保存的远程 ACP / MCP-over-ACP 配置

**原因：** 生产运行时不支持这些类型，但已有配置允许继续查看、改名和保存；直接从 parser 删类型会阻止用户修改其他有效连接。

**后续：** 继续禁止新建不可运行类型，显示不可用原因。若确定永久退役，可将旧条目导入为保留原始数据的只读记录，提供显式转换/移除操作；若未来实现，则先建立 Rust 命令、能力与测试，再开放创建入口。

**退役条件：** 不可用条目不会破坏有效配置加载和保存，原字段与秘密引用不静默丢失；通过 `acp_client_config_test.dart`、`agent_config_dialog_test.dart` 的旧类型和别名往返回归。

### 9. 非并发客户端兼容

ACP 的提示和取消均带 sessionId。生产 Rust 客户端按会话并行处理；同一会话已有活动回合时拒绝重复提示。共享适配器对仅支持单任务的注入客户端串行准入，并防止另一个会话的取消请求调用底层全局取消。界面保留忙碌反馈。

### 10. 协议 session/fork

2026-12-04：Rust 运行时启用 SDK 的 `unstable_session_fork`。只有 Agent 在初始化时声明 fork 能力，客户端才发送请求，并按返回的新会话 ID 注册工作目录及设置。新建 Git worktree 后开始空会话仍是独立操作。

### 11. live usage/session-info 的宿主消费

**原因：** 当前 Rust 不投影这两种通知，但 controller 仍有解析、预算、快照与展示状态，测试和可能的旧缓存仍可包含相关内容。尚未逐版证明持久化输入中不存在这些事件。

**后续：** 先梳理可接受的缓存 schema、存量读取和 UI 消费；若决定退役，允许旧缓存字段被安全忽略或按现有规则失效，再删除活跃解析与状态账本。若保留能力，则先定义 Rust typed projection；不要通过保留 Fake 事件宣称生产已支持。

**退役条件：** 旧缓存可读取或可安全回放恢复；缺失 usage 保持未知，不能填零。保留 `session/list` 标题/时间、available commands、恢复事务和真正的缓存预算限制。

## 2026-09-09 历史验证记录

清理前新增的并发恢复回归复现：第一个请求 `replayHistory: true`，第二个为 `false`，第一个摘要错误返回 `false`。该回归验证请求结果隔离，不依赖被删除的私有实现。

以下为 `b9297f5` 随附的清理验收记录；2026-09-10 文档校准没有重跑这组全量检查。当时 `make verify` 退出码为 0：

| 检查 | 结果 |
| --- | --- |
| `flutter pub get --offline` | 通过；仅 desktop_drop 的根直接依赖归属改变，锁定版本未变；生成插件清单中仍是运行依赖 |
| 恢复适配器、工具栏/侧栏、Inspector、文档定向测试 | 102 通过，包含清理前失败的并发恢复回归 |
| 三工程 format-check / analyze | 全部通过，无分析问题 |
| 发布脚本契约测试 | 通过 |
| Rust workspace / Clippy | 67 项通过，无 Clippy 警告 |
| Flutter/Rust 边界 | 47 项通过；与宿主全量测试有重叠，不重复计入总数 |
| 宿主全量 Flutter | 1,392 通过 |
| 聊天包 Flutter | 283 通过，2 项真实 API 测试按离线策略跳过 |
| 独立 example Flutter | 2 通过 |
| 本地文档链接、无引用残留、`git diff --check` | 通过 |

本轮没有重新进行原生窗口操作、签名应用构建或真实 Agent/Keychain 验收；原生修正、生产凭据处理和协议能力范围未改变。上述保留项将来发生实质变更时，仍需执行各项所列的原生或真实服务验收。

此前文档里的测试数量仅对应各自历史基线。本次保留原工作树中已有的会话加载改动，不修改用户配置、Keychain、会话数据库或工作区数据。原有改动中除 AppShell 和 app 的已列出参数清理外，其余文件与开始时逐字节一致。
