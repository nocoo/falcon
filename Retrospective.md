# 事故与改进记录

本文件记录本项目实际发生的事故、原因和后续防范措施。

稳定项目约束维护在 [AGENTS.md](AGENTS.md)，架构与设计维护在 [docs](docs/README.md)。

## 2026-09-29: Finder received no application icon declaration

The installed v0.1.5 app contained Falcon.icns but its final Info.plist omitted
CFBundleIconFile. The project declared INFOPLIST_KEY_CFBundleIconFile and earlier
brand documentation treated that build setting as evidence of a working Finder
icon. Xcode's generated plist did not include it, so the packaged resource was
not selected. Resource presence and build success were insufficient checks.

Supply the icon key through an explicit input plist and inspect the actual
output. Both app and DMG build entrypoints now check the final declaration and
compare the packaged ICNS against the source. Verify the system-resolved icon
as well as the bundle before claiming an installed icon is correct.

## 2026-09-25: Immediate restart could leave the proxy offline

- Native restart verification found Falcon running without a listener. An isolated HTTP fixture reproduced `Address already in use` when rebinding immediately after a completed request; restarting after the TCP wait interval had hidden this failure.
- ProxyServer explicitly disabled Hummingbird's default address reuse. It now uses the library default, with regressions for immediate same-port restart and rejection of a second live listener. Fixture teardown drains the service and closes SQLite before deleting its marked directory.
- Validate service readiness immediately after restart. A successful process launch and preserved database alone do not establish a working proxy.

## 2026-09-25: Source editing opened the creation sheet

- The owner selected Edit source and saw Add source. Presentation used separate Boolean and optional-source state; the lazy sheet closure could capture the earlier empty source during its first presentation.
- One identifiable presentation item now carries the source snapshot into the sheet. Add and edit each set that item directly. Native checks cover the first edit presentation, populated fields, selected icon and Save changes, alongside the separate creation sheet.
- For editors whose content depends on a selection, bind sheet presentation to that selection instead of maintaining a separate visibility flag.

## 2026-09-25: Preview teardown deleted an open database

- The owner saw `SQLite error 10: disk I/O error` at `PRAGMA query_only = 1` while the source-icon preview was closing. System logs tied the exact error to that preview process: its marked temporary database, WAL and SHM had been unlinked while SQLite still used them. The production database passed a read-only integrity check and continued accepting requests.
- A GRDB fixture reproduced the same error after deleting an open store and refreshing its workspace. AppRuntime now owns the observation task, stops the workspace, cancels and awaits observation and maintenance, drains the service, closes GRDB and its lock, and only then removes the verified preview directory. Late activation cannot restart a stopped workspace.
- Regressions verify teardown with active observation, late refresh and activation, idempotent close, lock ownership after reopening, and preserved request evidence. Native preview verification must check system SQLite diagnostics after exit as well as the captured image; a successful screenshot cannot establish safe cleanup.

## 2026-09-25: Incoming decisions were withheld from the list

- The owner reported delayed arrivals. The workspace polled once a second, treated every inactive window as suspended, and kept new request rows out of the list while an older decision was selected. Successful API persistence alone did not establish live visibility.
- Subscribe to committed database changes through GRDB with a bounded notification buffer. A visible inactive window keeps refreshing; new rows enter immediately while selection, notes and the scroll anchor remain stable. Track the pagination cursor separately so a burst larger than one page cannot hide intervening records.
- A synthetic upstream is held behind a gate while the workspace observes the store. The test verifies that the request appears before the gate opens, then receives completion and delivery updates without manual refresh. Separate pagination coverage retains the selected draft through 101 arrivals and loads every intervening row.
- Native capture exposed two additional scroll issues: aligning a new row with the viewport hid its source under the pinned date header, and treating an absent row anchor as the top pulled a history view back to the latest request. Scroll to a separate content-start anchor and determine top position from scroll geometry. Check both top and historical viewport captures; a populated model alone cannot establish correct scrolling.

## 2026-09-25: Database restart failed during journal setup

- Restarting Falcon failed with `cannot change into wal mode from within a transaction`. The original setup ran journal PRAGMAs inside `DatabaseQueue.write`. SQLite left a new database in rollback-journal mode and rejected the same WAL switch when that populated database reopened. Fresh-store tests had missed the reopen path.
- Configure WAL through GRDB's connection configuration, and prepare secure deletion and initial incremental vacuum before schema transactions. Reopening keeps the existing tables, profiles and audit records intact.
- The regression covers both a fresh store and an existing marked rollback-journal file, writes history and a review, releases the store, then reopens it and checks the content and journal mode. Startup checks must exercise a second launch against persistent data.

