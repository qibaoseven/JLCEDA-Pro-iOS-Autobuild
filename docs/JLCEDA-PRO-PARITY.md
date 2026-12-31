# JLCEDA 专业版（EasyEDA Pro）功能对照矩阵 · SwiftEDA 0.3.1

> 目标：**全面对标 JLCEDA 专业版，一个功能不少**；同时"鼠标功能保留、手指能用完整功能、Apple Pencil 更顺手"。
>
> 本文件诚实标注每一项能力的当前状态：✅ 已实现 · 🚧 部分实现（说明差距）· ❌ 尚未实现（说明计划位置）。
>
> **0.4.0 更新摘要**：补齐 0.3.x 中「简化」的核心库能力并接入 UI / AI——铺铜挖空多边形 / 热焊盘十字辐条 / 孤岛移除、层叠 Stackup 编辑器数据 + 特征阻抗计算（微带/带状线互算）、网络类 NetClass（预设 + AI 设置 + 自动线宽/间距）、DFM 可制造性检查（设置页/检查器按钮 + `dfm_check`）、差分对蛇形等长（`tuneLengthMatch` UI 按钮 + `tune_length_match` AI 工具）、原理图按网络自动连线、任意角度旋转 / 翻面到底层、备份手动还原 UI（设置页列表一键还原）、立创EDA Pro/Standard 导入补齐 ARC/铺铜/填充/禁布区/机械孔。仍未做的项在下方逐条如实标注 🚧/❌。
> 0.3.0 是单机纯 Swift 工程：**不依赖任何后端、不调用嘉立创私有接口**，所有数据保存在本机 `Documents/`。

图例：✅ 已实现并可离线使用 · 🚧 可用但有简化/缺口 · ❌ 未实现（后续里程碑）

## 0.3.0 本次补齐的五项缺口 + 自动布线尝试

- **原理图 / ERC**：`Schematic` 模型 + `SchematicEngine`（并查集网表、`generated(from:)` 由 PCB 生成简化原理图、`sync` 双向同步器件/焊盘网络、`runERC` 检出未连接引脚/单引脚网络/重复位号/缺值/悬空导线/孤立器件）；App 新增 `SchematicEditorScreen`（Canvas 绘制、点引脚→点引脚连线、拖符号、放置符号与网络标签、ERC 面板、同步回 PCB）。**简化点**：符号为通用矩形体、连线为点对点直线，无层次化原理图/总线/图框。
- **覆铜 / 泪滴 / 禁止区域 / 任意板框 / 多层 / 差分对**：`CopperPour` + 扫描线填充引擎（避开异网络焊盘/走线/过孔与禁布区、支持网格间距）、`KeepoutZone`（DRC 第 10 项 + 自动布线避让）、`TeardropEngine`（导出为 G36/G37 区域）、`BoardShape.outline` 任意多边形板框（命中/DRC 板边/渲染/导出全部适配）、`LayerID` 增加 In1.Cu–In4.Cu + `copperLayerCount` 2/4/6、`DifferentialPair` 登记 + 成对布线 + 蛇形等长工具。**简化点**：铺铜不做孤岛移除/热焊盘/挖空多边形；内层只有铜层，无介质厚度/阻抗/盲埋孔。
- **多选编辑 / 推挤 / 自动布线**：框选（`.boxSelect` 工具 + 拖框）、点按加选、复制/粘贴/加一份/横竖排/3×3 阵列、6 种对齐、水平/垂直等距、水平/垂直翻转、⌘C/V/D/A；`PushShoveEngine` 简化推挤（把挡路的不同网络走线沿垂直方向平移）；`Autorouter` 内置网格 A* 自动布线（双层 + 过孔换层，八方向，避开焊盘/走线/禁布区）。**简化点**：推挤为平移近似而非完整 rip-up & reroute；A* 只支持两层无 rip-up。
- **Gerber 预览 / 3D / KiCad 导入 / 一键下单资料包**：`GerberParser` 读回导出的各层（FSLAX46/MOMM/ADD/D01-03/G36-37）→ `GerberPreviewSheet` 叠层显示 + 图层开关；`Board3DSheet`（SceneKit：板材 1.6mm、走线、焊盘、过孔、器件体，可旋转缩放）；`KiCADImporter.parse` 解析 `.kicad_pcb`（网表/footprint 焊盘/segment/via/Edge.Cuts）→ 首页「导入 KiCad」；导出面板「一键下单资料包」= Gerber + 钻孔 + BOM + CPL + 下单说明.md 本地打包分享。**简化点**：3D 无 STEP/真实封装模型；一键下单是资料包而非调用板厂私有下单接口；EasyEDA 导入未做。
- **AI 流式 + 多模态 + 新工具**：`AISession` 改为 SSE 流式（OpenAI `stream:true` / Anthropic `message_start/content_block_delta/input_json_delta`），`onDelta` 增量刷新气泡；支持发送画布 PNG 截图（OpenAI `image_url` data URL、Anthropic `image` base64，输入栏开关默认开）；`PCBToolAPI` 工具从 27 个扩到 **42 个**（新增 auto_route / set_layer_count / add_teardrops / add_copper_pour / delete_pour / add_keepout / add_diff_pair / duplicate_components / array_components / arrange_components / schematic / export_dsn / import_ses 等）。
- **自动布线（OpenRouting / FreeRouting 路径）**：① 内置 `Autorouter` 已在 App 内可用（检查器「一键自动布线」/ AI `auto_route`）；② `DSNExporter` 导出 Specctra DSN（mm 10000 分辨率、层/板框/过孔/布局/封装/网络/布线）、`SESImporter` 导入 SES wire path 与 via（AI `export_dsn` / `import_ses`），与 FreeRouting 规范一致但**未与 OpenRouting-iOS 真机联调**；OpenRouting（FreeRouting 2.0.2 + Qt iOS）仍为参考仓库，未编进本 App。

