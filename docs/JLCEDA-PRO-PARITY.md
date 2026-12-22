# JLCEDA 专业版（EasyEDA Pro）功能对照矩阵 · SwiftEDA 0.2.0

> 目标：**全面对标 JLCEDA 专业版，一个功能不少**；同时"鼠标功能保留、手指能用完整功能、Apple Pencil 更顺手"。
>
> 本文件诚实标注每一项能力的当前状态：✅ 已实现 · 🚧 部分实现（说明差距）· ❌ 尚未实现（说明计划位置）。
> 0.2.0 是单机纯 Swift 工程：**不依赖任何后端、不调用嘉立创私有接口**，所有数据保存在本机 `Documents/`。

图例：✅ 已实现并可离线使用 · 🚧 可用但有简化/缺口 · ❌ 未实现（后续里程碑）

## 1. 工程 / 文档

| JLCEDA Pro 功能 | 状态 | SwiftEDA 实现 / 差距 |
| --- | --- | --- |
| 新建工程（多模板） | ✅ | 首页模板卡（NE555 示例、空白板 60×40、80×60），`SampleDesigns` |
| 本地工程列表 / 打开 / 重命名 / 删除 | ✅ | `ProjectStore` → `Documents/Projects/*.swifteda` |
| 工程格式（JSON） | ✅ | `.swifteda`（`DesignCodec`，ISO8601、缺字段容错、版本号 `formatVersion`） |
| 工程信息（名称、板框、规则、统计） | ✅ | 检查器「工程概览」：器件/焊盘/走线/过孔/网络/布线长度/飞线/DRC |
| 自动保存 + 退后台保存 | ✅ | 1.2 s 防抖自动保存 + `scenePhase` 保存 |
| 多板 / 面板化（拼板） | ❌ | 计划：多 `Design` 组合 + V-Cut/邮票孔面板 |
| 版本历史 | 🚧 | 已有 AI 前自动备份（7 天）+ 撤销 60 步；无按工程的历史版本浏览 UI |
| 导入 JLCEDA / EasyEDA JSON、KiCad、Altium | ❌ | 计划：先做 KiCad `.kicad_pcb` 导入 |
| 导入/导出 `.swifteda` | ✅ | 导出面板「工程文件」；导入走「文件」App 分享打开（计划） |

## 2. 原理图 & PCB 数据模型

| JLCEDA Pro 功能 | 状态 | SwiftEDA 实现 / 差距 |
| --- | --- | --- |
| 原理图绘制（元件、导线、网络标签、总线、图框） | ❌ | 0.2.0 不含原理图编辑器；数据模型已预留 `Net`/`Component` 可双向关联 |
| 原理图 → PCB 同步（变更导入、交叉探测） | ❌ | 依赖原理图模块 |
| 层次化原理图 / 多图纸 | ❌ | — |
| PCB 图元：器件、焊盘、走线、过孔、网络 | ✅ | `Component` / `Pad` / `Track` / `Via` / `Net` |
| 覆铜 / 铺铜（Copper Pour / 网格铺铜、挖空、死铜移除） | ❌ | 计划：扫描线填充 + 与异网络避让 + Gerber 输出 |
| 泪滴（Teardrop） | ❌ | — |
| 丝印（位号、值、自定义文字、图形） | 🚧 | 渲染位号+值+1 脚标记+本体框；不可编辑丝印文字 |
| 板框任意形状（圆弧、异形、槽孔） | 🚧 | 仅圆角矩形 `BoardShape(width,height,cornerRadius)` |
| 禁止区域（Keepout / 布线区 / 器件禁放区） | ❌ | 计划：`BoardRuleArea` |
| 尺寸标注 / 文字注释 | 🚧 | 两点测量（mm/mil/Δx/Δy）；测量结果不持久化 |
| 自由绘图批注（Pencil） | ✅ | PencilKit 图层 `design.annotationData`，随工程保存 |
| 差分对 / 等长布线 / 阻抗控制 | ❌ | `DesignRules` 预留 `minTrackWidth` 等；差分对为下一里程碑 |
| 多层板（4/6/…层）、盲埋孔 | ❌ | 当前 2 层（F.Cu / B.Cu）+ 通孔过孔（PTH） |
| 层叠管理（Stackup、介质厚度） | ❌ | — |

