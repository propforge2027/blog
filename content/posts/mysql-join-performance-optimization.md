---
title: "一次 22 秒慢请求排查：从接口链路追踪到 MySQL JOIN 顺序优化"
slug: "mysql-join-performance-optimization"
date: 2026-12-24
lang: zh
summary: "从一次 22.62 秒的商品列表慢请求出发，通过日志与 MySQL 执行计划验证，用最小 JOIN 顺序改动将单次 SQL 实测耗时从 1101ms 降至 32.4ms。"
tags: ["性能优化", "MySQL", "微服务", "故障排查"]
---

> 一条平时看起来并不复杂的商品查询，在测试环境中竟然累计执行了 3800 多万次。沿着网关、商品服务和数据库逐层排查，最终发现：问题不一定出在前端，也不一定是缺少索引，而可能是后台高频 SQL 的执行计划。本文记录一次真实的性能排查过程，以及如何用两行 SQL 改动将单次测试耗时从约 1.1 秒降至 32ms。

**关键词：** MySQL 8.0、Spring Cloud、MyBatis、Feign、性能排查、JSON_TABLE、STRAIGHT_JOIN、EXPLAIN ANALYZE

## 1. 问题背景：为什么商家端打开商品列表这么慢？

项目采用微服务架构，前端分为买家端和商家端，共享部分后端商品服务及数据库资源。

在测试环境中，商家端进入商品管理页面时，偶尔需要等待十几秒甚至二十多秒。浏览器 Network 面板记录到一次商品分页请求耗时 **22.62 秒**。

![商品分页请求等待服务器 22.62 秒](/img/%E6%96%B0%E5%BB%BA%E6%96%87%E4%BB%B6%E5%A4%B9/ChatGPT%20%E5%9B%BE%E5%83%8F%202026%E5%B9%B412%E6%9C%8824%E6%97%A5%2016_33_47.webp)

*图 1：浏览器 Network：服务端等待 22.62 秒，而浏览器排队和下载时间很短。*

直觉上，人们很容易先去优化前端：页面缓存、重复请求、全局 Loading、组件拆分等。但对于一个明确耗时 22 秒的后端接口，应该先回答一个问题：**时间到底花在哪里了？**

整个排查遵循三个原则：

- 先看线上（本案例为测试环境）实际请求和服务日志，而不是通过代码猜测原因。
- 用链路时间戳将网关、业务服务、跨服务调用和数据库耗时分开。
- 先验证最小改动，再决定是否进行更复杂的架构优化。

> 本文对内部环境地址、商户标识和链路追踪标识进行了脱敏。文中 SQL 的数据库名和测试参数为示例，实际耗时及统计数据来自本次排查。

## 2. 第一步：用链路日志定位慢请求

### 2.1 Nginx 和网关日志

在 Nginx 日志中找到了商品分页请求：

```text
POST /api/v1/product/page?lang=zh_CN HTTP/2.0 200
```

随后按照该请求的 Trace ID 查询网关日志，关键结果如下（脱敏节选）：

```text
13:26:38.764 [Gateway] POST /api/v1/product/page
13:27:01.363 [Gateway] status=200 OK, duration=22599ms
```

网关记录的耗时是 **22.599 秒**，与浏览器的 22.62 秒基本一致。

![浏览器与网关耗时对比](/img/%E6%96%B0%E5%BB%BA%E6%96%87%E4%BB%B6%E5%A4%B9/ChatGPT%20%E5%9B%BE%E5%83%8F%202026%E5%B9%B412%E6%9C%8824%E6%97%A5%2016_34_06.webp)

*图 2：浏览器、网关请求及网关转发前处理时间对照。*

这说明该次请求的耗时绝大部分发生在网关接收请求之后的后端调用链中，不是浏览器下载资源或渲染页面导致的。但仅凭网关日志，还不能精确判断是业务服务、网络、数据库还是其他依赖在等待。

