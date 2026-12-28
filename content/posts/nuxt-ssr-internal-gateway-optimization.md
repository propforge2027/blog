---
title: "Nuxt SSR 性能优化实战：让服务端请求直达 Kubernetes 内网网关"
subtitle: "从外部域名绕行到集群内部服务发现"
slug: "nuxt-ssr-internal-gateway-optimization"
date: 2026-12-28
lang: zh
minutes: 7
words: "3,266"
summary: "一次电商买家端 SSR 网络链路优化：通过 Kubernetes Service DNS 直连 API Gateway，同时保留浏览器、本地开发、独立站和特殊路由的原有行为。"
tags: ["Nuxt", "SSR", "Kubernetes", "性能优化", "微服务"]
---

# Nuxt SSR 性能优化实战：让服务端请求直达 Kubernetes 内网网关

在微服务架构中，页面慢并不一定意味着业务接口执行慢。有时，明明两个服务同处一个 Kubernetes 集群，请求却先经过对外入口，再被转发回集群。

本文记录一次电商买家端 Test 环境的实际优化（真实域名、服务名、命名空间等部署标识已替换为通用示例；历史性能数据保留）：在不改变 API 契约和现有业务逻辑的前提下，让 Nuxt SSR 的普通后端请求通过集群内部网关发起，减少不必要的网络绕行。

## 一、问题背景：为什么 SSR 也在请求外部域名？

项目采用 Nuxt 构建买家端 PC 和 H5 页面，后端服务通过 Kubernetes 部署，并由统一的 API Gateway 提供接口。

之前，PC 测试环境的公共 API 地址同时作为浏览器和 SSR 的默认请求入口：

```dotenv
NUXT_PUBLIC_API_BASE=https://test.example.com:1443/api/v1/
```

对于浏览器，这是合理的，因为用户不在集群内。但 Nuxt SSR 本身在 Kubernetes 中运行，继续访问这个地址，就可能产生不必要的域名解析、外部入口代理、TLS 握手和网络转发。

实际额外开销取决于 DNS、连接复用和网络拓扑，不能仅凭架构图断言每个请求都会经历所有开销。

首次页面渲染期间，SSR 需要获取部分分类、商品等数据。对于必须等待的接口，请求链路上的额外等待会传导到 HTML 的 TTFB（Time to First Byte）。

## 二、优化前后请求链路

### 优化前：SSR 经对外入口回到集群

```text
用户浏览器
     │
     ▼
Nuxt SSR（Kubernetes 内）
     │
     ▼
对外 API 域名 / 端口
     │
     ▼
Ingress 转发
     │
     ▼
api-gateway:8081
     │
     ▼
后端业务服务
```

### 优化后：SSR 通过 Service 直连网关

```text
用户浏览器
     │
     ▼
Nuxt SSR（Kubernetes 内）
     │
     │ 集群内部 Service DNS
     ▼
api-gateway:8081
     │
     ▼
后端业务服务
```

浏览器在客户端发起的 API 请求仍然沿用原有外部入口。只有符合条件的 Nuxt 服务端请求切换到内网地址。

| 对比维度 | 优化前 | 优化后 |
| --- | --- | --- |
| SSR 默认请求地址 | 对外 API 地址 | 集群内部 Gateway Service |
| 请求入口 | 对外域名 / Ingress | Kubernetes Service |
| TLS | 取决于公共 API 配置 | 本案例内网使用 HTTP |
| 浏览器请求 | 公共 API 地址 | 不变 |
| 后端业务接口 | Gateway 后的原有服务 | 不变 |

内网 HTTP 是本次 Test 环境的实际选择。若生产环境存在传输加密、安全审计或零信任要求，应沿用合适的安全策略，而不是一律取消 TLS。

### 为什么要使用内网 Gateway？

相比通过对外域名访问，这种方式通常具有以下优势：

- **减少转发环节**：避免经过不必要的外部负载均衡、Ingress 和对外入口。
- **降低接口访问延迟**：缩短请求路径，减少额外代理及连接建立开销，实际收益需要测量。
- **不需要硬编码后端 Pod IP**：调用方始终通过 Service 名称访问。
- **Service 地址保持稳定**：Gateway 扩容、重启或滚动升级时，只要 Service 本身仍在，调用入口无须随 Pod 更新。
- **避免内部流量绕行外部网络**：集群内服务之间通过受控内网通信，不必依赖对外入口。