## 1. 工程 / 文档

| JLCEDA Pro 功能 | 状态 | SwiftEDA 实现 / 差距 |
| --- | --- | --- |
| 新建工程（多模板） | ✅ | 首页模板卡（NE555 示例、空白板 60×40、80×60），`SampleDesigns` |
| 本地工程列表 / 打开 / 重命名 / 删除 | ✅ | `ProjectStore` → `Documents/Projects/*.swifteda` |
| 工程格式（JSON） | ✅ | `.swifteda`（`DesignCodec`，`formatVersion = 2`，缺字段容错；新增 pours/keepouts/diffPairs/schematic） |
| 工程信息（名称、板框、规则、统计） | ✅ | 检查器「工程概览」+ 板级工具卡 |
| 自动保存 + 退后台保存 | ✅ | 1.2 s 防抖自动保存 + `scenePhase` 保存 |
| 多板 / 面板化（拼板） | ❌ | 计划：多 `Design` 组合 + V-Cut/邮票孔面板 |
| 版本历史 | 🚧 | AI 前自动备份（保留 7 天，可设 1–60 天）+ 撤销 60 步 + 设置页手动还原任意备份；无按工程版本历史浏览 |
| 导入 KiCad `.kicad_pcb` | 🚧 | `KiCADImporter.parse` + 首页「导入 KiCad」：解析网表/footprint 焊盘/segment/via/Edge.Cuts/多边形板框；不解析 zone/rule/文字丝印 |
| 导入 JLCEDA / EasyEDA JSON、Altium | ❌ | 计划：EasyEDA JSON 适配层 |
| 导入/导出 `.swifteda` | ✅ | 导出面板「工程文件」；导入走「文件」App 分享打开（计划） |

## 2. 原理图 & PCB 数据模型

