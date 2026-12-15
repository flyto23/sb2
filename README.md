# sb2

轻量级一键脚本：**sing-box（Vless）+ Naive（Caddy）**，并内置 **Cloudflare Argo** 节点管理。

- 以原 `sb` 项目为主干，只保留 Vless 与 Naive
- 安装时依次询问 Vless 端口（默认 `55201`）、Naive 端口（默认 `55301`）等必要参数
- 参数确认后，先创建 Vless，再创建 Naive
- 安装过程只输出简短结果，例如 `Vless 安装完成`、`Naive 安装完成`
- 脚本运行结束后展示分享链接和文件位置
- 主菜单支持增删配置，可以单独添加或删除 Vless、Naive
- Argo 快速隧道和固定隧道会自动创建 Vless / Vmess WS 节点并输出分享链接
- 统一配置目录：`/etc/sb2`
- 快捷命令：`sb2`，直接进入主菜单
- 自动检测 IPv6；不可用时提示并跳过所有 IPv6 节点
- 卸载会清理服务、程序、配置、证书、日志、防火墙放行、Argo 文件、快捷命令和脚本自身

## 一键安装

需 root 运行。脚本安装时需要交互输入，建议下载后执行：

```bash
curl -fsSL -o sb2.sh https://raw.githubusercontent.com/flyto23/sb2/main/sb2.sh
bash sb2.sh
```

也可以直接运行：

```bash
bash <(curl -fsSL -H "Accept: application/vnd.github.raw" "https://api.github.com/repos/flyto23/sb2/contents/sb2.sh?ref=main" || curl -fsSL "https://raw.githubusercontent.com/flyto23/sb2/main/sb2.sh?v=$(date +%s)")
```

Alpine 系统请先安装 bash、curl、xz：

```bash
apk add bash curl xz
```

安装完成后输入：

```bash
sb2
```

## 安装时会询问什么

1. Vless 端口，默认 `55201`
2. Naive 端口，默认 `55301`
3. Vless SNI，默认 `www.microsoft.com`
4. Naive 域名（必填，需已解析到本机）
5. Naive 用户名（默认随机）
6. Naive 密码（默认随机）

注意：

- Naive 需要域名和证书，域名请提前解析到服务器；使用 Cloudflare 时请选择「仅限 DNS / 灰云」
- 服务器防火墙/安全组需放行 Naive 端口和 `80` 端口；脚本会尝试用 ufw/firewalld 自动放行
- Naive 端口不要使用 `80`，该端口保留给 ACME 证书验证
- 目前 Naive 的 Caddy 程序只有上游提供的 `amd64` 版本；其他架构会跳过 Naive，仅创建 Vless

## 主菜单

```text
1. 更新脚本        4. 增删配置
2. 配置信息        5. 重新生成配置
3. 修改配置        6. Argo 管理
88. 删除脚本       0. 退出脚本
```

- **2. 配置信息**：查看 Vless / Naive / Argo 节点分享链接、运行状态和输出文件位置
- **3. 修改配置**：分别修改 Vless 的端口/UUID/SNI，或 Naive 的端口/域名/用户名/密码
- **4. 增删配置**：单独添加或删除 Vless、Naive，自动更新服务、防火墙和客户端配置
- **5. 重新生成配置**：重新生成 UUID、REALITY 密钥、Naive 用户名和密码，端口不变
- **6. Argo 管理**：快速隧道、固定隧道、状态/启停、删除隧道、卸载 Argo
- **88. 删除脚本**：彻底删除脚本产生的全部内容以及脚本自身

## 增删配置

主菜单 `4. 增删配置` 可以单独管理两种协议：

- 添加 Vless：询问端口和 SNI，重新生成 UUID / REALITY 密钥，创建服务并刷新输出
- 添加 Naive：询问端口、域名、用户名和密码，创建证书配置并刷新输出
- 删除 Vless：停止并删除 Vless 服务、配置文件和防火墙放行
- 删除 Naive：停止并删除 Naive 服务、Caddyfile、证书数据和伪装网页

