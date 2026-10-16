#!/bin/bash

# ===================================================
# 极速瘦身与系统优化脚本 (ali-slim.sh)
# 版本：4.9 极限转发/探针安全自愈版
# ===================================================
SCRIPT_VERSION="v4.9 极限转发/探针安全自愈版"

# 全局颜色变量提取，供所有交互菜单使用
RED='\033[0;31m'
GREEN='\033[0;32m'
CYAN='\033[0;36m'
WHITE='\033[1;37m'
PINK='\033[1;35m'
NC='\033[0m'
SEP="${PINK}-------------------------------------------------------------------${NC}"

# ===================================================
# 0. 修复底层状态与 apt 结构性报错 (含 Perl/Debconf 损坏自动自愈)
# ===================================================
echo -e "\n---> 正在检查并修复包管理器与 Perl 核心状态..."
mkdir -p /var/lib/apt/lists/partial /var/lib/apt/lists/auxfiles
rm -f /etc/apt/apt.conf.d/99-auto-clean-cache

# 自动检测是否被旧版脚本误删了 Debconf 或 DebianLinux 模块，若缺失则执行底层物理直解恢复
if [ ! -f /usr/share/perl5/Debconf/Db.pm ] || [ ! -f /usr/share/perl5/DebianLinux.pm ]; then
    echo -e "---> 检测到 Perl/Debconf 核心模块缺失，正在执行底层静默恢复..."
    apt-get update -y >/dev/null 2>&1
    cd /tmp || exit 1
    rm -f debconf*.deb linux-base*.deb perl*.deb
    PERL_MOD_PKG=$(apt-cache search --names-only '^perl-modules-5\.' | awk '{print $1}' | sort -V | tail -n 1)
    apt-get download debconf linux-base perl-base $PERL_MOD_PKG >/dev/null 2>&1
    for deb in debconf*.deb linux-base*.deb perl*.deb; do
        [ -f "$deb" ] && dpkg-deb -x "$deb" /
    done
    rm -f debconf*.deb linux-base*.deb perl*.deb
    cd ~ || true
fi

DEBIAN_FRONTEND=noninteractive dpkg --configure -a >/dev/null 2>&1
DEBIAN_FRONTEND=noninteractive apt-get --fix-broken install -y >/dev/null 2>&1
apt-get clean >/dev/null 2>&1

# ===================================================
# 1. 部署系统级 APT 黑名单与 DPKG 持久化文档拦截
# ===================================================
echo -e "\n---> 正在写入 APT 底层黑名单与持久化瘦身规则..."
mkdir -p /etc/apt/preferences.d/
cat > /etc/apt/preferences.d/99-block-ghosts << 'EOF'
Package: gcc-[0-9]* g++* cpp-[0-9]* llvm* libllvm* clang* libclang* mimic* mycroft*
Pin: release *
Pin-Priority: -1
EOF

