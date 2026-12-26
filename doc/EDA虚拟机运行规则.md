# EDA_CentOS7.9 虚拟机运行规则

> **个人环境说明**　这台虚拟机由我自行配置。若你也想使用这套流程，请自行搭建虚拟机，配置 EDA 工具及许可证、SSH、共享目录和启动服务。下文的路径、服务名、快照编号及磁盘修复步骤仅适用于我的环境。请按自己的配置调整，尤其不要直接照搬快照回退或磁盘修复命令。

更新于 2026-12-26，适用于 CachyOS 宿主机上的 VMware Workstation 虚拟机 `EDA_CentOS7.9`。

- 虚拟机配置文件：`/run/media/vv/Data/Virtual Machines/EDA_CentOS_7.9/CentOS7.9.vmx`
- 当前快照：只保留快照 `0`（`vmrun -T ws listSnapshots` 显示 `0`），回退目标是快照 `0`
- 使用原则：按需启动，用完正常关机、回退到快照 `0`，再关闭 VMware 后台程序（`vmware-networks`、`vmware-usbarbitrator` 这两个系统服务可以保留，见规则 4 备注）
- 使用方式：可以完全不打开 VMware Workstation 图形界面，只用 `vmrun` 命令行完成启动、关机、回退，详见下方“无 GUI 命令行流程”；也可以使用 GUI，两种方式规则相同
- 描述符损坏处理：如果开机或回退快照报 `The file specified is not a virtual disk`，就是已确认的 NTFS3/VMDK 描述符损坏；先退出 VMware 并确认虚拟机已关机，然后**直接运行修复脚本**（见下方“异常处理”），不要删除快照或磁盘，也无需先询问

> 回退快照 `0` 会丢弃快照之后虚拟机内部磁盘上的改动。需要保留的工程、结果、日志必须先放入共享文件夹 `Linux_D`，或通过 SSH 传回宿主机；宿主机 `/run/media/vv/Data` 上的文件不受回退影响。

## 无 GUI 命令行流程（已验证，可不打开 VMware 界面）

可以完全不打开 VMware Workstation 图形界面，只用 `vmrun` 完成启动、使用、关机和回退；`vmrun` 仍会启动后台 `vmware-vmx` 运行虚拟机，但不会打开 `vmware` 主窗口或 `vmware-tray`。前提是 VMware 网络和 USB 服务在运行（宿主机重启后通常已自动运行；若之前停止过，先执行 `sudo systemctl start vmware-networks vmware-usbarbitrator`，需要管理员密码）。

1. Codex 按需启动时先检查 `vmrun -T ws list`。如果这台虚拟机已经运行，直接检查 SSH 和共享目录。确认关机后使用已安装的用户服务：

   ```bash
   VMX="/run/media/vv/Data/Virtual Machines/EDA_CentOS_7.9/CentOS7.9.vmx"
   systemctl --user start eda-centos79.service
   systemctl --user status eda-centos79.service --no-pager
   vmrun -T ws list
   ```

   本机服务文件为 `~/.config/systemd/user/eda-centos79.service`，只启动上述虚拟机，采用 `nogui`。无需 enable。先确认 Data 盘已挂载且 PD 项目的 `tmp/` 存在。普通桌面终端仍可手动执行 `vmrun -T ws start "$VMX" nogui`。Codex 直接启动若报 -19，先查 `NoNewPrivs` 和用户服务，不要盲目改 vmware-vmx 权限。

   服务 active 只说明启动进程还在运行。2026-12-26 第二次实测全程无 GUI，约 104 秒后 VMware Tools 就绪。冷启动先等待，间隔数秒重试，约 4 分钟仍未就绪时检查日志和控制台，不重复启动。执行 EDA 前确认以下检查通过：

   ```bash
   vmrun -T ws checkToolsState "$VMX"
   ssh -o BatchMode=yes -o ConnectTimeout=8 eda_centos79 'hostname && cd /mnt/hgfs/Linux_D/Projects/PD && test -r README.md && test -w tmp'
   ```

   主机名应为 `icpc`。需要查看桌面时可从 VMware 主窗口选择正在运行的虚拟机。运行期间保持宿主机用户会话，避免注销中断任务。

