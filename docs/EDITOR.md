# Editor guide / 编辑器使用说明

## Large files and long lines / 大文件和超长行

Local text files of at least 16 MiB or with a line of at least 256 KiB open in a separate paged window. Use the line field (starting at 1), the byte slider or the page controls. At a page edge, scroll vertically through ordinary text or horizontally through long lines. A page is normally 64 KiB and a long-line slice is 4 KiB. The editor adjusts page edges for UTF-8 characters and CRLF. The first distant line jump scans the intervening bytes and keeps sparse line checkpoints.

Edits stay in memory until explicit save. Page changes reset undo. Save writes the complete result to a replacement file and checks for changes on disk. Keep the original file available. Automatic saving, recovery, project-wide navigation, language services and normal tab restoration apply to the regular editor. **File → Open as Hex** shows read-only bytes with an offset field starting at 0.

本地文本文件达到 16 MiB 或单行达到 256 KiB 时，使用独立分页窗口。输入行号从 1 开始定位，滑块按字节定位。也可用翻页按钮，或在页边缘继续滚动。普通页为 64 KiB，超长行按 4 KiB 切片横向阅读。首次按行远距离跳转会扫描途经的字节并记录稀疏索引。

分页编辑支持 UTF-8，切页会清空当前页撤销记录，改动仍保留在内存。请保留原文件并手动保存。保存时检查外部变更并写出完整替换文件。自动保存、崩溃恢复、项目导航、语言服务和普通标签页恢复适用于常规编辑器。「文件 → 以十六进制打开」可按从 0 开始的偏移查看原始字节，只读。

## Markdown

Open split preview. Use fenced code marked `mermaid` for diagrams, `$x^2$` for inline math and `$$x^2$$` for display math. Both renderers are bundled. The Markdown preview limit remains 2 MiB. Double-click a plain-text leaf, edit and press Return or click away. Escape cancels. Changes use the source editor’s undo history. For repeated text within the same block, mixed formatting or structural changes, edit the source directly. Linvell declines ambiguous or stale replacements.

打开分栏预览。使用标注为 `mermaid` 的围栏代码块绘图，用 `$x^2$` 和 `$$x^2$$` 显示行内和独立公式。渲染库随应用提供，Markdown 预览上限仍为 2 MiB。双击纯文本部分进行编辑，回车或移开焦点提交，Esc 取消，撤销使用源码编辑器的历史。遇到同一区块内的重复文本、混合格式或结构调整，请修改源码。无法唯一定位或源码已变动时，编辑器会拒绝回写。

## Navigation and appearance / 导航与外观

Use View to toggle a bookmark, go to the next mark, or reopen a bookmarked file. Marks remember paths and line numbers on this Mac and are grouped by SSH host. Click a sticky heading to return to its line. The minimap shows literal find matches, local Git changes against HEAD and language diagnostics when available. The editor shows inlay labels at line ends when the language server provides them.

**Control-Shift-Command-F** toggles focus mode. New installations start with Linvell Crystal unless a synced theme is available. In Settings, Appearance controls the editor background and theme. Editor controls sticky headings, bracket colors, inline hints and fonts. Images stay local. Reduce Transparency hides the background and Reduce Motion disables animated line jumps.

在视图菜单中添加或移除书签、跳到下一处或打开书签列表。书签按本地或 SSH 主机分别保存在 Mac 上，记录路径和行号。点击吸附标题返回对应行。小地图标记字面查找结果、本地相对 HEAD 的 Git 变更和语言诊断。支持行内提示的语言服务会在行尾显示提示。

按 **⌃⇧⌘F** 切换专注模式。首次安装默认使用 Linvell Crystal，已有的云端主题会优先恢复。「设置 → 外观」调整主题、背景图片、模糊和透明度。「设置 → 编辑器」调整标题吸附、括号着色、行内提示和字体。背景图仅在本机读取。系统开启降低透明度时隐藏背景图，开启减弱动态效果时关闭跳行动画。

## Terminals, Python and run configurations / 终端、Python 和运行配置

Create a terminal with **+** and split a tab into two panes with the split button. The trash button closes one session. Hiding the panel keeps sessions alive. The current Python script preset checks for `.venv`, `venv`, `.conda`, `env` and the project root, using `pyvenv.cfg` or `conda-meta` and a Python executable. Check the suggested command before running. For trusted projects, enable project Python for new terminals in Editor settings. This adjusts PATH and the environment prefix without sourcing activation scripts. For other Conda environments supply an absolute interpreter path or a `conda run` command.

Press **⇧⌘B**, then use the sliders button to save a command, arguments, directory and environment variables. Profiles are scoped to the project path and SSH host in local preferences. Values are visible in plain text. Keep credentials out of profiles. Commands with additional environment variables run under /bin/sh.

用 **+** 添加终端标签，分屏按钮将一个标签拆成两个窗格，垃圾桶按钮关闭一个会话。隐藏面板保留会话。「当前脚本」会在项目内的 `.venv`、`venv`、`.conda`、`env` 和项目根目录查找带 `pyvenv.cfg` 或 `conda-meta` 的 Python 环境。请在运行前核对命令。对可信项目，可在编辑器设置中开启新终端使用项目 Python。它设置 PATH 和环境前缀，不执行激活脚本。其他 Conda 环境可指定解释器绝对路径或使用 `conda run`。

按 **⇧⌘B** 后点击滑杆按钮，保存命令、参数、工作目录和环境变量。运行配置按项目路径和 SSH 主机分开，以明文保存在本机偏好设置中，请勿保存凭据。附加环境变量的命令通过 /bin/sh 执行。

## HTTP