# 从 dpkg 底层永久禁止解压文档、手册及非中英语言包（安全省空间且不破坏包结构）
mkdir -p /etc/dpkg/dpkg.cfg.d/
cat > /etc/dpkg/dpkg.cfg.d/01_nodoc << 'EOF'
path-exclude /usr/share/doc/*
path-include /usr/share/doc/*/copyright
path-exclude /usr/share/man/*
path-exclude /usr/share/groff/*
path-exclude /usr/share/info/*
path-exclude /usr/share/lintian/*
path-exclude /usr/share/linda/*
path-exclude /usr/share/locale/*
path-include /usr/share/locale/en*
path-include /usr/share/locale/zh*
path-include /usr/share/locale/locale.alias
EOF

# ===================================================
# 2. 更新系统与核心依赖
# ===================================================
echo -e "\n---> 正在同步软件源并加固系统核心依赖..."
apt-get update -y >/dev/null 2>&1
DEBIAN_FRONTEND=noninteractive apt-get install --reinstall -y debconf perl-base linux-base >/dev/null 2>&1
DEBIAN_FRONTEND=noninteractive apt-get upgrade -y >/dev/null 2>&1
DEBIAN_FRONTEND=noninteractive apt-get install -y curl iproute2 dnsutils cron >/dev/null 2>&1

# ===================================================
# 3. 专项拦截与剿灭：面板流氓组件 (Mimic) 清理
# ===================================================
echo -e "\n---> 正在查杀自动拉取的 Mimic 组件及其专属账户..."

if command -v docker &> /dev/null; then
    docker rm -f mimic >/dev/null 2>&1
    docker rmi mycroftai/mimic3 mycroftai/mimic >/dev/null 2>&1
fi

if command -v pip &> /dev/null; then
    pip uninstall -y mimic mycroft-mimic3-tts >/dev/null 2>&1
elif command -v pip3 &> /dev/null; then
    pip3 uninstall -y mimic mycroft-mimic3-tts >/dev/null 2>&1
fi

DEBIAN_FRONTEND=noninteractive apt-get purge -y mimic mimic3 >/dev/null 2>&1

if id -u mimic &>/dev/null; then
    userdel -r mimic >/dev/null 2>&1
fi
if getent group mimic &>/dev/null; then
    groupdel mimic >/dev/null 2>&1
fi

rm -rf $(which mimic 2>/dev/null) /usr/local/bin/mimic /usr/bin/mimic /usr/local/include/mimic /usr/local/lib/libmimic* >/dev/null 2>&1

# ===================================================
# 4. 交换空间 (Swap) 纯净重置防冲突
# ===================================================
echo -e "\n$SEP"
echo -e "${CYAN}【交换空间 (Swap) 处理策略】${NC}"
echo -e "1) 清理并重置残留的 Swap 配置 (无痕覆写) - ${GREEN}推荐${NC}"
echo -e "2) 保留当前的 Swap 配置 (跳过清理)"
echo -e "$SEP"

swap_choice="1"
read -t 15 -p "请输入选项 [1-2] (15秒无输入默认清理): " input_swap < /dev/tty || true
if [[ -n "$input_swap" ]]; then
    swap_choice="$input_swap"
fi

case "$swap_choice" in
    2)
        echo -e "${WHITE}-> 已选择：跳过清理，保留当前 Swap 配置。${NC}"
        ;;
    *)
        echo -e "${GREEN}-> 正在无痕清理并重置残留的 Swap 配置...${NC}"
        swapoff -a >/dev/null 2>&1
        sed -i '/swap/d' /etc/fstab
        rm -f /swapfile /var/swap /swap.img >/dev/null 2>&1
        ;;
esac

# ===================================================
# 5. 跨版本安全瘦身 (清理编译链与冗余开发包，保护 Perl/Python 核心)
# ===================================================
echo -e "\n---> 正在执行安全空间瘦身 (清理编译链、头文件及冗余组件)..."

# 仅卸载编译工具链、头文件及文档包（保留 perl/debconf/python3-minimal/binutils，严防破坏内核引导与云网络组件）
DEBIAN_FRONTEND=noninteractive apt-get purge -y \
    gcc-11* gcc-12* gcc-13* gcc-14* g++* cpp-11* cpp-12* cpp-13* cpp-14* \
    llvm-* libllvm* libclang* clang* \
    libicu-dev libstdc++*-dev libc6-dev linux-libc-dev dpkg-dev make build-essential \
    linux-headers-* git git-man xkb-data snapd \
    python3-dev python3-pip python3-venv *-doc manpages* >/dev/null 2>&1

DEBIAN_FRONTEND=noninteractive apt-get autoremove -y --purge >/dev/null 2>&1

# 仅剥离云 VPS 绝对无需的外设驱动 (声音/蓝牙/无线/多媒体)，保留 usb/gpu 以免影响 VNC 控制台
echo -e "---> 正在剥离当前 VPS 无需的声卡/蓝牙/无线驱动模块..."
find /lib/modules/$(uname -r)/kernel/drivers -type d \( -name sound -o -name bluetooth -o -name wireless -o -name media \) -exec rm -rf {} + >/dev/null 2>&1
depmod -a >/dev/null 2>&1

# ===================================================
# 6. 部署自动化防御系统 (智能定时任务管理)
# ===================================================
echo -e "\n---> 正在配置 APT 缓存安全拦截器..."
cat > /etc/apt/apt.conf.d/99-auto-clean-cache << 'EOF'
APT::Keep-Downloaded-Packages "false";
Dpkg::Post-Invoke { 
    "rm -f /var/cache/apt/archives/*.deb /var/cache/apt/archives/partial/*.deb /var/cache/apt/*.bin || true"; 
    "find /var/lib/apt/lists -maxdepth 1 -type f -delete || true";
};
EOF

cat > /usr/local/bin/system-reaper.sh << 'EOF'
#!/bin/bash
DEBIAN_FRONTEND=noninteractive apt-get autoremove -y --purge >/dev/null 2>&1
apt-get clean >/dev/null 2>&1
rm -f /var/cache/apt/*.bin >/dev/null 2>&1
find /var/lib/apt/lists -maxdepth 1 -type f -delete >/dev/null 2>&1
journalctl --vacuum-size=1M >/dev/null 2>&1
find /tmp -type f -atime +2 -delete >/dev/null 2>&1
find /var/tmp -type f -atime +2 -delete >/dev/null 2>&1
EOF
chmod +x /usr/local/bin/system-reaper.sh

echo -e "\n$SEP"
echo -e "${CYAN}【系统清理定时任务管理】${NC}"
echo -e "1) 开启定时双杀 (每天 06:00 和 18:00 自动执行) - ${GREEN}推荐${NC}"
echo -e "2) 开启每日一杀 (每天凌晨 03:00 自动执行)"
echo -e "3) 关闭并移除所有自动清理任务"
echo -e "4) 保持现状 (跳过设置)"
echo -e "$SEP"

cron_choice="4"
read -t 15 -p "请输入选项 [1-4] (15秒无输入默认跳过): " input_choice < /dev/tty || true
if [[ -n "$input_choice" ]]; then
    cron_choice="$input_choice"
fi

rm -f /etc/cron.daily/daily-system-reaper >/dev/null 2>&1

case "$cron_choice" in
    1)
        echo -e "${GREEN}-> 已设置：每天 06:00 和 18:00 后台执行清理。${NC}"
        cat > /etc/cron.d/system-reaper << 'EOF'
0 6,18 * * * root /usr/local/bin/system-reaper.sh >/dev/null 2>&1
EOF
        chmod 644 /etc/cron.d/system-reaper
        systemctl restart cron >/dev/null 2>&1 || systemctl restart crond >/dev/null 2>&1
        ;;
    2)
        echo -e "${GREEN}-> 已设置：每天 03:00 后台执行清理。${NC}"
        cat > /etc/cron.d/system-reaper << 'EOF'
0 3 * * * root /usr/local/bin/system-reaper.sh >/dev/null 2>&1
EOF
        chmod 644 /etc/cron.d/system-reaper
        systemctl restart cron >/dev/null 2>&1 || systemctl restart crond >/dev/null 2>&1
        ;;
    3)
        echo -e "${RED}-> 已移除：所有的自动清理任务已被取消。${NC}"
        rm -f /etc/cron.d/system-reaper
        systemctl restart cron >/dev/null 2>&1 || systemctl restart crond >/dev/null 2>&1
        ;;
    *)
        echo -e "${WHITE}-> 跳过更改，保持当前定时任务状态。${NC}"
        ;;
esac

# ===================================================
# 7. 终极无痕垃圾清理、日志压制与引导安全自检
# ===================================================
echo -e "\n---> 正在执行深层垃圾销毁与内核引导安全校验..."

systemctl disable --now apt-daily.timer apt-daily-upgrade.timer >/dev/null 2>&1

rm -f /boot/*.bak /boot/*.old /boot/initrd.img-*.bak >/dev/null 2>&1

# 安全自检：为所有已安装的内核检查 initrd.img，缺失则自动生成，杜绝重启 Kernel Panic
for kver in $(ls /lib/modules/ 2>/dev/null); do
    if [ -f "/boot/vmlinuz-${kver}" ] && [ ! -f "/boot/initrd.img-${kver}" ]; then
        echo -e "---> 正在为内核 ${kver} 补齐缺失的 initrd.img 引导镜像..."
        update-initramfs -c -k "${kver}" >/dev/null 2>&1 || update-initramfs -u -k "${kver}" >/dev/null 2>&1
    fi
done

if command -v update-grub &> /dev/null; then
    update-grub >/dev/null 2>&1
fi

# 清理文档与多余语言包，保留 copyright 与目录骨架
find /usr/share/doc -depth -type f ! -name copyright -delete >/dev/null 2>&1
find /usr/share/doc -empty -delete >/dev/null 2>&1
rm -rf /usr/share/man/* /usr/share/info/* /usr/share/groff/* /usr/share/lintian/* >/dev/null 2>&1
find /usr/share/locale -mindepth 1 -maxdepth 1 -type d ! -name 'en*' ! -name 'zh*' -exec rm -rf {} + >/dev/null 2>&1

rm -f /var/log/*.gz /var/log/*.[0-9] /var/log/*-???????? >/dev/null 2>&1
rm -rf /root/.cache/* /tmp/* /var/tmp/* >/dev/null 2>&1

# 彻底根治系统日志膨胀
sed -i 's/^#*SystemMaxUse=.*/SystemMaxUse=5M/g' /etc/systemd/journald.conf 2>/dev/null || echo "SystemMaxUse=5M" >> /etc/systemd/journald.conf
systemctl restart systemd-journald >/dev/null 2>&1
journalctl --rotate >/dev/null 2>&1
journalctl --vacuum-time=1s >/dev/null 2>&1
journalctl --vacuum-size=1M >/dev/null 2>&1