## 2026-09-25: Connection checks hid subsequent sources

- The owner reported that live agent decisions were absent from the interface after connection setup. Read-only inspection confirmed successful requests in the active app's history. A regression reproduced a visibility defect: the connection check left the workspace filtered to its archived temporary source, so later agent requests remained hidden.
- Connection checks now select their recorded result while keeping all sources visible. A single active source filter displays its name. The regression inserts a subsequent request from another source and verifies that it appears without changing the selected check.
- Stored API evidence and visible UI evidence are separate checks. Validate the post-setup arrival flow as well as the connection check itself.

## 2026-09-25：独立审阅的启动与布局检查

- **经过**：第一次独立 Codex 审阅进程启动成功，但实际推理返回 `service_tier is not supported`，没有产生审阅结论。设置审阅 pane 时，按外层布局推断 resize 的作用范围，短暂把主控列调得过窄，随后恢复为左侧三分之一。
- **原因**：进程 ready 不代表首个模型请求已成功；嵌套 split 的 resize 操作作用于相邻分隔线，不能按整个窗口比例推断。一次 `--current` resize 返回了其他活动窗口的上下文且 `changed=false`，后续全部使用已核实的显式 pane ID。
- **防范**：必须读取首轮实际输出，不能把 idle/done 当作 review 通过；服务等级调整只作用于受控进程，不改全局配置。调整布局前读取 layout，操作后核验返回的 pane ID、changed 和几何位置，保留已有用户 pane。

## 2026-09-25：原生窗口启动与截图等待

- **经过**：早期把服务启动挂到窗口 View 的任务，直接启动程序或临时 app 时只有菜单栏窗口，主窗口未建立，截图等待超时。
- **原因**：应用启动依赖尚未呈现的窗口内容，窗口与运行时之间形成了启动次序问题；观察到的事实不足以归因于 SwiftUI Group 取消。
- **修复与防范**：由 AppDelegate 持有唯一 AppRuntime，在 applicationDidFinishLaunching 启动服务并监听休眠；主 scene 显式打开窗口。截图只选择可成为主窗口的内容视图，失败报告具体窗口状态，并有有限等待和完整 shutdown。

## 2026-09-25：Swift 工具链与 Release 体积

- **经过**：机器默认选择 Command Line Tools，SwiftLint 的 SourceKit 曾无法加载。初版 universal Release 包约 99 MiB，超过设计预算。
- **原因**：静态检查依赖完整 Xcode 工具链；打包同时携带双架构、符号及覆盖率 instrumentation，不能把体积直接归因于三个直接依赖。
- **修复与防范**：每条检查显式设置 DEVELOPER_DIR，不修改机器全局选择。Release 使用本机架构、Osize 和 stripping；Xcode app scheme 关闭 coverage，SwiftPM 测试显式启用。仅设置 CLANG_ENABLE_CODE_COVERAGE 不足以移除 Swift instrumentation，且 xcodebuild 的 -enableCodeCoverage 仅支持 testing，不可用于 build。检查最终 Mach-O sections 和实际启动日志，再测量 bundle 与压缩文件体积，不能只凭构建配置认定已关闭。

## 2026-09-25：Token 数值边界

- **经过**：最终代码复核发现 Double(Int.max) 在 64 位平台向 2^63 舍入，原来的比较会放行不可转换的数值；总量、分桶、来源和 UI 直接求和也可能溢出。
- **修复与防范**：上游 token 从保真数值文本精确转换为 Int；聚合使用 addingReportingOverflow，无法表示的值保持不可用，不饱和截断或伪造零。回归验证巨大、负数、小数、正常计数，以及持久化后逐层聚合和原始记录保留。

## 2026-09-25：JSON 数字在代理中被改写

- **经过**：独立 Pi 复核发现 JSONValue 把全部数字解码为 Double，9007199254740993 会变成 9007199254740992；请求重编码和指纹都受影响。探针也证实 Decimal 会截断足够长的数字。MCP SDK 的 Value 是第二个数值转换边界。
- **修复与防范**：JSON 值保留数字文本，字符串转义仍用 Foundation，增加严格语法、重复键和深度保护。MCP 协议仍交 SDK，工具参数与结果独立保真；指纹使用无浮点舍入的十进制规范化。新增真实 HTTP/MCP、审计原文、展示、分组、精确 token、非法 JSON 和 64 组 Foundation 对照回归。
- **验证教训**：回归初稿漏了 HTTP 必需的 model，收到符合契约的 422。先核对实际协议和类型；HTTP 显式 model 与 MCP 的连接默认模型分别验证，不能把 fixture 错误当作产品缺陷。