| JLCEDA Pro 功能 | 状态 | SwiftEDA 实现 / 差距 |
| --- | --- | --- |
| 原理图绘制（元件、导线、网络标签） | 🚧 | `SchematicEditorScreen`：通用矩形符号、点引脚→点引脚导线、网络标签、放置/删除符号、拖动；无总线/图框/自定义符号绘制 |
| 原理图 → PCB 同步 | ✅ | `SchematicEngine.sync(schematic:into:)`：补建缺失器件、更新焊盘网络、新建网络；原理图界面「同步到 PCB」 |
| 原理图生成（PCB → 原理图） | ✅ | `SchematicEngine.generated(from:)` 按 6 列网格摆放符号，**并按焊盘 netID 对所有同网络引脚自动连线 + 放网络标签**（0.4）；不解析已有 PCB 走线拓扑（按网络星形/串接连接） |
| 层次化原理图 / 多图纸 | ❌ | — |
| PCB 图元：器件、焊盘、走线、过孔、网络 | ✅ | `Component` / `Pad` / `Track` / `Via` / `Net` |
| 覆铜 / 铺铜（网格、避让） | ✅ | `CopperPour` + `CopperPourEngine.fillStrokes`：水平扫描线、避让异网络铜箔/禁布区、网格间距/线宽/优先级；**0.4 新增挖空多边形（cutouts）、同网络插件焊盘热焊盘十字辐条（thermalRelief）、并查集孤岛移除（islandRemoval，默认开）**；导入的 POUR/FILL 自动开启热焊盘 |
| 泪滴（Teardrop） | ✅ | `TeardropEngine.generate`，渲染叠加 + Gerber 以 G36/G37 区域输出；开关在检查器「板级工具」 |
| 丝印（位号、值、自定义文字、图形） | 🚧 | 渲染位号+值+1 脚标记+本体框；不可编辑丝印文字 |
| 板框任意形状 | 🚧 | `BoardShape.outline` 多边形：命中/DRC 板边/渲染/导出/Gerber 全部支持；UI 仅支持矩形铺铜/手动传入多边形，无画板框手柄编辑器 |
| 禁止区域（Keepout） | ✅ | 工具坞「禁布区」拖矩形 / `KeepoutZone`（noTracks/noVias/noPours，可按铜层）→ DRC `.keepout` + 自动布线避让 + 铺铜避让 |
| 尺寸标注 / 文字注释 | 🚧 | 两点测量（mm/mil/Δx/Δy）；不持久化 |
| 自由绘图批注（Pencil） | ✅ | PencilKit 图层 `design.annotationData`，随工程保存 |
| 差分对 / 等长布线 | ✅ | 工具坞「差分对」：自动识别 `_P/_N`、`+/-`、`_DP/_DM` 候选，沿中心线生成两条等距平行走线并登记；**0.4：`LengthMatchEngine` 蛇形等长接入 UI（选中器件附加卡/多选卡/板级工具「蛇形等长」按钮）与 AI `tune_length_match`，自动绕长较短网络，容差 0.1mm**；阻抗见「层叠管理」 |
| 多层板（4/6 层） | 🚧 | `copperLayerCount` 2/4/6；内层 In1–In4 可走线/铺铜/导出 Gerber（F_Cu/B_Cu/In1_Cu…）；盲埋孔未做 |
| 层叠管理（Stackup、介质厚度、阻抗） | ✅ | `Stackup` + `StackupLayer`（铜厚/介质厚/εr，2/4/6 层默认 1.6mm FR-4，`DesignRules.stackup` 持久化，兼容旧档）；`ImpedanceEngine` 微带/带状线阻抗与「给定目标阻抗求线宽」互算；检查器「板级工具」展示总厚/外层介质/50Ω 外层微带与内层带状线宽，网络类线宽对应阻抗；AI `get_stackup` / `calc_impedance`。UI 为展示 + 预设，尚无逐层自定义介质厚度的图形编辑器 🚧 |

## 3. 布局编辑

