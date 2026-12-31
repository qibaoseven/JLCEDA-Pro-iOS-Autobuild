# SwiftEDA（JLCEDA Pro iOS 原生重构）

> 纯 Swift（SwiftUI + CoreGraphics + PencilKit）的 iPad/iPhone PCB 设计工具，目标是做 JLCEDA 专业版的 iOS 原生替代。
>
> **CI**：每次 push 由 GitHub Actions（`macos-latest`）编译**未签名** `.app`，套上 `Payload/` 目录压成 `SwiftEDA-unsigned.ipa`（注意大写 P，iOS 安装器要求），并把完整构建日志与产物推到独立分支 **`builds/ios`**（Actions 日志需要登录才能看，分支产物用 git 就能取）。
>
> ```bash
> git fetch origin builds/ios
> git show origin/builds/ios:BUILD.md        # 构建状态 + 文件清单
> git show origin/builds/ios:errors.txt      # 编译错误摘录
> git show origin/builds/ios:build.log       # 完整 xcodebuild 日志
> git show origin/builds/ios:SwiftEDA-unsigned.ipa > SwiftEDA-unsigned.ipa
> ```

## 0.5.0 更新（补齐全部仍标 🚧/❌ 项：完整版）

- **丝印文字（BoardText）**：`Design.texts` 持久化；画布渲染（支持旋转/字高/底丝印），检查器输入即放置到光标/板中心，支持顶层/底层（按当前层自动选）；AI `add_text`。
- **尺寸标注持久化（DimensionAnnotation）**：`Design.dimensions`；测量工具量距后自动写入工程（标注线 + 箭头 + 数值），画布随工程渲染；AI `add_dimension`。
- **多边形板框可视化编辑**：检查器/右键「编辑板框顶点」；拖拽顶点改形、点边线插入顶点（网格吸附、可撤销），圆角矩形首次编辑自动转多边形；AI `board_outline`（get/set/reset_rect/move_vertex/add_vertex/delete_vertex）。
- **高亮同网络**：选中焊盘/走线/过孔/器件后一键高亮（或右键菜单），渲染层叠加半透明青色光晕；AI `highlight_net`。
- **走线遇阻挡自动打孔换层**：`DesignRules.autoViaEnabled`（默认开），交互布线在顶层/底层遇到异网冲突时自动拆回并调用 `AutoViaRouter`（短线→过孔→另一层→过孔→短线）；规则面板与 AI `set_auto_via` 可开关。
- **网络类自动线宽**：走线预览与落线按网络类 `trackWidth` 自动切换线宽（未匹配则用当前线宽）。
- **盲埋孔（Via span）**：`Via.spanStart/spanEnd`（Codable 兼容旧档）、`hasCustomSpan/spans(_:)/spanLabel`；DRC 校验层跨合法性（`viaSpan`）；AI `add_blind_via`；检查器过孔信息显示层跨。
- **自定义 DRC / ERC 规则编辑器**：`DRCRule`（8 种检查 + 网络通配符 + 启用开关 + 预设）、`ERCRuleSet` 开关；新「自定义 DRC / ERC」面板可视化增删改，DRC/ERC 引擎按规则执行；AI `list_drc_rules / add_drc_rule / update_drc_rule / set_erc_rules`。
- **层叠逐层编辑器**：新「层叠编辑器」面板可逐层改铜厚/介质厚/εr，实时显示总厚与 50Ω 微带线宽；AI `set_stackup`。
- **用户封装库 + 封装编辑器**：`FootprintLibrary.userTemplates/allIncludingUser/registerUser/removeUser`、`FootprintJSON` 编解码；新「用户封装库」面板可表单新建（id/名称/位号前缀/本体/任意焊盘列表/插件孔）、删除、JSON 导入导出，持久化到 `Documents/Footprints.json`；AI `register_footprint / delete_footprint / import_footprints_json / export_footprints_json`；`list_footprints` 含用户库。
- **版本历史（VersionStore）**：每次保存自动快照到 `Documents/Versions`（保留 30 天 / 最多 80 份），「版本历史」面板可立即快照、列出（时间/器件/走线/大小）、一键还原（入撤销栈）或删除；AI `version`（snapshot/list/restore/clean）。
- **拼板（PanelEngine）**：N×M 阵列、位号 `_行列` 后缀、V-Cut 分板线、邮票孔；新「拼板」面板一键生成（可撤销）；AI `panelize`。
- **一键自动流程（AutoFlowEngine）**：网络类预设 → 差分对自动识别登记 → OpenRouting 自动布线 → 蛇形等长 → DRC/DFM 统计；检查器按钮 + AI `auto_flow`。
- **新增制造 / 导入 / 导出格式**（ExportSheet 全部入口 + AI 工具）：
  - STEP（ISO-10303-21，板+器件盒体实体）`export_step`；
  - IPC-2581 XML `export_ipc2581`；
  - ODB++ 目录（misc/info、matrix/matrix、steps/pcb/*、layers/*/features、drill、netlist）`export_odb`；
  - 钻孔表 markdown/csv/tsv/html/json `export_drill_table`；
  - 装配图 SVG（顶/底双视图，位号+轮廓+焊盘）`export_assembly_svg`；
  - Gerber RS-274X 导入（默认按板高翻转 y，可编辑为走线/焊盘/区域）`import_gerber`；
  - Altium ASCII PCB 导入（`AltiumImporter.parse`）、`.eprj3` 文件夹 / `.eprj2` 数据库工程导入（`EasyEDAProImporter.parseProjectDirectory / parseSQLiteProject`，SQLite 为文本块启发式）、OBJ 3D 解析（`OBJMesh.parse`）。
