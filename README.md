# Shift

**切换工作方式，把任务交给 Agent。**

Shift 是 Ianvs 产品族中的 macOS 桌面应用，通过 Agent Client Protocol（ACP）
连接本地 Agent，在工作区中提交任务、查看执行过程并处理需要人工决定的事项。
名称 Shift 表达工作方式的切换：从亲自执行每一步，转向把任务交给 Agent。

应用显示名称和 macOS 应用包统一为 `Shift` / `Shift.app`，Bundle ID 为
`work.ianvs.shift`。项目目录 `ianvs-acp`、Dart 包名 `ianvs_acp`、配置与存储路径、
Keychain 服务及 `ianvs-acp://` 深链接继续沿用，改名不迁移已有配置、凭据和会话数据。

The app launches local stdio ACP agents through its Rust runtime, creates and
restores sessions, streams prompt turns, renders plans and tool calls, switches
advertised model/session options, and handles authentication, permissions,
filesystem callbacks, and terminal callbacks. Prompt attachments can be
selected or dropped onto the composer; file, image, and audio content follows
the negotiated prompt capabilities, with resource-link fallback where needed.

Start with the [documentation index](docs/README.md) for current guides and
historical records. See [Product capabilities](docs/product_capabilities.md),
[Runtime architecture](docs/runtime_architecture.md), and
[Conversation loading architecture](docs/conversation_loading_architecture.md).
Open decisions and manual release checks are tracked in
[Manual follow-ups](docs/manual_followups.md).
Cleanup decisions and retained compatibility are tracked in
[Compatibility maintenance](docs/compatibility-maintenance.md).

## Reusable Agent Chat UI

The timeline and composer live in
[`ianvs_agent_chat`](packages/ianvs_agent_chat/README.md), a standalone Flutter
package. The app connects its ACP controller through `AcpChatSession`; hosts can
also use the included OpenAI-compatible `LlmChatSession`. Open
**Agents → 高级 → 独立 LLM 对话** to try an API connection without replacing the
current ACP session.
The package includes a runnable macOS example and documents native integration
requirements, theming, tools, approvals and lifecycle ownership.

## Shared design system

The application and chat package use `ianvs_design` for their Material 3 and
macOS control styles, monospaced text, and resizable panel handle. Appearance
follows the system; chat reading typography and terminal ANSI palettes remain
owned by their renderers. See the [integration record](docs/ianvs-design-integration-2026-09-10/README.md)
for dependency boundaries and verification evidence.

## Workspaces and sessions

Starting a new session shows connection, creation, settings, and applicable
template progress. A newly created empty session appears in sidebar history
after its first prompt. Creating a session prompts for its working directory,
offers local directory path completions while typing, and can apply a versioned session
template that selects the agent runtime, MCP set, workspace roots, permission
policy, assistant enhancer, mode, model, and reasoning effort.

Multiple conversations can remain active in the same window. Switching or
starting another session does not interrupt an in-flight response; prompt
cancellation and permission requests remain scoped to their session. Controllers
with the same exact runtime recipe share one authoritative ACP runtime; templates
that intentionally change MCP or client-provider boundaries use isolated
runtimes so a broader recipe cannot leak capabilities into a restricted one.

Workspaces are added explicitly from the sidebar and retained in
`workspace_ui_state.json`. The app does not scan every Codex/ACP session to
discover workspaces. Existing sessions are queried only after the user opens
`Resume Session`; selecting one shows its workspace review before the app sends
`session/load` to replay history. An exact-revision transcript cache hit uses
`session/resume` when advertised; an Agent offering only resume can reconnect
without replay. The [loading guide](docs/conversation_loading_architecture.md)
describes those capability and cache decisions.
For Git repositories, the workspace menu can create a worktree and start a new,
empty ACP session there. To branch an existing conversation, use the separate
fork action when the connected agent advertises `sessionCapabilities.fork`.

## Configuration

Open **设置** in the sidebar, **Agents → 管理 Agent…**, or press **⌘,**.
Settings manages a shared application draft and normally reloads connections
when saved. Active session operations block saving; a late operation can defer
application of an already committed configuration until the runtime is idle.