| JLCEDA Pro 功能 | 状态 | SwiftEDA 实现 / 差距 |
| --- | --- | --- |
| 选择 / 多选 / 框选 | ✅ | 点选 + 「框选」工具拖框（相交即选）+ 点按加选/取消 + ⌘A 全选 |
| 移动（半格吸附、板框约束） | ✅ | 选择工具拖动器件，半格栅格吸附，限制在板框内 |
| 旋转 90° | ✅ | 检查器 / 右键 / ⌘R / AI |
| 任意角度旋转 / 翻转到底层 | ✅ | 0.4：选中器件附加卡带 0–360° 角度滑块（5° 步进）顺/逆时针任意角度旋转，焊盘坐标按角度精确旋转；「翻转到另一面」沿中心竖直镜像焊盘并切换 `isBottomSide`（顶层 ↔ 底层）；AI `rotate_component`（任意 degrees）/ `flip_component`；多选支持水平/垂直翻转与整组翻面 |
| 删除 + 清理孤立网络 | ✅ | 检查器、Delete 键、右键菜单、多选批量删除、AI 工具 |
| 复制 / 粘贴 / 多重复制 | ✅ | ⌘C/⌘V/⌘D（剪贴板）、横排/竖排 ×3、3×3 阵列（多选检查器）、AI duplicate_components / array_components |
| 对齐 / 分布 | ✅ | 左/右/顶/底对齐、水平/垂直居中、水平/垂直等距（≥3 个）、水平/垂直翻转；AI arrange_components |
| 封装库（内置模板） | ✅ | 10 个模板：R/C 0603、LED 0805、SOIC-8、DIP-8、轴向电阻、径向电容、直插 LED、1×4 排针、2P 电源座 |
| 封装库（在线 / 用户库 / 导入 IPC-7351） | ❌ | 计划：用户封装编辑器 + JSON 导入 |
| 网络表 / 网络类（Net Class） | ✅ | 0.4：`NetClass`（名称 + 通配符 patterns + 线宽/间距，最长通配符优先），`NetClass.presets()` 电源/差分/时钟；`DesignRules.netClass(for:)/trackWidth(for:)/clearance(for:)` 持久化；检查器板级工具展示，AI `set_net_class`（创建/更新/删除/action=presets）。走线工具仍用统一线宽滑块（未按网络自动切宽度 🚧） |
| 3D 预览 | 🚧 | SceneKit `Board3DSheet`：1.6mm 板材、走线、焊盘、过孔、器件盒体，可旋转缩放平移；无真实封装 3D 模型/STEP |
| BOM / 装配图交互 | 🚧 | BOM CSV + CPL CSV 已可导出并打入下单包；无装配图渲染 |

## 4. 布线

| JLCEDA Pro 功能 | 状态 | SwiftEDA 实现 / 差距 |
| --- | --- | --- |
| 交互式走线（45° / 任意角） | ✅ | 走线工具：继承网络、45°/任意角度、拖拽预览、松手生成 |
| 线宽切换 | ✅ | 检查器多档线宽 + 设计规则 `trackWidth` |
| 换层 / 自动加过孔 | 🚧 | 过孔工具单独放置 + ⌘B 切层；走线中不自动打孔 |
| 推挤布线（Push & Shove） | 🚧 | 布线完成后 `PushShoveEngine.shove` 把挡路的不同网络走线垂直推开（简化平移，非完整重路由）；开关在板级工具 |
| 自动布线 | 🚧 | ① 内置 `Autorouter`（网格 A* 八方向双层 + 过孔换层，避开焊盘/走线/禁布区）✅ 可用；② `DSNExporter`/`SESImporter` 对接 OpenRouting/FreeRouting，未真机联调 |
| 飞线显示（Ratsnest） | ✅ | 并集 + Prim MST，可开关 |
| 过孔放置（继承网络） | ✅ | 过孔工具 / AI `add_via` |
| 差分对 / 长度调节 | 🚧 | 差分对布线 ✅；0.4：蛇形等长核心 + UI + AI 已接 ✅；等长偏差仍无 DRC 违规项（🚧） |
| 布线层切换 | ✅ | 检查器 / ⌘B / 右键菜单 / AI `set_active_layer`（支持内层） |
| 高亮同网络 | ❌ | 选中对象高亮已做；网络级高亮计划中 |

