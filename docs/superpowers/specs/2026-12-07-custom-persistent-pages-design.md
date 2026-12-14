# DSH 下方固定浏览器页面设计

## Goal

在左侧 DSH 菜单项下增加可持久化的自定义浏览器页面入口。用户可以保存 URL、页面名称和出站方式；点击图标在 Manager 主内容区打开页面，右键可编辑或删除。

## Scope

- 新增独立的固定页面记录，不修改现有 Profile JSON 结构。
- 固定页面使用自己的 UUID 作为 WebKit 持久化标识；复用出站配置与数据锁，不启动 Runner。
- 固定页面默认使用 `persistent` 模式，删除页面记录时不清理 WebKit 数据。旧 Runner 与 Manager 的 WebKit 数据目录按 App 标识隔离；不从旧 Runner 自动迁移登录态。
- 支持现有三类出站：直连、独立代理、订阅节点。
- 图标复用现有 `FaviconService` 的缓存与异步获取；记录只保存 URL 和名称，不把二进制图片写入 JSON。

## Data model

新增 `CustomBrowserPage`（`SafarierCore`）：

- `id: UUID`
- `name: String`
- `url: URL`
- `proxyID: UUID?`
- `subscriptionID: UUID?`
- `nodeName: String?`
- `createdAt: Date`

校验规则复用 Profile 的 URL scheme 和出站互斥规则：只能 `http/https`；独立代理与订阅节点不能同时存在；订阅节点必须有订阅 ID 和节点名。

新增 `CustomBrowserPageRepository`，文件为当前 `SafarierWorkspace.root/custom-pages.json`，使用现有 `JSONDocumentStore` / `RecordRepository` 的锁定读写模式。

## Manager integration

- `ManagerModel` 加载、刷新、保存、更新、删除固定页面。
- 固定页面有独立的选择状态和编辑 Sheet；加载时用临时 Profile 配置 WebKit：
  - ID 使用固定页面 ID；
  - 名称、URL、代理字段从固定页面映射；
  - 其它浏览器能力使用默认值；
  - 不写入现有 `profiles.json`。
- Manager 惰性创建每个固定页的 `WKWebView`，切换侧栏时保留已打开页面；修改网址或出站时重新加载，删除或退出时释放。
- 缺失的代理或节点通过 Manager 提示；代理内核启动和网页加载的错误在主内容区显示。

## UI

- `ManagerActivityBar` 保留现有 DSH 项目；在 DSH 项目下方增加固定页面图标列表和 `+` 添加按钮。
- 页面图标使用 `FaviconImageView`，无图标时显示 globe fallback；显示名称使用 tooltip。
- 点击页面图标：高亮对应入口，在 Manager 主内容区显示页面。
- 点击 `+`：打开固定页面编辑表单，填写名称、URL、出站方式和节点。
- 右键页面图标：编辑、删除。删除只删除 `custom-pages.json` 记录，不调用 Profile 数据清理。
- 编辑 URL 后触发 favicon 重新获取；旧图标缓存保留，不额外做缓存清理。

## Non-goals

- 不把固定页面合并到普通环境列表。
- 不增加多标签页编排、页面排序、拖拽、图标上传或图标自定义。
- 不修改现有浏览器环境、订阅、凭据、Cookie 或 WebKit 数据。
- 不做全量回归；只运行模型/仓储定向测试、相关 App 编译和必要的固定页面启动逻辑验证。

## Files

预计新增/修改：

- `Sources/SafarierCore/CustomBrowserPage.swift`
- `Sources/SafarierCore/RecordRepository.swift` 或同层仓储扩展
- `Sources/SafarierCore/SafarierWorkspace.swift`
- `Sources/Safarier/ManagerGUI/ManagerModel.swift`
- `Sources/Safarier/ManagerGUI/ManagerCustomPageView.swift`
- `Sources/Safarier/ManagerGUI/SafarierAppView.swift`
- `Sources/Safarier/ManagerGUI/CustomBrowserPageEditorView.swift`
- `Tests/SafarierCoreTests/CustomBrowserPageTests.swift`
- `Tests/SafarierAppTests/ManagerModelCustomBrowserPageTests.swift`（如现有测试 seam 足够）