## 三、为什么可以通过 Kubernetes Service 名称访问？

### 3.1 为什么可以直接访问？

Kubernetes 集群一般通过 CoreDNS 提供内部 DNS 服务。对于普通 ClusterIP 类型的 Service，CoreDNS 将 Service 名称解析为对应的 ClusterIP。随后，实际 HTTP 请求由 Service 数据面转发到可用的 Gateway Pod，而不是经过 CoreDNS 转发业务流量。

![Service DNS 解析与 Gateway Pod 请求转发示意图](/img/nuxt-ssr-internal-gateway/service-dns.png)

在本案例中，SSR 与 Gateway 位于同一命名空间，因此可通过 Service 短名称直接访问：

```text
http://api-gateway:8081/api/v1/
```

- `api-gateway`：Kubernetes Service 名称。
- `8081`：Service 暴露端口，不一定等同于容器端口。
- `/api/v1/`：原有 API 路由前缀。

假设 Nuxt 与 API Gateway 位于同一个 Namespace（示例为 demo-test），且使用默认 Kubernetes DNS 域，以下地址通常都能够解析到同一个 Service：

```text
http://api-gateway:8081
http://api-gateway.demo-test:8081
http://api-gateway.demo-test.svc.cluster.local:8081
```

同一集群但不同 Namespace 时，优先使用带命名空间的 Service 地址，例如 api-gateway.demo-test.svc；实际完整域名取决于集群的 DNS 域配置。

Service 提供稳定的服务发现入口。与直接使用 Pod IP 相比，即使后端 Pod 发生滚动升级或被替换，SSR 调用方仍可沿用相同的 Service 地址。其前提是 Service、端点、DNS 和网络策略均正常，并且请求路径由该网关实际提供。

### 3.2 如果不在同一个集群呢？

假设 Nuxt SSR 部署在 Kubernetes 集群 A，而 Gateway 部署在 Kubernetes 集群 B。

![跨 Kubernetes 集群访问方式示意图](/img/nuxt-ssr-internal-gateway/cross-cluster.png)

默认情况下，集群 A 中的 Service 短名称不会解析到集群 B 中的 Gateway，ClusterIP 通常也不可直接跨集群访问。此时仍需配置明确的可达入口，例如：

- 可路由的内网 IP 或内网域名。
- 私有负载均衡、API Gateway 对外入口。
- 已建立的跨集群网络与多集群服务发现机制。

如果两个集群已打通网络并配置相应 DNS、路由与安全策略，也可以采用受控的跨集群访问方案。不能单纯依靠相同的 Service 名称实现跨集群通信。

## 四、Nuxt 配置：分离服务端与客户端地址

PC 测试环境增加私有的内部 API 配置：

```dotenv
# 浏览器及原有公共访问入口
NUXT_PUBLIC_API_BASE=https://test.example.com:1443/api/v1/

# Kubernetes 内部 SSR 访问入口
NUXT_API_BASE_INTERNAL=http://api-gateway:8081/api/v1/
```

在 Nuxt runtimeConfig 中，将内部地址放在 public 外部：

```ts
export default defineNuxtConfig({
  runtimeConfig: {
    apiBaseInternal: process.env.NUXT_API_BASE_INTERNAL || '',
    independentSiteEnabled: false,

    public: {
      apiBase: process.env.NUXT_PUBLIC_API_BASE || '',
    },
  },
})
```

这段是配置示例，仅展示相关部分。内部地址由服务端读取；客户端使用原有的 `runtimeConfig.public.apiBase`。

未配置内部地址时，继续回退到原公共地址，不强制其他环境同时切换。

## 五、PC 端：在请求封装中选择内部地址

### 5.1 统一地址解析

PC 项目同时包含独立商家站。独立站必须继续通过现有站点的受控代理，不能直接绕过代理访问主站 Gateway。

```ts
interface SsrApiConfig {
  apiBaseInternal?: unknown
  independentSiteEnabled?: unknown
}

/** 独立站必须继续通过当前站点的受控代理。 */
export const resolveInternalApiBase = (config: SsrApiConfig): string => {
  if (String(config.independentSiteEnabled) === 'true') return ''
  return String(config.apiBaseInternal || '').trim()
}
```

在 `app/composables/useApi.ts` 中只替换 SSR 的默认请求地址：

