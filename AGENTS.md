# Agent Notes

单机 NixOS 配置（Flakes + Home Manager），目录与所有权模型见 `README.md`。

## 操作边界

- **构建切换**：wheel 免密 sudo，可直接跑 `rebuild` / `testbuild` / `bootbuild`。**glibc / systemd / PAM 升级只用 `bootbuild`**（live switch 曾弄坏 PAM 导致无法登录）；需要重启或注销时交给用户。
- **服务启停**：可直接启停普通应用服务；**不要重启**网络/代理（mihomo、NM、Tailscale）、会话/显示（niri、Noctalia、SDDM、portal）、PipeWire、D-Bus、登录/PAM 等关键服务。
- **敏感信息**：密钥、令牌、代理节点只进 `secrets/*.age`，不进日志、注释或提交说明。

## 分支与验证

- 简单改动直接提交到 `main`；高风险或需观察运行时行为的改动放 `wip/<topic>`，`rebuild` 确认后再 `--ff-only` 合进 `main`。`main` 保持已 `rebuild` 可用，提交后直接推送（不推 `wip/*`）。
- 提交说明用简短英文祈使句；提交前按范围运行 `.#checks.x86_64-linux.{lint,configuration,niri-config}`（`--no-link`，格式用 `nix fmt`），改 mihomo 规则另跑 `mihomo -t`。

## 约定

- 模块按领域放 `modules/{core,services,desktop,user}/`，在 `modules/default.nix` 显式导入；跨系统/用户功能写单文件双层。
- 遵循 `README.md` 的配置所有权，不加覆写用户状态的 activation 脚本；代码保持零冗余注释（仅保留 shebang 与 linter 指令）。
- 涉及架构/用法或外部主机（`docs/`）变更时，同步更新 `README.md`（英文）或 `docs/`（中文）。
