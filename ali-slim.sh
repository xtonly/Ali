#!/bin/bash

# ===================================================
# 极速瘦身与系统优化脚本 (ali-slim.sh)
# 版本：v5.4 极限瘦身 / 双内核容灾 / 深度自愈 / Shoes & DDNS 友好版
# 用法：
#   bash ali-slim.sh        # 交互模式
#   bash ali-slim.sh -y     # 全自动无人值守模式 (保留Swap + 双内核容灾 + 定时双清)
# ===================================================
SCRIPT_VERSION="v5.4 极限瘦身/双内核容灾/深度自愈版"

# 全局颜色变量
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
CYAN='\033[0;36m'
WHITE='\033[1;37m'
PINK='\033[1;35m'
NC='\033[0m'
SEP="${PINK}-------------------------------------------------------------------${NC}"

# 运行参数解析
AUTO_YES=0
for arg in "$@"; do
    case "$arg" in
        -y|--yes)
            AUTO_YES=1
            ;;
        -h|--help)
            echo "用法: $0 [-y|--yes]"
            echo "  -y, --yes   无人值守模式 (保留现有Swap，开启06:00/18:00自动安全清理)"
            exit 0
            ;;
    esac
done

# ===================================================
# 前置环境校验、虚拟化识别、并发锁与日志初始化
# ===================================================
if [[ "${EUID:-$(id -u)}" -ne 0 ]]; then
    echo -e "${RED}[错误] 请使用 root 权限运行本脚本！${NC}"
    exit 1
fi

if ! command -v apt-get >/dev/null 2>&1 || ! command -v dpkg >/dev/null 2>&1; then
    echo -e "${RED}[错误] 本脚本仅适用于 Debian / Ubuntu (APT) 系列系统。${NC}"
    exit 1
fi

# 识别运行环境：容器 (LXC/OpenVZ/Docker) vs 虚拟机 (KVM/Xen/VMware等) vs 物理机
IS_CONTAINER=0
IS_VM=0
if command -v systemd-detect-virt >/dev/null 2>&1; then
    systemd-detect-virt -c >/dev/null 2>&1 && IS_CONTAINER=1
    systemd-detect-virt -v >/dev/null 2>&1 && IS_VM=1
else
    if [[ -f /.dockerenv ]] || grep -qaE 'container=(lxc|docker|podman)' /proc/1/environ 2>/dev/null; then
        IS_CONTAINER=1
    elif grep -qiE 'kvm|qemu|vmware|xen|hyper-v|virtualbox|alibaba|amazon|google' \
        /sys/class/dmi/id/product_name /sys/class/dmi/id/sys_vendor 2>/dev/null; then
        IS_VM=1
    fi
fi

# 单实例文件锁，防止与后台定时清理任务并发冲突
LOCK_FILE="/run/ali-slim.lock"
[[ -d /run ]] || LOCK_FILE="/tmp/ali-slim.lock"
exec 200>"$LOCK_FILE"
if ! flock -n 200 2>/dev/null; then
    echo -e "${RED}[错误] 检测到另一个 ali-slim.sh 实例正在运行，请稍后再试。${NC}"
    exit 1
fi

TEMP_DIR=$(mktemp -d /tmp/ali-slim.XXXXXX)
LOG_FILE="/tmp/ali-slim-$(date +%Y%m%d-%H%M%S).log"
HAS_WARNING=0
APT_OPTS=(-o Dpkg::Options::="--force-confdef" -o Dpkg::Options::="--force-confold")

cleanup_on_exit() {
    rm -rf "$TEMP_DIR" 2>/dev/null || true
    rm -f "$LOCK_FILE" 2>/dev/null || true
    if [[ "$HAS_WARNING" -eq 0 ]]; then
        rm -f "$LOG_FILE" 2>/dev/null || true
    fi
}
trap cleanup_on_exit EXIT

# 记录执行前根分区已用空间 (KB)
DISK_BEFORE_KB=$(df -k / | awk 'NR==2 {print $3}')

# 安全读取交互输入 (兼容无 TTY 及 -y 无人值守)
REPLY_CHOICE=""
read_choice() {
    local prompt="$1"
    local default_val="$2"
    local timeout_sec="${3:-15}"
    local ans=""
    if [[ "$AUTO_YES" -eq 1 ]]; then
        REPLY_CHOICE="$default_val"
        return 0
    fi
    if [[ -r /dev/tty ]]; then
        read -r -t "$timeout_sec" -p "$prompt" ans < /dev/tty || true
    fi
    if [[ -n "$ans" ]]; then
        REPLY_CHOICE="$ans"
    else
        REPLY_CHOICE="$default_val"
    fi
}

# ===================================================
# 0. 前置写入 APT/DPKG 防增肥规则 & 深度自愈 (Perl/Debconf/DictionariesCommon)
# ===================================================
echo -e "\n---> [0/10] 正在写入前置瘦身规则并检查包管理器与核心模块自愈..."
mkdir -p /var/lib/apt/lists/partial /var/lib/apt/lists/auxfiles /etc/apt/apt.conf.d /etc/apt/preferences.d /etc/dpkg/dpkg.cfg.d

# 移除旧版冲突规则；先清旧黑名单防升级期依赖报错，第 4 节瘦身后再写新黑名单
rm -f /etc/apt/apt.conf.d/99-auto-clean-cache /etc/apt/preferences.d/99-block-ghosts

