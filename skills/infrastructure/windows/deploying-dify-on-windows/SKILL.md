---
name: deploying-dify-on-windows
description: Use when installing, rebuilding, or repairing Dify on Windows 11 with Docker Compose, especially on a new machine without WSL or Docker, when large Docker data must stay off C:, or when UAC, reboot, proxy, image-pull, health-check, and persistent-storage issues are in scope.
---

# 在 Windows 上部署 Dify

## 核心原则

使用 Dify 指定标签自带的官方 Compose 文件。先做只读盘点，再按 WSL、Docker、Dify、验收四个边界推进；把程序、镜像、容器虚拟磁盘和项目数据放到用户指定的目录。用户未指定路径时先询问，不自行假设盘符。每个阶段用实际命令输出验收，不因安装页能打开就忽略重启容器、错误日志或非目标盘大文件。

## 开始执行

1. 完整读取 [references/runbook.md](references/runbook.md)。
2. 确认 Dify 标签、项目目录、Docker 根目录、工具目录、允许使用的代理、宿主机端口，以及用户可接受的系统盘最低剩余空间。所有目录都必须是用户指定或确认的绝对路径，支持路径包含空格。
3. 运行只读预检：

```powershell
$SkillRoot = '<本次会话所加载 SKILL.md 所在目录的绝对路径>'
& (Join-Path $SkillRoot 'scripts\preflight.ps1') `
  -DifyRoot '<用户指定的 Dify 部署目录>' `
  -DockerRoot '<用户指定的 Docker 根目录>' `
  -MinimumSystemDriveFreeGB 15
```

不要从当前工作目录推断 Skill 资源位置。若系统盘空间、Windows/虚拟化要求、目标目录或待重启状态不满足，先停止并向用户说明，不要继续下载大文件。

4. 依据预检结果跳过已满足的阶段，不重复安装。阶段操作必须可重复执行，并在 `$DockerRoot\state` 留下不含密钥的检查点。
5. UAC 或重启是明确的用户交互边界：弹窗前说明动作；提权进程必须检查退出码；需要重启时停止并让用户重启，重启后重新运行预检再继续。

## 决策规则

| 现状 | 动作 |
|---|---|
| Docker Engine 和 Compose 可用，VHDX 已在目标盘 | 跳过 WSL/Docker 安装，直接部署 Dify |
| WSL 存在但虚拟机平台未生效 | 启用组件，重启后验证 `HypervisorPresent` |
| Docker 不存在 | 从官方来源下载、验签、校验哈希后按指定目录安装 |
| Git 不存在 | 先在用户指定的工具目录安装或解压官方 Git for Windows，再验证实际路径和版本；不要默认写入 C 盘 |
| 系统盘空间低于用户确认阈值或检测到待重启 | 停止大文件下载；先清理/扩容或完成重启并重新预检 |
| Docker 程序在非系统盘但 VHDX 在 C 盘 | 在拉取镜像前修正数据根；不要先制造更多 C 盘数据 |
| Git/下载直连失败而本机代理健康 | 仅给当前命令显式代理，避免擅改全局 Git、Clash 或系统路由 |
| Compose 服务持续重启 | 先看该服务完整异常链，再修改配置并只重建受影响服务 |

## 必须完成的验收

- 源码精确位于请求的标签/提交，工作树没有意外的被跟踪改动。
- `.env` 被 Git 忽略，开发默认密钥已替换；Agent Server 密钥能按 base64url 解码为恰好 32 字节。
- `docker compose config --quiet` 成功，Dify 核心镜像标签符合请求。
- 常驻容器全部运行；带健康检查的服务为 `healthy`；一次性初始化容器允许 `Exited (0)`。
- 容器重启次数为 0，最近日志无持续 `FATAL`、`PANIC`、`Traceback` 或 `ValidationError`。
- `http://localhost/install` 和 `/console/api/setup` 返回 200；首次部署的 `not_started` 是正常状态。
- Dify 绑定挂载、Docker WSL VHDX 和 Docker 主程序位于目标盘；C 盘只允许少量设置、日志和服务元数据。
- 运行 `scripts/verify-deployment.ps1` 并获得退出码 0；脚本发现异常时不得仅凭网页可访问宣称完成。

## 常见错误

- 把 `DIFY_AGENT_SERVER_SECRET_KEY` 写成 64 位十六进制：它会被当成 base64url 解码成 48 字节并导致 `agent_backend` 重启。
- 安装器返回成功就立刻拉镜像：先确认重启要求、Docker Server、Compose 和 VHDX 实际位置。
- 只检查网页：前端可能已返回 200，但后台服务仍在迁移或重启。
- 对不稳定下载反复从零开始：保留已校验分块或利用 Docker 层缓存续拉。
- 从任意项目目录直接执行 `scripts\...`：必须先从已加载 Skill 的绝对路径解析 `$SkillRoot`。
- 修复或升级时用 `.env.example` 覆盖已有 `.env`：已有配置必须先备份并保留，只补充上游新增字段。
- 为解决代理问题永久修改全局配置：优先使用进程级代理并保留用户现有网络配置。
- 随意执行 `docker compose down -v` 或删除 `docker\volumes`：先确认备份和数据保留要求。

## 交付内容

向用户给出访问地址、版本、实际存储路径、容器健康摘要、启动/停止/日志命令、备份位置，以及仍需用户处理的 UAC、许可或管理员初始化步骤。
