# RunClassify.pas 使用说明（Altium Designer 21）

## 一、创建脚本工程并编译

1. 菜单 **File → New → Project → Script Project**（或 **New → Script Files → DelphiScript Unit**）。
2. 新建一个 `.PrjScr`（例如 `RunClassify.PrjScr`），保存到 `D:\Work\AD-library\`。
3. 在工程上右键 **Add New to Project → Script Files → DelphiScript Unit**，命名为 `RunClassify.pas`。
   - 或直接把本 `RunClassify.pas` 拷入工程目录，右键工程 **Add Existing to Project** 加入。
4. 双击 `.pas` 打开，工具栏点 **编译（Compile）**（或菜单 Run → Compile），确保下方 Messages 无错误（Error）输出。
   - 预期：`RunClassify.pas  compiled, 0 error(s), …`。

## 二、先 DRY_RUN 预览

5. 打开 `.pas`，找到 `Procedure RunClassify` 内配置区：
   ```
   DRY_RUN     := True;    // 保持 True
   WRITE_LOG   := True;
   MAX_PER_RUN := 200;     // 可改为 0=不限制，或按需减小分批
   ```
6. 运行：菜单 **DXP → Run Script**（或 Run 按钮），选择 `RunClassify` 主单元，勾选 `RunClassify` 入口，点 **OK**。
7. 观察 **Messages 面板**，并打开 `<脚本目录>\RunClassify-log.txt` 核对：
   - 每条 `[PLAN] 原名 ==> 新名 -> 目标库` 是否正确分类；
   - `[0-PAD]`、`[DUPLICATE]` 是否都归到了 11-ARCHIVE；
   - `[未分类]` 是否都归到了 10-MISC-TEMP（据此补关键词规则）。
   - 本阶段**不会改动任何库文件**。

## 三、正式分批执行

8. 确认预览正确后，把 `DRY_RUN := False`，保存脚本。
9. 再次 Run Script。
   - 脚本每次处理后会自动保存目标库：**切换目标库时保存上一个、结束保存最后一个**。
   - 若担心 AD21 卡顿，把 `MAX_PER_RUN` 调小（如 50），多跑几轮即可自动续跑（已存在的封装会被 `[已存在,跳过]` 安全跳过，不覆盖、不重复）。

## 四、关键约定

- **只复制不删除**：源库（贴片/插件/SOT封装/TQFP封装）原封装一律不动。
- **0 焊盘 → 11-ARCHIVE**，**名字含 "duplicate" → 11-ARCHIVE**，**未匹配 → 10-MISC-TEMP**。
- 目标库重名一律跳过（不覆盖）。
- 源库 `封装库.PcbLib`（本案目前磁盘上不存在）默认已从源清单剔除；若已恢复，把 `SourceLibCount` 改回 5 即可。