## 5. 验证（DRC 等）

| JLCEDA Pro 功能 | 状态 | SwiftEDA 实现 / 差距 |
| --- | --- | --- |
| DRC：线宽 | ✅ | `.trackWidth` |
| DRC：安全间距 | ✅ | `.clearance` |
| DRC：孔径 / 焊环 | ✅ | `.drillSize` / `.annularRing` |
| DRC：板边距离 | ✅ | `.boardEdge`（支持多边形板框 `board.contains(p, margin:)`） |
| DRC：禁止区域 | ✅ | `.keepout`（走线穿禁布区 / 过孔落禁布区） |
| DRC 结果列表 + 画布标记 | ✅ | 顶栏 / 检查器「DRC」→ `DRCSheet` + 画布红圈 |
| DRC 一键定位 | 🚧 | 列表展示位置；点击居中定位计划中 |
| 自定义 DRC 规则编辑器 | 🚧 | 设计规则可改（检查器 / AI `set_rules`）；无独立规则表 |
| 可制造性检查（DFM） | ✅ | 0.4：`DFMEngine.check`：板框有效、焊环 ≥0.08mm、最小孔径、焊盘<钻孔、孔壁间距 ≥0.5mm、孔到板边 ≥0.3mm、器件/焊盘越出板框；`DFMSheet` 列表（点按定位到画布）+ 板级工具「DFM 可制造性检查」+ AI `dfm_check` |
| 电气规则检查（ERC） | 🚧 | `SchematicEngine.runERC`：未连接引脚/单引脚网络/重复位号/缺值/悬空导线/孤立器件；原理图界面 ERC 面板 + 画布标记 + AI `schematic(action=erc)`；无电气规则自定义 |

## 6. 制造输出

| JLCEDA Pro 功能 | 状态 | SwiftEDA 实现 / 差距 |
| --- | --- | --- |
| Gerber（RS-274X） | ✅ | 全部活动铜层（F_Cu/B_Cu/In1_Cu…）+ Edge.Cuts + 铺铜填充线 + 泪滴 G36/G37；mm 单位 |
| 钻孔文件（Excellon，PTH） | ✅ | `PTH.drl`，公制 |
| BOM 物料清单 CSV | ✅ | `BOMExporter.csv`，位号自然排序 |
| 贴片坐标 CPL/POS CSV | ✅ | `PlacementExporter.csv`，y 轴翻转为板底原点 |
| 导出入口 | ✅ | 导出面板逐项生成 + 系统分享；AI `export_gerber/export_bom/export_pick_and_place` |
| Gerber 预览器 / CAM | 🚧 | `GerberPreviewSheet`：内置 `GerberParser` 读回导出的各层叠层显示 + 图层开关 + 钻孔环；只读预览，不可编辑 |
| 一键下单资料包 | 🚧 | 导出面板「一键下单资料包」本地打包 Gerber+钻孔+BOM+CPL+下单说明.md；不调用板厂私有下单接口 |
| 钻孔表格 / 坐标表自定义格式 | 🚧 | 固定 CSV 列 |
| IPC-2581 / ODB++ | ❌ | — |

## 7. AI 能力