- **层次化原理图**：`Hierarchy/SheetDoc/SheetPort/SheetInstance` + `HierarchyEngine.flatten`，子图端口按父图同坐标/同导线网络标签改名并合网，生成全局引脚表与 `HierNet`（AI/UI 可扩展）。
- **推挤增强**：默认推挤轮数 4→12，间距按网络类规则；DRC 全面改用 `ExtendedDRC.clearance`。
- **AI 工具 48 → 70 个**，系统提示词同步 0.5 能力；核心库 `swift test` **70 tests, 0 failures**（新增 `Features05Tests` 15 项）。
- **仍未做到（诚实）**：见 [`docs/JLCEDA-PRO-PARITY.md`](docs/JLCEDA-PRO-PARITY.md) 的 0.5.0 说明：STEP/ODB++ 为几何/最小特征集近似、`.eprj2` 为文本块启发式、Altium 仅 ASCII、盲埋孔仅在 DRC/检查器/AI 建模（交互打孔默认通孔换层）、层次化原理图仅引擎层（暂无图形化多页编辑器）、封装编辑器为参数化表单（暂不支持从 PCB 抓焊盘反建封装）。

## 0.4.0 更新（补齐 0.3.x 中所有「简化」项：铺铜/层叠/网络类/DFM/等长/原理图连线/导入完善）

