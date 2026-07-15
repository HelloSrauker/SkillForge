---
name: clash-verge-codex-failover
description: Use when Codex Desktop on Windows disconnects behind Clash Verge, a selected proxy node times out, subscription refreshes overwrite manual fixes, or automatic recovery must be verified within 20 seconds.
---

# Clash Verge Codex 故障转移

## 核心目标

让新的 Codex 请求在代理节点故障后 20 秒内恢复。使用 Clash Verge 的订阅扩展脚本生成持久化代理组，不把运行时生成的 YAML 当作长期配置。

## 执行流程

1. **发现实际配置**
   - 从进程命令行和 Clash Verge 配置定位安装目录、Mihomo 控制端口、mixed-port、当前订阅、主选择组及其扩展脚本绑定；不要假设路径或端口。
   - 通过控制器读取当前代理组，并经 mixed-port 请求 `https://chatgpt.com/backend-api/codex/responses`。GET 返回 HTTP 405 表示路径可达。
   - 不要用 Google、`gstatic.com`、`api.openai.com` 或 `chatgpt.com/cdn-cgi/trace` 代替顶层 Codex 健康检查；这些地址健康时，Codex 后端仍可能超时。

2. **备份并生成代理组**
   - 备份将要修改的扩展脚本并记录 SHA-256。
   - 排除名称含“剩余、流量、重置、套餐、到期、官网、导航、防失联、文档、更新软件”的伪节点。
   - 按节点名称建立日本、新加坡、台湾、美国四个区域 `url-test` 组。区域组使用 `https://www.gstatic.com/generate_204`，建议 `interval: 30`、`timeout: 3000`、`lazy: false`、`max-failed-times: 1`、`tolerance: 50`。
   - 建立顶层 `fallback` 组，顺序固定为日本、新加坡、台湾、美国；使用真实 Codex 路径、`expected-status: 405`、`interval: 5`、`timeout: 3000`、`lazy: false`、`max-failed-times: 1`。
   - 把顶层故障转移组加入主选择组并选中它。变换必须幂等，并保留原有 DNS、规则、节点及无关代理组。

3. **应用持久配置**
   - 修改与当前订阅绑定的扩展脚本，通过 Clash Verge 的应用入口重新生成配置并重载内核。
   - 不直接改订阅下载文件，不改变用户当前的规则/全局/直连模式，也不把个人路径、订阅内容或代理凭据写入 Skill 或仓库。

4. **验收**
   - 使用当前 `verge-mihomo` 对生成配置运行语法检查。
   - 确认主选择组指向故障转移组，顶层组按指定地域排序，真实 Codex 请求返回 405。
   - 在独立端口和隔离配置中注入当前出口故障，至少运行三轮；从故障到第一个成功的新请求必须每轮都小于 20 秒。生产 mixed-port 和控制端口保持不变。
   - 刷新一次订阅并重新应用扩展脚本，确认代理组、选中状态和健康检查参数仍存在。
   - 清理测试进程、临时防火墙规则和隔离端口，再核对生产端口仍由 Mihomo 监听。

## 完成报告

报告实际地域顺序、检查间隔和超时、真实链路结果、三轮故障恢复时间、订阅刷新结果、备份位置及残留清理结果。明确说明：代理切换恢复的是新连接，不能续接已经断开的 HTTP 流；若实测任一轮达到 20 秒，继续诊断并调整，不得宣称完成。
