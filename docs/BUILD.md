# 构建与补丁维护

## 本地构建

在 Linux 或 WSL 中准备支持 `linux/amd64` 的 Docker 环境，然后从仓库根目录执行以下命令。

```bash
bash scripts/container-build.sh
```

[构建脚本](../scripts/container-build.sh)把当前目录挂载到容器的 `/work`，
首次构建准备依赖并编译 PBS。生成 FPK 后，容器并行执行冒烟测试和归档检查。
两项检查都通过后才更新 `dist/`。如果构建或测试失败，目录中的文件可能来自上一次成功构建。
构建成功后会清理旧版本产物和此前生成的签名包，包括同版本的签名包。
需要保留的文件请提前移出 `dist/`。重新构建后请使用新生成的未签名包签名。

构建和签名共用[产物更新脚本](../scripts/publish.py)。在 Linux 和 WSL 中，两者按输出目录互斥。
替换文件时若遇到写入错误，脚本会尝试恢复整组旧文件。若恢复也失败，请根据错误提示
检查 `.previous.*` 目录中的原文件，核对校验和后再使用。进程被强制结束时也应检查该目录。

`tests/smoke.sh` 会创建测试账号和应用目录，只能在一次性容器中运行。
如需单独复查已有安装包，执行 `bash tests/archive.sh`。

在 WSL 中构建时，优先将仓库、下载缓存和产物保存在 Windows 盘。
仅将依赖 Linux 文件系统语义的临时文件放入 WSL。构建结束后清理本次创建的临时文件和容器。

## 初始化上游子模块

首次完整构建会初始化缺失的 `upstream/proxmox-backup` 子模块。
如需提前查看源码，可在克隆时加 `--recurse-submodules`。
建议在 Linux 或 WSL 中检出，Windows Git 可能无法处理上游文件名中的反斜杠和测试用符号链接。

切换主仓库分支后，先检查子模块是否有未保存的改动。
确认工作区干净后，执行以下命令同步到主仓库指定的提交。

```bash
git submodule update --init --depth 1 -- upstream/proxmox-backup
git submodule status
```

[源码准备脚本](../scripts/fetch.sh)会核对主仓库暂存区的子模块指针、实际检出提交和 `PBS_COMMIT`。
从构建源码归档重新构建时，没有主仓库的 Git 索引。
脚本按 `PBS_TAG` 拉取缺失的上游仓库，再校验提交。

## 更新上游

在子模块中检出目标提交，然后更新 [versions.env](../versions.env)。

| 变量 | 核对内容 |
| --- | --- |
| `PBS_TAG`、`PBS_COMMIT` | 上游标签和对应的完整提交哈希 |
| `PBS_DEB_VERSION` | 上游 `debian/changelog` 首条记录的完整版本 |
| `PACKAGE_VERSION` | FPK 清单和文件名使用的版本 |
| `BUILDER_IMAGE` | 构建镜像标签及摘要 |
| `REST_VERSION`、`SYS_VERSION` | 构建环境中两个 Rust 共享库的版本 |

本地调试时可临时递增 `PACKAGE_VERSION` 连字符后的数字。
正式发包前将其恢复为 `PBS_DEB_VERSION`，保留上游修订号。

### 核对子模块指针

主动更新上游版本时，在主仓库根目录暂存子模块指针和版本文件，再比较三处提交哈希。

```bash
git add -- upstream/proxmox-backup versions.env
git diff --cached --submodule=short -- upstream/proxmox-backup versions.env
source versions.env
git rev-parse :upstream/proxmox-backup
git -C upstream/proxmox-backup rev-parse HEAD
printf '%s\n' "$PBS_COMMIT"
```

