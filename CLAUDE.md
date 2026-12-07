# CLAUDE.md

## 项目信息
Nova 是基于 [Kelivo](https://github.com/Chevey339/kelivo)（AGPL-3.0）的 Flutter LLM 客户端。

- 显示名：Nova
- Android applicationId：`fork.star.nova`
- 仓库：https://github.com/DEV-STAR-CN/NOVA.git
- 上游：https://github.com/Chevey339/kelivo.git
- 当前基础版本：v1.3.1（2186 提交，版本号 1.3.1+80）

## 改动原则
1. **补丁式、增量式修改**：以后还要继续合并上游，所以优先新增模块、包装层或薄接入点，不大规模改核心。能复用上游已有的就不重复。
2. **目的约束**：只做用户体验改进、修 bug、商业化。
3. **一个功能一个分支、一个提交**：feature 分支完成后 squash merge 到 main，保持主线提交清晰。
4. **干净**：无用代码核实两次后可删。
5. **归位**：新 UI / 代码放进现有分层（provider / service / page / widget），先评估副作用。
6. **修 bug**：先确认复现步骤 → 定位根因 → 确认这段代码在其他功能里的作用 → 从根源修并且不拆墙。

## 禁止
- 虚构不存在的 API、库或文件。
- 掩盖错误：删测试、注释核心逻辑、空 catch、返回假数据、用 `any` 绕过类型错误。
- 泄露真实密钥、凭证、个人信息到代码、测试、日志、文档、提交示例。
- 不经用户同意执行高风险命令（`rm -rf`、`git reset --hard`、`git push --force`、数据库 DROP 等）。
- 不自动提交或推送，除非用户明确要求。

## 每次改动前
1. 读取相关代码和文档；
2. 判断是否需要计划（涉及多文件、数据库、认证、新依赖、删除、架构调整时先写计划）；
3. 做最小必要改动；
4. 跑静态检查 + 相关测试；
5. 结构化报告（已完成 / 修改文件 / 验证结果 / 风险和限制 / 用户下一步）。

## 记忆管理
- 有价值的长期项目信息（架构约定、构建坑点、已确立的业务/技术决策、跨端适配结论）务必记录到记忆文件（外部记忆目录的 `MEMORY.md` 及分主题文件，或本地 `memory.md`）。
- 严禁在任何 `memory.md` / `MEMORY.md` 或记忆文件中记录签名密码、alias、keystore 路径、API Key、Token、Cookie 等敏感信息。
- 仓库内若使用 `memory.md` / `MEMORY.md`，必须保持在 `.gitignore` 中，禁止提交至 Git 仓库。

## 品牌和兼容性
- Dart 包名保持 `Kelivo`（和上游的 diff 最小）。
- 平台配置、用户可见文案改为 Nova。
- About 页保留"基于 Kelivo（AGPL）"的署名和源码链接。
- 新包名意味着用户要手动导出旧版备份、导入 Nova，不能直接覆盖升级。

## Git commit 归属
```
Co-Authored-By: Claude Opus 5.5 (1M context) <noreply@anthropic.com>
```

## 参考文档
旧 Celix 项目的功能方案存档（只作为参考，不照搬代码）：
- 总索引：`D:\NOVA\docs\legacy\README.md`
- 多 Key 与模型元数据：`D:\NOVA\docs\legacy\parts\01-multikey-model.md`
- 上下文节省 / Thinking 编辑器：`D:\NOVA\docs\legacy\parts\02-context-saving.md`
- 图像工具与 Operit 桥接：`D:\NOVA\docs\legacy\parts\03-image-operit.md`
- 备份 / 品牌 / 构建：`D:\NOVA\docs\legacy\parts\04-backup-brand-build.md`

旧代码完整归档：`D:\NOVA\backups\celix-legacy-20261022-123909.tar.gz`（含 .git，SHA256 见同名 .sha256 文件）
