# 部署到 Cloudflare Tunnel（aipm.codit.top）

目标：应用跑在服务器 `:3000`，Cloudflare Tunnel 只做出站连接，**服务器不需要开放任何入站端口**
（不需要 22、80、443，也不需要公网 IP）。域名 `aipm.codit.top` 由 Cloudflare 提供 HTTPS 与加速。

## 0. 前提

- 服务器能访问外网（出站 443 必须通）。
- 服务器上装了 Docker 与 Docker Compose v2。

没装的话（Debian/Ubuntu）：

```bash
curl -fsSL https://get.docker.com | sh
```

## 1. 拿到一次 shell

`cloudflared` 装好之后就不再需要 ssh，但装的时候必须能在服务器上执行命令。可选入口：

- 云厂商网页控制台：阿里云「远程连接」、腾讯云「VNC 登录」、华为云「远程登录」；
- 宝塔 / 1Panel 面板自带的网页终端；
- 服务商工单：临时放通 22，或把 SSH 改到一个已开放的端口。

## 2. 在 Cloudflare 后台建隧道

1. 打开 <https://one.dash.cloudflare.com> → **Networks → Tunnels**；
2. **Create a tunnel** → 选 **Cloudflared** → 起个名字，例如 `aipm`；
3. 选择 **Docker** 环境，复制页面给出的 token（`eyJ...` 那一长串）。

先不急着填 Public Hostname，第 4 步再回来配。

## 3. 拉代码并启动

```bash
git clone https://github.com/ym1623/aipm.git
cd aipm
cp .env.example .env
```

编辑 `.env`，至少填：

```dotenv
CF_TUNNEL_TOKEN=<第 2 步复制的 token>
PIPELINE_SECRET=<随便生成一串长随机字符串>
```

如果需要真实数据抓取与 AI 分析，再填 `GITHUB_TOKEN`、`AI_PROVIDER=openai`、`AI_API_KEY` 等；
只想先看界面就保持 `DATA_MODE=mock` / `AI_PROVIDER=mock`。

启动：

```bash
docker compose up -d --build
docker compose logs -f cloudflared
```

日志里出现 `Registered tunnel connection` 就说明隧道通了。

## 4. 回 Cloudflare 配置域名

在刚建的隧道页面 → **Public Hostname** → **Add a public hostname**：

| 字段 | 值 |
| --- | --- |
| Subdomain | `aipm` |
| Domain | `codit.top` |
| Path | 留空 |
| Type | `HTTP` |
| URL | `aipm-intelligence:3000` |

保存后 Cloudflare 会自动创建 `aipm.codit.top` 的 CNAME（指向 `<隧道ID>.cfargotunnel.com`），
橙云默认开启。**不要手工去 DNS 页面再建一条，会冲突。**

## 5. 验证

```bash
curl -I https://aipm.codit.top
curl -s https://aipm.codit.top/api/health
```

期望：`HTTP/2 200`，健康检查返回 JSON 且状态正常。

## 6. 加速与缓存（CF 后台）

开启：

- **Speed → Optimization**：Brotli、HTTP/3 (QUIC)、0-RTT、Early Hints；
- **Caching → Cache Rules**：给 `/_next/static/*` 建一条规则，Edge TTL 设长（例如 1 年），
  Browser TTL 跟随 Edge；
- **SSL/TLS**：模式选 **Full (strict)**。隧道模式下 Cloudflare 与源站之间由 `cloudflared` 加密，
  边缘证书由 Cloudflare 自动签发，服务器不需要装证书。

关闭：

- **Rocket Loader** —— 会和 Next.js 的 hydration 冲突，必须关；
- 对 `/api/*` 不要开缓存。

## 7. 运维备忘

- 数据在 Docker 卷 `aipm-data` 里（`/app/data/aipm.db`），**别删卷**；
- `docker compose pull && docker compose up -d` 更新镜像，`docker compose logs -f aipm-intelligence` 看应用日志；
- 隧道 token 泄露等于别人能往你的隧道里塞流量，`.env` 不要提交；
- 内置定时任务（周报 `CRON_SCHEDULE`、每日快照）跑在容器内，时区由 `APP_TIMEZONE` 控制。