```ts
let baseURL: string =
  (runtimeConfig.public.apiBase as string) || '/api/v1'

if (import.meta.server) {
  baseURL = resolveInternalApiBase(runtimeConfig) || baseURL
}
```

其余认证、语言参数、异常处理和业务接口调用继续由原有封装负责。

### 5.2 为什么 useFetch 不能简单地直接替换 baseURL？

Nuxt SSR 的数据可以在客户端水合时复用。项目中 useFetch 的请求选项参与缓存键计算，如果服务端和客户端初始化时直接采用不同的 baseURL，可能导致缓存键输入不一致，出现客户端再次请求的问题。

因此保留 useFetch 原有的公共 baseURL，只在实际请求拦截阶段改变服务端传输目标：

```ts
onRequest: async context => {
  if (import.meta.server && !restOptions.baseURL) {
    const internalBase = resolveInternalApiBase(config)
    if (internalBase) {
      context.options.baseURL = internalBase
    }
  }

  // 继续执行原有认证跟踪与请求处理逻辑
}
```

调用方显式指定的 baseURL 不会被覆盖。这是拦截器的关键代码片段，不应覆盖原有完整的认证与请求清理逻辑。

### 5.3 Nitro 服务端接口也要同步处理

并非所有请求都经由页面 composable。项目中的一级分类缓存接口和 SEO Sitemap 工具也会从 Nitro 服务端直接调用后端。

因此同时修改：

- `server/api/categories/first.get.ts`
- `server/utils/seoSitemap.ts`

一级分类调用还加入了明确的超时保护：

```ts
const response = await $fetch('/platform/category/list/first', {
  baseURL: resolveInternalApiBase(runtimeConfig)
    || String(runtimeConfig.public.apiBase),
  timeout: 3000,
  retry: 0,
  query: { lang: language },
  headers: {
    'Accept-Language': language,
  },
})
```

3 秒超时与禁用重试仅针对这处分类接口。其他接口是否需要类似保护，应根据接口 SLA 和业务错误处理机制判断。

## 六、H5 端：不能忽略 Ingress 特殊路由

H5 的请求体系与 PC 不完全相同。某些请求可能由 Ingress 分流到 Gateway 以外的服务，例如 AI 搜索、AI 图片和上传接口。

如果盲目将这些请求替换成统一 Gateway，可能出现 404 或绕开原有代理规则。

因此 H5 的地址解析增加了适用范围判断：