apt-get clean >/dev/null 2>&1
apt-get autoclean >/dev/null 2>&1
rm -f /var/cache/apt/archives/*.deb /var/cache/apt/archives/partial/*.deb /var/cache/apt/*.bin >/dev/null 2>&1
find /var/lib/apt/lists -maxdepth 1 -type f -delete >/dev/null 2>&1

# ===================================================
# 8. 网络状态嗅探 (纯净检查模式，零侵入)
# ===================================================
echo -e "\n---> 正在纯净嗅探 IPv6 当前环境连通性..."
if ping6 -c 2 -W 2 2001:4860:4860::8888 >/dev/null 2>&1; then
    echo -e "[√] 当前网络状态：IPv6 正常可用"
else
    echo -e "[!] 当前网络状态：IPv6 不可用"
fi

# ===================================================
# 9. 网络吞吐与 BBR 拥塞控制优化
# ===================================================
echo -e "\n---> 正在配置 TCP 吞吐优化与 BBR..."
cat > /etc/sysctl.d/99-vps-network.conf << 'SYSCTL_EOF'
net.core.default_qdisc = fq
net.ipv4.tcp_congestion_control = bbr
net.core.rmem_max = 16777216
net.core.wmem_max = 16777216
net.ipv4.tcp_rmem = 4096 87380 16777216
net.ipv4.tcp_wmem = 4096 16384 16777216
net.ipv4.tcp_fastopen = 3
net.ipv4.tcp_tw_reuse = 1
SYSCTL_EOF

sysctl --system >/dev/null 2>&1

# ===================================================
# 10. 生成系统与网络信息面板
# ===================================================
echo -e "\n---> 节点基础环境初始化与极限瘦身闭环完成！"
echo -e "正在收集系统信息生成最终面板，请稍候...\n"

os_name=$(grep PRETTY_NAME /etc/os-release | cut -d '"' -f 2)
kernel_version=$(uname -r)
bbr_status=$(sysctl -n net.ipv4.tcp_congestion_control 2>/dev/null)
qdisc_status=$(sysctl -n net.core.default_qdisc 2>/dev/null)
if [[ "$bbr_status" == "bbr" && "$qdisc_status" == "fq" ]]; then
    kernel_info="${kernel_version} [BBR+FQ]"
else
    kernel_info="${kernel_version}"
fi

cpu_cores=$(nproc)
cpu_model=$(grep "model name" /proc/cpuinfo | head -1 | awk -F: '{print $2}' | sed 's/^[ \t]*//')