![约 99.9% 的请求耗时在网关记录中](/img/%E6%96%B0%E5%BB%BA%E6%96%87%E4%BB%B6%E5%A4%B9/ChatGPT%20%E5%9B%BE%E5%83%8F%202026%E5%B9%B412%E6%9C%8824%E6%97%A5%2016_34_22.webp)

*图 3：网关记录的 22.599 秒约占浏览器总耗时 99.9%。*

### 2.2 排查方向的关键决策：不要为了优化而优化

这里是整次排查的一个重要转折。最开始我也让 AI 分析商家端前端架构，它提出了页面缓存、公共接口请求去重、分类树缓存等方向。我结合实际使用体验和已经拿到的请求耗时，明确判断：**这些优化不是当前最大的性能收益点。**

当时我直接回复：“你说的这些，我觉得优化空间不大。”

![](/img/%E6%96%B0%E5%BB%BA%E6%96%87%E4%BB%B6%E5%A4%B9/ChatGPT%20%E5%9B%BE%E5%83%8F%202026%E5%B9%B412%E6%9C%8824%E6%97%A5%2016_34_32.webp)

*图 4：本人对前端优化优先级的实际判断，以及决定调整排查方向的过程。*

我随后明确要求：不要继续在前端缓存上投入时间，优先查商品列表后端慢接口，登录测试环境，沿 Nginx、网关、商品服务和数据库逐层追踪。

为什么要坚持这个方向？因为浏览器等待了 22.62 秒，网关却已经记录了 22.599 秒，**仅仅优化前端，不可能直接消除这段后端等待。** 应该优先找到耗时最大的环节，再选择有证据支持的具体优化。

这也是我对 AI 辅助研发的一个体会：AI 可以快速提供很多优化建议，但是研发人员必须结合真实业务体验、数据和收益判断，决定优先解决什么问题。好的性能排查不是把所有能优化的点都改一遍，而是先找最值得改的地方。

### 2.3 商品服务与 Feign 调用日志

由于原请求发生后商品服务容器被重新创建，原容器的业务日志已经无法直接获取。因此重新复现慢请求，并使用新的 Trace ID 进行跨服务关联。

| 时间 | 事件 |
| --- | --- |
| 15:14:22.647 | 网关接收到商品分页请求 |
| 15:14:22.656 | 商品服务接收到请求 |
| 15:14:22.659 | 进入商品分页 Controller |
| 15:14:34.375 | 商品服务发起分类信息 Feign 调用 |
| 15:14:34.597 | 分类服务完成处理 |
| 15:14:34.601 | 商品服务返回，日志记录耗时 11.945 秒 |
| 15:14:34.602 | 网关完成请求，总耗时 11.955 秒 |

从进入 Controller 到发起分类 Feign 调用，相差 **11.716 秒**，约占此次网关总耗时的 98%。

![网关总耗时 11.955 秒的阶段分解](/img/%E6%96%B0%E5%BB%BA%E6%96%87%E4%BB%B6%E5%A4%B9/ChatGPT%20%E5%9B%BE%E5%83%8F%202026%E5%B9%B412%E6%9C%8824%E6%97%A5%2016_34_52.webp)

*图 5：重新复现慢请求后，Feign 前阶段占据绝大多数耗时。*

![商品服务 Feign 前处理与后续耗时占比](/img/%E6%96%B0%E5%BB%BA%E6%96%87%E4%BB%B6%E5%A4%B9/ChatGPT%20%E5%9B%BE%E5%83%8F%202026%E5%B9%B412%E6%9C%8824%E6%97%A5%2016_35_09.webp)

*图 6：商品服务 Feign 前 11.716 秒，后续约 239ms；尚不能据此断言耗时全部来自 SQL。*

```mermaid
flowchart LR
    A["浏览器"] --> B["API 网关"]
    B --> C["商品服务：分页、批量关联、数据处理"]
    C --> D["分类服务：Feign"]
    D --> E["响应返回"]
    C -. "Feign 前约 11.716 秒" .-> F["重点排查区域"]
```

