#!/bin/bash

#=================================================
# Description: Comprehensive VPS Testing Script
# System Required: CentOS/Debian/Ubuntu
#=================================================

# Colors
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[0;33m'
SKYBLUE='\033[0;36m'
PLAIN='\033[0m'

check_root() {
    if [ "$(id -u)" != "0" ]; then
        echo -e "${RED}错误: 必须以 root 身份运行此脚本。${PLAIN}"
        exit 1
    fi
}

check_dependencies() {
    echo -e "${SKYBLUE}检查并安装必要的依赖环境...${PLAIN}"
    local packages="curl wget jq sysbench fio"

    # Skip package manager if everything is installed
    if command -v curl &> /dev/null && command -v wget &> /dev/null && command -v jq &> /dev/null && command -v sysbench &> /dev/null && command -v fio &> /dev/null; then
        echo -e "${GREEN}基础依赖已安装。${PLAIN}"
    else
        echo -e "${YELLOW}正在安装基础依赖...${PLAIN}"


        if [ -x "$(command -v apt-get)" ]; then
            apt-get update -y >/dev/null 2>&1
        apt-get install -y $packages >/dev/null 2>&1
        elif [ -x "$(command -v yum)" ]; then
            yum install -y epel-release >/dev/null 2>&1
        yum install -y $packages >/dev/null 2>&1
        elif [ -x "$(command -v pacman)" ]; then
        pacman -Sy --noconfirm $packages >/dev/null 2>&1
        elif [ -x "$(command -v apk)" ]; then
        apk add --no-cache $packages >/dev/null 2>&1
        else
            echo -e "${RED}不支持的包管理器。请手动安装依赖: $packages${PLAIN}"
    fi
    fi


    # Detect Architecture
    local arch=$(uname -m)
    local nt_arch="linux_amd64"
    local st_arch="x86_64"
    if [ "$arch" = "aarch64" ] || [ "$arch" = "arm64" ]; then
        nt_arch="linux_arm64"
        st_arch="aarch64"
    fi
    if ! command -v nexttrace &> /dev/null; then
        echo -e "${YELLOW}正在安装 nexttrace...${PLAIN}"
        curl -sL https://github.com/nxtrace/NTrace-core/releases/latest/download/nexttrace_${nt_arch} -o /usr/local/bin/nexttrace
        chmod +x /usr/local/bin/nexttrace
    fi

    if ! command -v speedtest &> /dev/null; then
        echo -e "${YELLOW}正在安装 speedtest-cli...${PLAIN}"
        curl -sL https://install.speedtest.net/app/cli/ookla-speedtest-1.2.0-linux-${st_arch}.tgz | tar -xz -C /usr/local/bin/ speedtest
        chmod +x /usr/local/bin/speedtest
    fi
}

get_vps_info() {
    echo -e "\n${SKYBLUE}==================== VPS 系统信息 ====================${PLAIN}"

    cpu_cores=$(nproc)
    cpu_model=$(awk -F: '/model name/ {name=$2} END {print name}' /proc/cpuinfo | sed 's/^[ \t]*//;s/[ \t]*$//')
    cpu_freq=$(awk -F: '/cpu MHz/ {freq=$2} END {print freq}' /proc/cpuinfo | sed 's/^[ \t]*//;s/[ \t]*$//')

    ram_total=$(free -m | awk '/Mem:/ {print $2}')
    ram_used=$(free -m | awk '/Mem:/ {print $3}')


    swap_total=$(free -m | awk '/Swap:/ {print $2}')
    swap_used=$(free -m | awk '/Swap:/ {print $3}')

    disk_total=$(df -h / | awk '/\// {print $2}')
    disk_used=$(df -h / | awk '/\// {print $3}')

    virt_type=$(systemd-detect-virt 2>/dev/null || echo "Unknown")

    os_info=$(grep -E '^PRETTY_NAME=' /etc/os-release 2>/dev/null | cut -d '"' -f 2 || echo "Unknown Linux")
    kernel_version=$(uname -r)

    ipv4=$(curl -s4m8 ip.sb || echo "Unknown")

    echo -e "CPU 型号           : ${GREEN}$cpu_model${PLAIN}"
    echo -e "CPU 核心数         : ${GREEN}$cpu_cores Cores @ $cpu_freq MHz${PLAIN}"
    echo -e "内存               : ${GREEN}$ram_used MB / $ram_total MB${PLAIN}"
    echo -e "交换分区 (Swap)    : ${GREEN}$swap_used MB / $swap_total MB${PLAIN}"
    echo -e "磁盘空间           : ${GREEN}$disk_used / $disk_total${PLAIN}"
    echo -e "虚拟化架构         : ${GREEN}$virt_type${PLAIN}"
    echo -e "操作系统           : ${GREEN}$os_info${PLAIN}"
    echo -e "内核版本           : ${GREEN}$kernel_version${PLAIN}"
    echo -e "公网 IPv4 地址     : ${GREEN}$ipv4${PLAIN}"
    echo -e "${SKYBLUE}================================================================${PLAIN}"
}

disk_test() {
    echo -e "\n${SKYBLUE}==================== 磁盘性能测试 ====================${PLAIN}"
    if ! command -v fio &> /dev/null; then
        echo -e "${RED}未安装 fio。跳过磁盘测试。${PLAIN}"
        return
    fi

    echo -e "${YELLOW}正在运行 4K 随机读写测试 (估算 IOPS)...${PLAIN}"
    fio --name=randrw --ioengine=libaio --direct=1 --bs=4k --iodepth=64 --size=500M --rw=randrw --rwmixread=50 --runtime=15 --time_based --output-format=json > fio_randrw.json

    read_iops=$(jq -r '.jobs[0].read.iops' fio_randrw.json | awk '{printf "%.0f", $1}')
    write_iops=$(jq -r '.jobs[0].write.iops' fio_randrw.json | awk '{printf "%.0f", $1}')
    read_speed=$(jq -r '.jobs[0].read.bw_bytes' fio_randrw.json | awk '{printf "%.2f MB/s", $1/1024/1024}')
    write_speed=$(jq -r '.jobs[0].write.bw_bytes' fio_randrw.json | awk '{printf "%.2f MB/s", $1/1024/1024}')

    echo -e "4K 随机读取速度    : ${GREEN}$read_speed${PLAIN} (${GREEN}$read_iops IOPS${PLAIN})"
    echo -e "4K 随机写入速度    : ${GREEN}$write_speed${PLAIN} (${GREEN}$write_iops IOPS${PLAIN})"

    echo -e "\n${YELLOW}正在运行 1M 顺序读写测试 (大文件测速)...${PLAIN}"
    fio --name=seqrw --ioengine=libaio --direct=1 --bs=1M --iodepth=16 --size=1G --rw=readwrite --rwmixread=50 --runtime=15 --time_based --output-format=json > fio_seqrw.json

    seq_read_speed=$(jq -r '.jobs[0].read.bw_bytes' fio_seqrw.json | awk '{printf "%.2f MB/s", $1/1024/1024}')
    seq_write_speed=$(jq -r '.jobs[0].write.bw_bytes' fio_seqrw.json | awk '{printf "%.2f MB/s", $1/1024/1024}')

    echo -e "1M 顺序读取速度    : ${GREEN}$seq_read_speed${PLAIN}"
    echo -e "1M 顺序写入速度    : ${GREEN}$seq_write_speed${PLAIN}"

    rm -f fio_randrw.json fio_seqrw.json randrw.0.0 seqrw.0.0
    echo -e "${SKYBLUE}================================================================${PLAIN}"
}

memory_test() {
    echo -e "\n${SKYBLUE}==================== 内存性能测试 ====================${PLAIN}"
    if ! command -v sysbench &> /dev/null; then
        echo -e "${RED}未安装 sysbench。跳过内存测试。${PLAIN}"
        return
    fi

    echo -e "${YELLOW}正在运行内存读取测试...${PLAIN}"
    mem_read=$(sysbench memory --memory-block-size=1M --memory-total-size=10G --memory-oper=read run | grep "MiB/sec" | awk '{print $4}' | tr -d '(')

    echo -e "${YELLOW}正在运行内存写入测试...${PLAIN}"
    mem_write=$(sysbench memory --memory-block-size=1M --memory-total-size=10G --memory-oper=write run | grep "MiB/sec" | awk '{print $4}' | tr -d '(')

    echo -e "内存读取速度       : ${GREEN}$mem_read MiB/sec${PLAIN}"
    echo -e "内存写入速度       : ${GREEN}$mem_write MiB/sec${PLAIN}"
    echo -e "${SKYBLUE}=================================================================${PLAIN}"
}
# Embed IPs directly into the script as associative arrays for easy access
declare -A concise_telecom=( ["北京电信"]="114.114.114.114" ["上海电信"]="101.227.139.56" ["广州电信"]="113.108.209.1" )
declare -A concise_unicom=( ["北京联通"]="123.125.97.218" ["上海联通"]="112.64.233.130" ["广州联通"]="210.21.196.6" )
declare -A concise_mobile=( ["北京移动"]="218.205.152.14" ["上海移动"]="117.131.14.208" ["广州移动"]="120.196.165.24" )

declare -A complete_telecom=(
    ["北京电信"]="114.114.114.114" ["上海电信"]="101.227.139.56" ["天津电信"]="219.150.32.132" ["重庆电信"]="61.128.128.68"
    ["河北保定电信"]="222.222.222.222" ["河南郑州电信"]="222.137.242.1" ["黑龙江哈尔滨电信"]="219.147.198.242" ["吉林长春电信"]="219.149.194.55"
    ["辽宁沈阳电信"]="219.148.204.66" ["山东济南电信"]="219.146.1.66" ["山西太原电信"]="219.149.206.126" ["陕西西安电信"]="218.30.19.40"
    ["甘肃兰州电信"]="202.100.64.68" ["青海西宁电信"]="202.100.128.68" ["内蒙古呼和浩特电信"]="219.148.162.31" ["宁夏银川电信"]="222.75.152.129"
    ["新疆乌鲁木齐电信"]="61.128.114.166" ["安徽合肥电信"]="218.104.78.2" ["江苏南京电信"]="218.2.135.1" ["浙江杭州电信"]="202.101.172.35"
    ["江西南昌电信"]="202.101.224.69" ["湖北武汉电信"]="202.103.24.68" ["湖南长沙电信"]="202.103.96.68" ["广东广州电信"]="113.108.209.1"
    ["广西南宁电信"]="202.103.224.68" ["福建福州电信"]="218.85.152.99" ["海南海口电信"]="202.100.192.68" ["四川成都电信"]="61.139.2.69"
    ["贵州贵阳电信"]="202.98.192.67" ["云南昆明电信"]="222.222.222.222" ["西藏拉萨电信"]="202.98.224.68"
)

declare -A complete_unicom=(
    ["北京联通"]="123.125.97.218" ["上海联通"]="112.64.233.130" ["天津联通"]="202.99.104.68" ["重庆联通"]="119.39.231.18"
    ["河北石家庄联通"]="202.99.160.68" ["河南郑州联通"]="202.102.224.68" ["黑龙江哈尔滨联通"]="202.97.224.68" ["吉林长春联通"]="202.98.0.68"
    ["辽宁沈阳联通"]="202.96.64.68" ["山东济南联通"]="202.102.128.68" ["山西太原联通"]="202.99.192.68" ["陕西西安联通"]="118.216.59.1"
    ["甘肃兰州联通"]="221.200.68.2" ["青海西宁联通"]="221.207.58.58" ["内蒙古呼和浩特联通"]="202.99.224.68" ["宁夏银川联通"]="221.199.9.34"
    ["新疆乌鲁木齐联通"]="118.113.0.1" ["安徽合肥联通"]="61.132.163.68" ["江苏南京联通"]="221.6.4.66" ["浙江杭州联通"]="221.12.1.227"
    ["江西南昌联通"]="220.248.192.12" ["湖北武汉联通"]="218.104.111.114" ["湖南长沙联通"]="119.39.141.4" ["广东广州联通"]="210.21.196.6"
    ["广西南宁联通"]="221.7.128.68" ["福建福州联通"]="218.104.128.106" ["海南海口联通"]="221.11.132.2" ["四川成都联通"]="119.6.6.6"
    ["贵州贵阳联通"]="119.1.1.1" ["云南昆明联通"]="221.13.1.2" ["西藏拉萨联通"]="221.13.65.34"
)

declare -A complete_mobile=(
    ["北京移动"]="218.205.152.14" ["上海移动"]="117.131.14.208" ["天津移动"]="211.137.160.5" ["重庆移动"]="218.201.21.2"
    ["河北石家庄移动"]="211.138.13.66" ["河南郑州移动"]="211.138.24.66" ["黑龙江哈尔滨移动"]="211.137.241.35" ["吉林长春移动"]="211.141.16.66"
    ["辽宁沈阳移动"]="211.137.137.58" ["山东济南移动"]="211.137.191.26" ["山西太原移动"]="211.138.91.2" ["陕西西安移动"]="211.137.130.19"
    ["甘肃兰州移动"]="218.203.160.194" ["青海西宁移动"]="211.138.75.123" ["内蒙古呼和浩特移动"]="211.138.113.68" ["宁夏银川移动"]="218.203.104.221"
    ["新疆乌鲁木齐移动"]="218.201.21.2" ["安徽合肥移动"]="211.138.180.2" ["江苏南京移动"]="211.137.64.163" ["浙江杭州移动"]="211.140.13.188"
    ["江西南昌移动"]="211.141.90.68" ["湖北武汉移动"]="211.137.58.20" ["湖南长沙移动"]="211.137.130.19" ["广东广州移动"]="120.196.165.24"
    ["广西南宁移动"]="211.138.252.126" ["福建福州移动"]="211.138.156.66" ["海南海口移动"]="211.138.164.21" ["四川成都移动"]="211.137.82.4"
    ["贵州贵阳移动"]="211.139.2.100" ["云南昆明移动"]="211.139.29.68" ["西藏拉萨移动"]="211.139.73.34"
)

# Wrapper function for nexttrace to extract routing info
run_nexttrace() {
    local name=$1
    local ip=$2
    # Use nexttrace in JSON mode, we only care about the last few hops or AS info to determine route type.
    # To keep it simple and parallel, we run nexttrace and output to a tmp file.
    # We will use simple grep/awk parsing from standard text output because nexttrace route identification is good.
    nexttrace --tcp -q 1 -m 30 "$ip" > "/tmp/nt_${ip}.log" 2>&1

    # Analyze the result
    local route_type="普通线路"
    if grep -qE "CN2|59.43" "/tmp/nt_${ip}.log"; then
        route_type="CN2 GIA/GT"
    elif grep -q "9929" "/tmp/nt_${ip}.log"; then
        route_type="联通 AS9929"
    elif grep -q "4837" "/tmp/nt_${ip}.log"; then
        route_type="联通 AS4837"
    elif grep -q "CMI" "/tmp/nt_${ip}.log"; then
        route_type="移动 CMI"
    elif grep -q "163" "/tmp/nt_${ip}.log"; then
        route_type="电信 163"
    fi

    # Calculate average latency from the last hop
    local latency
    latency=$(grep -oP "[0-9.]+ ms" "/tmp/nt_${ip}.log" | tail -n 1)
    if [ -z "$latency" ]; then latency="Timeout"; fi

    echo -e "${name} (${ip}) - 线路: ${GREEN}${route_type}${PLAIN} - 延迟: ${YELLOW}${latency}${PLAIN}"
}

export -f run_nexttrace
export GREEN='\033[0;32m'
export YELLOW='\033[0;33m'
export PLAIN='\033[0m'

routing_test() {
    echo -e "\n${SKYBLUE}==================== 路由与延迟测试 ====================${PLAIN}"
    if ! command -v nexttrace &> /dev/null; then
        echo -e "${RED}未安装 nexttrace。跳过路由测试。${PLAIN}"
        return
    fi

    echo -e "1. 简洁版测试 (仅测试北上广主要节点)"
    echo -e "2. 完整版测试 (测试全国各省份节点, 可能较慢)"
    echo -ne "${YELLOW}请选择测试类型 (1-2): ${PLAIN}"
    read -r rt_choice

    if [ "$rt_choice" == "2" ]; then
        echo -e "\n${YELLOW}开始完整版并发路由测试...${PLAIN}"
    else
        echo -e "\n${YELLOW}开始简洁版并发路由测试...${PLAIN}"
    fi

    # Create a task list
    rm -f /tmp/vps_nt_tasks.txt
    if [ "$rt_choice" == "2" ]; then
        for name in "${!complete_telecom[@]}"; do echo "run_nexttrace \"$name\" \"${complete_telecom[$name]}\"" >> /tmp/vps_nt_tasks.txt; done
        for name in "${!complete_unicom[@]}"; do echo "run_nexttrace \"$name\" \"${complete_unicom[$name]}\"" >> /tmp/vps_nt_tasks.txt; done
        for name in "${!complete_mobile[@]}"; do echo "run_nexttrace \"$name\" \"${complete_mobile[$name]}\"" >> /tmp/vps_nt_tasks.txt; done
    else
        for name in "${!concise_telecom[@]}"; do echo "run_nexttrace \"$name\" \"${concise_telecom[$name]}\"" >> /tmp/vps_nt_tasks.txt; done
        for name in "${!concise_unicom[@]}"; do echo "run_nexttrace \"$name\" \"${concise_unicom[$name]}\"" >> /tmp/vps_nt_tasks.txt; done
        for name in "${!concise_mobile[@]}"; do echo "run_nexttrace \"$name\" \"${concise_mobile[$name]}\"" >> /tmp/vps_nt_tasks.txt; done
    fi

    # Run tasks concurrently using xargs
    xargs -I {} -P 10 bash -c "{}" < /tmp/vps_nt_tasks.txt | sort

    rm -f /tmp/vps_nt_tasks.txt
    rm -f /tmp/nt_*.log
    echo -e "${SKYBLUE}================================================================${PLAIN}"
}

speed_test() {
    echo -e "\n${SKYBLUE}==================== 中国大陆节点测速 ====================${PLAIN}"
    if ! command -v speedtest &> /dev/null; then
        echo -e "${RED}未安装 speedtest-cli。跳过测速。${PLAIN}"
        return
    fi

    # Acceptance of Ookla license
    speedtest --accept-license --accept-gdpr > /dev/null 2>&1

    # 5 curated servers in China
    # 3633: Shanghai Telecom, 24447: Shanghai Unicom, 25637: Shanghai Mobile, 26352: Nanjing Telecom, 27594: Guangzhou Telecom
    local servers=(3633 24447 25637 26352 27594)
    local server_names=("上海电信" "上海联通" "上海移动" "南京电信" "广州电信")

    printf "%-15s | %-15s | %-15s | %-15s\n" "节点名称" "延迟 (Ping)" "下载速度" "上传速度"
    printf "%s\n" "----------------------------------------------------------------------"

    for i in "${!servers[@]}"; do
        local sid="${servers[$i]}"
        local sname="${server_names[$i]}"

        # We try to format output as json for easier parsing, if server is down, we handle it.
        # This reduces data compared to a full web test.
        local st_res
        st_res=$(speedtest -s "$sid" -f json 2>/dev/null)

        if [ -z "$st_res" ]; then
             printf "%-15s | %-15s | %-15s | %-15s\n" "$sname" "N/A" "N/A" "N/A"
             continue
        fi

        local ping
        ping=$(echo "$st_res" | jq -r '.ping.latency' | awk '{printf "%.2f ms", $1}')
        local dl
        dl=$(echo "$st_res" | jq -r '.download.bandwidth' | awk '{printf "%.2f Mbps", $1*8/1000000}')
        local ul
        ul=$(echo "$st_res" | jq -r '.upload.bandwidth' | awk '{printf "%.2f Mbps", $1*8/1000000}')

        printf "%-15s | %-15s | %-15s | %-15s\n" "$sname" "$ping" "$dl" "$ul"
    done

    echo -e "${SKYBLUE}=========================================================${PLAIN}"
}
show_menu() {
    echo -e "\n${GREEN}VPS 综合评测脚本${PLAIN}"
    echo -e "1. VPS 系统信息"
    echo -e "2. 磁盘速度与 IOPS 测试 (fio)"
    echo -e "3. 内存读写速度测试 (sysbench)"
    echo -e "4. 路由与延迟测试 (nexttrace)"
    echo -e "5. 中国大陆节点测速 (三网5节点)"
    echo -e "6. 流媒体解锁测试"
    echo -e "7. 运行所有核心测试 (1-6项)"
    echo -e "0. 退出脚本"
    echo -ne "\n${YELLOW}请输入选项数字 (0-7): ${PLAIN}"
    read -r choice

    case $choice in
        1) get_vps_info ;;
        2) disk_test ;;
        3) memory_test ;;
        4) routing_test ;;
        5) speed_test ;;
        6) streaming_test ;;
        7) run_all ;;
        0) echo "退出中..."; return 1 ;;
        *) echo -e "${RED}无效选项！请输入 0-7 之间的数字。${PLAIN}" ;;
    esac
    return 0
}


# Testing mode bypass loop if arguments are passed
streaming_test() {
    echo -e "\n${SKYBLUE}==================== 流媒体解锁测试 ====================${PLAIN}"
    echo -e "${YELLOW}正在下载并运行流媒体解锁检测脚本...${PLAIN}"
    bash <(curl -L -s check.unlock.media)
    echo -e "${SKYBLUE}=====================================================================${PLAIN}"
}

run_all() {
    clear
    get_vps_info
    disk_test
    memory_test
    echo "2" | routing_test # Force complete route test in full run
    speed_test
    streaming_test
    echo -e "\n${GREEN}所有测试已完成！${PLAIN}"
}
if [ "$1" == "--test" ]; then
    check_root
    check_dependencies
    get_vps_info
else
    # We will use normal mode in production
    check_root
    check_dependencies

    while true; do
        show_menu || break
        echo -e "\n按回车键返回主菜单..."
        read -r
        clear
    done
fi
