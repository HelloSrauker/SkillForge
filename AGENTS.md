# 仓库协作约束

- 默认使用简体中文编写面向人类的文档。
- 新 Skill 必须遵循 `skills/<一级领域>/<平台>/<skill-name>/` 分类结构。
- Skill 叶子目录必须可独立复制到 `$CODEX_HOME/skills/<skill-name>` 使用。
- 新增或移动 Skill 时同步更新 `catalog.yaml` 和根目录 `README.md`。
- 不提交密钥、`.env`、个人绝对路径、Cookie、令牌或私钥。
- 修改脚本后运行对应语法检查和代表性场景测试；修改 Skill 后运行结构验证。
- 不在未经确认的情况下选择开源许可证、删除历史文件或重写远端历史。