Separate requests with `###`. Place the cursor in a request and choose **View → Send HTTP Request**. Check the method and URL before confirming. Requests originate on this Mac even for SSH files. The read-only response window shows up to 4 MiB and does not automatically follow redirects. Closing the response cancels an active request.

用 `###` 分隔多个请求，将光标放在目标请求内，从视图菜单选择「发送 HTTP 请求」。确认方法与地址后再发送。即使编辑远程文件，也从本机发出请求。响应窗口只读，最多展示 4 MiB，不自动跟随重定向。关闭窗口取消当前请求。

```http
GET http://127.0.0.1:8080/health
Accept: application/json
###
POST http://127.0.0.1:8080/example
Content-Type: application/json

{"message":"hello"}
```

## Reviewing and editing / 审阅和编辑

Choose **Source Control → Side by Side**. Auto uses split review when space permits. Up and down arrows cycle through blocks, left and right switch files. Check blocks in the center and use Stage Checked or Unstage Checked. The double arrow restores one local modification from the index after confirmation. It is unavailable for conflicts, renames, mode changes and CRLF patches. Save open edits first.

Press ⌘F to search without case sensitivity (up to 50,000 matches), Return or Shift-Return to navigate, and Escape to close. ⌥⌘F opens native replace. Toggle **View → Document Outline** to jump between scopes. **Edit → Format Document** checks available local tools by extension (Ruff before Black for Python), falling back to language services for remote files and missing tools. Formatting can be undone.

在「源代码管理」选择「并排视图」，或用「自动」在宽度足够时并排显示。上下箭头切换改动，左右箭头切换文件。勾选中间方框可批量暂存或取消暂存。双箭头在确认后用暂存区内容还原一处本地修改。请先保存编辑。冲突、重命名、文件模式变化和 CRLF 补丁不提供此操作。

⌘F 忽略大小写查找，最多列出 5 万项。回车和 Shift 回车切换匹配，Esc 关闭，⌥⌘F 打开原生替换。「视图 → 文档大纲」可在区段间跳转。「编辑 → 格式化文档」按扩展名调用本机工具，Python 优先用 Ruff，其次用 Black。远程文件或缺少对应工具时沿用语言服务。格式化可撤销。

## Quick navigation and tabs

Press ⌘P. Type a filename or file:line, : for a line, > for commands, @ for text-based symbols, # for project text, ^ for open tabs, ~ for SSH hosts, ! for Agent sessions, or % to find and copy a Git branch name. Type ? for help. Agent search uses the current provider’s loaded list and can open the Agents sidebar with your query.

Right-click a tab to pin it or wrap tabs across up to three rows. Close Other Tabs keeps pinned documents. The chevron beside the tabs opens tab search.

In Settings → Appearance, hover over a theme to preview it and click to apply. Import from VS Code accepts settings.json, keybindings.json and JSON themes with editor.background. Review changes before importing. Only supported editor settings, palette colors and unconditional single-key combinations with Command or Control are mapped. Conflicting shortcuts, extensions, scripts and commands are skipped.

## History and workspace trust

Open a file and choose View → Local History. Select a version to compare it with the editor, restore text as an undoable edit or save a copy. Auto-save still applies. Snapshots cover saves, detected external edits to open documents and tracked Git discards. Untracked files go to Trash. The app keeps up to 30 snapshots or 64 MiB per path and host in ~/Library/Application Support/Linvell/History on this Mac, including SSH content. Individual snapshots are limited to 32 MiB and remote reads use the SSH file limit.

View → Workspace Trust controls project tasks, Agent launches, automatic plugin loading, language services and scheduled fetches by folder and host. Restricted mode does not isolate the terminal or stop already running processes. In a trusted project, click a missing-server message in the status bar to open Project Settings. Python and JavaScript/TypeScript support managed installation. Other languages use an installed SDK or a custom server.

## 快速导航与标签页

按 ⌘P 输入文件名或 文件名:行号。用 : 跳行、> 查命令、@ 查文本符号、# 搜项目全文、^ 查标签页、~ 查 SSH 主机、! 查智能体会话、% 查找并复制 Git 分支名。输入 ? 查看帮助。会话搜索使用当前智能体已加载的列表，也可带着关键词打开智能体侧栏。

右键点击标签页可固定或开启换行，最多显示三行。「关闭其他标签页」会保留固定的文件。点击标签栏旁的下拉箭头可搜索已打开文件。

在「设置 → 外观」悬停预览主题，点击应用。「从 VS Code 导入」支持 settings.json、keybindings.json 和含 editor.background 的 JSON 主题。确认前可查看待导入项目。仅映射支持的编辑器选项、主题配色及包含 Command 或 Control 的无条件单次组合键。冲突快捷键、扩展、脚本和可执行命令会跳过。

## 历史与工作区信任

打开文件，选择「视图 → 本地历史」。选中版本可与编辑器内容并排比较、另存副本，或还原为可撤销的编辑。自动保存仍然有效。快照涵盖保存前的版本、检测到的已打开文件外部修改，以及丢弃已跟踪 Git 修改前的内容。未跟踪文件移到废纸篓。每台主机的每个路径最多保留 30 份、合计 64 MiB，包含 SSH 文件内容，存放在本机 ~/Library/Application Support/Linvell/History。单份上限 32 MiB，远程读取另受 SSH 文件大小限制。

「视图 → 工作区信任」按文件夹和主机管理项目任务、智能体启动、插件自动加载、语言服务及定时抓取。受限模式不隔离终端，也不会终止已运行的进程。信任项目后，点击状态栏的服务缺失提示可打开项目设置。Python 和 JavaScript/TypeScript 支持托管安装，其他语言可指定已安装的 SDK 或自定义服务。