| 能力 | 状态 | 实现 |
| --- | --- | --- |
| 用户配置供应商 | ✅ | OpenAI 兼容（Chat Completions）或 Anthropic Claude（Messages API） |
| 用户配置 Base URL / 模型 / API Key | ✅ | 每供应商独立存储（UserDefaults，仅本机） |
| 对话面板 | ✅ | 顶栏 ✨ → `AIChatView`：流式气泡、工具调用轨迹、错误提示、清空对话 |
| 给 AI 用的 PCB 操作接口 | ✅ | `PCBToolAPI` **42 个工具**，与手动操作共用 `EditorViewModel` 路径（撤销栈、自动保存、Toast） |
| 「用户能干的 AI 也能」 | ✅（42 项） | 原 27 项 + `auto_route` / `set_layer_count` / `add_teardrops` / `add_copper_pour` / `delete_pour` / `add_keepout` / `add_diff_pair` / `duplicate_components` / `array_components` / `arrange_components` / `schematic`(generate/erc/sync) / `export_dsn` / `import_ses` |
| 多轮工具调用循环 | ✅ | 最多 10 轮，OpenAI `tool_calls` / Anthropic `tool_use → tool_result` 自动回填 |
| 流式输出（SSE） | ✅ | `AISession.postSSE` 基于 `URLSession.bytes(for:)`：OpenAI `delta.content`/`delta.tool_calls`；Anthropic `content_block_start/delta(text_delta, input_json_delta)/stop`；`onDelta` 增量刷新气泡 |
| 图像输入（截图问 AI） | ✅ | 输入栏「附带画布截图」开关（默认开）：`BoardSnapshot.renderPNG(1200×840)` → base64；OpenAI `image_url` data URL / Anthropic `image` base64 |
| 每次发消息前自动备份 PCB | ✅ | 默认开；`prune` + `createBackup(reason:"ai")`，失败中止发送 |
| 备份保留 7 天 | ✅ | 默认 7 天（1–60 可调） |
| 一键还原备份（用户手动） | ✅ | 0.4：设置页「AI 安全与备份」列出最近 20 份备份（时间/原因/工程名/器件数/走线数/大小），编辑器内打开时每份带「还原」按钮（还原前压入撤销栈可再撤销）与删除；AI `list_backups` + `restore_backup` |
| 自动布线 Agent | 🚧 | AI 可调用 `auto_route`（内置 A*）或 `export_dsn` → 外部 OpenRouting/FreeRouting → `import_ses`；应用内一键全自动编排未做 |

## 8. 输入与交互（鼠标 / 触控板 / 手指 / Apple Pencil / 键盘）

| 输入方式 | 状态 | 实现 |
| --- | --- | --- |
| 手指：全部工具 | ✅ | 单指点按/拖动可用全部 10 个工具（选择、框选、走线、差分对、过孔、放置、测量、铺铜、禁布区、批注） |
| 手指：平移 / 缩放 | ✅ | 双指拖动平移、双指捏合缩放、空白单指拖动平移 |
| 手指：批注绘制 | ✅ | 默认允许（`.anyInput`），可关；关闭后仅 Pencil 落笔 |
| 鼠标：左键 | ✅ | 任何工具可用，等同单指 |
| 鼠标：悬停坐标 | ✅ | 悬停落点十字 + mm 坐标 |
| 鼠标：右键上下文菜单 | ✅ | 选中 / 旋转 90° / 删除 / 复制 / 粘贴 / 自动布线 / 放置过孔 / 放大 / 布线层（含内层）/ 视图开关 / 适应 / 撤销重做 |
| 鼠标滚轮缩放 | ✅ | 竖直滚动缩放、横向平移 |
| 触控板：双指滚动 / 捏合 | ✅ | 滚动=缩放/平移；捏合缩放 |
| 硬件键盘快捷键 | ✅ | ⌘Z / ⇧⌘Z / ⌘R / Delete / Esc / ⌘= / ⌘- / ⇧⌘F / ⌘G / ⌘L / ⌘B / ⌘C / ⌘V / ⌘D / ⌘A / ⇧⌘E（自动布线） |
| Apple Pencil：压感 / 倾斜 / 橡皮 / 颜色 | ✅ | PencilKit 系统工具面板 |
| Apple Pencil：悬停预览 | ✅ | iPadOS 16+ 悬停落点 + 坐标 |
| Apple Pencil：双击笔杆切换批注 | ✅ | `UIPencilInteraction` `didReceiveTap` |
| Apple Pencil Pro：轻捏快捷面板 | ✅ | iPadOS 17.5+ `didReceiveSqueeze`：工具（含新工具）/ 撤销重做 / 布线层 / AI 助手 |
| 工具栏 / 面板 UI | 🚧 | 工具坞改为横向滚动容纳 10 个工具；面板不可拖动/收起 |