此时可以确认：不能把问题简单归结为分类服务慢，也不能仅凭这一结果推断所有时间都消耗在某条 SQL 上。商品服务内部还有分页 SQL、数据库连接等待、批量数据查询、JSON 解析等处理环节。

因此，下一步转向数据库实际执行统计。

## 3. 第二步：从 Performance Schema 找慢 SQL

MySQL 的 `performance_schema.events_statements_summary_by_digest` 可以按 SQL 指纹汇总执行次数、平均耗时、最大耗时、扫描行数等指标。

下面是一条可用于初筛的只读 SQL（数据库名请替换为实际名称）：

```sql
SELECT
    SCHEMA_NAME,
    COUNT_STAR AS execute_count,
    ROUND(MAX_TIMER_WAIT / 1e12, 3) AS max_seconds,
    ROUND(AVG_TIMER_WAIT / 1e12, 6) AS avg_seconds,
    SUM_ROWS_EXAMINED AS rows_examined,
    FIRST_SEEN,
    LAST_SEEN,
    LEFT(DIGEST_TEXT, 200) AS sql_text
FROM performance_schema.events_statements_summary_by_digest
WHERE SCHEMA_NAME = 'product_db'
ORDER BY MAX_TIMER_WAIT DESC
LIMIT 20;
```

这次检查得到了几类值得关注的 SQL：

| SQL 用途 | 累计执行次数 | 历史平均耗时 | 历史最大耗时 |
| --- | ---: | ---: | ---: |
| 搜索分类评分 | 666 | 8.748 秒 | 761.912 秒 |
| 商品状态数量统计 | 981 | 6.066 秒 | 193.032 秒 |
| 商品分页查询 | 45,107 | 37ms | 81.241 秒 |
| 商品销售国家查询 | 38,282,890 | 45ms | 57.979 秒 |
| 商品最后更新时间查询 | 38,282,872 | 约 0.4ms | 65.466 秒 |

其中，商品分页 SQL 平均耗时只有 37ms，历史最大值却超过 81 秒，表明存在显著的尾部延迟。

更引人注意的是，商品销售国家查询累计扫描了约 **349 亿行**，而且它和商品最后更新时间查询的执行次数几乎完全相同。

![高频调用累计 7656 万次，销售国家查询扫描 348.99 亿行](/img/%E6%96%B0%E5%BB%BA%E6%96%87%E4%BB%B6%E5%A4%B9/ChatGPT%20%E5%9B%BE%E5%83%8F%202026%E5%B9%B412%E6%9C%8824%E6%97%A5%2016_35_00.webp)

*图 7：两条相关 SQL 累计约 7656 万次，其中销售国家查询扫描约 348.99 亿行。*

### 3.1 不能把累计统计当作实时压力

这些指标是自统计开始以来的累计值，`LAST_SEEN` 代表最后一次观察时间，而不是最大耗时发生的时间。所以，仅凭 3800 多万次累计调用，还不能断言当前每秒有多少请求，也不能证明它就是商品列表慢的直接原因。

为判断当前负载，间隔 76 秒采集了两次统计快照：

| 指标 | 第一次快照 | 第二次快照 | 增量 |
| --- | ---: | ---: | ---: |
| 销售国家查询次数 | 38,283,436 | 38,283,524 | 88 |
| 销售国家累计执行时间（秒） | 1,739,956.840 | 1,740,028.601 | 71.761 |
| 销售国家累计扫描行数 | 34,903,421,987 | 34,904,152,867 | 730,880 |
| 商品更新时间查询次数 | 38,283,418 | 38,283,506 | 88 |

由增量计算：

```text
当前调用频率 = 88 / 76 ≈ 1.16 次/秒

采样期间单次平均耗时 = 71.761 / 88
                     ≈ 0.815 秒

采样期间单次平均扫描行数 = 730880 / 88
                         ≈ 8305 行
```

这条 SQL 的历史平均耗时为约 45ms，而这 76 秒内的平均耗时已经达到 **815ms**，约为历史均值的 18 倍。

