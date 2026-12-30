# 评论、留言板与访问统计

Hugo 继续由 GitHub Pages 托管。设置仓库变量 `COMMUNITY_API` 后，构建会切到同一个 Worker 提供的评论及统计接口。留空时使用原 Giscus、Abacus 和构建期评论计数。建议固定文章的 slug，改 URL 时同步迁移 D1 里的 page_key。留言板固定用 `guestbook`。

## 本地预览

在博客根目录执行以下 PowerShell 命令。建议 Node 24 或更高版本。

```powershell
cd community
npm ci
npm test
npm run preview
```

另开一个终端，在博客根目录启动 Hugo。

```powershell
$env:HUGO_PARAMS_COMMUNITYAPI = 'http://127.0.0.1:8787'
.tools/hugo/hugo.exe server --bind 127.0.0.1 --baseURL http://127.0.0.1:1313/ --port 1313
```

打开 [关于我](http://127.0.0.1:1313/about/) 或任意文章提交留言。在 [本地后台](http://127.0.0.1:8787/admin/) 输入 `npm run preview` 本次启动时在终端显示的随机密码。预览使用内存 SQLite，进程结束后数据和预览密码失效。若使用 Wrangler 模拟器，在 `community/.dev.vars` 设置 `LOCAL_DEV=1`、`SITE_ORIGIN=http://127.0.0.1:1313`、`AUTHOR_NAME` 和独立的 `ADMIN_PASSWORD`，执行 `npm run migrate` 和 `npm run dev`。仅本地回环地址支持免 Turnstile 验证和 HTTP 调试，管理接口始终要求登录。

## 设置管理员密码

在 community 目录打开 PowerShell。先确认当前 Wrangler 登录的是博客账号。已有 Worker 可以直接执行下面的命令。请在密钥提示出现后输入密码，建议用密码管理器生成至少 20 位的独立随机密码，保存在自己的密码管理器中。

```powershell
npx.cmd wrangler secret put ADMIN_PASSWORD
npx.cmd wrangler deploy
```

使用浏览器打开 `https://comments.myownisle.com/admin/`。Worker 从 Cloudflare Secret 读取管理员密码，密码去除首尾空白后至少需要 16 个字符。密码过短或未配置时登录关闭。每个 Cloudflare 节点按来源 IP 每分钟限制 5 次登录尝试。登录后由浏览器保存 8 小时的签名 Cookie，线上启用 Secure、HttpOnly 和 SameSite=Strict。退出会清除当前浏览器会话。更换密码时再次执行第一条命令，旧密码签发的会话随新版本生效而失效。密码只在本机交互提示中输入，不写入仓库、前端或 D1。

## Cloudflare 切换

1. 在 community 目录运行 `npx wrangler d1 create isle-community`。把返回的 ID 填入 wrangler.jsonc 的 database_id。用 `npx wrangler d1 migrations apply DB --remote` 在新库建表。
2. 确定 Worker 的自定义域名并在 wrangler.jsonc 配置路由。`/admin/` 显示密码登录页，管理接口校验登录会话，写操作还会校验来源。访客使用 `/api/*`。
3. 在 Turnstile 创建 Managed 组件，主机名填博客域名。Worker 配置见下表。先用 `npx wrangler deploy --dry-run` 检查打包，再部署到自己的账号，绑定选定子域名。密钥用 `npx wrangler secret put 变量名` 设置，重新发布时保留现有配置。`LOCAL_DEV` 仅供本机。请使用真实的 HTTPS 网站地址。
4. 先用 Worker 地址设置本地的 `HUGO_PARAMS_COMMUNITYAPI` 做预览构建。正式接口将校验博客 Origin 和 Turnstile 主机名。如需外部联调，请用独立测试库、对应预览站域名和测试密钥。验收后再切正式流量。
5. 如果有历史数据，先按下节导入。GitHub 仓库 Settings → Secrets and variables → Actions → Variables 添加 `COMMUNITY_API`，填 Worker 根地址，形如 `https://comments.你的域名`。运行 Deploy Hugo site to GitHub Pages。回退时清空该变量重新构建，切换期间 D1 新增的数据仍保存在 D1。

| 变量 | 值 |
| --- | --- |
| SITE_ORIGIN | 博客 hugo.toml 的 baseURL 去掉末尾斜杠，必须与浏览器的 Origin 完全一致 |
| AUTHOR_NAME、AUTHOR_EMAIL | 博主昵称，邮箱可选（用于防止冒用，使用 secret）。博主头像直接使用博客图标 |
| ADMIN_PASSWORD | 管理员密码，用 wrangler secret put 设置 |
| TURNSTILE_SITE_KEY、TURNSTILE_SECRET | 站点公钥和服务端密钥，后者用 secret |
| MAIL_FROM、RESEND_API_KEY | 可选，已验证发信地址和 Resend 密钥。两项都存在时展示订阅选项 |
| ADMIN_EMAIL | 接收所有新留言和访客回复的私人邮箱。用 Worker secret 设置，与 AUTHOR_EMAIL 独立 |

可在 wrangler.jsonc 顶层的 `vars` 配置非敏感变量。首次创建 Worker 后按上文设置管理员密码。上线前分别测试匿名访问后台被拒、真实访客提交、博主审批及回复、重复点赞、全站和文章计数。发信仅在直接回复公开后尝试，收件人取自勾选通知的父留言。邮箱的 SHA-256 标识用于等级统计与发言限频。博主使用博客标签页图标，访客使用其网址域名的 HTTPS `/favicon.ico` 或 `/favicon.png`，浏览器不发送来源页。未填网址或图标加载失败时显示昵称首字。地区来自请求的 country/city，设备由浏览器标识推断。

## 留言邮件通知

1. 在 Resend 的 Domains 中添加 `notify.myownisle.com`。在 Cloudflare 为该子域添加 Resend 给出的发信记录，检查 DKIM、SPF 均已验证。保留已有根域名收件记录。若使用其他发信子域，同步改 wrangler.jsonc 里的 `MAIL_FROM`。
2. 在 Resend 的 API Keys 创建一把仅有 Sending access 的密钥，限制到已验证的发信域名。进入 community 目录，在 PowerShell 执行以下命令。分别在两次交互提示中输入接收审核提醒的邮箱和 Resend 密钥。

```powershell
npx.cmd wrangler secret put ADMIN_EMAIL
npx.cmd wrangler secret put RESEND_API_KEY
npx.cmd wrangler deploy
```

3. 访客提交留言或回复时，系统立即尝试通知博主。待审内容和访客邮箱仅留在服务端，提醒邮件包含留言编号和审核入口。博主发布回复、访客回复从待审核变为已通过时，共用同一条通知规则：仅当回复公开，且其直接父留言的访客勾选了「回复时邮件通知我」，才给该访客发信。相同邮箱自回、重复通过、隐藏后恢复、未勾选以及启用前没有订阅记录的留言均不触发回复通知。
4. 用访客 A 的邮箱提交一条勾选通知的留言，检查博主收到待审提醒。通过后，用另一邮箱 B 回复 A，确认审核前 A 不会收到回复通知，审核通过后 A 收到一封。再在后台直接回复 A，检查 A 收到博主回复通知。邮件异步发送，出错时留言仍然保存。可通过 Worker 日志中的留言编号和 Resend 的 Emails 页面核对投递状态。

模板位于 `src/mail-template.js`。通知提供中英双语 HTML 和纯文本版本，使用博客的 `/apple-touch-icon.png` 印章。回复邮件保留公开回复的原文，最多 160 个字符。审核提醒不摘录待审内容。

## 历史数据导入

旧 GitHub Pages 的 `/blog/posts/...` 与新站 `/posts/...` 归到同一篇文章，草稿页的留言留在「已隐藏」中。旧点赞接口只在明确返回 Key not found 时按零处理，遇到限流会等待 65 秒后重试一次。正式导入前核对访客、评论、点赞记录，确认无旧数据冲突。

在新库接收正式评论前执行一次。Python 3.11+，先用默认配置构建 Hugo，再在 community 中执行 `python export.py`。设置有 Discussions 读取权限的 `GITHUB_TOKEN` 环境变量。只导入统计可以加 `--only stats`，只导入讨论可以加 `--only comments`。脚本读取 Abacus 计数和指定分类的 GitHub Discussions，生成本地 `legacy.local.sql`，核对页面映射和数量后再导入新库。

```powershell
npx wrangler d1 execute DB --remote --file=legacy.local.sql
```

旧计数放在 legacy 行，重复执行同一份 SQL 会覆盖历史基数，历史评论按 GitHub ID 去重。旧浏览和点赞只有累计值，无法还原日期和访客。讨论标题应对应文章路径，留言板为 guestbook。遇到未知标题、评论或单串回复超 100 条，脚本会中止，请先核对映射或扩展分页。隐藏和已注销账号的留言默认隐藏。导入后按文章核对楼层、回复及全站总数，完成切换前避免旧站继续写入造成差额。

## 统计口径

- 展示页面时只上报一次 view，Turbo 导航、后退和刷新各算一次。全站包含首页、归档、文章和关于页等。页面路径去掉查询和锚点。爬虫、屏蔽脚本、清除本地存储会影响统计精度。
- 北京时间每天按浏览器随机 ID 去重，全站 UV 跨页面只加一次。访客日标识只保留今天和昨天。匿名点赞使用页面与访客的联合主键，可取消。
- 文章在前台可见累计 30 秒记录一次有效阅读，正文末尾进入视口时记录一次读到底。两项独立。滚动位置仅存读者本机，后台显示近 30 天每日 PV/UV 和文章阅读排行。
- 一级评论首次通过时在所属页面占一楼，隐藏后保留楼号。回复计入总数，隐藏父级时整串从公开列表和计数中移除。访客等级取公开发言数平方根向下取整。每条访客留言均需审批。

[Cloudflare Access](https://developers.cloudflare.com/cloudflare-one/access-controls/applications/http-apps/authorization-cookie/validating-json/) · [Turnstile](https://developers.cloudflare.com/turnstile/get-started/server-side-validation/) · [D1](https://developers.cloudflare.com/d1/worker-api/d1-database/) · [Resend](https://resend.com/docs/api-reference/emails/send-email)
