# 交给 Hermes 在服务器上执行的任务

把本文件整体作为任务说明交给 Hermes（或逐条手工执行）。目标：让 aipm 应用在本机 `:3000` 跑起来，
并通过 Cloudflare 以 `https://aipm.codit.top` 对外提供 HTTPS 访问。

## 已知事实

- 本机已运行 **code-server**，`codit.top` 根域指向它。**不要修改它，不要改 Nginx 里它的 server 块。**
- 仓库：`https://github.com/ym1623/aipm.git`
- 应用：Next.js，监听 `3000`，健康检查 `GET /api/health`，数据存 Docker 卷 `aipm-data`（SQLite）。
- `compose.yaml` 有两个服务：`aipm-intelligence`（应用）与 `cloudflared`（隧道边车）。
  **只有当本机没有可复用的 Cloudflare 隧道时**，才需要 `cloudflared` 服务。

## 步骤

### 1. 先探测，不要动手改

```bash
docker --version
docker compose version
docker ps --format '{{.Names}}\t{{.Image}}'
systemctl is-active cloudflared 2>/dev/null || echo "no cloudflared systemd unit"
ss -lntp | grep -E ':3000|:8080|:443' || true
```

把结果原样记下来。第 1 条命令失败说明 Docker 没装，先执行：

```bash
curl -fsSL https://get.docker.com | sh
```

### 2. 取代码

```bash
cd ~
[ -d aipm ] && git -C aipm pull --ff-only || git clone https://github.com/ym1623/aipm.git
cd aipm
```

### 3. 配置 .env

只有 `.env` **不存在**时才创建，已存在就不要覆盖：

```bash
if [ ! -f .env ]; then
  cp .env.example .env
  printf 'PIPELINE_SECRET=%s\n' "$(openssl rand -hex 32)" >> .env
fi
```

默认保持 `DATA_MODE=mock`、`AI_PROVIDER=mock`（零成本、不调外部 API）。
只有当使用者明确提供 key 时，才改成 `openai` 并填 `AI_API_KEY`。

### 4. 启动

**判断走哪条路**：步骤 1 里如果看到活跃的 `cloudflared` 容器或 `cloudflared` systemd 服务，
走分支 A；否则走分支 B。

**分支 A — 本机已有隧道**

```bash
docker compose up -d --build aipm-intelligence
```

隧道不需要起。然后在 Cloudflare 后台（Networks → Tunnels → 该隧道 → Public Hostname）加：

| 字段 | 值 |
| --- | --- |
| Subdomain | `aipm` |
| Domain | `codit.top` |
| Type | `HTTP` |
| URL | `localhost:3000` |

**分支 B — 本机没有隧道**

需要使用者先在 Zero Trust → Networks → Tunnels 建一条隧道并拿到 token，写入 `.env`：

```dotenv
CF_TUNNEL_TOKEN=<token>
```

然后：

```bash
docker compose up -d --build
docker compose logs --tail=50 cloudflared
```

日志出现 `Registered tunnel connection` 即成功。

### 5. 验证

```bash
curl -fsS http://localhost:3000/api/health && echo OK
docker compose ps
```

等 Public Hostname 配好后：

```bash
curl -fsSI https://aipm.codit.top | head -3
```

期望 `HTTP/2 200`。

### 6. 报告

把以下内容回报给使用者：

- 实际使用的主机端口（是否 3000，若被占用改成了什么）
- 走的哪个分支（复用隧道 / 新建隧道），隧道 ID
- `/api/health` 的实际返回
- Cloudflare 后台还需要**人工**做的那一步（加 Public Hostname），以及要填的值

## 红线

- 不修改、不重启 code-server，不动根域 `codit.top` 的任何配置。
- 不删除 Docker 卷 `aipm-data`。
- 不删除或覆盖已有的 Nginx `server` 块；本方案不需要改 Nginx。
- 不把 `.env` 提交进 git，不把 `CF_TUNNEL_TOKEN` 写进任何文档。
- 端口 `3000` 被占用时不要杀掉占用进程，改用其他端口并在报告里说明。