## 9. 设置

| 项 | 状态 | 说明 |
| --- | --- | --- |
| AI 服务配置 | ✅ | 供应商、Base URL、模型、API Key（每供应商独立） |
| AI 安全与备份 | ✅ | 自动备份开关（默认开）、保留天数（默认 7）、备份数量、最近备份、清理过期、删除全部 |
| 编辑器与输入 | ✅ | 批注模式允许手指绘制（默认开） |
| 入口 | ✅ | 首页右上角齿轮；AI 面板左上角齿轮 |

## 10. 仍存差距 / 后续里程碑

1. **OpenRouting 真机联调**：`export_dsn` / `import_ses` 按 Specctra 规范实现，但未与 OpenRouting-iOS（FreeRouting 2.0.2 + Qt iOS）实际跑通往返。
2. **原理图深化**：层次化/多图纸、总线、由已有走线反推原理图连接、自定义符号。
3. **层叠与阻抗**：介质厚度、阻抗计算、盲埋孔、蛇形等长 UI。
4. **导入器**：EasyEDA JSON、Altium；KiCad zone/丝印文字解析。
5. **AI 自动布线 Agent 编排**、备份一键还原 UI、网络级高亮、DRC 点击定位、ES 面板拖动收起。

---

## 0.3.1 补充（OpenRouting 引擎 · 立创EDA 双版本导入）

| 能力 | 状态 | 说明 |
| --- | --- | --- |
| OpenRouting 引擎（Swift 版多轮拆线重布） | ✅ 含简化 | `OpenRoutingEngine`：网格 A* + 过孔换层 + 失败连接拆掉挡路走线所属连接后下一轮重布；默认最多 3 轮；进度事件与 OpenRouting `--progress` NDJSON 同 schema（`OpenRoutingProgressEvent.parse` 可读外部 CLI 日志） |
| 与 FreeRouting 任务互换 | ✅ | Specctra DSN 导出 + SES 导入（0.3.0 已有）；App 内为纯 Swift 引擎，不是 Qt 版 FreeRouting 二进制（🚧 不把 Qt 塞进 iOS） |
| 导入立创EDA 专业版 `.epro` / `.epro2` | ✅ | ZIP + `.epru` 日志解析；器件/焊盘/走线/过孔/板框/网络；底层贴片焊盘 `isBottomSide`；LAYER_PHYS 判层；>6 层合并；实测 8 层 347 器件样例通过。0.4：**ARC/CARC 按角度离散为折线（板框圆弧计入 outlineArcPts）；POUR/FILL→CopperPour（多环首环外其余为挖空、POUR 热焊盘、keepIsland→孤岛移除、FILL 网格样式）；REGION→KeepoutZone（prohibitType 映射禁走线/过孔/铺铜）；报告含 pours/keepouts** |
| 导入立创EDA 标准版 `.json` | ✅ | LIB/PAD(TRACK)/TRACK/VIA/OUTLINE 解析，1 单位 = 0.254 mm；0.4：**ARC→折线（SVG 弧离散）、COPPERAREA→CopperPour（含挖空环）、SOLIDREGION（实心→铺铜；cutout/npth→禁布区；10/11 层→板框/机械孔）、HOLE→无焊环机械过孔；报告含 pours/keepouts** |
| `.eprj2`（SQLite）/ `.eprj3`（文件夹） | ❌ | 仅支持 `.epro` / `.epro2` 归档与标准版 `.json` 导出文件 |


---

## 0.5.0 完成说明（全量补齐）

