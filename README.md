# biobubble 工具箱

biobubble 工具箱用一个命令 `biobubble` 管理电脑上常用工具的安装和配置脚本，例如部署 Micromamba 或 Miniconda。它支持 Apple 芯片的 Mac、Windows WSL 和 Linux，新机器上只需要 bash 和 curl。

## 安装

在新机器上运行：

```bash
bash <(curl -fsSL https://raw.githubusercontent.com/BitHolly/biobox/main/biobubble.sh)
```

地址里的 `BitHolly/biobox` 是工具箱的 GitHub 仓库，对应 `biobubble.sh` 开头的 `BB_REPO`。在命令末尾加上脚本名，装好后会直接运行这个脚本，例如在末尾加 `micromamba`。

工具箱装在 `~/.local/share/biobubble/`，命令是指向 `biobubble.sh` 的链接 `~/.local/bin/biobubble`，安装不需要 sudo。机器上有 git 时用 `git clone` 安装；没有 git 时下载压缩包，因为新 Mac 在装命令行工具之前没有可用的 git。

`~/.local/bin` 不在 PATH 里时，安装会在登录 shell 的配置文件里加一行，把这个目录加进 PATH。新开终端即可直接用 `biobubble`，当前终端里先用完整路径 `~/.local/bin/biobubble` 运行。登录 shell 是 bash 时，这一行写在 `~/.bashrc`；在 macOS 上或已有 `~/.bash_profile` 时，`~/.bash_profile` 里也写。登录 shell 是 zsh 时，写在 `~/.zshrc`。

登录 shell 是其他 shell 时不自动设置，先用完整路径运行。运行一次 `micromamba` 或 `miniconda` 脚本后，它默认把登录 shell 改为 bash，并把这个目录加进 PATH。

## 常用命令

| 命令 | 作用 |
| --- | --- |
| `biobubble` | 在终端里打开菜单，先选板块，再选编号运行脚本；输出到管道时只列出脚本 |
| `biobubble help` | 列出所有脚本 |
| `biobubble <脚本> [参数]` | 运行 `scripts/<脚本>.sh`，参数原样传给脚本 |
| `biobubble help <脚本>` | 显示脚本开头的说明和可设置的环境变量 |
| `biobubble uninstall <脚本>` | 卸载这个脚本装的东西，菜单里对应“[x] 卸载”，菜单会标出每个软件装没装。`micromamba` 和 `miniconda` 的卸载会删除全部环境，要输入 `yes` 确认 |
| `biobubble update` | 下载并检查新版。Git 安装只允许快进合并，压缩包安装在检查通过后替换旧目录 |

安装和更新前，工具箱会检查入口文件、脚本目录和 Bash 语法。检查失败时保留原版本。

## 现有脚本

工具箱目前有 5 个脚本，在菜单里分成“环境部署”和“软件安装”两个板块：

| 脚本 | 板块 | 说明 |
| --- | --- | --- |
| `miniconda` | 环境部署 | 部署 Miniconda 工作环境，不创建分析环境 |
| `micromamba` | 环境部署 | 部署 Micromamba 工作环境，不创建分析环境 |
| `mirror` | 环境部署 | 切换 conda 镜像，可选官方地址、清华镜像和北大镜像 |
| `jupyterlab` | 软件安装 | 安装 JupyterLab，可装进已有环境或新建环境 |
| `jupyter-kernel` | 软件安装 | 把一个环境注册成 Jupyter 内核，在 JupyterLab 里选用 |

`micromamba` 和 `miniconda` 两个部署脚本除了安装软件，还会改动终端的设置：

- 在 `~/.condarc` 里设置 conda-forge 和 bioconda 两个 channel，优先级为 strict。
- 系统 bash 低于 5 时，从 conda-forge 安装新版 bash，并建立链接 `~/.local/bin/bash`。
- 登录 shell 不是 bash 时，用 `chsh` 改成 bash，要输入登录密码。不想改时设置 `CHANGE_SHELL=no`。
- 把 Micromamba 或 conda 的初始化代码写进 `~/.bash_profile` 或 `~/.bashrc`。
- 生成 `~/.biobubble.sh`，并在 `~/.bashrc` 里加一行来读取它。这个文件把 `~/.local/bin` 放到 PATH 最前面，设置提示符和 `ll` 别名，并让 `rm`、`mv`、`cp` 在删除或覆盖文件前先询问。

每次运行部署脚本都会重写 `~/.biobubble.sh`，个人设置写在 `~/.biobubble.local.sh` 里。

使用自定义目录时，卸载前要设置与安装时相同的 `MAMBA_ROOT` 或 `MC_ROOT`。脚本会检查安装目录里的文件和 Bash 初始化代码的起止标记。如果无法确认目录归属，或初始化标记不成对，脚本会停止卸载。脚本禁止删除用户主目录及其上级目录。

在国内下载 conda 软件包慢时，用 `mirror` 脚本切换到清华或北大镜像，例如 `biobubble mirror tuna`；切回官方地址用 `biobubble mirror official`。它按官方文档改写 `~/.condarc`，Micromamba 和 Miniconda 的 conda 都会读这个文件，所以两者共用同一套镜像设置。`mirror` 会重写整个 `~/.condarc`，文件里的其他设置不会保留；第一次重写前，原文件备份为 `~/.condarc.bak`。