2. 先核实结果已保存到宿主机。服务设置了 `RefuseManualStop=yes`，不要用 systemctl stop 或 restart 代替客户机正常关机。按规则 3 分步执行，确认关机后再回退。若报 `The file is already in use`，先确认虚拟机已关机、vmware-vmx 已退出，再退出主窗口和托盘并重试回退，不手删锁文件。

   ```bash
   vmrun -T ws stop "$VMX" soft
   vmrun -T ws list              # Total running VMs: 0
   vmrun -T ws revertToSnapshot "$VMX" "0"
   vmrun -T ws listSnapshots "$VMX"   # 快照 0
   ```

3. 关机后用户服务应自动回到 `inactive`。按规则 4 检查 `vmware-vmx` 已退出。如需停止 VMware 系统服务，按规则 4 的 `sudo systemctl stop ...` 操作（需要管理员密码）。

## 1. 按需启动：只有本机没有所需 EDA 软件时才打开

- 仅当需要本机未安装的 EDA 工具时，才启动 `EDA_CentOS7.9`，例如 `FM`（Formality）、`ICC2`（IC Compiler II）等。
- 本机已有的工具优先在本机运行，不要为了待命而常开虚拟机。

## 2. 已配置的连接方式与共享文件夹

- **SSH：** 宿主机已配置别名，直接执行：

  ```bash
  ssh eda_centos79
  ```

  对应 `master@192.168.57.10`，使用 `~/.ssh/config` 中的 `Host eda_centos79` 和密钥 `~/.ssh/id_ed25519_centos79`；登录后主机名为 `icpc`。
  - 使用前确认虚拟机已开机、宿主 `vmnet8` 为 `192.168.57.1/24`。如果之前停止过网络服务，先执行 `sudo systemctl start vmware-networks vmware-usbarbitrator`。

- **共享文件夹：** 客户机中的共享名是 `Linux_D`，对应宿主机的 Data 盘 `/run/media/vv/Data`，已开启读写。
  - 客户机内访问路径以实际挂载为准，通常为 `/mnt/hgfs/Linux_D`。
  - 需要跨任务保留或与宿主机交换的文件，直接放在 `Linux_D` 中；不要只留在虚拟机内部磁盘。

## 3. 任务结束：正常关机并回退到快照 0

按顺序执行：

1. 在客户机内正常关机（不要挂起、不要强制断电），或在宿主机执行：

   ```bash
   VMX="/run/media/vv/Data/Virtual Machines/EDA_CentOS_7.9/CentOS7.9.vmx"
   vmrun -T ws stop "$VMX" soft
   ```

   确认虚拟机已经完全关机：

   ```bash
   vmrun -T ws list   # 应显示 Total running VMs: 0
   ```

2. 确认需要保留的文件已经在共享文件夹 `Linux_D` 中。
3. 回退到快照 `0`，防止快照差量盘持续膨胀：

   ```bash
   vmrun -T ws revertToSnapshot "$VMX" "0"
   vmrun -T ws listSnapshots "$VMX"   # 应显示快照 0
   ```

   也可以在 VMware 界面使用 `VM > Snapshot > Revert to Snapshot: 0`，或在 Snapshot Manager 中选择快照 `0` 回退。
4. 回退后保持虚拟机处于关机状态，直到开始下一次任务。

**注意：** 快照 `0` 是唯一应保留的基线快照；不要删除快照 `0` 或基础虚拟盘，也不要长期保留其他快照。若开机或回退时报 `The file specified is not a virtual disk`，先不要删除任何快照或磁盘，**直接按照下方“异常处理”调用修复脚本修复**。

## 4. 彻底关闭 VMware 后台程序

确认虚拟机已关机并回退到快照 `0` 后，退出 VMware 的用户态后台程序：