- **铺铜完整化**：`CopperPour` 新增 `cutouts`（挖空多边形，曲线轮廓首环为外边界、其余环为孔）、`thermalRelief`（同网络插件焊盘生成十字辐条热焊盘，保留 annular gap）、`islandRemoval`（并查集把无同网络锚点的孤岛铺铜整块移除；默认开启）；默认 Codable 兼容旧工程。
- **层叠 + 特征阻抗**：`Stackup/StackupLayer`（铜厚/介质厚/εr；2/4/6 层默认 1.6mm FR-4，`DesignRules.stackup` 持久化）；`ImpedanceEngine` 微带/带状线阻抗与「目标阻抗→线宽」反算；板级工具显示总厚/外层介质/50Ω 外层微带与内层带状线宽，AI 可用 `get_stackup` / `calc_impedance`。
- **网络类 NetClass**：名称 + 通配符 patterns + 线宽/间距（最长通配符优先），内置 电源/差分/时钟 预设；`DesignRules.netClass(for:)/trackWidth(for:)/clearance(for:)`；检查器显示，AI 用 `set_net_class` 增删改或 `action=presets`。
- **DFM 可制造性检查**：`DFMEngine.check` 检焊环 <0.08mm、孔径过小、焊盘小于钻孔、孔壁间距 <0.5mm、孔到板边 <0.3mm、器件/焊盘越界；`DFMSheet`（点按定位到画布）+ 板级工具按钮 + AI `dfm_check`。
- **蛇形等长接入 UI / AI**：`LengthMatchEngine.tune/tuneAll/skewReport`，选中器件附加卡 / 多选卡 / 板级工具「蛇形等长」按钮自动绕长较短网络（容差 0.1mm）；AI `tune_length_match`。
- **原理图自动连线**：`SchematicEngine.generated(from:)` 按焊盘 netID 把同网络引脚自动串成导线并加中点网络标签（GND/$ 网络不加标签）。
- **任意角度旋转 / 翻面到底层**：选中器件附加卡带 0–360° 角度滑块，顺时针/逆时针精确旋转焊盘坐标；「翻转到另一面」沿中心竖直镜像焊盘并切换 `isBottomSide`；AI `rotate_component`（任意 degrees）/ `flip_component`。
- **备份手动还原 UI**：设置页列出最近 20 份备份，编辑器内打开时可一键「还原」到当前工程（先压入撤销栈可再撤销）或删除。
- **导入补齐**：立创EDA Pro 支持 ARC/CARC 按角度离散（板框圆弧计入轮廓）、POUR/FILL→CopperPour（多环挖空、热焊盘、keepIsland→孤岛移除、网格填充）、REGION→KeepoutZone（prohibitType 映射）；标准版支持 ARC（SVG 弧离散）、COPPERAREA→铺铜、SOLIDREGION（实心→铺铜 / cutout,npth→禁布区 / 10-11 层→板框机械孔）、HOLE→机械过孔。导入报告含 pours/keepouts 计数。
- **AI 工具 42 → 48 个**：新增 `flip_component`、`dfm_check`、`get_stackup`、`calc_impedance`、`set_net_class`、`tune_length_match`。
- 核心库 `swift test` **55 tests, 0 failures**（新增 `Features04Tests` 8 项：阻抗互算往返、默认层叠总厚、网络类匹配与持久化、DFM 检出、铺铜挖空+热焊盘、孤岛移除、原理图自动连线、蛇形等长）。
- **仍未做（诚实）**：见 [`docs/JLCEDA-PRO-PARITY.md`](docs/JLCEDA-PRO-PARITY.md) 中保留的 🚧/❌（多板拼板、Altium/IPC-2581/ODB++、`.eprj2/.eprj3`、层次化原理图、真实 3D 模型、封装编辑器、盲埋孔、走线中自动打孔、Push&Shove 完整版、高亮同网络、自定义 DRC 规则编辑器、逐层介质厚度图形编辑器、丝印文字编辑、尺寸标注持久化、装配图、Gerber 编辑、钻孔表自定义格式等）。

## 0.3.1 更新（OpenRouting 引擎 · 立创EDA 专业版 / 标准版导入）

- **OpenRouting 引擎（Swift 版）**：新增 `OpenRoutingEngine` —— 多轮「布线 → 拆线（rip-up）→ 重布」的板级自动布线器：网格 A* + 过孔换层，首轮后对未布通连接找出挡路走线并拆掉其所属连接、下一轮重新布通，最多 `maxPasses` 轮（默认 3）。「一键自动布线」与 AI 工具 `auto_route`（新增 `passes` 参数）均已切到该引擎，检查器实时显示「第 N 轮 · 已布通 xx% · 还剩 n 条 · 拆线重布」。
- **与 OpenRouting（FreeRouting CLI）同协议**：进度事件 `OpenRoutingProgressEvent` 与 OpenRouting `--progress` 的 NDJSON 字段一致（`event/stage/pass/total/unrouted/percent/elapsed_seconds/message`，可 `parse` 外部 CLI 日志）；任务通过 Specctra **DSN 导出 / SES 导入**互换（0.3.0 已有）。说明：App 内跑的是纯 Swift 引擎，并非把 Qt 版 FreeRouting 二进制塞进 iOS。
- **导入立创EDA 专业版**（`.epro` / `.epro2`，ZIP + `.epru` 日志文档）：解析 PCB 文档与被引用封装，导入器件/焊盘/走线/过孔/板框/网络；支持底层贴片焊盘（`Pad.isBottomSide`，`sits(on:)` 按层判定）；用「层压表 LAYER_PHYS」判断真实铜层数，>6 层合并显示；内嵌纯 Swift ZIP + 查表式 DEFLATE 解压（无第三方依赖）。实测官方样例【泰山派1F】金手指核心板：347 器件 / 1963 焊盘 / 12731 段走线 / 1078 过孔 / 400 网络 / 8 层→6 层 / 板框 69.6×30.0 mm。
- **导入立创EDA 标准版**（`.json` 工程或单板文档）：`LIB~…#@$PAD~…#@$TRACK~…` 封装、`TRACK/VIA/COPPERAREA/ARC…`、`~` 分隔图元全解析，旋转按 LIB 原点施加；1 单位 = 10 mil = 0.254 mm。
- 首页「导入工程」自动识别 **KiCad `.kicad_pcb` / 立创EDA Pro `.epro` `.epro2` / 立创EDA 标准版 `.json`**。
- **限制（诚实）**：铺铜 `POUR/FILL/REGION`（Pro）、`COPPERAREA/SOLIDREGION/ARC`（标准版）暂未导入（跳过并计数）；Pro 铜箔圆弧按弦近似；8 层板合并到 6 层且多余内层并入相邻层；ZIP 只支持 store/deflate，不支持加密与 zip64；`.eprj2`（SQLite 离线工程）与 `.eprj3`（文件夹）未支持。
- 核心库 `swift test` **47 tests, 0 failures**。

