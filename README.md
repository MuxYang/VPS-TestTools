# VPS Comprehensive Testing Script

这是一个从零开始编写的全面VPS评测脚本，包含VPS信息检测、磁盘测速、内存测试、中国大陆三网路由追踪、全国节点测速及流媒体解锁测试。
交互界面简单直观，采用数字菜单和全中文显示。

## 功能介绍

1. **VPS 系统信息**：展示CPU核心、频率、内存、Swap、磁盘空间、虚拟化架构、操作系统及公网IP。
2. **磁盘速度与 IOPS 测试**：使用 `fio` 进行 4K 随机读写（IOPS）和 1M 顺序读写测试。
3. **内存读写速度测试**：使用 `sysbench` 测量内存读取和写入速度。
4. **路由与延迟测试**：使用 `nexttrace` 并发测试三网路由，可选仅测试北上广（简洁版）或全国各省份（完整版），自动识别线路类型（如 CN2 GIA, CMI, AS9929 等）并展示延迟。
5. **中国大陆节点测速**：使用 Ookla `speedtest-cli` 选定5个大陆节点（电信、联通、移动）测试上下行带宽及延迟，有效减少流量消耗。
6. **流媒体解锁测试**：集成知名的 `RegionRestrictionCheck` 外部脚本进行流媒体解锁检测。
7. **一键运行全部测试**：顺序执行上述所有核心测试，输出完整测试报告。

## 使用方法

一键运行脚本：

```bash
curl -O https://raw.githubusercontent.com/jules/vps_test/main/vps_test.sh
chmod +x vps_test.sh
./vps_test.sh
```

*(注意：测试运行依赖于您的服务器网络和外部测速节点的状态，部分节点可能因维护而无法连接。)*

## 依赖说明
脚本在运行时会自动检测并使用系统包管理器 (`apt`, `yum`, `pacman`, `apk`) 安装必要的依赖：`curl`, `wget`, `jq`, `sysbench`, `fio`, `nexttrace`, `speedtest`。
如需手动安装，请参考系统对应的包管理命令。