如果全程使用上面的无 GUI 流程，本来就没有 VMware 主窗口和托盘需要退出，直接跳到第 3 步确认 `vmware-vmx` 已退出即可；使用过 GUI 时再执行第 1、2 步。

1. 退出 VMware Workstation 主窗口（`File > Exit`，不要只关闭虚拟机标签页）。
2. 右键系统托盘的 VMware 图标并选择 `Exit`/`Quit`，退出 `vmware-tray`。
3. 检查是否还有界面、托盘或虚拟机进程：

   ```bash
   pgrep -af '/usr/lib/vmware/bin/(vmware|vmware-tray|vmware-vmx)' || echo "已全部退出"
   ```

   不要在有虚拟机运行时强杀 `vmware-vmx`；应先正常关机。
4. 如需连 VMware 的后台服务也停止、做到没有任何 VMware 进程：

   ```bash
   sudo systemctl stop vmware-networks vmware-usbarbitrator
   ```

   这两个服务负责虚拟网络和 USB 仲裁；停止后 `vmnet8` 和 SSH 暂不可用，下次使用前用 `sudo systemctl start vmware-networks vmware-usbarbitrator` 恢复（重启宿主机也会自动启动）。不要用 `disable`，只做 `stop`。

   **备注：** 平时没有停止 `vmware-networks` 和 `vmware-usbarbitrator` 也没关系。它们是 VMware 的虚拟网络和 USB 仲裁系统服务，不解析也不读写虚拟磁盘；只要虚拟机已关机，且 VMware 主窗口、托盘和 `vmware-vmx` 已退出，留着这两个服务运行不会读写或影响虚拟机文件。只有想做到完全没有 VMware 进程时，再执行上面的 `sudo systemctl stop`。

## 异常处理

- **开机或回退报 `The file specified is not a virtual disk`（已确认的 NTFS3/VMDK 描述符损坏）：遇到这个报错就直接按下面步骤调用修复脚本，不要删除快照或磁盘，也无需先额外排查或询问。已确认的直接机制是 NTFS3 的 MFT 初始化数据长度未持久化（底层数据完整，重启后尾部读出为零），具体内核代码缺陷与触发条件仍待定位，详见 TMP 仓库的 VMDK描述符损坏问题交接.md。**
  1. 先退出 VMware，确认 `vmrun -T ws list` 显示 0 台，且没有 `vmware`、`vmware-tray`、`vmware-vmx` 进程。
  2. 在 PD 仓库根目录（`/run/media/vv/Data/Projects/PD`）直接运行修复脚本（默认对 `EDA_CentOS7.9` 应用修复并自动备份；只想检查可先加 `--dry-run`）：

     ```bash
     ./others/scripts/repair-eda-centos79-vmdk.sh
     ```

  3. 修复完成后可直接用 `vmrun -T ws revertToSnapshot "$VMX" "0"` 回退到快照 `0`（无需打开 VMware 界面），也可以重新打开 VMware 后回退。备份在 PD 仓库的 `tmp/vmdk-repair-*/`，extent 数据不会受影响。
- **快照整合报 `The file is too large`：** 不要删除 `~/.vmware/config` 中的 `diskLib.sparseMaxFileSizeCheck = "FALSE"`，也不要移除 `.vmx` 里的同名设置；这是 NTFS3 上避免整合误判所需的配置。

## 每次使用后的检查清单

- [ ] 只在本机缺少所需 EDA 工具时才启动虚拟机
- [ ] 需要保留的结果已放入共享文件夹 `Linux_D`
- [ ] 虚拟机已正常关机，`vmrun -T ws list` 显示 0 台
- [ ] 已回退到快照 `0`
- [ ] 若开机或回退时报 `The file specified is not a virtual disk`，已先退出 VMware 并确认关机，然后直接运行 `./others/scripts/repair-eda-centos79-vmdk.sh` 修复并复查盘链
- [ ] VMware 主窗口、托盘和 `vmware-vmx` 已退出（`vmware-networks`、`vmware-usbarbitrator` 未停止不影响；需要完全没有 VMware 进程时再停止）