![历史平均 45ms 与采样期间平均 815ms 对比](/img/%E6%96%B0%E5%BB%BA%E6%96%87%E4%BB%B6%E5%A4%B9/ChatGPT%20%E5%9B%BE%E5%83%8F%202026%E5%B9%B412%E6%9C%8824%E6%97%A5%2016_35_45.webp)

*图 8：当前平均耗时约为历史均值的 17.9 倍，单次平均扫描 8305 行。*

注意，71.761 秒是数据库语句执行时间的累计和，可能包含等待和并行执行，不能直接换算成 CPU 利用率。

## 4. 第三步：找到高频 SQL 的调用来源

通过代码搜索 SQL 对应的 Mapper 方法，定位到：

```text
ProductMapper.xml
  ├─ selectActiveSalesCountryCodes
  └─ selectSituationProfileUpdatedAt
       ↑
SituationProductProfileServiceImpl
       ↑
内部 Feign 接口
       ↑
商户画像加载与刷新逻辑
```

进一步检查发现，商户画像模块有一个周期性重建任务，会遍历活跃商户并刷新画像。对于没有手动配置经营国家的商户，实时加载画像时会读取商品销售国家信息，并为保证数据一致性进行再次读取和校验。

本地代码中，该重建任务默认使用 10 分钟的固定延迟调度（即上一次任务完成之后再等待相应间隔；实际环境配置可能覆盖默认值）。

在 76 秒采样窗口内，对商品服务内部销售国家接口的请求日志进行去重和分组，发现排名前 20 的不同商户，每个商户都出现了 **2 次** 请求。

```text
请求次数    商户标识（脱敏）
2           merchant_A
2           merchant_B
2           merchant_C
...
2           merchant_T
```

这与代码中的双重读取校验逻辑吻合，也解释了为什么销售国家查询和商品更新时间查询的数量始终接近。

但需要区分两件事：

- **已确认：** 存在批量访问不同商户、重复查询商品信息的现象。
- **高度怀疑：** 商户画像周期性重建任务或相关刷新流程是这批调用的触发源。仍应结合作业线程或任务执行日志完成最终归因。

既然高频调用短期内不能随意去掉（它还承担一致性校验职责），那么提高单次 SQL 的效率就是一个低侵入性的优化方向。

## 5. 第四步：分析 SQL 和索引

### 5.1 原始 SQL

业务逻辑是查询某个商户所有有效上架商品的销售国家编码。

商品可能配置多个销售国家，使用 JSON 数组存储。如果数组为空或 NULL，则回退到单一国家字段。

```sql
SELECT DISTINCT UPPER(TRIM(c.country_code)) AS country_code
FROM product p
JOIN JSON_TABLE(
    CASE
        WHEN p.sales_country_ids IS NOT NULL
             AND JSON_LENGTH(p.sales_country_ids) > 0
        THEN p.sales_country_ids
        ELSE JSON_ARRAY(p.country_id)
    END,
    '$[*]' COLUMNS (country_id BIGINT PATH '$')
) active_country ON TRUE
JOIN country c
    ON c.id = active_country.country_id
    AND c.status = 1
    AND c.deleted = 0
WHERE p.merchant_id = @merchant_id
    AND p.status = 1
    AND p.platform_status = 3
    AND p.deleted = 0
    AND active_country.country_id IS NOT NULL
    AND c.country_code IS NOT NULL
    AND TRIM(c.country_code) <> ''
ORDER BY country_code ASC;
```

`@merchant_id` 是 MySQL 会话变量示例，测试时应先设置为真实测试商户 ID；项目 Mapper 中实际使用 `#{merchantId}` 参数绑定。

### 5.2 是否缺少索引？

执行：

```sql
SHOW INDEX FROM product;
```

发现商品表已经具有联合索引：

```sql
idx_merchant_id_status_platform_status
    (merchant_id, status, platform_status)
```

这个索引覆盖了三个关键查询条件，并且后续执行计划也确认 MySQL 使用了该索引。

因此，本案例没有先新增索引，而是继续分析连接顺序。