## 2026-09-25：原生品牌图片的资源加载

- **经过**：透明 PNG 与 ICNS 生成、构建均成功，但首张真实 App 截图的侧栏 logo 为空。
- **原因**：Xcode 将 PNG 的 1×/2× 资源合成 TIFF；SwiftUI 按资源名称加载未显示，而 AppKit 的 bundle image 查询正确返回两个分辨率。品牌接入规范已有同类原生项目经验，初次实现未落实到调用方式。
- **修复与防范**：共享 `FalconAssets` 使用 AppKit bundle image 查询，分别验证 Xcode 与 SwiftPM 的实际资源和窗口。图片尺寸、alpha 与编译成功都不能代替真实消费者检查。

## 2026-09-25：菜单栏图标尺寸未被约束

- **经过**：品牌接入后的窗口截图正常，但用户发现系统菜单栏显示了过大的彩色游隼头像。
- **原因**：原图的 `NSImage` 逻辑尺寸为 64×64 pt，且不是模板图片；`MenuBarExtra` 没有采用 SwiftUI 的尺寸与渲染修饰。此前的窗口截图没有覆盖菜单栏消费者。
- **修复与防范**：菜单栏使用原图副本，在 AppKit 层设为 18×18 pt 和模板图片。临时原生探针使用生产图片加载代码与打包资源，确认真实 `MenuBarExtra` 按钮为 34×22 pt、图像为 18×18 pt 且模板标志有效，并捕获自身控件检查显示；原始品牌图仍保持 64×64 pt 和彩色模式。后续品牌验证分别覆盖窗口、菜单栏与 Dock。


## 2026-09-25: Normalize image pixels before extracting a template

- The first menu-template exporter used `NSBitmapImageRep.colorAt` and per-pixel NSColor conversion on a generated PNG. AppKit repeatedly reported an unrecognized color-space model, producing excessive diagnostics and making the resulting mask unreliable. The raw image and production app were unchanged.
- Convert the decoded CGImage once into an explicit sRGB RGBA bitmap, then derive alpha directly from normalized bytes. Avoid per-pixel color-object conversion. Capture build output in a bounded log, inspect the actual alpha coverage, and review small light/dark specimens before adopting generated menu assets.

- During this task, the first Herdr Codex worker also inherited an unsupported service tier. Resuming that worker with `-c service_tier=default` made its first real model turn succeed. Keep the override local to the worker, and inspect the first completed tool action before treating an idle/ready process as functioning delegation.
- CoreSVG separately rejected compact arc commands in the Manifest Hermes SVG. The checked-in original stays unchanged; a 512 px transparent master from the existing Sharp/librsvg toolchain supplies the native downsizing step. Require a clean resource-generation log and inspect every bundled icon.

## 2026-09-26: Resolve coverage output before SDK verification

The release preparation assumed SwiftPM's conventional architecture-specific
coverage path. This checkout writes to `.build/out/Products/Debug/codecov`;
the copy failed while the separately launched SDK check continued and replaced
the coverage report. Re-run the complete suite and preserve its actual output.
Resolve the directory first and chain the copy and SDK invocation with success
checks so a missing archive cannot silently lose full-suite evidence.

The first universal build still contained only arm64: `ONLY_ACTIVE_ARCH=YES`
overrode the requested architecture list. Set it to `NO` while preserving the
explicit host-architecture default, rebuild, and require `lipo -verify_arch`
before packaging. Successful Xcode output alone does not prove universal output.

The local `lipo -verify_arch` rejected two architecture arguments with
"requires exactly one input file", even with the input path first. Its help
advertises multiple architectures, but separate arm64 and x86_64 checks both
passed. Use one architecture per invocation and test the exact packaging check
on the real output instead of assuming documented multi-value behavior.

## 2026-09-26: Installed signatures do not prove signing availability

The installed Gecko binary identified the requested Apple Development signer,
but Falcon signing failed with "no identity found". Scoped code-signing identity
discovery then reported zero matching identities. No ad-hoc fallback or Keychain
change was made. An installed signature proves who signed those bytes, not that
the certificate and private key are currently available. Installation docs were
corrected to identify the release as pending rather than already downloadable.

After the owner clarified that Xcode was signed in and authorized their free
personal signing route, `xcodebuild -allowProvisioningUpdates` with automatic
Apple Development signing and the known team succeeded. The same identity then
appeared locally. An empty identity list is a local-state observation, not proof
that Xcode account-managed provisioning cannot obtain a signing identity. Use
the authorized automatic-signing route before asking the owner to restore keys.

## 2026-09-26: Accessibility environment values in visual probes