最后三行输出应完全一致。若只是切换分支后本地检出版本落后，
请按[初始化上游子模块](#初始化上游子模块)同步工作区，避免暂存旧指针。

## 维护补丁

[编译脚本](../scripts/build.sh)导出锁定的 PBS 源码，再从容器的 Cargo 源码目录复制所需共享库。
两组补丁都应用到临时副本，使用这个安装包的 PVE 节点无需应用这些补丁。

| 补丁目录 | 修改对象 |
| --- | --- |
| [patches/proxmox](../patches/proxmox) | 编入 PBS 的 `proxmox-rest-server` 和 `proxmox-sys` |
| [patches/proxmox-backup](../patches/proxmox-backup) | PBS 自身的服务端和管理界面 |

1. 在 `.build/worktrees/` 下准备临时副本，按编号应用本次改动之前的补丁。
2. 以应用前序补丁后的状态为基准，只导出本次修改的差异。
3. 保存为 `patches/<上游仓库名>/<四位编号>-<英文短名>.patch`。
   各仓库独立从 `0000` 开始编号。构建使用 `git apply --whitespace=error-all` 检查补丁。
4. 重新构建并检查归档。修改认证、网关、存储或调度后执行[真机回归](TESTING.md)。
   调整受限功能时同步更新[功能限制](STUBS.md)。

## 构建缓存

本地和 CI 使用相同的[缓存键](../scripts/cache-key.sh)。默认自动复用匹配的运行时。
完整构建和缓存命中都会重新打包、生成源码归档并执行测试。

| 缓存 | 何时复用 |
| --- | --- |
| `.build/pbs-runtime.tar` 和对应的 `.key` | 上游版本、镜像、补丁和运行时构建脚本一致时，直接取出已编译程序、调试符号、资源和对应源码 |
| `.build/cargo-target.tar` | 运行时未命中时，恢复编译目录，由 Cargo 判断需要重新编译的依赖 |
| `.build/apt/`、`.build/assets/` | 再次安装编译依赖或提取界面资源时，复用已下载的 Debian 包 |

只改应用版本号、启动脚本、图标、翻译或打包逻辑时，通常无需编译 Rust。
修改上游补丁后，构建会重新应用补丁，编译期间并行准备界面资源。

如需重新生成运行时，可用 `PBS_RUNTIME_CACHE=save bash scripts/container-build.sh`。
要确保只使用已有运行时，可指定 `PBS_RUNTIME_CACHE=restore`。缓存缺失或不匹配时命令会失败。

同一工作区一次只能运行一个构建。构建期间修改上游版本、补丁或编译脚本会影响缓存键。
脚本会在写入缓存和提交产物检查前核对构建输入。若提示输入已改变，请重新运行构建。

## GitHub Actions

[构建工作流](../.github/workflows/build.yml)在向开发分支 `dev` 或未来的稳定分支 `master` 推送相关改动时运行。
拉取请求涉及指定路径时也会触发构建。
静态检查与构建并行。工作流先查找精确匹配的运行时，未命中时才恢复编译和下载缓存。
在任务摘要中查看缓存命中情况和安装包大小。

自动构建生成 `pbs-unsigned`、`pbs-source` 和 `pbs-debug`。手动运行时可选择下列选项。

| 输入 | 行为 |
| --- | --- |
| `sign_package` | 使用标准证书签名 |
| `sign_fygo` | 使用独立的国际版证书签名，可与标准签名同时选择 |
| `make_release` | 检查发包版本，自动启用标准签名，创建 GitHub 预发布版本 |

签名任务只下载通过检查的未签名安装包及其 SHA-256 文件。
两种签名分别从同一个未签名包生成，结果保存在 `pbs-signed`。
预发布包含未签名包、所选签名包、源码归档、独立的调试 ZIP 和 `SHA256SUMS.txt`。

## 运行目录

统一网关通过 `/app/appstore-proxmox-pbs/` 和 `app.sock` 访问 PBS。
临时运行文件和共享内存位于 `/dev/shm/appstore.proxmox.pbs`。
持久数据的目录布局见[备份存放位置](../README.md#备份存在哪里)。

## 产物与签名

[打包脚本](../scripts/build_fpk.py)使用 Python 标准库生成两层 gzip 压缩的 USTAR 归档。
先生成 `app.tgz` 并将其 MD5 写入清单，再封装安装包。构建结果位于 `dist/`。

| 文件后缀 | 用途 |
| --- | --- |
| `.fpk` | 在应用中心安装 |
| `.fpk.sha256` | 核对安装包完整性 |
| `.build-source.tar.gz` | 保存构建材料、测试、文档和应用补丁后的 PBS 源码 |
| `.debug.zip` | 前端源码映射和 Rust 调试符号 |

### 调试附件

[调试归档脚本](../scripts/debug_bundle.py)对照打过补丁的源码核对 JavaScript 拼接结果。
解压对应版本的 ZIP，在浏览器开发者工具中从 `frontend/` 目录为 `proxmox-backup-gui.js` 或 `package.js` 添加同名的 `.map` 文件。
两份映射内嵌源码。ZIP 还保留上游提供的 Font Awesome CSS 映射。

`rust/` 包含 API、代理和管理工具各自的 `.debug` 文件。
构建时启用 Cargo 的 `debug=1`，保留函数和源码行信息，局部变量与类型信息有限。
构建脚本先提取调试符号，再剥离程序并写入 `.gnu_debuglink`。
同一版本的不同构建可能有不同的 Build ID，应使用与安装包同一次构建的附件。

将 `.debug` 文件放在对应程序旁的 `.debug/` 子目录中，GDB 可按调试链接加载符号。
也可在解压后的附件目录中使用 `addr2line`，将下方示例地址替换为程序内的相对地址。

```bash
addr2line -Cf -e rust/proxmox-backup-proxy.debug 0x123456
```

查阅该次构建的 Rust 源码时，使用同批发布的 `.build-source.tar.gz`。

安装包只携带生产版 Ext JS，启用调试参数时也加载生产脚本。
离线帮助与主界面共用脚本和样式，PDF 保留在 `/docs/proxmox-backup.pdf`。

### 本地签名

未签名构建无需提供证书。签名时使用 Python 3.12，并通过环境变量提供 PEM 文本。
在 GitHub Actions 中，将同名变量配置为组织或仓库 Secret。

| 目标 | RSA 私钥 | 证书或证书链 | 输出后缀 |
| --- | --- | --- | --- |
| 标准版 | `FPK_SIGNING_KEY` | `FPK_SIGNING_CERT` | `.fnos.fpk` |
| 国际版 | `FYGO_FPK_SIGNING_KEY` | `FYGO_FPK_SIGNING_CERT` | `.fygo.fpk` |

在仓库根目录执行准备命令，再按目标选择一条签名命令。

```bash
python3 -m pip install -r scripts/requirements-sign.txt
source versions.env
package="dist/appstore.proxmox.pbs.$PACKAGE_VERSION.x86_64.fpk"
(cd dist && sha256sum -c "$(basename "$package").sha256")
```

```bash
python3 -m scripts.sign_fpk fnOS "$package"
python3 -m scripts.sign_fpk FygoOS "$package"
```

[签名脚本](../scripts/sign_fpk.py)核对私钥和证书，写入 `META-INF/` 后重新读取归档，
验证文件摘要和 RSA 签名，另存签名包及对应的 SHA-256 文件。
私钥只传给对应签名步骤，不放进构建容器、缓存或源码归档。