## 0.3.0 更新（原理图/ERC · 覆铜与多层 · 多选编辑 · Gerber 预览/3D/KiCad · AI 流式+截图 · 自动布线）

- **原理图编辑器 + ERC + 同步**（顶栏「原理图」）：点引脚 → 点另一个引脚连导线、拖符号（2.54mm 吸附）、放置符号模板、放网络标签；「由 PCB 生成」一键映射当前器件为符号；**ERC** 检出未连接引脚 / 单引脚网络 / 重复位号 / 缺值 / 悬空导线 / 孤立器件并在画布上圈出；「同步到 PCB」补建缺失器件、更新焊盘网络。
- **覆铜 / 泪滴 / 禁止区域 / 任意板框 / 多层板 / 差分对**：工具坞新增「铺铜」（拖矩形区域，可选实心或网格、填充间距、线宽；自动避开异网络铜箔与禁布区）、「禁布区」（拖矩形，DRC + 自动布线 + 铺铜全部避让）、「差分对」（自动识别 `_P/_N`、`+/-`、`_DP/_DM` 候选，沿中心线成对生成等距双线并登记）；检查器「板级工具」可切换 2/4/6 层（In1.Cu–In4.Cu 可走线/铺铜/导出）、泪滴开关、推挤开关。
- **多选编辑 + 推挤 + 自动布线**：工具坞「框选」拖框多选 + 点按加选；多选检查器支持复制(⌘C)/粘贴(⌘V)/加一份(⌘D)/横竖排×3/3×3 阵列、6 种对齐、水平/垂直等距、水平/垂直翻转、批量删除；走线完成后可选推挤挡路走线；检查器「一键自动布线」运行内置 A*（八方向 + 过孔换层，避开焊盘/走线/禁布区）并报告布通数。
- **Gerber 预览 / 3D 预览 / KiCad 导入 / 一键下单资料包**：导出面板新增「Gerber 预览」（内置 `GerberParser` 读回各层叠层显示 + 图层开关）、「3D 预览」（SceneKit 板/走线/焊盘/过孔/器件，可旋转）、「一键下单资料包」（Gerber + 钻孔 + BOM + CPL + `下单说明.md` 本地打包分享）；首页新增「导入 KiCad 工程」（选 `.kicad_pcb` 解析器件/焊盘/走线/过孔/板框后直接编辑）。
- **AI 流式输出 + 画布截图多模态 + 16 个新工具**：OpenAI `stream:true` 与 Anthropic SSE 流式增量刷新气泡；输入栏「附带画布截图」开关（默认开）把当前画布渲染成 PNG 发给视觉模型；`PCBToolAPI` 扩到 **42 个工具**（AI 也能铺铜、加禁布区、加泪滴、差分对、多层、阵列/对齐、原理图/ERC/同步、自动布线、导出 DSN / 导入 SES）。
- **OpenRouting / 自动布线**：内置 A* 自动布线已可用；同时实现 Specctra **DSN 导出**（`export_dsn`）与 **SES 导入**（`import_ses`）供 OpenRouting（FreeRouting）往返（0.3.1 起自动布线已切到多轮拆线重布的 `OpenRoutingEngine`）。
- 核心库新增 `BoardFeatures/Schematic/GerberParser/Autorouter/Specctra/KiCADImporter/Design+MultiEdit` 等文件，`swift test` **40 tests, 0 failures**；`formatVersion = 2`（旧工程自动兼容旧格式）。

## 0.2.0 更新（AI 助手 + 输入增强 + 制造导出）· 历史

