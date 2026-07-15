# SkillForge

SkillForge 是一个按领域和平台组织的 Codex Skill 仓库，用于沉淀可复用、可验证、可迁移的工作流程。

## 技能目录

| 一级分类 | 平台 | Skill | 用途 |
|---|---|---|---|
| Infrastructure | Windows | [deploying-dify-on-windows](skills/infrastructure/windows/deploying-dify-on-windows/SKILL.md) | 在 Windows 11 新环境中安装 WSL、Docker Desktop，并使用 Docker Compose 部署和验收 Dify |
| Infrastructure | Windows | [clash-verge-codex-failover](skills/infrastructure/windows/clash-verge-codex-failover/SKILL.md) | 为 Clash Verge 配置并验证面向 Codex 的 20 秒内自动故障转移 |

机器可读目录见 [catalog.yaml](catalog.yaml)。

## 仓库结构

```text
SkillForge/
├── catalog.yaml
├── skills/
│   └── <一级领域>/
│       └── <平台或技术栈>/
│           └── <skill-name>/
│               ├── SKILL.md
│               ├── agents/
│               ├── references/
│               ├── scripts/
│               └── assets/
└── CONTRIBUTING.md
```

当前预留的一级分类：

- `development`：开发、测试、代码审查和架构。
- `infrastructure`：操作系统、容器、部署、云平台和运维。
- `data`：数据处理、分析、报表和数据库。
- `productivity`：办公、知识管理和自动化。
- `creative`：设计、图像、音视频和内容生产。
- `security`：安全检查、加固和事件响应。
- `meta`：Skill 创建、验证、分发和维护。

平台层使用 `windows`、`linux`、`macos`、`cross-platform` 或明确的技术平台名称。完整规则见 [CONTRIBUTING.md](CONTRIBUTING.md)。

## 安装单个 Skill

将目标 Skill 的叶子目录复制到 Codex 个人技能目录。分类目录只用于仓库管理，不应一并复制到运行时：

```powershell
$SkillForge = '<SkillForge 仓库绝对路径>'
$CodexHome = if ($env:CODEX_HOME) { $env:CODEX_HOME } else { Join-Path $HOME '.codex' }

Copy-Item `
  -LiteralPath (Join-Path $SkillForge 'skills\infrastructure\windows\deploying-dify-on-windows') `
  -Destination (Join-Path $CodexHome 'skills\deploying-dify-on-windows') `
  -Recurse
```

复制前检查目标目录；已有同名 Skill 时先比较和备份，不要直接覆盖。

## 安全约束

- 不提交 `.env`、访问令牌、私钥、Cookie、代理凭据或机器专属秘密。
- 示例必须使用占位符，不得包含真实用户名、固定盘符或本机绝对路径。
- 可执行脚本必须经过语法检查和代表性场景测试。
- 对外部安装器和依赖保留来源、签名、哈希与许可边界。
