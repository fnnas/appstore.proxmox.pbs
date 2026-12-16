# 仓库开发规范

本仓库将 Proxmox Backup Server（PBS）打包为 x86_64 NAS 原生应用 `appstore.proxmox.pbs`。
修改前先确认行为由应用包、PBS 还是共享库提供。

## 从哪里开始

| 路径 | 职责 |
| --- | --- |
| [package/cmd/main](package/cmd/main)、[app/run-pbs](app/run-pbs) | 检查运行身份、准备目录、启停服务 |
| [package/config](package/config)、[package/manifest](package/manifest) | 应用权限、共享目录和应用中心元数据 |
| [app/ui](app/ui)、[package/i18n](package/i18n) | 桌面入口、图标和应用中心多语言文案 |
| [patches/proxmox-backup](patches/proxmox-backup) | PBS 服务、认证、存储和管理界面 |
| [patches/proxmox](patches/proxmox) | 编入 PBS 的 Rust 共享库 |
| [versions.env](versions.env)、[scripts](scripts) | 上游版本、构建镜像、依赖、编译和打包 |
| [tests](tests)、[docs](docs) | 回归用例、使用说明和维护文档 |

## 上游源码与补丁

- 保持 `upstream/proxmox-backup` 子模块干净，检出提交和主仓库记录的指针都应与 `PBS_COMMIT` 一致。
  其他上游仓库放在 `upstream/` 下，由 Git 忽略。
- 在临时副本中编辑上游代码。所有上游改动保存为 `patches/<上游仓库名>/<四位编号>-<英文短名>.patch`。
  各仓库独立从 `0000` 开始，按应用顺序递增。短名用小写字母和连字符。
  例如 `patches/proxmox/0000-add-nas-gateway-request-hooks.patch`。
- 补丁沿用上游风格，构建时使用 `git apply --whitespace=error-all`。
  调整前序补丁后，从干净源码重新应用整个序列。
  参阅[构建与补丁维护](docs/BUILD.md)。

## 实现与注释

- 按职责拆分认证、存储、监听和界面逻辑。复用现有模块，入口负责注册和调用。
  扩展大文件时，优先提取能单独验证的功能。
- 未发布功能按目标行为实现。仅为已发布数据、已知故障或明确需求增加迁移和兼容逻辑。
  用户手册不记录内部调试包之间的变更。
- 注释说明权限边界、异步操作顺序和上游行为等不易从代码看出的约束。
  涉及上游差异时标明相关版本、类或函数。修改行为时同步清理过时注释。
- 使用 LF 换行。Bash 和 Python 使用四空格缩进。Shell 变量展开加双引号，
  Bash 构建脚本启用 `set -euo pipefail`。

## 运行权限与界面

- PBS 以 `appstore-proxmox-pbs` 用户和同名组原生运行。持久数据写入 `data-share` 声明的共享目录。
  容器仅用于构建和测试。
- 逐项判断操作需要的权限。对必须使用 root 的操作明确返回不支持，同步处理界面入口和后台请求。
  在[功能限制](docs/STUBS.md)说明原因、影响和可用替代方式。
- 默认通过统一网关使用当前 NAS 账号登录。HTTPS 直连在 PBS 账号菜单中设置。
  IPv4 和 IPv6 分别监听，保存选择和开关状态，按协议显示错误。
- 界面和文档使用「NAS」「系统桌面」「系统账号」等通用称呼。
  修改应用中心文案时同步更新 `package/i18n/` 各语言，保持键名和占位符一致。
  更新日志只写用户能感知的应用变化。

## 构建、版本与回归

在 Linux 或 WSL 中从仓库根目录执行。Docker 需支持 `linux/amd64`。

```bash
bash scripts/container-build.sh
```

- 本地和 CI 统一使用 `scripts/build_fpk.py` 打包、`scripts/sign_fpk.py` 签名。
  禁止使用 `fnpack` 构建或签名。保留未签名安装包，各签名目标从同一份通过检查的包生成。
