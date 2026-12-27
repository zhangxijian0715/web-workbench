# 网页工作台 1.0

macOS 菜单栏工具：双击 HTML 文件时自动判断能否直接打开，需要本地 HTTP 服务的网页一键启动文件服务并定位到该文件。
菜单栏程序用 Swift 写，直接管理一个 Python 文件服务，不经过 shell 脚本。

## 目录

```
源码/
  Sources/        Swift 菜单栏程序
    main.swift            入口，处理 --set-html-handler
    AppDelegate.swift     菜单、双击网页的路由、弹窗
    FileServer.swift      启停 Python 服务、端口选择与健康检查
    HTMLInspector.swift   分析网页是否需要本地 HTTP 服务
    HTMLHandler.swift     注册为 HTML 文件的默认打开方式
    FileAccess.swift      首次启动的文件夹授权
    ThreeMirror.swift     打开终端启动 Three.js 镜像、发送停止请求
    AppLog.swift          与 Python 服务共用的日志文件
    UI.swift              弹窗、前后台切换等统一界面操作
  Resources/      随 .app 打包的资源
    server.py             本地文件服务
    threejs_offline.py    Three.js 离线镜像
    home.html             服务首页，可以自由修改
    browser.html          文件浏览器页面
    logs.html             运行日志页面
    Info.plist、图标
  Scripts/
    build.sh              编译并打包到 源码/build/网页工作台.app
    install.sh            构建后安装到「应用程序」，并设为 HTML 默认打开方式
```

## 构建与安装

```zsh
zsh 源码/Scripts/build.sh     # 只构建
zsh 源码/Scripts/install.sh   # 构建并安装
```

需要 Xcode 命令行工具（提供 swiftc 和系统自带的 python3）。

## 使用

- 打开应用后只会在菜单栏出现图标，文件服务默认不启动
- 双击 `.html` 文件：
  - 没用到 ES Module、fetch、Worker、本地存储等功能的网页，直接交给 Firefox 打开
  - 用到了的网页会弹窗，选「打开文件浏览器」会自动启动服务并定位到该文件
- 菜单栏图标：启动或停止文件服务、启动或停止 Three.js 镜像、查看日志、文件访问授权、退出
- 文件浏览器：地址 `http://127.0.0.1:8765/files`，按 W 只看网页文件，Command Shift G 跳转路径
- 迁移或移动 App 前先从菜单栏退出。首次启动会把 Python 脚本和页面复制到 `~/Library/Application Support/WebWorkbench/runtime`，运行中的服务不依赖原安装位置

## Three.js 离线镜像

菜单栏选「启动 Three.js 镜像」会打开终端，用 sudo 运行 `threejs_offline.py`，需要输入一次管理员密码。

- 扫描整个用户主目录里引用的 three.js 地址（自动跳过系统库、缓存、node_modules 和已下载的镜像目录），有网时下载到 `~/ThreeJs/mirror`；可用环境变量 `THREE_SCAN_DIR` 限定扫描范围
- 断网后把相关域名指向本机 HTTPS 镜像，网络恢复后自动还原 hosts
- 按 Ctrl+C 或在菜单栏选「停止」即可退出，退出时会还原 hosts
- 如果异常退出导致 hosts 残留，运行 `sudo python3 threejs_offline.py --restore-hosts`

## 日志

菜单栏程序和 Python 服务都写入 `~/Library/Application Support/WebWorkbench/server.log`，
服务运行时可在菜单栏选「查看日志」以网页形式查看。

## 与旧版的差异

- 去掉了 launcher.sh、authorize.sh 和三层进程互相查找的逻辑，端口冲突改为弹窗换端口
- 页面从 Python 字符串拆成独立的 html 文件，初始路径改为由页面读取 URL 参数
- 旧版没有菜单入口的 Three.js 镜像现在可以直接从菜单栏启动和停止
- 固定使用系统自带的 python3，不再依赖 Homebrew
- 安装包缺少脚本时会直接弹窗提示，而不是等待超时
