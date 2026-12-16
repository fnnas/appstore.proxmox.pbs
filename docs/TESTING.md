# 测试与真机回归

## 选择测试

| 要检查的行为 | 入口 | 运行环境 |
| --- | --- | --- |
| 启动、应用用户、网关认证、存储和监听 | [smoke.sh](../tests/smoke.sh) | 构建容器，CI 自动执行 |
| 校验和、清单、可执行文件和资源 | [archive.sh](../tests/archive.sh) | Linux 或 WSL，CI 自动执行 |
| 桌面窗口和侧栏导航 | [navigation.py](../tests/navigation.py) | 已安装 FPK 的 NAS 和浏览器 |
| 备份、恢复、同步和调度 | [device_backup.py](../tests/device_backup.py) | NAS 和本地客户端容器 |
| 虚拟机增量备份和恢复启动 | [pve_vm.py](../tests/pve_vm.py) | NAS 和本地 PVE QEMU，由 `--vm` 调用 |

本地构建和归档检查按[构建说明](BUILD.md#本地构建)执行。
下面的真机测试独立运行。记录测试时注明 FPK 版本、运行环境和实际执行的用例。

## 打包、签名和缓存

在仓库根目录使用 Linux 或 WSL 执行。签名测试使用临时生成的 RSA 密钥和证书，
无需配置发布凭据。CI 在独立任务中运行 Python 用例和缓存测试。修改工作流后，在本地运行最后一条命令。

```bash
python3 -m pip install -r scripts/requirements-sign.txt
python3 -m unittest discover -s tests
bash tests/cache.sh
actionlint .github/workflows/build.yml
```

[打包测试](../tests/test_build_fpk.py)核对文件权限、清单摘要和相同输入的复现性。
[产物更新测试](../tests/test_publish.py)在 Linux 下模拟检查失败和目标路径冲突，确认旧产物保持不变。
成功更新后应清理旧版本产物和旧签名包，保留无关文件。
测试还会在新包已写入、校验文件尚未替换时模拟写入失败，核对构建和签名两条路径的回滚结果。
[地址测试](../tests/test_backup_target.py)核对域名、IPv4 和 IPv6 的客户端仓库地址。
[签名测试](../tests/test_sign_fpk.py)检查两种签名的内容、权限、证书和防篡改校验。
[缓存测试](../tests/cache.sh)在临时目录内修改版本、打包脚本和补丁，检查应复用或失效的缓存层。
还会模拟编译期间改动补丁和同一工作区并发构建，检查旧缓存是否完整保留。
实际复测时连续运行两次 `bash scripts/container-build.sh`，第二次应输出 `Runtime cache hit`，
且冒烟和归档检查仍须通过。

### 调试附件

[归档检查](../tests/archive.sh)读取与安装包同名的 `.debug.zip`，核对前端映射与内嵌源码行数。
它会逐个比较安装包中三个程序和独立调试文件的 Build ID，
检查调试链接，并用 `addr2line` 将 Rust 入口地址解析到源码行。
在容器外运行时需要安装 GNU Binutils。

## 容器内的启停与备份

构建时会检查共享目录缺失时的启动提示、重复启停、网关登录和端口冲突。
停服用例会移除代理的 PID 文件，并让 API 的 PID 文件指向同一用户的其他进程。
两项 PBS 服务应正常退出，其他进程应继续运行。
测试使用镜像内的 Proxmox Backup Client 备份目录，恢复后逐字节比对。
随后在测试容器内移走存储配置。权限过宽的块目录应被拒绝。
恢复应用用户的私有权限后，默认存储应在原目录重新登记，并能再次恢复同一快照。
归档检查还会核对源码包中的维护文档和上游 Debian 版本。

若要在同一个一次性容器中运行虚拟机备份模拟，在 Linux 或 WSL 中执行以下命令。

```bash
PBS_TEST_VM=1 bash scripts/container-build.sh
```

该模式使用容器内 PBS 的默认存储和临时命名空间，按下文的 A、B 两个版本恢复启动。
它不访问 NAS，也不经过 PVE 节点调度。

## 准备真机测试

1. 在授权测试 NAS 上只安装 FPK，保留 `default` 数据存储。
   完成[首次管理员登录](../README.md#安装和首次登录)，在应用中心核对版本。
2. 使用中文 NAS 桌面和英文 PBS 界面。Windows 测试端准备 Python、Playwright 和 Chrome。
3. 运行备份测试时，准备 WSL 发行版 `Debian12`、Docker 和 `makedie/proxmox_ve:9.2.21` 镜像。
   确认客户端容器能访问 NAS 的 `8007` 端口。

在仓库根目录打开 PowerShell 7，按实际桌面地址设置 `$desktop`。
使用 IPv6 地址时保留方括号，例如 `https://[2001:db8::5]:5667`。
客户端使用同一主机的 8007 端口，请先确认该地址族可以直连。
脚本允许自签名证书。若测试 HTTP 桌面入口，登录信息将以明文发送，请使用隔离网络和专用测试账号。

```powershell
$env:PBS_TEST_NAS_USER = Read-Host 'NAS 测试账号'
$env:PBS_TEST_NAS_PASSWORD = Read-Host 'NAS 测试密码' -MaskInput
$desktop = 'https://nas.example:5667'
```

## 桌面窗口和导航

```powershell
python tests/navigation.py $desktop
```

脚本从桌面打开应用，检查仪表盘运行时间和服务器日期，遍历侧栏和标签页，
打开并取消新增存储窗口，再随机切页 60 次并调整窗口大小。
应用窗口宽度小于 880 像素时，侧栏会在选中页面后收起。脚本会先点击导航按钮再切换页面。
确认脚本正常退出且输出 `errors 0`。

如需复测 HTTP 网关，可另行执行 `python tests/navigation.py http://nas.example:5666`。

## 文件和镜像备份

```powershell
python tests/device_backup.py $desktop
```

脚本检查受限接口，按需临时开启直连，创建以 `qa-` 开头的存储、用户和 `roundtrip` 命名空间。
请记下输出中的 `Fixture` 标识，便于测试中断后核对资源。

客户端以 `DatastoreBackup` 角色备份两个文件版本和一份加密镜像。
恢复后分别用 `diff` 和 `cmp` 比较内容。脚本还检查存储间同步、校验、备注、保护、剪枝和垃圾回收。
成功时输出 `Device backup lifecycle passed`。

## 虚拟机在线备份模拟

```powershell
python tests/device_backup.py $desktop --vm
```

单独运行此模式。它跳过普通文件测试、应用重启和计划任务。

1. 本地容器用 PVE QEMU 的 TCG 模式启动带 16 MiB 磁盘的测试虚拟机，通过 QMP 在线备份到 `vm/990`。
2. 来宾将磁盘标记从 A 改成 B 后再次备份。第二次的 `reused` 和 `transferred` 都应大于零。
3. 脚本恢复两份配置和磁盘，逐字节比对后分别启动。
   `restoreA` 应读出 A，`restoreB` 应读出 B。
4. PBS 校验通过后，脚本输出 `VM roundtrip passed`。

此用例覆盖 QEMU 备份协议和 `pbs-restore`。
完整 PVE 节点上的 `vzdump`、`qmrestore` 调度和完整操作系统恢复需要另行验证。

## 重启和计划任务

以下命令会重跑文件和镜像测试，并通过应用中心停用、启用整个应用。
确认没有其他用户或任务使用该实例后再执行，避免与导航测试并行。

```powershell
python tests/device_backup.py $desktop --restart --schedule
```

- `--restart` 检查重启后快照和监听设置是否保留。
- `--schedule` 创建每分钟触发的校验任务，最多轮询约 150 秒。

两个选项可分别使用。

## 测试结束后

```powershell
Remove-Item Env:PBS_TEST_NAS_PASSWORD
Remove-Item Env:PBS_TEST_NAS_USER
```

确认应用正在运行，监听状态已经恢复，测试任务已经结束。
若脚本中断，按 `Fixture` 标识核对任务、ACL、用户、存储及其 `-copy` 副本。
仅清理本次创建的资源。

## 受限接口

[功能限制](STUBS.md#受限接口索引)中的路由规则见[应用身份补丁](../patches/proxmox-backup/0000-run-pbs-with-nas-package-identity.patch)
中的 `privileged_route` 和 `unsupported`。应用认证、存储和调度检查也在该补丁内。
界面入口和后台请求见同目录编号 `0001`、`0008` 和 `0009` 的补丁。

`device_backup.py` 的 `check_stubs()` 检查 17 个代表性 GET 请求是否返回 HTTP 501。
写入限制和调度分支需单独覆盖。修改规则时同步更新限制清单和 `tests/smoke.sh`。