# 先写入 APT 防增肥与压缩索引配置，确保后续 update 直接下载压缩索引且不拉取 Translation-en
cat > /etc/apt/apt.conf.d/99-slim-apt << 'EOF'
APT::Install-Recommends "false";
APT::Install-Suggests "false";
Acquire::Languages "none";
Acquire::GzipIndexes "true";
APT::Keep-Downloaded-Packages "false";
Dpkg::Post-Invoke {
    "rm -f /var/cache/apt/archives/*.deb /var/cache/apt/archives/partial/*.deb /var/cache/apt/*.bin || true";
};
EOF

# 从 dpkg 底层永久禁止解压文档、手册及非中英语言包 (保留 copyright，不破坏包结构)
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

# 清理旧版遗留的未压缩 lists 和 *.bin，使接下来的 update 立刻生效压缩索引
rm -f /var/cache/apt/*.bin 2>/dev/null || true
find /var/lib/apt/lists -maxdepth 1 -type f -delete 2>/dev/null || true

if ! apt-get update -y >>"$LOG_FILE" 2>&1; then
    echo -e "${YELLOW}[警告] apt-get update 出现异常，查看详情：cat ${LOG_FILE}${NC}"
    HAS_WARNING=1
fi

# 自愈 1：Perl / Debconf 核心模块缺失恢复
NEED_CORE_REINSTALL=0
if [[ ! -f /usr/share/perl5/Debconf/Db.pm ]] || [[ ! -f /usr/share/perl5/DebianLinux.pm ]]; then
    NEED_CORE_REINSTALL=1
    echo -e "${YELLOW}    -> 检测到 Perl/Debconf 核心模块缺失，正在执行底层精准恢复...${NC}"

    PERL_VER=$(dpkg-query -W -f='${Version}' perl-base 2>/dev/null | grep -oE '^[0-9]+\.[0-9]+' || true)
    PERL_MOD_PKG=""
    if [[ -n "$PERL_VER" ]] && apt-cache show "perl-modules-${PERL_VER}" >/dev/null 2>&1; then
        PERL_MOD_PKG="perl-modules-${PERL_VER}"
    else
        PERL_MOD_PKG=$(apt-cache search --names-only '^perl-modules-5\.' | awk '{print $1}' | sort -V | tail -n 1)
    fi

    HEAL_DIR="$TEMP_DIR/perl-heal"
    mkdir -p "$HEAL_DIR"
    chmod 755 "$TEMP_DIR" "$HEAL_DIR"
    (
        cd "$HEAL_DIR" || exit 1
        apt-get download debconf linux-base perl-base ${PERL_MOD_PKG:+"$PERL_MOD_PKG"} >>"$LOG_FILE" 2>&1 || true
        for deb in ./*.deb; do
            [[ -f "$deb" ]] && dpkg-deb -x "$deb" /
        done
    )
fi

# 自愈 2：Debian::DictionariesCommon & Text::Iconv 缺失恢复 (疏通 ibritish/iamerican/ispell 卡死 dpkg 队列)
TEMP_ICONV_FILES=()
if { [[ -f /usr/sbin/remove-default-ispell ]] || [[ -f /usr/sbin/update-default-ispell ]] || dpkg-query -W -f='${Status}\n' ibritish iamerican ispell dictionaries-common 2>/dev/null | grep -qE 'half-installed|half-configured|unpacked|triggers-'; } \
   && { [[ ! -f /usr/share/perl5/Debian/DictionariesCommon.pm ]] || ! perl -MText::Iconv -e 1 >/dev/null 2>&1; }; then
    echo -e "${YELLOW}    -> 检测到词典 Perl 依赖缺失 (DictionariesCommon / Text::Iconv)，正在静默自愈...${NC}"
    DICT_HEAL_DIR="$TEMP_DIR/dict-heal"
    mkdir -p "$DICT_HEAL_DIR"
    chmod 755 "$TEMP_DIR" "$DICT_HEAL_DIR"
    (
        cd "$DICT_HEAL_DIR" || exit 1
        apt-get download dictionaries-common libtext-iconv-perl >>"$LOG_FILE" 2>&1 || true
    )
    for deb in "$DICT_HEAL_DIR"/dictionaries-common*.deb; do
        [[ -f "$deb" ]] && dpkg-deb -x "$deb" /
    done
    for deb in "$DICT_HEAL_DIR"/libtext-iconv-perl*.deb; do
        if [[ -f "$deb" ]]; then
            if ! dpkg-query -W -f='${Status}' libtext-iconv-perl 2>/dev/null | grep -q "install ok installed"; then
                mapfile -t TEMP_ICONV_FILES < <(dpkg-deb --contents "$deb" | awk '$1 ~ /^-/ {sub(/^\.\//, "/", $NF); print $NF}')
            fi
            dpkg-deb -x "$deb" /
        fi
    done
fi

# 修复 dpkg 状态 (dpkg 使用 --force-* 而非 apt 的 -o 参数)
DEBIAN_FRONTEND=noninteractive dpkg --configure -a --force-confdef --force-confold >>"$LOG_FILE" 2>&1 || true
DEBIAN_FRONTEND=noninteractive apt-get --fix-broken install -y "${APT_OPTS[@]}" >>"$LOG_FILE" 2>&1 || true

# ===================================================
# 1. 专项拦截与剿灭：面板流氓组件 (Mimic) 清理
# ===================================================
echo -e "\n---> [1/10] 正在查杀自动拉取的 Mimic 组件及其残留服务/账户..."

for svc in mimic mimic3; do
    if systemctl list-unit-files "${svc}.service" >/dev/null 2>&1; then
        systemctl disable --now "${svc}.service" >>"$LOG_FILE" 2>&1 || true
    fi
done

if command -v docker >/dev/null 2>&1; then
    docker rm -f mimic mimic3 >>"$LOG_FILE" 2>&1 || true
    docker rmi mycroftai/mimic3 mycroftai/mimic >>"$LOG_FILE" 2>&1 || true
fi

for pip_cmd in pip pip3; do
    if command -v "$pip_cmd" >/dev/null 2>&1; then
        "$pip_cmd" uninstall -y --break-system-packages mimic mycroft-mimic3-tts >>"$LOG_FILE" 2>&1 \
            || "$pip_cmd" uninstall -y mimic mycroft-mimic3-tts >>"$LOG_FILE" 2>&1 || true
    fi
done

mapfile -t mimic_pkgs < <(dpkg-query -W -f='${Status}\t${Package}\n' 'mimic*' 'mycroft*' 2>/dev/null \
    | awk '$1=="install" && $2=="ok" && $3=="installed" {print $4}')
if [[ "${#mimic_pkgs[@]}" -gt 0 ]]; then
    DEBIAN_FRONTEND=noninteractive apt-get purge -y "${APT_OPTS[@]}" "${mimic_pkgs[@]}" >>"$LOG_FILE" 2>&1 || true
fi

if id -u mimic >/dev/null 2>&1; then
    pkill -9 -u mimic >>"$LOG_FILE" 2>&1 || true
    userdel -r mimic >>"$LOG_FILE" 2>&1 || true
fi
if getent group mimic >/dev/null 2>&1; then
    groupdel mimic >>"$LOG_FILE" 2>&1 || true
fi

mimic_bin=$(command -v mimic 2>/dev/null || true)
[[ -n "$mimic_bin" ]] && rm -rf "$mimic_bin" 2>/dev/null || true
rm -rf /usr/local/bin/mimic /usr/bin/mimic /usr/local/include/mimic /usr/local/lib/libmimic* 2>/dev/null || true

# ===================================================
# 2. 交换空间 (Swap) 处理策略 (默认保留现有配置)
# ===================================================
if [[ "$IS_CONTAINER" -eq 0 ]]; then
    echo -e "\n$SEP"
    echo -e "${CYAN}【交换空间 (Swap) 处理策略】${NC}"
    echo -e "1) 保留当前的 Swap 配置 (跳过清理，保护已设定的 Swap) - ${GREEN}推荐/默认${NC}"
    echo -e "2) 清理并重置残留的 Swap 配置 (无痕覆写)"
    echo -e "$SEP"

    read_choice "请输入选项 [1-2] (15秒无输入默认保留): " "1" 15
    case "$REPLY_CHOICE" in
        2)
            echo -e "${YELLOW}-> 正在精准清理并重置 Swap 配置...${NC}"
            mapfile -t active_swap_files < <(swapon --show=NAME --noheadings 2>/dev/null || true)
            swapoff -a >>"$LOG_FILE" 2>&1 || true

            if [[ -f /etc/fstab ]]; then
                awk '($1 ~ /^[[:space:]]*#/ || NF < 3 || $3 != "swap")' /etc/fstab > "$TEMP_DIR/fstab.new"
                if [[ -s "$TEMP_DIR/fstab.new" ]]; then
                    mv "$TEMP_DIR/fstab.new" /etc/fstab
                    chmod 644 /etc/fstab
                fi
            fi

            for sf in "${active_swap_files[@]}"; do
                [[ -f "$sf" ]] && rm -f "$sf" 2>/dev/null || true
            done
            rm -f /swapfile /var/swap /swap.img 2>/dev/null || true
            ;;
        *)
            echo -e "${GREEN}-> 已选择：保留当前 Swap 配置，不做任何改动。${NC}"
            ;;
    esac
else
    echo -e "\n---> [2/10] 检测到容器环境，自动跳过 Swap 配置操作。"
fi

# ===================================================
# 3. 跨版本极致精准瘦身 & 双内核容灾清理 (先瘦身后升级，省流量提速)
# ===================================================
echo -e "\n---> [3/10] 正在执行深度精准瘦身 (清理冗余包/云虚拟机无用微码，保护核心与双内核)..."

PURGE_PATTERN='gcc-[0-9]+|g\+\+(-[0-9]+)?|cpp-[0-9]+|llvm(-[0-9]+)?.*|libllvm.*|clang(-[0-9]+)?.*|libclang.*|libicu-dev|libstdc\+\+.*-dev|libc6-dev|linux-libc-dev|dpkg-dev|make|build-essential|linux-headers-.*|git|git-man|xkb-data|snapd|python3-dev|python3-pip|python3-venv|manpages.*|.*-doc|dnsutils|bind9-dnsutils|bind9-host|bind9-libs|shared-mime-info|util-linux-locales|ncurses-term|man-db|groff-base|info|install-info|rsyslog|bash-completion|command-not-found|unattended-upgrades|apt-listchanges|reportbug|popularity-contest|dictionaries-common|wamerican|iamerican|ibritish|ienglish-common|ispell|emacsen-common|iso-codes|fonts-.*|firmware-iwlwifi|firmware-amd-graphics|firmware-nvidia.*|firmware-misc-nonfree|firmware-realtek|firmware-atheros'

# 确认运行在云虚拟机 (KVM/Xen/VMware等) 时，追加清理虚拟机里毫无用处的物理 CPU 微码 (立省 22MB+ 并缩小 initrd)
if [[ "$IS_VM" -eq 1 ]]; then
    PURGE_PATTERN="${PURGE_PATTERN}|intel-microcode|amd64-microcode|iucode-tool"
fi
PURGE_REGEX="^(${PURGE_PATTERN})$"

mapfile -t pkgs_to_purge < <(
    dpkg-query -W -f='${Status}\t${Package}\n' 2>/dev/null \
    | awk '$1=="install" && $2=="ok" && $3=="installed" {print $4}' \
    | grep -E "$PURGE_REGEX" \
    | grep -Ev '^(gcc-[0-9]+-base|openssh|ssh|systemd|udev|dbus|ca-certificates|curl|wget|sudo|cron|iproute2|netplan|ifupdown|network|cloud-init|qemu-guest-agent|grub|initramfs|linux-image|linux-modules|linux-base|perl|debconf|libc6$|libstdc\+\+6|libgcc|ncurses-base|locales$|shoes)' \
    || true
)

if [[ "${#pkgs_to_purge[@]}" -gt 0 ]]; then
    echo -e "    -> 命中 ${#pkgs_to_purge[@]} 个冗余软件包 (${pkgs_to_purge[*]})，正在清理..."
    DEBIAN_FRONTEND=noninteractive apt-get purge -y "${APT_OPTS[@]}" "${pkgs_to_purge[@]}" >>"$LOG_FILE" 2>&1 || true
else
    echo -e "    -> 系统已极度精简，无需卸载额外冗余软件包。"
fi

# 若卸载了 rsyslog，顺手清理它留下的双份冗余日志文件
if ! dpkg-query -W -f='${Status}' rsyslog 2>/dev/null | grep -q "install ok installed"; then
    rm -f /var/log/syslog* /var/log/messages* /var/log/kern.log* /var/log/daemon.log* /var/log/user.log* /var/log/debug* 2>/dev/null || true
fi

# 双内核容灾清理：始终保留 [当前运行内核 + 最新 2 个已安装内核]，保障 VNC 随时可切旧内核救砖
if [[ "$IS_CONTAINER" -eq 0 ]]; then
    CURRENT_KERNEL=$(uname -r)
    mapfile -t installed_kvers < <(
        dpkg-query -W -f='${Status}\t${Package}\n' 'linux-image-*' 2>/dev/null \
        | awk '$1=="install" && $2=="ok" && $3=="installed" {print $4}' \
        | grep -E '^linux-image-(unsigned-)?[0-9]' \
        | sed -E 's/^linux-image-(unsigned-)?//' \
        | sort -Vu || true
    )

    if [[ "${#installed_kvers[@]}" -gt 2 ]]; then
        latest_two=$(printf '%s\n' "${installed_kvers[@]}" | tail -n 2)
        keep_kvers=$(printf '%s\n%s\n' "$CURRENT_KERNEL" "$latest_two" | grep -v '^$' | sort -Vu)

        old_kernel_pkgs=()
        for kv in "${installed_kvers[@]}"; do
            if ! printf '%s\n' "$keep_kvers" | grep -qxF "$kv"; then
                for cand in \
                    "linux-image-${kv}" \
                    "linux-image-unsigned-${kv}" \
                    "linux-modules-${kv}" \
                    "linux-modules-extra-${kv}" \
                    "linux-headers-${kv}"; do
                    if dpkg-query -W -f='${Status}' "$cand" 2>/dev/null | grep -q "install ok installed"; then
                        old_kernel_pkgs+=("$cand")
                    fi
                done
            fi
        done

        if [[ "${#old_kernel_pkgs[@]}" -gt 0 ]]; then
            echo -e "    -> 检测到超过 2 个历史内核，正在清理极旧内核 (严格保留当前内核与最新双内核)..."
            DEBIAN_FRONTEND=noninteractive apt-get purge -y "${APT_OPTS[@]}" "${old_kernel_pkgs[@]}" >>"$LOG_FILE" 2>&1 || true
        fi
    else
        echo -e "    -> 当前已安装内核数为 ${#installed_kvers[@]} 个 (≤2)，全部保留作为 VNC 容灾兜底。"
    fi
fi

DEBIAN_FRONTEND=noninteractive apt-get autoremove -y --purge "${APT_OPTS[@]}" >>"$LOG_FILE" 2>&1 || true

# 词典组件全部清理完毕后，无痕移除刚才仅用于自愈的临时 Text::Iconv 文件
if [[ "${#TEMP_ICONV_FILES[@]}" -gt 0 ]]; then
    for f in "${TEMP_ICONV_FILES[@]}"; do
        [[ -f "$f" ]] && rm -f "$f" 2>/dev/null || true
    done
fi

# 剥离当前运行内核无需的声卡/蓝牙/无线/多媒体驱动 (严格保留 gpu/drm/usb/hid/virtio/存储驱动，保障 VNC 正常)
if [[ "$IS_CONTAINER" -eq 0 ]] && [[ -d "/lib/modules/$(uname -r)/kernel/drivers" ]]; then
    echo -e "    -> 正在剥离当前内核无需的声卡/蓝牙/无线/多媒体驱动模块..."
    find "/lib/modules/$(uname -r)/kernel/drivers" -type d \
        \( -name sound -o -name bluetooth -o -name wireless -o -name media \) \
        -exec rm -rf {} + 2>/dev/null || true
    depmod -a >>"$LOG_FILE" 2>&1 || true
fi

# ===================================================
# 4. 更新精简后的核心系统、补齐依赖并锁定 APT 黑名单
# ===================================================
echo -e "\n---> [4/10] 正在更新精简后的系统组件、确保核心依赖并锁定黑名单..."
if [[ "$NEED_CORE_REINSTALL" -eq 1 ]]; then
    DEBIAN_FRONTEND=noninteractive apt-get install --reinstall -y "${APT_OPTS[@]}" debconf perl-base linux-base >>"$LOG_FILE" 2>&1 || true
fi

DEBIAN_FRONTEND=noninteractive apt-get upgrade -y "${APT_OPTS[@]}" >>"$LOG_FILE" 2>&1 || {
    echo -e "${YELLOW}[警告] 系统升级过程中存在部分异常，查看详情：cat ${LOG_FILE}${NC}"
    HAS_WARNING=1
}

DEBIAN_FRONTEND=noninteractive apt-get install -y "${APT_OPTS[@]}" curl ca-certificates iproute2 cron >>"$LOG_FILE" 2>&1 || true
systemctl enable --now cron >>"$LOG_FILE" 2>&1 || systemctl enable --now crond >>"$LOG_FILE" 2>&1 || true

# 瘦身与升级完成后再写入 APT 黑名单，防止以后被意外拉回重型编译链/微码/流氓组件
VM_BLOCK_PKGS=""
[[ "$IS_VM" -eq 1 ]] && VM_BLOCK_PKGS="intel-microcode amd64-microcode iucode-tool"
cat > /etc/apt/preferences.d/99-block-ghosts << EOF
Package: gcc gcc-9 gcc-10 gcc-11 gcc-12 gcc-13 gcc-14 gcc-15 g++ g++-9 g++-10 g++-11 g++-12 g++-13 g++-14 g++-15 cpp-9 cpp-10 cpp-11 cpp-12 cpp-13 cpp-14 cpp-15 llvm* libllvm* clang* libclang* mimic* mycroft* util-linux-locales ${VM_BLOCK_PKGS}
Pin: release *
Pin-Priority: -1
EOF

# ===================================================
# 5. 部署自动化防御系统 (安全定时清理任务管理)
# ===================================================
echo -e "\n---> [5/10] 正在生成安全后台清理脚本 (/usr/local/bin/system-reaper.sh)..."

cat > /usr/local/bin/system-reaper.sh << 'EOF'
#!/bin/bash
LOCK="/run/system-reaper.lock"
[ -d /run ] || LOCK="/tmp/system-reaper.lock"
exec 201>"$LOCK"
flock -n 201 2>/dev/null || exit 0

apt-get clean >/dev/null 2>&1
rm -f /var/cache/apt/archives/*.deb /var/cache/apt/archives/partial/*.deb /var/cache/apt/*.bin >/dev/null 2>&1
find /var/lib/apt/lists -maxdepth 1 -type f -delete >/dev/null 2>&1

journalctl --vacuum-size=5M >/dev/null 2>&1

if [ -f /var/log/btmp ] && [ "$(stat -c%s /var/log/btmp 2>/dev/null || echo 0)" -gt 10485760 ]; then
    truncate -s 0 /var/log/btmp >/dev/null 2>&1
fi

find /tmp /var/tmp -mindepth 1 \
    -path '/tmp/systemd-private-*' -prune -o \
    -path '/var/tmp/systemd-private-*' -prune -o \
    -type f -mtime +2 -delete >/dev/null 2>&1
EOF
chmod +x /usr/local/bin/system-reaper.sh

echo -e "\n$SEP"
echo -e "${CYAN}【系统清理定时任务管理 (独立配置，不影响 DDNS 等其他 Cron)】${NC}"
echo -e "1) 开启定时双清 (每天 06:00 和 18:00 自动执行) - ${GREEN}推荐${NC}"
echo -e "2) 开启每日一清 (每天凌晨 03:00 自动执行)"
echo -e "3) 关闭并移除自动清理任务"
echo -e "4) 保持现状 (跳过设置)"
echo -e "$SEP"

default_cron="4"
[[ "$AUTO_YES" -eq 1 ]] && default_cron="1"
read_choice "请输入选项 [1-4] (15秒无输入默认跳过): " "$default_cron" 15

rm -f /etc/cron.daily/daily-system-reaper 2>/dev/null || true

case "$REPLY_CHOICE" in
    1)
        echo -e "${GREEN}-> 已设置：每天 06:00 和 18:00 后台执行安全清理。${NC}"
        cat > /etc/cron.d/system-reaper << 'EOF'
0 6,18 * * * root /usr/local/bin/system-reaper.sh >/dev/null 2>&1
EOF
        chmod 644 /etc/cron.d/system-reaper
        systemctl restart cron >>"$LOG_FILE" 2>&1 || systemctl restart crond >>"$LOG_FILE" 2>&1 || true
        ;;
    2)
        echo -e "${GREEN}-> 已设置：每天 03:00 后台执行安全清理。${NC}"
        cat > /etc/cron.d/system-reaper << 'EOF'
0 3 * * * root /usr/local/bin/system-reaper.sh >/dev/null 2>&1
EOF
        chmod 644 /etc/cron.d/system-reaper
        systemctl restart cron >>"$LOG_FILE" 2>&1 || systemctl restart crond >>"$LOG_FILE" 2>&1 || true
        ;;
    3)
        echo -e "${RED}-> 已移除：所有的自动清理任务已被取消。${NC}"
        rm -f /etc/cron.d/system-reaper
        systemctl restart cron >>"$LOG_FILE" 2>&1 || systemctl restart crond >>"$LOG_FILE" 2>&1 || true
        ;;
    *)
        echo -e "${WHITE}-> 跳过更改，保持当前定时任务状态。${NC}"
        ;;
esac

# ===================================================
# 6. 深层垃圾清理、日志压制与多内核引导安全自检
# ===================================================
echo -e "\n---> [6/10] 正在执行深度垃圾清理、日志限额与多内核引导安全校验..."

systemctl disable --now apt-daily.timer apt-daily-upgrade.timer >>"$LOG_FILE" 2>&1 || true

RETAINED_KERNELS=()
if [[ "$IS_CONTAINER" -eq 0 ]]; then
    rm -f /boot/*.bak /boot/*.old /boot/initrd.img-*.bak 2>/dev/null || true

    for vmlinuz in /boot/vmlinuz-*; do
        [[ -f "$vmlinuz" ]] || continue
        kver="${vmlinuz#/boot/vmlinuz-}"
        RETAINED_KERNELS+=("$kver")
        if [[ ! -f "/boot/initrd.img-${kver}" ]]; then
            echo -e "    -> 正在为内核 ${kver} 补齐缺失的 initrd.img 引导镜像..."
            if ! update-initramfs -c -k "${kver}" >>"$LOG_FILE" 2>&1 && ! update-initramfs -u -k "${kver}" >>"$LOG_FILE" 2>&1; then
                echo -e "${RED}[严重警告] 为内核 ${kver} 生成 initrd.img 失败！重启前请务必手动检查！${NC}"
                HAS_WARNING=1
            fi
        fi
    done

    if command -v update-grub >/dev/null 2>&1; then
        update-grub >>"$LOG_FILE" 2>&1 || true
    fi
fi

find /usr/share/doc -depth -type f ! -name copyright -delete 2>/dev/null || true
find /usr/share/doc -empty -delete 2>/dev/null || true
rm -rf /usr/share/man/* /usr/share/info/* /usr/share/groff/* /usr/share/lintian/* \
       /var/cache/man/* /var/cache/debconf/*-old 2>/dev/null || true
find /usr/share/locale -mindepth 1 -maxdepth 1 -type d ! -name 'en*' ! -name 'zh*' -exec rm -rf {} + 2>/dev/null || true

find /var/log -maxdepth 2 -type f \( -name '*.gz' -o -name '*.[0-9]' -o -name '*-????????' \) -delete 2>/dev/null || true
if [[ -f /var/log/btmp ]] && [[ "$(stat -c%s /var/log/btmp 2>/dev/null || echo 0)" -gt 1048576 ]]; then
    truncate -s 0 /var/log/btmp 2>/dev/null || true
fi

rm -rf /root/.cache/* 2>/dev/null || true
find /tmp /var/tmp -mindepth 1 \
    -path "$TEMP_DIR" -prune -o \
    -path "$LOG_FILE" -prune -o \
    -path '/tmp/systemd-private-*' -prune -o \
    -path '/var/tmp/systemd-private-*' -prune -o \
    -type f -mtime +1 -delete 2>/dev/null || true

mkdir -p /etc/systemd/journald.conf.d/
cat > /etc/systemd/journald.conf.d/99-limit.conf << 'EOF'
[Journal]
SystemMaxUse=10M
RuntimeMaxUse=10M
MaxFileSec=1week
EOF
systemctl restart systemd-journald >>"$LOG_FILE" 2>&1 || true
journalctl --rotate >>"$LOG_FILE" 2>&1 || true
journalctl --vacuum-time=1s >>"$LOG_FILE" 2>&1 || true
journalctl --vacuum-size=2M >>"$LOG_FILE" 2>&1 || true

apt-get clean >>"$LOG_FILE" 2>&1 || true
apt-get autoclean >>"$LOG_FILE" 2>&1 || true
rm -f /var/cache/apt/archives/*.deb /var/cache/apt/archives/partial/*.deb /var/cache/apt/*.bin 2>/dev/null || true
find /var/lib/apt/lists -maxdepth 1 -type f -delete 2>/dev/null || true

# ===================================================
# 7. 网络状态嗅探 (纯净只读，适配国内外多节点及禁 ICMP 机房)
# ===================================================
echo -e "\n---> [7/10] 正在纯净嗅探 IPv6 当前环境连通性..."
IPV6_OK=0
if ip -6 addr show scope global 2>/dev/null | grep -q 'inet6'; then
    for target in 2400:3200::1 2606:4700:4700::1111 2001:4860:4860::8888; do
        if ping -6 -c 1 -W 2 "$target" >/dev/null 2>&1 || ping6 -c 1 -W 2 "$target" >/dev/null 2>&1; then
            IPV6_OK=1
            break
        fi
    done
    if [[ "$IPV6_OK" -eq 0 ]] && curl -6 -fsS --connect-timeout 2 --max-time 3 https://api6.ipify.org >/dev/null 2>&1; then
        IPV6_OK=1
    fi
fi

if [[ "$IPV6_OK" -eq 1 ]]; then
    echo -e "    ${GREEN}[√] 当前网络状态：IPv6 正常可用${NC}"
else
    echo -e "    ${YELLOW}[!] 当前网络状态：IPv6 不可用或未分配公网 IPv6${NC}"
fi

# ===================================================
# 8. Shoes 转发友好型 BBR、内存自适应 Sysctl 与文件句柄调优
# ===================================================
echo -e "\n---> [8/10] 正在配置高并发文件句柄与自适应 TCP/UDP 转发参数..."

mkdir -p /etc/security/limits.d/ /etc/systemd/system.conf.d/
cat > /etc/security/limits.d/99-vps-nofile.conf << 'EOF'
* soft nofile 65535
* hard nofile 65535
root soft nofile 65535
root hard nofile 65535
EOF

cat > /etc/systemd/system.conf.d/99-vps-limits.conf << 'EOF'
[Manager]
DefaultLimitNOFILE=65535
EOF
systemctl daemon-reload >>"$LOG_FILE" 2>&1 || true

MEM_TOTAL_MB=$(free -m | awk '/Mem:/ {print $2}')
if [[ "${MEM_TOTAL_MB:-512}" -le 600 ]]; then
    BUF_MAX=8388608     # 8 MB
    SOMAXCONN=4096
    BACKLOG=4096
    BUF_TIER="8MB (轻量防OOM档)"
elif [[ "${MEM_TOTAL_MB:-1024}" -le 2048 ]]; then
    BUF_MAX=16777216    # 16 MB
    SOMAXCONN=8192
    BACKLOG=8192
    BUF_TIER="16MB (均衡转发档)"
else
    BUF_MAX=33554432    # 32 MB
    SOMAXCONN=16384
    BACKLOG=16384
    BUF_TIER="32MB (高吞吐转发档)"
fi

if [[ "$IS_CONTAINER" -eq 0 ]]; then
    modprobe tcp_bbr >>"$LOG_FILE" 2>&1 || true

    if [[ -f /etc/sysctl.conf ]]; then
        sed -i -E 's/^([[:space:]]*)(net\.core\.default_qdisc|net\.ipv4\.tcp_congestion_control)/#\1\2/' /etc/sysctl.conf 2>/dev/null || true
    fi

    BBR_LINES=""
    if grep -qw bbr /proc/sys/net/ipv4/tcp_available_congestion_control 2>/dev/null; then
        BBR_LINES=$(cat << 'BBR_EOF'
net.core.default_qdisc = fq
net.ipv4.tcp_congestion_control = bbr
BBR_EOF
)
    else
        echo -e "${YELLOW}[提示] 当前内核暂不支持 BBR，将仅应用 TCP/UDP 转发缓冲优化。${NC}"
    fi

    cat > /etc/sysctl.d/99-vps-network.conf << SYSCTL_EOF
# === BBR 与队列调度 ===
${BBR_LINES}

# === 内存自适应 TCP/UDP 缓冲区 (${BUF_TIER}，适配 Shoes TCP/QUIC/UDP 转发) ===
net.core.rmem_default = 262144
net.core.wmem_default = 262144
net.core.rmem_max = ${BUF_MAX}
net.core.wmem_max = ${BUF_MAX}
net.ipv4.tcp_rmem = 4096 87380 ${BUF_MAX}
net.ipv4.tcp_wmem = 4096 65536 ${BUF_MAX}
net.ipv4.udp_rmem_min = 8192
net.ipv4.udp_wmem_min = 8192

# === 代理转发与长连接低延迟优化 ===
net.ipv4.tcp_fastopen = 3
net.ipv4.tcp_tw_reuse = 1
net.ipv4.tcp_slow_start_after_idle = 0
net.ipv4.tcp_mtu_probing = 1
net.ipv4.tcp_notsent_lowat = 16384
net.ipv4.tcp_fin_timeout = 15
net.ipv4.tcp_keepalive_time = 600
net.ipv4.tcp_keepalive_intvl = 30
net.ipv4.tcp_keepalive_probes = 5
net.ipv4.ip_local_port_range = 1024 65535

# === 高并发连接队列 ===
net.core.somaxconn = ${SOMAXCONN}
net.core.netdev_max_backlog = ${BACKLOG}
net.ipv4.tcp_max_syn_backlog = ${BACKLOG}
SYSCTL_EOF

    sysctl --system >>"$LOG_FILE" 2>&1 || true
    sysctl -p /etc/sysctl.d/99-vps-network.conf >>"$LOG_FILE" 2>&1 || true
else
    echo -e "    -> 检测到容器环境，已跳过内核级 sysctl 写入。"
fi

# ===================================================
# 9. 生成系统与网络信息面板
# ===================================================
echo -e "\n---> [9/10] 正在收集系统与网络状态..."
echo -e "---> [10/10] 节点初始化与极致瘦身闭环完成！\n"

os_name=$(awk -F= '/^PRETTY_NAME=/{gsub(/"/,"",$2); print $2; exit}' /etc/os-release 2>/dev/null || echo "Unknown")
kernel_version=$(uname -r)
bbr_status=$(sysctl -n net.ipv4.tcp_congestion_control 2>/dev/null || true)
qdisc_status=$(sysctl -n net.core.default_qdisc 2>/dev/null || true)
if [[ "$bbr_status" == "bbr" && "$qdisc_status" == "fq" ]]; then
    kernel_info="${kernel_version} [BBR+FQ | ${BUF_TIER}]"
elif [[ -n "$bbr_status" ]]; then
    kernel_info="${kernel_version} [${bbr_status}+${qdisc_status}]"
else
    kernel_info="${kernel_version}"
fi

cpu_cores=$(nproc 2>/dev/null || echo "?")
cpu_model=$(lscpu 2>/dev/null | awk -F: '/Model name/ {gsub(/^[ \t]+/, "", $2); print $2; exit}' || true)
if [[ -z "$cpu_model" ]]; then
    cpu_model=$(awk -F: '/model name|Hardware/ {gsub(/^[ \t]+/, "", $2); print $2; exit}' /proc/cpuinfo 2>/dev/null || echo "Unknown CPU")
fi

mem_total=$(free -m | awk '/Mem:/ {printf "%.1f", $2/1024}')
mem_used=$(free -m | awk '/Mem:/ {printf "%.1f", $3/1024}')
swap_total=$(free -m | awk '/Swap:/ {printf "%.1f", $2/1024}')
mem_info="${mem_used} GB / ${mem_total} GB (Swap: ${swap_total} GB)"

disk_info=$(df -h / | awk 'NR==2 {print $3 " / " $2 " (" $5 ")"}')

DISK_AFTER_KB=$(df -k / | awk 'NR==2 {print $3}')
FREED_KB=$((DISK_BEFORE_KB - DISK_AFTER_KB))
if [[ "$FREED_KB" -ge 1048576 ]]; then
    freed_info=$(awk -v kb="$FREED_KB" 'BEGIN {printf "%.2f GB", kb/1048576}')
elif [[ "$FREED_KB" -ge 1024 ]]; then
    freed_info=$(awk -v kb="$FREED_KB" 'BEGIN {printf "%.1f MB", kb/1024}')
elif [[ "$FREED_KB" -gt 0 ]]; then
    freed_info="${FREED_KB} KB"
else
    freed_info="0 MB (系统已极简)"
fi

private_ipv4=$(ip -4 route get 8.8.8.8 2>/dev/null | awk '{for(i=1;i<=NF;i++) if($i=="src") {print $(i+1); exit}}' || true)
[[ -z "$private_ipv4" ]] && private_ipv4=$(hostname -I 2>/dev/null | awk '{print $1}')

fetch_pub_ip() {
    local family="$1"
    local urls=()
    if [[ "$family" == "4" ]]; then
        urls=("https://api-ipv4.ip.sb/ip" "https://api4.ipify.org" "https://ipv4.icanhazip.com")
    else
        urls=("https://api-ipv6.ip.sb/ip" "https://api6.ipify.org" "https://ipv6.icanhazip.com")
    fi
    local ip=""
    for u in "${urls[@]}"; do
        ip=$(curl "-fsS${family}" --connect-timeout 2 --max-time 4 "$u" 2>/dev/null | tr -d '[:space:]' || true)
        if [[ -n "$ip" ]]; then
            echo "$ip"
            return 0
        fi
    done
    return 1
}

public_ipv4=$(fetch_pub_ip 4 || echo "无公网 IPv4")
public_ipv6=$(fetch_pub_ip 6 || echo "无 IPv6")

json_field() {
    printf '%s' "$1" | grep -oE "\"$2\"[[:space:]]*:[[:space:]]*\"[^\"]*\"" | head -n1 | sed -E "s/.*\"$2\"[[:space:]]*:[[:space:]]*\"([^\"]*)\"/\1/"
}
ipinfo_json=$(curl -fsS --connect-timeout 3 --max-time 5 https://ipinfo.io/json 2>/dev/null || true)
asn=$(json_field "$ipinfo_json" "org")
city=$(json_field "$ipinfo_json" "city")
country=$(json_field "$ipinfo_json" "country")
[[ -z "$asn" ]] && asn="未知"
if [[ -n "$city" || -n "$country" ]]; then
    location="${city:-未知} / ${country:-未知}"
else
    location="未知"
fi

if [[ "${#RETAINED_KERNELS[@]}" -gt 0 ]]; then
    retained_k_str="${#RETAINED_KERNELS[@]} 个 ($(IFS=', '; echo "${RETAINED_KERNELS[*]}"))"
elif [[ "$IS_CONTAINER" -eq 1 ]]; then
    retained_k_str="容器共享宿主机内核"
else
    retained_k_str="${kernel_version}"
fi

echo -e "$SEP"
echo -e "${CYAN}脚本版本 : ${WHITE}${SCRIPT_VERSION}${NC}"
echo -e "${CYAN}系统环境 : ${WHITE}${os_name}${NC}"
echo -e "${CYAN}当前内核 : ${WHITE}${kernel_info}${NC}"
echo -e "${CYAN}保留内核 : ${GREEN}${retained_k_str}${NC}"
echo -e "${CYAN}CPU 信息 : ${WHITE}${cpu_cores} Core(s) | ${cpu_model}${NC}"
echo -e "${CYAN}内存状态 : ${WHITE}${mem_info}${NC}"
echo -e "${CYAN}硬盘占用 : ${WHITE}${disk_info} ${GREEN}[本次释放: ${freed_info}]${NC}"
echo -e "${CYAN}句柄上限 : ${WHITE}65535 (Shoes/高并发就绪)${NC}"
echo -e "$SEP"
echo -e "${CYAN}内网 IPv4: ${RED}${private_ipv4:-未知}${NC}"
echo -e "${CYAN}公网 IPv4: ${RED}${public_ipv4}${NC}"
echo -e "${CYAN}公网 IPv6: ${GREEN}${public_ipv6}${NC}"
echo -e "${CYAN}网络 ASN : ${WHITE}${asn}${NC}"
echo -e "${CYAN}地理位置 : ${WHITE}${location}${NC}"
echo -e "$SEP"

if [[ "$HAS_WARNING" -eq 1 ]]; then
    echo -e "${YELLOW}[提示] 本次执行存在部分警告，查看日志请运行：cat ${LOG_FILE}${NC}"
fi