```ts
export function resolveSsrApiBase(
  config: { apiBaseInternal?: unknown },
  request: unknown,
  isServer: boolean,
  isDev: boolean,
): string {
  if (!isServer || isDev || typeof request !== 'string') return ''
  if (!request || /^(?:[a-z][a-z\d+.-]*:|\/\/)/i.test(request)) return ''

  const path = `/${request.split(/[?#]/, 1)[0]!.replace(/^\/+/, '')}`
    .replace(/^\/api\/v1(?=\/|$)/, '')

  // 这些路径可能由 Ingress 路由至非 Gateway 后端。
  if (/^\/(?:search\/ai|ai\/image|upload)(?:\/|$)/.test(path)) return ''

  return String(config.apiBaseInternal || '').trim()
}
```

普通请求通过以下方式选择地址：

```ts
baseURL: resolveSsrApiBase(
  config,
  url,
  import.meta.server,
  import.meta.dev,
) || baseURL,
```

H5 的 useFetchApi 同样在 onRequest 中修改请求实际目标，并在调用方自定义 baseURL 时保留原值。

| 请求场景 | 预期访问方式 |
| --- | --- |
| 集群内生产模式 SSR，普通接口 | 内部 Gateway |
| 浏览器请求 | 原公共 API |
| 本地 H5 开发 | 原公共 API |
| 未配置内部地址 | 原公共 API |
| H5 AI 搜索、AI 图片、上传接口 | 原有路由 |
| H5 绝对 URL 请求 | 原有地址 |
| PC 独立站 | 当前站点受控代理 |
| 显式自定义 useFetch baseURL | 保留调用方配置 |

## 七、本地开发与部署兼容性

### 为什么本地 dev:test 不使用集群 DNS？

因为普通本地开发电脑不在 Kubernetes 集群内部，默认没有集群 Service 的 DNS 解析能力，通常也无法直接访问 ClusterIP。如果本地开发也使用内部地址，反而会产生新的连接错误。除非开发机已通过 VPN、专用网络或 DNS 转发等方式建立了对应的集群访问能力。

| 运行环境 | 推荐访问方式 |
| --- | --- |
| Kubernetes 内 Nuxt 服务端 | 内网 Service 地址 |
| 本地 dev:test | 测试环境域名或可访问的 IP |
| 用户浏览器 | 对外 API 域名或 Nuxt 代理 |

**特别注意：** NUXT_API_BASE_INTERNAL 应当仅供 Nuxt 服务端（SSR、Server API 等）使用，不能直接作为浏览器的请求地址。

PC 的 dev:test 脚本显式清空内部地址：

```json
{
  "dev:test": "cross-env NUXT_API_BASE_INTERNAL= NODE_OPTIONS=--disable-warning=DEP0155 nuxt dev --dotenv .env.test"
}
```

H5 则在地址解析方法中通过 import.meta.dev 排除开发模式。

部署时应确认 SSR 实例真正加载了预期配置，并仅在能够访问目标 Service 的环境启用内部地址。不能把 Test 的内部配置无差别复制到其他环境。

## 八、实际验证过程

### 8.1 检查 Service 和后端端点

```bash
kubectl get svc -n demo-test api-gateway
kubectl get endpointslice -n demo-test \
  -l kubernetes.io/service-name=api-gateway
```

关注 Service 端口及可用端点，Service 存在并不等于后端实例正常。

### 8.2 在 H5 容器中验证 HTTP 连通性

```bash
kubectl exec -n demo-test deploy/nuxt-h5-ssr -- \
  node -e 'fetch("http://api-gateway:8081/api/v1/",{signal:AbortSignal.timeout(5000)}).then(r=>console.log("HTTP:",r.status)).catch(console.error)'
```

当时实际返回：

```text
HTTP: 404
```

这说明请求收到了 HTTP 响应，根路径可能没有对应的业务路由；不能把 404 当作连接超时，也不能据此断言 H5 实际页面请求已经使用内部网关。

进一步测试已知的只读一级分类接口：

```bash
kubectl exec -n demo-test deploy/nuxt-pc-ssr -- \
  node -e 'fetch("http://api-gateway:8081/api/v1/platform/category/list/first?lang=zh_CN",{signal:AbortSignal.timeout(5000)}).then(async r=>console.log("HTTP:",r.status,"body:",(await r.text()).slice(0,200))).catch(console.error)'
```

检查 HTTP 状态与业务响应是否符合预期。

### 8.3 检查构建产物

```bash
kubectl exec -n demo-test deploy/nuxt-pc-ssr -- \
  sh -c 'grep -Rl "http://api-gateway:8081/api/v1/" .output/server 2>/dev/null'

kubectl exec -n demo-test deploy/nuxt-h5-ssr -- \
  sh -c 'grep -Rl "http://api-gateway:8081/api/v1/" .output/server 2>/dev/null'
```

PC 当时匹配到：

```text
.output/server/chunks/nitro/nitro.mjs
```

H5 当时未匹配到该字符串。因此能够确认 PC 构建产物中包含内部地址、H5 容器到内部 Gateway 的 HTTP 连通性正常，但 H5 实际 SSR 请求是否已经切换仍需结合运行时配置和请求日志确认。

构建产物包含地址也不等于所有请求都一定走内网。最终应以实际 SSR 调用目标、网关访问日志或调用链为准。

### 8.4 测量 TTFB 与接口耗时

为了确定单项改造收益，可以在相同环境和缓存状态下连续采样：

```bash
for i in $(seq 1 10); do
  curl -sS -o /dev/null \
    --connect-timeout 5 --max-time 60 \
    -w 'HTTP=%{http_code} DNS=%{time_namelookup}s CONNECT=%{time_connect}s TLS=%{time_appconnect}s TTFB=%{time_starttransfer}s TOTAL=%{time_total}s\n' \
    https://test.example.com:1443/zh-CN
done
```

冷热缓存分别统计中位数及 P95，并记录 SSR 内部 API 单项调用耗时。单独进行只改变 Gateway 地址的前后对比，才能判断减少外部转发的实际贡献。

## 九、历史性能结果与测试覆盖

### 9.1 内网与对外入口的实际观测

历史排查截图记录了以下结果：

![内网 Gateway 65 ms HTTP 200 与对外入口 10,316 ms 连接超时的对比](/img/nuxt-ssr-internal-gateway/latency-comparison.png)

| 请求入口 | 观察到的耗时 | 请求结果 |
| --- | ---: | --- |
| 集群内部 Gateway | 65 ms | HTTP 200 |
| 对外 Test 示例域名 | 10,316 ms | 连接超时 |

本次样本中，对外入口等待时长约为内网成功响应耗时的 158.7 倍（约 159 倍）。需要注意，外部请求最终失败，因此这个数值是等待时长之比，不能直接称之为正常响应加速 159 倍。它说明在当时的测试中，内部链路能够正常访问，而对外链路出现连接异常。

数据来源为历史截图，不是本文重新执行的压测；请求的完整测试条件未随截图提供。

### 9.2 首页整体指标

历史买家端 Test 首页整体性能治理的数据：

| 阶段 | 首页 TTFB | 总耗时 |
| --- | ---: | ---: |
| 整体优化前 | 36.8 s | 未记录 |
| 整体优化后首次访问 | 2.073 s | 2.105 s |
| 整体优化后二次访问 | 1.638 s | 1.644 s |

整体首次访问 TTFB 相比初期记录下降约 94.4%。

**以上包含多项性能优化因素，是整个治理阶段的观测结果，并非本次 Gateway 内网切换的独立收益。** 本文整理时未重新执行集群压测，也没有独立 A/B 实验数据，因此不能将 94.4% 的下降全部归因于内网改造。

PC 与 H5 均新增了 `test/ssr-api-base.test.ts`，覆盖内部地址选择、默认地址回退及请求选项兼容；PC 还覆盖独立站及一级分类超时配置，H5 覆盖特殊路由、绝对地址和开发环境。

## 十、风险控制与回滚

绕过 Ingress 后，原来依赖入口转发的部分能力可能不再生效。因此应重点验证：

1. **认证与上下文**：Authorization、Cookie、租户、语言等业务头依然正确传递。
2. **路由兼容**：普通接口确实由目标 Gateway 提供；特殊分流接口不受影响。
3. **安全策略**：检查入口限流、鉴权、访问控制和 Header 改写是否需要在 Gateway 或服务内部实现等效保障。
4. **水合与缓存**：检查 SSR 数据复用及浏览器是否产生非预期的重复请求。
5. **服务可用性**：检查 DNS、Service 端点、网络策略和超时，以及滚动升级期间的错误率。

若出现问题，回滚思路为：

- 清空或移除 `NUXT_API_BASE_INTERNAL`，使请求解析回退到原公共地址。
- 确保部署运行时有效覆盖构建期默认值，并按部署方式重新加载或重启 SSR 实例。
- 如果配置未能覆盖构建产物中的默认地址，则恢复上一份已验证的构建产物。
- 复测 PC、H5 首页、分类、详情、独立站及特殊接口。

该回滚不需要修改商品、订单等业务数据，也不涉及数据库结构变更。

## 十一、代码落地范围

本文基于实际项目改造整理，公开版省略仓库、人员、提交 ID 和部署环境识别信息。

| 模块 | 主要改动 |
| --- | --- |
| PC 买家端 | 私有 runtimeConfig、useApi、useFetchApi、一级分类缓存接口、SEO Sitemap、本地开发兼容及测试 |
| H5 买家端 | 私有 runtimeConfig、useRequest、useFetchApi、特殊路由排除及测试 |

代码已作示例化处理，部署命令中的服务名、命名空间和对外域名均为演示值，使用时需按自身实际部署替换。历史环境验证不代表本文示例地址实际在线，也不代表当前部署版本仍与历史一致。
## 十二、总结

这次优化遵循的原则是：

> 对于经过验证、具备等效安全与路由保障的同集群服务间调用，优先使用内部服务入口，外部客户端继续走原有对外入口。

真正值得复用的经验不只是替换一个 URL，还包括：

- 区分 SSR 与浏览器运行环境。
- 采用私有 Runtime Config，并保留未配置时的回退能力。
- 保证 useFetch 水合缓存键兼容。
- 保留开发环境、独立站、特殊路由和显式自定义地址的原有逻辑。
- 用实际接口、真实调用链、分阶段性能指标验证收益。

性能优化不应该只是增加改动，而是找出不必要的开销，以最小、可验证、可回滚的方式消除它。

---

发布说明：本文为脱敏公开版，域名、集群服务名称、命名空间和部署标识均统一使用示例；真实公司及仓库识别信息已省略。历史性能数据仅用于呈现当时的观测，不作为单项优化的普遍性能承诺。