- **AI 助手**（顶栏 ✨）：设置 → AI 服务 里填 **OpenAI 兼容**（Chat Completions：Base URL / 模型 / API Key，可接 OneAPI、OpenRouter、DeepSeek 等）或 **Anthropic Claude**（Messages API）。AI 通过 `PCBToolAPI` 的 **27 个工具**直接操作当前工程——查看设计、放置/移动/旋转/删除器件、走线、打过孔、改规则、图层、选中、DRC、飞线、测距、视口、撤销重做、保存、备份恢复、导出 Gerber/BOM/CPL——**用户能手动做的，AI 都能做**，且全部走同一套撤销栈/自动保存。
- **AI 前自动备份**：设置 → AI 安全与备份，**默认开启**；每次给 AI 发消息前先把 PCB 快照存到 `Documents/Backups/`，**默认保留 7 天**（1–60 可调），超期自动清理；可手动清理/删除全部，AI 也能 `backup_now / list_backups / restore_backup`。
- **输入全开**：鼠标（左键全工具、悬停坐标、**右键菜单**、**滚轮竖直缩放/横向平移**）、触控板（双指滚动、捏合）、**硬件键盘快捷键**（⌘Z/⇧⌘Z/⌘R/Delete/Esc/⌘=/⌘-/⇧⌘F/⌘G/⌘L/⌘B）、**手指完整功能**（含批注，默认开启可关）、**Apple Pencil**（压感批注、悬停预览、双击切换批注、**Pencil Pro 轻捏呼出快捷面板**）。
- **导出**：新增 **BOM CSV**（位号自然排序）与 **贴片坐标 CPL CSV**。
- **功能矩阵**：见 [`docs/JLCEDA-PRO-PARITY.md`](docs/JLCEDA-PRO-PARITY.md)（逐项标注 ✅ / 🚧 / ❌，诚实对标 JLCEDA 专业版）。

# SwiftEDA MVP

纯 Swift 编写的 iPad / iPhone 原生 PCB 查看与草图编辑器（SwiftUI + CoreGraphics + PencilKit），
用作「iOS 上没有嘉立创 EDA 专业版 + Apple Pencil 工作流」这一空白的自研 MVP。

> 状态：**0.4.0**。核心库 `SwiftEDACore` 在 Linux Swift 6.0.3 上真实编译并通过 **55 项单元测试**；
> iOS App 层（SwiftUI / UIKit / PencilKit / SceneKit）在 Linux 上仅能做 `swiftc -parse` 语法检查（30 个文件全部通过），
> 实际 Xcode 编译由 GitHub Actions `macos-latest` 完成（结果与 `.app`/`.ipa` 见 `builds/ios` 分支）。

---

## 一、MVP 能做什么

| 模块 | 能力 |
| --- | --- |
| 工程管理 | 首页模板卡片（NE555 闪烁灯示例 / 空白板 60×40 / 80×60）；本地工程列表 `Documents/Projects/*.swifteda`；重命名、删除；JSON 存储、离线可用 |
| 画布 | CoreGraphics 自绘：板材底色、圆角板框、栅格点、顶/底层走线、丝印（器件外框 + 1 脚标记 + 位号/数值）、焊盘/过孔/钻孔、飞线、选中高亮、DRC 标记 |
| 手势 | 单指空白拖动平移；双指拖动平移；双指捏合以两指中点为中心缩放；顶栏 ±/适应屏幕/缩放百分比 |
| 选择检查器 | 点选器件 / 焊盘 / 走线 / 过孔，右侧检查器展示属性；顺时针旋转 90°、删除、取消选中；删除器件后自动清理孤立网络 |
| 编辑 | 「选择」工具下直接拖动器件（半格吸附、限制在板框内）；走线工具 45°/任意角度、多档线宽、从焊盘起笔自动继承网络；过孔工具放置 F.Cu↔B.Cu 过孔并继承网络；放置工具从 10 个封装模板中选择并连续放置 |
| 辅助 | 飞线 Ratsnest（最小生成树）；DRC 检查（线宽、间距、孔径、焊环、板边）；两点测量（mm / mil、Δx / Δy，自动吸附焊盘与过孔）；撤销 / 重做（60 步）；1.2s 防抖自动保存 + 退后台保存 |
| Apple Pencil | 「批注」工具 = PencilKit 画布：仅 Pencil 可书写（`.pencilOnly`）、压感与倾斜由系统处理、系统工具面板可选笔/橡皮/颜色；手指平移 + 捏合缩放；笔迹以 `PKDrawing` 数据随工程 JSON 保存 |
| Pencil 增强 | 笔悬停（iPadOS 16+ `UIHoverGestureRecognizer`）显示落点十字 + 毫米坐标；双击笔杆（`UIPencilInteraction`）在「批注」与上一个工具之间切换 |
| 导出 | Gerber + Excellon（顶层/底层铜箔、板框、PTH 钻孔 4 个文件）；2000×1400 PNG 快照；`.swifteda` 工程文件；均通过系统分享面板保存/发送 |