### 5.3 EXPLAIN：真正值得怀疑的是 JOIN 顺序

原始 SQL 的执行计划节选：

| 顺序 | 表 | type | key | rows | Extra（节选） |
| ---: | --- | --- | --- | ---: | --- |
| 1 | c | ALL | — | 210 | Using where; Using temporary; Using filesort |
| 2 | p | ref | idx_merchant_id_status_platform_status | 19 | Using where; Distinct |
| 3 | active_country | ref | auto_key0 | 2 | Table function: json_table; Using temporary; Using index; Distinct |

MySQL 优化器选择了国家表 `country` 作为驱动表，再访问对应商户商品和 JSON_TABLE 的结果。

表中 `rows` 是优化器估算值，并非真实扫描行数；`Distinct` 优化也可能使部分连接提前停止。因此不能简单地将三个 rows 数值相乘并宣称是真实扫描量。

不过，当前计划有一个异常信号：国家表的 `filtered` 估算只有 0.9%，而该测试商户实际查询结果包含 210 个不同的国家编码。优化器的选择性估算很可能不准确。国家表驱动的连接计划还可能产生重复的商品访问或 JSON 展开，值得与商品表驱动方案进行对照。

![原 JOIN 执行顺序与建议测试执行顺序](/img/%E6%96%B0%E5%BB%BA%E6%96%87%E4%BB%B6%E5%A4%B9/ChatGPT%20%E5%9B%BE%E5%83%8F%202026%E5%B9%B412%E6%9C%8824%E6%97%A5%2016_35_57.webp)

*图 9：优化前国家表驱动，与建议先筛选商品再展开 JSON、关联国家的对照。*

```mermaid
flowchart LR
    subgraph OLD["原执行计划"]
        C1["country 全表扫描"] --> P1["按商户索引查询 product"] --> J1["匹配 JSON_TABLE"]
    end
    subgraph NEW["对照方案"]
        P2["先按商户索引过滤 product"] --> J2["展开销售国家 JSON"] --> C2["关联 country"]
    end
```

## 6. 第五步：两行 SQL 的最小化优化

MySQL 的 `STRAIGHT_JOIN` 可以约束连接顺序。基于前面的分析，我们希望先过滤商户商品，再展开销售国家 JSON，最后关联国家字典。

优化后的 SQL：

```sql
SELECT DISTINCT UPPER(TRIM(c.country_code)) AS country_code
FROM product p
STRAIGHT_JOIN JSON_TABLE(
    CASE
        WHEN p.sales_country_ids IS NOT NULL
             AND JSON_LENGTH(p.sales_country_ids) > 0
        THEN p.sales_country_ids
        ELSE JSON_ARRAY(p.country_id)
    END,
    '$[*]' COLUMNS (country_id BIGINT PATH '$')
) active_country ON TRUE
STRAIGHT_JOIN country c
    ON c.id = active_country.country_id
    AND c.status = 1
    AND c.deleted = 0
WHERE p.merchant_id = @merchant_id
    AND p.status = 1
    AND p.platform_status = 3
    AND p.deleted = 0
    AND active_country.country_id IS NOT NULL
    AND c.country_code IS NOT NULL
    AND TRIM(c.country_code) <> ''
ORDER BY country_code ASC;
```

整个变更只有两行：

```diff
- JOIN JSON_TABLE(
+ STRAIGHT_JOIN JSON_TABLE(

- JOIN country c ON c.id = active_country.country_id
+ STRAIGHT_JOIN country c ON c.id = active_country.country_id
```

这是一次纯查询执行计划优化：

- 不改业务条件和 NULL/空数组回退逻辑。
- 保留 DISTINCT 去重、排序、商品状态和逻辑删除过滤。
- 不改数据库结构，也不增加索引或缓存。
- 不改变接口参数和返回结构。

这里没有直接删除重复的画像查询，因为一致性校验可能具有业务意义，移除它需要额外的架构和业务正确性验证。

## 7. 第六步：EXPLAIN ANALYZE 实测对比