## 3. 布局编辑

| JLCEDA Pro 功能 | 状态 | SwiftEDA 实现 / 差距 |
| --- | --- | --- |
| 选择 / 多选 / 框选 | 🚧 | 点选器件、焊盘、走线、过孔；无框选/多选 |
| 移动（半格吸附、板框约束） | ✅ | 选择工具拖动器件，半格栅格吸附，限制在板框内；走线/过孔不随动 |
| 旋转 90° | ✅ | 检查器按钮 / 右键菜单 / ⌘R / AI 工具 |
| 任意角度旋转 / 翻转到底层 | ❌ | 数据支持任意 `rotation`；UI 仅 90° |
| 删除 + 清理孤立网络 | ✅ | 检查器、Delete 键、右键菜单、AI 工具 |
| 复制 / 粘贴 / 多重复制 | ❌ | 计划：剪贴板 + 批量阵列 |
| 对齐 / 分布 | ❌ | — |
| 封装库（内置模板） | ✅ | 10 个模板：R/C 0603、LED 0805、SOIC-8、DIP-8、轴向电阻、径向电容、直插 LED、1×4 排针、2P 电源座 |
| 封装库（在线 / 用户库 / 导入 IPC-7351） | ❌ | 计划：用户封装编辑器 + JSON 导入 |
| 网络表 / 网络类（Net Class） | 🚧 | 网络按名称自动创建/继承；无 Net Class 规则 |
| 3D 预览 | ❌ | 计划：SceneKit 简易 3D 板/封装体 |
| BOM / 装配图交互 | 🚧 | BOM CSV 已可导出；无装配图渲染 |

## 4. 布线

| JLCEDA Pro 功能 | 状态 | SwiftEDA 实现 / 差距 |
| --- | --- | --- |
| 交互式走线（45° / 任意角） | ✅ | 走线工具：从焊盘起笔自动继承网络，45°/任意角度，拖拽预览，松手生成 |
| 线宽切换 | ✅ | 检查器多档线宽 + 设计规则 `trackWidth` |
| 换层 / 自动加过孔 | 🚧 | 过孔工具单独放置；走线中不自动打孔 |
| 推挤布线（Push & Shove） | ❌ | 计划：局部重路由（参考 OpenRouting / FreeRouting 集成） |
| 自动布线 | ❌ | `OpenRouting-iOS-Autobuild`（FreeRouting）已克隆参考，计划导出 DSN 调用 |
| 飞线显示（Ratsnest） | ✅ | 并查集 + Prim MST，可开关（顶栏 / ⌘L / 右键） |
| 过孔放置（继承网络） | ✅ | 过孔工具 / AI `add_via`；外径/钻孔取规则值 |
| 差分对 / 长度调节 | ❌ | — |
| 布线层切换 | ✅ | 检查器 / ⌘B / 右键菜单 / AI `set_active_layer` |
| 高亮同网络 | ❌ | 选中对象高亮已做；网络级高亮计划中 |

## 5. 验证（DRC 等）

| JLCEDA Pro 功能 | 状态 | SwiftEDA 实现 / 差距 |
| --- | --- | --- |
| DRC：线宽 | ✅ | `DRCEngine` `.trackWidth` |
| DRC：安全间距（不同网络铜箔） | ✅ | `.clearance` |
| DRC：孔径 / 焊环 | ✅ | `.drillSize` / `.annularRing` |
| DRC：板边距离 | ✅ | `.boardEdge` |
| DRC 结果列表 + 画布标记 | ✅ | 顶栏 / 检查器「DRC」→ `DRCSheet` 列表 + 画布红圈标记 |
| DRC 一键定位 | 🚧 | 列表展示位置；点击居中定位计划中 |
| 自定义 DRC 规则编辑器 | 🚧 | 设计规则可改（检查器 / AI `set_rules`）；无独立规则表 |
| 可制造性检查（DFM：阻焊桥、拼板、孔到板边） | ❌ | — |
| 电气规则检查（ERC） | ❌ | 依赖原理图 |

