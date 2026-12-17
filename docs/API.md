# 题迹 2.2.2 服务 API

业务接口沿用 `/api/v1`，JSON 响应为 `{code,message,data}`。登录返回 Bearer Token 并设置同源 HttpOnly Cookie；移动端使用 Bearer，网页图片读取使用 Cookie。网页请求需同源。普通用户只能访问自己的题目、图片、导出和向量任务。

| 接口 | 权限 | 说明 |
|---|---|---|
| GET `/api/v1/system/status` | 公开 | version、setup_required、registration_enabled、ocr_enabled、ai_enabled、embedding_enabled、urls |
| POST `/api/v1/system/setup` | 一次性凭据 | `{token,username,email,password,education_stage}`；创建初始管理员 |
| GET/PUT `/api/v1/admin/settings` | 管理员 | 读取脱敏设置或保存设置，保存后生效 |
| POST `/api/v1/admin/settings/test` | 管理员 | 同设置请求体；测试 LLM 模型列表与 Embedding 请求，不保存 |
| POST `/api/v1/admin/settings/models` | 管理员 | 用设置页当前填写的 `{kind:"ocr"|"analysis", saved_name?, config}` 请求该模型服务的模型列表，返回 `{models:[...]}`，不保存设置 |
| GET/POST `/api/v1/admin/users` | 管理员 | 列出用户；以 `{username,email,password}` 创建普通用户 |
| GET `/api/v1/vector-jobs` | 登录 | 当前用户 pending/done/failed 数量 |
| POST `/api/v1/vector-jobs` | 登录 | 重新调度当前用户未完成任务 |
| GET `/api/v1/files/content/{objectKey}` | 文件所有者 | 图片二进制，objectKey 为上传响应中的服务端路径 |
| POST `/api/v1/auth/logout` | 同源 | 清除浏览器会话 Cookie；客户端仍需清除本地 Token |
| GET `/api/v1/ai/model-providers` | 登录 | 已配置的分析模型服务商列表 `{list:[{provider_name,provider_type,base_url,configured_model}]}`，默认服务商置顶 |
| GET `/api/v1/ai/model-providers/{name}/models` | 登录 | 拉取指定服务商的模型列表 `{provider_name,list:[{model_name}]}`；服务商不存在返回 404 |

设置示例：

```json
{
  "registration_enabled": false,
  "ocr": {"name":"qwen","model":"qwen3.6-plus","api_key":""},
  "models": [{"name":"example","provider_type":"openai_compatible","base_url":"https://example.com/v1","model":"example-model","api_key":"your-key"}],
  "embedding": {"provider_type":"openai_compatible","base_url":"https://example.com/v1","model":"embedding-model","api_key":""},
  "download_url":""
}
```

读取设置时已有密钥显示 `__KEEP__`；回传此值保留密钥。清空 OCR/Embedding 密钥会停用对应功能；移除 models 项会停用对应 LLM 服务。模型服务密钥不能从读取接口取回。更换 Embedding 模型/服务地址会重新调度向量，旧模型向量不会参与新模型搜索。

设置页的分析模型卡片先选择模型厂商（通义千问、DeepSeek、Kimi、OfoxAI、OpenAI、OpenRouter 或自定义 OpenAI 兼容），选择后自动填充默认服务名称与可编辑的接口地址。模型名称既可从厂商预设和“请求模型列表”结果中选择，也可直接手动输入；`POST /api/v1/admin/settings/models` 在保存前用当前表单内容探测模型列表，`saved_name` 指向已有服务项时沿用其已保存密钥。

创建或更新题目不再要求 AI 语义摘要；`source_image_id` 必须归当前用户，图片路径由服务器取回，不信任调用方填写的 URL。相似题按 `vector_type` 选择两种互不混用的策略，省略时默认 `knowledge`（旧值 `semantic` 仅为兼容而映射到 `knowledge`，不再生成或检索题目语义向量）：

- `knowledge`：只按同用户、同学科且已确认题目的知识点、解题方法、题型标签召回，同类标签命中即可入选，多项命中的权重更高；该策略不调用 Embedding，模型未配置或不可用不影响标签召回。
- `mistake`：只按错误类型向量召回（要求录入错解；如有仍有效的错因摘要则优先使用，否则用错解过程），按余弦相似度排序，同错因标签不参与加权、也不会补回没有向量的候选；`use_tag_filter: true` 仅把候选收窄为与查询具有共同错因标签的题目。本版排除余弦相似度低于 `0.60` 的候选，不用低分题凑数；该分数不是正确率。缺少错解返回 `missing_solution`；索引未完成且未找到题目时返回 `indexing`；无合格候选返回 `no_matches`。模型不可用时返回错误，不退化到标签召回。错因向量格式为 3，旧格式不参与检索。