普通 `EXPLAIN` 可以看到优化器的预估计划，而 `EXPLAIN ANALYZE` 会实际执行 SELECT，并返回执行时间、行数和循环次数。

在同一测试商户上分别执行原始 SQL 与优化 SQL：

```sql
EXPLAIN ANALYZE
-- 在此处放入原始 SELECT 或优化后的 SELECT
```

两次结果都返回 210 条数据，根节点的实际结束时间分别为 1101ms 和 32.4ms。按照约定的测试顺序（先执行优化 SQL、再执行原 SQL）记录如下：

| 指标 | 原 SQL | 优化 SQL |
| --- | ---: | ---: |
| 根节点实际结束时间 | 1101ms | 32.4ms |
| 最终返回行数 | 210 | 210 |
| 单次测试耗时降低 | — | 约 97.1% |
| 单次测试加速比 | — | 约 34 倍 |

![单条 SQL 优化前 1101ms、优化后 32.4ms](/img/%E6%96%B0%E5%BB%BA%E6%96%87%E4%BB%B6%E5%A4%B9/ChatGPT%20%E5%9B%BE%E5%83%8F%202026%E5%B9%B412%E6%9C%8824%E6%97%A5%2016_36_07.webp)

*图 10：单次 SQL 对照样本的耗时和优化比例。*

![Test 环境单条 SQL 优化结果](/img/%E6%96%B0%E5%BB%BA%E6%96%87%E4%BB%B6%E5%A4%B9/ChatGPT%20%E5%9B%BE%E5%83%8F%202026%E5%B9%B412%E6%9C%8824%E6%97%A5%2016_36_21.webp)

*图 11：单次 SQL 测试耗时降低约 97.1%，仍需更多商户复测。*

```text
原始查询   1101 ms  |██████████████████████████████████████|
优化查询   32.4 ms  |█                                     |
```

```text
加速比 = 1101 / 32.4 ≈ 33.98
耗时降低比例 = (1101 - 32.4) / 1101 ≈ 97.06%
```

**关于实验结论的边界：**

- 这是单个商户、两次执行的实测对照，不是所有商户的平均性能或 P95。
- 两份返回的执行计划截图/表格文本均有截断，尚未拿到全部节点及实际 loops。版本归属依据当时约定的执行顺序，发表或部署前最好重新标注 SQL 并交替多次复测。
- 相同返回行数不等于已经完成逐条结果一致性验证。
- `EXPLAIN ANALYZE` 具有测量开销，不应直接等同于真实 HTTP 接口端到端耗时。
- 固定连接顺序不是万能优化：不同商户的数据分布、数据量、数据库版本变化后，需要重新验证执行效果。

## 8. 从单条 SQL 到整体系统：这次优化能带来什么？

虽然该 SQL 主要服务于商户画像刷新，但商品服务和数据库也是买家端、商家端多项商品业务的共享资源。

![后台 SQL 优化对商家端和买家端的间接收益](/img/%E6%96%B0%E5%BB%BA%E6%96%87%E4%BB%B6%E5%A4%B9/ChatGPT%20%E5%9B%BE%E5%83%8F%202026%E5%B9%B412%E6%9C%8824%E6%97%A5%2016_36_28.webp)

*图 12：从后台高频 SQL 优化到降低共享资源竞争，买家端与商家端可能间接受益。*

```mermaid
flowchart TD
    A["商户画像后台任务"] --> B["高频 SQL：商品销售国家"]
    B --> C["共享商品服务与数据库"]
    D["买家端：商品详情、首页及推荐"] --> C
    E["商家端：商品列表、商品管理"] --> C
    F["优化 SQL 执行计划"] --> B
```

如果优化后的查询性能在更多商户上依然稳定，那么可能获得这些收益：