## 6. 制造输出

| JLCEDA Pro 功能 | 状态 | SwiftEDA 实现 / 差距 |
| --- | --- | --- |
| Gerber（RS-274X）：F.Cu / B.Cu / Edge.Cuts | ✅ | `GerberExporter`（直线、圆形/矩形焊盘、外框线宽），mm 单位 |
| 钻孔文件（Excellon，PTH） | ✅ | `PTH.drl`，公制 |
| BOM 物料清单 CSV | ✅ | `BOMExporter.csv`：Comment,Designator,Footprint,Quantity，位号自然排序（R1,R2,R10） |
| 贴片坐标 CPL/POS CSV | ✅ | `PlacementExporter.csv`：Designator,Val,Package,Mid X,Mid Y,Layer,Rotation，y 轴转为板底为原点 |
| 导出入口 | ✅ | 导出面板（顶栏分享按钮）逐项生成 + 系统分享；AI 工具 `export_gerber/export_bom/export_pick_and_place` |
| 一键打板 / 下单（嘉立创下单接口） | ❌ | 不调用第三方私有接口；手动把 Gerber/BOM/CPL 发给板厂 |
| Gerber 预览器 / CAM 编辑器 | ❌ | — |
| 钻孔表格 / 坐标表（用户可配置格式） | 🚧 | 固定 CSV 列；自定义脚本模板计划中 |
| IPC-2581 / ODB++ | ❌ | — |

## 7. AI 能力（0.2.0 新增）

| 能力 | 状态 | 实现 |
| --- | --- | --- |
| 用户配置供应商 | ✅ | 设置 → AI 服务：OpenAI 兼容（Chat Completions，含 OneAPI/OpenRouter/DeepSeek 等网关）或 Anthropic Claude（Messages API） |
| 用户配置 Base URL / 模型 / API Key | ✅ | 每个供应商独立存储（UserDefaults，仅本机），分段选择切换；可一键恢复默认地址 |
| 对话面板 | ✅ | 顶栏 ✨ → `AIChatView`：用户气泡、助手回复、工具调用轨迹（🔧 名称+参数、↳ 返回摘要）、错误提示、清空对话 |
| 给 AI 用的 PCB 操作接口 | ✅ | `PCBToolAPI` 27 个工具，与手动操作共用同一套 `EditorViewModel` 路径（自动入撤销栈、自动保存、Toast 反馈） |
| 「用户能干的 AI 也能」 | ✅（27 项） | 读状态/封装库/器件/选择、放/移/旋/删、走线、过孔、改规则、切层、图层可见性、选中、DRC、飞线、测距、视口、撤销/重做、保存、备份/列表/恢复、导出 Gerber/BOM/CPL |
| 多轮工具调用循环 | ✅ | 最多 10 轮（`AISession.maxToolRounds`），OpenAI `tool_calls` / Anthropic `tool_use → tool_result` 自动回填 |
| 每次发消息前自动备份 PCB | ✅ | 设置 → AI 安全与备份：**默认开**；`AIChatViewModel.send()` 先 `prune` 再 `BackupStore.createBackup(reason:"ai")`；备份失败中止发送 |
| 备份保留 7 天 | ✅ | 默认 7 天（1–60 可调），超期在下次备份时自动删除；设置页可手动清理 / 删除全部 / 查看最近备份 |
| 一键还原备份（用户手动） | ✅ | AI 工具 `list_backups` + `restore_backup`（恢复前状态入撤销栈）；设置里可查看备份列表（完整手动恢复 UI 计划中） |
| 流式输出（SSE） | ❌ | 当前为非流式请求（一次返回完整消息）；计划改为 URLSession bytes 流式解析 |
| 图像输入（截图问 AI） | ❌ | 计划：从画布渲染 PNG 作为多模态输入 |
| 自动布线 Agent（AI 规划 + OpenRouting 求解） | ❌ | 计划：AI 生成网络表/约束 → FreeRouting 求解 → 回填走线 |

