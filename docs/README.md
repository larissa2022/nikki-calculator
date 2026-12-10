# 项目文档索引

本文件是给人查看的文档目录和文件职责地图，不是 Codex 自动入口，也不维护另一套任务读取规则。

项目现状、需求完成情况及未解决问题见[项目交接文档](项目交接文档.md)。

AI / Codex 的唯一自动启动入口是仓库根目录 [`AGENTS.md`](../AGENTS.md)。任务读取顺序、条件文档、连续执行和启动回执均以 `AGENTS.md` 为准。

## 1. 核心执行文档

| 文档 | 唯一职责 | 不承担 |
| --- | --- | --- |
| [`AGENTS.md`](../AGENTS.md) | 自动入口、任务分类、读取路由、启动回执和最短连续批次摘要 | 完整强规则、PR 预算细则、长篇流程、产品决策、历史流水 |
| [项目强规则](ai/RULES.md) | 决策边界、强门禁、安全约束 | 具体命令、读取清单、临时任务状态 |
| [AI / Codex 工作流程](ai/WORKFLOWS.md) | 执行步骤、检查清单、执行单、验证、rollback、回传模板 | 正式 Rule、产品实现细节 |
| [Final 决策记录](ai/DECISIONS.md) | 已确认的产品和技术口径 | 待确认事项、临时推测、执行步骤 |

权威关系：

1. 读取路由和连续执行总则以 `AGENTS.md` 为准，具体操作步骤由 `WORKFLOWS.md` 展开。
2. 强门禁以 `RULES.md` 为准。
3. 操作流程以 `WORKFLOWS.md` 为准。
4. 当前执行状态以本地分支、工作区和开放 PR 为准。
5. 产品与技术 Final 口径以 `DECISIONS.md` 为准。

`docs/ai/CURRENT_TASK.md` 是可选的本机任务指针，已由 `.gitignore` 排除，不属于仓库文档或远程事实。它只在需要跨任务保存负责人优先级时使用，缺失不阻断执行。

## 2. 需求、规划与验证

| 文档 | 使用场景 | 不承担 |
| --- | --- | --- |
| [产品设计书](requirements/产品设计书.md) | 产品定位、目标用户、核心场景、功能边界 | Codex 执行步骤、数据库实现 |
| [需求文档](requirements/需求文档.md) | 需求背景、业务规则、风险、待确认事项 | 未确认事项的直接实现 |
| [操作手册](guides/操作手册.md) | 按搭配器与图鉴补录、陪审团、图鉴报错、积分、管理员、项目寄语与自愿打赏六章说明使用方法；保留社区共治 V2.1 和原等级设计，作为后续视频的步骤依据 | 新产品决策、生产发布许可、测试账号密码、数据库运维步骤 |
| [开发文档](planning/开发文档.md) | 将已确认需求拆成阶段、暂停点和验收标准 | Final 决策、具体 SQL / RPC 实现 |
| [技术实现文档](planning/技术实现文档.md) | 跨模块、RPC、RLS、schema、前端模块和测试方案 | 需求源头、未经确认的产品规则 |
| [缺陷文档](planning/缺陷文档.md) | 全量缺陷索引、未结束事项和常驻详情；历史详情按索引定位到归档卷 | 新需求设计、当前任务事实源 |
| [验收清单模板](ai/templates/验收清单模板.md) / 本地验收包 `tmp/验收清单.md` | 统一生成当前 Preview 人工验收的匿名模块、每账号一次登录模块、简单密码、数据、最短步骤与预期结果；按 [`WORKFLOWS.md`](ai/WORKFLOWS.md#62-验收包) 执行 | 仓库事实、长期密码存储、自动生效的发布许可 |

需求文档不等于执行单；未确认事项不得直接进入实现。大型业务任务通常按“Final 决策 → 需求 → 开发计划 → 技术实现 → 代码”的顺序核对，但实际读取范围仍由 `AGENTS.md` 根据任务路由。

## 3. 分支、环境与数据库

| 文档 | 使用场景 | 不承担 |
| --- | --- | --- |
| [分支与环境治理](governance/BRANCH_ENVIRONMENT_POLICY.md) | `main`、production、release、hotfix | 具体 git / gh 命令 |
| [数据库环境信息](database/环境信息.md) | Supabase project ref 和非敏感环境事实 | 密钥、token、真实用户隐私数据 |
| [数据库开发安全方案](database/数据库开发安全方案.md) | 数据库备份、development 验证、上线与 rollback | 当前业务任务状态 |
| [数据库变更记录](database/数据库变更记录.md) | 全量变更索引、未结束事项和常驻详情；历史详情按索引定位到归档卷 | 未执行规划、未经确认设计 |
| [schema 摘要](database/schema.md) | development 数据库结构相关任务 | production 实时事实 |
| [Supabase Review](database/SUPABASE_REVIEW.md) | 专项 Supabase 审查背景和命令 | 默认数据库执行入口 |

所有 database / Supabase 远端操作都必须遵守固定环境、授权分级、development 先验证和 rollback 门禁；技术指纹由 Codex 自动核对，production 和破坏性数据仍需单独确认。

## 4. 复盘与历史材料

| 文档 | 定位 |
| --- | --- |
| [协作复盘](ai/LESSONS.md) | Lesson、Pattern Candidate、Rule Candidate 和未采纳方案；不是执行规则 |
| [历史归档](archive/README.md) | 已结束报告和一次性审计；仅供追溯，不参与当前任务 |

记录型归档仅在常驻索引命中具体 BUG、migration 或 change name 时读取：数据库历史卷位于 [`archive/database/`](archive/database/)，缺陷历史卷位于 [`archive/defects/`](archive/defects/)。默认只打开索引指向的一个卷和一个目标章节。

历史材料不会因为存在于仓库中而自动生效。`docs/archive/**` 中的“当前”“下一步”“待确认”只代表记录当时，不得直接交给 Codex 执行。

## 5. 已收口的旧入口

以下职责已合并，不再保留独立文件：

- 旧 ChatGPT → Codex 执行单：已由 Codex 单人开发工作流替代，不再作为当前入口。
- 文档职责地图：并入本文件。
- Rejected Ideas：并入 `docs/ai/LESSONS.md`。
- Codex 历史报告与 Token 使用审计：迁入 `docs/archive/**`。

后续新增文档前，应先判断现有文件能否承担职责，避免重新形成多个入口。