| 业务场景 | 预期收益 | 影响方式 |
| --- | --- | --- |
| 商户画像刷新及态势分析 | 每次数据读取变快 | 直接 |
| 商家端商品列表、商品管理 | 降低共享资源竞争导致的尾部延迟 | 间接 |
| 买家端商品详情、商品推荐 | 提高相关后端请求响应的稳定性 | 间接 |
| 买家端首页 SSR | 如果其依赖的商品接口受数据库竞争影响，可能间接受益 | 间接 |

**不能据此宣称商家端的 22.62 秒慢请求已经解决，更不能宣称买家端、商家端整体都提升了 34 倍。**

另外，先前买家端首页还曾出现 SSR 容器访问外部域名回流超时的问题，那属于另一条独立的网络访问链路。通过内部网关访问后端的配置优化，与本文的 SQL 优化不是同一个问题。

## 9. 本地改动与验证状态

最终只修改了商品服务的 `ProductMapper.xml` 文件中 `selectActiveSalesCountryCodes` 方法的两处 JOIN。

| 验证项 | 结果 |
| --- | --- |
| 代码差异与格式检查 | 通过，两处 JOIN 变更 |
| Mapper XML 解析 | 通过 |
| SQL 契约测试 | 5 项通过 |
| 商品模块完整编译 | 未通过，本地公共依赖缺少 TodoLocalization 类 |
| Service 单元测试 | 未完成 |
| 代码提交、推送 | 尚未进行 |
| 测试环境部署 | 尚未进行 |
| 商品列表及买家端端到端性能回归 | 待验证 |

本次没有顺手修改无关的依赖问题，也没有改变数据库、服务配置或线上环境。

后续需要部署的是商品后端服务，不需要因为这两行 Mapper SQL 变更重新构建买家端或商家端前端。

## 10. 部署前后应该如何验证？

建议采用下面的检查清单，而不是只观察某一次打开页面的速度：

- [ ] 对多个不同商品规模和销售国家覆盖率的商户，交替执行原 SQL 与优化 SQL。
- [ ] 通过完整结果对比验证国家编码集合、排序和空数组回退逻辑一致。
- [ ] 保存完整 `EXPLAIN ANALYZE` 树，确认实际连接顺序、loops 和实际读取行数。
- [ ] 重新构建商品服务，完成已有单元和集成测试。
- [ ] 部署后按相同时间窗口采集 Performance Schema 增量，不直接比较跨越部署的累计均值。
- [ ] 验证销售国家接口的平均耗时和 P95/P99，以及数据库 CPU、连接等待和商品服务线程情况。
- [ ] 在后台画像任务运行期间，重复测试商家端商品分页接口，检查此前的长尾请求是否减少。
- [ ] 同样重复测试买家端首页 SSR、商品详情等关键路径。
- [ ] 若部分数据分布下出现性能回退，撤回这一 JOIN 顺序约束并重新检查执行计划。

## 11. 总结

这次排查最有价值的地方，并不是简单记住一个 `STRAIGHT_JOIN` 关键字，而是形成了一套可重复的性能分析方法：

```text
浏览器 Network 定位慢接口
    ↓
Nginx / 网关确定慢请求存在
    ↓
Trace ID 串联业务服务和跨服务调用
    ↓
Performance Schema 识别慢 SQL 与高频 SQL
    ↓
双快照增量采样区分历史统计和当前负载
    ↓
代码与实际日志共同定位调用来源
    ↓
SHOW INDEX + EXPLAIN 分析执行计划
    ↓
最小化 SQL 改动 + EXPLAIN ANALYZE 对照实验
    ↓
部署与端到端性能回归
```

性能优化不一定需要复杂的缓存体系，也不一定需要大规模重构。有时候，一次充分的日志追踪、一条正确的执行计划，以及两行有针对性的 SQL 修改，就足以消除一个明显的数据库开销。

但每一次优化都应该有准确的证据和清晰的验证边界：**单条 SQL 变快是已观测到的结果，整个系统变快则需要用实际业务请求继续证明。**

---

*本文为测试环境性能排查记录，数据已脱敏。写作时尚未完成部署及端到端效果验证；文中加速比仅代表上述单次 SQL 对照样本。*