发行版本是 `2.2.2`，API 前缀仍是 `/api/v1`。题库与中转功能建议使用同版本的客户端和服务端；学习接口见 [题库和练习接口](STUDY_TOOL.md#数据与接口)。

移动端也可使用 `POST /api/v1/vector-jobs/retry`，与 `POST /api/v1/vector-jobs` 相同：重试当前用户尚未完成的任务。

## 更新与复习

- `GET /api/v1/updates/latest?platform=android&arch=arm64`（公开）：从 GitHub 正式 Release 查询，缓存一小时；返回 `version,current_version,description,release_url,download_url,platform,arch`。省略平台则匹配电脑服务的平台／架构，无对应包时下载地址为空。网络失败返回 502。旧 `mobile/latest-version` 保留字段映射。
- `GET /api/v1/reviews/summary`：当前用户到期数量 `due` 和最近 100 份练习 `sessions`（`id,created_at,total,done`）。
- `POST /api/v1/reviews/sessions`：`{subject?,tag_ids?:number[],mastery_status?,count?:number}`，默认十题，范围 1–100；优先到期，标签采用任一匹配。返回 `id,requested_count,created_at,items`。题目不足按实际数量生成；无题返回 400。
- `GET /api/v1/reviews/sessions/{id}`：返回练习及题目、标准答案、自评结果和删除标记，供跨端续练。
- `POST /api/v1/reviews/sessions/{id}/results`：`{question_id,submission_id,result,note?}`；`result` 为 `forgot|partial|correct`。返回 `mastery_status,due_at`。同一用户的 `submission_id` 幂等，已答题用其他标识再次提交返回 409；非本人练习返回 404，已删除题目返回 410。
- `GET /api/v1/reviews/history`：最近 100 次复习，包含题目、自评、掌握状态、笔记、复习时间及下次时间。

计划时间与练习创建时间采用 Unix 秒；复习历史的 `reviewed_at` 为日期时间字符串。首次或到期答对依次安排 1、3、7、14、30 天，连续三次有效答对后掌握；提前答对不推进。不会／模糊清零连续次数并安排次日复习。数据仅当前用户可访问。

错题列表继续使用 `tag_ids` 逗号分隔参数，现按标签 ID 精确匹配，不再按名称混淆类型。关键词匹配题干、摘要、错误解答和有效标签，忽略大小写、空白与 LaTeX 排版符号。

本版数据库结构版本为 7，保留旧题目、掌握状态及学习历史。自动迁移前仍建议另做数据目录备份。

## 2.2 桌面中转

使用同一套业务 API 和原有登录响应。桌面中转的令牌只在签发它的数据集和设备有效。退出时客户端向 `POST /api/v1/auth/logout` 提交当前会话，服务端注销会话并在最后一个会话结束时关闭模型子进程。

| 接口 | 权限与用途 |
|---|---|
| GET `/api/v1/system/status` | 公开，新增 `mode`、`dataset_id`。中转提供 `secure_port`、`relay_ready`、`revoked`，上游提供 `sync_protocol` |
| GET / POST `/api/v1/desktop/mode` | 限本机回环和启动时分配的 `X-Desktop-Token`。切换还需当前管理员，首次选择和中转恢复时例外 |
| GET / POST `/api/v1/admin/relay/devices` | 云端管理员列出设备或提交 `{"slot":1}` 撤销授权 |
| GET / POST `/api/v1/relay/status` | 读取当前用户同步进度或立即重试。本机管理员可查看全机数量 |
| GET / POST `/api/v1/relay/conflicts` | 列出本人冲突，提交 `{"op":"…","choice":"both"}`。可选 `local`、`remote`、`both`，最后一项会采用云端版本并归档本地内容 |
| GET `/api/v1/relay/archive` | 导出本人保留的冲突副本 |

`/api/v1/relay/status` 和桌面首次同步时的 `/api/v1/desktop/mode` 返回 `progress`。阶段 `phase` 为 `idle`、`pull`、`apply`、`push`、`download` 或 `retry`。`done` 与 `total` 按阶段统计记录数或附件数。总数未知或当前用户无权查看全机数量时，`total` 为 0。

从独立云端切换后，仅授权中转的管理员在本机登录且副本就绪时，`GET /api/v1/desktop/mode` 才可能返回 `local`，含来源和目标账号、待导入题数及本次切换的 `offer`。旧版授权缺少本地账号绑定时，若返回 `verify_local: true`，先向同一地址提交 `{"mode":"verify-local","password":"…"}` 在本机验证独立云端管理员并获取预览。验证不会触发导入。用户确认后向同一地址提交 `{"mode":"import","offer":"…","confirm":true}`。接口只从原独立库只读复制新增学习数据，提交成功后唤醒上传队列。`skipped` 为跳过的失效试卷数量。上传完成情况以同步状态为准。

**设备协议**统一使用 HTTPS POST `/api/v1/sync/v1/` 下的专用接口，返回协议对象。`identify` 协商版本，`enroll` 校验管理员并签发设备授权。其余接口要求 `Authorization: Device …` 和 `X-Questrace-Instance`，设备授权不接受普通业务 JWT 替代。`pull` 负责分批快照、增量拉取、长轮询及密文配置，`push` 接收带版本和幂等标识的差量，`read`、`write` 传输文件块，`vectors` 按题目版本补齐向量缓存。`login` 与 `renew` 额外校验用户身份或有效会话证明，`settings`、`test`、`models`、`create-user` 需再次验证云端管理员。

配置由云端加密，密文与实例、设备编号和配置版本绑定。未解锁时只同步密文。会话证明使用设备安全存储和当前会话令牌共同保护。模型调用在独立本地进程解密执行，导入、自动批改、向量生成等持久任务由云端统一执行。云端密钥不会写入中转配置文件或向手机返回。独立模式沿用原来的配置存储。

**部署**先备份再升级 Linux。反向代理需要支持长轮询、压缩请求、足够的上传限制和超时时间。不要记录认证头、验证头或请求体。云端可继续接受普通客户端直连。数据库版本 6 首次升级自动保留旧库，首次授权时创建同步索引。旧二进制无法直接打开新版本数据库。