### 示例工程「NE555 闪烁灯」

`SampleDesigns.blinky555()`：60×42 mm 双面板，8 个全插件器件（2P 电源排针、DIP-8 NE555、10k、68k、330Ω、LED、10uF、10nF），
22 焊盘、30 段走线、3 个过孔、7 个网络。**已布通（飞线 = 0）且 DRC = 0 违规**，是测试回归基准。

---

## 二、目录结构

```
SwiftEDA/
├── README.md
├── .gitignore
├── SwiftEDA.xcodeproj/            # 手写 Xcode 16 工程（objectVersion 77）
│   ├── project.pbxproj            # 应用 target 使用 PBXFileSystemSynchronizedRootGroup 自动收录 SwiftEDA/ 目录
│   ├── project.xcworkspace/
│   └── xcshareddata/xcschemes/SwiftEDA.xcscheme
├── SwiftEDACore/                  # 本地 Swift Package（纯 Swift，无 UIKit 依赖，可跨平台编译）
│   ├── Package.swift              # tools 5.9；platforms: iOS 17 / macOS 14；产品 SwiftEDACore
│   ├── Sources/SwiftEDACore/
│   │   ├── Geometry.swift         # Vec2 / Size2 / Box，距离与相交工具
│   │   ├── Model.swift            # LayerID、Pad、Component、Track、Via、Net、BoardShape、DesignRules、Design、DesignStats
│   │   ├── FootprintLibrary.swift # 10 个封装模板（0603 R/C、0805 LED、SOIC-8、DIP-8、轴向电阻、径向电容、直插 LED、1×4 排针、2P 电源座）
│   │   ├── Design+Editing.swift   # 命中测试、放置/删除/移动/旋转、添加走线与过孔、网络管理
│   │   ├── Viewport.swift         # 屏幕↔板坐标、平移、绕点缩放、适应屏幕
│   │   ├── Routing.swift          # 45° 折线与任意角度走线路径生成
│   │   ├── Ratsnest.swift         # 并查集 + Prim MST 生成飞线
│   │   ├── DRC.swift              # 设计规则检查
│   │   ├── GerberExporter.swift   # Gerber RS-274X + Excellon 钻孔导出
│   │   ├── SampleDesigns.swift    # 空白板 / NE555 闪烁灯示例
│   │   └── Codec.swift            # .swifteda JSON 编解码（iso8601 日期、缺字段容错）
│   └── Tests/SwiftEDACoreTests/SwiftEDACoreTests.swift   # 24 个 XCTest
└── SwiftEDA/                      # iOS App 源码（由 synced root group 自动归属 target）
    ├── App/
    │   ├── SwiftEDAApp.swift      # @main 入口
    │   └── ProjectStore.swift     # Documents/Projects 仓库
    ├── Editor/
    │   ├── EditorTool.swift       # 工具枚举、Selection、DraftRoute、Measurement、Toast、Inspector 模型
    │   ├── EditorViewModel.swift  # @MainActor 状态机：工具、视口、选择、撤销栈、自动保存
    │   ├── BoardRenderer.swift    # CoreGraphics 渲染器（画布与 PNG 快照共用）
    │   ├── BoardCanvasUIView.swift# 画布 UIView：触摸、双指手势、Pencil 悬停、双击
    │   ├── AnnotationCanvasView.swift # PencilKit 批注层
    │   └── BoardSnapshot.swift    # 离屏 PNG 渲染
    ├── Views/
    │   ├── ProjectsView.swift     # 首页
    │   ├── EditorScreen.swift     # 编辑器主界面 + Toast + 帮助浮层
    │   ├── TopBarView.swift       # 顶栏
    │   ├── LayerPanelView.swift   # 图层面板
    │   ├── ToolDockView.swift     # 底部工具坞
    │   ├── InspectorView.swift    # 右侧检查器 + ChoiceChip
    │   ├── StatusBarView.swift    # 状态条
    │   ├── PartPickerSheet.swift  # 器件选择
    │   ├── DRCSheet.swift         # DRC 结果
    │   ├── ExportSheet.swift      # 导出与分享
    │   └── FlowLayout.swift       # 自动换行布局
    ├── Theme.swift                # 配色、玻璃面板、按钮组件
    └── Assets.xcassets/           # AppIcon（1024 脚本生成图）、AccentColor
```