The default file is `~/.config/ianvs-acp/settings.json`. Agent/MCP secrets entered
in Settings are stored in macOS Keychain, with opaque references in JSON.
See [Configuration](docs/configuration.md) for path overrides, discovery,
examples, template inheritance, permission controls, and save behavior;
[Local recovery storage](docs/sqlite_storage.md) defines persistence and retention.

## Mermaid Rendering

Fenced Mermaid blocks render in assistant messages. The shared package owns
`MermaidView`, its native Merman renderer, SVG normalization, and cache. See the
[package rendering guide](packages/ianvs_agent_chat/README.md#mermaid-rendering)
for imports, integration, and macOS native requirements.

## Development

```sh
make help
make bootstrap
make verify
```

Run the app locally with `make run`. The default `make` target only prints the
available commands and does not build, test, clean, or publish anything.

With Xcode 27, use Flutter 3.44.8 or newer: earlier 3.44 releases fail the
universal framework architecture check ([Flutter #188346](https://github.com/flutter/flutter/issues/188346)).
The macOS Podfile and runtime Cargo workspace also disable stripping of
build-time Rust macros and the FFI library to avoid macOS 27 loader errors in
older Rust toolchains.

Build and verify a local ad-hoc macOS release:

```sh
make build
make verify-macos
```

Install the verified local build into `/Applications` with `make install`.
Use `make install INSTALL_DIR=/absolute/directory` to install elsewhere. An
existing app is replaced only after the staged copy passes bundle verification;
the previous app is restored if installation or final verification fails.

Local ad-hoc builds are for development and verification only. They are not
external release artifacts.

Formal distribution requires `IANVS_DEVELOPER_ID` to identify a Developer ID
Application certificate and `IANVS_NOTARY_PROFILE` to name a configured
`notarytool` Keychain profile. After both are supplied by a protected release
environment, run:

```sh
make package-macos
```

The release script fails when either credential is missing. It signs nested
code from the inside out, verifies the Developer ID signature and secure
timestamp, submits the archive for notarization, staples and validates the
ticket, runs Gatekeeper assessment, and produces `build/Shift.zip`.

The ACP integration is hidden behind `AcpAgentClient`, so widget and state tests
use `FakeAgentClient` instead of launching a real agent.

## Runtime architecture

Rust Core owns the production local stdio ACP connection, session lifecycle,
permissions, workspace validation, reverse filesystem/terminal requests, and
process recovery. Flutter owns the UI and bounded session projections. There
is no parallel Flutter ACP transport. Stable HTTP/SSE MCP configuration is
separate from remote ACP agent transport.

The user-opened bottom shell and Agent-requested ACP terminals have independent
handles and lifecycles. Remote ACP, MCP-over-ACP, generic
extensions, and live session-info/usage projection are unavailable in the local
production runtime. See [Runtime architecture](docs/runtime_architecture.md)
for ownership and [Product capabilities](docs/product_capabilities.md) for scope.

The shared local ACP runtime is owned by
[`ianvs_acp_runtime`](packages/ianvs_acp_runtime/README.md), including the Rust
workspace, ABI v13 Dart bindings, and macOS build/signing scripts. Other desktop
hosts can consume that package without the Shift application or chat UI.


### Shared agent packages

The workspace now separates `ianvs_agent_core` (pure Dart content/contracts),
`ianvs_acp_runtime` (Rust ACP + Dart FFI), `ianvs_agent_chat` (Flutter components),
and optional `ianvs_mermaid` (native diagrams). See the
[shared API and ownership contract](docs/architecture/shared-agent-contract.md).
Native and Dart consumers must use matching ABI 13 / event schema 5 sources.

Run `flutter pub get` from a fresh checkout. Pub fetches the terminal core at
the Git revision pinned in `pubspec.yaml`. To test local Terminal changes,
add an untracked `pubspec_overrides.yaml` at the repository root:

```yaml
dependency_overrides:
  ianvs_terminal_core:
    path: ../ianvs-terminal/packages/ianvs_terminal_core
```

Historical review screenshots in `artifacts/` and `docs/` use Git LFS.
Run `git lfs install` before cloning, or `git lfs pull` in an existing clone.
