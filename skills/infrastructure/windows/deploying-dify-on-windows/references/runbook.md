# Windows 11 上使用 Docker Compose 部署 Dify

## 目录

1. [变量与目标布局](#1-变量与目标布局)
2. [只读盘点](#2-只读盘点)
3. [检出 Dify 固定标签](#3-检出-dify-固定标签)
4. [启用 WSL 2](#4-启用-wsl-2)
5. [安装 Docker Desktop 到非系统盘](#5-安装-docker-desktop-到非系统盘)
6. [准备安全的 Dify 环境配置](#6-准备安全的-dify-环境配置)
7. [拉取并启动 Compose](#7-拉取并启动-compose)
8. [健康检查与故障定位](#8-健康检查与故障定位)
9. [存储位置审计](#9-存储位置审计)
10. [日常运维与备份](#10-日常运维与备份)

## 1. 变量与目标布局

先取得用户明确指定的绝对路径。用户没有提供时先询问，不自行选择盘符：

```powershell
$SkillRoot = '<本次会话所加载 SKILL.md 所在目录的绝对路径>'
$Tag = '<用户指定的 Dify 标签，例如 1.16.0-rc1>'
$DeployRoot = '<用户指定的 Dify 部署目录>'
$SourceRoot = Join-Path $DeployRoot 'source'
$ComposeRoot = Join-Path $SourceRoot 'docker'
$DockerRoot = '<用户指定的 Docker 根目录>'
$DockerApp = Join-Path $DockerRoot 'app'
$DockerWsl = Join-Path $DockerRoot 'wsl'
$DockerInstaller = Join-Path $DockerRoot 'installer\Docker Desktop Installer.exe'
$DockerTemp = Join-Path $DockerRoot 'temp'
$ToolsRoot = Join-Path $DockerRoot 'tools'
$StateRoot = Join-Path $DockerRoot 'state'
```

推荐布局：

| 内容 | 路径 |
|---|---|
| Dify 源码 | `<DeployRoot>\source` |
| Dify 持久化目录 | `<ComposeRoot>\volumes` |
| Docker Desktop 程序 | `<DockerRoot>\app` |
| Docker Linux/WSL 虚拟磁盘 | `<DockerRoot>\wsl` |
| 安装器与临时文件 | `<DockerRoot>\installer`、`<DockerRoot>\temp` |

不要承诺 C 盘绝对零写入。Windows 可选组件、注册表、快捷方式、少量日志和用户设置通常仍在系统盘；目标是禁止程序、镜像、容器和 VHDX 等大文件落在 C 盘。

## 2. 只读盘点

从已加载 Skill 的绝对路径运行预检，不要假设当前目录就是 Skill 目录：

```powershell
& (Join-Path $SkillRoot 'scripts\preflight.ps1') `
  -DifyRoot $DeployRoot `
  -DockerRoot $DockerRoot `
  -MinimumSystemDriveFreeGB 15
```

预检返回 `ReadyForLargeDownloads=false`、`RebootPending=true`、目标盘不存在或系统盘低于阈值时停止。阈值只能由用户根据机器情况明确调整。再按需要补充：

```powershell
Get-CimInstance Win32_OperatingSystem | Select-Object Caption,Version,OSArchitecture
Get-CimInstance Win32_Processor | Select-Object Name,VirtualizationFirmwareEnabled
Get-CimInstance Win32_ComputerSystem | Select-Object HypervisorPresent,TotalPhysicalMemory
Get-PSDrive -PSProvider FileSystem | Select-Object Name,Used,Free
wsl.exe --status
wsl.exe --version
wsl.exe --list --verbose
Get-Command docker.exe -ErrorAction SilentlyContinue
Get-NetTCPConnection -State Listen -LocalPort 80,443,5003 -ErrorAction SilentlyContinue
```

如果本机存在代理，仅读取状态：

```powershell
Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings' |
  Select-Object ProxyEnable,ProxyServer
```

不要为排障擅自停止 Clash/Mihomo、切换全局模式、启用 TUN 或改系统路由。先测试本机代理监听与目标站点，再让单条 Git/下载命令使用代理。

## 3. 检出 Dify 固定标签

先读取仓库根部和相关子目录的 `AGENTS.md`。全新电脑若没有 Git，先处理依赖：

1. 优先使用 Windows 11 自带的 `winget` 查询 `Git.Git`，阅读来源、版本和许可；用户确认后交互安装。`--location` 只有在包支持时才生效，因此安装后必须检查实际路径，不能只相信命令参数：

   ```powershell
   winget show --id Git.Git --exact
   winget install --id Git.Git --exact --interactive --location (Join-Path $ToolsRoot 'Git')
   if ($LASTEXITCODE -ne 0) { throw "Git 安装失败，退出码：$LASTEXITCODE" }
   ```
2. `winget` 不存在或不接受目标路径时，从 `gitforwindows.org` 指向的官方 Git for Windows 发布页取得当前稳定版 PortableGit；用本 Skill 的可恢复下载脚本下载到 `$ToolsRoot`，验证 Authenticode、SHA-256 和发布来源后解压。
3. 不需要为了部署 Dify 安装 Python。不要加入自动接受许可的参数。

```powershell
$Git = Get-Command git.exe -ErrorAction SilentlyContinue | Select-Object -ExpandProperty Source
if (-not $Git) {
    $portableGit = Join-Path $ToolsRoot 'Git\cmd\git.exe'
    if (Test-Path -LiteralPath $portableGit) { $Git = $portableGit }
}
if (-not $Git) { throw 'Git 不存在：先按本节安装到用户确认的工具目录。' }
& $Git --version
```

使用可重复的 `init/fetch/checkout`，替代中断后无法直接重跑的 `git clone`。先创建父目录；若已有仓库的远端不是 Dify 官方仓库，停止并让用户决定，不要覆盖：

```powershell
New-Item -ItemType Directory -Force -Path $DeployRoot,$SourceRoot,$ToolsRoot,$StateRoot | Out-Null
if (-not (Test-Path -LiteralPath (Join-Path $SourceRoot '.git'))) {
    & $Git -C $SourceRoot init
    & $Git -C $SourceRoot remote add origin https://github.com/langgenius/dify.git
}
$origin = (& $Git -C $SourceRoot remote get-url origin).Trim()
if ($origin -ne 'https://github.com/langgenius/dify.git') {
    throw "现有 origin 不是 Dify 官方仓库：$origin"
}
$localRef = "refs/dify-deploy/$Tag"
& $Git -C $SourceRoot fetch --depth 1 origin "+refs/tags/${Tag}:$localRef"
if ($LASTEXITCODE -ne 0) { throw "获取标签失败，可保留仓库目录并重跑 fetch：$Tag" }
& $Git -C $SourceRoot checkout --detach $localRef
if ($LASTEXITCODE -ne 0) { throw "检出标签失败：$Tag" }
& $Git -C $SourceRoot describe --tags --exact-match
$commit = (& $Git -C $SourceRoot rev-parse HEAD).Trim()
& $Git -C $SourceRoot status --short
& (Join-Path $SkillRoot 'scripts\write-checkpoint.ps1') `
  -StateRoot $StateRoot -Stage source -Version $Tag -Path $SourceRoot -Commit $commit
```

代理只能使用预检确认正在监听的实际地址，不要把示例端口当默认值。仅为当前进程临时设置，并在命令后恢复原值：

```powershell
$oldHttpsProxy = $env:HTTPS_PROXY
try {
    $env:HTTPS_PROXY = '<已验证的本机代理 URL>'
    & $Git -C $SourceRoot fetch --depth 1 origin "+refs/tags/${Tag}:$localRef"
    if ($LASTEXITCODE -ne 0) { throw '通过已验证代理获取标签仍然失败。' }
}
finally {
    $env:HTTPS_PROXY = $oldHttpsProxy
}
```

对于 `1.16.0-rc1`，已知提交为 `b5e35fc2fc48cb4b6b586e358ebd03b84a5a6e42`。部署其他标签时必须从该标签重新核对，不要复用这个哈希。

## 4. 启用 WSL 2

固件虚拟化必须已开启。没有可用的 WSL 2 虚拟机平台时，以管理员身份执行：

```powershell
$wslInstall = Start-Process -FilePath 'wsl.exe' -Verb RunAs -Wait -PassThru `
  -ArgumentList '--install','--no-distribution'
if ($wslInstall.ExitCode -notin 0,3010) { throw "WSL 安装失败，退出码：$($wslInstall.ExitCode)" }
if ($wslInstall.ExitCode -eq 3010) { Write-Host 'WSL 安装成功，但必须重启后再继续。' }
```

如果提示需要重启：

1. 明确告诉用户保存其他工作。
2. 停止本轮部署，不自动替用户重启。
3. 用户重启后重新执行：

```powershell
wsl.exe --status
wsl.exe --version
Get-CimInstance Win32_ComputerSystem | Select-Object HypervisorPresent
```

预期默认版本为 2，且 `HypervisorPresent=True`。验证成功后写入不含密钥的检查点：

```powershell
& (Join-Path $SkillRoot 'scripts\write-checkpoint.ps1') `
  -StateRoot $StateRoot -Stage wsl -Version (wsl.exe --version | Select-Object -First 1)
```

Docker Desktop 会维护自己的 `docker-desktop` 发行版，不需要为此额外安装 Ubuntu。

## 5. 安装 Docker Desktop 到非系统盘

Docker Desktop 版本、下载地址、校验和与许可会变化。每次部署都从 Docker 官方安装文档和校验和页面获取当前值，不凭记忆复用旧 URL 或哈希。使用本 Skill 的脚本保留 `.part` 文件并重试；若官方没有发布可比较的 SHA-256，不要虚构“官方哈希已匹配”，只能报告有效签名和本次记录的哈希：

```powershell
& (Join-Path $SkillRoot 'scripts\download-resumable.ps1') `
  -Uri '<从 Docker 官方页面解析出的当前安装器 URL>' `
  -Destination $DockerInstaller
# 官方提供哈希时，给上面的调用追加：-ExpectedSha256 '<64 位官方 SHA-256>'
```

下载后至少验证：

```powershell
Get-AuthenticodeSignature -LiteralPath $DockerInstaller |
  Select-Object Status,SignerCertificate
Get-FileHash -LiteralPath $DockerInstaller -Algorithm SHA256
```

要求签名状态为 `Valid`，签名者属于 Docker Inc。官方提供 SHA-256 时必须匹配；未提供时记录本次哈希供后续审计。网络中断后重跑下载脚本，它会继续使用受管的 `.part` 文件。

创建目标目录并把当前安装进程临时目录放在目标盘：

```powershell
New-Item -ItemType Directory -Force -Path `
  $DockerApp,$DockerWsl,(Split-Path $DockerInstaller),$DockerTemp | Out-Null
$env:TEMP = $DockerTemp
$env:TMP = $DockerTemp
```

以管理员身份安装 WSL 2 后端：

```powershell
$arguments = @(
  'install'
  '--backend=wsl-2'
  ('--installation-dir="{0}"' -f $DockerApp)
  ('--wsl-default-data-root="{0}"' -f $DockerWsl)
  '--no-windows-containers'
)
$dockerInstall = Start-Process -FilePath $DockerInstaller -Verb RunAs -Wait -PassThru `
  -ArgumentList $arguments
if ($dockerInstall.ExitCode -notin 0,3010) {
    throw "Docker Desktop 安装失败，退出码：$($dockerInstall.ExitCode)"
}
if ($dockerInstall.ExitCode -eq 3010) { Write-Host 'Docker Desktop 安装成功，但必须重启后再继续。' }
```

不要加入 `--accept-license`。让用户在 Docker Desktop 界面阅读并决定是否接受许可。安装器可能继续启用 WSL 或 Hyper-V 组件并要求再次重启；按上一节的边界处理。

启动并验证：

```powershell
Start-Process -FilePath (Join-Path $DockerApp 'Docker Desktop.exe')
$Docker = Join-Path $DockerApp 'resources\bin\docker.exe'
& $Docker version
& $Docker info
& $Docker compose version
wsl.exe --list --verbose
Get-ChildItem -LiteralPath $DockerWsl -Recurse -Filter *.vhdx -File
& (Join-Path $SkillRoot 'scripts\write-checkpoint.ps1') `
  -StateRoot $StateRoot -Stage docker -Version (& $Docker version --format '{{.Server.Version}}') `
  -Path $DockerRoot
```

必须同时看到 Docker Client 和 Server；只看到 Client 不代表引擎已就绪。

安装器可能在 `C:\Program Files\Docker\cli-plugins` 复制一套 CLI 插件。若体积较大：

1. 确认用户指定的 Docker 安装目录已有同名、同长度、同 SHA-256 的插件。
2. 确认 Docker 服务、卸载记录和 PATH 都指向目标盘。
3. 获得用户许可并通过 UAC 删除重复副本，再创建指向用户指定插件目录的目录联接。
4. 重新运行 `docker info` 和 `docker compose version`。

不要未经逐文件哈希比较就删除 `Program Files` 内容。

## 6. 准备安全的 Dify 环境配置

```powershell
$envExample = Join-Path $ComposeRoot '.env.example'
$envFile = Join-Path $ComposeRoot '.env'
$configBackupRoot = Join-Path $DeployRoot 'backups\config'
if (Test-Path -LiteralPath $envFile) {
    New-Item -ItemType Directory -Force -Path $configBackupRoot | Out-Null
    $envBackup = Join-Path $configBackupRoot ('.env.{0}.bak' -f (Get-Date -Format 'yyyyMMdd-HHmmss'))
    Copy-Item -LiteralPath $envFile -Destination $envBackup
    Write-Host "保留现有 .env；备份已写入：$envBackup"
    # 比较 .env.example，只补充当前 .env 缺失的新字段；不要覆盖现有密钥和值。
}
else {
    Copy-Item -LiteralPath $envExample -Destination $envFile
}
& $Git -C $SourceRoot check-ignore -v 'docker/.env'
```

使用密码学安全随机数替换公开开发默认值。至少检查这些字段及其引用是否一致：

- `DB_PASSWORD`
- `REDIS_PASSWORD` 与 `CELERY_BROKER_URL`
- `CODE_EXECUTION_API_KEY` 与 `SANDBOX_API_KEY`
- `PLUGIN_DAEMON_KEY`
- `PLUGIN_DIFY_INNER_API_KEY`
- `WEAVIATE_API_KEY` 与允许列表
- `DIFY_AGENT_SHELLCTL_AUTH_TOKEN`
- `DIFY_AGENT_SERVER_SECRET_KEY`

普通密钥可使用 32 字节随机数的十六进制文本。Agent Server 密钥是例外：必须是无填充 base64url，解码后恰好 32 字节。Windows PowerShell 5.1 兼容的生成方法：

```powershell
$bytes = New-Object byte[] 32
$rng = [Security.Cryptography.RandomNumberGenerator]::Create()
try { $rng.GetBytes($bytes) } finally { $rng.Dispose() }
$agentSecret = [Convert]::ToBase64String($bytes).TrimEnd('=').Replace('+','-').Replace('/','_')
```

它通常是 43 个字符。更新 `.env` 时不要把值打印到终端或最终回复。验证时只报告长度、字符集和解码字节数。

如果上游说明要求 `SECRET_KEY` 留空并在首次启动时自动持久生成，遵循该标签的说明，不擅自覆盖。

## 7. 拉取并启动 Compose

再次确认端口 80、443、5003 未占用，然后解析配置：

```powershell
$Docker = Join-Path $DockerApp 'resources\bin\docker.exe'
$ComposeFile = Join-Path $ComposeRoot 'docker-compose.yaml'

& $Docker compose --project-directory $ComposeRoot -f $ComposeFile config --quiet
& $Docker compose --project-directory $ComposeRoot -f $ComposeFile config --images |
  Sort-Object -Unique
```

镜像标签确认无误后：

```powershell
& $Docker compose --project-directory $ComposeRoot -f $ComposeFile pull
& $Docker compose --project-directory $ComposeRoot -f $ComposeFile up -d
```

Docker 拉取失败时直接重跑 `pull`，已完成的层会复用。若 Docker Desktop 已连接本机代理，先确认后端仍有代理连接；不要因一次超时重装 Docker。

## 8. 健康检查与故障定位

```powershell
& (Join-Path $SkillRoot 'scripts\verify-deployment.ps1') `
  -DockerExe $Docker `
  -ComposeRoot $ComposeRoot `
  -DockerRoot $DockerRoot `
  -DifyRoot $DeployRoot
if ($LASTEXITCODE -eq 0) {
    & (Join-Path $SkillRoot 'scripts\write-checkpoint.ps1') `
      -StateRoot $StateRoot -Stage deployment -Version $Tag -Path $DeployRoot -Commit $commit
}
```

验收脚本必须退出 0；它会枚举所有 Compose 容器，检查运行/健康/退出码、重启次数、Windows bind mount、Docker VHDX 和 HTTP 端点。脚本失败后再查看全部服务日志，不要只看预选服务：

```powershell
& $Docker compose --project-directory $ComposeRoot -f $ComposeFile ps -a
& $Docker compose --project-directory $ComposeRoot -f $ComposeFile logs --no-color --tail 200
```

按状态轮询，不使用固定长时间盲等。正常结果：

- `api`、PostgreSQL、Redis、sandbox 等带检查的服务为 `healthy`。
- `init_permissions` 为 `Exited (0)`。
- 其他长期服务为 `running`，重启次数为 0。

HTTP 验证：

```powershell
Invoke-WebRequest 'http://localhost/install' -UseBasicParsing -TimeoutSec 30 |
  Select-Object StatusCode
Invoke-WebRequest 'http://localhost/console/api/setup' -UseBasicParsing -TimeoutSec 30 |
  Select-Object StatusCode,Content
```

首次部署的 API 响应 `{"step":"not_started","setup_at":null}` 表示系统可用但管理员尚未创建。

典型故障：

| 症状 | 根因与处理 |
|---|---|
| `DIFY_AGENT_SERVER_SECRET_KEY must decode to exactly 32 decoded bytes` | 密钥编码错误；改成 32 字节无填充 base64url，只重建 `agent_backend` |
| `database "dify_plugin" does not exist` 只出现一次 | 插件数据库首次初始化的短暂日志；若随后显示 initialized/migration completed 可接受 |
| API 长时间 `starting` | 查看迁移日志、数据库健康和权限，不要只刷新网页 |
| Nginx 无法绑定端口 | 找到 80/443 占用进程，交由用户决定改端口还是停止冲突服务 |
| 拉取停滞但 VHDX 修改时间变化 | 可能仍在下载或解压；结合镜像数、后端连接和磁盘写入判断 |

修改 `.env` 后用以下方式只重建受影响服务：

```powershell
& $Docker compose --project-directory $ComposeRoot -f $ComposeFile `
  up -d --force-recreate --no-deps agent_backend
```

## 9. 存储位置审计

检查所有绑定挂载：

```powershell
$ids = & $Docker compose --project-directory $ComposeRoot -f $ComposeFile ps -aq
& $Docker inspect $ids
```

确认数据库、应用存储、Redis、插件和 Weaviate 的 bind source 都在 `<ComposeRoot>\volumes` 或其他明确的目标盘目录。Docker 命名卷位于 Linux 数据根内，应由目标盘 VHDX 承载。

重点扫描：

```powershell
Get-ChildItem -LiteralPath $DockerWsl -Recurse -Filter *.vhdx -File
Get-ChildItem "$env:LOCALAPPDATA\Docker","$env:LOCALAPPDATA\DockerDesktop",`
  'C:\ProgramData\DockerDesktop','C:\Program Files\Docker' `
  -Recurse -Filter *.vhdx -File -ErrorAction SilentlyContinue
Get-Command docker.exe | Select-Object Source
```

只有扫描结果确实为空时，才能声称 C 盘不存在 Docker VHDX。Docker 主程序、镜像和容器数据必须位于目标盘。对 C 盘残留先分类为链接、重复插件、日志或必要元数据，再决定是否处理；不能依据少数固定目录的扫描结果推断整个系统盘绝对没有残留。

## 10. 日常运维与备份

```powershell
# 查看状态
& $Docker compose --project-directory $ComposeRoot -f $ComposeFile ps

# 查看日志
& $Docker compose --project-directory $ComposeRoot -f $ComposeFile logs -f --tail 200

# 启动或应用配置
& $Docker compose --project-directory $ComposeRoot -f $ComposeFile up -d

# 停止并保留数据
& $Docker compose --project-directory $ComposeRoot -f $ComposeFile down
```

备份至少包含：

- `docker\.env`，按敏感凭据保护。
- `docker\volumes` 下的数据库、应用存储、插件、Redis 和向量库数据。
- 当前标签、提交哈希、Docker/Compose 版本和自定义端口。

不要把 Docker VHDX 当成唯一备份。不要随意使用 `down -v`，也不要直接删除 `docker\volumes`。