代码规模：核心库约 2255 行 + 测试 574 行；App 层 19 个文件约 4000 行。

---

## 三、在 Mac 上构建（Xcode 16 及以上，iOS 17+ SDK）

1. 把整个 `SwiftEDA/` 文件夹拷到 Mac（保持 `SwiftEDA.xcodeproj`、`SwiftEDA/`、`SwiftEDACore/` 三者的相对位置不变）。
2. 双击 `SwiftEDA.xcodeproj` 或 `open SwiftEDA.xcodeproj`。
3. 左侧选择 **SwiftEDA** target → Signing & Capabilities → 选择你的 Team（真机需要，模拟器可跳过）。
4. 选择任一 iPad 模拟器（建议 iPad Pro 11-inch (M4)）或 iPad 真机，⌘R 运行。
5. 首页点「NE555 闪烁灯」模板即可看到已布通示例；点「空白板」从零开始。

### 手写工程文件的说明

- `project.pbxproj` 使用 Xcode 16 的 `PBXFileSystemSynchronizedRootGroup`：`SwiftEDA/` 目录下所有 `.swift` 与 `Assets.xcassets` 会自动加入 target，不需要手动 add files。
- `SwiftEDACore` 通过 `XCLocalSwiftPackageReference`（`relativePath = SwiftEDACore`）引用，由 `XCSwiftPackageProductDependency` 链接进 Frameworks。
- 已在 Linux 做过校验：括号平衡、18 个 UUID 全部定义且被引用、workspace / scheme XML 合法。但**没有用真实 Xcode 打开验证过**。如果遇到工程无法打开或依赖解析失败，走下面的兜底方案：

### 兜底：3 分钟手工新建工程

1. Xcode → File → New → Project → iOS → App，Product Name `SwiftEDA`，Interface **SwiftUI**，Language **Swift**，保存到 `SwiftEDA/` 同级目录。
2. 删除模板生成的 `SwiftEDAApp.swift` 与 `ContentView.swift`，把本仓库 `SwiftEDA/SwiftEDA/` 下的 `App/ Editor/ Views/ Theme.swift Assets.xcassets` 拖进新工程的同名文件夹（勾选 Copy items if needed / Create groups）。
3. File → Add Package Dependencies → 左下角 **Add Local…** → 选择 `SwiftEDACore` 文件夹 → 添加产品 `SwiftEDACore` 到 `SwiftEDA` target。
4. target → General → Deployment Target 设为 iOS 17.0；「Minimum Deployments」保持 iPad & iPhone。
5. 如需要，在 Info 里加入 `UIFileSharingEnabled = YES`、`LSSupportsOpeningDocumentsInPlace = YES`（以便「文件」App 查看 `Projects` 目录）。

---

## 四、已做的验证

### 1. 核心库：真实编译 + 24 项单元测试全部通过

环境：Linux x86_64，Swift 6.0.3（`swift-6.0.3-RELEASE-ubuntu22.04`）。

```bash
cd SwiftEDACore
swift test
# Executed 24 tests, with 0 failures (0 unexpected) in 0.239 (0.239) seconds
```

测试覆盖：几何与旋转、线段距离与相交、焊盘形状命中、视口缩放锚点不变 / 平移 / 适配 / 边界、45° 走线路径、示例工程结构（8 器件 / 22 焊盘 / 30 走线 / 3 过孔 / 7 网络）、示例「完全布通 + DRC 0 违规」、命中优先级与隐藏层、网络查找、移动与旋转器件、放置自动位号与网络、封装库坐标、删除与孤立网络清理、删线后飞线重现、DRC 各类违规检出、Gerber 内容与计数、Codec 编解码回环、缺字段容错、空白板、约 2 ms 级性能测试。

### 2. App 层：仅语法解析

```bash
cd SwiftEDA
for f in $(find . -name "*.swift"); do swiftc -parse "$f"; done   # 19 个文件全部通过
```