- 修改构建输入时核对 `scripts/cache-key.sh`，执行 `bash tests/cache.sh`。
  修改工作流后运行 `actionlint .github/workflows/build.yml`，核对缓存、签名和产物范围。
- 本地调试时可临时递增 `PACKAGE_VERSION` 连字符后的数字，保持 `PBS_DEB_VERSION` 不变。
  正式发包时两者必须与锁定提交的 `debian/changelog` 首条版本完全一致，包括修订号。
- 修复缺陷时补充能复现问题的断言。运行时检查放入 `tests/smoke.sh`，包内容检查放入 `tests/archive.sh`。
  冒烟脚本会创建用户和应用目录，只在一次性容器中运行。
- 在[测试说明](docs/TESTING.md)记录命令、环境、预期结果和覆盖范围。
  分别报告容器、NAS 真机、模拟虚拟机和完整 PVE 节点的结果。
- 测试 NAS 只安装 FPK。验证桌面登录、端口开关、单协议失败和实际备份恢复。
  不提交凭据、私钥或设备数据。

## 工作区与 WSL 空间

- 将源码、下载、缓存和构建产物优先放在 Windows 盘的项目目录内，挂载到容器使用。
  仅在需要 Linux 文件系统语义时临时写入 WSL。结束后清理本次临时文件和容器，包括失败构建的残留。
  保留依赖缓存，不清理共享 Docker 资源。
- 日志、截图和临时文件分别放入 `.build/logs/`、`.build/screenshots/` 和 `.build/tmp/`。
  补丁工作区放在 `.build/worktrees/`，清理前核对改动已保存为补丁。
- 上游提交、补丁和构建输入匹配时才复用 `.build/pbs-runtime.tar`。
  `dist/` 只保留本次构建的安装包、校验文件、源码归档和独立的 `.debug.zip`。
  Release 将前端源码映射和 Rust 独立调试符号合并上传并记录 SHA-256。FPK 只保留剥离符号后的程序。

## Markdown 文档

- [README](README.md)介绍用途和首次使用。[接入指南](docs/OPERATIONS.md)按实际操作顺序写，
  只补充本应用与上游通用流程不同的部分。构建细节、测试过程和覆盖范围放入对应开发文档。
- 标题、段落、列表、表格和代码块之间留空行。段内按句子或语义换行，换话题时另起一段。
  普通换行按软换行处理，段内确需强制换行时在行尾使用反斜线。
- 列表续行与正文对齐。表格用于字段对应和简短比较，每行保持完整。
  长解释移到相应小节。代码块标明语言，链接使用仓库相对路径。
- 更新行为时同步修订相关说明。提交前检查源码、渲染结果、相对链接和命令。

## 提交与合并

开发分支为 `dev`。将来如设立稳定分支，使用 `master`。工作流和文档沿用这两个名称。

- 用 `git status --short` 和 `git diff --cached` 核对范围，只暂存本次改动。
  标题采用 `<type>: <中文变更摘要>`，用动词说明改动。
  常用类型有 `feat`、`fix`、`perf`、`build`、`ci`、`docs`、`test`、`style` 和 `chore`。
- 标题后空一行，先概述改动后的行为，再按仓库相对路径分组。
  路径独占一行，相关路径可用顿号并列。空一行后写 `- <主题> <动作>：<具体变化>`。
  动作使用「新增」「修改」「修复」或「删除」。验证结果和截图放在拉取请求或工作报告中。
- 合并修复时，只在当前开发线最近一次正式发布之后查找对应功能提交。
  找不到时单独提交。以已发布的基础版本划界，同一基础版本的调试构建号递增不划分新版本。

```text
build: 用子模块锁定 PBS 上游源码

完整构建会初始化缺失的上游子模块，并检查提交指针是否与版本配置一致。

.gitmodules、upstream/proxmox-backup

- 上游源码 新增：登记 PBS 子模块并启用浅克隆。

scripts/fetch.sh

- 版本校验 修改：子模块指针与 PBS_COMMIT 不一致时停止构建。
```