删除后客户端配置文件会同步移除对应节点；如果两种协议都删除，`links.txt`、`clash.yaml`、`sing-box.json`、`throne.json` 会被清理。

## Argo 节点

主菜单 `6. Argo 管理` 中可以创建两种隧道；创建时都会生成一个本地 WS 代理节点并输出分享链接：

- **快速隧道**：选择 `Vless` 或 `Vmess` 协议、Cloudflare 边缘 IP 版本（4 / 6），自动创建临时 `trycloudflare.com` 隧道，生成本地 sing-box WS 入站和节点链接。重启服务器或重新创建后失效
- **固定隧道**：需要 Cloudflare 托管域名并登录授权，选择协议和 IP 版本后绑定域名，`sb2-argo` 服务会持久运行，节点使用绑定的域名

节点信息保存在 `/etc/sb2/argo-links.txt`，并在创建成功后直接显示到终端。每个协议会生成：

- TLS 443 链接（节点名如 `jp-Vless-v4`）
- 非 TLS 80 备用链接（节点名如 `jp-Vless-v4-80`）

说明：

- Argo 节点由独立的 `sb2-argo-node` 服务运行（同样使用 sing-box，仅监听 `127.0.0.1`）
- 快速隧道和固定隧道共用同一个 Argo 节点，切换时另一种模式的隧道会被停止或清理
- 非 TLS 链接需要 Cloudflare 关闭「始终使用 HTTPS」；链接中的地址也可以替换为 Cloudflare 优选 IP，但 `host` / `sni` 保持不变
- 快速隧道使用 `cloudflared --url http://localhost:端口`，固定隧道通过 `sb2-argo` 服务运行

## 输出文件

全部位于 `/etc/sb2`：

| 文件 | 说明 |
| --- | --- |
| `/etc/sb2/config.json` | sing-box 服务端配置（仅 Vless 入站） |
| `/etc/sb2/Caddyfile` | Naive 服务端配置 |
| `/etc/sb2/argo-node.json` | Argo 本地 WS 入站配置（Vless / Vmess，监听 127.0.0.1） |
| `/etc/sb2/meta.conf` | 端口、凭据、密钥、IP 等信息（600 权限） |
| `/etc/sb2/links.txt` | 分享链接（`vless://`、`naive+https://`），按 `#V4` / `#V6` 分块 |
| `/etc/sb2/argo-links.txt` | Argo 节点分享链接（TLS 443 与非 TLS 80） |
| `/etc/sb2/clash.yaml` | mihomo / Clash Meta 客户端配置（仅 Vless，见下方兼容性说明） |
| `/etc/sb2/sing-box.json` | sing-box 客户端配置，同时包含 Vless 和 Naive 出站 |
| `/etc/sb2/throne.json` | Throne 可导入的 sing-box 出站 JSON 数组，同时包含 Vless 和 Naive |
| `/etc/sb2/www/` | Naive 伪装网页 |
| `/etc/sb2/caddy/` | Naive 的证书与 Caddy 数据 |
| `/etc/sb2/bin/` | sing-box、naive 版 caddy、cloudflared |
| `/etc/sb2/log/` | 运行日志 |

服务名：`sb2`（Vless / sing-box）、`sb2-naive`（Naive / Caddy）、`sb2-argo-node`（Argo 节点入站）、`sb2-argo`（Argo 固定隧道）；OpenRC 下为同名服务。

## 节点命名

节点名称统一为：`IP国家码-协议-v4/v6`，例如：

```text
jp-Vless-v6
jp-Naive-v6
```

- 国家码通过服务器公网 IP 的归属地查询获取，IPv4 和 IPv6 分别查询
- 协议名为 `Vless` / `Naive`（Argo 节点为 `Vless` / `Vmess`），后缀为 `v4` / `v6`
- 查询失败时国家码使用 `xx`，例如 `xx-Vless-v4`
- `links.txt`、`clash.yaml`、`sing-box.json`、`throne.json` 使用同一套节点名称
- Argo 节点保存到 `argo-links.txt`，非 TLS 备用链接的节点名带 `-80` 后缀

