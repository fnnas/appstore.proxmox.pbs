# Proxmox Backup Server

在 x86_64 NAS 上安装 Proxmox Backup Server（PBS），为 Proxmox VE（PVE）的虚拟机和 LXC 容器保存备份。
也可以使用 Proxmox Backup Client 备份 Linux 主机上的文件和目录。

应用通过系统桌面打开，默认使用当前 NAS 账号登录。安装和运行无需 Docker。

## 安装和首次登录

1. 在应用中心手动安装 `.fpk`，选择存放备份的存储空间。
2. 启动应用，等待 PBS 初始化默认数据存储 `default`。
3. 由 NAS 管理员从桌面打开 Proxmox Backup Server，选择「使用当前 NAS 账号登录」。
   首次登录的管理员会成为 PBS 的初始管理员。

其他 NAS 用户登录后，由 PBS 管理员为其分配访问权限。账号按 NAS 用户 ID（UID）绑定。

只在桌面管理 PBS 时，可以保持直连端口关闭。
要从 PVE 发起备份，请按[接入指南](docs/OPERATIONS.md)开启 HTTPS 直连并配置备份账号。

## 备份存在哪里

在文件管理器的「应用文件」中打开 `appstore.proxmox.pbs` 共享目录。

| 目录 | 内容 |
| --- | --- |
| `datastores/` | 各数据存储的备份，默认存储位于 `datastores/default/` |
| `config/` | PBS 配置、账号绑定、访问权限、证书和密钥 |
| `state/` | 任务记录、统计和日志 |

应用升级时继续使用这个共享目录。卸载时，应用脚本不会主动删除共享数据。
如需保留备份，请在卸载前核对应用中心的数据保留选项。

## 功能与限制

PBS 以独立的应用用户运行，支持目录存储的备份、恢复、校验、剪枝和垃圾回收。
磁盘管理、网络设置和电源操作由 NAS 负责。
[功能限制](docs/STUBS.md)列出了受影响的功能、原因和替代方式。

## 开发与测试

- [构建与补丁维护](docs/BUILD.md)介绍如何生成安装包、更新上游源码和维护补丁。
- [测试说明](docs/TESTING.md)列出容器检查、NAS 真机回归和虚拟机备份恢复模拟的操作步骤。
- [仓库开发规范](AGENTS.md)说明目录分工、代码风格和提交格式。