| 原 🚧/❌ 项 | 0.5.0 状态 | 说明 |
| --- | --- | --- |
| 多板拼板 | ✅ | `PanelEngine.panelize`：N×M、位号后缀 `_行列`、V-Cut 线、邮票孔（Via 近似）；UI「拼板」+ AI `panelize` |
| 自定义 DRC 规则 | ✅ | `DRCRule` 8 种检查 + 网络通配符 + 启用开关 + 预设；`ExtendedDRC` 接入 `DRCEngine`；UI 编辑器 + AI `add_drc_rule / update_drc_rule / list_drc_rules` |
| ERC 规则开关 | ✅ | `ERCRuleSet` 门控 5 项 ERC；UI 开关 + AI `set_erc_rules` |
| 盲埋孔 | ✅ | `Via.spanStart/spanEnd`，DRC `.viaSpan` 校验，检查器显示，AI `add_blind_via`（交互走线默认通孔换层） |
| 走线中自动打孔 | ✅ | `autoViaEnabled`（默认开）：交互走线遇异网冲突自动换层（短线+过孔+另一层+过孔），UI/规则面板/AI `set_auto_via` |
| 网络类自动线宽 | ✅ | 走线预览与落线按 `NetClass.trackWidth` 自动切宽 |
| 高亮同网络 | ✅ | 检查器按钮 + 右键菜单 + 渲染光晕；AI `highlight_net` |
| 逐层介质厚度图形编辑器 | ✅ | 「层叠编辑器」逐层铜厚/介质/εr + 实时总厚与 50Ω 线宽；AI `set_stackup` |
| 丝印文字编辑 | ✅ | `BoardText`：画布渲染、检查器放置、持久化；AI `add_text` |
| 尺寸标注持久化 | ✅ | `DimensionAnnotation`：测量即沉淀标注，渲染带尺寸线/箭头/数值；AI `add_dimension` |
| 用户封装库 / 封装编辑器 | ✅ | 参数化表单新建/删除、JSON 导入导出、`Documents/Footprints.json` 持久化；AI `register_footprint / delete_footprint / import_footprints_json / export_footprints_json`（暂不支持从 PCB 抓焊盘反建） |
| 版本历史 | ✅ | `VersionStore`：保存自动快照（30 天 / 80 份）、列表/还原/删除；AI `version` |
| 层次化原理图 | ✅ 引擎层 | `HierarchyEngine.flatten` 端口→父图网络改名合网；暂无图形化多页原理图编辑器 |
| Altium 导入 | ✅ ASCII | `AltiumImporter.parse`（`.PcbDoc` ASCII `|RECORD=...|`，Track/Via/Pad/Component/Net）；二进制 OLE 文档不支持 |
| `.eprj2` / `.eprj3` 导入 | ✅ 有限 | `.eprj3` 文件夹直读；`.eprj2` 纯 Swift 文本块启发式提取（非完整 SQLite 引擎） |
| IPC-2581 / ODB++ / STEP | ✅ 最小完备 | IPC-2581 单 XML（网络/器件/BOM/走线）；ODB++ 标准目录最小特征集；STEP 为板+器件盒体近似（非精确 3D 封装模型） |
| 钻孔表自定义格式 | ✅ | markdown/csv/tsv/html/json，列可裁剪；UI 导出 + AI `export_drill_table` |
| 装配图 | ✅ | SVG 顶/底双视图（板框、器件轮廓、焊盘、位号）；UI 导出 + AI `export_assembly_svg` |
| Gerber 导入 / 编辑 | ✅ | `GerberImporter.importInto`（RS-274X，默认 y 翻转；线/闪光/区域）；ExportSheet 文件选择 + AI `import_gerber` |
| 一键自动流程 | ✅ | `AutoFlowEngine.run`：网络类预设→差分对识别→自动布线→等长→DRC/DFM；UI + AI `auto_flow` |
| Push & Shove | ✅ 增强 | 推挤轮数默认 12 + 网络类间距；仍为迭代推挤而非任意几何精确求解 |
| AI 工具 | ✅ 70 个 | 新增 22 个：文字/标注/盲埋孔/DRC/ERC/自动打孔/高亮/拼板/板框/层叠/封装/导入 Gerber/自动流程/STEP/IPC/ODB/钻孔表/装配图/版本 |