The temporary status-light probe tried to override SwiftUI's read-only
`accessibilityReduceMotion` and `accessibilityReduceTransparency` environment
values. Compilation correctly rejected those overrides. The corrected probe
compares active and inactive scenes without changing machine accessibility
settings; reduced-effects branches remain code-reviewed rather than claimed as
runtime-tested. Check environment mutability before creating synthetic probes.

## 2026-09-30 — TypeSafe contract verification gaps

The existing SDK fixture always supplied question instructions and exercised only inference. That left local validation stricter than the official OpenAPI and SDK: optional/null instructions and partial Noul criteria were rejected, while model discovery was absent. The compatibility investigation compared the actual upstream schema and pinned SDK source instead of treating one successful fixture as full API parity. New regressions cover optional fields, model discovery, authentication and safe diagnostic headers. Future protocol changes must compare every public SDK resource and boundary shape, not only the application's common request.

The first coverage-preservation command assumed SwiftPM's traditional architecture-specific output path. This toolchain stores coverage in `.build/out/Products/Debug/codecov`; the copy failed before the SDK run and was corrected using the actual directory. Discover the generated coverage location before preservation rather than hardcoding a toolchain-specific path.

The synthetic one-time-key sheet capture intermittently ran before Sources had loaded, so the dark capture produced no sheet. Waiting for the isolated workspace refresh before presenting the synthetic key removes that preview-only race. Capture scripts must assert the new image exists; a preview process can exit after reporting a capture error without producing an image.

The independent review rejected the first light replay screenshot as evidence because it mixed a pre-response heading with final result probabilities. The capture path previously relied only on a fixed 500 ms delay. A bounded readiness check now requires the selected detail, visible input and hidden results before allowing replay capture. Model discovery also gains dedicated mixed-concurrency, in-flight credential rotation and shutdown cancellation regressions rather than inferring coverage from inference-only tests.

The menu-render probe initially assumed a PNG file in the packaged bundle and crashed on a forced unwrap; Xcode packages the scale variants as TIFF. The corrected probe uses the actual packaged resource, and the app's existing bundle-resource resolver remains unchanged. Inspect packaged resource names before writing verification helpers.

## 2026-10-20: Relay errors need one delivery contract

The first relay integration parsed malformed relay errors conservatively for MCP
and history but still forwarded their original body to HTTP clients. This could
report an uncertain outcome in one transport and a definite non-execution in
another. Independent review caught the mismatch. New HTTP/MCP regression tests
first failed, then the implementation normalized only invalid relay error
delivery while retaining the original bytes in local audit storage.

The same review found that existing replay labels claimed requests were sent to
Jev, although the App now only observes sending to the configured upstream,
which may be a relay that rejects authentication before contacting Jev. Labels
now describe that observed boundary without inventing evidence of the next hop.
Future transport additions must review both wire errors and presentation claims.

The initial MCP regression used an assumed tool name instead of the actual
`jev_decide` contract. It was corrected before accepting the red test evidence.
Protocol tests must fail for the intended behavioral gap, not fixture mistakes.

## 2026-10-20: Cancellation must own the whole operation

A relay refactor returned the response-reading promise from inside `try` without
awaiting it. The `finally` block therefore cleared the deadline before response
consumption finished. A hanging-body regression exposed this. The initial
investigation suspected the network mock too early and added unnecessary abort
races; those per-chunk listeners introduced another resource risk. Awaiting the
whole response operation and keeping one bounded cancellation path fixes the
cause. Trace promise ownership and `finally` ordering before replacing fixtures
or adding timeout machinery.

The index-snapshot gate initially terminated its process group only until the
leader exited. A grandchild ignoring SIGTERM could survive that exit and keep
test output pipes open. A real subprocess regression now verifies escalation
against the owned group even after leader exit. A closed parent process is not
proof that its children have been cleaned up.

## 2026-10-20: Validate cache and installed dependency identity

The first real index gate failed before tests because the host Bun cache used a
temporary mirror namespace while the isolated environment selected the default
registry. Dependency versions and integrity were correct, but cache identity
was not. Bootstrap now records an explicitly selected registry in repository-local
Git config for offline use only; neither global Bun configuration nor lockfile
tarball URLs are changed. The installed gate subsequently passed in 18.6 seconds.

Remote G2 then found two older transitive `sharp` resolutions despite a patched
top-level copy. A narrow `sharp@0.35.5` override removes the vulnerable resolutions
without suppressing the advisory. Bun initially reported no installed-package
changes, yet resolution from `cf` still found the old nested copy. A clean,
offline install into the task-owned dependency directory was required; resolution
from all three consumers now reports the patched version. Verify both the locked
graph and actual installed resolution rather than trusting an install summary.
Package metadata is not necessarily exported through Node's public subpaths;
inspect metadata adjacent to the resolved module instead of assuming otherwise.