## Vless 和 Naive 能放在同一个配置文件里吗？

分格式看，不能一概而论：

- **sing-box JSON：可以同一个文件。** `sing-box.json` 和 `throne.json` 的 `outbounds` 里同时有 `type: vless` 和 `type: naive`。注意 Naive 出站从 sing-box **1.13.0** 开始提供，且只在部分平台/构建中启用；客户端版本太旧或不支持 Naive 时，整份配置可能加载失败
- **Clash / mihomo YAML：不可以。** mihomo / Clash Meta 目前没有 `type: naive` 出站，把 Naive 写进 `proxies` 会导致整份 YAML 校验失败。所以本脚本的 `clash.yaml` 只放 Vless 节点，Naive 节点请用 `sing-box.json`、`throne.json` 或 `links.txt` 里的 `naive+https://` 链接
- 如果客户端不支持 Naive，可改用 `links.txt` 逐条导入，或删除 `sing-box.json` / `throne.json` 中的 Naive 出站

## IPv6

脚本会检测服务器是否有可用的公网 IPv6 连接。若不可用，会提示：

```text
IPv6 不可用，跳过 IPv6 节点创建
```

此时不生成 V6 的 Vless / Naive 节点，只生成 V4 节点。若 IPv6 可用，则生成 V4 和 V6 两套节点：

- Vless V6 直接用 IPv6 地址连接
- Naive V6 使用 `[IPv6]:端口` 连接，SNI 仍使用 Naive 域名，复用同一张证书

## 防火墙

脚本会在检测到 ufw 或 firewalld 时尝试放行：

```text
Vless 端口/tcp（默认 55201）
Naive 端口/tcp（默认 55301）
80/tcp（Naive 证书申请）
```

云厂商控制台的「安全组 / 防火墙」脚本改不到，请自行放行。

## 卸载

在 `sb2` 主菜单选择 `88. 删除脚本`，输入 `y` 确认。会清理：

- `sb2`、`sb2-naive`、`sb2-argo-node`、`sb2-argo` 服务及其进程
- `/etc/sb2` 全部内容（程序、配置、证书、日志、分享链接、客户端配置、Argo 文件）
- `/root/.cloudflared`、`/etc/cloudflared`、`/root/.cache/cloudflared`
- 防火墙中由脚本放行的端口
- `/usr/local/bin/sb2` 及脚本自身（含 `/etc/sb2/sb2.sh`、常见位置的 `sb2.sh` 副本）

卸载后会检查残留并给出提示。

## 支持环境

- 系统：Debian / Ubuntu / CentOS / Fedora / Alpine
- 服务管理：systemd / OpenRC
- 架构：Vless 支持 amd64 / arm64 / armv7；Naive 目前支持 amd64
- 权限：root
- 依赖：curl、tar、xz（脚本会自动安装缺失依赖）

## 常见问题

### Naive 安装成功但客户端连不上

先确认：

```bash
curl -I https://你的域名:Naive端口
```

能正常返回就说明证书已生效；否则检查域名解析、`80` 端口是否可访问、Cloudflare 是否开启了代理（需关闭代理，使用灰云）。

### 证书一直没签发

查看日志：

```bash
journalctl -u sb2-naive -n 100 --no-pager
```

### 更新脚本

菜单 `1` 会从本仓库拉取最新 `sb2.sh`；也可以重新执行上面的安装命令，或：

```bash
sb2 --install
```

`--install` 会保留现有端口和凭据，重新写入配置并尝试修复服务。

## 免责声明

本项目仅供学习、研究与安全测试使用。请遵守所在地法律法规及服务提供商条款。使用本项目产生的任何后果由使用者自行承担。

## License

GPL-3.0
