#!/bin/bash

# --- Color Definitions ---
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[0;33m'
BLUE='\033[0;34m'
PURPLE='\033[0;35m'
CYAN='\033[0;36m'
NC='\033[0m' # No Color

# --- Automatic Privilege Escalation ---
if [ "$(id -u)" != "0" ]; then
    echo -e "${YELLOW}检测到非 root 用户，尝试提权执行...${NC}"
    sudo "$0" "$@"
    exit $?
fi

export PATH=/usr/local/bin:$PATH

# --- OS Detection ---
detect_os() {
    if [ -f /etc/os-release ]; then
        . /etc/os-release
        OS=$ID
        OS_VERSION=$VERSION_ID
    elif type lsb_release >/dev/null 2>&1; then
        OS=$(lsb_release -si | tr '[:upper:]' '[:lower:]')
        OS_VERSION=$(lsb_release -sr)
    elif [ -f /etc/lsb-release ]; then
        . /etc/lsb-release
        OS=$DISTRIB_ID
        OS_VERSION=$DISTRIB_RELEASE
    elif [ -f /etc/debian_version ]; then
        OS="debian"
        OS_VERSION=$(cat /etc/debian_version)
    elif [ -f /etc/redhat-release ]; then
        OS="centos"
        OS_VERSION=$(cat /etc/redhat-release | sed 's/.*release \([0-9\.]*\).*/\1/')
    else
        OS="unknown"
    fi
    OS=$(echo "$OS" | tr '[:upper:]' '[:lower:]')
}

# --- Install Dependencies ---
install_deps() {
    echo -e "${CYAN}========== 开始检查并安装依赖 ==========${NC}"
    local deps=("curl" "wget" "fio" "sysbench" "jq" "virt-what")
    local missing_deps=()

    for dep in "${deps[@]}"; do
        if ! command -v "$dep" >/dev/null 2>&1; then
            missing_deps+=("$dep")
        fi
    done

    if [ ${#missing_deps[@]} -eq 0 ]; then
        echo -e "${GREEN}基础依赖已全部安装。${NC}"
    else
        echo -e "${YELLOW}缺少以下依赖：${missing_deps[*]}，正在自动安装...${NC}"
        if [[ "$OS" == *"ubuntu"* ]] || [[ "$OS" == *"debian"* ]]; then
            apt-get update -q
            apt-get install -y -q "${missing_deps[@]}"
        elif [[ "$OS" == *"centos"* ]] || [[ "$OS" == *"rhel"* ]] || [[ "$OS" == *"fedora"* ]] || [[ "$OS" == *"rocky"* ]] || [[ "$OS" == *"almalinux"* ]]; then
            if ! command -v epel-release >/dev/null 2>&1; then
                yum install -y epel-release
            fi
            yum install -y -q "${missing_deps[@]}"
        elif [[ "$OS" == *"alpine"* ]]; then
            apk add --no-cache "${missing_deps[@]}"
        else
            echo -e "${RED}不支持的操作系统: $OS，请手动安装依赖: ${missing_deps[*]}${NC}"
            exit 1
        fi
    fi

    # Install NextTrace if not present
    if ! command -v nexttrace >/dev/null 2>&1; then
        echo -e "${YELLOW}未检测到 NextTrace，正在安装...${NC}"
        export NEXTTRACE_INSTALL_DIR=/usr/local/bin
        curl -sL nxtrace.org/nt -o /tmp/nt.sh && sh /tmp/nt.sh
    fi

    # Install Ookla Speedtest if not present
    if ! command -v speedtest >/dev/null 2>&1 || ! speedtest -V | grep -q 'Ookla'; then
        echo -e "${YELLOW}未检测到官方 Ookla Speedtest CLI，正在安装...${NC}"
        local ARCH=$(uname -m)
        local ST_ARCH=""
        if [ "$ARCH" = "x86_64" ]; then
            ST_ARCH="x86_64"
        elif [ "$ARCH" = "aarch64" ]; then
            ST_ARCH="aarch64"
        fi

        if [ -n "$ST_ARCH" ]; then
            wget -qO speedtest.tgz "https://install.speedtest.net/app/cli/ookla-speedtest-1.2.0-linux-${ST_ARCH}.tgz"
            tar zxvf speedtest.tgz -C /usr/local/bin speedtest
            chmod +x /usr/local/bin/speedtest
            rm -f speedtest.tgz
        else
             echo -e "${RED}暂不支持自动安装该架构的 Speedtest ($ARCH)${NC}"
        fi
    fi

    echo -e "${GREEN}所有依赖检查/安装完成！${NC}"
    echo -e "${CYAN}========================================${NC}\n"
}

# --- System Info Module ---
get_sys_info() {
    echo -e "${CYAN}========== 系统基本信息 ==========${NC}"

    # CPU
    local cpu_model=$(awk -F': ' '/model name/ {print $2; exit}' /proc/cpuinfo)
    local cpu_cores=$(nproc 2>/dev/null || awk '/^processor/ {print $3}' /proc/cpuinfo | wc -l)
    local cpu_freq=$(awk -F': ' '/cpu MHz/ {print $2; exit}' /proc/cpuinfo)

    # Memory
    local mem_total=$(free -h | awk '/^Mem:/ {print $2}')
    local mem_used=$(free -h | awk '/^Mem:/ {print $3}')
    local swap_total=$(free -h | awk '/^Swap:/ {print $2}')
    local swap_used=$(free -h | awk '/^Swap:/ {print $3}')

    # Disk
    local disk_total=$(df -h / | awk 'NR==2 {print $2}')
    local disk_used=$(df -h / | awk 'NR==2 {print $3}')

    # OS
    local os_pretty
    if [ -f /etc/os-release ]; then
        os_pretty=$(grep -E '^PRETTY_NAME=' /etc/os-release | cut -d'=' -f2 | tr -d '"')
    else
        os_pretty="$OS $OS_VERSION"
    fi
    local kernel_ver=$(uname -r)
    local arch=$(uname -m)

    # Virtualization
    local virt="Unknown"
    if command -v virt-what >/dev/null 2>&1; then
        virt=$(virt-what | head -n 1)
        [ -z "$virt" ] && virt="None / Dedicated"
    elif command -v systemd-detect-virt >/dev/null 2>&1; then
        virt=$(systemd-detect-virt)
    fi

    # IP and Location
    local ipv4=$(curl -s4m8 ip.sb || curl -s4m8 ifconfig.me)
    local ipv4_loc=$(curl -s4m8 "http://ip-api.com/json/$ipv4?lang=zh-CN" | jq -r '.country + " " + .city + " " + .isp' 2>/dev/null)

    echo -e "CPU 型号       : ${GREEN}${cpu_model:-Unknown} (${cpu_cores} Cores)${NC}"
    echo -e "CPU 频率       : ${GREEN}${cpu_freq:-Unknown} MHz${NC}"
    echo -e "内存空间       : ${GREEN}${mem_total} (已用: ${mem_used})${NC}"
    echo -e "交换空间       : ${GREEN}${swap_total} (已用: ${swap_used})${NC}"
    echo -e "磁盘空间       : ${GREEN}${disk_total} (已用: ${disk_used})${NC}"
    echo -e "操作系统       : ${GREEN}${os_pretty} (${arch})${NC}"
    echo -e "内核版本       : ${GREEN}${kernel_ver}${NC}"
    echo -e "虚拟化架构     : ${GREEN}${virt}${NC}"
    if [ -n "$ipv4" ]; then
        echo -e "IPv4 地址      : ${GREEN}${ipv4}${NC}"
        echo -e "IPv4 归属      : ${GREEN}${ipv4_loc}${NC}"
    fi

    echo -e "${CYAN}==================================${NC}\n"
}

# --- Hardware Benchmarks Module ---
run_hw_bench() {
    echo -e "${CYAN}========== 硬件性能测试 ==========${NC}"

    # --- CPU Test ---
    echo -e "${YELLOW}-> 正在进行 CPU 测试 (Sysbench)...${NC}"
    if command -v sysbench >/dev/null 2>&1; then
        local sysbench_cpu=$(sysbench cpu --cpu-max-prime=10000 run)
        local events_per_sec=$(echo "$sysbench_cpu" | grep "events per second:" | awk '{print $4}')
        echo -e "CPU 单核性能 (events/sec) : ${GREEN}${events_per_sec}${NC}"
    else
        echo -e "${RED}未找到 sysbench，已跳过 CPU 测试。${NC}"
    fi

    # --- Memory Test ---
    echo -e "${YELLOW}-> 正在进行内存测试 (Sysbench)...${NC}"
    if command -v sysbench >/dev/null 2>&1; then
        local mem_read=$(sysbench memory --memory-block-size=1M --memory-total-size=10G --memory-oper=read run | grep "MiB/sec" | awk -F'[(|)]' '{print $2}')
        local mem_write=$(sysbench memory --memory-block-size=1M --memory-total-size=10G --memory-oper=write run | grep "MiB/sec" | awk -F'[(|)]' '{print $2}')
        echo -e "内存读取速度 : ${GREEN}${mem_read}${NC}"
        echo -e "内存写入速度 : ${GREEN}${mem_write}${NC}"
    else
        echo -e "${RED}未找到 sysbench，已跳过内存测试。${NC}"
    fi

    # --- Disk Test ---
    echo -e "${YELLOW}-> 正在进行磁盘测试 (Fio 4K 随机读写 & 大文件顺序读写)...${NC}"
    echo -e "${YELLOW}(需要一些时间，请耐心等待...)${NC}"

    if command -v fio >/dev/null 2>&1; then
        # Fio 4K Random Read
        local fio_4k_read=$(fio --name=randread --ioengine=libaio --direct=1 --bs=4k --iodepth=64 --size=500M --rw=randread --runtime=10 --time_based --output-format=json 2>/dev/null)
        local iops_read=$(echo "$fio_4k_read" | jq -r '.jobs[0].read.iops' | awk '{printf "%.0f\n", $1}')

        # Fio 4K Random Write
        local fio_4k_write=$(fio --name=randwrite --ioengine=libaio --direct=1 --bs=4k --iodepth=64 --size=500M --rw=randwrite --runtime=10 --time_based --output-format=json 2>/dev/null)
        local iops_write=$(echo "$fio_4k_write" | jq -r '.jobs[0].write.iops' | awk '{printf "%.0f\n", $1}')

        # Fio Sequential Read/Write (Large files)
        local seq_read=$(fio --name=seqread --ioengine=libaio --direct=1 --bs=1M --iodepth=16 --size=1G --rw=read --runtime=10 --time_based --output-format=json 2>/dev/null | jq -r '.jobs[0].read.bw' | awk '{printf "%.2f\n", $1/1024}')
        local seq_write=$(fio --name=seqwrite --ioengine=libaio --direct=1 --bs=1M --iodepth=16 --size=1G --rw=write --runtime=10 --time_based --output-format=json 2>/dev/null | jq -r '.jobs[0].write.bw' | awk '{printf "%.2f\n", $1/1024}')

        echo -e "4K 随机读取 IOPS : ${GREEN}${iops_read:-0}${NC}"
        echo -e "4K 随机写入 IOPS : ${GREEN}${iops_write:-0}${NC}"
        echo -e "大文件顺序读取   : ${GREEN}${seq_read:-0} MB/s${NC}"
        echo -e "大文件顺序写入   : ${GREEN}${seq_write:-0} MB/s${NC}"

        # Cleanup
        rm -f randread.0.0 randwrite.0.0 seqread.0.0 seqwrite.0.0
    else
        echo -e "${RED}未找到 fio，已跳过磁盘测试。${NC}"
    fi

    echo -e "${CYAN}==================================${NC}\n"
}

# --- Network Route Test Module ---
declare -a route_nodes=(
    "北京|电信|219.141.136.12"
    "北京|联通|202.106.50.1"
    "北京|移动|211.136.28.231"
    "上海|电信|202.96.209.133"
    "上海|联通|210.22.97.1"
    "上海|移动|211.136.112.200"
    "广东|电信|202.96.128.86"
    "广东|联通|210.21.196.6"
    "广东|移动|211.136.192.1"
    "四川|电信|61.139.2.69"
    "四川|联通|119.6.6.6"
    "四川|移动|211.137.96.205"
    "天津|电信|219.150.32.132"
    "天津|联通|202.99.104.68"
    "天津|移动|211.137.160.5"
    "重庆|电信|61.128.128.68"
    "重庆|联通|119.39.224.23"
    "重庆|移动|218.201.4.3"
    "河北|电信|219.148.16.5"
    "河北|联通|202.99.160.68"
    "河北|移动|211.138.13.66"
    "山西|电信|219.149.194.55"
    "山西|联通|202.99.192.68"
    "山西|移动|211.138.106.2"
    "辽宁|电信|219.148.162.31"
    "辽宁|联通|202.96.64.68"
    "辽宁|移动|211.137.160.5"
    "吉林|电信|219.149.224.31"
    "吉林|联通|202.98.0.68"
    "吉林|移动|211.141.16.2"
    "黑龙江|电信|219.147.198.242"
    "黑龙江|联通|202.97.224.68"
    "黑龙江|移动|211.137.114.50"
    "江苏|电信|218.2.2.2"
    "江苏|联通|221.6.4.66"
    "江苏|移动|211.138.200.90"
    "浙江|电信|202.96.104.15"
    "浙江|联通|221.12.1.227"
    "浙江|移动|211.140.13.188"
    "安徽|电信|218.22.1.132"
    "安徽|联通|218.104.78.2"
    "安徽|移动|211.138.180.2"
    "福建|电信|218.85.152.99"
    "福建|联通|218.104.128.106"
    "福建|移动|211.138.156.66"
    "江西|电信|202.101.224.69"
    "江西|联通|220.248.192.12"
    "江西|移动|211.141.90.68"
    "山东|电信|219.146.1.66"
    "山东|联通|202.102.128.68"
    "山东|移动|211.137.191.26"
    "河南|电信|219.150.150.150"
    "河南|联通|202.102.224.68"
    "河南|移动|211.138.30.22"
    "湖北|电信|202.103.24.68"
    "湖北|联通|218.104.111.114"
    "湖北|移动|211.137.58.20"
    "湖南|电信|202.103.96.112"
    "湖南|联通|119.39.224.22"
    "湖南|移动|211.142.211.124"
    "海南|电信|202.100.192.68"
    "海南|联通|221.11.132.2"
    "海南|移动|211.138.164.11"
    "贵州|电信|202.98.192.67"
    "贵州|联通|119.1.1.1"
    "贵州|移动|211.139.5.29"
    "云南|电信|222.222.222.222"
    "云南|联通|221.3.131.11"
    "云南|移动|211.139.29.68"
    "陕西|电信|218.30.19.40"
    "陕西|联通|221.11.1.220"
    "陕西|移动|211.137.130.19"
    "甘肃|电信|202.100.64.68"
    "甘肃|联通|221.7.128.68"
    "甘肃|移动|218.203.160.194"
    "青海|电信|202.100.128.68"
    "青海|联通|221.207.58.58"
    "青海|移动|211.138.75.123"
    "台湾|电信|168.95.1.1"
    "内蒙古|电信|219.148.162.31"
    "内蒙古|联通|202.99.224.68"
    "内蒙古|移动|211.138.91.1"
    "广西|电信|202.103.224.68"
    "广西|联通|221.7.128.68"
    "广西|移动|211.138.245.180"
    "西藏|电信|202.98.224.68"
    "西藏|联通|221.13.65.34"
    "西藏|移动|211.139.73.34"
    "宁夏|电信|222.75.152.129"
    "宁夏|联通|221.199.8.22"
    "宁夏|移动|218.203.112.55"
    "新疆|电信|61.128.114.166"
    "新疆|联通|221.7.1.21"
    "新疆|移动|218.202.152.130"
)

get_max_jump_ip() {
    local trace_output=$(echo "$1" | tr -d '\033' | sed -r 's/\[[0-9;]*m//g')
    local max_jump=0
    local jump_ip=""
    local prev_ms=0
    local current_ip=""

    while IFS= read -r line; do
        local ip=$(echo "$line" | grep -oE "^[0-9]+\s+([0-9]{1,3}\.){3}[0-9]{1,3}" | awk '{print $2}')
        if [ -n "$ip" ]; then
            current_ip="$ip"
        fi

        if echo "$line" | grep -q "ms"; then
            local ms=$(echo "$line" | grep -oE "[0-9.]+ ms" | grep -oE "[0-9.]+" | head -n 1)
            if [ -n "$ms" ] && [ -n "$current_ip" ]; then
                local jump=$(awk "BEGIN {print $ms - $prev_ms}")
                local is_greater=$(awk "BEGIN {if ($jump > $max_jump) print 1; else print 0}")
                if [ "$is_greater" -eq 1 ]; then
                    max_jump=$jump
                    jump_ip=$current_ip
                fi
                prev_ms=$ms
                current_ip=""
            fi
        fi
    done <<< "$trace_output"

    echo "$jump_ip"
}

parse_route() {
    local trace_output="$1"
    local isp="$2"
    local jump_ip=$(get_max_jump_ip "$trace_output")
    local suffix=""
    if [ -n "$jump_ip" ]; then
        suffix=" ($jump_ip)"
    fi

    # 严格判断线路优先级，防止同网关走到不同省份由于缺乏特定节点而降级
    if [[ "$trace_output" == *"59.43."* ]]; then
        echo -e "${GREEN}CN2 GIA${suffix}${NC}"
    elif [[ "$trace_output" == *"218.105."* || "$trace_output" == *"210.51."* || "$trace_output" == *"AS9929"* || "$trace_output" == *"100.122."* || "$jump_ip" == *"162.219."* ]]; then
        echo -e "${GREEN}9929${suffix}${NC}"
    elif [[ "$trace_output" == *"58.32.11."* || "$trace_output" == *"AS58453"* || "$trace_output" == *"223.118."* || "$trace_output" == *"223.119."* || "$trace_output" == *"223.120."* ]]; then
        echo -e "${GREEN}CMIN2${suffix}${NC}"
    elif [[ "$trace_output" == *"202.97."* ]] && [[ "$isp" == "电信" ]]; then
        echo -e "${BLUE}163 (AS4134)${suffix}${NC}"
    elif [[ "$trace_output" == *"219.158."* ]] && [[ "$isp" == "联通" ]]; then
        echo -e "${BLUE}169 (AS4837)${suffix}${NC}"
    elif [[ "$trace_output" == *"221.183."* || "$trace_output" == *"221.176."* || "$trace_output" == *"AS9808"* ]] && [[ "$isp" == "移动" ]]; then
        echo -e "${BLUE}CMCC (AS9808)${suffix}${NC}"
    else
        echo -e "${YELLOW}普通线路${suffix}${NC}"
    fi
}

run_route_test() {
    echo -e "${CYAN}========== 回程路由测试 ==========${NC}"

    echo -e "请选择路由测试模式："
    echo -e "  [1] 精简模式 (仅测试 北/上/广/川 等核心节点，速度较快) (默认)"
    echo -e "  [2] 完整模式 (测试全国 31 个省/直辖市，需要较长时间)"
    read -p "请输入模式编号 [1-2]: " route_mode
    route_mode=${route_mode:-1}

    echo -e "\n正在测试回程路由，请耐心等待...\n"

    # 扩大列宽以容纳 IP 信息，并增加表头中文字符间距
    printf "%-12s | %-28s | %-28s | %-28s\n" "省 份" "电 信 线 路" "联 通 线 路" "移 动 线 路"
    echo "----------------------------------------------------------------------------------------------------"

    local provinces=()
    if [ "$route_mode" == "2" ]; then
        provinces=("北京" "上海" "广东" "四川" "天津" "重庆" "河北" "山西" "辽宁" "吉林" "黑龙江" "江苏" "浙江" "安徽" "福建" "江西" "山东" "河南" "湖北" "湖南" "海南" "贵州" "云南" "陕西" "甘肃" "青海" "内蒙古" "广西" "西藏" "宁夏" "新疆")
    else
        provinces=("北京" "上海" "广东" "四川")
    fi

    # 使用顺序执行(流式)，避免太多并发请求触发 nexttrace API 的 limit
    for prov in "${provinces[@]}"; do
        local res_ct="-"
        local res_cu="-"
        local res_cm="-"

        for node in "${route_nodes[@]}"; do
            IFS='|' read -r n_prov n_isp n_ip <<< "$node"
            if [[ "$n_prov" == "$prov" ]]; then
                if command -v nexttrace >/dev/null 2>&1; then
                    # 默认使用高质量 API
                    local nt_res=$(nexttrace -q 1 -m 20 "$n_ip" 2>/dev/null)

                    # 检查是否遇到了速率限制 (Too Many Requests / block / failed)
                    if echo "$nt_res" | grep -qiE "too many requests|rate limit|api limits"; then
                        # 降级：彻底禁用 GeoIP API 以保证提取原始 IP 进行正则判断
                        nt_res=$(nexttrace -q 1 -m 20 -d disable-geoip "$n_ip" 2>/dev/null)
                    fi

                    local route_type=$(parse_route "$nt_res" "$n_isp")
                else
                    local route_type="${RED}未安装 nexttrace${NC}"
                fi

                if [[ "$n_isp" == "电信" ]]; then res_ct="$route_type"; fi
                if [[ "$n_isp" == "联通" ]]; then res_cu="$route_type"; fi
                if [[ "$n_isp" == "移动" ]]; then res_cm="$route_type"; fi

                # 睡眠 1 秒以避免触发默认 API 的并发请求限制
                sleep 1
            fi
        done

        # Helper function to remove ANSI color codes to accurately measure length for alignment
        local plain_ct=$(echo -e "$res_ct" | sed -r "s/\x1B\[[0-9;]*[a-zA-Z]//g")
        local plain_cu=$(echo -e "$res_cu" | sed -r "s/\x1B\[[0-9;]*[a-zA-Z]//g")
        local plain_cm=$(echo -e "$res_cm" | sed -r "s/\x1B\[[0-9;]*[a-zA-Z]//g")

        # 基础列宽放大到 28
        local pad_ct=$(( 28 + ${#res_ct} - ${#plain_ct} ))
        local pad_cu=$(( 28 + ${#res_cu} - ${#plain_cu} ))
        local pad_cm=$(( 28 + ${#res_cm} - ${#plain_cm} ))

        # 为省份名增加空格以对齐表头 (例如: "北 京")
        local prov_formatted=$(echo "$prov" | sed 's/./& /g' | sed 's/ $//')

        printf "%-12s | %-${pad_ct}s | %-${pad_cu}s | %-${pad_cm}s\n" "$prov_formatted" "$res_ct" "$res_cu" "$res_cm"
    done


    echo -e "${CYAN}==================================${NC}\n"
}

# --- Network Speedtest Module ---
# Provide an array of fallback node IDs
declare -a speedtest_nodes=(
    "3633|Telecom|Shanghai"
    "24012|Telecom|InnerMongolia"
    "27594|Telecom|Guangzhou"
    "24447|Unicom|Shanghai"
    "26352|Unicom|Nanjing"
    "4870|Unicom|Changsha"
    "25637|Mobile|Shanghai"
    "16167|Mobile|Shenyang"
    "26938|Mobile|Urumqi"
)

run_speed_test() {
    echo -e "${CYAN}========== 国内节点测速 (Speedtest) ==========${NC}"

    echo -e "请选择测速模式："
    echo -e "  [1] 标准模式 (完整测试上传下载，较耗时且耗流) (默认)"
    echo -e "  [2] 限流模式 (每个节点仅测速约 10 秒即强制终止以节省流量)"
    read -p "请输入模式编号 [1-2]: " st_mode
    st_mode=${st_mode:-1}

    if ! command -v speedtest >/dev/null 2>&1 || ! speedtest -V | grep -q 'Ookla'; then
        echo -e "${RED}未找到官方 Ookla Speedtest CLI，请先执行完整安装！${NC}"
        return
    fi

    echo -e "正在初始化并从内置中国节点列表选取测速站...\n"
    speedtest --accept-license --accept-gdpr >/dev/null 2>&1

    # Pick 5 nodes random from our list
    local selected_nodes=($(shuf -e "${speedtest_nodes[@]}" -n 5))

    printf "%-25s | %-12s | %-12s | %-12s\n" "节点名称" "延迟 (ms)" "下载速度" "上传速度"
    echo "----------------------------------------------------------------------"

    for node_info in "${selected_nodes[@]}"; do
        IFS='|' read -r sid sisp sloc <<< "$node_info"
        local sname="${sisp}-${sloc}"

        local ping_res="-"
        local dl_res="-"
        local ul_res="-"

        # speedtest-cli json 格式在 timeout 时可能被截断导致解析失败，因此如果是模式2我们使用文本解析
        if [ "$st_mode" == "2" ]; then
            # 使用 timeout 强行截断，由于截断破坏 json，使用普通格式解析输出
            local st_cmd="timeout 12 speedtest -s $sid"
            local st_output=$($st_cmd 2>/dev/null)

            if echo "$st_output" | grep -qi "Latency:"; then
                ping_res=$(echo "$st_output" | grep -oE "Latency:\s+[0-9.]+" | awk '{print $2}')
            else
                ping_res="Failed/TMO"
            fi

            if echo "$st_output" | grep -qi "Download:"; then
                dl_res=$(echo "$st_output" | grep -oE "Download:\s+[0-9.]+\s+Mbps" | awk '{print $2 " Mbps"}')
            else
                dl_res="Skipped"
            fi

            if echo "$st_output" | grep -qi "Upload:"; then
                ul_res=$(echo "$st_output" | grep -oE "Upload:\s+[0-9.]+\s+Mbps" | awk '{print $2 " Mbps"}')
            else
                ul_res="Skipped"
            fi
        else
            local st_cmd="speedtest -s $sid -f json"
            local st_output=$($st_cmd 2>/dev/null)

            if ! echo "$st_output" | jq -e . >/dev/null 2>&1; then
                st_output=$($st_cmd 2>/dev/null)
            fi

            if [ -n "$st_output" ] && echo "$st_output" | jq -e . >/dev/null 2>&1; then
                if echo "$st_output" | grep -q "NoServersException" || echo "$st_output" | grep -q "error"; then
                    ping_res="Offline"
                else
                    ping_res=$(echo "$st_output" | jq -r '.ping.latency' | awk '{printf "%.2f", $1}')

                    local dl_bytes=$(echo "$st_output" | jq -r '.download.bandwidth')
                    if [ "$dl_bytes" != "null" ]; then
                        dl_res=$(awk -v b="$dl_bytes" 'BEGIN{printf "%.2f Mbps", (b*8)/1000000}')
                    fi

                    local ul_bytes=$(echo "$st_output" | jq -r '.upload.bandwidth')
                    if [ "$ul_bytes" != "null" ]; then
                        ul_res=$(awk -v b="$ul_bytes" 'BEGIN{printf "%.2f Mbps", (b*8)/1000000}')
                    fi
                fi
            else
                 ping_res="Offline/Failed"
                 dl_res="-"
                 ul_res="-"
            fi
        fi

        printf "%-25s | %-12s | %-12s | %-12s\n" "$sname" "$ping_res" "$dl_res" "$ul_res"
    done

    echo -e "${CYAN}==================================${NC}\n"
}

# --- Extra Features (Media Unlock, BBR) ---
run_media_unlock() {
    echo -e "${CYAN}========== 流媒体解锁测试 ==========${NC}"
    echo -e "正在调用外部脚本 (RegionRestrictionCheck) 进行流媒体测试..."
    if command -v curl >/dev/null 2>&1; then
        bash <(curl -L -s check.unlock.media) -M 4
    else
        echo -e "${RED}未找到 curl，无法运行流媒体测试。${NC}"
    fi
    echo -e "${CYAN}==================================${NC}\n"
}

check_bbr() {
    echo -e "${CYAN}========== BBR 状态检测 ==========${NC}"
    local bbr_status=$(sysctl net.ipv4.tcp_congestion_control 2>/dev/null | awk '{print $3}')
    if [ "$bbr_status" == "bbr" ]; then
        echo -e "BBR 拥塞控制 : ${GREEN}已开启${NC}"
    else
        echo -e "BBR 拥塞控制 : ${RED}未开启 (当前: ${bbr_status:-未知})${NC}"
        echo -e "提示: 您可以稍后通过相关脚本一键开启 BBR。"
    fi
    echo -e "${CYAN}==================================${NC}\n"
}

# --- Main Menu ---
show_menu() {
    clear
    echo -e "${GREEN}==========================================${NC}"
    echo -e "${GREEN}       全功能 VPS 综合测试脚本 v1.0       ${NC}"
    echo -e "${GREEN}==========================================${NC}"
    echo -e "  ${YELLOW}1.${NC} 运行完整测试 (包含依赖安装、系统信息、硬件、路由、测速等)"
    echo -e "  ${YELLOW}2.${NC} 仅查看系统信息"
    echo -e "  ${YELLOW}3.${NC} 仅测试磁盘和内存"
    echo -e "  ${YELLOW}4.${NC} 仅测试回程路由"
    echo -e "  ${YELLOW}5.${NC} 仅进行网络测速"
    echo -e "  ${YELLOW}6.${NC} 仅测试流媒体解锁"
    echo -e "  ${YELLOW}7.${NC} 检测 BBR 状态"
    echo -e "  ${YELLOW}0.${NC} 退出脚本"
    echo -e "${GREEN}==========================================${NC}"
    read -p "请输入对应数字 [0-7]: " menu_choice

    case $menu_choice in
        1)
            detect_os
            install_deps
            get_sys_info
            check_bbr
            run_hw_bench
            run_route_test
            run_speed_test
            run_media_unlock
            ;;
        2)
            detect_os
            get_sys_info
            ;;
        3)
            detect_os
            install_deps
            run_hw_bench
            ;;
        4)
            detect_os
            install_deps
            run_route_test
            ;;
        5)
            detect_os
            install_deps
            run_speed_test
            ;;
        6)
            run_media_unlock
            ;;
        7)
            check_bbr
            ;;
        0)
            echo -e "${GREEN}感谢使用，再见！${NC}"
            exit 0
            ;;
        *)
            echo -e "${RED}输入错误，请重新输入！${NC}"
            sleep 2
            show_menu
            ;;
    esac
}

# --- Main Entry ---
show_menu
