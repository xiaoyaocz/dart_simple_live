# 问题跟踪：GitHub

本项目的任务、问题和规格记录在 GitHub Issues。

- 仓库：`xiaofeng3539/dart_simple_live`
- 地址：https://github.com/xiaofeng3539/dart_simple_live/issues
- 操作工具：GitHub CLI（`gh`）。

## 仓库定位

在本项目目录操作前，执行 `gh repo view --json nameWithOwner`，确认结果为上述仓库。
涉及写入时显式指定 `--repo xiaofeng3539/dart_simple_live`，避免 fork 默认定位到上游。
保持任务信息在本仓库；技能来源仓库不是本项目的任务跟踪器。

## 常用操作约定

- 创建：使用 `gh issue create`，传入明确的 `--title`，多行正文优先用 UTF-8 文件配合 `--body-file`。
- 读取：使用 `gh issue view`，传入任务编号，读取 `number,title,body,labels,comments` 等 JSON 字段。
- 列表：使用 `gh issue list --state open --json number,title,body,labels,comments`，按状态及标签筛选。
- 评论：使用 `gh issue comment`；多行内容同样优先使用 `--body-file`。
- 标签：使用 `gh issue edit` 的 `--add-label` / `--remove-label`；状态映射见 `triage-labels.md`。
- 关闭：先发表评论说明处理结果，再执行 `gh issue close`。已关闭任务也用单独的评论操作补充说明。
- 技能要求“发布到问题跟踪器”时，创建 GitHub Issue；要求“读取相关任务”时，读取其正文、标签及评论。

上述命令中的任务编号、标题和正文以当前任务为准，不凭空创建演示问题。

## 父子任务与依赖

优先使用 GitHub 原生子任务及阻塞关系，而不是仅在正文中描述依赖。
当前 GitHub CLI 支持 `gh issue create` 的 `--parent`，以及 `gh issue edit` 的 `--add-sub-issue`、`--add-blocked-by`。
查询阻塞状态时只统计未关闭的阻塞任务；所有阻塞任务关闭后才视为可开始。

旧版 CLI 可使用 GitHub API；添加依赖或子任务时使用 Issue 的数字数据库 `id`，不是页面编号或 `node_id`。
如果目标仓库不支持原生关系，子任务正文以 `Part of #编号` 标记父任务，阻塞关系以 `Blocked by: #编号` 标记；父任务维护任务清单。

## Pull requests as a triage surface

**PRs as a request surface: no.**

GitHub 的 Issue 与 PR 共用编号空间。遇到不明确的编号时，先确认对象类型，再调用对应 CLI 操作。

## Wayfinder 约定

- 地图：一个使用 `wayfinder:map` 标签的 Issue，正文维护 Notes、Decisions-so-far、Fog。
- 子任务：优先关联为地图的原生子任务；不支持时使用父任务清单和 `Part of` 双向标记。
- 类型：使用 `wayfinder:research`、`wayfinder:prototype`、`wayfinder:grilling` 或 `wayfinder:task`，实际使用时再补建缺失标签。
- 待领任务：按地图顺序选取未关闭、无未关闭阻塞任务、无人负责的子任务。
- 领取：给任务指派当前账号；完成后先评论结果，再关闭，并在地图的决定记录中补上相关链接。