`miniconda` 脚本按 Anaconda 官方的静默安装步骤安装 Miniconda，只用 conda-forge 和 bioconda 两个 channel，去掉了安装包自带的 defaults。打开终端时不自动进入 base 环境，用 `conda activate <环境名>` 进入。系统 bash 低于 5 时，新版 bash 装在单独的 `bash` 环境里，不改动 base。

## 安装 JupyterLab

`jupyterlab` 和 `jupyter-kernel` 两个脚本要先部署 micromamba 或 Miniconda。两者都装了时，两边的环境都会列出来，新建环境用 Micromamba；只想用其中一个时设置 `CONDA_TOOL=conda` 或 `CONDA_TOOL=micromamba`。

两边有同名的环境时（两边的根环境都叫 base），在菜单里按编号选；用 `JUPYTER_ENV` 或 `KERNEL_ENV` 指定时写环境的完整路径，例如 `JUPYTER_ENV=$HOME/miniconda3/envs/rnaseq`。只写名字分不清是哪一个，脚本会报错停下。

脚本按文件系统的规则识别同一个目录。在不区分大小写的磁盘上，已有 `Jupyter` 环境时，直接回车会复用它。环境列表读取失败，或目标目录已存在却没有登记时，脚本会停止安装，保留原目录。

检查装没装时，除了这些环境，还会看 PATH 里有没有 `jupyter-lab`。它不在任何环境里时，卸载菜单显示“已安装”，但脚本不能卸载它，只说明它在哪里：管理员装在 `/usr/local/bin` 这类系统目录里的，由管理员管理；自己用 pip 装的，给出卸载命令。

`jupyterlab` 脚本按 JupyterLab 官方文档从 conda-forge 安装。运行时列出现有环境，可以选一个，也可以新建；直接回车就装进环境 `jupyter`，没有这个环境时新建。新建环境时询问 Python 版本，直接回车用 3.13。不想被询问时用环境变量指定：

```bash
JUPYTER_ENV=jupyter PYTHON_VERSION=3.13 biobubble jupyterlab
```

装好后进入环境，运行 `jupyter lab` 启动。

`jupyter-kernel` 脚本按 IPython 官方文档，把另一个环境注册成内核，这样在 JupyterLab 里能用那个环境的 Python。运行时选择环境，再输入内核名和显示名，两者直接回车都用环境名。环境里没有 `ipykernel` 时自动安装。内核注册在用户目录里，JupyterLab 装在哪个环境都能看到。同名的内核会被覆盖。不想被询问时用环境变量指定：

```bash
KERNEL_ENV=rnaseq KERNEL_NAME=rnaseq KERNEL_DISPLAY="RNA-seq" biobubble jupyter-kernel
```

内核名不能是 `.` 或 `..`。卸载内核和 JupyterLab 时，删除环境、配置或数据都需要单独确认，默认保留。

- `biobubble uninstall jupyter-kernel` 只删除菜单中选中的用户内核，保留其他目录里的同名内核。
- `biobubble uninstall jupyterlab` 在保留环境时会核对 conda 的安装记录和卸载结果。用 pip 安装的 JupyterLab 需在对应环境中运行 `python -m pip uninstall jupyterlab`。脚本只清理用户主目录下的 Jupyter 标准目录，保留自定义目录。删除数据目录会一起删除其中的内核。
- 只有独立环境位于环境管理器配置的环境目录下时，脚本才会询问是否删除整个环境。根环境、包含子环境的目录和无法确认归属的环境都会保留。

## 新增脚本

在 `scripts/` 里新建 `<名字>.sh`，开头写一行说明：

```bash
#!/usr/bin/env bash
#
# 说明：一句话说明这个脚本做什么
```

`biobubble` 列出脚本时读取“说明”这一行，`biobubble help <脚本>` 显示开头的整段注释。

再写一行 `# 分类：板块名`，菜单按板块分组，例如 `# 分类：软件安装`。没写这一行的脚本归到“其他”板块。

在菜单里选中脚本后，运行前只显示这段注释里的简介。“说明”“卸载”“分类”三行不显示，“用法：”和“环境变量：”两段也不显示，所以运行前需要知道的事项写在这两段之外。

支持卸载的脚本再写一行 `# 卸载：一句话`，并处理 `--uninstall` 和 `--status` 两个参数。`biobubble uninstall` 和菜单里的“[x] 卸载”只认写了这一行的脚本。

`--status` 用退出码回答装没装：已安装时退出码是 0，没装时是 1。卸载菜单对每个脚本运行一次 `--status`，已安装的正常显示，没装的显示成暗色，并标出“已安装”或“未安装”。

提交并推送到 GitHub 后，各台机器运行 `biobubble update` 就能用上新脚本。

## 编写约定

- 每个脚本都能单独运行，不依赖 `biobubble.sh`。
- 能调整的设置放在脚本开头，用环境变量覆盖，例如 `MAMBA_ROOT=~/mm biobubble micromamba`。
- 脚本要能反复运行：装过的跳过，已经写入的配置不重复写入。
- 输出统一用 `msg`、`step`、`warn` 和 `die` 这 4 个函数，写法照 `scripts/micromamba.sh`。
- 不认识的参数要报错退出，不能当成没有参数继续运行。
- `biobubble.sh` 只用 bash 3.2 支持的写法，因为新 Mac 自带的 bash 是 3.2。

## 回归测试

在仓库根目录运行 `python3 tests/test_scripts.py -v`。测试使用 Python 标准库、临时用户目录和模拟的环境管理器。Git 更新测试只访问临时本地仓库。要指定 Bash 版本，可以运行 `TEST_BASH=/bin/bash python3 tests/test_scripts.py -v`。