Linux 上没有 Xcode / iOS SDK，因此 **SwiftUI、UIKit、PencilKit 相关代码没有经过类型检查**。首次在 Xcode 中编译若报错，最可能出现在以下几类位置（均为小改动）：

- 个别 SF Symbols 名称在特定系统版本不存在（仅影响显示，不影响编译）；
- Swift 6 严格并发模式下 `@MainActor` 隔离相关的警告升级为错误——工程已固定 `SWIFT_VERSION = 5.0`（Swift 5 语言模式）；
- PencilKit / UIKit API 签名细节（`PKToolPicker.shared(for:)`、`UIPencilInteraction`、`UIHoverGestureRecognizer` 均为 iOS 17 SDK 已有 API）。

---

## 五、使用操作速查

| 操作 | 手指 / Pencil |
| --- | --- |
| 平移画布 | 空白处单指拖动；或任意位置双指拖动 |
| 缩放 | 双指捏合（以两指中点为中心）；或顶栏 − / + / 适应屏幕 |
| 选中对象 | 「选择」工具点按器件 / 焊盘 / 走线 / 过孔 |
| 移动器件 | 「选择」工具按住器件或它的焊盘拖动（吸附半格栅格，限制在板框内）；松手后一次撤销可还原 |
| 旋转器件 | 选中后在右侧检查器点「顺时针旋转 90°」 |
| 走线 | 切到「走线」，在右侧选布线层 / 线宽 / 45°，从焊盘或空白处按住拖动，松手完成；起笔落在焊盘上自动继承网络 |
| 放置过孔 | 切到「过孔」点按画布；落在走线 / 焊盘 / 过孔上自动继承网络 |
| 放置器件 | 切到「放置」弹出器件选择（或直接点工具坞的「放置」），点按画布连续放置 |
| 测量 | 切到「测量」按住拖动；自动吸附焊盘 / 过孔中心与栅格 |
| 撤销 / 重做 | 顶栏左箭头 / 右箭头（最多 60 步） |
| 批注 | 点「批注」或 **双击 Apple Pencil 笔杆**；系统工具面板切换笔、橡皮、颜色；仅 Pencil 能画，手指负责平移缩放；再双击返回上一个工具 |
| 图层显隐 | 左侧图层面板眼睛按钮；点按铜层设当前布线层 |
| 导出 | 顶栏分享按钮 → Gerber×4 / PNG 快照 / .swifteda 工程 → 系统分享 |

---

## 六、已知限制（MVP 范围）

- 0.3 已补齐原理图(简化)/ERC/同步、覆铜/泪滴/禁布区/多边形板框/多层(2/4/6 铜层)/差分对(含成对布线)、框选多选/复制粘贴/阵列/对齐分布/翻转、简化推挤、内置 A* 自动布线、Gerber 预览/3D 预览/KiCad 导入/下单资料包、AI 流式+截图+42 工具。
- 仍存差距：OpenRouting DSN/SES 未真机联调；原理图符号为通用矩形、不反推已有走线连接；铺铜无孤岛移除/热焊盘；无阻抗/层叠介质/盲埋孔；蛇形等长仅核心库有算法、UI 未接；EasyEDA 导入未做；自由旋转/翻转底层 UI 未做；一键下单为本地资料包而非板厂接口。详见 `docs/JLCEDA-PRO-PARITY.md`。
- Gerber 导出为简化实现：走线按直线段、圆形/矩形焊盘、板框单线输出，**投板前请在专业 CAM 工具复核**；钻孔为公制 Excellon，仅 PTH 文件。
- 批注笔迹存储在工程 JSON 的 `annotationData`（PKDrawing 归档数据），不参与 DRC 与制造导出。
- 无 iCloud 同步与云端协作；工程仅保存在本机 `Documents/Projects`。
- DRC 在每次状态变化时同步重算（MVP 规模 < 200 元件足够快），未做增量优化。

## 七、后续路线（建议优先级）

1. 在 Xcode 真机 / 模拟器上编译跑通并录屏验证 Pencil 悬停、双击、压感批注。
2. 覆铜（GND 平面）与更多 DRC 规则；走线推挤与自动避让。
3. 从 JSON 网表导入（可以先做嘉立创 EDA 专业版 JSON 导出格式的适配层）。
4. SwiftUI Canvas 实时预览 / ProMotion 优化、Pointer 触控板右键菜单。
5. iCloud Drive 同步、iPad 分屏与 Stage Manager 窗口适配（当前 `UIRequiresFullScreen = NO` 已允许）。