mem_total=$(free -m | awk '/Mem:/ {printf "%.1f", $2/1024}')
mem_used=$(free -m | awk '/Mem:/ {printf "%.1f", $3/1024}')
swap_total=$(free -m | awk '/Swap:/ {printf "%.1f", $2/1024}')
mem_info="${mem_used} GB / ${mem_total} GB (Swap: ${swap_total} GB)"

disk_info=$(df -h / | awk 'NR==2 {print $3 " / " $2 " (" $5 ")"}')

private_ipv4=$(ip -4 route get 8.8.8.8 2>/dev/null | awk '{print $7}')
if [ -z "$private_ipv4" ]; then private_ipv4=$(hostname -I | awk '{print $1}'); fi

public_ipv4=$(curl -s4 --connect-timeout 3 ip.sb 2>/dev/null)
public_ipv6=$(curl -s6 --connect-timeout 3 ip.sb 2>/dev/null)

if [ -z "$public_ipv6" ]; then
    ipv6_info="无 IPv6"
else
    ipv6_info="$public_ipv6"
fi

asn=$(curl -s --connect-timeout 3 ipinfo.io/org 2>/dev/null)
city=$(curl -s --connect-timeout 3 ipinfo.io/city 2>/dev/null)
country=$(curl -s --connect-timeout 3 ipinfo.io/country 2>/dev/null)
location="${city} / ${country}"

echo -e "$SEP"
echo -e "${CYAN}脚本版本 : ${WHITE}${SCRIPT_VERSION}${NC}"
echo -e "${CYAN}系统环境 : ${WHITE}${os_name}${NC}"
echo -e "${CYAN}当前内核 : ${WHITE}${kernel_info}${NC}"
echo -e "${CYAN}CPU 信息 : ${WHITE}${cpu_cores} Core(s) | ${cpu_model}${NC}"
echo -e "${CYAN}内存状态 : ${WHITE}${mem_info}${NC}"
echo -e "${CYAN}硬盘占用 : ${WHITE}${disk_info}${NC}"
echo -e "$SEP"
echo -e "${CYAN}内网 IPv4: ${RED}${private_ipv4}${NC}"
echo -e "${CYAN}公网 IPv4: ${RED}${public_ipv4}${NC}"
echo -e "${CYAN}公网 IPv6: ${GREEN}${ipv6_info}${NC}"
echo -e "${CYAN}网络 ASN : ${WHITE}${asn}${NC}"
echo -e "${CYAN}地理位置 : ${WHITE}${location}${NC}"
echo -e "$SEP"
