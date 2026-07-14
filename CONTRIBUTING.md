# 贡献与分类规范

## 目录分类

每个 Skill 必须放在：

```text
skills/<一级领域>/<平台或技术栈>/<skill-name>/
```

一级领域从 `catalog.yaml` 的 `categories` 中选择。需要新增一级分类时，先确认现有分类无法准确表达，再同时更新 `catalog.yaml` 和根目录 `README.md`。

平台层优先使用：

- 操作系统：`windows`、`linux`、`macos`。
- 跨平台流程：`cross-platform`。
- 明确平台：例如 `github`、`aws`、`azure`、`kubernetes`。

不要使用 `misc`、`other` 或个人名称作为长期分类。

## Skill 要求

每个叶子目录必须自包含：

- 必须有 `SKILL.md`，且 YAML frontmatter 至少包含 `name` 和 `description`。
- 推荐提供 `agents/openai.yaml`。
- 详细参考资料放在 `references/`。
- 需要确定性和重复执行的操作放在 `scripts/`。
- 仅在实际需要交付素材时创建 `assets/`。
- 不在 Skill 叶子目录添加重复的 README、变更日志或安装说明。

Skill 名称使用小写字母、数字和连字符，目录名必须与 frontmatter 的 `name` 一致。

## 新增流程

1. 确定一级领域和平台层。
2. 把完整 Skill 放入对应叶子目录。
3. 更新 `catalog.yaml` 的 `skills` 列表。
4. 更新根目录技能表。
5. 扫描密钥、私钥、真实用户名、固定机器路径和环境文件。
6. 运行 Skill 结构验证，以及所有随附脚本的语法和代表性测试。
7. 只提交本次 Skill 相关文件，保持提交边界清晰。

## 兼容与版本

- Skill 应优先参数化安装目录、版本、端口和代理，不写死个人机器配置。
- 版本特定的已知值可以保留，但必须标注适用版本，并要求对其他版本重新核对。
- Windows PowerShell 脚本若需要兼容 5.1，应使用 ASCII 运行时消息，或明确保存为带 BOM 的 UTF-8。
- 会产生外部写入、UAC、重启、许可接受或数据删除的步骤必须保留用户确认边界。

## 安全检查

提交前至少检查：

```powershell
rg -n "gh[pousr]_|sk-|BEGIN .* PRIVATE KEY|password\s*=|token\s*=" .
rg -n "C:\\Users\\|[DEFG]:\\" skills
```

命中结果必须逐条判断。系统标准审计路径可以保留；个人路径、令牌和真实凭据不得提交。
