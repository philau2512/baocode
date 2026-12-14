# 扩展（VS Code 插件）

BaoCode **不运行 VS Code 插件的代码**。Node 扩展宿主曾经接入过，后来因为它让
工作台变重、变卡，在 `a572d6a`（2026-10-10）里整体移除了。现在扩展用来装
**颜色主题、文件图标主题，以及语言声明**（`contributes.languages` 的文件关联和
`contributes.grammars` 的 TextMate 语法，由编辑器自己高亮，不运行插件代码）；
语言功能走原生 LSP 客户端，调试走原生 DAP 客户端（已注册 Python 和 LLDB，见下）。

## 现在的扩展

- 从 Open VSX 或拖入 `.vsix` 安装到 `<data>/extensions/`，用 VS Code 的布局
  （`publisher.name-version/` 加 `extensions.json`）。不支持开发文件夹。
- 读取 manifest 的 `contributes.themes`、`iconThemes`、`colors`、`icons` 并应用到
  工作台（`lib/extensions/theme_extensions.dart`，主题本身在 `lib/theme/`）；
  `contributes.languages`、`grammars` 由 `lib/extensions/languages/extension_languages.dart`
  读入编辑器的 TextMate 高亮（`TextMateSyntax.extensionContributions`），
  文件关联、别名和语法都生效，插件代码不运行。
- 能力判定（`lib/extensions/capabilities/capability_analysis.dart`）：主题或语言声明
  （languages/grammars）都算“用到”的贡献。只有这些的算“支持”；有这些、也有代码
  或其他贡献点的算“部分支持”；都没有的算“不支持”，不能安装。`snippets` 暂未接入。
- 扩展视图分两个页签：“主题”和“语言服务器”。搜索只查 Open VSX 的 “Themes”
  分类（颜色主题和文件图标主题）；语言声明类扩展用 `.vsix` 拖入安装，装不装得
  由上面的能力判定决定。
- 详情页的“兼容性”下方会列出目录里服务于该扩展语言的**语言服务器**：已装的标
  “已安装”，可装的给 **Install**（mason），都没有时说明高亮生效、代码不运行
  （`lib/extensions/ui/server_suggestions.dart`，由
  `lib/ide/workbench/parts/extensions.dart` 接到目录）。这样装完语法扩展后能直接
  知道还差哪个服务器才会真正分析——扩展本身永远不跑代码。

| 目录（`lib/extensions/`） | 内容 |
| --- | --- |
| `theme_extensions.dart` | 安装、列出、应用主题扩展；安装/卸载/启停后也同步语言贡献 |
| `languages/` | 读 `contributes.languages`/`grammars` 给编辑器的 TextMate 高亮 |
| `gallery/` | Open VSX 客户端、安装/卸载后端 |
| `vsix/` | 读 `.vsix`、manifest、引擎版本、目标平台 |
| `capabilities/` | 能力判定 |
| `ui/` | 扩展视图、详情页、`.vsix` 拖入 |

测试在 `test/extensions/` 下，目录结构同上。

## 依赖插件的功能怎么办

用户要某个插件，实际要的往往是它提供的某项能力。做法是**原生补上这项能力**，
不把插件带进来。

- **语言功能**：用 LSP。服务器清单来自 `assets/lsp/languages.json`（取自 Helix）
  和 `assets/lsp/mason-registry.json`，可以用语言包或 `<data>/User/lsp.json`
  覆盖，见 `lib/ide/lsp/packs/README.md`。JDT LS（Java）由 BaoCode 自己传
  `-data <data>/jdtls-workspaces/<目录名>-<哈希>`：mason 的启动器默认用
  `%TEMP%\jdtls-<目录名>`，同名的两个工程会共用一份索引、报出对方的错
  （`lib/ide/lsp/jdt_language_tools.dart` 的 `jdtDataArguments`）。卸载服务器前会先
  停掉正在运行的进程并等它退出（`LspManager.stop`，界面经
  `IdeExtensionsView.beforeUninstall` 调用）：Windows 上进程占用的文件删不掉，
  否则卸载会报 `OS Error 32`。
- **调试**：DAP 客户端和调试视图在 `lib/debug/`，由 `lib/ide/ide_debug_host.dart`
  接到工作台。BaoCode 自己注册适配器（`DebugTypeRegistry.setExtensions`），已有两个：
  `python`（`python -m debugpy.adapter`，需 `pip install debugpy`）和 `lldb`
  （`lldb-dap`，随 LLVM 提供），都在 stdio 上跑 DAP，见
  `lib/debug/native/native_debug_adapters.dart`。启动配置里可以用 `"adapter"` /
  `"adapterArgs"` 指定别的 stdio 适配器。

### 例：`ms-python.python`（2026-10-11）

有用户要求支持 `ms-python.python`。结论是不内置，原因如下：

- 它全是 JS 代码，没有扩展宿主就不会执行。
- 它的补全、跳转、类型检查来自 Pylance。Pylance 的许可只允许在微软的 VS Code
  里使用，Open VSX 上也没有。它还依赖 `ms-python.debugpy` 和
  `ms-python.vscode-python-envs`。

Python 能力的现状和缺口：

| 能力 | 现状 | 原生方案 |
| --- | --- | --- |
| 补全、跳转、类型检查 | 有。默认服务器是 `ty`、`ruff`、`jedi`、`pylsp`、`zuban`；mason 里有 `pyright`、`basedpyright` | 可以考虑把 `basedpyright` 设为默认，最接近 Pylance |
| 断点调试 | 有（`python` 类型，debugpy） | 需要 `pip install debugpy`；venv 里的解释器用启动配置的 `"python"` 指定 |
| 选解释器、venv/conda | 没有 | 扫描 `.venv`、conda、PATH，选中的解释器同时交给 LSP 和调试器 |
| 测试面板（pytest）、Jupyter | 没有 | 工作量大，暂不做 |