## 2026-10-20: Local compiler success is not CI portability

The first macOS CI run could not type-check the CSV export's long inferred
array/map expression within the compiler limit, although local tests and the
Release build had succeeded. The export now gives its field array an explicit
type and separates formatting from construction, avoiding overloaded initializer
references without changing the CSV contract. A full-row regression checks
column order, missing values, resolved models and CRLF separators. Keep the
remote compiler result separate from local build evidence; do not loosen CI or
change export semantics to hide a type-inference limitation.

Once that expression compiled, the CI runner's Swift 6.3.3 crashed in IR
generation while converting an actor-isolated note-editing method reference
into a SwiftUI Binding setter. Local Swift 6.4 did not reproduce the crash.
The note and replay setters now use explicit closures, preserving their
main-actor calls without that conversion. Keep the native target in CI instead
of hiding compiler failures by testing only the core library.

The next CI run compiled successfully and exposed a pre-existing integration
test race: receiving the response body on the client does not mean the server
has persisted its subsequent write callback. The test now waits for the stored
delivery state with a finite bound before asserting both written status and its
timestamp. The production callback order stays unchanged: recording delivery
before the write finishes would manufacture evidence. Never replace a causal
synchronization requirement with an arbitrary sleep or retry the inference.

After all 95 native tests passed remotely, the SDK check selected the runner's
Python 3.9.6, below TypeSafe SDK's minimum of 3.10. Local uv already had a suitable
managed interpreter and hid that missing declaration. The shared SDK entrypoint
now explicitly selects the locally verified Python 3.12.14; a workflow-contract
regression rejects removing that pin. Pin tool interpreters at their entrypoint
instead of relying on a developer's cache or the runner's PATH.

## 2026-10-20: Zero discovered tests are not release evidence

A release probe used unittest discovery for the dotted `relay-*.test.py`
filenames and exited successfully with zero tests. That result was rejected;
the workflow's explicit per-file entrypoints ran the real helper checks instead.
Reuse the checked-in CI command and verify the executed test count, not just
the process exit status.

## 2026-10-20: Inspect partial deployment before retrying

The first production `cf deploy` uploaded the Worker and its two Secrets, then
returned HTTP 401 before applying the custom domain. A nonzero CLI exit did not
mean that no remote mutation occurred. After checking authentication and the
active deployment, `cf workers triggers deploy --prebuilt` completed only the
missing triggers; it did not rotate credentials or upload another version.

The new hostname then resolved through public DNS while the local resolver still
cached NXDOMAIN. Initial HTTPS and official SDK acceptance used the public DNS
answer with normal hostname and certificate verification, not disabled TLS or a
machine-wide DNS change. Record that override separately and verify ordinary
resolution after the negative cache expires. A local OAuth bootstrap is not
evidence that GitHub CD works: the dedicated CI API token remains required.

## 2026-10-20: Exercise the shared deployment command before publication

The first GitHub deployment (run 39373516093) received both environment Secrets
but failed before Cloudflare API access. The package built without a recorded
mode, while the pinned base-ci workflow deploys with `--mode production`.
Local bootstrap used a different command and therefore did not expose the
mismatch; successful Secret injection was not token-permission evidence.

A focused contract test and the actual credential-free prebuilt deployment
reproduced the failure. The shared package build now records production mode,
and the existing CI HTTP check first runs the same prebuilt deployment command
with `--dry-run`. Validate build/deploy compatibility through the real shared
workflow contract, not merely a successful bundle or a different local command.

## 2026-10-28: Check the Worker gate runtime before committing

A native-only commit hit the Worker index hook with Bun 1.4.4 on PATH, rather
than the project's pinned 1.4.3, and the configured offline cache lacked the
required packages. The hook correctly blocked the commit. An isolated, verified
Bun 1.4.3 and a temporary allowed mirror populated an isolated cache; the
unchanged hook then passed. Check the pinned runtime and offline cache before
committing, and do not bypass the Worker gate for native-only changes.

## 2026-10-29: Separate inference evidence from wrapper exit status

A Raven live test received HTTP 200 and a complete decision response, but its
zsh wrapper assigned to the read-only `status` variable and exited nonzero
after the request. The model was not called again. Avoid shell special variable
names, and inspect the HTTP result before deciding whether a failed wrapper
means an inference needs attention; an uncertain wrapper exit is not a reason
to repeat a potentially billable request.