## 8. 输入与交互（鼠标 / 触控板 / 手指 / Apple Pencil / 键盘）

| 输入方式 | 状态 | 实现 |
| --- | --- | --- |
| 手指：全部工具 | ✅ | 单指点按/拖动可用全部工具（选择、拖动、走线、过孔、放置、测量、批注） |
| 手指：平移 / 缩放 | ✅ | 双指拖动平移、双指捏合以两指中点缩放、空白单指拖动平移 |
| 手指：批注绘制 | ✅ | 默认允许（`.anyInput`），可在 设置 / 检查器 / 手柄关闭；关闭后仅 Pencil 落笔 |
| 鼠标：左键 | ✅ | 任何工具可用，等同单指 |
| 鼠标：悬停坐标 | ✅ | `UIHoverGestureRecognizer` 显示落点十字 + mm 坐标 |
| 鼠标：右键上下文菜单 | ✅ | `UIContextMenuInteraction`：选中 / 旋转 90° / 删除 / 放置过孔 / 放大到此处 / 布线层 / 视图开关 / 适应画布 / 撤销重做 |
| 鼠标滚轮缩放 | ✅ | `UIPanGestureRecognizer(allowedScrollTypesMask: .all, maxTouches: 0)`：竖直滚动缩放、横向平移 |
| 触控板：双指滚动 / 捏合 | ✅ | 滚动=缩放/平移；捏合缩放复用 `UIPinchGestureRecognizer` |
| 硬件键盘快捷键 | ✅ | ⌘Z / ⇧⌘Z / ⌘R / Delete / Esc / ⌘= / ⌘- / ⇧⌘F / ⌘G / ⌘L / ⌘B（`keyCommands` + `becomeFirstResponder`） |
| Apple Pencil：压感 / 倾斜 / 橡皮 / 颜色 | ✅ | PencilKit 系统工具面板（`PKToolPicker.shared(for:)`） |
| Apple Pencil：悬停预览 | ✅ | iPadOS 16+ 悬停落点 + 坐标（批注模式下让位给 PencilKit） |
| Apple Pencil：双击笔杆切换批注 | ✅ | `UIPencilInteraction` `didReceiveTap`（尊重系统「忽略」设置） |
| Apple Pencil Pro：轻捏快捷面板 | ✅ | iPadOS 17.5+ `didReceiveSqueeze`（`phase == .ended`，尊重系统偏好）：工具、撤销重做、布线层、AI 助手，一触即达 |
| 工具栏 / 面板 UI | 🚧 | 顶栏、图层面板、检查器、工具坞、Toast、帮助浮层；面板不可拖动/收起 |

## 9. 设置（0.2.0 新增）

| 项 | 状态 | 说明 |
| --- | --- | --- |
| AI 服务配置 | ✅ | 供应商、Base URL、模型、API Key（每供应商独立）；配置状态指示 |
| AI 安全与备份 | ✅ | 自动备份开关（默认开）、保留天数（默认 7）、备份数量、最近备份、清理过期、删除全部 |
| 编辑器与输入 | ✅ | 批注模式允许手指绘制（默认开） |
| 入口 | ✅ | 首页右上角齿轮；AI 面板左上角齿轮 |

## 10. 后续里程碑（差距最大的项）

1. **原理图编辑器 + 原理图↔PCB 同步**（最大缺口，决定"一个功能不少"能否成立）
2. **覆铜/铺铜、泪滴、禁止区域、任意板框、多层板/层叠管理**
3. **框选/多选、复制粘贴阵列、对齐分布、任意角度/翻转、网络高亮**
4. **推挤布线 + 自动布线**（集成 OpenRouting / FreeRouting）
5. **AI 流式输出、截图多模态、AI 自动布线 Agent、备份一键还原 UI**
6. **导入器（KiCad / EasyEDA JSON）与 3D 预览**