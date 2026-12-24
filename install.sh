#!/usr/bin/env bash
# 检测区
# -------------------------------------------------------------
# 检查系统
export LANG=en_US.UTF-8

# DNS resolver可配置化：通过环境变量RESOLVER自定义，默认1.1.1.1
DNS_RESOLVER="${RESOLVER:-1.1.1.1}"

# 服务安装根路径（提取为变量，方便未来迁移）
V2RAY_AGENT_BASE="/etc/v2ray-agent"

# 修复退格键在部分终端显示异常字符的问题
if [ -t 0 ]; then
    # 不强行覆盖终端 stty erase（FinalShell/PuTTY/Xshell 常发送 ^H），改为在 read 中启用 GNU Readline (-e) 统一兼容 ^H / ^? 与中文退格
if [[ -z "${LANG:-}" ]] && locale -a 2>/dev/null | grep -qiE '^C\.utf-?8$|^en_US\.utf-?8$'; then
    export LANG="$(locale -a 2>/dev/null | grep -iE '^C\.utf-?8$|^en_US\.utf-?8$' | head -n1)"
fi
fi

echoContent() {
    case $1 in
    # 红色
    "red")
        # shellcheck disable=SC2154
        ${echoType} "\033[31m${printN}$2 \033[0m"
        ;;
        # 天蓝色
    "skyBlue")
        ${echoType} "\033[1;36m${printN}$2 \033[0m"
        ;;
        # 绿色
    "green")
        ${echoType} "\033[32m${printN}$2 \033[0m"
        ;;
        # 白色
    "white")
        ${echoType} "\033[37m${printN}$2 \033[0m"
        ;;
    "magenta")
        ${echoType} "\033[35m${printN}$2 \033[0m"
        ;;
        # 黄色
    "yellow")
        ${echoType} "\033[33m${printN}$2 \033[0m"
        ;;
    esac
}

# 生成随机Reality short_id (8字节hex)
generateRandomShortId() {
    openssl rand -hex 8 2>/dev/null || head -c 8 /dev/urandom | xxd -p | tr -d '\n'
}

# 生成随机密码（16字节hex，32字符）
generateRandomPassword() {
    openssl rand -hex 16 2>/dev/null || head -c 16 /dev/urandom | xxd -p | tr -d '\n'
}

# 检查SELinux状态
checkCentosSELinux() {
    if command -v getenforce >/dev/null 2>&1 && [ "$(getenforce)" == "Enforcing" ]; then
        echoContent yellow "# 注意事项"
        echoContent yellow "检测到SELinux已开启，请手动关闭，教程如下"
        echoContent yellow "https://www.v2ray-agent.com/archives/1684115970026#centos-%E5%85%B3%E9%97%ADselinux"
        exit 0
    fi
}
checkSystem() {
    if [[ -n $(find /etc -name "redhat-release") ]] || grep </proc/version -q -i "centos"; then
        mkdir -p /etc/yum.repos.d

        if [[ -f "/etc/centos-release" ]]; then
            centosVersion=$(rpm -q centos-release | awk -F "[-]" '{print $3}' | awk -F "[.]" '{print $1}')

            if [[ -z "${centosVersion}" ]] && grep </etc/centos-release -q -i "release 8"; then
                centosVersion=8
            fi
        fi

        release="centos"
        installType='yum -y install'
        removeType='yum -y remove'
        #        upgrade="yum update -y --skip-broken"
        checkCentosSELinux
    elif { [[ -f "/etc/issue" ]] && grep -qi "Alpine" /etc/issue; } || { [[ -f "/proc/version" ]] && grep -qi "Alpine" /proc/version; }; then
        release="alpine"
        installType='apk add'
        upgrade="apk update"
        removeType='apk del'
        nginxConfigPath=/etc/nginx/http.d/
    elif { [[ -f "/etc/issue" ]] && grep -qi "debian" /etc/issue; } || { [[ -f "/proc/version" ]] && grep -qi "debian" /proc/version; } || { [[ -f "/etc/os-release" ]] && grep -qi "ID=debian" /etc/os-release; }; then
        release="debian"
        installType='apt -y install'
        upgrade="apt update"
        updateReleaseInfoChange='apt-get --allow-releaseinfo-change update'
        removeType='apt -y autoremove'

    elif { [[ -f "/etc/issue" ]] && grep -qi "ubuntu" /etc/issue; } || { [[ -f "/proc/version" ]] && grep -qi "ubuntu" /proc/version; }; then
        release="ubuntu"
        installType='apt -y install'
        upgrade="apt update"
        updateReleaseInfoChange='apt-get --allow-releaseinfo-change update'
        removeType='apt -y autoremove'
        if grep </etc/issue -q -i "16."; then
            release=
        fi
    fi

    if [[ -z ${release} ]]; then
        echoContent red "\n本脚本不支持此系统，请将下方日志反馈给开发者\n"
        echoContent yellow "$(cat /etc/issue)"
        echoContent yellow "$(cat /proc/version)"
        exit 0
    fi
}

# 检查CPU提供商
checkCPUVendor() {
    if [[ -n $(which uname) ]]; then
        if [[ "$(uname)" == "Linux" ]]; then
            case "$(uname -m)" in
            'amd64' | 'x86_64')
                xrayCoreCPUVendor="Xray-linux-64"
                #                v2rayCoreCPUVendor="v2ray-linux-64"
                warpRegCoreCPUVendor="main-linux-amd64"
                singBoxCoreCPUVendor="-linux-amd64"
                ;;
            'armv8' | 'aarch64')
                cpuVendor="arm"
                xrayCoreCPUVendor="Xray-linux-arm64-v8a"
                #                v2rayCoreCPUVendor="v2ray-linux-arm64-v8a"
                warpRegCoreCPUVendor="main-linux-arm64"
                singBoxCoreCPUVendor="-linux-arm64"
                ;;
            *)
                echo "  不支持此CPU架构--->"
                exit 1
                ;;
            esac
        fi
    else
        echoContent red "  无法识别此CPU架构，默认amd64、x86_64--->"
        xrayCoreCPUVendor="Xray-linux-64"
        #        v2rayCoreCPUVendor="v2ray-linux-64"
    fi
}

# 初始化全局变量
initVar() {
    installType='yum -y install'
    removeType='yum -y remove'
    upgrade="yum -y update"
    echoType='echo -e'  # 注意: 不要修改此值，存在命令注入风险
    #    sudoCMD=""

    # 核心支持的cpu版本
    xrayCoreCPUVendor=""
    warpRegCoreCPUVendor=""
    cpuVendor=""

    # 域名
    domain=
    # 安装总进度
    totalProgress=1

    # 1.xray-core安装
    # 2.v2ray-core 安装
    # 3.v2ray-core[xtls] 安装
    coreInstallType=

    # 核心安装path
    # coreInstallPath=

    # v2ctl Path
    ctlPath=
    # 1.全部安装
    # 2.个性化安装
    # v2rayAgentInstallType=

    # 当前的个性化安装方式 01234
    currentInstallProtocolType=

    # 当前alpn的顺序
    currentAlpn=

    # 前置类型
    frontingType=

    # 选择的个性化安装方式
    selectCustomInstallType=

    # v2ray-core、xray-core配置文件的路径
    configPath=

    # xray-core reality状态
    realityStatus=

    # sing-box配置文件路径
    singBoxConfigPath=

    # sing-box端口

    singBoxVLESSVisionPort=
    singBoxVLESSRealityVisionPort=
    singBoxVLESSRealityGRPCPort=
    singBoxHysteria2Port=
    singBoxTrojanPort=
    singBoxTuicPort=
    singBoxVLESSWSPort=

    # nginx订阅端口
    subscribePort=

    subscribeType=

    # sing-box reality serverName publicKey
    singBoxVLESSRealityGRPCServerName=
    singBoxVLESSRealityVisionServerName=
    singBoxVLESSRealityPublicKey=

    # xray-core reality serverName publicKey
    xrayVLESSRealityServerName=
    xrayVLESSRealityPort=
    xrayVLESSRealityXHTTPServerName=
    xrayVLESSRealityXHTTPort=
    #    xrayVLESSRealityPublicKey=

    #    interfaceName=
    # 端口跳跃
    portHoppingStart=
    portHoppingEnd=
    portHopping=

    hysteria2PortHoppingStart=
    hysteria2PortHoppingEnd=
    hysteria2PortHopping=

    #    tuicPortHoppingStart=
    #    tuicPortHoppingEnd=
    #    tuicPortHopping=

    # tuic配置文件路径
    #    tuicConfigPath=
    tuicAlgorithm=
    tuicPort=

    # 配置文件的path
    currentPath=

    # 配置文件的host
    currentHost=

    # 安装时选择的core类型
    selectCoreType=

    # 默认core版本
    #    v2rayCoreVersion=

    # 随机路径
    customPath=

    # centos version
    centosVersion=

    # UUID
    currentUUID=

    # clients
    currentClients=

    # previousClients
    #    previousClients=

    localIP=

    # 定时任务执行任务名称 RenewTLS-更新证书 UpdateGeo-更新geo文件
    cronName=$1

    # tls安装失败后尝试的次数
    installTLSCount=

    # BTPanel状态
    #	BTPanelStatus=
    # 宝塔域名
    btDomain=
    # nginx配置文件路径
    nginxConfigPath=/etc/nginx/conf.d/
    nginxStaticPath=/usr/share/nginx/html/

    # 是否为预览版
    prereleaseStatus=false

    # ssl类型
    sslType=
    # SSL CF API Token
    cfAPIToken=

    # ssl邮箱
    sslEmail=

    # 检查天数
    sslRenewalDays=90

    # dns ssl状态
    #    dnsSSLStatus=

    # dns tls domain
    dnsTLSDomain=
    ipType=

    # 该域名是否通过dns安装通配符证书
    #    installDNSACMEStatus=

    # 自定义端口
    customPort=

    # hysteria端口
    hysteriaPort=

    # hysteria协议
    #    hysteriaProtocol=

    # hysteria延迟
    #    hysteriaLag=

    # hysteria下行速度
    hysteria2ClientDownloadSpeed=

    # hysteria上行速度
    hysteria2ClientUploadSpeed=

    # Reality
    realityPrivateKey=
    realityServerName=
    realityDestDomain=

    # 端口状态
    #    isPortOpen=
    # 通配符域名状态
    #    wildcardDomainStatus=
    # 通过nginx检查的端口
    #    nginxIPort=

    # wget show progress
    wgetShowProgressStatus=

    # warp
    reservedWarpReg=
    publicKeyWarpReg=
    addressWarpReg=
    secretKeyWarpReg=

    # 上次安装配置状态
    lastInstallationConfig=

    # WARP状态标记
    warpRestartNeeded=false
}

# 读取tls证书详情
readAcmeTLS() {
    installedDNSAPIStatus=false
    local readAcmeDomain=""
    if [[ -n "${domain}" ]]; then
        readAcmeDomain="${domain}"
    elif [[ -n "${currentHost}" ]]; then
        readAcmeDomain="${currentHost}"
    fi

    if [[ -z "${readAcmeDomain}" ]]; then
        dnsTLSDomain=""
        return 0
    fi

    dnsTLSDomain=$(echo "${readAcmeDomain}" | awk -F "." '{if (NF > 2) {$1=""; print $0} else {print $0}}' | sed 's/^[[:space:]]*//' | sed 's/ /./g')
    if [[ -n "${dnsTLSDomain}" ]]; then
        # 注意：必须匹配字面量 '*.' 通配符证书文件，避免将普通二级/三级子域名证书误判为通配符证书
        if [[ -s "$HOME/.acme.sh/*.${dnsTLSDomain}_ecc/*.${dnsTLSDomain}.cer" ]] || [[ -s "$HOME/.acme.sh/*.${dnsTLSDomain}/*.${dnsTLSDomain}.cer" ]]; then
            installedDNSAPIStatus=true
        fi
    fi
}

# 读取默认自定义端口
readCustomPort() {
    if [[ -n "${configPath}" && -z "${realityStatus}" && "${coreInstallType}" == "1" ]]; then
        local port=
        port=$(jq -r .inbounds[0].port "${configPath}${frontingType}.json")
        if [[ "${port}" != "443" ]]; then
            customPort=${port}
        fi
    fi
}

# 读取nginx订阅端口
readNginxSubscribe() {
    subscribeType="https"
    subscribePort=""
    subscribeDomain=""
    if [[ -f "${nginxConfigPath}subscribe.conf" ]]; then
        if grep -qE "v2ray-agent|/s/\(" "${nginxConfigPath}subscribe.conf"; then
            subscribePort=$(grep -m1 -E '^[[:space:]]*listen[[:space:]]+[0-9]+' "${nginxConfigPath}subscribe.conf" | sed -E 's/.*listen[[:space:]]+([0-9]+).*/\1/')
            if [[ -z "${subscribePort}" ]]; then
                subscribePort=$(grep -m1 -E '^[[:space:]]*listen[[:space:]]+\[::\]:[0-9]+' "${nginxConfigPath}subscribe.conf" | sed -E 's/.*\[::\]:([0-9]+).*/\1/')
            fi
            subscribeDomain=$(grep -m1 -E '^[[:space:]]*server_name[[:space:]]+' "${nginxConfigPath}subscribe.conf" | awk '{print $2}' | tr -d ';' || true)
            if grep -qE '^[[:space:]]*listen[[:space:]].*\bssl\b' "${nginxConfigPath}subscribe.conf"; then
                subscribeType="https"
            else
                subscribeType="http"
            fi
        fi
    fi
}

# 检测安装方式
readInstallType() {
    coreInstallType=
    configPath=
    singBoxConfigPath=

    # 1.检测安装目录
    if [[ -d "${V2RAY_AGENT_BASE}" ]]; then
        if [[ -f "${V2RAY_AGENT_BASE}/xray/xray" ]]; then
            # 检测xray-core
            if [[ -d "${V2RAY_AGENT_BASE}/xray/conf" ]] && [[ -f "${V2RAY_AGENT_BASE}/xray/conf/07_VLESS_vision_reality_inbounds.json" ]]; then
                # xray-core (精简版仅保留 VLESS+Reality+Vision)
                configPath=${V2RAY_AGENT_BASE}/xray/conf/
                ctlPath=${V2RAY_AGENT_BASE}/xray/xray
                coreInstallType=1
                realityStatus=7
                if [[ -f "${V2RAY_AGENT_BASE}/sing-box/sing-box" ]] && [[ -f "${V2RAY_AGENT_BASE}/sing-box/conf/config/06_hysteria2_inbounds.json" || -f "${V2RAY_AGENT_BASE}/sing-box/conf/config/09_tuic_inbounds.json" || -f "${V2RAY_AGENT_BASE}/sing-box/conf/config/13_anytls_inbounds.json" || -f "${V2RAY_AGENT_BASE}/sing-box/conf/config/20_socks5_inbounds.json" ]]; then
                    singBoxConfigPath=${V2RAY_AGENT_BASE}/sing-box/conf/config/
                fi
            fi
        elif [[ -f "${V2RAY_AGENT_BASE}/sing-box/sing-box" && -f "${V2RAY_AGENT_BASE}/sing-box/conf/config.json" ]]; then
            # 检测sing-box
            ctlPath=${V2RAY_AGENT_BASE}/sing-box/sing-box
            coreInstallType=2
            configPath=${V2RAY_AGENT_BASE}/sing-box/conf/config/
            singBoxConfigPath=${V2RAY_AGENT_BASE}/sing-box/conf/config/
        fi
    fi
}

# 读取协议类型
readInstallProtocolType() {
    currentInstallProtocolType=
    frontingType=

    xrayVLESSRealityPort=
    xrayVLESSRealityServerName=

    xrayVLESSRealityXHTTPort=
    xrayVLESSRealityXHTTPServerName=

    #    currentRealityXHTTPPrivateKey=
    currentRealityXHTTPPublicKey=

    currentRealityPrivateKey=
    currentRealityPublicKey=

    currentRealityMldsa65Seed=
    currentRealityMldsa65Verify=

    singBoxVLESSVisionPort=
    singBoxHysteria2Port=
    singBoxTrojanPort=

    frontingTypeReality=
    singBoxVLESSRealityVisionPort=
    singBoxVLESSRealityVisionServerName=
    singBoxVLESSRealityGRPCPort=
    singBoxVLESSRealityGRPCServerName=
    singBoxAnyTLSPort=
    singBoxTuicPort=
    # singBoxNaivePort removed
    singBoxVMessWSPort=
    singBoxSocks5Port=

    while read -r row; do
        if echo "${row}" | grep -q VMess_WS_inbounds; then
            currentInstallProtocolType="${currentInstallProtocolType}3,"
            if [[ "${coreInstallType}" == "2" ]]; then
                frontingType=05_VMess_WS_inbounds
                singBoxVMessWSPort=$(jq .inbounds[0].listen_port "${row}.json")
            fi
        fi
        if echo "${row}" | grep -q hysteria2_inbounds; then
            currentInstallProtocolType="${currentInstallProtocolType}6,"
            if [[ "${coreInstallType}" == "2" ]]; then
                frontingType=06_hysteria2_inbounds
                singBoxHysteria2Port=$(jq .inbounds[0].listen_port "${row}.json")
            fi
        fi
        if echo "${row}" | grep -q VLESS_vision_reality_inbounds; then
            currentInstallProtocolType="${currentInstallProtocolType}7,"
            if [[ "${coreInstallType}" == "1" ]]; then
                xrayVLESSRealityServerName=$(jq -r .inbounds[1].streamSettings.realitySettings.serverNames[0] "${row}.json")
                realityServerName=${xrayVLESSRealityServerName}
                xrayVLESSRealityPort=$(jq -r .inbounds[0].port "${row}.json")

                realityDomainPort=$(jq -r .inbounds[1].streamSettings.realitySettings.target "${row}.json" | awk -F '[:]' '{print $2}')

                currentRealityPublicKey=$(jq -r .inbounds[1].streamSettings.realitySettings.publicKey "${row}.json")
                currentRealityPrivateKey=$(jq -r .inbounds[1].streamSettings.realitySettings.privateKey "${row}.json")

                currentRealityMldsa65Seed=$(jq -r .inbounds[1].streamSettings.realitySettings.mldsa65Seed "${row}.json")
                currentRealityMldsa65Verify=$(jq -r .inbounds[1].streamSettings.realitySettings.mldsa65Verify "${row}.json")

                frontingTypeReality=07_VLESS_vision_reality_inbounds

            elif [[ "${coreInstallType}" == "2" ]]; then
                frontingTypeReality=07_VLESS_vision_reality_inbounds
                singBoxVLESSRealityVisionPort=$(jq -r .inbounds[0].listen_port "${row}.json")
                singBoxVLESSRealityVisionServerName=$(jq -r .inbounds[0].tls.server_name "${row}.json")
                realityDomainPort=$(jq -r .inbounds[0].tls.reality.handshake.server_port "${row}.json")

                realityServerName=${singBoxVLESSRealityVisionServerName}
                if [[ -f "${configPath}reality_key" ]]; then
                    singBoxVLESSRealityPublicKey=$(grep "publicKey" <"${configPath}reality_key" | awk -F "[:]" '{print $2}')

                    currentRealityPrivateKey=$(jq -r .inbounds[0].tls.reality.private_key "${row}.json")
                    currentRealityPublicKey=$(grep "publicKey" <"${configPath}reality_key" | awk -F "[:]" '{print $2}')
                fi
            fi
        fi
        if echo "${row}" | grep -q tuic_inbounds; then
            currentInstallProtocolType="${currentInstallProtocolType}9,"
            if [[ "${coreInstallType}" == "2" ]]; then
                frontingType=09_tuic_inbounds
                singBoxTuicPort=$(jq .inbounds[0].listen_port "${row}.json")
            fi
        fi
        if echo "${row}" | grep -q anytls_inbounds; then
            currentInstallProtocolType="${currentInstallProtocolType}13,"
            if [[ "${coreInstallType}" == "2" ]]; then
                frontingType=13_anytls_inbounds
                singBoxAnyTLSPort=$(jq .inbounds[0].listen_port "${row}.json")
            fi
        fi
        if echo "${row}" | grep -q socks5_inbounds; then
            currentInstallProtocolType="${currentInstallProtocolType}20,"
            singBoxSocks5Port=$(jq .inbounds[0].listen_port "${row}.json")
        fi

    done < <(find ${configPath} -name "*inbounds.json" | sort | awk -F "[.]" '{print $1}')

    if [[ "${coreInstallType}" == "1" && -n "${singBoxConfigPath}" ]]; then
        if [[ -f "${singBoxConfigPath}06_hysteria2_inbounds.json" ]]; then
            currentInstallProtocolType="${currentInstallProtocolType}6,"
            singBoxHysteria2Port=$(jq .inbounds[0].listen_port "${singBoxConfigPath}06_hysteria2_inbounds.json")
        fi
        if [[ -f "${singBoxConfigPath}09_tuic_inbounds.json" ]]; then
            currentInstallProtocolType="${currentInstallProtocolType}9,"
            singBoxTuicPort=$(jq .inbounds[0].listen_port "${singBoxConfigPath}09_tuic_inbounds.json")
        fi
    fi
    if [[ "${currentInstallProtocolType:0:1}" != "," ]]; then
        currentInstallProtocolType=",${currentInstallProtocolType}"
    fi
}

# 检查是否安装宝塔
checkBTPanel() {
    if [[ -n $(pgrep -f "BT-Panel") ]]; then
        # 读取域名
        if [[ -d '/www/server/panel/vhost/cert/' && -n $(find /www/server/panel/vhost/cert/*/fullchain.pem) ]]; then
            if [[ -z "${currentHost}" ]]; then
                echoContent skyBlue "\n读取宝塔配置\n"

                find /www/server/panel/vhost/cert/*/fullchain.pem | awk -F "[/]" '{print $7}' | awk '{print NR""":"$0}'

                read -r -e -p "请输入编号选择:" selectBTDomain
            else
                selectBTDomain=$(find /www/server/panel/vhost/cert/*/fullchain.pem | awk -F "[/]" '{print $7}' | awk '{print NR""":"$0}' | grep "${currentHost}" | cut -d ":" -f 1)
            fi

            if [[ -n "${selectBTDomain}" ]]; then
                btDomain=$(find /www/server/panel/vhost/cert/*/fullchain.pem | awk -F "[/]" '{print $7}' | awk '{print NR""":"$0}' | grep -e "^${selectBTDomain}:" | cut -d ":" -f 2)

                if [[ -z "${btDomain}" ]]; then
                    echoContent red " ---> 选择错误，请重新选择"
                    checkBTPanel
                else
                    domain=${btDomain}
                    if [[ ! -f "${V2RAY_AGENT_BASE}/tls/${btDomain}.crt" && ! -f "${V2RAY_AGENT_BASE}/tls/${btDomain}.key" ]]; then
                        ln -s "/www/server/panel/vhost/cert/${btDomain}/fullchain.pem" "${V2RAY_AGENT_BASE}/tls/${btDomain}.crt"
                        ln -s "/www/server/panel/vhost/cert/${btDomain}/privkey.pem" "${V2RAY_AGENT_BASE}/tls/${btDomain}.key"
                    fi

                    nginxStaticPath="/www/wwwroot/${btDomain}/html/"

                    mkdir -p "/www/wwwroot/${btDomain}/html/"

                    if [[ -f "/www/wwwroot/${btDomain}/.user.ini" ]]; then
                        chattr -i "/www/wwwroot/${btDomain}/.user.ini"
                    fi
                    nginxConfigPath="/www/server/panel/vhost/nginx/"
                fi
            else
                echoContent red " ---> 选择错误，请重新选择"
                checkBTPanel
            fi
        fi
    fi
}
check1Panel() {
    if [[ -n $(pgrep -f "1panel") ]]; then
        # 读取域名
        if [[ -d '/opt/1panel/apps/openresty/openresty/www/sites/' && -n $(find /opt/1panel/apps/openresty/openresty/www/sites/*/ssl/fullchain.pem) ]]; then
            if [[ -z "${currentHost}" ]]; then
                echoContent skyBlue "\n读取1Panel配置\n"

                find /opt/1panel/apps/openresty/openresty/www/sites/*/ssl/fullchain.pem | awk -F "[/]" '{print $9}' | awk '{print NR""":"$0}'

                read -r -e -p "请输入编号选择:" selectBTDomain
            else
                selectBTDomain=$(find /opt/1panel/apps/openresty/openresty/www/sites/*/ssl/fullchain.pem | awk -F "[/]" '{print $9}' | awk '{print NR""":"$0}' | grep "${currentHost}" | cut -d ":" -f 1)
            fi

            if [[ -n "${selectBTDomain}" ]]; then
                btDomain=$(find /opt/1panel/apps/openresty/openresty/www/sites/*/ssl/fullchain.pem | awk -F "[/]" '{print $9}' | awk '{print NR""":"$0}' | grep "${selectBTDomain}:" | cut -d ":" -f 2)

                if [[ -z "${btDomain}" ]]; then
                    echoContent red " ---> 选择错误，请重新选择"
                    check1Panel
                else
                    domain=${btDomain}
                    if [[ ! -f "${V2RAY_AGENT_BASE}/tls/${btDomain}.crt" && ! -f "${V2RAY_AGENT_BASE}/tls/${btDomain}.key" ]]; then
                        ln -s "/opt/1panel/apps/openresty/openresty/www/sites/${btDomain}/ssl/fullchain.pem" "${V2RAY_AGENT_BASE}/tls/${btDomain}.crt"
                        ln -s "/opt/1panel/apps/openresty/openresty/www/sites/${btDomain}/ssl/privkey.pem" "${V2RAY_AGENT_BASE}/tls/${btDomain}.key"
                    fi

                    nginxStaticPath="/opt/1panel/apps/openresty/openresty/www/sites/${btDomain}/index/"
                fi
            else
                echoContent red " ---> 选择错误，请重新选择"
                check1Panel
            fi
        fi
    fi
}

# 检查防火墙
allowPort() {
    local type=$2
    if [[ -z "${type}" ]]; then
        type=tcp
    fi
    # 如果防火墙启动状态则添加相应的开放端口
    if command -v dpkg >/dev/null 2>&1 && dpkg -l | grep -q "^[[:space:]]*ii[[:space:]]\+ufw"; then
        if ufw status | grep -q "Status: active"; then
            if ! ufw status | grep -qE "^${1}/${type}[[:space:]]"; then
                sudo ufw allow "$1/${type}"
                checkUFWAllowPort "$1"
            fi
        fi
    elif systemctl status firewalld 2>/dev/null | grep -q "active (running)"; then
        local updateFirewalldStatus=
        if ! firewall-cmd --list-ports --permanent | tr ' ' '\n' | grep -qxF "${1}/${type}"; then
            updateFirewalldStatus=true
            local firewallPort=$1
            if echo "${firewallPort}" | grep -q ":"; then
                firewallPort=$(echo "${firewallPort}" | awk -F ":" '{print $1"-"$2}')
            fi
            firewall-cmd --zone=public --add-port="${firewallPort}/${type}" --permanent
            checkFirewalldAllowPort "${firewallPort}"
        fi

        if echo "${updateFirewalldStatus}" | grep -q "true"; then
            firewall-cmd --reload
        fi
    elif rc-update show 2>/dev/null | grep -q ufw; then
        if ufw status | grep -q "Status: active"; then
            if ! ufw status | grep -qE "^${1}/${type}[[:space:]]"; then
                sudo ufw allow "$1/${type}"
                checkUFWAllowPort "$1"
            fi
        fi
    elif dpkg -l | grep -q "^[[:space:]]*ii[[:space:]]\+netfilter-persistent" && systemctl status netfilter-persistent 2>/dev/null | grep -q "active (exited)"; then
        local updateFirewalldStatus=
        if ! iptables -L INPUT -n | grep -qF "allow $1/${type}(va)"; then
            updateFirewalldStatus=true
            # 首次操作前备份iptables规则
            if [[ ! -f "${V2RAY_AGENT_BASE}/backup_iptables_rules.bak" ]]; then
                iptables-save >"${V2RAY_AGENT_BASE}/backup_iptables_rules.bak" 2>/dev/null
            fi
            iptables -I INPUT -p "${type}" --dport "$1" -m comment --comment "allow $1/${type}(va)" -j ACCEPT
        fi

        if echo "${updateFirewalldStatus}" | grep -q "true"; then
            netfilter-persistent save
        fi
    fi
}
# 获取公网IP
getPublicIP() {
    local type=4
    if [[ -n "$1" ]]; then
        type=$1
    fi
    if [[ -n "${currentHost}" && -z "$1" ]] && [[ "${singBoxVLESSRealityVisionServerName}" == "${currentHost}" || "${singBoxVLESSRealityGRPCServerName}" == "${currentHost}" || "${xrayVLESSRealityServerName}" == "${currentHost}" ]]; then
        echo "${currentHost}"
    else
        local currentIP=
        currentIP=$(curl -s "-${type}" http://www.cloudflare.com/cdn-cgi/trace | grep "ip" | awk -F "[=]" '{print $2}')
        if [[ -z "${currentIP}" && -z "$1" ]]; then
            currentIP=$(curl -s "-6" http://www.cloudflare.com/cdn-cgi/trace | grep "ip" | awk -F "[=]" '{print $2}')
        fi
        echo "${currentIP}"
    fi

}

# 输出ufw端口开放状态
checkUFWAllowPort() {
    if ufw status | grep -q "$1"; then
        echoContent green " ---> $1端口开放成功"
    else
        echoContent red " ---> $1端口开放失败"
        exit 0
    fi
}

# 输出firewall-cmd端口开放状态
checkFirewalldAllowPort() {
    if firewall-cmd --list-ports --permanent | grep -q "$1"; then
        echoContent green " ---> $1端口开放成功"
    else
        echoContent red " ---> $1端口开放失败"
        exit 0
    fi
}

# 读取Tuic配置
readSingBoxConfig() {
    tuicPort=
    hysteriaPort=
    if [[ -n "${singBoxConfigPath}" ]]; then

        if [[ -f "${singBoxConfigPath}09_tuic_inbounds.json" ]]; then
            tuicPort=$(jq -r '.inbounds[0].listen_port' "${singBoxConfigPath}09_tuic_inbounds.json")
            tuicAlgorithm=$(jq -r '.inbounds[0].congestion_control' "${singBoxConfigPath}09_tuic_inbounds.json")
        fi
        if [[ -f "${singBoxConfigPath}06_hysteria2_inbounds.json" ]]; then
            hysteriaPort=$(jq -r '.inbounds[0].listen_port' "${singBoxConfigPath}06_hysteria2_inbounds.json")
            hysteria2ClientUploadSpeed=$(jq -r '.inbounds[0].up_mbps' "${singBoxConfigPath}06_hysteria2_inbounds.json")
            hysteria2ClientDownloadSpeed=$(jq -r '.inbounds[0].down_mbps' "${singBoxConfigPath}06_hysteria2_inbounds.json")
        fi
    fi
}

# 读取上次安装的配置
readLastInstallationConfig() {
    if [[ -n "${configPath}" ]]; then
        read -r -e -p "读取到上次安装的配置，是否使用 ？[y/n]:" lastInstallationConfigStatus
        if [[ "${lastInstallationConfigStatus}" == "y" ]]; then
            lastInstallationConfig=true
        fi
    fi
}
# 卸载 sing-box
unInstallSingBox() {
    local type=$1
    if [[ -n "${singBoxConfigPath}" ]]; then
        if grep -q 'tuic' <${V2RAY_AGENT_BASE}/sing-box/conf/config.json && [[ "${type}" == "tuic" ]]; then
            rm -f "${singBoxConfigPath}09_tuic_inbounds.json"
            echoContent green " ---> 删除sing-box tuic配置成功"
        fi

        if grep -q 'hysteria2' <${V2RAY_AGENT_BASE}/sing-box/conf/config.json && [[ "${type}" == "hysteria2" ]]; then
            rm -f "${singBoxConfigPath}06_hysteria2_inbounds.json"
            echoContent green " ---> 删除sing-box hysteria2配置成功"
        fi
        if [[ -z "${type}" ]]; then
            rm -f "${singBoxConfigPath}config.json"
        fi
    fi

    readInstallType

    if [[ -n "${singBoxConfigPath}" ]]; then
        echoContent yellow " ---> 检测到有其他配置，保留sing-box核心"
        handleSingBox stop
        handleSingBox start
    else
        handleSingBox stop
        rm -f /etc/systemd/system/sing-box.service
        rm -rf ${V2RAY_AGENT_BASE}/sing-box/*
        echoContent green " ---> sing-box 卸载完成"
    fi
}

# ==================== 双证书模式（自签默认 / ACME 正式域名证书，可随时互切） ====================
_certModeFile="${V2RAY_AGENT_BASE}/tls/cert_mode"
_selfSignedSNIFile="${V2RAY_AGENT_BASE}/tls/selfsigned_sni"
_selfSignedCert="${V2RAY_AGENT_BASE}/tls/selfsigned.crt"
_selfSignedKey="${V2RAY_AGENT_BASE}/tls/selfsigned.key"

_readCertMode() {
    certMode="acme"
    selfSignedSNI="www.bing.com"
    if [[ -f "${_selfSignedSNIFile}" ]]; then
        local _rawSni
        _rawSni=$(head -1 "${_selfSignedSNIFile}" 2>/dev/null | tr -d '[:space:]')
        if [[ -n "${_rawSni}" ]]; then
            selfSignedSNI="${_rawSni}"
        fi
    fi
    if [[ -f "${_certModeFile}" ]]; then
        local _rawMode
        _rawMode=$(head -1 "${_certModeFile}" 2>/dev/null | tr -d '[:space:]')
        if [[ "${_rawMode}" == "selfsigned" || "${_rawMode}" == "acme" ]]; then
            certMode="${_rawMode}"
            return 0
        fi
    fi
    if [[ -s "${_selfSignedCert}" && -s "${_selfSignedKey}" ]]; then
        certMode="selfsigned"
    fi
}

_generateSelfSignedCert() {
    local _sni="${1:-}"
    if [[ -z "${_sni}" ]]; then
        _sni="www.bing.com"
    fi
    mkdir -p "${V2RAY_AGENT_BASE}/tls" >/dev/null 2>&1
    if ! openssl ecparam -genkey -name prime256v1 -out "${_selfSignedKey}" 2>/dev/null; then
        echoContent red " ---> 生成自签私钥失败"
        return 1
    fi
    if ! openssl req -new -x509 -days 3650 -key "${_selfSignedKey}" -out "${_selfSignedCert}" \
        -subj "/CN=${_sni}" -addext "subjectAltName=DNS:${_sni}" >/dev/null 2>&1; then
        # 兼容极老 OpenSSL（无 -addext 参数）
        if ! openssl req -new -x509 -days 3650 -key "${_selfSignedKey}" -out "${_selfSignedCert}" \
            -subj "/CN=${_sni}" >/dev/null 2>&1; then
            echoContent red " ---> 生成自签证书失败"
            rm -f "${_selfSignedKey}" "${_selfSignedCert}" >/dev/null 2>&1
            return 1
        fi
    fi
    chmod 600 "${_selfSignedKey}"
    chmod 644 "${_selfSignedCert}"
    printf '%s\n' "selfsigned" >"${_certModeFile}"
    printf '%s\n' "${_sni}" >"${_selfSignedSNIFile}"
    certMode="selfsigned"
    selfSignedSNI="${_sni}"
    domain="${_sni}"
    currentHost="${_sni}"
    echoContent green " ---> 自签证书生成成功（10 年有效期，SNI=${_sni}，免域名 / 免 Token / 免 80 端口）"
    return 0
}

_selectCertMode() {
    echoContent skyBlue "\n请选择 TLS 证书模式（用于 Hysteria2 / TUIC / AnyTLS / 直连 VMess+TLS+WS）"
    echoContent red "=============================================================="
    echoContent yellow "1. 自签证书（默认，免域名 / 免 Token / 免 80 端口，秒级生成，即装即用）"
    echoContent yellow "2. ACME 正式域名证书（需自有域名，支持 80 端口 standalone / DNS API，严格 TLS）"
    echoContent red "=============================================================="
    local _cmChoice=""
    read -r -e -p "请选择 [默认1]:" _cmChoice
    case "${_cmChoice}" in
    2)
        _selectedCertMode="acme"
        echoContent yellow " ---> 已选择：ACME 正式域名证书（申请失败时可一键回退到自签证书）"
        ;;
    ""|1)
        _selectedCertMode="selfsigned"
        echoContent green " ---> 已选择：自签证书模式（免域名 / 免 Token / 免 80 端口）"
        ;;
    *)
        echoContent yellow " ---> 未识别选项，默认使用自签证书模式"
        _selectedCertMode="selfsigned"
        ;;
    esac
}

# 将当前选定的证书热应用到所有启用 TLS 的 sing-box 入站并校验重载
_applyCertToSingBoxInbounds() {
    local _certPath="$1"
    local _keyPath="$2"
    local _sni="$3"
    local _sbDir="${V2RAY_AGENT_BASE}/sing-box/conf/config"
    if [[ ! -d "${_sbDir}" ]]; then
        return 0
    fi
    local _f _updated=false
    for _f in "${_sbDir}/05_VMess_WS_inbounds.json" "${_sbDir}/06_hysteria2_inbounds.json" "${_sbDir}/09_tuic_inbounds.json" "${_sbDir}/13_anytls_inbounds.json"; do
        if [[ -f "${_f}" ]] && jq -e '.inbounds[0].tls.enabled == true' "${_f}" >/dev/null 2>&1; then
            local _tmpJson
            _tmpJson=$(jq --arg c "${_certPath}" --arg k "${_keyPath}" --arg s "${_sni}" \
                '.inbounds[0].tls.certificate_path = $c | .inbounds[0].tls.key_path = $k | .inbounds[0].tls.server_name = $s' "${_f}")
            if [[ -n "${_tmpJson}" ]]; then
                printf '%s\n' "${_tmpJson}" >"${_f}"
                _updated=true
            fi
        fi
    done
    if [[ "${_updated}" == "true" ]]; then
        singBoxMergeConfig
        if ! "${V2RAY_AGENT_BASE}/sing-box/sing-box" check -c "${V2RAY_AGENT_BASE}/sing-box/conf/config.json" >/dev/null 2>&1; then
            echoContent red " ---> [校验失败] 更新证书后 sing-box 配置校验未通过"
            return 1
        fi
        handleSingBox stop
        handleSingBox start
        echoContent green " ---> 已将新证书应用到所有 TLS 入站并重启 sing-box（请重新查看账号 [7 -> 1] 获取最新链接）"
    fi
    return 0
}

# ==================== Cloudflare Argo 双隧道（默认临时免 Token，可选固定隧道，支持共存） ====================
_argoDir="${V2RAY_AGENT_BASE}/argo"
_argoBin="${_argoDir}/cloudflared"
_argoLog="${_argoDir}/argo.log"
_argoServiceName="v2ray-agent-argo"
_argoServiceFile="/etc/systemd/system/${_argoServiceName}.service"
_argoFixedLog="${_argoDir}/argo_fixed.log"
_argoFixedEnv="${_argoDir}/fixed.env"
_argoFixedDomainFile="${_argoDir}/fixed_domain"
_argoFixedServiceName="v2ray-agent-argo-fixed"
_argoFixedServiceFile="/etc/systemd/system/${_argoFixedServiceName}.service"

# 读取当前 Argo 双隧道状态
_readArgoState() {
    argoMode=
    argoPort=
    argoDomain=
    argoFixedDomain=
    if [[ -f "${_argoDir}/mode" ]]; then
        argoMode=$(head -1 "${_argoDir}/mode" 2>/dev/null | tr -d '[:space:]')
    fi
    if [[ -f "${_argoDir}/port" ]]; then
        argoPort=$(head -1 "${_argoDir}/port" 2>/dev/null | tr -d '[:space:]')
    fi
    if [[ -f "${_argoDir}/domain" ]]; then
        local _rawDomain
        _rawDomain=$(head -1 "${_argoDir}/domain" 2>/dev/null | tr -d '[:space:]')
        if [[ "${_rawDomain}" =~ ^[a-zA-Z0-9-]+\.trycloudflare\.com$ ]] && [[ "${_rawDomain}" != "api.trycloudflare.com" ]]; then
            argoDomain="${_rawDomain}"
        fi
    fi
    if [[ -f "${_argoFixedDomainFile}" ]]; then
        local _rawFixed
        _rawFixed=$(head -1 "${_argoFixedDomainFile}" 2>/dev/null | tr -d '[:space:]')
        if [[ "${_rawFixed}" =~ ^[a-zA-Z0-9.-]+\.[a-zA-Z]{2,}$ ]]; then
            argoFixedDomain="${_rawFixed}"
        fi
    fi
}

# 检查文件目录以及path路径
readConfigHostPathUUID() {
    currentPath=
    currentDefaultPort=
    currentUUID=
    currentClients=
    currentHost=
    currentPort=
    currentCDNAddress=
    singBoxVMessWSPath=
    argoMode=
    argoPort=
    argoDomain=
    _readArgoState

    if [[ "${coreInstallType}" == "1" ]]; then

        # 安装
        if [[ -n "${frontingType}" ]]; then
            currentHost=$(jq -r .inbounds[0].streamSettings.tlsSettings.certificates[0].certificateFile ${configPath}${frontingType}.json | awk -F '[t][l][s][/]' '{print $2}' | awk -F '[.][c][r][t]' '{print $1}')

            currentPort=$(jq .inbounds[0].port ${configPath}${frontingType}.json)

            local defaultPortFile=
            defaultPortFile=$(find ${configPath}* | grep "default")

            if [[ -n "${defaultPortFile}" ]]; then
                currentDefaultPort=$(echo "${defaultPortFile}" | awk -F [_] '{print $4}')
            else
                currentDefaultPort=$(jq -r .inbounds[0].port ${configPath}${frontingType}.json)
            fi
            currentUUID=$(jq -r .inbounds[0].settings.clients[0].id ${configPath}${frontingType}.json)
            currentClients=$(jq -r .inbounds[0].settings.clients ${configPath}${frontingType}.json)
        fi

        # reality
        if [[ "${currentInstallProtocolType}" == *,7,* ]]; then

            currentClients=$(jq -r .inbounds[1].settings.clients ${configPath}07_VLESS_vision_reality_inbounds.json)
            currentUUID=$(jq -r .inbounds[1].settings.clients[0].id ${configPath}07_VLESS_vision_reality_inbounds.json)
            xrayVLESSRealityVisionPort=$(jq -r .inbounds[0].port ${configPath}07_VLESS_vision_reality_inbounds.json)
            if [[ "${currentPort}" == "${xrayVLESSRealityVisionPort}" ]]; then
                xrayVLESSRealityVisionPort="${currentDefaultPort}"
            fi
        fi
    elif [[ "${coreInstallType}" == "2" ]]; then
        if [[ -n "${frontingType}" ]]; then
            currentHost=$(jq -r '.inbounds[0].tls.server_name // empty' "${configPath}${frontingType}.json")
            if [[ -z "${currentHost}" && "${frontingType}" == "05_VMess_WS_inbounds" && -n "${argoDomain}" ]]; then
                currentHost="${argoDomain}"
            fi
        fi
        # 优先从含 uuid 字段的入站读取用户列表，避免 13_anytls_inbounds.json 的 password 覆盖原有用户 UUID
        local _clientSrc=""
        local _candFile
        for _candFile in "05_VMess_WS_inbounds.json" "07_VLESS_vision_reality_inbounds.json" "09_tuic_inbounds.json" "06_hysteria2_inbounds.json" "13_anytls_inbounds.json"; do
            if [[ -f "${configPath}${_candFile}" ]]; then
                _clientSrc="${configPath}${_candFile}"
                break
            fi
        done
        if [[ -n "${_clientSrc}" ]]; then
            currentUUID=$(jq -r '.inbounds[0].users[0].uuid // .inbounds[0].users[0].password // empty' "${_clientSrc}")
            currentClients=$(jq -r '.inbounds[0].users // []' "${_clientSrc}")
        fi
    fi

    # 读取path（精简版仅保留 VMess+WS）
    if [[ "${coreInstallType}" == "2" && -f "${singBoxConfigPath}05_VMess_WS_inbounds.json" ]]; then
        singBoxVMessWSPath=$(jq -r '.inbounds[0].transport.path // empty' "${singBoxConfigPath}05_VMess_WS_inbounds.json")
        currentPath=$(echo "${singBoxVMessWSPath}" | awk -F "[/]" '{print $2}')
    fi
    if [[ -f "${V2RAY_AGENT_BASE}/cdn" ]] && [[ -n "$(head -1 ${V2RAY_AGENT_BASE}/cdn)" ]]; then
        currentCDNAddress=$(head -1 ${V2RAY_AGENT_BASE}/cdn)
    else
        currentCDNAddress="${currentHost}"
    fi
}

# 状态展示
showInstallStatus() {
    if [[ -n "${coreInstallType}" ]]; then
        if [[ "${coreInstallType}" == 1 ]]; then
            if [[ -n $(pgrep -f "xray/xray") ]]; then
                echoContent yellow "\n核心: Xray-core[运行中]"
            else
                echoContent yellow "\n核心: Xray-core[未运行]"
            fi

        elif [[ "${coreInstallType}" == 2 ]]; then
            if [[ -n $(pgrep -f "sing-box/sing-box") ]]; then
                echoContent yellow "\n核心: sing-box[运行中]"
            else
                echoContent yellow "\n核心: sing-box[未运行]"
            fi
        fi
        # 读取协议类型
        readInstallProtocolType

        if [[ -n ${currentInstallProtocolType} ]]; then
            echoContent yellow "已安装协议: \c"
        fi
        if [[ "${currentInstallProtocolType}" == *,3,* ]]; then
            _readArgoState
            local _wsTlsEnabled="false"
            if [[ -f "${configPath}05_VMess_WS_inbounds.json" ]]; then
                _wsTlsEnabled=$(jq -r '.inbounds[0].tls.enabled // false' "${configPath}05_VMess_WS_inbounds.json" 2>/dev/null || echo "false")
            fi
            if [[ "${argoMode}" == "quick" ]]; then
                echoContent yellow "VMess+WS[Argo临时] \c"
            elif [[ "${_wsTlsEnabled}" != "true" ]]; then
                echoContent yellow "VMess+WS[Argo已停] \c"
            else
                echoContent yellow "VMess+WS[TLS] \c"
            fi
        fi
        if [[ "${currentInstallProtocolType}" == *,6,* ]]; then
            echoContent yellow "Hysteria2 \c"
        fi
        if [[ "${currentInstallProtocolType}" == *,7,* ]]; then
            echoContent yellow "VLESS+Reality+Vision \c"
        fi
        if [[ "${currentInstallProtocolType}" == *,9,* ]]; then
            echoContent yellow "Tuic \c"
        fi
        if [[ "${currentInstallProtocolType}" == *,13,* ]]; then
            echoContent yellow "AnyTLS \c"
        fi
        _readCertMode
        if [[ "${certMode}" == "selfsigned" ]]; then
            echoContent yellow "\n证书模式: 自签(${selfSignedSNI}) [免域名/可随时在菜单9切ACME]"
        elif [[ -n "${currentHost}" ]]; then
            echoContent green "\n证书模式: ACME(${currentHost})"
        fi
        if [[ -f "${V2RAY_AGENT_BASE}/argo/mode" ]] && [[ "$(head -1 "${V2RAY_AGENT_BASE}/argo/mode" 2>/dev/null)" == "quick" ]]; then
            if systemctl is-active --quiet v2ray-agent-argo 2>/dev/null; then
                echoContent green "Argo临时隧道: [运行中] $(head -1 "${V2RAY_AGENT_BASE}/argo/domain" 2>/dev/null)"
            else
                echoContent yellow "Argo临时隧道: [未运行]"
            fi
        fi
        if [[ -f "${_argoFixedDomainFile}" ]]; then
            if systemctl is-active --quiet "${_argoFixedServiceName}" 2>/dev/null; then
                echoContent green "Argo固定隧道: [运行中] $(head -1 "${_argoFixedDomainFile}" 2>/dev/null)"
            else
                echoContent yellow "Argo固定隧道: [未运行] $(head -1 "${_argoFixedDomainFile}" 2>/dev/null)"
            fi
        fi
    fi
}

# 清理旧残留
cleanUp() {
    if [[ "$1" == "xrayDel" ]]; then
        if [[ -f "${V2RAY_AGENT_BASE}/xray/xray" || -f /etc/systemd/system/xray.service ]]; then
            handleXray stop
        fi
        rm -rf "${V2RAY_AGENT_BASE}/xray/"*
    elif [[ "$1" == "singBoxDel" ]]; then
        if [[ -f "${V2RAY_AGENT_BASE}/sing-box/sing-box" || -f /etc/systemd/system/sing-box.service ]]; then
            handleSingBox stop
        fi
        rm -rf "${V2RAY_AGENT_BASE}/sing-box/conf/config.json" >/dev/null 2>&1
        rm -rf "${V2RAY_AGENT_BASE}/sing-box/conf/config/"* >/dev/null 2>&1
    fi
}
initVar "$1"
checkSystem
checkCPUVendor

readInstallType
readInstallProtocolType
readConfigHostPathUUID
readCustomPort
readSingBoxConfig
# -------------------------------------------------------------

# 初始化安装目录
mkdirTools() {
    mkdir -p ${V2RAY_AGENT_BASE}/tls
    mkdir -p ${V2RAY_AGENT_BASE}/subscribe_local/default
    mkdir -p ${V2RAY_AGENT_BASE}/subscribe_local/clashMeta

    mkdir -p ${V2RAY_AGENT_BASE}/subscribe_remote/default
    mkdir -p ${V2RAY_AGENT_BASE}/subscribe_remote/clashMeta

    mkdir -p ${V2RAY_AGENT_BASE}/subscribe/default
    mkdir -p ${V2RAY_AGENT_BASE}/subscribe/clashMetaProfiles
    mkdir -p ${V2RAY_AGENT_BASE}/subscribe/clashMeta

    mkdir -p ${V2RAY_AGENT_BASE}/subscribe/sing-box
    mkdir -p ${V2RAY_AGENT_BASE}/subscribe/sing-box_profiles
    mkdir -p ${V2RAY_AGENT_BASE}/subscribe_local/sing-box

    mkdir -p ${V2RAY_AGENT_BASE}/xray/conf
    mkdir -p ${V2RAY_AGENT_BASE}/xray/reality_scan
    mkdir -p ${V2RAY_AGENT_BASE}/xray/tmp
    mkdir -p /etc/systemd/system/
    mkdir -p /tmp/v2ray-agent-tls/

    mkdir -p ${V2RAY_AGENT_BASE}/warp

    mkdir -p ${V2RAY_AGENT_BASE}/sing-box/conf/config

    mkdir -p /usr/share/nginx/html/
}
# 检测root
checkRoot() {
    if [ "$(id -u)" -ne 0 ]; then
        #        sudoCMD="sudo"
        echo "检测到非 Root 用户，将使用 sudo 执行命令..."
    fi
}
# 安装工具包
installTools() {
    echoContent skyBlue "\n进度  $1/${totalProgress} : 安装工具"
    # 修复ubuntu个别系统问题
    if [[ "${release}" == "ubuntu" ]]; then
        dpkg --configure -a
    fi

    # 等待dpkg/apt锁释放，而非强制终止（避免损坏包数据库）
    local _dpkg_lock="/var/lib/dpkg/lock-frontend"
    local _lock_wait=0
    while fuser "$_dpkg_lock" >/dev/null 2>&1; do
        if [[ ${_lock_wait} -ge 120 ]]; then
            echoContent yellow " ---> dpkg锁等待超时(120s)，可能存在僵尸进程"
            echoContent yellow " ---> 如确认无其他安装进程，可手动执行: rm -f /var/lib/dpkg/lock-frontend /var/lib/dpkg/lock"
            break
        fi
        echoContent yellow " ---> 检测到apt/dpkg正在运行，等待锁释放... (${_lock_wait}s)"
        sleep 5
        ((_lock_wait += 5))
    done

    echoContent green " ---> 检查、安装更新【新机器会很慢，如长时间无反应，请手动停止后重新执行】"

    if [[ "${release}" != "centos" ]]; then
        echoContent yellow " ---> 正在更新软件源索引 (${upgrade})，请稍候..."
        ${upgrade} >${V2RAY_AGENT_BASE}/install.log 2>&1
    fi

    if grep <"${V2RAY_AGENT_BASE}/install.log" -q "changed"; then
        ${updateReleaseInfoChange} >/dev/null 2>&1
    fi

    if [[ "${release}" == "centos" ]]; then
        rm -rf /var/run/yum.pid
        ${installType} epel-release >/dev/null 2>&1
    fi

    if ! sudo --version >/dev/null 2>&1; then
        echoContent green " ---> 安装sudo"
        ${installType} sudo >/dev/null 2>&1
    fi

    if ! wget --help >/dev/null 2>&1; then
        echoContent green " ---> 安装wget"
        ${installType} wget >/dev/null 2>&1
    fi

    #    if ! command -v netfilter-persistent >/dev/null 2>&1; then
    #        if [[ "${release}" != "centos" ]]; then
    #            echoContent green " ---> 安装iptables"
    #            echo "iptables-persistent iptables-persistent/autosave_v4 boolean true" | sudo debconf-set-selections
    #            echo "iptables-persistent iptables-persistent/autosave_v6 boolean true" | sudo debconf-set-selections
    #            ${installType} iptables-persistent >/dev/null 2>&1
    #        fi
    #    fi

    if ! curl --help >/dev/null 2>&1; then
        echoContent green " ---> 安装curl"
        ${installType} curl >/dev/null 2>&1
    fi

    if ! unzip >/dev/null 2>&1; then
        echoContent green " ---> 安装unzip"
        ${installType} unzip >/dev/null 2>&1
    fi

    if ! socat -h >/dev/null 2>&1; then
        echoContent green " ---> 安装socat"
        ${installType} socat >/dev/null 2>&1
    fi

    if ! tar --help >/dev/null 2>&1; then
        echoContent green " ---> 安装tar"
        ${installType} tar >/dev/null 2>&1
    fi

    if ! crontab -l >/dev/null 2>&1; then
        echoContent green " ---> 安装crontabs"
        if [[ "${release}" == "ubuntu" || "${release}" == "debian" ]]; then
            ${installType} cron >/dev/null 2>&1
        else
            ${installType} crontabs >/dev/null 2>&1
        fi
    fi
    if ! jq --help >/dev/null 2>&1; then
        echoContent green " ---> 安装jq"
        ${installType} jq >/dev/null 2>&1
    fi

    if ! command -v ld >/dev/null 2>&1; then
        echoContent green " ---> 安装binutils"
        ${installType} binutils >/dev/null 2>&1
    fi

    if ! openssl help >/dev/null 2>&1; then
        echoContent green " ---> 安装openssl"
        ${installType} openssl >/dev/null 2>&1
    fi

    if ! ping6 --help >/dev/null 2>&1; then
        echoContent green " ---> 安装ping6"
        ${installType} inetutils-ping >/dev/null 2>&1
    fi

    if ! qrencode --help >/dev/null 2>&1; then
        echoContent green " ---> 安装qrencode"
        ${installType} qrencode >/dev/null 2>&1
    fi

    if ! command -v lsb_release >/dev/null 2>&1; then
        if [[ "${release}" == "ubuntu" || "${release}" == "debian" ]]; then
            ${installType} lsb-release >/dev/null 2>&1
        elif [[ "${release}" == "centos" ]]; then
            ${installType} redhat-lsb-core >/dev/null 2>&1
        else
            ${installType} lsb-release >/dev/null 2>&1
        fi
    fi

    if ! lsof -h >/dev/null 2>&1; then
        echoContent green " ---> 安装lsof"
        ${installType} lsof >/dev/null 2>&1
    fi

    if ! dig -h >/dev/null 2>&1; then
        echoContent green " ---> 安装dig"
        if echo "${installType}" | grep -qw "apt"; then
            ${installType} dnsutils >/dev/null 2>&1
        elif echo "${installType}" | grep -qw "yum"; then
            ${installType} bind-utils >/dev/null 2>&1
        elif echo "${installType}" | grep -qw "apk"; then
            ${installType} bind-tools >/dev/null 2>&1
        fi
    fi

    # 精简五协议版（VMess+TLS+WS[CF] / VLESS+Reality+Vision / Hysteria2 / TUIC / AnyTLS）均不依赖 Nginx
    echoContent green " ---> 核心五协议无需依赖Nginx，跳过安装（如后续开启订阅服务将按需安装）"

    #    if ! command -v semanage >/dev/null 2>&1 && [[ "${release}" == "centos" ]]; then
    #        if command -v getenforce >/dev/null 2>&1 && [ "$(getenforce)" == "Enforcing" ]; then
    #            if [[ "${centosVersion}" == "7" ]]; then
    #                policyCoreUtils="policycoreutils-python"
    #            elif [[ "${centosVersion}" == "8" || "${centosVersion}" == "9" || "${centosVersion}" == "10" ]]; then
    #                policyCoreUtils="policycoreutils-python-utils"
    #            fi
    #            echoContent green " ---> 安装semanage"
    #
    #            if [[ -n "${policyCoreUtils}" ]]; then
    #                ${installType} bash-completion >/dev/null 2>&1
    #                ${installType} ${policyCoreUtils} >/dev/null 2>&1
    #            fi
    #            if [[ -n $(which semanage) ]]; then
    #                semanage port -a -t http_port_t -p tcp 31300
    #            fi
    #        fi
    #    fi

    if [[ "${selectCustomInstallType}" == ",7," ]] || [[ "${selectCustomInstallType}" == "7" ]] || [[ "${_skipAcmeInstall}" == "true" ]]; then
        echoContent green " ---> 当前所选协议无需TLS证书，跳过安装acme.sh"
    else
        if [[ ! -d "$HOME/.acme.sh" ]] || [[ -d "$HOME/.acme.sh" && -z $(find "$HOME/.acme.sh/acme.sh") ]]; then
            echoContent green " ---> 安装acme.sh"
            # 先下载再验证再执行，避免 curl|sh 风险
            curl -s https://get.acme.sh -o /tmp/acme.sh.install.tmp >/dev/null 2>&1
            if [[ ! -s /tmp/acme.sh.install.tmp ]]; then
                echoContent red "  acme.sh下载失败--->"
                exit 0
            fi
            # 基本脚本头验证
            if ! head -1 /tmp/acme.sh.install.tmp | grep -q '#!/'; then
                echoContent red "  acme.sh下载内容异常，可能被篡改--->"
                rm -f /tmp/acme.sh.install.tmp
                exit 0
            fi
            sh /tmp/acme.sh.install.tmp >${V2RAY_AGENT_BASE}/tls/acme.log 2>&1
            rm -f /tmp/acme.sh.install.tmp

            if [[ ! -d "$HOME/.acme.sh" ]] || [[ -z $(find "$HOME/.acme.sh/acme.sh") ]]; then
                echoContent red "  acme安装失败--->"
                tail -n 100 ${V2RAY_AGENT_BASE}/tls/acme.log
                echoContent yellow "错误排查:"
                echoContent red "  1.获取Github文件失败，请等待Github恢复后尝试，恢复进度可查看 [https://www.githubstatus.com/]"
                echoContent red "  2.acme.sh脚本出现bug，可查看[https://github.com/acmesh-official/acme.sh] issues"
                echoContent red "  3.如纯IPv6机器，请设置NAT64,可执行下方命令，如果添加下方命令还是不可用，请尝试更换其他NAT64"
                echoContent skyBlue "  sed -i \"1i\\\nameserver 2a00:1098:2b::1\\\nnameserver 2a00:1098:2c::1\\\nnameserver 2a01:4f8:c2c:123f::1\\\nnameserver 2a01:4f9:c010:3f02::1\" /etc/resolv.conf"
                exit 0
            fi
        fi
    fi

}
# 开机启动
bootStartup() {
    local serviceName=$1
    if [[ "${release}" == "alpine" ]]; then
        rc-update add "${serviceName}" default
    else
        systemctl daemon-reload
        systemctl enable "${serviceName}"
    fi
}
# 安装Nginx
installNginxTools() {

    if [[ "${release}" == "debian" ]]; then
        sudo apt install gnupg2 ca-certificates lsb-release -y >/dev/null 2>&1
        echo "deb http://nginx.org/packages/mainline/debian $(lsb_release -cs) nginx" | sudo tee /etc/apt/sources.list.d/nginx.list >/dev/null 2>&1
        echo -e "Package: *\nPin: origin nginx.org\nPin: release o=nginx\nPin-Priority: 900\n" | sudo tee /etc/apt/preferences.d/99nginx >/dev/null 2>&1
        curl -o /tmp/nginx_signing.key https://nginx.org/keys/nginx_signing.key >/dev/null 2>&1
        # gpg --dry-run --quiet --import --import-options import-show /tmp/nginx_signing.key
        sudo mv /tmp/nginx_signing.key /etc/apt/trusted.gpg.d/nginx_signing.asc
        sudo apt update >/dev/null 2>&1

    elif [[ "${release}" == "ubuntu" ]]; then
        sudo apt install gnupg2 ca-certificates lsb-release -y >/dev/null 2>&1
        echo "deb http://nginx.org/packages/mainline/ubuntu $(lsb_release -cs) nginx" | sudo tee /etc/apt/sources.list.d/nginx.list >/dev/null 2>&1
        echo -e "Package: *\nPin: origin nginx.org\nPin: release o=nginx\nPin-Priority: 900\n" | sudo tee /etc/apt/preferences.d/99nginx >/dev/null 2>&1
        curl -o /tmp/nginx_signing.key https://nginx.org/keys/nginx_signing.key >/dev/null 2>&1
        # gpg --dry-run --quiet --import --import-options import-show /tmp/nginx_signing.key
        sudo mv /tmp/nginx_signing.key /etc/apt/trusted.gpg.d/nginx_signing.asc
        sudo apt update >/dev/null 2>&1

    elif [[ "${release}" == "centos" ]]; then
        ${installType} yum-utils >/dev/null 2>&1
        cat <<EOF >/etc/yum.repos.d/nginx.repo
[nginx-stable]
name=nginx stable repo
baseurl=http://nginx.org/packages/centos/\$releasever/\$basearch/
gpgcheck=1
enabled=1
gpgkey=https://nginx.org/keys/nginx_signing.key
module_hotfixes=true

[nginx-mainline]
name=nginx mainline repo
baseurl=http://nginx.org/packages/mainline/centos/\$releasever/\$basearch/
gpgcheck=1
enabled=0
gpgkey=https://nginx.org/keys/nginx_signing.key
module_hotfixes=true
EOF
        sudo yum-config-manager --enable nginx-mainline >/dev/null 2>&1
    elif [[ "${release}" == "alpine" ]]; then
        rm -f "${nginxConfigPath}default.conf"
    fi
    ${installType} nginx >/dev/null 2>&1
    bootStartup nginx
}

# 安装warp
installWarp() {
    if [[ "${cpuVendor}" == "arm" ]]; then
        echoContent red " ---> 官方WARP客户端不支持ARM架构"
        exit 0
    fi

    ${installType} gnupg2 -y >/dev/null 2>&1
    if [[ "${release}" == "debian" ]]; then
        curl -s https://pkg.cloudflareclient.com/pubkey.gpg | sudo apt-key add - >/dev/null 2>&1
        echo "deb http://pkg.cloudflareclient.com/ $(lsb_release -cs) main" | sudo tee /etc/apt/sources.list.d/cloudflare-client.list >/dev/null 2>&1
        sudo apt update >/dev/null 2>&1

    elif [[ "${release}" == "ubuntu" ]]; then
        curl -s https://pkg.cloudflareclient.com/pubkey.gpg | sudo apt-key add - >/dev/null 2>&1
        echo "deb http://pkg.cloudflareclient.com/ focal main" | sudo tee /etc/apt/sources.list.d/cloudflare-client.list >/dev/null 2>&1
        sudo apt update >/dev/null 2>&1

    elif [[ "${release}" == "centos" ]]; then
        ${installType} yum-utils >/dev/null 2>&1
        sudo rpm -ivh "http://pkg.cloudflareclient.com/cloudflare-release-el${centosVersion}.rpm" >/dev/null 2>&1
    fi

    echoContent green " ---> 安装WARP"
    ${installType} cloudflare-warp >/dev/null 2>&1
    if [[ -z $(which warp-cli) ]]; then
        echoContent red " ---> 安装WARP失败"
        exit 0
    fi
    systemctl enable warp-svc
    warp-cli --accept-tos register
    warp-cli --accept-tos set-mode proxy
    warp-cli --accept-tos set-proxy-port 31303
    warp-cli --accept-tos connect
    warp-cli --accept-tos enable-always-on

    local warpStatus=
    warpStatus=$(curl -s --socks5 127.0.0.1:31303 https://www.cloudflare.com/cdn-cgi/trace | grep "warp" | cut -d "=" -f 2)

    if [[ "${warpStatus}" == "on" ]]; then
        echoContent green " ---> WARP启动成功"
    fi
}

# 通过dns检查域名的IP
checkDNSIP() {
    local domain=$1
    local dnsIP=
    ipType=4
    dnsIP=$(dig @"${DNS_RESOLVER}" +time=2 +short "${domain}" | grep -E "^(([0-9]|[1-9][0-9]|1[0-9]{2}|2[0-4][0-9]|25[0-5])\.){3}([0-9]|[1-9][0-9]|1[0-9]{2}|2[0-4][0-9]|25[0-5])$")
    if [[ -z "${dnsIP}" ]]; then
        dnsIP=$(dig @8.8.8.8 +time=2 +short "${domain}" | grep -E "^(([0-9]|[1-9][0-9]|1[0-9]{2}|2[0-4][0-9]|25[0-5])\.){3}([0-9]|[1-9][0-9]|1[0-9]{2}|2[0-4][0-9]|25[0-5])$")
    fi
    if echo "${dnsIP}" | grep -q "timed out" || [[ -z "${dnsIP}" ]]; then
        echo
        echoContent red " ---> 无法通过DNS获取域名 IPv4 地址"
        echoContent green " ---> 尝试检查域名 IPv6 地址"
        dnsIP=$(dig @2606:4700:4700::1111 +time=2 aaaa +short "${domain}")
        ipType=6
        if echo "${dnsIP}" | grep -q "network unreachable" || [[ -z "${dnsIP}" ]]; then
            echoContent red " ---> 无法通过DNS获取域名IPv6地址，退出安装"
            exit 0
        fi
    fi
    local publicIP=

    publicIP=$(getPublicIP "${ipType}")
    if [[ "${publicIP}" != "${dnsIP}" ]]; then
        echoContent red " ---> 域名解析IP与当前服务器IP不一致\n"
        echoContent yellow " ---> 请检查域名解析是否生效以及正确"
        echoContent green " ---> 当前VPS IP：${publicIP}"
        echoContent green " ---> DNS解析 IP：${dnsIP}"
        exit 0
    else
        echoContent green " ---> 域名IP校验通过"
    fi
}
# 检查端口实际开放状态
checkPortOpen() {
    handleSingBox stop >/dev/null 2>&1
    handleXray stop >/dev/null 2>&1

    local port=$1
    local domain=$2
    local checkPortOpenResult=
    allowPort "${port}"

    if [[ -z "${btDomain}" ]]; then
        if command -v nginx >/dev/null 2>&1 && [[ -d "${nginxConfigPath}" ]]; then
            handleNginx stop
            touch "${nginxConfigPath}checkPortOpen.conf"
            local listenIPv6PortConfig=
            if [[ -n $(curl -s -6 -m 4 http://www.cloudflare.com/cdn-cgi/trace | grep "ip" | cut -d "=" -f 2) ]]; then
                listenIPv6PortConfig="listen [::]:${port};"
            fi
            cat <<EOF >"${nginxConfigPath}checkPortOpen.conf"
server {
    listen ${port};
    ${listenIPv6PortConfig}
    server_name ${domain};
    location /checkPort {
        return 200 'fjkvymb6len';
    }
    location /ip {
        proxy_set_header Host \$host;
        proxy_set_header X-Real-IP \$remote_addr;
        proxy_set_header REMOTE-HOST \$remote_addr;
        proxy_set_header X-Forwarded-For \$proxy_add_x_forwarded_for;
        default_type text/plain;
        return 200 \$proxy_add_x_forwarded_for;
    }
}
EOF
            handleNginx start
            checkPortOpenResult=$(curl -s -m 10 "http://${domain}:${port}/checkPort" || true)
            localIP=$(curl -s -m 10 "http://${domain}:${port}/ip" || true)
            rm -f "${nginxConfigPath}checkPortOpen.conf"
            handleNginx stop
        elif command -v python3 >/dev/null 2>&1; then
            echoContent yellow " ---> 未安装 Nginx，使用内置 python3 临时 HTTP 探针检测 ${port} 端口..."
            local _probePid=""
            python3 - "$port" <<'PYPROBE' >/dev/null 2>&1 &
import http.server, socket, sys
port = int(sys.argv[1])
class H(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        if self.path == "/checkPort":
            body = b"fjkvymb6len"
        elif self.path == "/ip":
            body = self.client_address[0].encode()
        else:
            self.send_response(404); self.end_headers(); return
        self.send_response(200)
        self.send_header("Content-Type", "text/plain")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)
    def log_message(self, *a): pass
class V6Server(http.server.HTTPServer):
    address_family = socket.AF_INET6
    allow_reuse_address = True
try:
    srv = V6Server(("::", port), H)
except OSError:
    class V4Server(http.server.HTTPServer):
        allow_reuse_address = True
    srv = V4Server(("0.0.0.0", port), H)
srv.serve_forever()
PYPROBE
            _probePid=$!
            sleep 1
            checkPortOpenResult=$(curl -s -m 8 "http://${domain}:${port}/checkPort" || true)
            localIP=$(curl -s -m 8 "http://${domain}:${port}/ip" || true)
            if [[ -n "${_probePid}" ]]; then
                kill "${_probePid}" >/dev/null 2>&1 || true
                wait "${_probePid}" 2>/dev/null || true
            fi
        else
            echoContent yellow " ---> 未检测到 Nginx/python3，跳过 ${port} 端口回环探针（请确认云厂商防火墙已放行 TCP ${port}）"
            return 0
        fi

        if [[ "${checkPortOpenResult}" == "fjkvymb6len" ]]; then
            echoContent green " ---> 检测到${port}端口已开放"
            [[ -n "${localIP}" ]] && checkIP "${localIP}"
        else
            echoContent yellow " ---> [警告] 未检测到 ${domain}:${port} 公网回环响应（可能是云防火墙未放行、已开 CF 小黄云或 VPS 不支持回环访问）"
            if echo "${checkPortOpenResult}" | grep -qi "cloudflare"; then
                echoContent yellow " ---> 若已开启 CF 小黄云，请确保使用 CF 支持的 HTTPS 端口(2087/2053/2083/2096/8443/443)且 SSL 为 Full (strict)"
            else
                echoContent yellow " ---> 请确认云厂商安全组/网页防火墙已放行 TCP ${port}，继续完成安装..."
            fi
        fi
    fi
}

# 初始化Nginx申请证书配置
initTLSNginxConfig() {
    handleNginx stop
    echoContent skyBlue "\n进度  $1/${totalProgress} : 配置TLS证书域名（standalone/DNS模式，无需Nginx）"
    _readCertMode
    if [[ -n "${currentHost}" && -z "${lastInstallationConfig}" && "${certMode}" != "selfsigned" ]]; then
        echo
        read -r -e -p "读取到上次安装记录，是否使用上次安装时的域名 ？[y/n]:" historyDomainStatus
        if [[ "${historyDomainStatus}" == "y" ]]; then
            domain=${currentHost}
            echoContent yellow "\n ---> 域名: ${domain}"
        else
            echo
            echoContent yellow "请输入要配置的域名 例: www.v2ray-agent.com --->"
            read -r -e -p "域名:" domain
        fi
    elif [[ -n "${currentHost}" && -n "${lastInstallationConfig}" ]]; then
        domain=${currentHost}
    else
        echo
        echoContent yellow "请输入要配置的域名 例: www.v2ray-agent.com --->"
        read -r -e -p "域名:" domain
    fi

    if [[ -z ${domain} ]]; then
        echoContent red "  域名不可为空--->"
        initTLSNginxConfig 3
    else
        dnsTLSDomain=$(echo "${domain}" | awk -F "." '{$1="";print $0}' | sed 's/^[[:space:]]*//' | sed 's/ /./g')
        if [[ "${selectCoreType}" == "1" ]]; then
            customPortFunction
        fi
        # 修改配置
        handleNginx stop
    fi
}

# 删除nginx默认的配置
removeNginxDefaultConf() {
    if [[ -f ${nginxConfigPath}default.conf ]]; then
        if [[ "$(grep -c "server_name" <${nginxConfigPath}default.conf)" == "1" ]] && [[ "$(grep -c "server_name  localhost;" <${nginxConfigPath}default.conf)" == "1" ]]; then
            echoContent green " ---> 删除Nginx默认配置"
            rm -rf ${nginxConfigPath}default.conf >/dev/null 2>&1
        fi
    fi
}
# （已移除不再使用的 updateRedirectNginxConf / singBoxNginxConfig，核心五协议无 Nginx 依赖）

# 检查ip
checkIP() {
    echoContent skyBlue "\n ---> 检查域名ip中"
    local localIP=$1

    if [[ -z ${localIP} ]] || ! echo "${localIP}" | sed '1{s/[^(]*(//;s/).*//;q}' | grep -q '\.' && ! echo "${localIP}" | sed '1{s/[^(]*(//;s/).*//;q}' | grep -q ':'; then
        echoContent red "\n ---> 未检测到当前域名的ip"
        echoContent skyBlue " ---> 请依次进行下列检查"
        echoContent yellow " --->  1.检查域名是否书写正确"
        echoContent yellow " --->  2.检查域名dns解析是否正确"
        echoContent yellow " --->  3.如解析正确，请等待dns生效，预计三分钟内生效"
        echoContent yellow " --->  4.如报Nginx启动问题，请手动启动nginx查看错误，如自己无法处理请提issues"
        echo
        echoContent skyBlue " ---> 如以上设置都正确，请重新安装纯净系统后再次尝试"

        if [[ -n ${localIP} ]]; then
            echoContent yellow " ---> 检测返回值异常，建议手动卸载nginx后重新执行脚本"
            echoContent red " ---> 异常结果：${localIP}"
        fi
        exit 0
    else
        if echo "${localIP}" | awk -F "[,]" '{print $2}' | grep -q "." || echo "${localIP}" | awk -F "[,]" '{print $2}' | grep -q ":"; then
            echoContent red "\n ---> 检测到多个ip，请确认是否关闭cloudflare的云朵"
            echoContent yellow " ---> 关闭云朵后等待三分钟后重试"
            echoContent yellow " ---> 检测到的ip如下:[${localIP}]"
            exit 0
        fi
        echoContent green " ---> 检查当前域名IP正确"
    fi
}
# 自定义email
customSSLEmail() {
    if echo "$1" | grep -q "validate email"; then
        read -r -e -p "是否重新输入邮箱地址[y/n]:" sslEmailStatus
        if [[ "${sslEmailStatus}" == "y" ]]; then
            sed '/ACCOUNT_EMAIL/d' /root/.acme.sh/account.conf >/root/.acme.sh/account.conf_tmp && mv /root/.acme.sh/account.conf_tmp /root/.acme.sh/account.conf
        else
            exit 0
        fi
    fi

    if [[ -d "/root/.acme.sh" && -f "/root/.acme.sh/account.conf" ]]; then
        if ! grep -q "ACCOUNT_EMAIL" <"/root/.acme.sh/account.conf" && ! echo "${sslType}" | grep -q "letsencrypt"; then
            read -r -e -p "请输入注册邮箱（回车跳过则自动生成虚拟邮箱）:" sslEmail
            if [[ -z "${sslEmail}" ]]; then
                sslEmail="$(date +%s%N | md5sum | cut -c 1-6)@gmail.com"
                echoContent yellow " ---> 自动生成虚拟邮箱: ${sslEmail}"
            fi
            if echo "${sslEmail}" | grep -qE '^[a-zA-Z0-9._%+-]+@[a-zA-Z0-9.-]+\.[a-zA-Z]{2,}$'; then
                echo "ACCOUNT_EMAIL='${sslEmail}'" >>/root/.acme.sh/account.conf
                echoContent green " ---> 添加完毕"
            else
                echoContent yellow "请重新输入正确的邮箱格式[例: username@example.com]"
                customSSLEmail
            fi
        fi
    fi

}
# ============================================================
# 证书申请模块 v2.0 — 整合 acme-yg 优势
# 支持：Cloudflare / Aliyun / DNSPod，IPv4/IPv6 自动检测，
#       WARP 自动处理，80端口自动释放，域名解析验证
# ============================================================

# IPv4/IPv6 自动检测
detectIPType() {
    local v4 v6
    v4=$(curl -s4m5 icanhazip.com 2>/dev/null)
    v6=$(curl -s6m5 icanhazip.com 2>/dev/null)
    if [[ -z "${v4}" && -n "${v6}" ]]; then
        ipType="6"
        sslIPv6="--listen-v6"
        echoContent green " ---> 检测到纯IPv6 VPS"
    elif [[ -n "${v4}" && -n "${v6}" ]]; then
        ipType="46"
        sslIPv6=""
        echoContent green " ---> 检测到双栈VPS (IPv4: ${v4}, IPv6: ${v6})"
    else
        ipType="4"
        sslIPv6=""
        echoContent green " ---> 检测到纯IPv4 VPS (${v4})"
    fi
}

# 域名解析IP验证
checkDomainResolution() {
    local domainIP
    local v4 v6
    v4=$(curl -s4m5 icanhazip.com 2>/dev/null)
    v6=$(curl -s6m5 icanhazip.com 2>/dev/null)

    # Freenom 免费域名检测
    local tld
    tld=$(echo "$1" | awk -F '.' '{print $NF}')
    if [[ "${tld}" =~ ^(tk|ga|gq|ml|cf)$ ]]; then
        echoContent yellow " ---> 检测到Freenom免费域名(${tld})，不支持DNS API模式"
        echoContent yellow " ---> 建议使用80端口独立模式申请证书"
        return 1
    fi

    # 查询完整域名/子域名（仅去掉通配符前缀 *.），避免误查根域名导致三级域名校验失败
    local queryDomain="${1#\*.}"
    local allIPs=""
    if command -v dig >/dev/null 2>&1; then
        allIPs=$(dig @8.8.8.8 +time=2 +tries=2 +short A "${queryDomain}" 2>/dev/null | grep -E '^[0-9]+(\.[0-9]+){3}$')
        if [[ -z "${allIPs}" ]]; then
            allIPs=$(dig @8.8.8.8 +time=2 +tries=2 +short AAAA "${queryDomain}" 2>/dev/null | grep -E ':')
        fi
    fi
    if [[ -z "${allIPs}" ]] && command -v getent >/dev/null 2>&1; then
        allIPs=$(getent ahosts "${queryDomain}" 2>/dev/null | awk '{print $1}' | sort -u)
    fi
    if [[ -z "${allIPs}" ]] && command -v nslookup >/dev/null 2>&1; then
        allIPs=$(nslookup "${queryDomain}" 8.8.8.8 2>/dev/null | awk '/^Address: / {print $2}' | grep -v '^8\.8\.8\.8$')
    fi

    domainIP=$(echo "${allIPs}" | head -n1)
    if [[ -z "${allIPs}" ]]; then
        echoContent red " ---> 域名 ${queryDomain} 未解析到任何IP"
        echoContent yellow " ---> 请检查域名DNS解析是否已完成（若使用DNS API申请通配符证书可继续）"
        return 1
    fi

    local matchedIP=""
    while read -r _ip; do
        if [[ -z "${_ip}" ]]; then
            continue
        fi
        if { [[ -n "${v4}" ]] && [[ "${_ip}" == "${v4}" ]]; } || { [[ -n "${v6}" ]] && [[ "${_ip}" == "${v6}" ]]; }; then
            matchedIP="${_ip}"
            break
        fi
    done <<<"${allIPs}"

    if [[ -n "${matchedIP}" ]]; then
        echoContent green " ---> 域名解析IP(${matchedIP})与VPS IP匹配"
        return 0
    else
        echoContent red " ---> 域名解析IP(${domainIP})与VPS IP不匹配"
        echoContent yellow " ---> VPS IPv4: ${v4:-无}"
        echoContent yellow " ---> VPS IPv6: ${v6:-无}"
        echoContent yellow " ---> 请确保："
        echoContent yellow "     1. CF CDN黄云已关闭（仅DNS）"
        echoContent yellow "     2. 域名解析指向正确的VPS IP"
        echoContent yellow "     3. WARP未干扰IP判断"
        return 1
    fi
}

# WARP 自动处理
warpAutoHandle() {
    local wgcfv4 wgcfv6
    wgcfv4=$(curl -s4m6 https://www.cloudflare.com/cdn-cgi/trace 2>/dev/null | grep warp | cut -d= -f2)
    wgcfv6=$(curl -s6m6 https://www.cloudflare.com/cdn-cgi/trace 2>/dev/null | grep warp | cut -d= -f2)
    if [[ "${wgcfv4}" =~ on|plus ]] || [[ "${wgcfv6}" =~ on|plus ]]; then
        echoContent yellow " ---> 检测到WARP已开启，临时关闭以申请证书"
        systemctl stop wg-quick@wgcf >/dev/null 2>&1
        kill -15 $(pgrep warp-go) >/dev/null 2>&1
        sleep 2
        warpRestartNeeded=true
    fi
}

warpAutoRestore() {
    if [[ "${warpRestartNeeded}" == "true" ]]; then
        echoContent yellow " ---> 恢复WARP连接"
        systemctl start wg-quick@wgcf >/dev/null 2>&1
        systemctl restart warp-go >/dev/null 2>&1
        systemctl enable warp-go >/dev/null 2>&1
        systemctl start warp-go >/dev/null 2>&1
        warpRestartNeeded=false
    fi
}

# 80端口自动释放
releasePort80() {
    local occInfo=""
    local occPids=""
    if command -v ss >/dev/null 2>&1; then
        occInfo=$(ss -tlnp 2>/dev/null | awk '$4 ~ /[:.]80$/ {print}')
        occPids=$(echo "${occInfo}" | grep -oE 'pid=[0-9]+' | cut -d= -f2 | sort -u)
    elif command -v lsof >/dev/null 2>&1; then
        occInfo=$(lsof -nP -iTCP:80 -sTCP:LISTEN 2>/dev/null | tail -n +2)
        occPids=$(echo "${occInfo}" | awk '{print $2}' | sort -u)
    fi
    if [[ -n "${occInfo}" ]]; then
        echoContent yellow " ---> 检测到 80 端口正在被以下进程占用："
        echo "${occInfo}"
        local _stop80=""
        read -r -e -p "是否停止上述进程以释放 80 端口用于申请证书？[y/n]:" _stop80
        if [[ "${_stop80}" != "y" ]]; then
            echoContent yellow " ---> 已保留现有 80 端口服务，可改用 DNS API 模式申请证书"
            return 1
        fi
        if [[ -n "${occPids}" ]]; then
            echo "${occPids}" | xargs -r kill -15 >/dev/null 2>&1
            sleep 2
        fi
        if command -v ss >/dev/null 2>&1 && ss -tln 2>/dev/null | awk '$4 ~ /[:.]80$/ {found=1} END {exit !found}'; then
            echoContent red " ---> 80端口仍被占用，请先手动停止对应服务（如 nginx/caddy/docker 容器）"
            return 1
        fi
        echoContent green " ---> 80端口已释放"
    fi
    return 0
}

# DNS API申请证书 — 支持 Cloudflare / Aliyun / DNSPod
switchDNSAPI() {
    read -r -e -p "是否使用DNS API申请证书[支持NAT/内网]？[y/n]:" dnsAPIStatus
    if [[ "${dnsAPIStatus}" == "y" ]]; then
        echoContent red "\n=============================================================="
        echoContent yellow "1.Cloudflare[默认]"
        echoContent yellow "2.阿里云Aliyun"
        echoContent yellow "3.腾讯云DNSPod"
        echoContent red "=============================================================="
        read -r -e -p "请选择[回车]使用默认:" selectDNSAPIType
        case ${selectDNSAPIType} in
        1)
            dnsAPIType="cloudflare"
            ;;
        2)
            dnsAPIType="aliyun"
            ;;
        3)
            dnsAPIType="dnspod"
            ;;
        *)
            dnsAPIType="cloudflare"
            ;;
        esac
        initDNSAPIConfig "${dnsAPIType}"
    fi
}

# 初始化dns配置
initDNSAPIConfig() {
    if [[ "$1" == "cloudflare" ]]; then
        echoContent yellow "\n CF_Token参考配置教程：https://www.v2ray-agent.com/archives/1701160377972\n"
        read -r -e -p "请输入API Token:" cfAPIToken
        if [[ -z "${cfAPIToken}" ]]; then
            echoContent red " ---> 输入为空，请重新输入"
            initDNSAPIConfig "$1"
        else
            echo
            if ! echo "${dnsTLSDomain}" | grep -q "\\." || [[ -z $(echo "${dnsTLSDomain}" | awk -F "[.]" '{print $1}') ]]; then
                echoContent green " ---> 不支持此域名申请通配符证书，建议使用此格式[xx.xx.xx]"
                exit 0
            fi
            read -r -e -p "是否使用*.${dnsTLSDomain}进行API申请通配符证书？[y/n]:" dnsAPIWildcard
        fi
    elif [[ "$1" == "aliyun" ]]; then
        read -r -e -p "请输入Ali Key:" aliKey
        read -r -e -p "请输入Ali Secret:" aliSecret
        if [[ -z "${aliKey}" || -z "${aliSecret}" ]]; then
            echoContent red " ---> 输入为空，请重新输入"
            initDNSAPIConfig "$1"
        else
            echo
            if ! echo "${dnsTLSDomain}" | grep -q "\\." || [[ -z $(echo "${dnsTLSDomain}" | awk -F "[.]" '{print $1}') ]]; then
                echoContent green " ---> 不支持此域名申请通配符证书，建议使用此格式[xx.xx.xx]"
                exit 0
            fi
            read -r -e -p "是否使用*.${dnsTLSDomain}进行API申请通配符证书？[y/n]:" dnsAPIWildcard
        fi
    elif [[ "$1" == "dnspod" ]]; then
        echoContent yellow "\n DNSPod参考：https://console.dnspod.cn/account/token\n"
        read -r -e -p "请输入DNSPod DP_Id:" dpId
        read -r -e -p "请输入DNSPod DP_Key:" dpKey
        if [[ -z "${dpId}" || -z "${dpKey}" ]]; then
            echoContent red " ---> 输入为空，请重新输入"
            initDNSAPIConfig "$1"
        else
            echo
            if ! echo "${dnsTLSDomain}" | grep -q "\\." || [[ -z $(echo "${dnsTLSDomain}" | awk -F "[.]" '{print $1}') ]]; then
                echoContent green " ---> 不支持此域名申请通配符证书，建议使用此格式[xx.xx.xx]"
                exit 0
            fi
            read -r -e -p "是否使用*.${dnsTLSDomain}进行API申请通配符证书？[y/n]:" dnsAPIWildcard
        fi
    fi
}

# 选择ssl安装类型
switchSSLType() {
    if [[ -z "${sslType}" ]]; then
        echoContent red "\n=============================================================="
        echoContent yellow "1.letsencrypt[默认]"
        echoContent yellow "2.zerossl"
        echoContent yellow "3.buypass[不支持DNS申请]"
        echoContent red "=============================================================="
        read -r -e -p "请选择[回车]使用默认:" selectSSLType
        case ${selectSSLType} in
        1)
            sslType="letsencrypt"
            ;;
        2)
            sslType="zerossl"
            ;;
        3)
            sslType="buypass"
            ;;
        *)
            sslType="letsencrypt"
            ;;
        esac
        if [[ -n "${dnsAPIType}" && "${sslType}" == "buypass" ]]; then
            echoContent red " ---> buypass不支持API申请证书"
            exit 0
        fi
        echo "${sslType}" >${V2RAY_AGENT_BASE}/tls/ssl_type
    fi
}

# 选择acme安装证书方式
selectAcmeInstallSSL() {
    detectIPType
    acmeInstallSSL
    readAcmeTLS
}

# 安装SSL证书
acmeInstallSSL() {
    local dnsAPIDomain="${tlsDomain}"
    if [[ "${dnsAPIWildcard}" == "y" ]]; then
        dnsAPIDomain="*.${dnsTLSDomain}"
    fi

    local _acmeRC=0
    if [[ "${dnsAPIType}" == "cloudflare" ]]; then
        echoContent green " ---> Cloudflare DNS API 生成证书中"
        sudo CF_Token="${cfAPIToken}" "$HOME/.acme.sh/acme.sh" --issue -d "${dnsAPIDomain}" -d "${dnsTLSDomain}" --dns dns_cf -k ec-384 --server "${sslType}" ${sslIPv6} 2>&1 | tee -a "${V2RAY_AGENT_BASE}/tls/acme.log" >/dev/null
        _acmeRC=${PIPESTATUS[0]}
    elif [[ "${dnsAPIType}" == "aliyun" ]]; then
        echoContent green " ---> 阿里云 DNS API 生成证书中"
        sudo Ali_Key="${aliKey}" Ali_Secret="${aliSecret}" "$HOME/.acme.sh/acme.sh" --issue -d "${dnsAPIDomain}" -d "${dnsTLSDomain}" --dns dns_ali -k ec-384 --server "${sslType}" ${sslIPv6} 2>&1 | tee -a "${V2RAY_AGENT_BASE}/tls/acme.log" >/dev/null
        _acmeRC=${PIPESTATUS[0]}
    elif [[ "${dnsAPIType}" == "dnspod" ]]; then
        echoContent green " ---> 腾讯云DNSPod API 生成证书中"
        sudo DP_Id="${dpId}" DP_Key="${dpKey}" "$HOME/.acme.sh/acme.sh" --issue -d "${dnsAPIDomain}" -d "${dnsTLSDomain}" --dns dns_dp -k ec-384 --server "${sslType}" ${sslIPv6} 2>&1 | tee -a "${V2RAY_AGENT_BASE}/tls/acme.log" >/dev/null
        _acmeRC=${PIPESTATUS[0]}
    else
        echoContent green " ---> 独立80端口模式生成证书中"
        if [[ "${ipType}" == "6" ]]; then
            sudo "$HOME/.acme.sh/acme.sh" --issue -d "${tlsDomain}" --standalone -k ec-384 --server "${sslType}" --listen-v6 2>&1 | tee -a "${V2RAY_AGENT_BASE}/tls/acme.log" >/dev/null
            _acmeRC=${PIPESTATUS[0]}
        else
            sudo "$HOME/.acme.sh/acme.sh" --issue -d "${tlsDomain}" --standalone -k ec-384 --server "${sslType}" 2>&1 | tee -a "${V2RAY_AGENT_BASE}/tls/acme.log" >/dev/null
            _acmeRC=${PIPESTATUS[0]}
        fi
    fi
    return "${_acmeRC}"
}

# 设置证书自动续期 cron
setupCertRenewalCron() {
    if crontab -l 2>/dev/null | grep -q "acme\.sh.*--cron"; then
        echoContent green " ---> 检测到 acme.sh 自动续期任务已存在，跳过重复添加"
        return 0
    fi
    (crontab -l 2>/dev/null; echo "0 0 * * * bash ~/.acme.sh/acme.sh --cron -f >/dev/null 2>&1") | crontab - 2>/dev/null
    echoContent green " ---> 证书自动续期已设置（每天0点检查）"
}

# 证书申请结果验证（整合自 acme-yg checktls）
verifyCertificate() {
    local tlsCertPath="${V2RAY_AGENT_BASE}/tls/${tlsDomain}.crt"
    local tlsKeyPath="${V2RAY_AGENT_BASE}/tls/${tlsDomain}.key"

    if [[ -f "${tlsCertPath}" && -f "${tlsKeyPath}" && -s "${tlsCertPath}" && -s "${tlsKeyPath}" ]]; then
        echoContent green " ---> 域名证书申请成功！"
        echoContent yellow " ---> 公钥文件(crt)路径："
        echoContent green "     ${tlsCertPath}"
        echoContent yellow " ---> 密钥文件(key)路径："
        echoContent green "     ${tlsKeyPath}"

        # 显示证书到期时间
        local expireDate
        expireDate=$(openssl x509 -in "${tlsCertPath}" -noout -enddate 2>/dev/null | cut -d= -f2)
        if [[ -n "${expireDate}" ]]; then
            echoContent yellow " ---> 证书到期时间：${expireDate}"
        fi

        # 显示已申请的域名列表
        if [[ -f "$HOME/.acme.sh/acme.sh" ]]; then
            echoContent skyBlue " ---> 已申请的证书列表："
            bash "$HOME/.acme.sh/acme.sh" --list 2>/dev/null
        fi
    else
        echoContent red " ---> 证书文件验证失败，请检查acme日志"
        tail -n 20 ${V2RAY_AGENT_BASE}/tls/acme.log 2>/dev/null
    fi
}

# 卸载证书并清理acme（整合自 acme-yg uninstall）
uninstallCertificate() {
    if [[ ! -f "$HOME/.acme.sh/acme.sh" ]]; then
        echoContent yellow " ---> 未安装acme.sh，无需卸载"
        return
    fi

    echoContent yellow " ---> 当前已申请的证书："
    bash "$HOME/.acme.sh/acme.sh" --list 2>/dev/null

    echo
    read -r -e -p "确认卸载所有证书并删除acme.sh？[y/n]:" confirmUninstall
    if [[ "${confirmUninstall}" != "y" ]]; then
        echoContent yellow " ---> 已取消"
        return
    fi

    # 撤销并删除所有证书
    local domains
    domains=$(bash "$HOME/.acme.sh/acme.sh" --list 2>/dev/null | tail -n +2 | awk '{print $1}')
    for domain in ${domains}; do
        echoContent yellow " ---> 撤销证书: ${domain}"
        bash "$HOME/.acme.sh/acme.sh" --revoke -d "${domain}" --ecc 2>/dev/null
        bash "$HOME/.acme.sh/acme.sh" --remove -d "${domain}" --ecc 2>/dev/null
    done

    # 卸载 acme.sh
    bash "$HOME/.acme.sh/acme.sh" --uninstall 2>/dev/null
    rm -rf "$HOME/.acme.sh" acme.sh
    rm -rf ${V2RAY_AGENT_BASE}/tls/*.crt ${V2RAY_AGENT_BASE}/tls/*.key

    # 清理 cron
    crontab -l 2>/dev/null | grep -v "acme.sh" | crontab - 2>/dev/null

    # 清理 bashrc
    sed -i '/acme.sh.env/d' ~/.bashrc 2>/dev/null
    source ~/.bashrc 2>/dev/null

    if [[ ! -f "$HOME/.acme.sh/acme.sh" ]]; then
        echoContent green " ---> 证书和acme.sh已完全卸载"
    else
        echoContent red " ---> acme.sh卸载可能未完全成功，请手动检查"
    fi
}

# 自定义端口
customPortFunction() {
    if [[ -n "${currentPort}" ]]; then
        port=${currentPort}
        echoContent yellow "\n ---> 使用上次安装端口: ${port}"
    else
        port=$(_gen_unique_port)
        allowPort "${port}"
        echoContent yellow "\n ---> 随机端口: ${port}"
        if [[ -z "${btDomain}" ]]; then
            checkDNSIP "${domain}"
            removeNginxDefaultConf
            checkPortOpen "${port}" "${domain}"
        fi
    fi
}

# 检测端口是否占用
checkPort() {
    if [[ -n "$1" ]] && lsof -i "tcp:$1" | grep -q LISTEN; then
        echoContent red "\n ---> $1端口被占用，请手动关闭后安装\n"
        lsof -i "tcp:$1" | grep LISTEN
        exit 0
    fi
}

# 安装TLS
installTLS() {
    local _tlsRetryDepth="${2:-0}"
    if [[ "${_tlsRetryDepth}" -ge 3 ]]; then
        echoContent red " ---> TLS安装已重试3次仍失败，请手动排查问题"
        warpAutoRestore
        exit 1
    fi
    echoContent skyBlue "\n进度  $1/${totalProgress} : 申请TLS证书\n"
    readAcmeTLS
    local tlsDomain=${domain}

    # WARP 自动处理（避免IP判断干扰）
    warpAutoHandle

    # 检查是否已存在该域名自己的有效证书（避免旧域名状态误判跳过新域名申请）
    local _hasOwnCert=false
    if [[ -s "${V2RAY_AGENT_BASE}/tls/${tlsDomain}.crt" && -s "${V2RAY_AGENT_BASE}/tls/${tlsDomain}.key" ]] || \
       [[ -d "$HOME/.acme.sh/${tlsDomain}_ecc" && -s "$HOME/.acme.sh/${tlsDomain}_ecc/${tlsDomain}.key" && -s "$HOME/.acme.sh/${tlsDomain}_ecc/${tlsDomain}.cer" ]]; then
        _hasOwnCert=true
    fi

    # 安装tls
    if [[ "${_hasOwnCert}" == "true" ]]; then
        echoContent green " ---> 检测到证书"
        renewalTLS

        if [[ -z $(find ${V2RAY_AGENT_BASE}/tls/ -name "${tlsDomain}.crt") ]] || [[ -z $(find ${V2RAY_AGENT_BASE}/tls/ -name "${tlsDomain}.key") ]] || [[ -z $(cat "${V2RAY_AGENT_BASE}/tls/${tlsDomain}.crt") ]]; then
            if [[ "${installedDNSAPIStatus}" == "true" ]]; then
                sudo "$HOME/.acme.sh/acme.sh" --installcert -d "*.${dnsTLSDomain}" --fullchainpath "${V2RAY_AGENT_BASE}/tls/${tlsDomain}.crt" --keypath "${V2RAY_AGENT_BASE}/tls/${tlsDomain}.key" --ecc >/dev/null
            else
                sudo "$HOME/.acme.sh/acme.sh" --installcert -d "${tlsDomain}" --fullchainpath "${V2RAY_AGENT_BASE}/tls/${tlsDomain}.crt" --keypath "${V2RAY_AGENT_BASE}/tls/${tlsDomain}.key" --ecc >/dev/null
            fi

        else
            if [[ -d "$HOME/.acme.sh/${tlsDomain}_ecc" && -f "$HOME/.acme.sh/${tlsDomain}_ecc/${tlsDomain}.key" && -f "$HOME/.acme.sh/${tlsDomain}_ecc/${tlsDomain}.cer" ]] || [[ "${installedDNSAPIStatus}" == "true" ]]; then
                if [[ -z "${lastInstallationConfig}" ]]; then
                    echoContent yellow " ---> 如未过期或者自定义证书请选择[n]\n"
                    read -r -e -p "是否重新安装？[y/n]:" reInstallStatus
                    if [[ "${reInstallStatus}" == "y" ]]; then
                        rm -rf ${V2RAY_AGENT_BASE}/tls/*
                        warpAutoRestore
                        installTLS "$1" "$((_tlsRetryDepth + 1))"
                        return
                    fi
                fi
            fi
        fi

    elif [[ -d "$HOME/.acme.sh" ]] && [[ ! -f "$HOME/.acme.sh/${tlsDomain}_ecc/${tlsDomain}.cer" || ! -f "$HOME/.acme.sh/${tlsDomain}_ecc/${tlsDomain}.key" ]]; then
        switchDNSAPI
        if [[ -z "${dnsAPIType}" ]]; then
            # 仅在 80 端口 standalone 模式下校验域名 IP 是否直指本机
            if ! checkDomainResolution "${tlsDomain}"; then
                echoContent yellow " ---> 域名解析验证未通过，是否继续？[y/n]"
                read -r -e -p "请选择:" continueStatus
                if [[ "${continueStatus}" != "y" ]]; then
                    warpAutoRestore
                    return 1
                fi
            fi
            echoContent yellow "\n ---> 不采用API申请证书"
            echoContent green " ---> 安装TLS证书，需要依赖80端口"
            releasePort80 || { warpAutoRestore; return 1; }
            allowPort 80
        fi

        switchSSLType
        customSSLEmail
        local _issueRC=0
        selectAcmeInstallSSL || _issueRC=$?
        if [[ "${_issueRC}" -eq 0 || "${_issueRC}" -eq 2 ]]; then
            if [[ "${installedDNSAPIStatus}" == "true" && "${dnsAPIWildcard}" == "y" ]]; then
                sudo "$HOME/.acme.sh/acme.sh" --installcert -d "*.${dnsTLSDomain}" --fullchainpath "${V2RAY_AGENT_BASE}/tls/${tlsDomain}.crt" --keypath "${V2RAY_AGENT_BASE}/tls/${tlsDomain}.key" --ecc >/dev/null
            else
                sudo "$HOME/.acme.sh/acme.sh" --installcert -d "${tlsDomain}" --fullchainpath "${V2RAY_AGENT_BASE}/tls/${tlsDomain}.crt" --keypath "${V2RAY_AGENT_BASE}/tls/${tlsDomain}.key" --ecc >/dev/null
            fi
        fi

        if [[ ! -f "${V2RAY_AGENT_BASE}/tls/${tlsDomain}.crt" || ! -f "${V2RAY_AGENT_BASE}/tls/${tlsDomain}.key" ]] || [[ -z $(cat "${V2RAY_AGENT_BASE}/tls/${tlsDomain}.key") || -z $(cat "${V2RAY_AGENT_BASE}/tls/${tlsDomain}.crt") ]]; then
            tail -n 10 ${V2RAY_AGENT_BASE}/tls/acme.log
            if [[ ${installTLSCount} == "1" ]]; then
                echoContent red " ---> TLS安装失败，请检查acme日志: ${V2RAY_AGENT_BASE}/tls/acme.log"
                echoContent yellow " ---> 常见原因及解决方案："
                echoContent yellow "     1. 域名解析IP与VPS本地IP不一致"
                echoContent yellow "        → 确保CF CDN黄云已关闭（仅DNS），解析IP必须是VPS本地IP"
                echoContent yellow "     2. 同一IP短时间内多次申请触发频率限制"
                echoContent yellow "        → 等待1-2小时后重试，或更换二级域名前缀"
                echoContent yellow "     3. Freenom免费域名(.tk/.ga/.gq/.ml/.cf)不支持DNS API"
                echoContent yellow "        → 改用80端口独立模式申请"
                echoContent yellow "     4. WARP导致IP判断异常"
                echoContent yellow "        → 手动关闭WARP: systemctl stop wg-quick@wgcf"
                echoContent yellow "     5. 80端口被占用（独立模式）"
                echoContent yellow "        → 检查: lsof -i :80，停止占用进程"
                echoContent yellow "     6. 通配符域名格式错误"
                echoContent yellow "        → 输入格式: *.example.com（注意星号和点）"
                warpAutoRestore
                exit 0
            fi

            installTLSCount=1
            echo

            if tail -n 10 ${V2RAY_AGENT_BASE}/tls/acme.log | grep -q "Could not validate email address as valid"; then
                echoContent red " ---> 邮箱无法通过SSL厂商验证，请重新输入"
                echo
                customSSLEmail "validate email"
                installTLS "$1" "$((_tlsRetryDepth + 1))"
            elif tail -n 10 ${V2RAY_AGENT_BASE}/tls/acme.log | grep -q "too many certificates already issued"; then
                echoContent red " ---> 该域名申请证书次数过多，已触发Let's Encrypt频率限制"
                echoContent yellow " ---> 建议：更换二级域名前缀，或等待一周后重试"
                warpAutoRestore
                exit 0
            elif tail -n 10 ${V2RAY_AGENT_BASE}/tls/acme.log | grep -q "DNS problem"; then
                echoContent red " ---> DNS解析异常，请检查域名DNS设置"
                echoContent yellow " ---> 确保域名已正确解析到VPS IP，且CDN黄云已关闭"
                warpAutoRestore
                exit 0
            else
                installTLS "$1" "$((_tlsRetryDepth + 1))"
            fi
        fi

        # 设置证书自动续期
        setupCertRenewalCron

        installTLSCount=0
        echoContent green " ---> TLS生成成功"
        verifyCertificate
        # 若已有订阅配置，自动使用新证书升级为 HTTPS 订阅
        autoUpgradeSubscribeTLS "${tlsDomain}"
    else
        echoContent yellow " ---> 未安装acme.sh"
        warpAutoRestore
        exit 0
    fi

    # 恢复WARP
    warpAutoRestore
}

# 初始化随机字符串
initRandomPath() {
    local chars="abcdefghijklmnopqrstuvwxyz"
    local initCustomPath=
    for i in {1..4}; do
        echo "${i}" >/dev/null
        initCustomPath+="${chars:RANDOM%${#chars}:1}"
    done
    customPath=${initCustomPath}
}

# 自定义/随机路径
randomPathFunction() {
    if [[ -n $1 ]]; then
        echoContent skyBlue "\n进度  $1/${totalProgress} : 生成随机路径"
    else
        echoContent skyBlue "生成随机路径"
    fi

    if [[ -n "${currentPath}" && -z "${lastInstallationConfig}" ]]; then
        echo
        read -r -e -p "读取到上次安装记录，是否使用上次安装时的path路径 ？[y/n]:" historyPathStatus
        echo
    elif [[ -n "${currentPath}" && -n "${lastInstallationConfig}" ]]; then
        historyPathStatus="y"
    fi

    if [[ "${historyPathStatus}" == "y" ]]; then
        customPath=${currentPath}
        echoContent green " ---> 使用上次路径: ${customPath}\n"
    else
        initRandomPath
        currentPath=${customPath}
        echoContent green " ---> 随机路径: ${currentPath}"
    fi
    echoContent yellow "\n path:${currentPath}"
    echoContent skyBlue "\n----------------------------"
}
# 随机数
randomNum() {
    if [[ "${release}" == "alpine" ]]; then
        local ranNum=
        ranNum="$(shuf -i "$1"-"$2" -n 1)"
        echo "${ranNum}"
    else
        echo $((RANDOM % $2 + $1))
    fi
}
# Nginx伪装博客
nginxBlog() {
    if [[ -n "$1" ]]; then
        echoContent skyBlue "\n进度 $1/${totalProgress} : 添加伪装站点"
    else
        echoContent yellow "\n开始添加伪装站点"
    fi

    if [[ -d "${nginxStaticPath}" && -f "${nginxStaticPath}/check" ]]; then
        echo
        if [[ -z "${lastInstallationConfig}" ]]; then
            read -r -e -p "检测到安装伪装站点，是否需要重新安装[y/n]:" nginxBlogInstallStatus
        else
            nginxBlogInstallStatus="n"
        fi

        if [[ "${nginxBlogInstallStatus}" == "y" ]]; then
            mkdir -p "${nginxStaticPath}"
            rm -rf "${nginxStaticPath}"*
            if [[ "${release}" == "alpine" ]]; then
                wget -q -P "${nginxStaticPath}" "https://raw.githubusercontent.com/kzb12580/v2ray-agent/master/fodder/blog/unable/html9.zip"
            else
                wget -q "${wgetShowProgressStatus}" -P "${nginxStaticPath}" "https://raw.githubusercontent.com/kzb12580/v2ray-agent/master/fodder/blog/unable/html9.zip"
            fi

            unzip -o "${nginxStaticPath}html9.zip" -d "${nginxStaticPath}" >/dev/null
            rm -f "${nginxStaticPath}html9.zip"
            echoContent green " ---> 添加伪装站点成功"
        fi
    else
        mkdir -p "${nginxStaticPath}"
        rm -rf "${nginxStaticPath}"*
        if [[ "${release}" == "alpine" ]]; then
            wget -q -P "${nginxStaticPath}" "https://raw.githubusercontent.com/kzb12580/v2ray-agent/master/fodder/blog/unable/html9.zip"
        else
            wget -q "${wgetShowProgressStatus}" -P "${nginxStaticPath}" "https://raw.githubusercontent.com/kzb12580/v2ray-agent/master/fodder/blog/unable/html9.zip"
        fi

        unzip -o "${nginxStaticPath}html9.zip" -d "${nginxStaticPath}" >/dev/null
        rm -f "${nginxStaticPath}html9.zip"
        echoContent green " ---> 添加伪装站点成功"
    fi

}

# 修改http_port_t端口
updateSELinuxHTTPPortT() {

    $(find /usr/bin /usr/sbin | grep -w journalctl) -xe >${V2RAY_AGENT_BASE}/nginx_error.log 2>&1

    if find /usr/bin /usr/sbin | grep -q -w semanage && find /usr/bin /usr/sbin | grep -q -w getenforce && grep -E "31300|31302" <${V2RAY_AGENT_BASE}/nginx_error.log | grep -q "Permission denied"; then
        echoContent red " ---> 检查SELinux端口是否开放"
        if ! $(find /usr/bin /usr/sbin | grep -w semanage) port -l | grep http_port | grep -q 31300; then
            $(find /usr/bin /usr/sbin | grep -w semanage) port -a -t http_port_t -p tcp 31300
            echoContent green " ---> http_port_t 31300 端口开放成功"
        fi

        if ! $(find /usr/bin /usr/sbin | grep -w semanage) port -l | grep http_port | grep -q 31302; then
            $(find /usr/bin /usr/sbin | grep -w semanage) port -a -t http_port_t -p tcp 31302
            echoContent green " ---> http_port_t 31302 端口开放成功"
        fi
        handleNginx start

    else
        exit 0
    fi
}

# 操作Nginx
handleNginx() {
    if ! command -v nginx >/dev/null 2>&1; then
        return 0
    fi

    if [[ "${selectCustomInstallType}" != *,3,* ]] && [[ "${selectCustomInstallType}" != *,6,* ]] && [[ "${selectCustomInstallType}" != *,9,* ]] && [[ "${selectCustomInstallType}" != *,13,* ]] && [[ -z $(pgrep -x nginx 2>/dev/null) ]] && [[ "$1" == "start" ]]; then
        if [[ "${release}" == "alpine" ]]; then
            rc-service nginx start 2>${V2RAY_AGENT_BASE}/nginx_error.log
        else
            systemctl start nginx 2>${V2RAY_AGENT_BASE}/nginx_error.log
        fi

        sleep 0.5

        if [[ -z $(pgrep -f "nginx") ]]; then
            echoContent red " ---> Nginx启动失败"
            echoContent red " ---> 请将下方日志反馈给开发者"
            nginx -t 2>&1
            if grep -q "journalctl -xe" <${V2RAY_AGENT_BASE}/nginx_error.log; then
                updateSELinuxHTTPPortT
            fi
        else
            echoContent green " ---> Nginx启动成功"
        fi

    elif [[ -n $(pgrep -f "nginx") ]] && [[ "$1" == "stop" ]]; then

        if [[ "${release}" == "alpine" ]]; then
            rc-service nginx stop
        else
            systemctl stop nginx
        fi
        sleep 0.5

        if [[ -z ${btDomain} && -n $(pgrep -f "nginx") ]]; then
            pgrep -f "nginx" | xargs kill -9
        fi
        echoContent green " ---> Nginx关闭成功"
    fi
}

# 定时任务更新tls证书
installCronTLS() {
    if [[ -z "${btDomain}" ]]; then
        echoContent skyBlue "\n进度 $1/${totalProgress} : 添加定时维护证书"
        crontab -l 2>/dev/null >${V2RAY_AGENT_BASE}/backup_crontab.cron || true
        local historyCrontab
        historyCrontab=$(sed '/v2ray-agent/d;/acme.sh/d' ${V2RAY_AGENT_BASE}/backup_crontab.cron)
        echo "${historyCrontab}" >${V2RAY_AGENT_BASE}/backup_crontab.cron
        echo "30 1 * * * /bin/bash ${V2RAY_AGENT_BASE}/install.sh RenewTLS >> ${V2RAY_AGENT_BASE}/crontab_tls.log 2>&1" >>${V2RAY_AGENT_BASE}/backup_crontab.cron
        crontab ${V2RAY_AGENT_BASE}/backup_crontab.cron
        echoContent green "\n ---> 添加定时维护证书成功"
    fi
}
# 定时任务更新geo文件
installCronUpdateGeo() {
    if [[ "${coreInstallType}" == "1" ]]; then
        if crontab -l | grep -q "UpdateGeo"; then
            echoContent red "\n ---> 已添加自动更新定时任务，请不要重复添加"
            exit 0
        fi
        echoContent skyBlue "\n进度 1/1 : 添加定时更新geo文件"
        crontab -l 2>/dev/null >${V2RAY_AGENT_BASE}/backup_crontab.cron || true
        echo "35 1 * * * /bin/bash ${V2RAY_AGENT_BASE}/install.sh UpdateGeo >> ${V2RAY_AGENT_BASE}/crontab_tls.log 2>&1" >>${V2RAY_AGENT_BASE}/backup_crontab.cron
        crontab ${V2RAY_AGENT_BASE}/backup_crontab.cron
        echoContent green "\n ---> 添加定时更新geo文件成功"
    fi
}

# 更新证书（需要root权限执行acme.sh --cron和证书安装操作）
# 此函数由cron定时任务或菜单手动调用，确保以root身份运行
renewalTLS() {

    if [[ -n $1 ]]; then
        echoContent skyBlue "\n进度  $1/1 : 更新证书"
    fi
    readAcmeTLS
    local domain=${currentHost}
    if [[ -z "${currentHost}" && -n "${tlsDomain}" ]]; then
        domain=${tlsDomain}
    fi

    if [[ -f "${V2RAY_AGENT_BASE}/tls/ssl_type" ]]; then
        if grep -q "buypass" <"${V2RAY_AGENT_BASE}/tls/ssl_type"; then
            sslRenewalDays=180
        fi
    fi
    if [[ -d "$HOME/.acme.sh/${domain}_ecc" && -f "$HOME/.acme.sh/${domain}_ecc/${domain}.key" && -f "$HOME/.acme.sh/${domain}_ecc/${domain}.cer" ]] || [[ "${installedDNSAPIStatus}" == "true" ]]; then
        modifyTime=

        local certFile=""
        if [[ "${installedDNSAPIStatus}" == "true" ]]; then
            if [[ -s "$HOME/.acme.sh/*.${dnsTLSDomain}_ecc/*.${dnsTLSDomain}.cer" ]]; then
                certFile="$HOME/.acme.sh/*.${dnsTLSDomain}_ecc/*.${dnsTLSDomain}.cer"
            elif [[ -s "$HOME/.acme.sh/*.${dnsTLSDomain}/*.${dnsTLSDomain}.cer" ]]; then
                certFile="$HOME/.acme.sh/*.${dnsTLSDomain}/*.${dnsTLSDomain}.cer"
            fi
        else
            certFile="$HOME/.acme.sh/${domain}_ecc/${domain}.cer"
        fi
        if [[ -z "${certFile}" || ! -f "${certFile}" ]]; then
            echoContent yellow " ---> 未找到可续期的 acme 证书文件，跳过自动续期"
            return 0
        fi
        modifyTime=$(stat -c %Y "${certFile}" 2>/dev/null || date +%s -d "$(stat --format=%z "${certFile}")")
        currentTime=$(date +%s)
        ((stampDiff = currentTime - modifyTime))
        ((days = stampDiff / 86400))
        ((remainingDays = sslRenewalDays - days))

        tlsStatus=${remainingDays}
        if [[ ${remainingDays} -le 0 ]]; then
            tlsStatus="已过期"
        fi

        echoContent skyBlue " ---> 证书检查日期:$(date "+%F %H:%M:%S")"
        echoContent skyBlue " ---> 证书生成日期:$(date -d @"${modifyTime}" +"%F %H:%M:%S")"
        echoContent skyBlue " ---> 证书生成天数:${days}"
        echoContent skyBlue " ---> 证书剩余天数:"${tlsStatus}
        echoContent skyBlue " ---> 证书过期前最后一天自动更新，如更新失败请手动更新"

        if [[ ${remainingDays} -le 1 ]]; then
            echoContent yellow " ---> 重新生成证书"
            warpAutoHandle
            handleNginx stop

            if [[ "${coreInstallType}" == "1" ]]; then
                handleXray stop
            elif [[ "${coreInstallType}" == "2" ]]; then
                handleSingBox stop
            fi

            sudo "$HOME/.acme.sh/acme.sh" --cron --home "$HOME/.acme.sh"
            if [[ "${installedDNSAPIStatus}" == "true" && -n "${dnsTLSDomain}" ]]; then
                sudo "$HOME/.acme.sh/acme.sh" --installcert -d "*.${dnsTLSDomain}" --fullchainpath "${V2RAY_AGENT_BASE}/tls/${domain}.crt" --keypath "${V2RAY_AGENT_BASE}/tls/${domain}.key" --ecc
            else
                sudo "$HOME/.acme.sh/acme.sh" --installcert -d "${domain}" --fullchainpath "${V2RAY_AGENT_BASE}/tls/${domain}.crt" --keypath "${V2RAY_AGENT_BASE}/tls/${domain}.key" --ecc
            fi
            autoUpgradeSubscribeTLS "${domain}"
            reloadCore
            handleNginx start
            warpAutoRestore
        else
            echoContent green " ---> 证书有效"
        fi
    elif [[ -f "${V2RAY_AGENT_BASE}/tls/${tlsDomain}.crt" && -f "${V2RAY_AGENT_BASE}/tls/${tlsDomain}.key" && -n $(cat "${V2RAY_AGENT_BASE}/tls/${tlsDomain}.crt") ]]; then
        echoContent yellow " ---> 检测到使用自定义证书，无法执行renew操作。"
    else
        echoContent red " ---> 未安装"
    fi
}

# 安装 sing-box
installSingBox() {
    local _singBoxRetryDepth="${2:-0}"
    if [[ "${_singBoxRetryDepth}" -ge 3 ]]; then
        echoContent red " ---> sing-box安装已重试3次仍失败，请手动排查问题"
        return
    fi
    readInstallType
    echoContent skyBlue "\n进度  $1/${totalProgress} : 安装sing-box"

    if [[ ! -f "${V2RAY_AGENT_BASE}/sing-box/sing-box" ]]; then

        if [[ "${prereleaseStatus}" == "true" ]]; then
            version=$(curl -s "https://api.github.com/repos/SagerNet/sing-box/releases?per_page=20" | jq -r ".[]|select (.prerelease==${prereleaseStatus})|.tag_name" | head -1)
        else
            version=$(curl -s https://api.github.com/repos/SagerNet/sing-box/releases/latest | jq -r .tag_name)
        fi

        echoContent green " ---> 最新版本:${version}"

        if [[ "${release}" == "alpine" ]]; then
            wget -c -q -P ${V2RAY_AGENT_BASE}/sing-box/ "https://github.com/SagerNet/sing-box/releases/download/${version}/sing-box-${version/v/}${singBoxCoreCPUVendor}.tar.gz"
        else
            wget -c -q "${wgetShowProgressStatus}" -P ${V2RAY_AGENT_BASE}/sing-box/ "https://github.com/SagerNet/sing-box/releases/download/${version}/sing-box-${version/v/}${singBoxCoreCPUVendor}.tar.gz"
        fi

        if [[ ! -f "${V2RAY_AGENT_BASE}/sing-box/sing-box-${version/v/}${singBoxCoreCPUVendor}.tar.gz" ]]; then
            echoContent red " ---> sing-box核心下载失败"
            echoContent yellow " ---> 可能原因: 网络不通、GitHub被墙、磁盘空间不足"
            echoContent yellow " ---> 请检查: curl -I https://github.com/SagerNet/sing-box/releases"
            echoContent yellow " ---> 日志: ${V2RAY_AGENT_BASE}/install.log"
            read -r -e -p "核心下载失败，请重新尝试安装，是否重新尝试？[y/n]" downloadStatus
            if [[ "${downloadStatus}" == "y" ]]; then
                installSingBox "$1" "$((_singBoxRetryDepth + 1))"
            fi
        else
            # SHA256完整性校验（SagerNet/sing-box 无 .dgst 文件，改从 GitHub Release API asset.digest 获取）
            echoContent skyBlue " ---> 校验sing-box完整性..."
            local sbAssetName="sing-box-${version/v/}${singBoxCoreCPUVendor}.tar.gz"
            expectedSha256=$(curl -sL "https://api.github.com/repos/SagerNet/sing-box/releases/tags/${version}" 2>/dev/null | jq -r --arg name "${sbAssetName}" '.assets[]? | select(.name == $name) | .digest // empty' | sed 's/^sha256://')
            if [[ -n "${expectedSha256}" ]]; then
                actualSha256=$(sha256sum "${V2RAY_AGENT_BASE}/sing-box/sing-box-${version/v/}${singBoxCoreCPUVendor}.tar.gz" | awk '{print $1}')
                if [[ "${expectedSha256}" != "${actualSha256}" ]]; then
                    echoContent red " ---> SHA256校验失败！文件可能被篡改"
                    echoContent red " ---> 期望: ${expectedSha256}"
                    echoContent red " ---> 实际: ${actualSha256}"
                    rm -f "${V2RAY_AGENT_BASE}/sing-box/sing-box-${version/v/}${singBoxCoreCPUVendor}.tar.gz"
                    read -r -e -p "是否重新下载？[y/n]" downloadStatus
                    if [[ "${downloadStatus}" == "y" ]]; then
                        installSingBox "$1" "$((_singBoxRetryDepth + 1))"
                    fi
                    return
                fi
                echoContent green " ---> SHA256校验通过 ✓"
            else
                echoContent yellow " ---> 警告: 未获取到校验信息（可能是网络问题），无法验证文件完整性"
                read -r -e -p "是否跳过校验继续安装？[y/n]（不推荐）:" skipVerifyStatus
                if [[ "${skipVerifyStatus}" != "y" ]]; then
                    echoContent red " ---> 安装中止，请检查网络后重试"
                    rm -f "${V2RAY_AGENT_BASE}/sing-box/sing-box-${version/v/}${singBoxCoreCPUVendor}.tar.gz"
                    return
                fi
                echoContent yellow " ---> 跳过SHA256校验继续安装（存在安全风险）"
            fi

            tar zxvf "${V2RAY_AGENT_BASE}/sing-box/sing-box-${version/v/}${singBoxCoreCPUVendor}.tar.gz" -C "${V2RAY_AGENT_BASE}/sing-box/" >/dev/null 2>&1

            mv "${V2RAY_AGENT_BASE}/sing-box/sing-box-${version/v/}${singBoxCoreCPUVendor}/sing-box" ${V2RAY_AGENT_BASE}/sing-box/sing-box
            rm -rf ${V2RAY_AGENT_BASE}/sing-box/sing-box-*
            chmod 755 ${V2RAY_AGENT_BASE}/sing-box/sing-box
        fi
    else
        echoContent green " ---> 当前版本:v$(${V2RAY_AGENT_BASE}/sing-box/sing-box version | grep "sing-box version" | awk '{print $3}')"

        version=$(curl -s "https://api.github.com/repos/SagerNet/sing-box/releases?per_page=20" | jq -r ".[]|select (.prerelease==${prereleaseStatus})|.tag_name" | head -1)
        echoContent green " ---> 最新版本:${version}"

        if [[ -z "${lastInstallationConfig}" ]]; then
            read -r -e -p "是否更新、升级？[y/n]:" reInstallSingBoxStatus
            if [[ "${reInstallSingBoxStatus}" == "y" ]]; then
                rm -f ${V2RAY_AGENT_BASE}/sing-box/sing-box
                installSingBox "$1" "$((_singBoxRetryDepth + 1))"
            fi
        fi
    fi

}

# 检查wget showProgress
checkWgetShowProgress() {
    if [[ "${release}" != "alpine" ]]; then
        if command -v wget >/dev/null 2>&1 && wget --help | grep -q show-progress; then
            wgetShowProgressStatus="--show-progress"
        fi
    fi
}
# 安装xray
installXray() {
    local _xrayRetryDepth="${3:-0}"
    if [[ "${_xrayRetryDepth}" -ge 3 ]]; then
        echoContent red " ---> Xray安装已重试3次仍失败，请手动排查问题"
        return
    fi
    readInstallType
    local prereleaseStatus=false
    if [[ "$2" == "true" ]]; then
        prereleaseStatus=true
    fi

    echoContent skyBlue "\n进度  $1/${totalProgress} : 安装Xray"

    if [[ ! -f "${V2RAY_AGENT_BASE}/xray/xray" ]]; then
        if [[ "${prereleaseStatus}" == "true" ]]; then
            version=$(curl -s "https://api.github.com/repos/XTLS/Xray-core/releases?per_page=5" | jq -r ".[]|select (.prerelease==${prereleaseStatus})|.tag_name" | head -1)
        else
            version=$(curl -s https://api.github.com/repos/XTLS/Xray-core/releases/latest | jq -r .tag_name)
        fi

        echoContent green " ---> Xray-core版本:${version}"
        if [[ "${release}" == "alpine" ]]; then
            wget -c -q -P ${V2RAY_AGENT_BASE}/xray/ "https://github.com/XTLS/Xray-core/releases/download/${version}/${xrayCoreCPUVendor}.zip"
        else
            wget -c -q "${wgetShowProgressStatus}" -P ${V2RAY_AGENT_BASE}/xray/ "https://github.com/XTLS/Xray-core/releases/download/${version}/${xrayCoreCPUVendor}.zip"
        fi

        if [[ ! -f "${V2RAY_AGENT_BASE}/xray/${xrayCoreCPUVendor}.zip" ]]; then
            echoContent red " ---> Xray-core下载失败"
            echoContent yellow " ---> 可能原因: 网络不通、GitHub被墙、磁盘空间不足"
            echoContent yellow " ---> 请检查: curl -I https://github.com/XTLS/Xray-core/releases"
            echoContent yellow " ---> 日志: ${V2RAY_AGENT_BASE}/install.log"
            read -r -e -p "核心下载失败，请重新尝试安装，是否重新尝试？[y/n]" downloadStatus
            if [[ "${downloadStatus}" == "y" ]]; then
                installXray "$1" "" "$((_xrayRetryDepth + 1))"
            fi
        else
            # SHA256完整性校验（优先读取 GitHub Release API asset.digest，回退匹配 .dgst 中的 SHA2-256=）
            echoContent skyBlue " ---> 校验Xray-core完整性..."
            local xrAssetName="${xrayCoreCPUVendor}.zip"
            expectedSha256=$(curl -sL "https://api.github.com/repos/XTLS/Xray-core/releases/tags/${version}" 2>/dev/null | jq -r --arg name "${xrAssetName}" '.assets[]? | select(.name == $name) | .digest // empty' | sed 's/^sha256://')
            if [[ -z "${expectedSha256}" ]]; then
                expectedSha256=$(curl -sL "https://github.com/XTLS/Xray-core/releases/download/${version}/${xrAssetName}.dgst" 2>/dev/null | grep -E "^SHA2?-256=" | awk '{print $NF}')
            fi
            if [[ -n "${expectedSha256}" ]]; then
                actualSha256=$(sha256sum "${V2RAY_AGENT_BASE}/xray/${xrayCoreCPUVendor}.zip" | awk '{print $1}')
                if [[ "${expectedSha256}" != "${actualSha256}" ]]; then
                    echoContent red " ---> SHA256校验失败！文件可能被篡改"
                    echoContent red " ---> 期望: ${expectedSha256}"
                    echoContent red " ---> 实际: ${actualSha256}"
                    rm -f "${V2RAY_AGENT_BASE}/xray/${xrayCoreCPUVendor}.zip"
                    read -r -e -p "是否重新下载？[y/n]" downloadStatus
                    if [[ "${downloadStatus}" == "y" ]]; then
                        installXray "$1" "$2" "$((_xrayRetryDepth + 1))"
                    fi
                    return
                fi
                echoContent green " ---> SHA256校验通过 ✓"
            else
                echoContent yellow " ---> 警告: 未获取到校验信息（可能是网络问题），无法验证文件完整性"
                read -r -e -p "是否跳过校验继续安装？[y/n]（不推荐）:" skipVerifyStatus
                if [[ "${skipVerifyStatus}" != "y" ]]; then
                    echoContent red " ---> 安装中止，请检查网络后重试"
                    rm -f "${V2RAY_AGENT_BASE}/xray/${xrayCoreCPUVendor}.zip"
                    return
                fi
                echoContent yellow " ---> 跳过SHA256校验继续安装（存在安全风险）"
            fi

            if command -v unzip >/dev/null 2>&1; then
                if ! unzip -o "${V2RAY_AGENT_BASE}/xray/${xrayCoreCPUVendor}.zip" -d "${V2RAY_AGENT_BASE}/xray" >/dev/null; then
                    echoContent red " ---> Xray 解压失败"
                    rm -f "${V2RAY_AGENT_BASE}/xray/${xrayCoreCPUVendor}.zip"
                    return 1
                fi
            elif command -v python3 >/dev/null 2>&1; then
                echoContent yellow " ---> 未检测到 unzip，使用 python3 zipfile 解压 Xray..."
                if ! python3 -c "import sys, zipfile; zipfile.ZipFile(sys.argv[1]).extractall(sys.argv[2])" "${V2RAY_AGENT_BASE}/xray/${xrayCoreCPUVendor}.zip" "${V2RAY_AGENT_BASE}/xray"; then
                    echoContent red " ---> Xray 解压失败"
                    rm -f "${V2RAY_AGENT_BASE}/xray/${xrayCoreCPUVendor}.zip"
                    return 1
                fi
            else
                echoContent red " ---> 缺少 unzip（且无 python3），无法解压 Xray 安装包，请先安装 unzip"
                rm -f "${V2RAY_AGENT_BASE}/xray/${xrayCoreCPUVendor}.zip"
                return 1
            fi
            rm -f "${V2RAY_AGENT_BASE}/xray/${xrayCoreCPUVendor}.zip"
            if [[ ! -s "${V2RAY_AGENT_BASE}/xray/xray" ]]; then
                echoContent red " ---> 解压后未找到 ${V2RAY_AGENT_BASE}/xray/xray 二进制文件"
                return 1
            fi

            version=$(curl -s https://api.github.com/repos/Loyalsoldier/v2ray-rules-dat/releases?per_page=1 | jq -r '.[]|.tag_name')
            echoContent skyBlue "------------------------Version-------------------------------"
            echo "version:${version}"
            rm -f ${V2RAY_AGENT_BASE}/xray/geo* >/dev/null 2>&1

            if [[ "${release}" == "alpine" ]]; then
                wget -c -q -P ${V2RAY_AGENT_BASE}/xray/ "https://github.com/Loyalsoldier/v2ray-rules-dat/releases/download/${version}/geosite.dat"
                wget -c -q -P ${V2RAY_AGENT_BASE}/xray/ "https://github.com/Loyalsoldier/v2ray-rules-dat/releases/download/${version}/geoip.dat"
            else
                wget -c -q "${wgetShowProgressStatus}" -P ${V2RAY_AGENT_BASE}/xray/ "https://github.com/Loyalsoldier/v2ray-rules-dat/releases/download/${version}/geosite.dat"
                wget -c -q "${wgetShowProgressStatus}" -P ${V2RAY_AGENT_BASE}/xray/ "https://github.com/Loyalsoldier/v2ray-rules-dat/releases/download/${version}/geoip.dat"
            fi

            chmod 755 ${V2RAY_AGENT_BASE}/xray/xray
        fi
    else
        if [[ -z "${lastInstallationConfig}" ]]; then
            echoContent green " ---> Xray-core版本:$(${V2RAY_AGENT_BASE}/xray/xray --version | awk '{print $2}' | head -1)"
            read -r -e -p "是否更新、升级？[y/n]:" reInstallXrayStatus
            if [[ "${reInstallXrayStatus}" == "y" ]]; then
                rm -f ${V2RAY_AGENT_BASE}/xray/xray
                installXray "$1" "$2" "$((_xrayRetryDepth + 1))"
            fi
        fi
    fi
}

# xray版本管理
xrayVersionManageMenu() {
    echoContent skyBlue "\n进度  $1/${totalProgress} : Xray版本管理"
    if [[ "${coreInstallType}" != "1" ]]; then
        echoContent red " ---> 没有检测到安装目录，请执行脚本安装内容"
        exit 0
    fi
    echoContent red "\n=============================================================="
    echoContent yellow "1.升级Xray-core"
    echoContent yellow "2.升级Xray-core 预览版"
    echoContent yellow "3.回退Xray-core"
    echoContent yellow "4.关闭Xray-core"
    echoContent yellow "5.打开Xray-core"
    echoContent yellow "6.重启Xray-core"
    echoContent yellow "7.更新geosite、geoip"
    echoContent yellow "8.设置自动更新geo文件[每天凌晨更新]"
    echoContent yellow "9.查看日志"
    echoContent red "=============================================================="
    read -r -e -p "请选择:" selectXrayType
    if [[ "${selectXrayType}" == "1" ]]; then
        prereleaseStatus=false
        updateXray
    elif [[ "${selectXrayType}" == "2" ]]; then
        prereleaseStatus=true
        updateXray
    elif [[ "${selectXrayType}" == "3" ]]; then
        echoContent yellow "\n1.只可以回退最近的五个版本"
        echoContent yellow "2.不保证回退后一定可以正常使用"
        echoContent yellow "3.如果回退的版本不支持当前的config，则会无法连接，谨慎操作"
        echoContent skyBlue "------------------------Version-------------------------------"
        curl -s "https://api.github.com/repos/XTLS/Xray-core/releases?per_page=5" | jq -r ".[]|select (.prerelease==false)|.tag_name" | awk '{print ""NR""":"$0}'
        echoContent skyBlue "--------------------------------------------------------------"
        read -r -e -p "请输入要回退的版本:" selectXrayVersionType
        version=$(curl -s "https://api.github.com/repos/XTLS/Xray-core/releases?per_page=5" | jq -r ".[]|select (.prerelease==false)|.tag_name" | awk '{print ""NR""":"$0}' | grep "${selectXrayVersionType}:" | awk -F "[:]" '{print $2}')
        if [[ -n "${version}" ]]; then
            updateXray "${version}"
        else
            echoContent red "\n ---> 输入有误，请重新输入"
            xrayVersionManageMenu 1
        fi
    elif [[ "${selectXrayType}" == "4" ]]; then
        handleXray stop
    elif [[ "${selectXrayType}" == "5" ]]; then
        handleXray start
    elif [[ "${selectXrayType}" == "6" ]]; then
        reloadCore
    elif [[ "${selectXrayType}" == "7" ]]; then
        updateGeoSite
    elif [[ "${selectXrayType}" == "8" ]]; then
        installCronUpdateGeo
    elif [[ "${selectXrayType}" == "9" ]]; then
        checkLog 1
    fi
}

# 更新 geosite
updateGeoSite() {
    echoContent yellow "\n来源 https://github.com/Loyalsoldier/v2ray-rules-dat"

    version=$(curl -s https://api.github.com/repos/Loyalsoldier/v2ray-rules-dat/releases?per_page=1 | jq -r '.[]|.tag_name')
    echoContent skyBlue "------------------------Version-------------------------------"
    echo "version:${version}"
    rm -f ${configPath}../geo* >/dev/null

    if [[ "${release}" == "alpine" ]]; then
        wget -c -q -P ${configPath}../ "https://github.com/Loyalsoldier/v2ray-rules-dat/releases/download/${version}/geosite.dat"
        wget -c -q -P ${configPath}../ "https://github.com/Loyalsoldier/v2ray-rules-dat/releases/download/${version}/geoip.dat"
    else
        wget -c -q "${wgetShowProgressStatus}" -P ${configPath}../ "https://github.com/Loyalsoldier/v2ray-rules-dat/releases/download/${version}/geosite.dat"
        wget -c -q "${wgetShowProgressStatus}" -P ${configPath}../ "https://github.com/Loyalsoldier/v2ray-rules-dat/releases/download/${version}/geoip.dat"
    fi

    reloadCore
    echoContent green " ---> 更新完毕"

}

# 更新Xray
updateXray() {
    readInstallType

    if [[ -z "${coreInstallType}" || "${coreInstallType}" != "1" ]]; then
        if [[ -n "$1" ]]; then
            version=$1
        else
            version=$(curl -s "https://api.github.com/repos/XTLS/Xray-core/releases?per_page=5" | jq -r ".[]|select (.prerelease==${prereleaseStatus})|.tag_name" | head -1)
        fi

        echoContent green " ---> Xray-core版本:${version}"

        if [[ "${release}" == "alpine" ]]; then
            wget -c -q -P ${V2RAY_AGENT_BASE}/xray/ "https://github.com/XTLS/Xray-core/releases/download/${version}/${xrayCoreCPUVendor}.zip"
        else
            wget -c -q "${wgetShowProgressStatus}" -P ${V2RAY_AGENT_BASE}/xray/ "https://github.com/XTLS/Xray-core/releases/download/${version}/${xrayCoreCPUVendor}.zip"
        fi

        unzip -o "${V2RAY_AGENT_BASE}/xray/${xrayCoreCPUVendor}.zip" -d ${V2RAY_AGENT_BASE}/xray >/dev/null
        rm -rf "${V2RAY_AGENT_BASE}/xray/${xrayCoreCPUVendor}.zip"
        chmod 755 ${V2RAY_AGENT_BASE}/xray/xray
        handleXray stop
        handleXray start
    else
        echoContent green " ---> 当前版本:v$(${V2RAY_AGENT_BASE}/xray/xray --version | awk '{print $2}' | head -1)"
        remoteVersion=$(curl -s "https://api.github.com/repos/XTLS/Xray-core/releases?per_page=5" | jq -r ".[]|select (.prerelease==${prereleaseStatus})|.tag_name" | head -1)

        echoContent green " ---> 最新版本:${remoteVersion}"

        if [[ -n "$1" ]]; then
            version=$1
        else
            version=$(curl -s "https://api.github.com/repos/XTLS/Xray-core/releases?per_page=10" | jq -r ".[]|select (.prerelease==${prereleaseStatus})|.tag_name" | head -1)
        fi

        if [[ -n "$1" ]]; then
            read -r -e -p "回退版本为${version}，是否继续？[y/n]:" rollbackXrayStatus
            if [[ "${rollbackXrayStatus}" == "y" ]]; then
                echoContent green " ---> 当前Xray-core版本:$(${V2RAY_AGENT_BASE}/xray/xray --version | awk '{print $2}' | head -1)"

                handleXray stop
                rm -f ${V2RAY_AGENT_BASE}/xray/xray
                updateXray "${version}"
            else
                echoContent green " ---> 放弃回退版本"
            fi
        elif [[ "${version}" == "v$(${V2RAY_AGENT_BASE}/xray/xray --version | awk '{print $2}' | head -1)" ]]; then
            read -r -e -p "当前版本与最新版相同，是否重新安装？[y/n]:" reInstallXrayStatus
            if [[ "${reInstallXrayStatus}" == "y" ]]; then
                handleXray stop
                rm -f ${V2RAY_AGENT_BASE}/xray/xray
                updateXray
            else
                echoContent green " ---> 放弃重新安装"
            fi
        else
            read -r -e -p "最新版本为:${version}，是否更新？[y/n]:" installXrayStatus
            if [[ "${installXrayStatus}" == "y" ]]; then
                rm -f ${V2RAY_AGENT_BASE}/xray/xray
                updateXray
            else
                echoContent green " ---> 放弃更新"
            fi

        fi
    fi
}

# 验证整个服务是否可用
checkGFWStatue() {
    readInstallType
    echoContent skyBlue "\n进度 $1/${totalProgress} : 验证服务启动状态"
    if [[ "${coreInstallType}" == "1" ]] && [[ -n $(pgrep -f "xray/xray") ]]; then
        echoContent green " ---> 服务启动成功"
    elif [[ "${coreInstallType}" == "2" ]] && [[ -n $(pgrep -f "sing-box/sing-box") ]]; then
        echoContent green " ---> 服务启动成功"
    else
        echoContent red " ---> 服务启动失败，请检查终端是否有日志打印"
        exit 0
    fi
}

# 安装alpine开机启动
installAlpineStartup() {
    local serviceName=$1
    if [[ "${serviceName}" == "sing-box" ]]; then
        cat <<EOF >"/etc/init.d/${serviceName}"
#!/sbin/openrc-run

description="sing-box service"
command="${V2RAY_AGENT_BASE}/sing-box/sing-box"
command_args="run -c ${V2RAY_AGENT_BASE}/sing-box/conf/config.json"
command_background=true
pidfile="/var/run/sing-box.pid"
EOF
    elif [[ "${serviceName}" == "xray" ]]; then
        cat <<EOF >"/etc/init.d/${serviceName}"
#!/sbin/openrc-run

description="xray service"
command="${V2RAY_AGENT_BASE}/xray/xray"
command_args="run -confdir ${V2RAY_AGENT_BASE}/xray/conf"
command_background=true
pidfile="/var/run/xray.pid"
EOF
    fi

    chmod +x "/etc/init.d/${serviceName}"
}

# sing-box开机自启
installSingBoxService() {
    echoContent skyBlue "\n进度  $1/${totalProgress} : 配置sing-box开机自启"
    execStart="${V2RAY_AGENT_BASE}/sing-box/sing-box run -c ${V2RAY_AGENT_BASE}/sing-box/conf/config.json"

    if [[ -n $(find /bin /usr/bin -name "systemctl") && "${release}" != "alpine" ]]; then
        rm -f /etc/systemd/system/sing-box.service
        touch /etc/systemd/system/sing-box.service
        cat <<EOF >/etc/systemd/system/sing-box.service
[Unit]
Description=Sing-Box Service
Documentation=https://sing-box.sagernet.org
After=network.target nss-lookup.target

[Service]
User=root
WorkingDirectory=/root
CapabilityBoundingSet=CAP_NET_ADMIN CAP_NET_BIND_SERVICE CAP_SYS_PTRACE CAP_DAC_READ_SEARCH
AmbientCapabilities=CAP_NET_ADMIN CAP_NET_BIND_SERVICE CAP_SYS_PTRACE CAP_DAC_READ_SEARCH
ExecStart=${execStart}
ExecReload=/bin/kill -HUP \$MAINPID
Restart=on-failure
RestartSec=10
LimitNPROC=infinity
LimitNOFILE=infinity

[Install]
WantedBy=multi-user.target
EOF
        bootStartup "sing-box.service"
    elif [[ "${release}" == "alpine" ]]; then
        installAlpineStartup "sing-box"
        bootStartup "sing-box"
    fi

    echoContent green " ---> 配置sing-box开机启动完毕"
}

# Xray开机自启
installXrayService() {
    echoContent skyBlue "\n进度  $1/${totalProgress} : 配置Xray开机自启"
    execStart="${V2RAY_AGENT_BASE}/xray/xray run -confdir ${V2RAY_AGENT_BASE}/xray/conf"
    if [[ -n $(find /bin /usr/bin -name "systemctl") ]]; then
        rm -f /etc/systemd/system/xray.service
        touch /etc/systemd/system/xray.service
        cat <<EOF >/etc/systemd/system/xray.service
[Unit]
Description=Xray Service
Documentation=https://github.com/xtls
After=network.target nss-lookup.target
[Service]
User=root
ExecStart=${execStart}
Restart=on-failure
RestartPreventExitStatus=23
LimitNPROC=infinity
LimitNOFILE=infinity
[Install]
WantedBy=multi-user.target
EOF
        bootStartup "xray.service"
        echoContent green " ---> 配置Xray开机自启成功"
    elif [[ "${release}" == "alpine" ]]; then
        installAlpineStartup "xray"
        bootStartup "xray"
    fi
}

# 操作Hysteria
handleHysteria() {
    # shellcheck disable=SC2010
    if command -v systemctl >/dev/null 2>&1 && [[ -f /etc/systemd/system/hysteria.service ]]; then
        if [[ -z $(pgrep -f "hysteria/hysteria") ]] && [[ "$1" == "start" ]]; then
            systemctl start hysteria.service
        elif [[ -n $(pgrep -f "hysteria/hysteria") ]] && [[ "$1" == "stop" ]]; then
            systemctl stop hysteria.service
        fi
    fi
    sleep 0.8

    if [[ "$1" == "start" ]]; then
        if [[ -n $(pgrep -f "hysteria/hysteria") ]]; then
            echoContent green " ---> Hysteria启动成功"
        else
            echoContent red "Hysteria启动失败"
            echoContent red "请手动执行【${V2RAY_AGENT_BASE}/hysteria/hysteria --log-level debug -c ${V2RAY_AGENT_BASE}/hysteria/conf/config.json server】，查看错误日志"
            exit 0
        fi
    elif [[ "$1" == "stop" ]]; then
        if [[ -z $(pgrep -f "hysteria/hysteria") ]]; then
            echoContent green " ---> Hysteria关闭成功"
        else
            echoContent red "Hysteria关闭失败"
            echoContent red "请手动执行【ps -ef|grep -v grep|grep hysteria|awk '{print \$2}'|xargs kill -9】"
            exit 0
        fi
    fi
}

# 操作sing-box
handleSingBox() {
    if [[ -f "/etc/systemd/system/sing-box.service" ]]; then
        if [[ -z $(pgrep -f "sing-box") ]] && [[ "$1" == "start" ]]; then
            singBoxMergeConfig
            systemctl start sing-box.service
        elif [[ -n $(pgrep -f "sing-box") ]] && [[ "$1" == "stop" ]]; then
            systemctl stop sing-box.service
        fi
    elif [[ -f "/etc/init.d/sing-box" ]]; then
        if [[ -z $(pgrep -f "sing-box") ]] && [[ "$1" == "start" ]]; then
            singBoxMergeConfig
            rc-service sing-box start
        elif [[ -n $(pgrep -f "sing-box") ]] && [[ "$1" == "stop" ]]; then
            rc-service sing-box stop
        fi
    fi
    sleep 1

    if [[ "$1" == "start" ]]; then
        if [[ -n $(pgrep -f "sing-box") ]]; then
            echoContent green " ---> sing-box启动成功"
        else
            echoContent red "sing-box启动失败"
            echoContent yellow "请手动执行【 ${V2RAY_AGENT_BASE}/sing-box/sing-box merge config.json -C ${V2RAY_AGENT_BASE}/sing-box/conf/config/ -D ${V2RAY_AGENT_BASE}/sing-box/conf/ 】，查看错误日志"
            echo
            echoContent yellow "如上面命令没有错误，请手动执行【 ${V2RAY_AGENT_BASE}/sing-box/sing-box run -c ${V2RAY_AGENT_BASE}/sing-box/conf/config.json 】，查看错误日志"
            exit 0
        fi
    elif [[ "$1" == "stop" ]]; then
        if [[ -z $(pgrep -f "sing-box") ]]; then
            echoContent green " ---> sing-box关闭成功"
        else
            echoContent red " ---> sing-box关闭失败"
            echoContent red "请手动执行【ps -ef|grep -v grep|grep sing-box|awk '{print \$2}'|xargs kill -9】"
            exit 0
        fi
    fi
}

# 操作xray
handleXray() {
    if [[ -n $(find /bin /usr/bin -name "systemctl") ]] && [[ -n $(find /etc/systemd/system/ -name "xray.service") ]]; then
        if [[ -z $(pgrep -f "xray/xray") ]] && [[ "$1" == "start" ]]; then
            systemctl start xray.service
        elif [[ -n $(pgrep -f "xray/xray") ]] && [[ "$1" == "stop" ]]; then
            systemctl stop xray.service
        fi
    elif [[ -f "/etc/init.d/xray" ]]; then
        if [[ -z $(pgrep -f "xray/xray") ]] && [[ "$1" == "start" ]]; then
            rc-service xray start
        elif [[ -n $(pgrep -f "xray/xray") ]] && [[ "$1" == "stop" ]]; then
            rc-service xray stop
        fi
    fi

    sleep 0.8

    if [[ "$1" == "start" ]]; then
        if [[ -n $(pgrep -f "xray/xray") ]]; then
            echoContent green " ---> Xray启动成功"
        else
            echoContent red "Xray启动失败"
            echoContent red "请手动执行以下的命令后【${V2RAY_AGENT_BASE}/xray/xray -confdir ${V2RAY_AGENT_BASE}/xray/conf】将错误日志进行反馈"
            exit 0
        fi
    elif [[ "$1" == "stop" ]]; then
        if [[ -z $(pgrep -f "xray/xray") ]]; then
            echoContent green " ---> Xray关闭成功"
        else
            echoContent red "xray关闭失败"
            echoContent red "请手动执行【ps -ef|grep -v grep|grep xray|awk '{print \$2}'|xargs kill -9】"
            exit 0
        fi
    fi
}

# 读取Xray用户数据并初始化
initXrayClients() {
    local type=",$1,"
    local newUUID=$2
    local newEmail=$3
    if [[ -n "${newUUID}" ]]; then
        local newUser=
        newUser="{\"id\":\"${newUUID}\",\"flow\":\"xtls-rprx-vision\",\"email\":\"${newEmail}-VLESS_TCP/TLS_Vision\"}"
        currentClients=$(echo "${currentClients}" | jq -r ". +=[${newUser}]")
    fi
    local users=
    users=[]
    while read -r user; do
        uuid=$(echo "${user}" | jq -r .id//.uuid)
        email=$(echo "${user}" | jq -r .email//.name | awk -F "[-]" '{print $1}')
        currentUser=
        # VLESS TCP/TLS Vision (type=0) — 使用精确匹配",0,"避免误匹配10/20/30等
        if [[ "${type}" == *,0,* ]]; then
            currentUser="{\"id\":\"${uuid}\",\"flow\":\"xtls-rprx-vision\",\"email\":\"${email}-VLESS_TCP/TLS_Vision\"}"
            users=$(echo "${users}" | jq -r ". +=[${currentUser}]")
        fi

        # hysteria
        if [[ "${type}" == *,6,* ]]; then
            currentUser="{\"password\":\"${uuid}\",\"name\":\"${email}-singbox_hysteria2\"}"

            users=$(echo "${users}" | jq -r ". +=[${currentUser}]")
        fi

        # vless reality vision
        if [[ "${type}" == *,7,* ]]; then
            currentUser="{\"id\":\"${uuid}\",\"email\":\"${email}-vless_reality_vision\",\"flow\":\"xtls-rprx-vision\"}"

            users=$(echo "${users}" | jq -r ". +=[${currentUser}]")
        fi

        # tuic
        if [[ "${type}" == *,9,* ]]; then
            local tuicPassword
            tuicPassword=$(generateRandomPassword)
            currentUser="{\"uuid\":\"${uuid}\",\"password\":\"${tuicPassword}\",\"name\":\"${email}-singbox_tuic\"}"

            users=$(echo "${users}" | jq -r ". +=[${currentUser}]")
        fi

    done < <(echo "${currentClients}" | jq -c '.[]')
    echo "${users}"
}
# 读取singbox用户数据并初始化
initSingBoxClients() {
    local type=",$1,"
    local newUUID=$2
    local newName=$3

    if [[ -n "${newUUID}" ]]; then
        local newUser=
        newUser="{\"uuid\":\"${newUUID}\",\"flow\":\"xtls-rprx-vision\",\"name\":\"${newName}-user\"}"
        currentClients=$(echo "${currentClients}" | jq -r ". +=[${newUser}]")
    fi
    local users=
    users=[]
    while read -r user; do
        uuid=$(echo "${user}" | jq -r .uuid//.id//.password)
        name=$(echo "${user}" | jq -r .name//.email//.username | awk -F "[-]" '{print $1}')
        currentUser=
        # VMess ws
        if [[ "${type}" == *,3,* ]]; then
            currentUser="{\"uuid\":\"${uuid}\",\"name\":\"${name}-VMess_WS\",\"alterId\": 0}"
            users=$(echo "${users}" | jq -r ". +=[${currentUser}]")
        fi

        # VLESS Reality Vision
        if [[ "${type}" == *,7,* ]]; then
            currentUser="{\"uuid\":\"${uuid}\",\"flow\":\"xtls-rprx-vision\",\"name\":\"${name}-VLESS_Reality_Vision\"}"
            users=$(echo "${users}" | jq -r ". +=[${currentUser}]")
        fi

        # hysteria2
        if [[ "${type}" == *,6,* ]]; then
            currentUser="{\"password\":\"${uuid}\",\"name\":\"${name}-singbox_hysteria2\"}"
            users=$(echo "${users}" | jq -r ". +=[${currentUser}]")
        fi

        # tuic（保留已有用户密码，仅给新用户生成随机密码）
        if [[ "${type}" == *,9,* ]]; then
            local tuicPassword=""
            local _tuicFile="${singBoxConfigPath:-${configPath}}09_tuic_inbounds.json"
            if [[ -f "${_tuicFile}" ]]; then
                tuicPassword=$(jq -r --arg u "${uuid}" '.inbounds[0].users[]? | select(.uuid==$u) | .password // empty' "${_tuicFile}" 2>/dev/null | head -1)
            fi
            if [[ -z "${tuicPassword}" ]]; then
                tuicPassword=$(generateRandomPassword)
            fi
            currentUser="{\"uuid\":\"${uuid}\",\"password\":\"${tuicPassword}\",\"name\":\"${name}-singbox_tuic\"}"

            users=$(echo "${users}" | jq -r ". +=[${currentUser}]")
        fi

        # anytls（保留已有用户密码，仅给新用户生成随机密码）
        if [[ "${type}" == *,13,* ]]; then
            local anytlsPassword=""
            local _anytlsFile="${singBoxConfigPath:-${configPath}}13_anytls_inbounds.json"
            if [[ -f "${_anytlsFile}" ]]; then
                anytlsPassword=$(jq -r --arg n "${name}-anytls" '.inbounds[0].users[]? | select(.name==$n) | .password // empty' "${_anytlsFile}" 2>/dev/null | head -1)
            fi
            if [[ -z "${anytlsPassword}" ]]; then
                anytlsPassword=$(generateRandomPassword)
            fi
            currentUser="{\"password\":\"${anytlsPassword}\",\"name\":\"${name}-anytls\"}"
            users=$(echo "${users}" | jq -r ". +=[${currentUser}]")
        fi

        if [[ "${type}" == *,20,* ]]; then
            local socks5Password
            socks5Password=$(generateRandomPassword)
            currentUser="{\"username\":\"${uuid}\",\"password\":\"${socks5Password}\"}"

            users=$(echo "${users}" | jq -r ". +=[${currentUser}]")
        fi

    done < <(echo "${currentClients}" | jq -c '.[]')
    echo "${users}"
}

# 初始化hysteria端口
initHysteriaPort() {
    readSingBoxConfig
    if [[ -n "${hysteriaPort}" ]]; then
        read -r -e -p "读取到上次安装时的端口(${hysteriaPort})，是否使用？[y/n]:" historyHysteriaPortStatus
        if [[ "${historyHysteriaPortStatus}" == "y" ]]; then
            echoContent yellow "\n ---> 端口: ${hysteriaPort}"
            allowPort "${hysteriaPort}"
            allowPort "${hysteriaPort}" "udp"
            return 0
        fi
        hysteriaPort=
    fi

    while true; do
        echoContent yellow "请输入Hysteria2端口[回车自动分配空闲端口]，不可与其他服务重复"
        read -r -e -p "端口:" hysteriaPort
        if [[ -z "${hysteriaPort}" ]]; then
            hysteriaPort="$(_gen_unique_port)" || return 1
            break
        fi
        if ! [[ "${hysteriaPort}" =~ ^[0-9]+$ ]] || ((hysteriaPort < 1 || hysteriaPort > 65535)); then
            echoContent red " ---> 端口不合法，请输入 1-65535 之间的数字"
            hysteriaPort=
            continue
        fi
        if _isPortInUse "${hysteriaPort}"; then
            echoContent red " ---> 端口 ${hysteriaPort} 已被占用，请更换"
            hysteriaPort=
            continue
        fi
        break
    done
    _allocated_ports+=("${hysteriaPort}")
    echoContent green "\n ---> 端口: ${hysteriaPort}"
    allowPort "${hysteriaPort}"
    allowPort "${hysteriaPort}" "udp"
}

# 初始化hysteria网络信息
initHysteria2Network() {

    echoContent yellow "请输入本地带宽峰值的下行速度（默认：100，单位：Mbps）"
    read -r -e -p "下行速度:" hysteria2ClientDownloadSpeed
    if [[ -z "${hysteria2ClientDownloadSpeed}" ]] || ! [[ "${hysteria2ClientDownloadSpeed}" =~ ^[0-9]+$ ]] || ((hysteria2ClientDownloadSpeed <= 0)); then
        if [[ -n "${hysteria2ClientDownloadSpeed}" ]]; then
            echoContent yellow " ---> 下行速度输入不合法，已回退默认值 100"
        fi
        hysteria2ClientDownloadSpeed=100
        echoContent green "\n ---> 下行速度: ${hysteria2ClientDownloadSpeed}\n"
    fi

    echoContent yellow "请输入本地带宽峰值的上行速度（默认：50，单位：Mbps）"
    read -r -e -p "上行速度:" hysteria2ClientUploadSpeed
    if [[ -z "${hysteria2ClientUploadSpeed}" ]] || ! [[ "${hysteria2ClientUploadSpeed}" =~ ^[0-9]+$ ]] || ((hysteria2ClientUploadSpeed <= 0)); then
        if [[ -n "${hysteria2ClientUploadSpeed}" ]]; then
            echoContent yellow " ---> 上行速度输入不合法，已回退默认值 50"
        fi
        hysteria2ClientUploadSpeed=50
        echoContent green "\n ---> 上行速度: ${hysteria2ClientUploadSpeed}\n"
    fi
}

# 读取hysteria2端口跳跃配置
readHysteriaPortHopping() {
    if [[ -n "${hysteriaPort}" ]]; then
        if iptables-save | grep -q "mack-a_hysteria2_portHopping"; then
            portHopping=
            portHopping=$(iptables-save | grep "mack-a_hysteria2_portHopping" | cut -d " " -f 8)
            portHoppingStart=$(echo "${portHopping}" | cut -d ":" -f 1)
            portHoppingEnd=$(echo "${portHopping}" | cut -d ":" -f 2)
        fi
    fi
}

# firewalld设置端口跳跃
addFirewalldPortHopping() {

    local start=$1
    local end=$2
    local targetPort=$3
    for port in $(seq "$start" "$end"); do
        sudo firewall-cmd --permanent --add-forward-port=port="${port}":proto=udp:toport="${targetPort}"
    done
    sudo firewall-cmd --reload
}

# 端口跳跃
addPortHopping() {
    local type=$1
    local targetPort=$2
    if [[ -n "${portHoppingStart}" || -n "${portHoppingEnd}" ]]; then
        echoContent red " ---> 已添加不可重复添加，可删除后重新添加"
        exit 0
    fi
    if [[ "${release}" == "centos" ]]; then
        if ! systemctl status firewalld 2>/dev/null | grep -q "active (running)"; then
            echoContent red " ---> 未启动firewalld防火墙，无法设置端口跳跃。"
            exit 0
        fi
    fi

    echoContent skyBlue "\n进度 1/1 : 端口跳跃"
    echoContent red "\n=============================================================="
    echoContent yellow "# 注意事项\n"
    echoContent yellow "仅支持Hysteria2、Tuic"
    echoContent yellow "端口跳跃的起始位置为30000"
    echoContent yellow "端口跳跃的结束位置为40000"
    echoContent yellow "可以在30000-40000范围中选一段"
    echoContent yellow "建议1000个左右"
    echoContent yellow "注意不要和其他的端口跳跃设置范围一样，设置相同会覆盖。"

    echoContent yellow "请输入端口跳跃的范围，例如[30000-31000]"

    read -r -e -p "范围:" portHoppingRange
    if [[ -z "${portHoppingRange}" ]]; then
        echoContent red " ---> 范围不可为空"
        addPortHopping "${type}" "${targetPort}"
    elif echo "${portHoppingRange}" | grep -q "-"; then

        local portStart=
        local portEnd=
        portStart=$(echo "${portHoppingRange}" | awk -F '-' '{print $1}')
        portEnd=$(echo "${portHoppingRange}" | awk -F '-' '{print $2}')

        if [[ -z "${portStart}" || -z "${portEnd}" ]]; then
            echoContent red " ---> 范围不合法"
            addPortHopping "${type}" "${targetPort}"
        elif ((portStart < 30000 || portStart > 40000 || portEnd < 30000 || portEnd > 40000 || portEnd < portStart)); then
            echoContent red " ---> 范围不合法"
            addPortHopping "${type}" "${targetPort}"
        else
            echoContent green "\n端口范围: ${portHoppingRange}\n"
            if [[ "${release}" == "centos" ]]; then
                sudo firewall-cmd --permanent --add-masquerade
                sudo firewall-cmd --reload
                addFirewalldPortHopping "${portStart}" "${portEnd}" "${targetPort}"
                if ! sudo firewall-cmd --list-forward-ports | grep -q "toport=${targetPort}"; then
                    echoContent red " ---> 端口跳跃添加失败"
                    exit 0
                fi
            else
                iptables -t nat -A PREROUTING -p udp --dport "${portStart}:${portEnd}" -m comment --comment "mack-a_${type}_portHopping" -j DNAT --to-destination ":${targetPort}"
                sudo netfilter-persistent save
                if ! iptables-save | grep -q "mack-a_${type}_portHopping"; then
                    echoContent red " ---> 端口跳跃添加失败"
                    exit 0
                fi
            fi
            allowPort "${portStart}:${portEnd}" udp
            echoContent green " ---> 端口跳跃添加成功"
        fi
    fi
}

# 读取端口跳跃的配置
readPortHopping() {
    local type=$1
    local targetPort=$2
    local portHoppingStart=
    local portHoppingEnd=

    if [[ "${release}" == "centos" ]]; then
        portHoppingStart=$(sudo firewall-cmd --list-forward-ports | grep "toport=${targetPort}" | head -1 | cut -d ":" -f 1 | cut -d "=" -f 2)
        portHoppingEnd=$(sudo firewall-cmd --list-forward-ports | grep "toport=${targetPort}" | tail -n 1 | cut -d ":" -f 1 | cut -d "=" -f 2)
    else
        if iptables-save | grep -q "mack-a_${type}_portHopping"; then
            local portHopping=
            portHopping=$(iptables-save | grep "mack-a_${type}_portHopping" | cut -d " " -f 8)

            portHoppingStart=$(echo "${portHopping}" | cut -d ":" -f 1)
            portHoppingEnd=$(echo "${portHopping}" | cut -d ":" -f 2)
        fi
    fi
    if [[ "${type}" == "hysteria2" ]]; then
        hysteria2PortHoppingStart="${portHoppingStart}"
        hysteria2PortHoppingEnd=${portHoppingEnd}
        hysteria2PortHopping="${portHoppingStart}-${portHoppingEnd}"
    elif [[ "${type}" == "tuic" ]]; then
        tuicPortHoppingStart="${portHoppingStart}"
        tuicPortHoppingEnd="${portHoppingEnd}"
        #        tuicPortHopping="${portHoppingStart}-${portHoppingEnd}"
    fi
}
# 删除端口跳跃iptables规则
deletePortHoppingRules() {
    local type=$1
    local start=$2
    local end=$3
    local targetPort=$4

    if [[ "${release}" == "centos" ]]; then
        for port in $(seq "${start}" "${end}"); do
            sudo firewall-cmd --permanent --remove-forward-port=port="${port}":proto=udp:toport="${targetPort}"
        done
        sudo firewall-cmd --reload
    else
        iptables -t nat -L PREROUTING --line-numbers | grep "mack-a_${type}_portHopping" | awk '{print $1}' | sort -rn | while read -r line; do
            iptables -t nat -D PREROUTING "${line}"
        done
        sudo netfilter-persistent save 2>/dev/null
    fi
}

# 端口跳跃菜单
portHoppingMenu() {
    local type=$1
    # 判断iptables是否存在
    if ! command -v iptables >/dev/null 2>&1; then
        echoContent red " ---> 无法识别iptables工具，无法使用端口跳跃，退出安装"
        exit 0
    fi

    local targetPort=
    local portHoppingStart=
    local portHoppingEnd=

    if [[ "${type}" == "hysteria2" ]]; then
        readPortHopping "${type}" "${singBoxHysteria2Port}"
        targetPort=${singBoxHysteria2Port}
        portHoppingStart=${hysteria2PortHoppingStart}
        portHoppingEnd=${hysteria2PortHoppingEnd}
    elif [[ "${type}" == "tuic" ]]; then
        readPortHopping "${type}" "${singBoxTuicPort}"
        targetPort=${singBoxTuicPort}
        portHoppingStart=${tuicPortHoppingStart}
        portHoppingEnd=${tuicPortHoppingEnd}
    fi

    echoContent skyBlue "\n进度 1/1 : 端口跳跃"
    echoContent red "\n=============================================================="
    echoContent yellow "1.添加端口跳跃"
    echoContent yellow "2.删除端口跳跃"
    echoContent yellow "3.查看端口跳跃"
    read -r -e -p "请选择:" selectPortHoppingStatus
    if [[ "${selectPortHoppingStatus}" == "1" ]]; then
        addPortHopping "${type}" "${targetPort}"
    elif [[ "${selectPortHoppingStatus}" == "2" ]]; then
        deletePortHoppingRules "${type}" "${portHoppingStart}" "${portHoppingEnd}" "${targetPort}"
        echoContent green " ---> 删除成功"
    elif [[ "${selectPortHoppingStatus}" == "3" ]]; then
        if [[ -n "${portHoppingStart}" && -n "${portHoppingEnd}" ]]; then
            echoContent green " ---> 当前端口跳跃范围为: ${portHoppingStart}-${portHoppingEnd}"
        else
            echoContent yellow " ---> 未设置端口跳跃"
        fi
    else
        portHoppingMenu "${type}"
    fi
}

# 初始化tuic端口
initTuicPort() {
    readSingBoxConfig
    if [[ -n "${tuicPort}" ]]; then
        read -r -e -p "读取到上次安装时的端口(${tuicPort})，是否使用？[y/n]:" historyTuicPortStatus
        if [[ "${historyTuicPortStatus}" == "y" ]]; then
            echoContent yellow "\n ---> 端口: ${tuicPort}"
            allowPort "${tuicPort}"
            allowPort "${tuicPort}" "udp"
            return 0
        fi
        tuicPort=
    fi

    while true; do
        echoContent yellow "请输入TUIC端口[回车自动分配空闲端口]，不可与其他服务重复"
        read -r -e -p "端口:" tuicPort
        if [[ -z "${tuicPort}" ]]; then
            tuicPort="$(_gen_unique_port)" || return 1
            break
        fi
        if ! [[ "${tuicPort}" =~ ^[0-9]+$ ]] || ((tuicPort < 1 || tuicPort > 65535)); then
            echoContent red " ---> 端口不合法，请输入 1-65535 之间的数字"
            tuicPort=
            continue
        fi
        if _isPortInUse "${tuicPort}"; then
            echoContent red " ---> 端口 ${tuicPort} 已被占用，请更换"
            tuicPort=
            continue
        fi
        break
    done
    _allocated_ports+=("${tuicPort}")
    echoContent green "\n ---> 端口: ${tuicPort}"
    allowPort "${tuicPort}"
    allowPort "${tuicPort}" "udp"
}

# 初始化tuic的协议
initTuicProtocol() {
    if [[ -n "${tuicAlgorithm}" && -z "${lastInstallationConfig}" ]]; then
        read -r -e -p "读取到上次使用的算法，是否使用 ？[y/n]:" historyTuicAlgorithm
        if [[ "${historyTuicAlgorithm}" != "y" ]]; then
            tuicAlgorithm=
        else
            echoContent yellow "\n ---> 算法: ${tuicAlgorithm}\n"
        fi
    elif [[ -n "${tuicAlgorithm}" && -n "${lastInstallationConfig}" ]]; then
        echoContent yellow "\n ---> 算法: ${tuicAlgorithm}\n"
    fi

    if [[ -z "${tuicAlgorithm}" ]]; then

        echoContent skyBlue "\n请选择算法类型"
        echoContent red "=============================================================="
        echoContent yellow "1.bbr(默认)"
        echoContent yellow "2.cubic"
        echoContent yellow "3.new_reno"
        echoContent red "=============================================================="
        read -r -e -p "请选择:" selectTuicAlgorithm
        case ${selectTuicAlgorithm} in
        1)
            tuicAlgorithm="bbr"
            ;;
        2)
            tuicAlgorithm="cubic"
            ;;
        3)
            tuicAlgorithm="new_reno"
            ;;
        *)
            tuicAlgorithm="bbr"
            ;;
        esac
        echoContent yellow "\n ---> 算法: ${tuicAlgorithm}\n"
    fi
}

# 初始化tuic配置
#initTuicConfig() {
#    echoContent skyBlue "\n进度 $1/${totalProgress} : 初始化Tuic配置"
#
#    initTuicPort
#    initTuicProtocol
#    cat <<EOF >${V2RAY_AGENT_BASE}/tuic/conf/config.json
#{
#    "server": "[::]:${tuicPort}",
#    "users": $(initXrayClients 9),
#    "certificate": "${V2RAY_AGENT_BASE}/tls/${currentHost}.crt",
#    "private_key": "${V2RAY_AGENT_BASE}/tls/${currentHost}.key",
#    "congestion_control":"${tuicAlgorithm}",
#    "alpn": ["h3"],
#    "log_level": "warn"
#}
#EOF
#}

# 初始化singbox route配置（sing-box 1.12+ 已移除 geosite.db，统一使用 SagerNet .srs 二进制 rule_set）

# 添加sing-box路由规则
addSingBoxRouteRule() {
    local outboundTag=$1
    # 域名列表
    local domainList=$2
    # 路由文件名称
    local routingName=$3
    # 读取上次安装内容
    if [[ -f "${singBoxConfigPath}${routingName}.json" ]]; then
        read -r -e -p "读取到上次的配置，是否保留 ？[y/n]:" historyRouteStatus
        if [[ "${historyRouteStatus}" == "y" ]]; then
            local _oldRuleSet _oldRegex
            _oldRuleSet=$(jq -r '.route.rules[0].rule_set[]? // empty' "${singBoxConfigPath}${routingName}.json" 2>/dev/null | awk -F "[_]" '{print $1}' | paste -sd ',')
            _oldRegex=$(jq -r '.route.rules[0].domain_regex[]? // empty' "${singBoxConfigPath}${routingName}.json" 2>/dev/null | awk -F "[*]" '{print $2}' | paste -sd ',' | sed 's/\\//g')
            domainList="${domainList},${_oldRuleSet},${_oldRegex}"
        fi

    fi
    local rules=
    rules=$(initSingBoxRules "${domainList}" "${routingName}")
    # domain精确匹配规则
    local domainRules=
    domainRules=$(echo "${rules}" | jq .domainRules)

    # ruleSet规则集
    local ruleSet=
    ruleSet=$(echo "${rules}" | jq .ruleSet)

    # ruleSet规则tag
    local ruleSetTag=[]
    if [[ "$(echo "${ruleSet}" | jq '.|length')" != "0" ]]; then
        ruleSetTag=$(echo "${ruleSet}" | jq '.|map(.tag)')
    fi
    # sing-box 1.11+ 已弃用/移除 block outbound，统一使用 action: "reject"
    local actionLine="\"outbound\": \"${outboundTag}\""
    if [[ "${outboundTag}" == "reject" || "${outboundTag}" == *block* ]]; then
        actionLine="\"action\": \"reject\""
    fi
    if [[ -n "${singBoxConfigPath}" ]]; then
        cat <<EOF >"${singBoxConfigPath}${routingName}.json"
{
  "route": {
    "rules": [
      {
        "rule_set":${ruleSetTag},
        "domain_regex":${domainRules},
        ${actionLine}
      }
    ],
    "rule_set":${ruleSet}
  }
}
EOF
        jq 'if .route.rule_set == [] then del(.route.rule_set) else . end | if .route.rules[0].rule_set == [] then del(.route.rules[0].rule_set) else . end | if .route.rules[0].domain_regex == [] then del(.route.rules[0].domain_regex) else . end' "${singBoxConfigPath}${routingName}.json" >"${singBoxConfigPath}${routingName}_tmp.json" && mv "${singBoxConfigPath}${routingName}_tmp.json" "${singBoxConfigPath}${routingName}.json"
    fi

}

# 移除sing-box route rule
removeSingBoxRouteRule() {
    local outboundTag=$1
    local delRules
    if [[ -f "${singBoxConfigPath}${outboundTag}_route.json" ]]; then
        if [[ "${outboundTag}" == "reject" || "${outboundTag}" == *block* ]]; then
            delRules=$(jq -r 'del(.route.rules[] | select(.action=="reject" or .outbound=="'"${outboundTag}"'"))' "${singBoxConfigPath}${outboundTag}_route.json")
        else
            delRules=$(jq -r 'del(.route.rules[] | select(.outbound=="'"${outboundTag}"'"))' "${singBoxConfigPath}${outboundTag}_route.json")
        fi
        echo "${delRules}" >"${singBoxConfigPath}${outboundTag}_route.json"
    fi
}

# 确保 dns.json 包含 tag="local" 服务器（sing-box 1.14 domain_resolver 必需）
_ensureSingBoxLocalDNS() {
    local _dnsFile="${singBoxConfigPath}dns.json"
    if [[ ! -f "${_dnsFile}" ]]; then
        cat <<EOF >"${_dnsFile}"
{
  "dns": {
    "servers": [
      {
        "tag": "local",
        "type": "local"
      }
    ]
  }
}
EOF
        return 0
    fi
    if ! jq -e '.dns.servers[]? | select(.tag=="local")' "${_dnsFile}" >/dev/null 2>&1; then
        local _tmpDns
        _tmpDns=$(jq '.dns.servers = ([.dns.servers[]?] + [{"tag":"local","type":"local"}])' "${_dnsFile}")
        if [[ -n "${_tmpDns}" ]]; then
            printf '%s\n' "${_tmpDns}" >"${_dnsFile}"
        fi
    fi
}

# 添加sing-box出站
addSingBoxOutbound() {
    local tag=$1
    local type="ipv4"
    local detour=${2:-}
    if echo "${tag}" | grep -q "IPv6"; then
        type=ipv6
    fi
    if [[ -n "${detour}" ]]; then
        _ensureSingBoxLocalDNS
        cat <<EOF >"${singBoxConfigPath}${tag}.json"
{
     "outbounds": [
        {
             "type": "direct",
             "tag": "${tag}",
             "detour": "${detour}",
             "domain_resolver": {
                 "server": "local",
                 "strategy": "${type}_only"
             }
        }
    ]
}
EOF
    elif echo "${tag}" | grep -q "direct"; then

        cat <<EOF >"${singBoxConfigPath}${tag}.json"
{
     "outbounds": [
        {
             "type": "direct",
             "tag": "${tag}"
        }
    ]
}
EOF
    elif [[ "${tag}" == "reject" ]] || echo "${tag}" | grep -q "block"; then
        # sing-box 1.11+ 已移除 block outbound，屏蔽动作改为路由规则 action: "reject"
        rm -f "${singBoxConfigPath}${tag}.json" >/dev/null 2>&1
        return 0
    else
        _ensureSingBoxLocalDNS
        cat <<EOF >"${singBoxConfigPath}${tag}.json"
{
     "outbounds": [
        {
             "type": "direct",
             "tag": "${tag}",
             "domain_resolver": {
                 "server": "local",
                 "strategy": "${type}_only"
             }
        }
    ]
}
EOF
    fi
}

# 添加Xray-core 出站
addXrayOutbound() {
    local tag=$1
    local domainStrategy=

    if echo "${tag}" | grep -q "IPv4"; then
        domainStrategy="ForceIPv4"
    elif echo "${tag}" | grep -q "IPv6"; then
        domainStrategy="ForceIPv6"
    fi

    if [[ -n "${domainStrategy}" ]]; then
        cat <<EOF >"${V2RAY_AGENT_BASE}/xray/conf/${tag}.json"
{
    "outbounds":[
        {
            "protocol":"freedom",
            "settings":{
                "domainStrategy":"${domainStrategy}"
            },
            "tag":"${tag}"
        }
    ]
}
EOF
    fi
    # direct
    if echo "${tag}" | grep -q "direct"; then
        cat <<EOF >"${V2RAY_AGENT_BASE}/xray/conf/${tag}.json"
{
    "outbounds":[
        {
            "protocol":"freedom",
            "settings": {
                "domainStrategy":"UseIP"
            },
            "tag":"${tag}"
        }
    ]
}
EOF
    fi
    # blackhole
    if echo "${tag}" | grep -q "blackhole"; then
        cat <<EOF >"${V2RAY_AGENT_BASE}/xray/conf/${tag}.json"
{
    "outbounds":[
        {
            "protocol":"blackhole",
            "tag":"${tag}"
        }
    ]
}
EOF
    fi
    # socks5 outbound
    if echo "${tag}" | grep -q "socks5"; then
        cat <<EOF >"${V2RAY_AGENT_BASE}/xray/conf/${tag}.json"
{
  "outbounds": [
    {
      "protocol": "socks",
      "tag": "${tag}",
      "settings": {
        "servers": [
          {
            "address": "${socks5RoutingOutboundIP}",
            "port": ${socks5RoutingOutboundPort},
            "users": [
              {
                "user": "${socks5RoutingOutboundUserName}",
                "pass": "${socks5RoutingOutboundPassword}"
              }
            ]
          }
        ]
      }
    }
  ]
}
EOF
    fi
    if echo "${tag}" | grep -q "wireguard_out_IPv4"; then
        cat <<EOF >"${V2RAY_AGENT_BASE}/xray/conf/${tag}.json"
{
  "outbounds": [
    {
      "protocol": "wireguard",
      "settings": {
        "secretKey": "${secretKeyWarpReg}",
        "address": [
          "${address}"
        ],
        "peers": [
          {
            "publicKey": "${publicKeyWarpReg}",
            "allowedIPs": [
              "0.0.0.0/0",
              "::/0"
            ],
            "endpoint": "162.159.192.1:2408"
          }
        ],
        "reserved": ${reservedWarpReg},
        "mtu": 1280
      },
      "tag": "${tag}"
    }
  ]
}
EOF
    fi
    if echo "${tag}" | grep -q "wireguard_out_IPv6"; then
        cat <<EOF >"${V2RAY_AGENT_BASE}/xray/conf/${tag}.json"
{
  "outbounds": [
    {
      "protocol": "wireguard",
      "settings": {
        "secretKey": "${secretKeyWarpReg}",
        "address": [
          "${address}"
        ],
        "peers": [
          {
            "publicKey": "${publicKeyWarpReg}",
            "allowedIPs": [
              "0.0.0.0/0",
              "::/0"
            ],
            "endpoint": "162.159.192.1:2408"
          }
        ],
        "reserved": ${reservedWarpReg},
        "mtu": 1280
      },
      "tag": "${tag}"
    }
  ]
}
EOF
    fi
    if echo "${tag}" | grep -q "vmess-out"; then
        cat <<EOF >"${V2RAY_AGENT_BASE}/xray/conf/${tag}.json"
{
  "outbounds": [
    {
      "tag": "${tag}",
      "protocol": "vmess",
      "streamSettings": {
        "network": "ws",
        "security": "tls",
        "tlsSettings": {},
        "wsSettings": {
          "path": "${setVMessWSTLSPath}"
        }
      },
      "mux": {
        "enabled": true,
        "concurrency": 8
      },
      "settings": {
        "vnext": [
          {
            "address": "${setVMessWSTLSAddress}",
            "port": "${setVMessWSTLSPort}",
            "users": [
              {
                "id": "${setVMessWSTLSUUID}",
                "security": "auto",
                "alterId": 0
              }
            ]
          }
        ]
      }
    }
  ]
}
EOF
    fi
}

# 删除 Xray-core出站
removeXrayOutbound() {
    local tag=$1
    if [[ -f "${V2RAY_AGENT_BASE}/xray/conf/${tag}.json" ]]; then
        rm -f "${V2RAY_AGENT_BASE}/xray/conf/${tag}.json" >/dev/null 2>&1
    fi
}
# 移除sing-box配置
removeSingBoxConfig() {

    local tag=$1
    if [[ -f "${singBoxConfigPath}${tag}.json" ]]; then
        rm -f "${singBoxConfigPath}${tag}.json"
    fi
}

# 初始化wireguard出站信息
addSingBoxWireGuardEndpoints() {
    local type=$1

    readConfigWarpReg

    cat <<EOF >"${singBoxConfigPath}wireguard_endpoints_${type}.json"
{
     "endpoints": [
        {
            "type": "wireguard",
            "tag": "wireguard_endpoints_${type}",
            "address": [
                "${address}"
            ],
            "private_key": "${secretKeyWarpReg}",
            "peers": [
                {
                  "address": "162.159.192.1",
                  "port": 2408,
                  "public_key": "${publicKeyWarpReg}",
                  "reserved":${reservedWarpReg},
                  "allowed_ips": ["0.0.0.0/0","::/0"]
                }
            ]
        }
    ]
}
EOF
}

# 初始化 sing-box Hysteria2 配置
initSingBoxHysteria2Config() {
    echoContent skyBlue "\n进度 $1/${totalProgress} : 初始化Hysteria2配置"

    initHysteriaPort
    initHysteria2Network

    cat <<EOF >${V2RAY_AGENT_BASE}/sing-box/conf/config/hysteria2.json
{
    "inbounds": [
        {
            "type": "hysteria2",
            "listen": "::",
            "listen_port": ${hysteriaPort},
            "users": $(initXrayClients 6),
            "up_mbps":${hysteria2ClientDownloadSpeed},
            "down_mbps":${hysteria2ClientUploadSpeed},
            "tls": {
                "enabled": true,
                "server_name":"${currentHost}",
                "alpn": [
                    "h3"
                ],
                "certificate_path": "${V2RAY_AGENT_BASE}/tls/${currentHost}.crt",
                "key_path": "${V2RAY_AGENT_BASE}/tls/${currentHost}.key"
            }
        }
    ]
}
EOF
}

# sing-box Tuic安装
singBoxTuicInstall() {
    if [[ "${currentInstallProtocolType}" != *,3,* ]] && [[ "${currentInstallProtocolType}" != *,6,* ]] && [[ "${currentInstallProtocolType}" != *,9,* ]] && [[ "${currentInstallProtocolType}" != *,13,* ]]; then
        echoContent red "\n ---> 由于需要依赖证书，如安装Tuic，请先安装带有TLS标识协议"
        exit 0
    fi

    totalProgress=5
    installSingBox 1
    selectCustomInstallType=",9,"
    initSingBoxConfig custom 2 true
    installSingBoxService 3
    reloadCore
    showAccounts 4
}

# sing-box hy2安装
singBoxHysteria2Install() {
    if [[ "${currentInstallProtocolType}" != *,3,* ]] && [[ "${currentInstallProtocolType}" != *,6,* ]] && [[ "${currentInstallProtocolType}" != *,9,* ]] && [[ "${currentInstallProtocolType}" != *,13,* ]]; then
        echoContent red "\n ---> 由于需要依赖证书，如安装Hysteria2，请先安装带有TLS标识协议"
        exit 0
    fi

    totalProgress=5
    installSingBox 1
    selectCustomInstallType=",6,"
    initSingBoxConfig custom 2 true
    installSingBoxService 3
    reloadCore
    showAccounts 4
}

# 合并config
singBoxMergeConfig() {
    rm -f ${V2RAY_AGENT_BASE}/sing-box/conf/config.json >/dev/null 2>&1
    ${V2RAY_AGENT_BASE}/sing-box/sing-box merge config.json -C ${V2RAY_AGENT_BASE}/sing-box/conf/config/ -D ${V2RAY_AGENT_BASE}/sing-box/conf/ >/dev/null 2>&1
}

# 初始化sing-box端口
# 已分配端口列表（安装过程中跟踪，避免重复）
declare -a _allocated_ports=()

# 保留端口（系统服务/常见服务端口）
_reserved_ports="22 80 81 443 307 8080 8443 9090 3306 5432 6379 27017"

# 判断指定端口是否已被 TCP 或 UDP 监听占用
_isPortInUse() {
    local port=$1
    if command -v ss >/dev/null 2>&1; then
        ss -tuln 2>/dev/null | awk '{print $5}' | grep -qE "[:.]${port}$" && return 0
    elif command -v netstat >/dev/null 2>&1; then
        netstat -tuln 2>/dev/null | awk '{print $4}' | grep -qE "[:.]${port}$" && return 0
    fi
    return 1
}

# 生成不重复的随机端口（10000-65535，同时避开保留端口、已分配端口及 TCP/UDP 已占用端口）
_gen_unique_port() {
    local port
    local max_attempts=500
    local attempt=0
    while ((attempt < max_attempts)); do
        attempt=$((attempt + 1))
        port=$((RANDOM % 55536 + 10000))
        case " ${_reserved_ports} " in
            *" ${port} "*) continue ;;
        esac
        case " ${_allocated_ports[*]} " in
            *" ${port} "*) continue ;;
        esac
        if _isPortInUse "${port}"; then
            continue
        fi
        _allocated_ports+=("${port}")
        echo "${port}"
        return 0
    done
    echoContent red " ---> 未找到可用端口(尝试500次)" >&2
    return 1
}

initSingBoxPort() {
    local port=$1
    if [[ -n "${port}" && -n "${lastInstallationConfig}" ]]; then
        _allocated_ports+=("${port}")
        echo "${port}"
        return
    fi
    port=$(_gen_unique_port)
    allowPort "${port}"
    allowPort "${port}" "udp"
    echoContent green " ---> 分配端口: ${port}"
    echo "${port}"
}

# 为 VMess+TLS+WS 自动选择 Cloudflare 小黄云支持的 HTTPS/WSS 端口（优先 2087）
_initCFVMessWSPort() {
    local existingPort=$1
    if [[ -n "${existingPort}" && -n "${lastInstallationConfig}" ]]; then
        _allocated_ports+=("${existingPort}")
        echo "${existingPort}"
        return
    fi
    local cfPorts=(2087 2053 2083 2096 8443 443)
    local p used=false
    for p in "${cfPorts[@]}"; do
        used=false
        local ap
        for ap in "${_allocated_ports[@]}"; do
            if [[ "${ap}" == "${p}" ]]; then
                used=true
                break
            fi
        done
        if [[ "${used}" == "true" ]]; then
            continue
        fi
        if command -v ss >/dev/null 2>&1 && ss -tln 2>/dev/null | awk '{print $4}' | grep -qE "[:.]${p}$"; then
            continue
        elif command -v netstat >/dev/null 2>&1 && netstat -tln 2>/dev/null | awk '{print $4}' | grep -qE "[:.]${p}$"; then
            continue
        fi
        _allocated_ports+=("${p}")
        allowPort "${p}"
        echoContent green " ---> 分配 CF HTTPS 兼容端口: ${p}"
        echo "${p}"
        return
    done
    # 若 6 个 CF HTTPS 端口全被占用，回退随机端口并提示
    echoContent yellow " ---> Cloudflare 默认 HTTPS 端口(2087/2053/2083/2096/8443/443)均已被占用，回退随机端口（需配合 CF Origin Rules 或直连）"
    initSingBoxPort ""
}
# 选择 VMess+WS 接入模式（默认临时 Argo 隧道，无需配置固定隧道）
_selectVMessWSMode() {
    echoContent skyBlue "\n请选择 VMess+WS 接入模式"
    echoContent red "=============================================================="
    echoContent yellow "1. CF Argo 临时隧道（默认，免域名 / 免证书 / 免 Token，自动分配 *.trycloudflare.com）"
    echoContent yellow "2. CF Argo 固定隧道（可选，填入 CF Tunnel Token + 固定域名，与临时隧道可共存）"
    echoContent yellow "3. 直连 / CF 小黄云（需自有域名与 ACME 正式证书，监听 2087/2053/2083/2096/8443/443）"
    echoContent red "=============================================================="
    local _wsModeChoice=""
    read -r -e -p "请选择 [默认1]:" _wsModeChoice
    case "${_wsModeChoice}" in
    2)
        _selectedVMessWSMode="fixed"
        echoContent yellow " ---> 已选择：CF Argo 固定隧道模式（装好服务后将提示输入 Token 和固定域名）"
        ;;
    3)
        _selectedVMessWSMode="direct"
        echoContent yellow " ---> 已选择：直连 / CF 小黄云模式（需要域名与 ACME 正式证书）"
        ;;
    ""|1)
        _selectedVMessWSMode="quick"
        echoContent green " ---> 已选择：CF Argo 临时隧道模式（免域名 / 免 Token，自动全链路验证）"
        ;;
    *)
        echoContent yellow " ---> 未识别选项，默认使用 CF Argo 临时隧道模式"
        _selectedVMessWSMode="quick"
        ;;
    esac
}

# 解析临时 Argo 域名（过滤 api.trycloudflare.com）
_extractArgoQuickDomain() {
    local _logFile=$1
    if [[ ! -s "${_logFile}" ]]; then
        return 1
    fi
    grep -Eo 'https://[a-zA-Z0-9-]+\.trycloudflare\.com' "${_logFile}" 2>/dev/null \
        | sed 's|^https://||' \
        | grep -vx 'api.trycloudflare.com' \
        | tail -n 1
}

# 安装并严格验证 cloudflared 二进制（架构 / ELF 文件头 / SHA256 / --version）
installCloudflared() {
    mkdir -p "${_argoDir}" >/dev/null 2>&1
    if [[ -x "${_argoBin}" ]] && "${_argoBin}" --version >/dev/null 2>&1; then
        echoContent green " ---> [验证通过] 已检测到可用 cloudflared: $(${_argoBin} --version 2>&1 | head -1)"
        return 0
    fi

    local _arch _assetName
    _arch=$(uname -m)
    case "${_arch}" in
    x86_64|amd64)
        _assetName="cloudflared-linux-amd64"
        ;;
    aarch64|arm64)
        _assetName="cloudflared-linux-arm64"
        ;;
    *)
        echoContent red " ---> [验证失败] 不支持的系统架构: ${_arch}（仅支持 amd64 / arm64）"
        return 1
        ;;
    esac

    echoContent yellow " ---> 正在获取 cloudflared 最新版本信息 (${_assetName})..."
    local _apiMeta _dlUrl _expectedSha _tmpBin
    _tmpBin="${_argoBin}.tmp"
    rm -f "${_tmpBin}" >/dev/null 2>&1
    _dlUrl="https://github.com/cloudflare/cloudflared/releases/latest/download/${_assetName}"
    _expectedSha=""

    _apiMeta=$(curl -fsSL --connect-timeout 10 --max-time 20 "https://api.github.com/repos/cloudflare/cloudflared/releases/latest" 2>/dev/null || true)
    if [[ -n "${_apiMeta}" ]]; then
        local _apiUrl _apiDigest
        _apiUrl=$(printf '%s' "${_apiMeta}" | jq -r --arg name "${_assetName}" '.assets[]? | select(.name==$name) | .browser_download_url' 2>/dev/null | head -1)
        _apiDigest=$(printf '%s' "${_apiMeta}" | jq -r --arg name "${_assetName}" '.assets[]? | select(.name==$name) | .digest // empty' 2>/dev/null | head -1)
        if [[ -n "${_apiUrl}" ]]; then
            _dlUrl="${_apiUrl}"
        fi
        if [[ "${_apiDigest}" =~ ^sha256:([0-9a-fA-F]{64})$ ]]; then
            _expectedSha="${BASH_REMATCH[1],,}"
        fi
    fi

    echoContent yellow " ---> 正在下载 cloudflared: ${_dlUrl}"
    if ! curl -fsSL --retry 3 --retry-delay 2 --connect-timeout 15 --max-time 180 -o "${_tmpBin}" "${_dlUrl}"; then
        echoContent red " ---> [验证失败] cloudflared 下载失败，请检查 VPS 到 GitHub 的网络连接"
        rm -f "${_tmpBin}" >/dev/null 2>&1
        return 1
    fi

    # 验证 1：非空且为 ELF 二进制
    if [[ ! -s "${_tmpBin}" ]]; then
        echoContent red " ---> [验证失败] 下载的 cloudflared 文件为空"
        rm -f "${_tmpBin}" >/dev/null 2>&1
        return 1
    fi
    local _magic
    _magic=$(od -An -tx1 -N4 "${_tmpBin}" 2>/dev/null | tr -d ' \n')
    if [[ "${_magic}" != "7f454c46" ]]; then
        echoContent red " ---> [验证失败] 下载文件不是有效的 Linux ELF 可执行文件 (magic=${_magic})"
        rm -f "${_tmpBin}" >/dev/null 2>&1
        return 1
    fi
    echoContent green " ---> [验证通过 1/3] cloudflared 文件非空且 ELF 头校验通过"

    # 验证 2：SHA256 校验（如 GitHub API 返回 digest）
    if [[ -n "${_expectedSha}" ]]; then
        local _actualSha
        if command -v sha256sum >/dev/null 2>&1; then
            _actualSha=$(sha256sum "${_tmpBin}" | awk '{print tolower($1)}')
        elif command -v openssl >/dev/null 2>&1; then
            _actualSha=$(openssl dgst -sha256 "${_tmpBin}" | awk '{print tolower($NF)}')
        else
            echoContent yellow " ---> [警告] 系统缺少 sha256sum/openssl，跳过 SHA256 校验"
            _actualSha="${_expectedSha}"
        fi
        if [[ "${_actualSha}" != "${_expectedSha}" ]]; then
            echoContent red " ---> [验证失败] cloudflared SHA256 校验不匹配！预期=${_expectedSha}，实际=${_actualSha}"
            rm -f "${_tmpBin}" >/dev/null 2>&1
            return 1
        fi
        echoContent green " ---> [验证通过 2/3] cloudflared SHA256 校验一致 (${_expectedSha:0:12}...)"
    else
        echoContent yellow " ---> [提示 2/3] GitHub API 未返回 SHA256 digest（可能触发限流），跳过摘要比对"
    fi

    # 验证 3：可执行性与 --version 检查后原子替换
    chmod 755 "${_tmpBin}"
    local _verOut
    if ! _verOut=$("${_tmpBin}" --version 2>&1); then
        echoContent red " ---> [验证失败] cloudflared 无法执行: ${_verOut}"
        rm -f "${_tmpBin}" >/dev/null 2>&1
        return 1
    fi
    mv -f "${_tmpBin}" "${_argoBin}"
    if ! "${_argoBin}" --version >/dev/null 2>&1; then
        echoContent red " ---> [验证失败] 安装后的 ${_argoBin} --version 校验失败"
        return 1
    fi
    echoContent green " ---> [验证通过 3/3] cloudflared 安装完成: $(echo "${_verOut}" | head -1)"
    return 0
}

# 验证本地 sing-box VMess+WS 源站（配置/端口/进程/WS握手）
_verifyArgoOriginWS() {
    local _wsConf="${V2RAY_AGENT_BASE}/sing-box/conf/config/05_VMess_WS_inbounds.json"
    if [[ ! -f "${_wsConf}" ]]; then
        echoContent red " ---> [源站验证失败] 未找到 ${_wsConf}，请先安装协议 3 (VMess+WS)"
        return 1
    fi
    if ! jq -e . "${_wsConf}" >/dev/null 2>&1; then
        echoContent red " ---> [源站验证失败] ${_wsConf} JSON 格式损坏"
        return 1
    fi

    local _wsPort _wsPath _tlsEnabled
    _wsPort=$(jq -r '.inbounds[0].listen_port // empty' "${_wsConf}")
    _wsPath=$(jq -r '.inbounds[0].transport.path // empty' "${_wsConf}")
    _tlsEnabled=$(jq -r '.inbounds[0].tls.enabled // false' "${_wsConf}")
    if ! [[ "${_wsPort}" =~ ^[0-9]+$ ]] || ((_wsPort < 1 || _wsPort > 65535)); then
        echoContent red " ---> [源站验证失败] listen_port 非法: ${_wsPort}"
        return 1
    fi
    if [[ -z "${_wsPath}" || "${_wsPath:0:1}" != "/" ]]; then
        echoContent red " ---> [源站验证失败] transport.path 非法: ${_wsPath}"
        return 1
    fi
    if [[ "${_tlsEnabled}" == "true" ]]; then
        echoContent red " ---> [源站验证失败] 当前 VMess+WS 为直连 TLS 模式，无法直接挂载 HTTP Argo 临时隧道（请重装协议 3 并选择模式 1：CF Argo 临时隧道）"
        return 1
    fi

    # 检查 sing-box 进程
    if ! systemctl is-active --quiet sing-box 2>/dev/null && ! pgrep -f "sing-box/sing-box" >/dev/null 2>&1; then
        echoContent red " ---> [源站验证失败] sing-box 未运行，请先启动 sing-box"
        return 1
    fi

    # 等待本地端口监听（最多 10s）
    local _wait=0 _listening=false
    while ((_wait < 10)); do
        if command -v ss >/dev/null 2>&1 && ss -tln 2>/dev/null | awk '{print $4}' | grep -qE "[:.]${_wsPort}$"; then
            _listening=true
            break
        elif command -v netstat >/dev/null 2>&1 && netstat -tln 2>/dev/null | awk '{print $4}' | grep -qE "[:.]${_wsPort}$"; then
            _listening=true
            break
        elif (exec 3<>"/dev/tcp/127.0.0.1/${_wsPort}") 2>/dev/null; then
            exec 3<&- 3>&- 2>/dev/null || true
            _listening=true
            break
        fi
        sleep 1
        _wait=$((_wait + 1))
    done
    if [[ "${_listening}" != "true" ]]; then
        echoContent red " ---> [源站验证失败] 127.0.0.1:${_wsPort} 未在监听"
        return 1
    fi

    # 发送本地 HTTP/1.1 WebSocket 握手探针（注意 WS 101 会保持连接直至 --max-time 超时，不可用 || echo "000" 否则会拼成 101000）
    local _code=""
    _code=$(curl --http1.1 -sS -o /dev/null -w '%{http_code}' --max-time 3 \
        -H 'Connection: Upgrade' \
        -H 'Upgrade: websocket' \
        -H 'Sec-WebSocket-Version: 13' \
        -H 'Sec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==' \
        "http://127.0.0.1:${_wsPort}${_wsPath}" 2>/dev/null || true)
    [[ -z "${_code}" ]] && _code="000"
    case "${_code}" in
    101)
        echoContent green " ---> [源站验证通过] 127.0.0.1:${_wsPort}${_wsPath} WebSocket 握手成功 (HTTP 101)"
        ;;
    400|426)
        echoContent yellow " ---> [源站验证提示] 127.0.0.1:${_wsPort}${_wsPath} 可达 (HTTP ${_code})，服务已响应"
        ;;
    404)
        echoContent red " ---> [源站验证失败] 路径不匹配 (HTTP 404): ${_wsPath}"
        return 1
        ;;
    *)
        echoContent red " ---> [源站验证失败] 本地 WS 不可达 (HTTP ${_code}): http://127.0.0.1:${_wsPort}${_wsPath}"
        return 1
        ;;
    esac

    _verifiedArgoPort="${_wsPort}"
    _verifiedArgoPath="${_wsPath}"
    return 0
}

# 验证临时 Argo 域名公网 DNS 解析与 HTTPS/WSS 全链路连通性
_verifyArgoPublicEndpoint() {
    local _domain=$1
    local _wsPath=$2
    if ! [[ "${_domain}" =~ ^[a-zA-Z0-9.-]+\.[a-zA-Z]{2,}$ ]] || [[ "${_domain}" == "api.trycloudflare.com" ]]; then
        echoContent red " ---> [公网验证失败] 域名格式异常: ${_domain}"
        return 1
    fi

    # 1. DNS 解析（优先直查 1.1.1.1 绕过 systemd-resolved 初始 NXDOMAIN 负缓存）
    local _dnsOK=false _i _resolved="" _usedDirectDNS=false
    for _i in 1 2 3 4 5 6; do
        if command -v dig >/dev/null 2>&1; then
            _resolved=$(dig @1.1.1.1 +time=3 +tries=1 +short "${_domain}" A 2>/dev/null | grep -E '^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$' | head -1)
            if [[ -n "${_resolved}" ]]; then
                _usedDirectDNS=true
            else
                _resolved=$(dig +short "${_domain}" A 2>/dev/null | grep -E '^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$' | head -1)
            fi
        fi
        if [[ -z "${_resolved}" ]] && command -v getent >/dev/null 2>&1; then
            _resolved=$(getent hosts "${_domain}" 2>/dev/null | awk '{print $1}' | head -1)
        fi
        if [[ -z "${_resolved}" ]] && command -v nslookup >/dev/null 2>&1; then
            _resolved=$(nslookup "${_domain}" 2>/dev/null | awk '/^Address: / {print $2}' | grep -v '#' | head -1)
        fi
        if [[ -n "${_resolved}" ]]; then
            _dnsOK=true
            break
        fi
        sleep 2
    done
    if [[ "${_dnsOK}" != "true" ]]; then
        echoContent yellow " ---> [公网验证警告] DNS 暂未解析出 ${_domain}（新临时域名生效可能有延迟，稍后可用菜单 10 -> 2 复检）"
        return 1
    fi
    if [[ "${_usedDirectDNS}" == "true" ]]; then
        echoContent green " ---> [DNS验证通过] ${_domain} -> ${_resolved} (via 1.1.1.1)"
    else
        echoContent green " ---> [DNS验证通过] ${_domain} -> ${_resolved}"
    fi

    # 2. 公网 HTTPS/1.1 WebSocket 握手验证（本机 DNS 负缓存未过期时使用 --resolve 直连边缘 IP；防止超时拼接 101000）
    local _edgeCode="000"
    local -a _resolveArg=()
    if [[ "${_usedDirectDNS}" == "true" ]]; then
        _resolveArg=(--resolve "${_domain}:443:${_resolved}")
    fi
    for _i in 1 2 3 4; do
        _edgeCode=$(curl --http1.1 -sS -o /dev/null -w '%{http_code}' --connect-timeout 6 --max-time 5 \
            "${_resolveArg[@]}" \
            -H 'Connection: Upgrade' \
            -H 'Upgrade: websocket' \
            -H 'Sec-WebSocket-Version: 13' \
            -H 'Sec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==' \
            "https://${_domain}${_wsPath}" 2>/dev/null || true)
        [[ -z "${_edgeCode}" ]] && _edgeCode="000"
        if [[ "${_edgeCode}" == "101" ]]; then
            break
        fi
        sleep 2
    done
    case "${_edgeCode}" in
    101)
        echoContent green " ---> [公网WS验证通过] https://${_domain}${_wsPath} 全链路握手成功 (HTTP 101)"
        return 0
        ;;
    400|426)
        echoContent yellow " ---> [公网WS验证提示] 边缘已响应 (HTTP ${_edgeCode})，隧道基本可达；若客户端异常请检查 ${_argoLog}"
        return 0
        ;;
    *)
        echoContent yellow " ---> [公网WS验证警告] 边缘探针返回 HTTP ${_edgeCode}（常见于临时域名刚启动尚未同步或网络受限，稍后可用菜单 10 -> 2 复检）"
        return 1
        ;;
    esac
}

# 启动/重建临时 Argo 隧道（不配置固定隧道，6 步全流程验证）
setupArgoQuickTunnel() {
    echoContent skyBlue "\n==================== 启动并验证 CF Argo 临时隧道 ===================="
    echoContent yellow "说明：仅使用临时 Quick Tunnel（*.trycloudflare.com），无需登录 Cloudflare、无需配置固定隧道或域名证书"

    # 步骤 1：安装并验证 cloudflared
    echoContent skyBlue "\n[步骤 1/6] 安装/校验 cloudflared 二进制"
    if ! installCloudflared; then
        return 1
    fi

    # 步骤 2：验证本地 sing-box VMess+WS 源站
    echoContent skyBlue "\n[步骤 2/6] 验证本地 VMess+WS 源站"
    local _verifiedArgoPort="" _verifiedArgoPath=""
    if ! _verifyArgoOriginWS; then
        return 1
    fi

    # 步骤 3：写入 systemd 服务并验证进程启动
    echoContent skyBlue "\n[步骤 3/6] 配置并启动 ${_argoServiceName}（临时 HTTP/2 隧道）"
    mkdir -p "${_argoDir}" >/dev/null 2>&1
    systemctl stop "${_argoServiceName}" >/dev/null 2>&1 || true
    rm -f "${_argoLog}" "${_argoDir}/domain" >/dev/null 2>&1
    touch "${_argoLog}"
    chmod 600 "${_argoLog}"

    cat <<EOF >"${_argoServiceFile}"
[Unit]
Description=Cloudflare Argo Quick Tunnel for v2ray-agent VMess+WS
After=network-online.target sing-box.service
Wants=network-online.target

[Service]
Type=simple
ExecStart=${_argoBin} tunnel --no-autoupdate --protocol http2 --url http://127.0.0.1:${_verifiedArgoPort} --logfile ${_argoLog}
Restart=always
RestartSec=5
StandardOutput=null
StandardError=null

[Install]
WantedBy=multi-user.target
EOF

    systemctl daemon-reload
    if ! systemctl enable "${_argoServiceName}" >/dev/null 2>&1; then
        echoContent yellow " ---> [警告] 设置开机自启失败，继续尝试启动"
    fi
    if ! systemctl restart "${_argoServiceName}"; then
        echoContent red " ---> [验证失败] ${_argoServiceName} 启动失败"
        journalctl -u "${_argoServiceName}" -n 20 --no-pager 2>/dev/null || true
        return 1
    fi
    sleep 2
    if ! systemctl is-active --quiet "${_argoServiceName}"; then
        echoContent red " ---> [验证失败] ${_argoServiceName} 未处于 active 状态"
        journalctl -u "${_argoServiceName}" -n 20 --no-pager 2>/dev/null || true
        [[ -s "${_argoLog}" ]] && tail -n 20 "${_argoLog}"
        return 1
    fi
    echoContent green " ---> [验证通过] ${_argoServiceName} 已启动并处于 active 状态"

    # 步骤 4：提取并校验 *.trycloudflare.com 临时域名（最长等待 30s）
    echoContent skyBlue "\n[步骤 4/6] 等待并校验临时 *.trycloudflare.com 域名"
    local _wait=0 _domain=""
    while ((_wait < 30)); do
        if ! systemctl is-active --quiet "${_argoServiceName}"; then
            echoContent red " ---> [验证失败] 等待期间 ${_argoServiceName} 异常退出"
            [[ -s "${_argoLog}" ]] && tail -n 20 "${_argoLog}"
            return 1
        fi
        _domain=$(_extractArgoQuickDomain "${_argoLog}" || true)
        if [[ -n "${_domain}" ]]; then
            break
        fi
        sleep 1
        _wait=$((_wait + 1))
    done
    if [[ -z "${_domain}" ]]; then
        echoContent red " ---> [验证失败] 30 秒内未获取到合法的 *.trycloudflare.com 临时域名"
        [[ -s "${_argoLog}" ]] && tail -n 25 "${_argoLog}"
        return 1
    fi
    echoContent green " ---> [验证通过] 获取到临时域名: ${_domain}"
    local _regWait=0
    while ((_regWait < 15)); do
        if grep -q "Registered tunnel connection" "${_argoLog}" 2>/dev/null; then
            echoContent green " ---> [验证通过] 已建立到 Cloudflare 边缘的隧道连接 (${_regWait}s)"
            break
        fi
        sleep 1
        _regWait=$((_regWait + 1))
    done

    # 步骤 5：落盘状态并再次校验
    echoContent skyBlue "\n[步骤 5/6] 保存并校验隧道状态文件"
    printf '%s\n' "quick" >"${_argoDir}/mode"
    printf '%s\n' "${_verifiedArgoPort}" >"${_argoDir}/port"
    printf '%s\n' "${_domain}" >"${_argoDir}/domain"
    chmod 600 "${_argoDir}/mode" "${_argoDir}/port" "${_argoDir}/domain"
    if [[ "$(head -1 "${_argoDir}/domain" 2>/dev/null)" != "${_domain}" ]]; then
        echoContent red " ---> [验证失败] 写入 ${_argoDir}/domain 失败"
        return 1
    fi
    echoContent green " ---> [验证通过] 状态已保存至 ${_argoDir}/（每次重启服务将分配新临时域名）"

    # 步骤 6：公网 DNS + HTTPS/WSS 全链路验证
    echoContent skyBlue "\n[步骤 6/6] 验证公网 DNS 与 HTTPS/WSS 连通性"
    _verifyArgoPublicEndpoint "${_domain}" "${_verifiedArgoPath}" || true

    echoContent green "\n ---> Argo 临时隧道部署完成！临时地址: https://${_domain}（客户端端口 443，开启 TLS）"
    return 0
}

# 全面复检当前 Argo 临时隧道状态
verifyArgoTunnelStatus() {
    echoContent skyBlue "\n==================== 验证 CF Argo 临时隧道状态 ===================="
    local _ok=true
    _readArgoState

    if [[ -x "${_argoBin}" ]] && "${_argoBin}" --version >/dev/null 2>&1; then
        echoContent green " ---> [1/5] cloudflared 正常: $(${_argoBin} --version 2>&1 | head -1)"
    else
        echoContent red " ---> [1/5] cloudflared 缺失或无法执行"
        _ok=false
    fi

    if systemctl is-active --quiet "${_argoServiceName}" 2>/dev/null; then
        echoContent green " ---> [2/5] 服务 ${_argoServiceName} 运行中"
    else
        echoContent red " ---> [2/5] 服务 ${_argoServiceName} 未运行"
        _ok=false
    fi

    local _verifiedArgoPort="" _verifiedArgoPath=""
    if _verifyArgoOriginWS; then
        echoContent green " ---> [3/5] 源站 WS 校验通过"
    else
        echoContent red " ---> [3/5] 源站 WS 校验失败"
        _ok=false
    fi

    local _liveDomain=""
    _liveDomain=$(_extractArgoQuickDomain "${_argoLog}" || true)
    if [[ -n "${_liveDomain}" && "${_liveDomain}" != "${argoDomain}" ]]; then
        echoContent yellow " ---> [4/5] 检测到日志中的最新临时域名 (${_liveDomain}) 与缓存 (${argoDomain:-空}) 不一致，已自动同步！"
        printf '%s\n' "${_liveDomain}" >"${_argoDir}/domain"
        argoDomain="${_liveDomain}"
    fi
    if [[ -n "${argoDomain}" ]]; then
        echoContent green " ---> [4/5] 临时域名有效: ${argoDomain}"
    else
        echoContent red " ---> [4/5] 未获取到有效临时域名"
        _ok=false
    fi

    if [[ -n "${argoDomain}" && -n "${_verifiedArgoPath}" ]]; then
        if _verifyArgoPublicEndpoint "${argoDomain}" "${_verifiedArgoPath}"; then
            echoContent green " ---> [5/5] 公网全链路校验通过"
        else
            echoContent yellow " ---> [5/5] 公网全链路校验未完全通过（详见上方提示）"
            _ok=false
        fi
    else
        echoContent red " ---> [5/5] 跳过公网验证（缺少域名或源站路径）"
        _ok=false
    fi

    if [[ "${_ok}" == "true" ]]; then
        echoContent green "\n ---> 全部验证通过！"
        return 0
    fi
    echoContent yellow "\n ---> 存在未通过项，可选择 [1] 重新启动临时隧道，或 [4] 查看日志排查"
    return 1
}

# 停止并清理 Argo 临时隧道
stopAndRemoveArgoTunnel() {
    local _quiet=${1:-false}
    systemctl stop "${_argoServiceName}" >/dev/null 2>&1 || true
    systemctl disable "${_argoServiceName}" >/dev/null 2>&1 || true
    rm -f "${_argoServiceFile}" >/dev/null 2>&1
    systemctl daemon-reload >/dev/null 2>&1 || true
    rm -f "${_argoDir}/domain" "${_argoDir}/mode" "${_argoDir}/port" "${_argoLog}" >/dev/null 2>&1

    if systemctl is-active --quiet "${_argoServiceName}" 2>/dev/null; then
        echoContent red " ---> [验证失败] ${_argoServiceName} 仍在运行，请手动排查"
        return 1
    fi
    if [[ "${_quiet}" != "true" ]]; then
        echoContent green " ---> [验证通过] Argo 临时隧道已停止并清理（保留 ${_argoBin} 二进制）"
    fi
    return 0
}

# 启动/配置 Argo 固定隧道（可选，使用 EnvironmentFile 保护 Token 不出现在进程列表，与临时隧道可共存）
setupArgoFixedTunnel() {
    echoContent skyBlue "\n==================== 配置并验证 CF Argo 固定隧道 ===================="
    echoContent yellow "提示：请先在 Cloudflare Zero Trust 后台将固定隧道的 Public Hostname 回源指向 http://127.0.0.1:<WS端口>"

    echoContent skyBlue "\n[步骤 1/5] 安装/校验 cloudflared 二进制"
    if ! installCloudflared; then
        return 1
    fi

    echoContent skyBlue "\n[步骤 2/5] 验证本地 VMess+WS 源站"
    local _verifiedArgoPort="" _verifiedArgoPath=""
    if ! _verifyArgoOriginWS; then
        return 1
    fi
    echoContent yellow " ---> 当前本地 WS 回源地址: http://127.0.0.1:${_verifiedArgoPort}"

    local _fixedToken="" _fixedDomain=""
    read -r -e -p "请输入 Cloudflare Tunnel Token:" _fixedToken
    _fixedToken="${_fixedToken#"${_fixedToken%%[![:space:]]*}"}"
    _fixedToken="${_fixedToken%"${_fixedToken##*[![:space:]]}"}"
    if [[ -z "${_fixedToken}" ]]; then
        echoContent red " ---> [验证失败] Token 不可为空（如需免 Token 请改用临时隧道）"
        return 1
    fi
    read -r -e -p "请输入该固定隧道绑定的域名 (如 ws.example.com):" _fixedDomain
    _fixedDomain="${_fixedDomain// /}"
    if ! [[ "${_fixedDomain}" =~ ^[a-zA-Z0-9.-]+\.[a-zA-Z]{2,}$ ]]; then
        echoContent red " ---> [验证失败] 域名格式不合法: ${_fixedDomain}"
        return 1
    fi

    echoContent skyBlue "\n[步骤 3/5] 写入受保护环境文件并启动 ${_argoFixedServiceName}"
    mkdir -p "${_argoDir}" >/dev/null 2>&1
    systemctl stop "${_argoFixedServiceName}" >/dev/null 2>&1 || true
    rm -f "${_argoFixedLog}" >/dev/null 2>&1
    touch "${_argoFixedLog}"
    chmod 600 "${_argoFixedLog}"
    printf 'TUNNEL_TOKEN=%s\n' "${_fixedToken}" >"${_argoFixedEnv}"
    chmod 600 "${_argoFixedEnv}"

    cat <<EOF >"${_argoFixedServiceFile}"
[Unit]
Description=Cloudflare Argo Fixed Tunnel for v2ray-agent VMess+WS
After=network-online.target sing-box.service
Wants=network-online.target

[Service]
Type=simple
EnvironmentFile=${_argoFixedEnv}
ExecStart=${_argoBin} tunnel --no-autoupdate --protocol http2 run --logfile ${_argoFixedLog}
Restart=always
RestartSec=5
StandardOutput=null
StandardError=null

[Install]
WantedBy=multi-user.target
EOF

    systemctl daemon-reload
    systemctl enable "${_argoFixedServiceName}" >/dev/null 2>&1 || true
    if ! systemctl restart "${_argoFixedServiceName}"; then
        echoContent red " ---> [验证失败] ${_argoFixedServiceName} 启动失败"
        journalctl -u "${_argoFixedServiceName}" -n 20 --no-pager 2>/dev/null || true
        return 1
    fi
    sleep 2
    if ! systemctl is-active --quiet "${_argoFixedServiceName}"; then
        echoContent red " ---> [验证失败] ${_argoFixedServiceName} 未处于 active 状态（请核对 Token）"
        [[ -s "${_argoFixedLog}" ]] && tail -n 20 "${_argoFixedLog}"
        return 1
    fi
    echoContent green " ---> [验证通过] ${_argoFixedServiceName} 运行中"

    echoContent skyBlue "\n[步骤 4/5] 等待 Cloudflare 边缘注册连接"
    local _fw=0
    while ((_fw < 20)); do
        if grep -q "Registered tunnel connection" "${_argoFixedLog}" 2>/dev/null; then
            echoContent green " ---> [验证通过] 已建立固定隧道连接 (${_fw}s)"
            break
        fi
        sleep 1
        _fw=$((_fw + 1))
    done
    printf '%s\n' "${_fixedDomain}" >"${_argoFixedDomainFile}"
    chmod 600 "${_argoFixedDomainFile}"

    echoContent skyBlue "\n[步骤 5/5] 验证固定域名 DNS 与公网 HTTPS/WSS 连通性"
    _verifyArgoPublicEndpoint "${_fixedDomain}" "${_verifiedArgoPath}" || true
    echoContent green " ---> 固定隧道部署完成！域名: https://${_fixedDomain}（客户端端口 443，开启 TLS）"
    return 0
}

stopAndRemoveArgoFixedTunnel() {
    local _quiet=${1:-false}
    systemctl stop "${_argoFixedServiceName}" >/dev/null 2>&1 || true
    systemctl disable "${_argoFixedServiceName}" >/dev/null 2>&1 || true
    rm -f "${_argoFixedServiceFile}" "${_argoFixedEnv}" "${_argoFixedDomainFile}" "${_argoFixedLog}" >/dev/null 2>&1
    systemctl daemon-reload >/dev/null 2>&1 || true
    if [[ "${_quiet}" != "true" ]]; then
        echoContent green " ---> [验证通过] Argo 固定隧道已停止并清理"
    fi
}

# 菜单 9：双证书管理（自签 / ACME 正式域名证书随时互切）
switchCertModeMenu() {
    readInstallType
    readInstallProtocolType
    readConfigHostPathUUID
    _readCertMode
    echoContent skyBlue "\n==================== 证书管理（自签 / ACME 双证书切换） ===================="
    if [[ "${certMode}" == "selfsigned" ]]; then
        echoContent yellow "当前模式: 自签证书 (SNI=${selfSignedSNI}) [免域名/免 Token，客户端自动 insecure=1]"
    else
        echoContent green "当前模式: ACME 正式域名证书 (${currentHost:-未配置}) [严格 TLS，insecure=0]"
    fi
    echoContent red "============================================================================"
    echoContent yellow "1. 切换 / 重新生成 自签证书（免域名 / 免 Token / 免 80 端口）"
    echoContent yellow "2. 申请 / 切换到 ACME 正式域名证书（standalone 或 DNS API）"
    echoContent yellow "3. 检测 / 续期当前 ACME 证书"
    echoContent yellow "0. 返回主菜单"
    echoContent red "============================================================================"
    read -r -e -p "请选择:" _certChoice
    case "${_certChoice}" in
    1)
        local _newSni=""
        read -r -e -p "请输入自签证书伪装 SNI [回车默认 www.bing.com]:" _newSni
        _generateSelfSignedCert "${_newSni:-www.bing.com}" || return 1
        _applyCertToSingBoxInbounds "${_selfSignedCert}" "${_selfSignedKey}" "${selfSignedSNI}"
        ;;
    2)
        if [[ ! -d "$HOME/.acme.sh" ]]; then
            local _skipAcmeInstall=false
            totalProgress=3
            installTools 1
        fi
        initTLSNginxConfig 1
        if installTLS 2; then
            mkdir -p "${V2RAY_AGENT_BASE}/tls" >/dev/null 2>&1
            printf '%s\n' "acme" >"${_certModeFile}"
            certMode="acme"
            _applyCertToSingBoxInbounds "${V2RAY_AGENT_BASE}/tls/${domain}.crt" "${V2RAY_AGENT_BASE}/tls/${domain}.key" "${domain}"
            installCronTLS 3
        else
            echoContent yellow " ---> ACME 证书申请未成功，保留当前证书模式 (${certMode})"
        fi
        ;;
    3)
        if [[ "${certMode}" == "selfsigned" ]]; then
            echoContent yellow " ---> 当前为自签证书（10 年有效期），无需续期；如需正式域名证书请选择 [2]"
        else
            renewalTLS 1
        fi
        ;;
    0)
        menu
        ;;
    *)
        echoContent red " ---> 无效选项"
        ;;
    esac
}

# 菜单 10：CF Argo 双隧道管理（临时默认 + 可选固定，支持共存）
manageArgoMenu() {
    readInstallType
    readInstallProtocolType
    echoContent skyBlue "\n==================== CF Argo 隧道管理（临时 / 固定双隧道） ===================="
    _readArgoState
    if systemctl is-active --quiet "${_argoServiceName}" 2>/dev/null; then
        echoContent green "临时隧道: [运行中] ${argoDomain:-等待分配}"
    else
        echoContent yellow "临时隧道: [未运行]"
    fi
    if systemctl is-active --quiet "${_argoFixedServiceName}" 2>/dev/null; then
        echoContent green "固定隧道: [运行中] ${argoFixedDomain:-未记录域名}"
    else
        echoContent yellow "固定隧道: [未运行]"
    fi
    echoContent red "================================================================================"
    echoContent yellow "1.启动 / 重启临时 Argo 隧道（免 Token，自动分配 *.trycloudflare.com 并全链路验证）"
    echoContent yellow "2.配置 / 重启固定 Argo 隧道（可选，需 CF Tunnel Token + 域名，可与临时共存）"
    echoContent yellow "3.全面验证隧道状态（临时 + 固定）"
    echoContent yellow "4.查看当前 Argo 节点链接"
    echoContent yellow "5.查看 Argo 日志（最近 30 行）"
    echoContent yellow "6.停止并移除临时 Argo 隧道"
    echoContent yellow "7.停止并移除固定 Argo 隧道"
    echoContent yellow "0.返回主菜单"
    echoContent red "================================================================================"
    read -r -e -p "请选择:" _argoChoice
    case "${_argoChoice}" in
    1)
        setupArgoQuickTunnel
        ;;
    2)
        setupArgoFixedTunnel
        ;;
    3)
        verifyArgoTunnelStatus || true
        if [[ -n "${argoFixedDomain}" ]]; then
            echoContent skyBlue "\n--- 验证固定隧道 (${argoFixedDomain}) ---"
            if systemctl is-active --quiet "${_argoFixedServiceName}" 2>/dev/null; then
                local _fPath
                _fPath=$(jq -r '.inbounds[0].transport.path // "/"' "${V2RAY_AGENT_BASE}/sing-box/conf/config/05_VMess_WS_inbounds.json" 2>/dev/null || echo "/")
                _verifyArgoPublicEndpoint "${argoFixedDomain}" "${_fPath}" || true
            else
                echoContent red " ---> 固定隧道服务 ${_argoFixedServiceName} 未运行"
            fi
        fi
        ;;
    4)
        readConfigHostPathUUID
        showAccounts 1
        ;;
    5)
        if [[ -s "${_argoLog}" ]]; then
            echoContent skyBlue "--- 临时隧道日志 ---"
            tail -n 30 "${_argoLog}"
        fi
        if [[ -s "${_argoFixedLog}" ]]; then
            echoContent skyBlue "--- 固定隧道日志 ---"
            tail -n 30 "${_argoFixedLog}"
        fi
        if [[ ! -s "${_argoLog}" && ! -s "${_argoFixedLog}" ]]; then
            echoContent yellow " ---> 暂无 Argo 日志文件"
        fi
        ;;
    6)
        stopAndRemoveArgoTunnel
        ;;
    7)
        stopAndRemoveArgoFixedTunnel
        ;;
    0)
        menu
        ;;
    *)
        echoContent red " ---> 无效选项"
        ;;
    esac
}


# 初始化Xray 配置文件
initXrayConfig() {
    echoContent skyBlue "\n进度 $2/${totalProgress} : 初始化Xray配置"
    echo
    if [[ ! -x "${V2RAY_AGENT_BASE}/xray/xray" ]]; then
        echoContent red " ---> 未找到可执行 Xray 二进制文件 (${V2RAY_AGENT_BASE}/xray/xray)，请先成功安装 Xray-core"
        return 1
    fi
    local uuid=
    local addClientsStatus=
    if [[ -n "${currentUUID}" && -z "${lastInstallationConfig}" ]]; then
        read -r -e -p "读取到上次用户配置，是否使用上次安装的配置 ？[y/n]:" historyUUIDStatus
        if [[ "${historyUUIDStatus}" == "y" ]]; then
            addClientsStatus=true
            echoContent green "\n ---> 使用成功"
        fi
    elif [[ -n "${currentUUID}" && -n "${lastInstallationConfig}" ]]; then
        addClientsStatus=true
    fi

    if [[ -z "${addClientsStatus}" ]]; then
        echoContent yellow "请输入自定义UUID[需合法]，[回车]随机UUID"
        read -r -e -p 'UUID:' customUUID

        if [[ -n ${customUUID} ]]; then
            uuid=${customUUID}
        else
            uuid=$(${V2RAY_AGENT_BASE}/xray/xray uuid)
        fi

        echoContent yellow "\n请输入自定义用户名[需合法]，[回车]随机用户名"
        read -r -e -p '用户名:' customEmail
        if [[ -z ${customEmail} ]]; then
            customEmail="$(echo "${uuid}" | cut -d "-" -f 1)-user"
        fi
    fi

    if [[ -z "${addClientsStatus}" && -z "${uuid}" ]]; then
        addClientsStatus=
        echoContent red "\n ---> uuid读取错误，随机生成"
        uuid=$(${V2RAY_AGENT_BASE}/xray/xray uuid)
    fi

    if [[ -n "${uuid}" ]]; then
        currentClients='[{"id":"'${uuid}'","add":"'${add}'","flow":"xtls-rprx-vision","email":"'${customEmail}'"}]'
        echoContent green "\n ${customEmail}:${uuid}"
        echo
    fi

    # log
    if [[ ! -f "${V2RAY_AGENT_BASE}/xray/conf/00_log.json" ]]; then

        cat <<EOF >${V2RAY_AGENT_BASE}/xray/conf/00_log.json
{
  "log": {
    "error": "${V2RAY_AGENT_BASE}/xray/error.log",
    "loglevel": "warning",
    "dnsLog": false
  }
}
EOF
    fi

    if [[ ! -f "${V2RAY_AGENT_BASE}/xray/conf/12_policy.json" ]]; then

        cat <<EOF >${V2RAY_AGENT_BASE}/xray/conf/12_policy.json
{
  "policy": {
      "levels": {
          "0": {
              "handshake": $((1 + RANDOM % 4)),
              "connIdle": $((250 + RANDOM % 51))
          }
      }
  }
}
EOF
    fi

    addXrayOutbound "z_direct_outbound"
    # dns
    if [[ ! -f "${V2RAY_AGENT_BASE}/xray/conf/11_dns.json" ]]; then
        cat <<EOF >${V2RAY_AGENT_BASE}/xray/conf/11_dns.json
{
    "dns": {
        "servers": [
          "localhost"
        ]
  }
}
EOF
    fi
    # routing
    cat <<EOF >${V2RAY_AGENT_BASE}/xray/conf/09_routing.json
{
  "routing": {
    "rules": [
      {
        "type": "field",
        "domain": [
          "domain:gstatic.com",
          "domain:googleapis.com",
	  "domain:googleapis.cn"
        ],
        "outboundTag": "z_direct_outbound"
      }
    ]
  }
}
EOF
    # VLESS_TCP_TLS_Vision
    # 回落nginx
    local fallbacksList='{"dest":31300,"xver":1},{"alpn":"h2","dest":31302,"xver":1}'

    # 已精简移除 Trojan+TLS(4)、VLESS+WS(1)、VLESS+XHTTP(12)、VMess+WS(3)、VLESS+gRPC(5)、VLESS+TCP+TLS(0)
    if [[ -z "$3" ]]; then
        rm -f "${V2RAY_AGENT_BASE}/xray/conf/02_VLESS_TCP_inbounds.json"               "${V2RAY_AGENT_BASE}/xray/conf/03_VLESS_WS_inbounds.json"               "${V2RAY_AGENT_BASE}/xray/conf/04_trojan_TCP_inbounds.json"               "${V2RAY_AGENT_BASE}/xray/conf/05_VMess_WS_inbounds.json"               "${V2RAY_AGENT_BASE}/xray/conf/06_VLESS_gRPC_inbounds.json"               "${V2RAY_AGENT_BASE}/xray/conf/08_VLESS_vision_gRPC_inbounds.json"               "${V2RAY_AGENT_BASE}/xray/conf/12_VLESS_XHTTP_inbounds.json" >/dev/null 2>&1
    fi

    # VLESS_TCP/reality
    if echo "${selectCustomInstallType}" | grep -q ",7," || [[ "$1" == "all" ]]; then
        echoContent skyBlue "\n===================== 配置VLESS+Reality =====================\n"

        initXrayRealityPort
        initRealityClientServersName
        initRealityKey
        initRealityMldsa65
        cat <<EOF >${V2RAY_AGENT_BASE}/xray/conf/07_VLESS_vision_reality_inbounds.json
{
  "inbounds": [
    {
      "tag": "dokodemo-in-VLESSReality",
      "port": ${realityPort},
      "protocol": "dokodemo-door",
      "settings": {
        "address": "127.0.0.1",
        "port": 45987,
        "network": "tcp"
      },
      "sniffing": {
        "enabled": true,
        "destOverride": [
          "tls"
        ],
        "routeOnly": true
      }
    },
    {
      "listen": "127.0.0.1",
      "port": 45987,
      "protocol": "vless",
      "settings": {
        "clients": $(initXrayClients 7),
        "decryption": "none",
        "fallbacks":[
        ]
      },
      "streamSettings": {
        "network": "tcp",
        "security": "reality",
        "realitySettings": {
          "show": false,
          "target": "${realityServerName}:${realityDomainPort}",
          "xver": 0,
          "serverNames": [
            "${realityServerName}"
          ],
          "privateKey": "${realityPrivateKey}",
          "publicKey": "${realityPublicKey}",
          "mldsa65Seed": "${realityMldsa65Seed}",
          "mldsa65Verify": "${realityMldsa65Verify}",
          "maxTimeDiff": 70000,
          "shortIds": [
            "",
            "${realityShortId}"
          ]
        }
      },
      "sniffing": {
        "enabled": true,
        "destOverride": [
          "http",
          "tls",
          "quic"
        ],
        "routeOnly": true
      }
    }
  ],
  "routing": {
    "rules": [
      {
        "inboundTag": [
          "dokodemo-in-VLESSReality"
        ],
        "domain": [
          "${realityServerName}"
        ],
        "outboundTag": "z_direct_outbound"
      },
      {
        "inboundTag": [
          "dokodemo-in-VLESSReality"
        ],
        "outboundTag": "blackhole_out"
      }
    ]
  }
}
EOF
        #        cat <<EOF >${V2RAY_AGENT_BASE}/xray/conf/08_VLESS_vision_gRPC_inbounds.json
        #{
        #  "inbounds": [
        #    {
        #      "port": 31305,
        #      "listen": "127.0.0.1",
        #      "protocol": "vless",
        #      "tag": "VLESSRealityGRPC",
        #      "settings": {
        #        "clients": $(initXrayClients 8),
        #        "decryption": "none"
        #      },
        #      "streamSettings": {
        #            "network": "grpc",
        #            "grpcSettings": {
        #                "serviceName": "grpc",
        #                "multiMode": true
        #            },
        #            "sockopt": {
        #                "acceptProxyProtocol": true
        #            }
        #      }
        #    }
        #  ]
        #}
        #EOF

    elif [[ -z "$3" ]]; then
        rm -f ${V2RAY_AGENT_BASE}/xray/conf/07_VLESS_vision_reality_inbounds.json >/dev/null 2>&1
        rm -f ${V2RAY_AGENT_BASE}/xray/conf/08_VLESS_vision_gRPC_inbounds.json >/dev/null 2>&1
    fi
    installSniffing
    if [[ -z "$3" ]]; then
        removeXrayOutbound wireguard_out_IPv4_route
        removeXrayOutbound wireguard_out_IPv6_route
        removeXrayOutbound wireguard_outbound
        removeXrayOutbound IPv4_out
        removeXrayOutbound IPv6_out
        removeXrayOutbound socks5_outbound
        removeXrayOutbound blackhole_out
        removeXrayOutbound wireguard_out_IPv6
        removeXrayOutbound wireguard_out_IPv4
        addXrayOutbound z_direct_outbound
        addXrayOutbound blackhole_out
    fi
}

# 初始化TCP Brutal
initTCPBrutal() {
    echoContent skyBlue "\n进度 $2/${totalProgress} : 初始化TCP_Brutal配置"
    read -r -e -p "是否使用TCP_Brutal？[y/n]:" tcpBrutalStatus
    if [[ "${tcpBrutalStatus}" == "y" ]]; then
        read -r -e -p "请输入本地带宽峰值的下行速度（默认：100，单位：Mbps）:" tcpBrutalClientDownloadSpeed
        if [[ -z "${tcpBrutalClientDownloadSpeed}" ]]; then
            tcpBrutalClientDownloadSpeed=100
        fi

        read -r -e -p "请输入本地带宽峰值的上行速度（默认：50，单位：Mbps）:" tcpBrutalClientUploadSpeed
        if [[ -z "${tcpBrutalClientUploadSpeed}" ]]; then
            tcpBrutalClientUploadSpeed=50
        fi
    fi
}
# 初始化sing-box配置文件
initSingBoxConfig() {
    echoContent skyBlue "\n进度 $2/${totalProgress} : 初始化sing-box配置"

    echo
    local uuid=
    local addClientsStatus=
    _readCertMode
    local _activeCertMode="${_selectedCertMode:-${certMode:-selfsigned}}"
    local sslDomain=
    local _tlsCertPath=
    local _tlsKeyPath=
    if [[ "${_activeCertMode}" == "selfsigned" ]]; then
        sslDomain="${selfSignedSNI:-www.bing.com}"
        _tlsCertPath="${_selfSignedCert}"
        _tlsKeyPath="${_selfSignedKey}"
    else
        if [[ -n "${domain}" ]]; then
            sslDomain="${domain}"
        elif [[ -n "${currentHost}" ]]; then
            sslDomain="${currentHost}"
        fi
        _tlsCertPath="${V2RAY_AGENT_BASE}/tls/${sslDomain}.crt"
        _tlsKeyPath="${V2RAY_AGENT_BASE}/tls/${sslDomain}.key"
    fi
    if [[ -n "${currentUUID}" && -z "${lastInstallationConfig}" ]]; then
        read -r -e -p "读取到上次用户配置，是否使用上次安装的配置 ？[y/n]:" historyUUIDStatus
        if [[ "${historyUUIDStatus}" == "y" ]]; then
            addClientsStatus=true
            echoContent green "\n ---> 使用成功"
        fi
    elif [[ -n "${currentUUID}" && -n "${lastInstallationConfig}" ]]; then
        addClientsStatus=true
    fi

    if [[ -z "${addClientsStatus}" ]]; then
        echoContent yellow "请输入自定义UUID[需合法]，[回车]随机UUID"
        read -r -e -p 'UUID:' customUUID

        if [[ -n ${customUUID} ]]; then
            uuid=${customUUID}
        else
            uuid=$(${V2RAY_AGENT_BASE}/sing-box/sing-box generate uuid)
        fi

        echoContent yellow "\n请输入自定义用户名[需合法]，[回车]随机用户名"
        read -r -e -p '用户名:' customEmail
        if [[ -z ${customEmail} ]]; then
            customEmail="$(echo "${uuid}" | cut -d "-" -f 1)-user"
        fi
    fi

    if [[ -z "${addClientsStatus}" && -z "${uuid}" ]]; then
        addClientsStatus=
        echoContent red "\n ---> uuid读取错误，随机生成"
        uuid=$(${V2RAY_AGENT_BASE}/sing-box/sing-box generate uuid)
    fi

    if [[ -n "${uuid}" ]]; then
        currentClients='[{"uuid":"'${uuid}'","flow":"xtls-rprx-vision","name":"'${customEmail}'"}]'
        echoContent yellow "\n ${customEmail}:${uuid}"
    fi

    # 已精简移除 VLESS+TCP+TLS(0)、VLESS+WS(1)、Trojan+TLS(4)、VLESS+Reality+gRPC(8)、Naive(10)、VMess+HTTPUpgrade(11)
    if [[ -z "$3" ]]; then
        rm -f "${V2RAY_AGENT_BASE}/sing-box/conf/config/02_VLESS_TCP_inbounds.json" \
              "${V2RAY_AGENT_BASE}/sing-box/conf/config/03_VLESS_WS_inbounds.json" \
              "${V2RAY_AGENT_BASE}/sing-box/conf/config/04_trojan_TCP_inbounds.json" \
              "${V2RAY_AGENT_BASE}/sing-box/conf/config/08_VLESS_vision_gRPC_inbounds.json" >/dev/null 2>&1
    fi

    # VMess+WS（默认 CF Argo 临时隧道，可选固定隧道或直连/CF 小黄云 TLS）
    if echo "${selectCustomInstallType}" | grep -q ",3," || [[ "$1" == "all" ]]; then
        _readArgoState
        local _wsMode="${_selectedVMessWSMode:-${argoMode:-quick}}"
        if [[ "${_wsMode}" != "direct" && "${_wsMode}" != "fixed" ]]; then
            _wsMode="quick"
            _selectedVMessWSMode="quick"
        fi
        randomPathFunction
        local _wsPath="/${currentPath#/}"
        if [[ "${_wsMode}" == "quick" || "${_wsMode}" == "fixed" ]]; then
            echoContent yellow "\n============= 配置 VMess+WS (CF Argo ${_wsMode} 隧道本地源站) =============\n"
            local _localWSPort=""
            if [[ -n "${argoPort}" && -n "${lastInstallationConfig}" ]]; then
                _localWSPort="${argoPort}"
                _allocated_ports+=("${_localWSPort}")
            else
                _localWSPort=$(_gen_unique_port) || return 1
            fi
            echoContent green " ---> 本地 VMess+WS 监听: 127.0.0.1:${_localWSPort}（不暴露公网端口，由 Argo 临时隧道转发）"
            echoContent green " ---> WebSocket 路径: ${_wsPath}"
            handleSingBox stop
            cat <<EOF >${V2RAY_AGENT_BASE}/sing-box/conf/config/05_VMess_WS_inbounds.json
{
    "inbounds":[
        {
          "type": "vmess",
          "listen": "127.0.0.1",
          "listen_port": ${_localWSPort},
          "tag": "VMessWS",
          "users": $(initSingBoxClients 3),
          "transport": {
            "type": "ws",
            "path": "${_wsPath}",
            "max_early_data": 2048,
            "early_data_header_name": "Sec-WebSocket-Protocol"
          }
        }
    ]
}
EOF
            mkdir -p "${_argoDir}" >/dev/null 2>&1
            if [[ "${_wsMode}" == "quick" ]]; then
                printf '%s\n' "quick" >"${_argoDir}/mode"
                printf '%s\n' "${_localWSPort}" >"${_argoDir}/port"
                chmod 600 "${_argoDir}/mode" "${_argoDir}/port"
                echoContent yellow " ---> 启动 sing-box 后将自动部署并全链路验证 Argo 临时隧道（*.trycloudflare.com）"
            else
                printf '%s\n' "${_localWSPort}" >"${_argoDir}/fixed_port"
                chmod 600 "${_argoDir}/fixed_port"
                echoContent yellow " ---> 启动 sing-box 后将配置并验证 Argo 固定隧道（如同时需要临时隧道可在菜单 10 -> 1 一并开启）"
            fi
        else
            echoContent yellow "\n================== 配置 VMess+TLS+WS (CF小黄云直连) ==================\n"
            stopAndRemoveArgoTunnel true
            echoContent skyBlue "\n开始配置VMess+TLS+WS协议端口（自动优先 CF HTTPS 端口: 2087/2053/2083/2096/8443/443）"
            echo
            mapfile -t result < <(_initCFVMessWSPort "${singBoxVMessWSPort}")
            echoContent green "\n ---> VMess+WS端口：${result[-1]}"
            checkDNSIP "${domain}"
            removeNginxDefaultConf
            handleSingBox stop
            checkPortOpen "${result[-1]}" "${domain}"
            cat <<EOF >${V2RAY_AGENT_BASE}/sing-box/conf/config/05_VMess_WS_inbounds.json
{
    "inbounds":[
        {
          "type": "vmess",
          "listen":"::",
          "listen_port":${result[-1]},
          "tag":"VMessWS",
          "users":$(initSingBoxClients 3),
          "tls":{
            "server_name": "${sslDomain}",
            "enabled": true,
            "certificate_path": "${_tlsCertPath}",
            "key_path": "${_tlsKeyPath}"
          },
          "transport": {
            "type": "ws",
            "path": "${_wsPath}",
            "max_early_data": 2048,
            "early_data_header_name": "Sec-WebSocket-Protocol"
          }
        }
    ]
}
EOF
            echoContent yellow " ---> 若开启 Cloudflare 小黄云代理，请将 CF SSL/TLS 设为 Full 或 Full (strict)"
        fi
    elif [[ -z "$3" ]]; then
        rm -f "${V2RAY_AGENT_BASE}/sing-box/conf/config/05_VMess_WS_inbounds.json" >/dev/null 2>&1
        stopAndRemoveArgoTunnel true
    fi

    # VLESS_Reality_Vision
    if echo "${selectCustomInstallType}" | grep -q ",7," || [[ "$1" == "all" ]]; then
        echoContent yellow "\n================= 配置VLESS+Reality+Vision =================\n"
        initRealityClientServersName
        initRealityKey
        echoContent skyBlue "\n开始配置VLESS+Reality+Vision协议端口"
        echo
        mapfile -t result < <(initSingBoxPort "${singBoxVLESSRealityVisionPort}")
        echoContent green "\n ---> VLESS_Reality_Vision端口：${result[-1]}"
        cat <<EOF >${V2RAY_AGENT_BASE}/sing-box/conf/config/07_VLESS_vision_reality_inbounds.json
{
  "inbounds": [
    {
      "type": "vless",
      "listen":"::",
      "listen_port":${result[-1]},
      "tag": "VLESSReality",
      "users":$(initSingBoxClients 7),
      "tls": {
        "enabled": true,
        "server_name": "${realityServerName}",
        "reality": {
            "enabled": true,
            "handshake":{
                "server": "${realityServerName}",
                "server_port":${realityDomainPort}
            },
            "private_key": "${realityPrivateKey}",
            "short_id": [
                "",
                "${realityShortId}"
            ]
        }
      }
    }
  ]
}
EOF
    elif [[ -z "$3" ]]; then
        rm -f ${V2RAY_AGENT_BASE}/sing-box/conf/config/07_VLESS_vision_reality_inbounds.json >/dev/null 2>&1
    fi

    if echo "${selectCustomInstallType}" | grep -q ",6," || [[ "$1" == "all" ]]; then
        echoContent yellow "\n================== 配置 Hysteria2 ==================\n"
        echoContent skyBlue "\n开始配置Hysteria2协议端口"
        echo
        mapfile -t result < <(initSingBoxPort "${singBoxHysteria2Port}")
        echoContent green "\n ---> Hysteria2端口：${result[-1]}"
        initHysteria2Network
        cat <<EOF >${V2RAY_AGENT_BASE}/sing-box/conf/config/06_hysteria2_inbounds.json
{
    "inbounds": [
        {
            "type": "hysteria2",
            "listen": "::",
            "listen_port": ${result[-1]},
            "users": $(initSingBoxClients 6),
            "up_mbps":${hysteria2ClientDownloadSpeed},
            "down_mbps":${hysteria2ClientUploadSpeed},
            "tls": {
                "enabled": true,
                "server_name":"${sslDomain}",
                "alpn": [
                    "h3"
                ],
                "certificate_path": "${_tlsCertPath}",
                "key_path": "${_tlsKeyPath}"
            }
        }
    ]
}
EOF
    elif [[ -z "$3" ]]; then
        rm -f ${V2RAY_AGENT_BASE}/sing-box/conf/config/06_hysteria2_inbounds.json >/dev/null 2>&1
    fi

    if echo "${selectCustomInstallType}" | grep -q ",9," || [[ "$1" == "all" ]]; then
        echoContent yellow "\n==================== 配置 Tuic =====================\n"
        echoContent skyBlue "\n开始配置Tuic协议端口"
        echo
        mapfile -t result < <(initSingBoxPort "${singBoxTuicPort}")
        echoContent green "\n ---> Tuic端口：${result[-1]}"
        initTuicProtocol
        cat <<EOF >${V2RAY_AGENT_BASE}/sing-box/conf/config/09_tuic_inbounds.json
{
     "inbounds": [
        {
            "type": "tuic",
            "listen": "::",
            "tag": "singbox-tuic-in",
            "listen_port": ${result[-1]},
            "users": $(initSingBoxClients 9),
            "congestion_control": "${tuicAlgorithm}",
            "tls": {
                "enabled": true,
                "server_name":"${sslDomain}",
                "alpn": [
                    "h3"
                ],
                "certificate_path": "${_tlsCertPath}",
                "key_path": "${_tlsKeyPath}"
            }
        }
    ]
}
EOF
    elif [[ -z "$3" ]]; then
        rm -f ${V2RAY_AGENT_BASE}/sing-box/conf/config/09_tuic_inbounds.json >/dev/null 2>&1
    fi

    if echo "${selectCustomInstallType}" | grep -q ",13," || [[ "$1" == "all" ]]; then
        echoContent yellow "\n================== 配置 AnyTLS ==================\n"
        echoContent skyBlue "\n开始配置AnyTLS协议端口"
        echo
        mapfile -t result < <(initSingBoxPort "${singBoxAnyTLSPort}")
        echoContent green "\n ---> AnyTLS端口：${result[-1]}"
        cat <<EOF >${V2RAY_AGENT_BASE}/sing-box/conf/config/13_anytls_inbounds.json
{
    "inbounds": [
        {
            "type": "anytls",
            "listen": "::",
            "tag":"anytls",
            "listen_port": ${result[-1]},
            "users": $(initSingBoxClients 13),
            "tls": {
                "enabled": true,
                "server_name":"${sslDomain}",
                "certificate_path": "${_tlsCertPath}",
                "key_path": "${_tlsKeyPath}"
            }
        }
    ]
}
EOF
    elif [[ -z "$3" ]]; then
        rm -f ${V2RAY_AGENT_BASE}/sing-box/conf/config/13_anytls_inbounds.json >/dev/null 2>&1
    fi

    if [[ -z "$3" ]]; then
        removeSingBoxConfig wireguard_endpoints_IPv4_route
        removeSingBoxConfig wireguard_endpoints_IPv6_route
        removeSingBoxConfig wireguard_endpoints_IPv4
        removeSingBoxConfig wireguard_endpoints_IPv6

        removeSingBoxConfig IPv4_out
        removeSingBoxConfig IPv6_out
        removeSingBoxConfig IPv6_route
        removeSingBoxConfig block
        removeSingBoxConfig cn_block_outbound
        removeSingBoxConfig cn_block_route
        removeSingBoxConfig 01_direct_outbound
        removeSingBoxConfig socks5_outbound.json
        removeSingBoxConfig block_domain_outbound
        removeSingBoxConfig dns
    fi

    setSniffRouting
}
# 初始化 sing-box订阅配置
initSubscribeLocalConfig() {
    rm -rf ${V2RAY_AGENT_BASE}/subscribe_local/sing-box/*
}
# 通用
defaultBase64Code() {
    local type=$1
    local port=$2
    local email=$3
    local id=$4
    local add=$5
    local path=$6
    local user=
    user=$(echo "${email}" | awk -F "[-]" '{print $1}')
    if [[ ! -f "${V2RAY_AGENT_BASE}/subscribe_local/sing-box/${user}" ]]; then
        echo [] >"${V2RAY_AGENT_BASE}/subscribe_local/sing-box/${user}"
    fi
    local singBoxSubscribeLocalConfig=
    if [[ "${type}" == "vlesstcp" ]]; then

        echoContent yellow " ---> 通用格式(VLESS+TCP+TLS_Vision)"
        echoContent green "    vless://${id}@${currentHost}:${port}?encryption=none&security=tls&fp=chrome&type=tcp&host=${currentHost}&headerType=none&sni=${currentHost}&flow=xtls-rprx-vision#${email}\n"

        echoContent yellow " ---> 格式化明文(VLESS+TCP+TLS_Vision)"
        echoContent green "协议类型:VLESS，地址:${currentHost}，端口:${port}，用户ID:${id}，安全:tls，client-fingerprint: chrome，传输方式:tcp，flow:xtls-rprx-vision，账户名:${email}\n"
        cat <<EOF >>"${V2RAY_AGENT_BASE}/subscribe_local/default/${user}"
vless://${id}@${currentHost}:${port}?encryption=none&security=tls&type=tcp&host=${currentHost}&fp=chrome&headerType=none&sni=${currentHost}&flow=xtls-rprx-vision#${email}
EOF
        cat <<EOF >>"${V2RAY_AGENT_BASE}/subscribe_local/clashMeta/${user}"
  - name: "${email}"
    type: vless
    server: ${currentHost}
    port: ${port}
    uuid: ${id}
    network: tcp
    tls: true
    udp: true
    flow: xtls-rprx-vision
    client-fingerprint: chrome
EOF
        singBoxSubscribeLocalConfig=$(jq -r ". += [{\"tag\":\"${email}\",\"type\":\"vless\",\"server\":\"${currentHost}\",\"server_port\":${port},\"uuid\":\"${id}\",\"flow\":\"xtls-rprx-vision\",\"tls\":{\"enabled\":true,\"server_name\":\"${currentHost}\",\"utls\":{\"enabled\":true,\"fingerprint\":\"chrome\"}},\"packet_encoding\":\"xudp\"}]" "${V2RAY_AGENT_BASE}/subscribe_local/sing-box/${user}")
        echo "${singBoxSubscribeLocalConfig}" | jq . >"${V2RAY_AGENT_BASE}/subscribe_local/sing-box/${user}"

        echoContent yellow " ---> 二维码 VLESS(VLESS+TCP+TLS_Vision)"
        echoContent green "    https://api.qrserver.com/v1/create-qr-code/?size=400x400&data=vless%3A%2F%2F${id}%40${currentHost}%3A${port}%3Fencryption%3Dnone%26fp%3Dchrome%26security%3Dtls%26type%3Dtcp%26${currentHost}%3D${currentHost}%26headerType%3Dnone%26sni%3D${currentHost}%26flow%3Dxtls-rprx-vision%23${email}\n"

    elif [[ "${type}" == "vmessws" ]]; then
        local _vmessHost="${7:-${currentHost}}"
        qrCodeBase64Default=$(echo -n "{\"port\":${port},\"ps\":\"${email}\",\"tls\":\"tls\",\"id\":\"${id}\",\"aid\":0,\"v\":2,\"host\":\"${_vmessHost}\",\"type\":\"none\",\"path\":\"${path}\",\"net\":\"ws\",\"add\":\"${add}\",\"method\":\"none\",\"peer\":\"${_vmessHost}\",\"sni\":\"${_vmessHost}\"}" | base64 -w 0)
        qrCodeBase64Default="${qrCodeBase64Default// /}"

        echoContent yellow " ---> 通用json(VMess+WS+TLS)"
        echoContent green "    {\"port\":${port},\"ps\":\"${email}\",\"tls\":\"tls\",\"id\":\"${id}\",\"aid\":0,\"v\":2,\"host\":\"${_vmessHost}\",\"type\":\"none\",\"path\":\"${path}\",\"net\":\"ws\",\"add\":\"${add}\",\"method\":\"none\",\"peer\":\"${_vmessHost}\",\"sni\":\"${_vmessHost}\"}\n"
        echoContent yellow " ---> 通用vmess(VMess+WS+TLS)链接"
        echoContent green "    vmess://${qrCodeBase64Default}\n"
        echoContent yellow " ---> 二维码 vmess(VMess+WS+TLS)"

        cat <<EOF >>"${V2RAY_AGENT_BASE}/subscribe_local/default/${user}"
vmess://${qrCodeBase64Default}
EOF
        cat <<EOF >>"${V2RAY_AGENT_BASE}/subscribe_local/clashMeta/${user}"
  - name: "${email}"
    type: vmess
    server: ${add}
    port: ${port}
    uuid: ${id}
    alterId: 0
    cipher: none
    udp: true
    tls: true
    client-fingerprint: chrome
    servername: ${_vmessHost}
    network: ws
    ws-opts:
      path: ${path}
      headers:
        Host: ${_vmessHost}
EOF
        singBoxSubscribeLocalConfig=$(jq -r ". += [{\"tag\":\"${email}\",\"type\":\"vmess\",\"server\":\"${add}\",\"server_port\":${port},\"uuid\":\"${id}\",\"alter_id\":0,\"tls\":{\"enabled\":true,\"server_name\":\"${_vmessHost}\",\"utls\":{\"enabled\":true,\"fingerprint\":\"chrome\"}},\"packet_encoding\":\"packetaddr\",\"transport\":{\"type\":\"ws\",\"path\":\"${path}\",\"headers\":{\"Host\":\"${_vmessHost}\"},\"max_early_data\":2048,\"early_data_header_name\":\"Sec-WebSocket-Protocol\"}}]" "${V2RAY_AGENT_BASE}/subscribe_local/sing-box/${user}")

        echo "${singBoxSubscribeLocalConfig}" | jq . >"${V2RAY_AGENT_BASE}/subscribe_local/sing-box/${user}"

        echoContent green "    https://api.qrserver.com/v1/create-qr-code/?size=400x400&data=vmess://${qrCodeBase64Default}\n"

    elif [[ "${type}" == "vlessws" ]]; then

        echoContent yellow " ---> 通用格式(VLESS+WS+TLS)"
        echoContent green "    vless://${id}@${add}:${port}?encryption=none&security=tls&type=ws&host=${currentHost}&sni=${currentHost}&fp=chrome&path=${path}#${email}\n"

        echoContent yellow " ---> 格式化明文(VLESS+WS+TLS)"
        echoContent green "    协议类型:VLESS，地址:${add}，伪装域名/SNI:${currentHost}，端口:${port}，client-fingerprint: chrome,用户ID:${id}，安全:tls，传输方式:ws，路径:${path}，账户名:${email}\n"

        cat <<EOF >>"${V2RAY_AGENT_BASE}/subscribe_local/default/${user}"
vless://${id}@${add}:${port}?encryption=none&security=tls&type=ws&host=${currentHost}&sni=${currentHost}&fp=chrome&path=${path}#${email}
EOF
        cat <<EOF >>"${V2RAY_AGENT_BASE}/subscribe_local/clashMeta/${user}"
  - name: "${email}"
    type: vless
    server: ${add}
    port: ${port}
    uuid: ${id}
    udp: true
    tls: true
    network: ws
    client-fingerprint: chrome
    servername: ${currentHost}
    ws-opts:
      path: ${path}
      headers:
        Host: ${currentHost}
EOF

        singBoxSubscribeLocalConfig=$(jq -r ". += [{\"tag\":\"${email}\",\"type\":\"vless\",\"server\":\"${add}\",\"server_port\":${port},\"uuid\":\"${id}\",\"tls\":{\"enabled\":true,\"server_name\":\"${currentHost}\",\"utls\":{\"enabled\":true,\"fingerprint\":\"chrome\"}},\"multiplex\":{\"enabled\":false,\"protocol\":\"smux\",\"max_streams\":32},\"packet_encoding\":\"xudp\",\"transport\":{\"type\":\"ws\",\"path\":\"${path}\",\"headers\":{\"Host\":\"${currentHost}\"}}}]" "${V2RAY_AGENT_BASE}/subscribe_local/sing-box/${user}")
        echo "${singBoxSubscribeLocalConfig}" | jq . >"${V2RAY_AGENT_BASE}/subscribe_local/sing-box/${user}"

        echoContent yellow " ---> 二维码 VLESS(VLESS+WS+TLS)"
        echoContent green "    https://api.qrserver.com/v1/create-qr-code/?size=400x400&data=vless%3A%2F%2F${id}%40${add}%3A${port}%3Fencryption%3Dnone%26security%3Dtls%26type%3Dws%26host%3D${currentHost}%26fp%3Dchrome%26sni%3D${currentHost}%26path%3D${path}%23${email}"

    elif [[ "${type}" == "vlessXHTTP" ]]; then

        echoContent yellow " ---> 通用格式(VLESS+reality+XHTTP)"
        echoContent green "    vless://${id}@${add}:${port}?encryption=none&security=reality&type=xhttp&sni=${xrayVLESSRealityXHTTPServerName}&host=${xrayVLESSRealityXHTTPServerName}&fp=chrome&path=${path}&pbk=${currentRealityXHTTPPublicKey}&sid=${realityShortId}#${email}\n"

        echoContent yellow " ---> 格式化明文(VLESS+reality+XHTTP)"
        echoContent green "协议类型:VLESS reality，地址:${add}，publicKey:${currentRealityXHTTPPublicKey}，shortId: ${realityShortId},serverNames：${xrayVLESSRealityXHTTPServerName}，端口:${port}，路径：${path}，SNI:${xrayVLESSRealityXHTTPServerName}，伪装域名:${xrayVLESSRealityXHTTPServerName}，用户ID:${id}，传输方式:xhttp，账户名:${email}\n"
        cat <<EOF >>"${V2RAY_AGENT_BASE}/subscribe_local/default/${user}"
vless://${id}@${add}:${port}?encryption=none&security=reality&type=xhttp&sni=${xrayVLESSRealityXHTTPServerName}&fp=chrome&path=${path}&pbk=${currentRealityXHTTPPublicKey}&sid=${realityShortId}#${email}
EOF

        cat <<EOF >>"${V2RAY_AGENT_BASE}/subscribe_local/clashMeta/${user}"
  - name: "${email}"
    type: vless
    server: ${add}
    port: ${port}
    uuid: ${id}
    udp: true
    tls: true
    network: xhttp
    client-fingerprint: chrome
    alpn:
      - h2
    servername: ${xrayVLESSRealityXHTTPServerName}
    xhttp-opts:
      path: ${path}
      host: ${xrayVLESSRealityXHTTPServerName}
    reality-opts:
      public-key: ${currentRealityXHTTPPublicKey}
      short-id: ${realityShortId}
EOF

        echoContent yellow " ---> 二维码 VLESS(VLESS+reality+XHTTP)"
        echoContent green "    https://api.qrserver.com/v1/create-qr-code/?size=400x400&data=vless%3A%2F%2F${id}%40${add}%3A${port}%3Fencryption%3Dnone%26security%3Dreality%26type%3Dxhttp%26sni%3D${xrayVLESSRealityXHTTPServerName}%26fp%3Dchrome%26path%3D${path}%26host%3D${xrayVLESSRealityXHTTPServerName}%26pbk%3D${currentRealityXHTTPPublicKey}%26sid%3D${realityShortId}%23${email}\n"

    elif
        [[ "${type}" == "vlessgrpc" ]]
    then

        echoContent yellow " ---> 通用格式(VLESS+gRPC+TLS)"
        echoContent green "    vless://${id}@${add}:${port}?encryption=none&security=tls&type=grpc&host=${currentHost}&path=${currentPath}grpc&fp=chrome&serviceName=${currentPath}grpc&alpn=h2&sni=${currentHost}#${email}\n"

        echoContent yellow " ---> 格式化明文(VLESS+gRPC+TLS)"
        echoContent green "    协议类型:VLESS，地址:${add}，伪装域名/SNI:${currentHost}，端口:${port}，用户ID:${id}，安全:tls，传输方式:gRPC，alpn:h2，client-fingerprint: chrome,serviceName:${currentPath}grpc，账户名:${email}\n"

        cat <<EOF >>"${V2RAY_AGENT_BASE}/subscribe_local/default/${user}"
vless://${id}@${add}:${port}?encryption=none&security=tls&type=grpc&host=${currentHost}&path=${currentPath}grpc&serviceName=${currentPath}grpc&fp=chrome&alpn=h2&sni=${currentHost}#${email}
EOF
        cat <<EOF >>"${V2RAY_AGENT_BASE}/subscribe_local/clashMeta/${user}"
  - name: "${email}"
    type: vless
    server: ${add}
    port: ${port}
    uuid: ${id}
    udp: true
    tls: true
    network: grpc
    client-fingerprint: chrome
    servername: ${currentHost}
    grpc-opts:
      grpc-service-name: ${currentPath}grpc
EOF

        singBoxSubscribeLocalConfig=$(jq -r ". += [{\"tag\":\"${email}\",\"type\": \"vless\",\"server\": \"${add}\",\"server_port\": ${port},\"uuid\": \"${id}\",\"tls\": {  \"enabled\": true,  \"server_name\": \"${currentHost}\",  \"utls\": {    \"enabled\": true,    \"fingerprint\": \"chrome\"  }},\"packet_encoding\": \"xudp\",\"transport\": {  \"type\": \"grpc\",  \"service_name\": \"${currentPath}grpc\"}}]" "${V2RAY_AGENT_BASE}/subscribe_local/sing-box/${user}")
        echo "${singBoxSubscribeLocalConfig}" | jq . >"${V2RAY_AGENT_BASE}/subscribe_local/sing-box/${user}"

        echoContent yellow " ---> 二维码 VLESS(VLESS+gRPC+TLS)"
        echoContent green "    https://api.qrserver.com/v1/create-qr-code/?size=400x400&data=vless%3A%2F%2F${id}%40${add}%3A${port}%3Fencryption%3Dnone%26security%3Dtls%26type%3Dgrpc%26host%3D${currentHost}%26serviceName%3D${currentPath}grpc%26fp%3Dchrome%26path%3D${currentPath}grpc%26sni%3D${currentHost}%26alpn%3Dh2%23${email}"

    elif [[ "${type}" == "trojan" ]]; then
        # URLEncode
        echoContent yellow " ---> Trojan(TLS)"
        echoContent green "    trojan://${id}@${currentHost}:${port}?peer=${currentHost}&fp=chrome&sni=${currentHost}&alpn=http/1.1#${currentHost}_Trojan\n"

        cat <<EOF >>"${V2RAY_AGENT_BASE}/subscribe_local/default/${user}"
trojan://${id}@${currentHost}:${port}?peer=${currentHost}&fp=chrome&sni=${currentHost}&alpn=http/1.1#${email}_Trojan
EOF

        cat <<EOF >>"${V2RAY_AGENT_BASE}/subscribe_local/clashMeta/${user}"
  - name: "${email}"
    type: trojan
    server: ${currentHost}
    port: ${port}
    password: ${id}
    client-fingerprint: chrome
    udp: true
    sni: ${currentHost}
EOF
        singBoxSubscribeLocalConfig=$(jq -r ". += [{\"tag\":\"${email}\",\"type\":\"trojan\",\"server\":\"${currentHost}\",\"server_port\":${port},\"password\":\"${id}\",\"tls\":{\"alpn\":[\"http/1.1\"],\"enabled\":true,\"server_name\":\"${currentHost}\",\"utls\":{\"enabled\":true,\"fingerprint\":\"chrome\"}}}]" "${V2RAY_AGENT_BASE}/subscribe_local/sing-box/${user}")
        echo "${singBoxSubscribeLocalConfig}" | jq . >"${V2RAY_AGENT_BASE}/subscribe_local/sing-box/${user}"

        echoContent yellow " ---> 二维码 Trojan(TLS)"
        echoContent green "    https://api.qrserver.com/v1/create-qr-code/?size=400x400&data=trojan%3a%2f%2f${id}%40${currentHost}%3a${port}%3fpeer%3d${currentHost}%26fp%3Dchrome%26sni%3d${currentHost}%26alpn%3Dhttp/1.1%23${email}\n"

    elif [[ "${type}" == "trojangrpc" ]]; then
        # URLEncode

        echoContent yellow " ---> Trojan gRPC(TLS)"
        echoContent green "    trojan://${id}@${add}:${port}?encryption=none&peer=${currentHost}&fp=chrome&security=tls&type=grpc&sni=${currentHost}&alpn=h2&path=${currentPath}trojangrpc&serviceName=${currentPath}trojangrpc#${email}\n"
        cat <<EOF >>"${V2RAY_AGENT_BASE}/subscribe_local/default/${user}"
trojan://${id}@${add}:${port}?encryption=none&peer=${currentHost}&security=tls&type=grpc&fp=chrome&sni=${currentHost}&alpn=h2&path=${currentPath}trojangrpc&serviceName=${currentPath}trojangrpc#${email}
EOF
        cat <<EOF >>"${V2RAY_AGENT_BASE}/subscribe_local/clashMeta/${user}"
  - name: "${email}"
    server: ${add}
    port: ${port}
    type: trojan
    password: ${id}
    network: grpc
    sni: ${currentHost}
    udp: true
    grpc-opts:
      grpc-service-name: ${currentPath}trojangrpc
EOF

        singBoxSubscribeLocalConfig=$(jq -r ". += [{\"tag\":\"${email}\",\"type\":\"trojan\",\"server\":\"${add}\",\"server_port\":${port},\"password\":\"${id}\",\"tls\":{\"enabled\":true,\"server_name\":\"${currentHost}\",\"insecure\":true,\"utls\":{\"enabled\":true,\"fingerprint\":\"chrome\"}},\"transport\":{\"type\":\"grpc\",\"service_name\":\"${currentPath}trojangrpc\",\"idle_timeout\":\"15s\",\"ping_timeout\":\"15s\",\"permit_without_stream\":false},\"multiplex\":{\"enabled\":false,\"protocol\":\"smux\",\"max_streams\":32}}]" "${V2RAY_AGENT_BASE}/subscribe_local/sing-box/${user}")
        echo "${singBoxSubscribeLocalConfig}" | jq . >"${V2RAY_AGENT_BASE}/subscribe_local/sing-box/${user}"

        echoContent yellow " ---> 二维码 Trojan gRPC(TLS)"
        echoContent green "    https://api.qrserver.com/v1/create-qr-code/?size=400x400&data=trojan%3a%2f%2f${id}%40${add}%3a${port}%3Fencryption%3Dnone%26fp%3Dchrome%26security%3Dtls%26peer%3d${currentHost}%26type%3Dgrpc%26sni%3d${currentHost}%26path%3D${currentPath}trojangrpc%26alpn%3Dh2%26serviceName%3D${currentPath}trojangrpc%23${email}\n"

    elif [[ "${type}" == "hysteria" ]]; then
        _readCertMode
        local _cAddr="${currentHost}" _cURIAddr="${currentHost}" _cSNI="${currentHost}" _insNum=0 _insBool=false
        if [[ "${certMode}" == "selfsigned" ]]; then
            _cAddr="$(getPublicIP)"
            _cURIAddr="${_cAddr}"
            [[ "${_cAddr}" == *:* ]] && _cURIAddr="[${_cAddr}]"
            _cSNI="${selfSignedSNI:-www.bing.com}"
            _insNum=1
            _insBool=true
        fi
        echoContent yellow " ---> Hysteria(TLS)"
        local clashMetaPortContent="port: ${port}"
        local multiPort=
        local multiPortEncode
        if echo "${port}" | grep -q "-"; then
            clashMetaPortContent="ports: ${port}"
            multiPort="mport=${port}&"
            multiPortEncode="mport%3D${port}%26"
        fi

        echoContent green "    hysteria2://${id}@${_cURIAddr}:${singBoxHysteria2Port}?${multiPort}peer=${_cSNI}&insecure=${_insNum}&sni=${_cSNI}&alpn=h3#${email}\n"
        cat <<EOF >>"${V2RAY_AGENT_BASE}/subscribe_local/default/${user}"
hysteria2://${id}@${_cURIAddr}:${singBoxHysteria2Port}?${multiPort}peer=${_cSNI}&insecure=${_insNum}&sni=${_cSNI}&alpn=h3#${email}
EOF
        echoContent yellow " ---> v2rayN(hysteria+TLS)"
        echo "{\"server\": \"${_cURIAddr}:${port}\",\"socks5\": { \"listen\": \"127.0.0.1:7798\", \"timeout\": 300},\"auth\":\"${id}\",\"tls\":{\"sni\":\"${_cSNI}\",\"insecure\":${_insBool}}}" | jq

        cat <<EOF >>"${V2RAY_AGENT_BASE}/subscribe_local/clashMeta/${user}"
  - name: "${email}"
    type: hysteria2
    server: ${_cAddr}
    ${clashMetaPortContent}
    password: ${id}
    alpn:
        - h3
    sni: ${_cSNI}
    skip-cert-verify: ${_insBool}
    up: "${hysteria2ClientUploadSpeed} Mbps"
    down: "${hysteria2ClientDownloadSpeed} Mbps"
EOF

        singBoxSubscribeLocalConfig=$(jq -r ". += [{\"tag\":\"${email}\",\"type\":\"hysteria2\",\"server\":\"${_cAddr}\",\"server_port\":${singBoxHysteria2Port},\"up_mbps\":${hysteria2ClientUploadSpeed},\"down_mbps\":${hysteria2ClientDownloadSpeed},\"password\":\"${id}\",\"tls\":{\"enabled\":true,\"server_name\":\"${_cSNI}\",\"insecure\":${_insBool},\"alpn\":[\"h3\"]}}]" "${V2RAY_AGENT_BASE}/subscribe_local/sing-box/${user}")
        echo "${singBoxSubscribeLocalConfig}" | jq . >"${V2RAY_AGENT_BASE}/subscribe_local/sing-box/${user}"

        echoContent yellow " ---> 二维码 Hysteria2(TLS)"
        echoContent green "    https://api.qrserver.com/v1/create-qr-code/?size=400x400&data=hysteria2%3A%2F%2F${id}%40${_cURIAddr}%3A${singBoxHysteria2Port}%3F${multiPortEncode}peer%3D${_cSNI}%26insecure%3D${_insNum}%26sni%3D${_cSNI}%26alpn%3Dh3%23${email}\n"

    elif [[ "${type}" == "vlessReality" ]]; then
        local realityServerName=${xrayVLESSRealityServerName}
        local publicKey=${currentRealityPublicKey}
        local realityMldsa65Verify=${currentRealityMldsa65Verify}

        if [[ "${coreInstallType}" == "2" ]]; then
            realityServerName=${singBoxVLESSRealityVisionServerName}
            publicKey=${singBoxVLESSRealityPublicKey}
        fi
        echoContent yellow " ---> 通用格式(VLESS+reality+uTLS+Vision)"
        echoContent green "    vless://${id}@$(getPublicIP):${port}?encryption=none&security=reality&pqv=${realityMldsa65Verify}&type=tcp&sni=${realityServerName}&fp=chrome&pbk=${publicKey}&sid=${realityShortId}&flow=xtls-rprx-vision#${email}\n"

        echoContent yellow " ---> 格式化明文(VLESS+reality+uTLS+Vision)"
        echoContent green "协议类型:VLESS reality，地址:$(getPublicIP)，publicKey:${publicKey}，shortId: ${realityShortId}，pqv=${realityMldsa65Verify}，serverNames：${realityServerName}，端口:${port}，用户ID:${id}，传输方式:tcp，账户名:${email}\n"
        cat <<EOF >>"${V2RAY_AGENT_BASE}/subscribe_local/default/${user}"
vless://${id}@$(getPublicIP):${port}?encryption=none&security=reality&pqv=${realityMldsa65Verify}&type=tcp&sni=${realityServerName}&fp=chrome&pbk=${publicKey}&sid=${realityShortId}&flow=xtls-rprx-vision#${email}
EOF
        cat <<EOF >>"${V2RAY_AGENT_BASE}/subscribe_local/clashMeta/${user}"
  - name: "${email}"
    type: vless
    server: $(getPublicIP)
    port: ${port}
    uuid: ${id}
    network: tcp
    tls: true
    udp: true
    flow: xtls-rprx-vision
    servername: ${realityServerName}
    reality-opts:
      public-key: ${publicKey}
      short-id: ${realityShortId}
    client-fingerprint: chrome
EOF

        singBoxSubscribeLocalConfig=$(jq -r ". += [{\"tag\":\"${email}\",\"type\":\"vless\",\"server\":\"$(getPublicIP)\",\"server_port\":${port},\"uuid\":\"${id}\",\"flow\":\"xtls-rprx-vision\",\"tls\":{\"enabled\":true,\"server_name\":\"${realityServerName}\",\"utls\":{\"enabled\":true,\"fingerprint\":\"chrome\"},\"reality\":{\"enabled\":true,\"public_key\":\"${publicKey}\",\"short_id\":\"${realityShortId}\"}},\"packet_encoding\":\"xudp\"}]" "${V2RAY_AGENT_BASE}/subscribe_local/sing-box/${user}")
        echo "${singBoxSubscribeLocalConfig}" | jq . >"${V2RAY_AGENT_BASE}/subscribe_local/sing-box/${user}"

        echoContent yellow " ---> 二维码 VLESS(VLESS+reality+uTLS+Vision)"
        echoContent green "    https://api.qrserver.com/v1/create-qr-code/?size=400x400&data=vless%3A%2F%2F${id}%40$(getPublicIP)%3A${port}%3Fencryption%3Dnone%26security%3Dreality%26type%3Dtcp%26sni%3D${realityServerName}%26fp%3Dchrome%26pbk%3D${publicKey}%26sid%3D${realityShortId}%26flow%3Dxtls-rprx-vision%23${email}\n"

    elif [[ "${type}" == "vlessRealityGRPC" ]]; then
        local realityServerName=${xrayVLESSRealityServerName}
        local publicKey=${currentRealityPublicKey}
        local realityMldsa65Verify=${currentRealityMldsa65Verify}

        if [[ "${coreInstallType}" == "2" ]]; then
            realityServerName=${singBoxVLESSRealityGRPCServerName}
            publicKey=${singBoxVLESSRealityPublicKey}
        fi

        echoContent yellow " ---> 通用格式(VLESS+reality+uTLS+gRPC)"
        # pqv=${realityMldsa65Verify}&
        echoContent green "    vless://${id}@$(getPublicIP):${port}?encryption=none&security=reality&type=grpc&sni=${realityServerName}&fp=chrome&pbk=${publicKey}&sid=${realityShortId}&path=grpc&serviceName=grpc#${email}\n"

        echoContent yellow " ---> 格式化明文(VLESS+reality+uTLS+gRPC)"
        # pqv=${realityMldsa65Verify}，
        echoContent green "协议类型:VLESS reality，serviceName:grpc，地址:$(getPublicIP)，publicKey:${publicKey}，shortId: ${realityShortId}，serverNames：${realityServerName}，端口:${port}，用户ID:${id}，传输方式:gRPC，client-fingerprint：chrome，账户名:${email}\n"
        cat <<EOF >>"${V2RAY_AGENT_BASE}/subscribe_local/default/${user}"
vless://${id}@$(getPublicIP):${port}?encryption=none&security=reality&pqv=${realityMldsa65Verify}&type=grpc&sni=${realityServerName}&fp=chrome&pbk=${publicKey}&sid=${realityShortId}&path=grpc&serviceName=grpc#${email}
EOF
        cat <<EOF >>"${V2RAY_AGENT_BASE}/subscribe_local/clashMeta/${user}"
  - name: "${email}"
    type: vless
    server: $(getPublicIP)
    port: ${port}
    uuid: ${id}
    network: grpc
    tls: true
    udp: true
    servername: ${realityServerName}
    reality-opts:
      public-key: ${publicKey}
      short-id: ${realityShortId}
    grpc-opts:
      grpc-service-name: "grpc"
    client-fingerprint: chrome
EOF

        singBoxSubscribeLocalConfig=$(jq -r ". += [{\"tag\":\"${email}\",\"type\":\"vless\",\"server\":\"$(getPublicIP)\",\"server_port\":${port},\"uuid\":\"${id}\",\"tls\":{\"enabled\":true,\"server_name\":\"${realityServerName}\",\"utls\":{\"enabled\":true,\"fingerprint\":\"chrome\"},\"reality\":{\"enabled\":true,\"public_key\":\"${publicKey}\",\"short_id\":\"${realityShortId}\"}},\"packet_encoding\":\"xudp\",\"transport\":{\"type\":\"grpc\",\"service_name\":\"grpc\"}}]" "${V2RAY_AGENT_BASE}/subscribe_local/sing-box/${user}")
        echo "${singBoxSubscribeLocalConfig}" | jq . >"${V2RAY_AGENT_BASE}/subscribe_local/sing-box/${user}"

        echoContent yellow " ---> 二维码 VLESS(VLESS+reality+uTLS+gRPC)"
        echoContent green "    https://api.qrserver.com/v1/create-qr-code/?size=400x400&data=vless%3A%2F%2F${id}%40$(getPublicIP)%3A${port}%3Fencryption%3Dnone%26security%3Dreality%26type%3Dgrpc%26sni%3D${realityServerName}%26fp%3Dchrome%26pbk%3D${publicKey}%26sid%3D${realityShortId}%26path%3Dgrpc%26serviceName%3Dgrpc%23${email}\n"
    elif [[ "${type}" == "tuic" ]]; then
        _readCertMode
        local _cAddr="${currentHost}" _cURIAddr="${currentHost}" _cSNI="${currentHost}" _insNum=0 _insBool=false
        if [[ "${certMode}" == "selfsigned" ]]; then
            _cAddr="$(getPublicIP)"
            _cURIAddr="${_cAddr}"
            [[ "${_cAddr}" == *:* ]] && _cURIAddr="[${_cAddr}]"
            _cSNI="${selfSignedSNI:-www.bing.com}"
            _insNum=1
            _insBool=true
        fi
        local tuicUUID=
        tuicUUID=$(echo "${id}" | awk -F "[_]" '{print $1}')

        local tuicPassword=
        tuicPassword=$(echo "${id}" | awk -F "[_]" '{print $2}')

        if [[ -z "${email}" ]]; then
            echoContent red " ---> 获取用户失败，请重新安装"
            exit 0
        fi

        echoContent yellow " ---> 格式化明文(Tuic+TLS)"
        echoContent green "    协议类型:Tuic,地址:${_cAddr},端口：${port},uuid：${tuicUUID},password：${tuicPassword},congestion-controller:${tuicAlgorithm},alpn: h3,sni:${_cSNI},insecure:${_insNum},账户名:${email}\n"

        cat <<EOF >>"${V2RAY_AGENT_BASE}/subscribe_local/default/${user}"
tuic://${tuicUUID}:${tuicPassword}@${_cURIAddr}:${port}?congestion_control=${tuicAlgorithm}&alpn=h3&sni=${_cSNI}&udp_relay_mode=quic&allow_insecure=${_insNum}#${email}
EOF
        echoContent yellow " ---> v2rayN(Tuic+TLS)"
        echo "{\"relay\": {\"server\": \"${_cURIAddr}:${port}\",\"uuid\": \"${tuicUUID}\",\"password\": \"${tuicPassword}\",\"ip\": \"${_cAddr}\",\"congestion_control\": \"${tuicAlgorithm}\",\"alpn\": [\"h3\"]},\"local\": {\"server\": \"127.0.0.1:7798\"},\"log_level\": \"warn\"}" | jq

        cat <<EOF >>"${V2RAY_AGENT_BASE}/subscribe_local/clashMeta/${user}"
  - name: "${email}"
    server: ${_cAddr}
    type: tuic
    port: ${port}
    uuid: ${tuicUUID}
    password: ${tuicPassword}
    alpn:
     - h3
    congestion-controller: ${tuicAlgorithm}
    disable-sni: true
    reduce-rtt: true
    skip-cert-verify: ${_insBool}
    sni: ${_cSNI}
EOF

        singBoxSubscribeLocalConfig=$(jq -r ". += [{\"tag\":\"${email}\",\"type\": \"tuic\",\"server\": \"${_cAddr}\",\"server_port\": ${port},\"uuid\": \"${tuicUUID}\",\"password\": \"${tuicPassword}\",\"congestion_control\": \"${tuicAlgorithm}\",\"tls\": {\"enabled\": true,\"server_name\": \"${_cSNI}\",\"insecure\": ${_insBool},\"alpn\": [\"h3\"]}}]" "${V2RAY_AGENT_BASE}/subscribe_local/sing-box/${user}")
        echo "${singBoxSubscribeLocalConfig}" | jq . >"${V2RAY_AGENT_BASE}/subscribe_local/sing-box/${user}"

        echoContent yellow " ---> 二维码 Tuic"
        echoContent green "    https://api.qrserver.com/v1/create-qr-code/?size=400x400&data=tuic%3A%2F%2F${tuicUUID}%3A${tuicPassword}%40${_cURIAddr}%3A${port}%3Fcongestion_control%3D${tuicAlgorithm}%26alpn%3Dh3%26sni%3D${_cSNI}%26udp_relay_mode%3Dquic%26allow_insecure%3D${_insNum}%23${email}\n"
        if [[ "${coreInstallType}" == "2" ]]; then
            checkEmail=$(jq -r --arg currentEmail "$currentCustomEmail" ".inbounds[0].users[] | select(.name == \$currentEmail) | .name" ${configPath}${frontingType}.json)
        fi

        if [[ -n "${checkEmail}" ]]; then
            echoContent red " ---> email不可重复"
            exit 0
        fi
    elif [[ "${type}" == "anytls" ]]; then
        _readCertMode
        local _cAddr="${currentHost}" _cURIAddr="${currentHost}" _cSNI="${currentHost}" _insNum=0 _insBool=false
        if [[ "${certMode}" == "selfsigned" ]]; then
            _cAddr="$(getPublicIP)"
            _cURIAddr="${_cAddr}"
            [[ "${_cAddr}" == *:* ]] && _cURIAddr="[${_cAddr}]"
            _cSNI="${selfSignedSNI:-www.bing.com}"
            _insNum=1
            _insBool=true
        fi

        echoContent yellow " ---> 通用格式(AnyTLS)"
        echoContent green "    anytls://${id}@${_cURIAddr}:${port}?security=tls&sni=${_cSNI}&insecure=${_insNum}&fp=chrome#${email}\n"

        echoContent yellow " ---> 格式化明文(AnyTLS)"
        echoContent green "协议类型:AnyTLS，地址:${_cAddr}，端口:${port}，密码:${id}，SNI:${_cSNI}，insecure:${_insNum}，账户名:${email}\n"

        cat <<EOF >>"${V2RAY_AGENT_BASE}/subscribe_local/default/${user}"
anytls://${id}@${_cURIAddr}:${port}?security=tls&sni=${_cSNI}&insecure=${_insNum}&fp=chrome#${email}
EOF

        singBoxSubscribeLocalConfig=$(jq -r ". += [{\"tag\":\"${email}\",\"type\":\"anytls\",\"server\":\"${_cAddr}\",\"server_port\":${port},\"password\":\"${id}\",\"tls\":{\"enabled\":true,\"server_name\":\"${_cSNI}\",\"insecure\":${_insBool},\"utls\":{\"enabled\":true,\"fingerprint\":\"chrome\"}}}]" "${V2RAY_AGENT_BASE}/subscribe_local/sing-box/${user}")
        echo "${singBoxSubscribeLocalConfig}" | jq . >"${V2RAY_AGENT_BASE}/subscribe_local/sing-box/${user}"

        echoContent yellow " ---> 二维码 AnyTLS"
        echoContent green "    https://api.qrserver.com/v1/create-qr-code/?size=400x400&data=anytls%3A%2F%2F${id}%40${_cURIAddr}%3A${port}%3Fsecurity%3Dtls%26sni%3D${_cSNI}%26insecure%3D${_insNum}%26fp%3Dchrome%23${email}\n"
    fi
}

# 生成或读取自定义 UUID（供 addUser 调用）
customUUID() {
    currentCustomUUID=""
    local _inputUUID=""
    while [[ -z "${currentCustomUUID}" ]]; do
        read -r -e -p "请输入自定义UUID[回车随机生成]:" _inputUUID
        if [[ -z "${_inputUUID}" ]]; then
            if [[ -x "${V2RAY_AGENT_BASE}/sing-box/sing-box" ]]; then
                currentCustomUUID=$("${V2RAY_AGENT_BASE}/sing-box/sing-box" generate uuid)
            elif [[ -x "${V2RAY_AGENT_BASE}/xray/xray" ]]; then
                currentCustomUUID=$("${V2RAY_AGENT_BASE}/xray/xray" uuid)
            else
                currentCustomUUID=$(cat /proc/sys/kernel/random/uuid 2>/dev/null)
            fi
            echoContent green " ---> 随机UUID: ${currentCustomUUID}"
        elif [[ "${_inputUUID}" =~ ^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$ ]]; then
            currentCustomUUID="${_inputUUID}"
        else
            echoContent red " ---> UUID格式不合法，请重新输入（或直接回车随机生成）"
        fi
    done
}

# 生成或读取自定义用户名（供 addUser 调用）
customUserEmail() {
    currentCustomEmail=""
    local _inputEmail=""
    read -r -e -p "请输入自定义用户名[回车随机生成]:" _inputEmail
    if [[ -n "${_inputEmail}" ]]; then
        currentCustomEmail="${_inputEmail// /_}"
    else
        currentCustomEmail="${currentCustomUUID%%-*}-user"
        echoContent green " ---> 随机用户名: ${currentCustomEmail}"
    fi
}

# 添加用户
addUser() {
    read -r -e -p "请输入要添加的用户数量:" userNum
    echo
    if [[ -z "${userNum}" ]] || ! echo "${userNum}" | grep -qE '^[0-9]+$' || [[ "${userNum}" -le 0 ]]; then
        echoContent red " ---> 输入有误，请输入正整数"
        exit 0
    fi
    local userConfig=
    if [[ "${coreInstallType}" == "1" ]]; then
        userConfig=".inbounds[0].settings.clients"
    elif [[ "${coreInstallType}" == "2" ]]; then
        userConfig=".inbounds[0].users"
    fi

    while [[ ${userNum} -gt 0 ]]; do
        readConfigHostPathUUID
        local users=
        ((userNum--)) || true

        customUUID
        customUserEmail

        uuid=${currentCustomUUID}
        email=${currentCustomEmail}

        # VMess WS
        if [[ "${currentInstallProtocolType}" == *,3,* ]]; then
            local clients=
            if [[ "${coreInstallType}" == "1" ]]; then
                clients=$(initXrayClients 3 "${uuid}" "${email}")
            elif [[ "${coreInstallType}" == "2" ]]; then
                clients=$(initSingBoxClients 3 "${uuid}" "${email}")
            fi

            clients=$(jq -r "${userConfig} = ${clients}" ${configPath}05_VMess_WS_inbounds.json)
            echo "${clients}" | jq . >${configPath}05_VMess_WS_inbounds.json
        fi
        # vless reality vision
        if [[ "${currentInstallProtocolType}" == *,7,* ]]; then
            local clients=
            local realityUserConfig=
            if [[ "${coreInstallType}" == "1" ]]; then
                clients=$(initXrayClients 7 "${uuid}" "${email}")
                realityUserConfig=".inbounds[1].settings.clients"
            elif [[ "${coreInstallType}" == "2" ]]; then
                clients=$(initSingBoxClients 7 "${uuid}" "${email}")
                realityUserConfig=".inbounds[0].users"
            fi
            clients=$(jq -r "${realityUserConfig} = ${clients}" ${configPath}07_VLESS_vision_reality_inbounds.json)
            echo "${clients}" | jq . >${configPath}07_VLESS_vision_reality_inbounds.json
        fi

        # hysteria2
        if [[ "${currentInstallProtocolType}" == *,6,* ]]; then
            local clients=

            if [[ "${coreInstallType}" == "1" ]]; then
                clients=$(initXrayClients 6 "${uuid}" "${email}")
            elif [[ -n "${singBoxConfigPath}" ]]; then
                clients=$(initSingBoxClients 6 "${uuid}" "${email}")
            fi

            clients=$(jq -r ".inbounds[0].users = ${clients}" "${singBoxConfigPath}06_hysteria2_inbounds.json")
            echo "${clients}" | jq . >"${singBoxConfigPath}06_hysteria2_inbounds.json"
        fi

        # tuic
        if [[ "${currentInstallProtocolType}" == *,9,* ]]; then
            local clients=
            if [[ "${coreInstallType}" == "1" ]]; then
                clients=$(initXrayClients 9 "${uuid}" "${email}")
            elif [[ "${coreInstallType}" == "2" ]]; then
                clients=$(initSingBoxClients 9 "${uuid}" "${email}")
            fi

            clients=$(jq -r ".inbounds[0].users = ${clients}" "${singBoxConfigPath}09_tuic_inbounds.json")

            echo "${clients}" | jq . >"${singBoxConfigPath}09_tuic_inbounds.json"
        fi
        # naive and VMess HTTPUpgrade user management removed
        # anytls
        if [[ "${currentInstallProtocolType}" == *,13,* ]]; then
            local clients=
            clients=$(initSingBoxClients 13 "${uuid}" "${email}")

            clients=$(jq -r "${userConfig} = ${clients}" ${configPath}13_anytls_inbounds.json)
            echo "${clients}" | jq . >${configPath}13_anytls_inbounds.json
        fi
    done
    reloadCore
    echoContent green " ---> 添加完成（已有用户的 UUID 与 TUIC/AnyTLS 密码均已保留；可在 [7 -> 1 查看账号] 获取新用户链接）"
    readNginxSubscribe
    if [[ -n "${subscribePort}" ]]; then
        subscribe false
    fi
    manageAccount 1
}
# 移除用户
removeUser() {
    local _refFile="${configPath}${frontingType:-$frontingTypeReality}.json"
    local _userCount=0
    local delUserIndex=""

    if [[ "${coreInstallType}" == "1" ]]; then
        _userCount=$(jq -r '(.inbounds[0].settings.clients // .inbounds[1].settings.clients) | length' "${_refFile}" 2>/dev/null || echo 0)
        jq -r -c '(.inbounds[0].settings.clients // .inbounds[1].settings.clients)[]? | .email' "${_refFile}" | awk '{print NR":"$0}'
    elif [[ "${coreInstallType}" == "2" ]]; then
        _userCount=$(jq -r '.inbounds[0].users | length' "${_refFile}" 2>/dev/null || echo 0)
        jq -r -c '.inbounds[0].users[]? | (.name // .username)' "${_refFile}" | awk '{print NR":"$0}'
    fi

    if ! [[ "${_userCount}" =~ ^[0-9]+$ ]] || ((_userCount <= 1)); then
        echoContent yellow " ---> 当前仅剩 ${_userCount} 个用户，至少需保留 1 个用户，取消删除"
        return 0
    fi

    read -r -e -p "请选择要删除的用户编号[1-${_userCount}，回车取消]:" delUserIndex
    if [[ -z "${delUserIndex}" ]]; then
        echoContent yellow " ---> 已取消删除"
        return 0
    fi
    if ! [[ "${delUserIndex}" =~ ^[0-9]+$ ]] || ((delUserIndex < 1 || delUserIndex > _userCount)); then
        echoContent red " ---> 选择错误（请输入 1-${_userCount}），未做任何修改"
        return 1
    fi
    delUserIndex=$((delUserIndex - 1))

    if true; then

        if [[ "${currentInstallProtocolType}" == *,3,* ]]; then
            local vmessWSResult
            vmessWSResult=$(jq -r 'del(.inbounds[0].settings.clients['"${delUserIndex}"']//.inbounds[0].users['"${delUserIndex}"'])' ${configPath}05_VMess_WS_inbounds.json)
            echo "${vmessWSResult}" | jq . >${configPath}05_VMess_WS_inbounds.json
        fi

        if [[ "${currentInstallProtocolType}" == *,6,* ]]; then
            local hysteriaResult
            hysteriaResult=$(jq -r 'del(.inbounds[0].users['"${delUserIndex}"'])' "${singBoxConfigPath}06_hysteria2_inbounds.json")
            echo "${hysteriaResult}" | jq . >"${singBoxConfigPath}06_hysteria2_inbounds.json"
        fi
        if [[ "${currentInstallProtocolType}" == *,7,* ]]; then
            local vlessRealityResult
            vlessRealityResult=$(jq -r 'del(.inbounds[1].settings.clients['"${delUserIndex}"']//.inbounds[0].users['"${delUserIndex}"'])' ${configPath}07_VLESS_vision_reality_inbounds.json)
            echo "${vlessRealityResult}" | jq . >${configPath}07_VLESS_vision_reality_inbounds.json
        fi
        if [[ "${currentInstallProtocolType}" == *,9,* ]]; then
            local tuicResult
            tuicResult=$(jq -r 'del(.inbounds[0].users['"${delUserIndex}"'])' "${singBoxConfigPath}09_tuic_inbounds.json")
            echo "${tuicResult}" | jq . >"${singBoxConfigPath}09_tuic_inbounds.json"
        fi
        # protocol 10 and 11 user deletion removed
        # AnyTLS
        if [[ "${currentInstallProtocolType}" == *,13,* ]]; then
            local anyTLSResult
            anyTLSResult=$(jq -r 'del(.inbounds[0].users['"${delUserIndex}"'])' "${singBoxConfigPath}13_anytls_inbounds.json")
            echo "${anyTLSResult}" | jq . >"${singBoxConfigPath}13_anytls_inbounds.json"
        fi
        reloadCore
        readNginxSubscribe
        if [[ -n "${subscribePort}" ]]; then
            subscribe false
        fi
    fi
    manageAccount 1
}
# 更新脚本
updateV2RayAgent() {
    echoContent skyBlue "\n进度  $1/${totalProgress} : 更新v2ray-agent脚本"
    local tmpScript="${V2RAY_AGENT_BASE}/install.sh.tmp"
    rm -f "${tmpScript}"
    if [[ "${release}" == "alpine" ]]; then
        wget -q -O "${tmpScript}" "https://raw.githubusercontent.com/kzb12580/v2ray-agent/master/install.sh"
    else
        wget -q "${wgetShowProgressStatus}" -O "${tmpScript}" "https://raw.githubusercontent.com/kzb12580/v2ray-agent/master/install.sh"
    fi

    if [[ ! -s "${tmpScript}" ]] || ! head -1 "${tmpScript}" | grep -q '^#!/'; then
        rm -f "${tmpScript}"
        echoContent red "\n ---> 下载更新失败或文件异常，已保留现有脚本"
        echoContent yellow "如更新不成功，请手动执行下面命令\n"
        echoContent skyBlue "wget -P /root -N https://raw.githubusercontent.com/kzb12580/v2ray-agent/master/install.sh && chmod 700 /root/install.sh && /root/install.sh"
        echo
        exit 1
    fi

    chmod 700 "${tmpScript}"
    mv -f "${tmpScript}" "${V2RAY_AGENT_BASE}/install.sh"
    local version
    version=$(grep -m1 '当前版本：v' "${V2RAY_AGENT_BASE}/install.sh" | awk -F '[v]' '{print $2}' | awk -F '[\"]' '{print $1}')

    echoContent green "\n ---> 更新完毕"
    echoContent yellow " ---> 请手动执行[vasma]打开脚本"
    echoContent green " ---> 当前版本：${version}\n"
    echoContent yellow "如更新不成功，请手动执行下面命令\n"
    echoContent skyBlue "wget -P /root -N https://raw.githubusercontent.com/kzb12580/v2ray-agent/master/install.sh && chmod 700 /root/install.sh && /root/install.sh"
    echo
    exit 0
}

# 防火墙
handleFirewall() {
    if systemctl status ufw 2>/dev/null | grep -q "active (exited)" && [[ "$1" == "stop" ]]; then
        # 备份防火墙规则
        ufw status verbose >"${V2RAY_AGENT_BASE}/backup_ufw_rules_$(date +%Y%m%d%H%M%S).txt" 2>/dev/null
        systemctl stop ufw >/dev/null 2>&1
        systemctl disable ufw >/dev/null 2>&1
        echoContent green " ---> ufw关闭成功"

    fi

    if systemctl status firewalld 2>/dev/null | grep -q "active (running)" && [[ "$1" == "stop" ]]; then
        # 备份防火墙规则
        firewall-cmd --list-all >"${V2RAY_AGENT_BASE}/backup_firewalld_rules_$(date +%Y%m%d%H%M%S).txt" 2>/dev/null
        systemctl stop firewalld >/dev/null 2>&1
        systemctl disable firewalld >/dev/null 2>&1
        echoContent green " ---> firewalld关闭成功"
    fi
}

# 安装BBR
bbrInstall() {
    echoContent red "\n=============================================================="
    echoContent green "BBR、DD脚本用的[ylx2016]的成熟作品，地址[https://github.com/ylx2016/Linux-NetSpeed]，请熟知"
    echoContent yellow "1.安装脚本【推荐原版BBR+FQ】"
    echoContent yellow "2.回退主目录"
    echoContent red "=============================================================="
    read -r -e -p "请选择:" installBBRStatus
    if [[ "${installBBRStatus}" == "1" ]]; then
        wget -O tcpx.sh "https://github.com/ylx2016/Linux-NetSpeed/raw/master/tcpx.sh"
        if [[ ! -f "tcpx.sh" ]] || [[ ! -s "tcpx.sh" ]]; then
            echoContent red " ---> BBR脚本下载失败，请检查网络后重试"
            rm -f tcpx.sh
            return
        fi
        # 检查下载的是否为有效shell脚本
        if ! head -1 tcpx.sh | grep -q "#!/"; then
            echoContent red " ---> BBR脚本校验失败（非有效脚本文件），可能下载被篡改"
            rm -f tcpx.sh
            return
        fi
        chmod +x tcpx.sh && ./tcpx.sh
    else
        menu
    fi
}

# 查看、检查日志
checkLog() {
    if [[ "${coreInstallType}" == "2" ]]; then
        echoContent red "\n ---> 此功能仅支持Xray-core内核"
        exit 0
    fi
    if [[ -z "${configPath}" && -z "${realityStatus}" ]]; then
        echoContent red " ---> 没有检测到安装目录，请执行脚本安装内容"
        exit 0
    fi
    local realityLogShow=
    local logStatus=false
    if grep -q "access" ${configPath}00_log.json; then
        logStatus=true
    fi

    echoContent skyBlue "\n功能 $1/${totalProgress} : 查看日志"
    echoContent red "\n=============================================================="
    echoContent yellow "# 建议仅调试时打开access日志\n"

    if [[ "${logStatus}" == "false" ]]; then
        echoContent yellow "1.打开access日志"
    else
        echoContent yellow "1.关闭access日志"
    fi

    echoContent yellow "2.监听access日志"
    echoContent yellow "3.监听error日志"
    echoContent yellow "4.查看证书定时任务日志"
    echoContent yellow "5.查看证书安装日志"
    echoContent yellow "6.清空日志"
    echoContent red "=============================================================="

    read -r -e -p "请选择:" selectAccessLogType
    local configPathLog=${configPath//conf\//}

    case ${selectAccessLogType} in
    1)
        if [[ "${logStatus}" == "false" ]]; then
            realityLogShow=true
            cat <<EOF >${configPath}00_log.json
{
  "log": {
  	"access":"${configPathLog}access.log",
    "error": "${configPathLog}error.log",
    "loglevel": "debug"
  }
}
EOF
        elif [[ "${logStatus}" == "true" ]]; then
            realityLogShow=false
            cat <<EOF >${configPath}00_log.json
{
  "log": {
    "error": "${configPathLog}error.log",
    "loglevel": "warning"
  }
}
EOF
        fi

        if [[ ${realityStatus} == "7" ]]; then
            local vlessVisionRealityInbounds
            vlessVisionRealityInbounds=$(jq -r ".inbounds[1].streamSettings.realitySettings.show=${realityLogShow}" "${configPath}07_VLESS_vision_reality_inbounds.json")
            echo "${vlessVisionRealityInbounds}" | jq . >"${configPath}07_VLESS_vision_reality_inbounds.json"
        fi
        reloadCore
        checkLog 1
        ;;
    2)
        tail -f "${configPathLog}access.log"
        ;;
    3)
        tail -f "${configPathLog}error.log"
        ;;
    4)
        if [[ ! -f "${V2RAY_AGENT_BASE}/crontab_tls.log" ]]; then
            touch ${V2RAY_AGENT_BASE}/crontab_tls.log
        fi
        tail -n 100 ${V2RAY_AGENT_BASE}/crontab_tls.log
        ;;
    5)
        tail -n 100 ${V2RAY_AGENT_BASE}/tls/acme.log
        ;;
    6)
        echo >"${configPathLog}access.log"
        echo >"${configPathLog}error.log"
        ;;
    esac
}

# 脚本快捷方式
aliasInstall() {

    if [[ -f "$HOME/install.sh" ]] && [[ -d "${V2RAY_AGENT_BASE}" ]] && grep -qE "作者[:：]mack-a" "$HOME/install.sh"; then
        mv "$HOME/install.sh" ${V2RAY_AGENT_BASE}/install.sh
        local vasmaType=
        if [[ -d "/usr/bin/" ]]; then
            if [[ ! -f "/usr/bin/vasma" ]]; then
                ln -s ${V2RAY_AGENT_BASE}/install.sh /usr/bin/vasma
                chmod 700 /usr/bin/vasma
                vasmaType=true
            fi

            rm -rf "$HOME/install.sh"
        elif [[ -d "/usr/sbin" ]]; then
            if [[ ! -f "/usr/sbin/vasma" ]]; then
                ln -s ${V2RAY_AGENT_BASE}/install.sh /usr/sbin/vasma
                chmod 700 /usr/sbin/vasma
                vasmaType=true
            fi
            rm -rf "$HOME/install.sh"
        fi
        if [[ "${vasmaType}" == "true" ]]; then
            echoContent green "快捷方式创建成功，可执行[vasma]重新打开脚本"
        fi
    fi
}

# 检查ipv6、ipv4
checkIPv6() {
    currentIPv6IP=$(curl -s -6 -m 4 http://www.cloudflare.com/cdn-cgi/trace | grep "ip" | cut -d "=" -f 2)

    if [[ -z "${currentIPv6IP}" ]]; then
        echoContent red " ---> 不支持ipv6"
        exit 0
    fi
}

# ipv6 分流
ipv6Routing() {
    if [[ -z "${configPath}" ]]; then
        echoContent red " ---> 未安装，请使用脚本安装"
        menu
        exit 0
    fi

    checkIPv6
    echoContent skyBlue "\n功能 1/${totalProgress} : IPv6分流"
    echoContent red "\n=============================================================="
    echoContent yellow "1.查看已分流域名"
    echoContent yellow "2.添加域名"
    echoContent yellow "3.设置IPv6全局"
    echoContent yellow "4.卸载IPv6分流"
    echoContent red "=============================================================="
    read -r -e -p "请选择:" ipv6Status
    if [[ "${ipv6Status}" == "1" ]]; then
        showIPv6Routing
        exit 0
    elif [[ "${ipv6Status}" == "2" ]]; then
        echoContent red "=============================================================="
        echoContent yellow "# 注意事项\n"
        echoContent yellow "# 注意事项"
        echoContent yellow "# 使用教程：https://www.v2ray-agent.com/archives/1683226921000 \n"

        read -r -e -p "请按照上面示例录入域名:" domainList
        if [[ "${coreInstallType}" == "1" ]]; then
            addXrayRouting IPv6_out outboundTag "${domainList}"
            addXrayOutbound IPv6_out
        fi

        if [[ -n "${singBoxConfigPath}" ]]; then
            addSingBoxRouteRule "IPv6_out" "${domainList}" "IPv6_route"
            addSingBoxOutbound 01_direct_outbound
            addSingBoxOutbound IPv6_out
            addSingBoxOutbound IPv4_out
        fi

        echoContent green " ---> 添加完毕"

    elif [[ "${ipv6Status}" == "3" ]]; then

        echoContent red "=============================================================="
        echoContent yellow "# 注意事项\n"
        echoContent yellow "1.会删除所有设置的分流规则"
        echoContent yellow "2.会删除IPv6之外的所有出站规则\n"
        read -r -e -p "是否确认设置？[y/n]:" IPv6OutStatus

        if [[ "${IPv6OutStatus}" == "y" ]]; then
            if [[ "${coreInstallType}" == "1" ]]; then
                addXrayOutbound IPv6_out
                removeXrayOutbound IPv4_out
                removeXrayOutbound z_direct_outbound
                removeXrayOutbound blackhole_out
                removeXrayOutbound wireguard_out_IPv4
                removeXrayOutbound wireguard_out_IPv6
                removeXrayOutbound socks5_outbound

                rm -f ${configPath}09_routing.json >/dev/null 2>&1
            fi
            if [[ -n "${singBoxConfigPath}" ]]; then

                removeSingBoxConfig IPv4_out

                removeSingBoxConfig wireguard_endpoints_IPv4_route
                removeSingBoxConfig wireguard_endpoints_IPv6_route
                removeSingBoxConfig wireguard_endpoints_IPv4
                removeSingBoxConfig wireguard_endpoints_IPv6

                removeSingBoxConfig socks5_02_inbound_route

                removeSingBoxConfig IPv6_route

                removeSingBoxConfig 01_direct_outbound

                addSingBoxOutbound IPv6_out

            fi

            echoContent green " ---> IPv6全局出站设置完毕"
        else

            echoContent green " ---> 放弃设置"
            exit 0
        fi

    elif [[ "${ipv6Status}" == "4" ]]; then
        if [[ "${coreInstallType}" == "1" ]]; then
            unInstallRouting IPv6_out outboundTag

            removeXrayOutbound IPv6_out
            addXrayOutbound "z_direct_outbound"
        fi

        if [[ -n "${singBoxConfigPath}" ]]; then
            removeSingBoxConfig IPv6_out
            removeSingBoxConfig "IPv6_route"
            addSingBoxOutbound "01_direct_outbound"
        fi

        echoContent green " ---> IPv6分流卸载成功"
    else
        echoContent red " ---> 选择错误"
        exit 0
    fi

    reloadCore
}

# ipv6分流规则展示
showIPv6Routing() {
    if [[ "${coreInstallType}" == "1" ]]; then
        if [[ -f "${configPath}09_routing.json" ]]; then
            echoContent yellow "Xray-core："
            jq -r -c '.routing.rules[]|select (.outboundTag=="IPv6_out")|.domain' ${configPath}09_routing.json | jq -r
        elif [[ ! -f "${configPath}09_routing.json" && -f "${configPath}IPv6_out.json" ]]; then
            echoContent yellow "Xray-core"
            echoContent green " ---> 已设置IPv6全局分流"
        else
            echoContent yellow " ---> 未安装IPv6分流"
        fi

    fi
    if [[ -n "${singBoxConfigPath}" ]]; then
        if [[ -f "${singBoxConfigPath}IPv6_route.json" ]]; then
            echoContent yellow "sing-box"
            jq -r -c '.route.rules[]|select (.outbound=="IPv6_out")' "${singBoxConfigPath}IPv6_route.json" | jq -r
        elif [[ ! -f "${singBoxConfigPath}IPv6_route.json" && -f "${singBoxConfigPath}IPv6_out.json" ]]; then
            echoContent yellow "sing-box"
            echoContent green " ---> 已设置IPv6全局分流"
        else
            echoContent yellow " ---> 未安装IPv6分流"
        fi
    fi
}
# bt下载管理
btTools() {
    if [[ "${coreInstallType}" == "2" ]]; then
        echoContent red "\n ---> 此功能仅支持Xray-core内核，请等待后续更新"
        exit 0
    fi
    if [[ -z "${configPath}" ]]; then
        echoContent red " ---> 未安装，请使用脚本安装"
        menu
        exit 0
    fi

    echoContent skyBlue "\n功能 1/${totalProgress} : bt下载管理"
    echoContent red "\n=============================================================="

    if [[ -f ${configPath}09_routing.json ]] && grep -q bittorrent <${configPath}09_routing.json; then
        echoContent yellow "当前状态:已禁止下载BT"
    else
        echoContent yellow "当前状态:允许下载BT"
    fi

    echoContent yellow "1.禁止下载BT"
    echoContent yellow "2.允许下载BT"
    echoContent red "=============================================================="
    read -r -e -p "请选择:" btStatus
    if [[ "${btStatus}" == "1" ]]; then

        if [[ -f "${configPath}09_routing.json" ]]; then

            unInstallRouting blackhole_out outboundTag bittorrent

            routing=$(jq -r '.routing.rules += [{"type":"field","outboundTag":"blackhole_out","protocol":["bittorrent"]}]' ${configPath}09_routing.json)

            echo "${routing}" | jq . >${configPath}09_routing.json

        else
            cat <<EOF >${configPath}09_routing.json
{
    "routing":{
        "domainStrategy": "IPOnDemand",
        "rules": [
          {
            "type": "field",
            "outboundTag": "blackhole_out",
            "protocol": [ "bittorrent" ]
          }
        ]
  }
}
EOF
        fi

        installSniffing
        removeXrayOutbound blackhole_out
        addXrayOutbound blackhole_out

        echoContent green " ---> 禁止BT下载"

    elif [[ "${btStatus}" == "2" ]]; then

        unInstallSniffing

        unInstallRouting blackhole_out outboundTag bittorrent

        echoContent green " ---> 允许BT下载"
    else
        echoContent red " ---> 选择错误"
        exit 0
    fi

    reloadCore
}

# 域名黑名单
blacklist() {
    if [[ -z "${configPath}" ]]; then
        echoContent red " ---> 未安装，请使用脚本安装"
        menu
        exit 0
    fi

    echoContent skyBlue "\n进度  $1/${totalProgress} : 域名黑名单"
    echoContent red "\n=============================================================="
    echoContent yellow "1.查看已屏蔽域名"
    echoContent yellow "2.添加域名"
    echoContent yellow "3.屏蔽大陆域名+IP"
    echoContent yellow "4.卸载黑/白名单"
    echoContent yellow "5.添加IP"
    echoContent yellow "6.添加域名白名单"
    echoContent red "=============================================================="

    read -r -e -p "请选择:" blacklistStatus
    if [[ "${blacklistStatus}" == "1" ]]; then
        if [[ -f "${configPath}09_routing.json" ]]; then
            jq -r -c '.routing.rules[]? | select(.outboundTag=="blackhole_out") | .domain // empty' "${configPath}09_routing.json"
        fi
        if [[ -n "${singBoxConfigPath}" && -f "${singBoxConfigPath}block_domain_route.json" ]]; then
            echoContent yellow " ---> sing-box 已屏蔽规则（block_domain_route.json）:"
            jq -r '.route.rules[]? | (.rule_set[]?, .domain_regex[]?)' "${singBoxConfigPath}block_domain_route.json" 2>/dev/null || true
        fi
        exit 0
    elif [[ "${blacklistStatus}" == "2" ]]; then
        echoContent red "=============================================================="
        echoContent yellow "# 注意事项\n"
        echoContent yellow "1.规则支持预定义域名列表[https://github.com/v2fly/domain-list-community]"
        echoContent yellow "2.规则支持自定义域名"
        echoContent yellow "3.录入示例:speedtest,facebook,cn,example.com"
        echoContent yellow "4.如果域名在预定义域名列表中存在则使用 geosite:xx，如果不存在则默认使用输入的域名"
        echoContent yellow "5.添加规则为增量配置，不会删除之前设置的内容\n"
        read -r -e -p "请按照上面示例录入域名:" domainList
        # 输入验证：只允许字母、数字、点、逗号、连字符和通配符
        if [[ -n "${domainList}" ]] && ! echo "${domainList}" | grep -qE '^[a-zA-Z0-9.*,\-]+$'; then
            echoContent red " ---> 输入格式不合法，仅允许域名/IP格式（字母、数字、点、逗号、连字符）"
            blacklist
            return
        fi
        if [[ "${coreInstallType}" == "1" ]]; then
            addXrayRouting blackhole_out outboundTag "${domainList}"
            addXrayOutbound blackhole_out
        fi

        if [[ -n "${singBoxConfigPath}" ]]; then
            addSingBoxRouteRule "reject" "${domainList}" "block_domain_route"
            removeSingBoxConfig "block_domain_outbound"
            addSingBoxOutbound "01_direct_outbound"
        fi
        echoContent green " ---> 添加完毕"

    elif [[ "${blacklistStatus}" == "3" ]]; then
        local allowDomainList="googleplay.com,play.google.com,play.googleapis.com,play-lh.googleusercontent.com,play-games.googleusercontent.com,play-fe.googleapis.com,dl.google.com,apple.com,apple-pki,apple-tvplus,apple-update,itunes,icloud,beats,bing.com,microsoft.com,gstatic,xn--ngstr-lra8j.com,googleapis.com,googleapis.cn"

        if [[ "${coreInstallType}" == "1" ]]; then
            unInstallRouting blackhole_out outboundTag
            unInstallRouting blackhole_ip_out outboundTag

            addXrayRouting blackhole_out outboundTag "cn"
            addXrayIPRouting blackhole_ip_out outboundTag "cn"
            addXrayRouting allow_domain_direct_outbound outboundTag "${allowDomainList}" "top"

            addXrayOutbound blackhole_out
            addXrayOutbound blackhole_ip_out
            addXrayOutbound allow_domain_direct_outbound
        fi

        if [[ -n "${singBoxConfigPath}" ]]; then

            addSingBoxRouteRule "reject" "cn" "cn_block_route"
            addSingBoxGeoIPRouteRule "reject" "cn" "cn_block_ip_route"
            addSingBoxRouteRule "01_direct_outbound" "${allowDomainList}" "00_allow_domain_route"

            removeSingBoxConfig "cn_block_outbound"
            removeSingBoxConfig "block_ip_outbound"
            addSingBoxOutbound "01_direct_outbound"
        fi

        echoContent green " ---> 屏蔽大陆域名+IP完毕"

    elif [[ "${blacklistStatus}" == "4" ]]; then
        if [[ "${coreInstallType}" == "1" ]]; then
            unInstallRouting blackhole_out outboundTag
            unInstallRouting blackhole_ip_out outboundTag
            unInstallRouting allow_domain_direct_outbound outboundTag

            removeXrayOutbound blackhole_ip_out
            removeXrayOutbound allow_domain_direct_outbound
        fi

        if [[ -n "${singBoxConfigPath}" ]]; then
            removeSingBoxConfig "cn_block_route"
            removeSingBoxConfig "cn_block_outbound"
            removeSingBoxConfig "cn_block_ip_route"
            removeSingBoxConfig "block_ip_route"
            removeSingBoxConfig "block_ip_outbound"

            removeSingBoxConfig "cn_01_google_play_route"
            removeSingBoxConfig "00_allow_domain_route"

            removeSingBoxConfig "block_domain_route"
            removeSingBoxConfig "block_domain_outbound"
        fi
        echoContent green " ---> 域名黑名单/白名单删除完毕"
    elif [[ "${blacklistStatus}" == "5" ]]; then
        echoContent red "=============================================================="
        echoContent yellow "录入示例:1.1.1.1,8.8.8.8,1.1.1.0/24,2400:3200::/32\n"
        read -r -e -p "请按照上面示例录入IP:" ipList
        if [[ -z "${ipList}" ]]; then
            echoContent red " ---> IP不可为空"
            exit 0
        fi

        if [[ "${coreInstallType}" == "1" ]]; then
            addXrayIPRouting blackhole_ip_out outboundTag "${ipList}"
            addXrayOutbound blackhole_ip_out
        fi

        if [[ -n "${singBoxConfigPath}" ]]; then
            addSingBoxIPRouteRule "reject" "${ipList}" "block_ip_route"
            removeSingBoxConfig "block_ip_outbound"
        fi
        echoContent green " ---> 添加IP完毕"
    elif [[ "${blacklistStatus}" == "6" ]]; then
        echoContent red "=============================================================="
        echoContent yellow "录入示例:speedtest,openai,google.com\n"
        read -r -e -p "请按照上面示例录入域名:" allowDomainList
        if [[ -z "${allowDomainList}" ]]; then
            echoContent red " ---> 域名不可为空"
            exit 0
        fi

        if [[ "${coreInstallType}" == "1" ]]; then
            addXrayRouting allow_domain_direct_outbound outboundTag "${allowDomainList}" "top"
            addXrayOutbound allow_domain_direct_outbound
        fi

        if [[ -n "${singBoxConfigPath}" ]]; then
            addSingBoxRouteRule "01_direct_outbound" "${allowDomainList}" "00_allow_domain_route"
            addSingBoxOutbound "01_direct_outbound"
        fi
        echoContent green " ---> 添加域名白名单完毕"
    else
        echoContent red " ---> 选择错误"
        exit 0
    fi
    reloadCore
}
# 下载 dlc.dat_plain.yml 到核心目录
downloadDLCPlainYAML() {
    local corePath=$1
    local dlcFilePath="${corePath}/dlc.dat_plain.yml"
    local tmpFilePath="${dlcFilePath}.tmp"

    if [[ -z "${corePath}" ]]; then
        return 1
    fi

    mkdir -p "${corePath}" >/dev/null 2>&1
    if [[ -s "${dlcFilePath}" ]]; then
        return 0
    fi
    local dlcDownloadURL="https://github.com/v2fly/domain-list-community/releases/latest/download/dlc.dat_plain.yml"
    if [[ "${release}" == "alpine" ]]; then
        wget -c -O "${tmpFilePath}" "${dlcDownloadURL}" >/dev/null 2>&1
    else
        wget -c "${wgetShowProgressStatus}" -O "${tmpFilePath}" "${dlcDownloadURL}" >/dev/null 2>&1
    fi

    # shellcheck disable=SC2181
    if [[ "$?" -ne 0 || ! -s "${tmpFilePath}" ]]; then
        rm -f "${tmpFilePath}" >/dev/null 2>&1
        return 1
    fi

    mv "${tmpFilePath}" "${dlcFilePath}" >/dev/null 2>&1
}

# 转义grep/regex匹配字符
escapeDLCRegexPattern() {
    # shellcheck disable=SC2016
    # shellcheck disable=SC2001
    echo "$1" | sed -e 's/[.[\*^$()+?{|]/\\&/g'
}

# 根据规则行号向上回溯对应name
getDLCNameByRuleLine() {
    local ruleLine=$1
    local dlcFilePath=$2
    awk -v targetLine="${ruleLine}" '
    /^[[:space:]]*-[[:space:]]*name:[[:space:]]*/ {
        line = $0
        sub(/^[[:space:]]*-[[:space:]]*name:[[:space:]]*/, "", line)
        currentName = line
    }
    NR == targetLine {
        print currentName
        exit
    }' "${dlcFilePath}"
}

isDomainFormat() {
    local target=$1
    [[ "${target}" =~ ^([a-zA-Z0-9]([a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?\.)+[a-zA-Z0-9-]{2,63}$ ]]
}

# 根据输入域名匹配 dlc.dat_plain.yml 对应 geosite name
getDLCGeositeName() {
    local inputRule=$1
    local corePath=$2
    local dlcFilePath="${corePath}/dlc.dat_plain.yml"

    if [[ -z "${inputRule}" || -z "${corePath}" ]]; then
        echo ""
        return
    fi

    local normalizedInput
    normalizedInput=$(echo "${inputRule}" | tr '[:upper:]' '[:lower:]' | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')
    normalizedInput=${normalizedInput#domain:}
    normalizedInput=${normalizedInput#full:}
    normalizedInput=${normalizedInput#keyword:}

    if [[ -z "${normalizedInput}" ]]; then
        echo ""
        return
    fi

    if isDomainFormat "${normalizedInput}"; then
        return
    fi

    if ! downloadDLCPlainYAML "${corePath}"; then
        echo ""
        return
    fi

    local escapedInput=
    escapedInput=$(escapeDLCRegexPattern "${normalizedInput}")

    local matchedLine=
    matchedLine=$(grep -n -m1 -E "^[[:space:]]*-[[:space:]]*name:[[:space:]]*${escapedInput}[[:space:]]*$" "${dlcFilePath}")
    if [[ -n "${matchedLine}" ]]; then
        echo "${normalizedInput}"
    fi
}

# 获取规则匹配结果，优先geosite，失败回退domain
getDLCMatchedRuleValue() {
    local inputRule=$1
    local corePath=$2
    local normalizedInput=
    normalizedInput=$(echo "${inputRule}" | tr '[:upper:]' '[:lower:]' | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')

    if isDomainFormat "${normalizedInput}"; then
        local escapedDomain=
        escapedDomain=$(escapeDLCRegexPattern "${normalizedInput}")
        echo "regexp:.*${escapedDomain}.*"
        return
    fi

    local matchedRuleName=
    matchedRuleName=$(getDLCGeositeName "${normalizedInput}" "${corePath}")
    if [[ -n "${matchedRuleName}" ]]; then
        echo "geosite:${matchedRuleName}"
    else
        echo "domain:${normalizedInput}"
    fi
}

# 添加routing配置
addXrayRouting() {

    local tag=$1    # warp-socks
    local type=$2   # outboundTag/inboundTag
    local domain=$3 # 域名
    local rulePosition=$4

    if [[ -z "${tag}" || -z "${type}" || -z "${domain}" ]]; then
        echoContent red " ---> 参数错误"
        exit 0
    fi

    local routingRule=
    if [[ ! -f "${configPath}09_routing.json" ]]; then
        cat <<EOF >${configPath}09_routing.json
{
    "routing":{
        "type": "field",
        "rules": [
            {
                "type": "field",
                "domain": [
                ],
            "outboundTag": "${tag}"
          }
        ]
  }
}
EOF
    fi
    local routingRule=
    routingRule=$(jq -r ".routing.rules[]|select(.outboundTag==\"${tag}\" and (.protocol == null))" ${configPath}09_routing.json)

    if [[ -z "${routingRule}" ]]; then
        routingRule="{\"type\": \"field\",\"domain\": [],\"outboundTag\": \"${tag}\"}"
    fi

    while read -r line; do
if echo "${routingRule}" | grep -qF "${line}"; then
                echoContent yellow " ---> ${line}已存在，跳过"
        else
            local matchedRuleValue
            matchedRuleValue=$(getDLCMatchedRuleValue "${line}" "${V2RAY_AGENT_BASE}/xray")
            routingRule=$(echo "${routingRule}" | jq -r --arg rule "${matchedRuleValue}" '.domain += [$rule]')
        fi
    done < <(echo "${domain}" | tr ',' '\n')

    unInstallRouting "${tag}" "${type}"
    if ! grep -q "gstatic.com" ${configPath}09_routing.json && [[ "${tag}" == "blackhole_out" ]]; then
        local routing=
        routing=$(jq -r ".routing.rules += [{\"type\": \"field\",\"domain\": [\"domain:gstatic.com\"],\"outboundTag\": \"allow_domain_direct_outbound\"}]" ${configPath}09_routing.json)
        echo "${routing}" | jq . >${configPath}09_routing.json
        addXrayOutbound allow_domain_direct_outbound
    fi

    if [[ "${rulePosition}" == "top" ]]; then
        routing=$(jq -r ".routing.rules = [${routingRule}] + .routing.rules" ${configPath}09_routing.json)
    else
        routing=$(jq -r ".routing.rules += [${routingRule}]" ${configPath}09_routing.json)
    fi
    echo "${routing}" | jq . >${configPath}09_routing.json
}

# 添加 Xray IP 屏蔽路由规则
# 支持 geoip:cn 与自定义 IPv4/IPv6/CIDR
addXrayIPRouting() {

    local tag=$1
    local type=$2
    local ipList=$3

    if [[ -z "${tag}" || -z "${type}" || -z "${ipList}" ]]; then
        echoContent red " ---> 参数错误"
        exit 0
    fi

    if [[ ! -f "${configPath}09_routing.json" ]]; then
        cat <<EOF >${configPath}09_routing.json
{
    "routing":{
        "type": "field",
        "rules": []
    }
}
EOF
    fi

    local routingRule=
    routingRule=$(jq -r ".routing.rules[]|select(.outboundTag==\"${tag}\" and (.protocol == null) and (.ip != null))" ${configPath}09_routing.json)
    if [[ -z "${routingRule}" ]]; then
        routingRule="{\"type\": \"field\",\"ip\": [],\"outboundTag\": \"${tag}\"}"
    fi

    while read -r line; do
        line=$(echo "${line}" | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')
        if [[ -z "${line}" ]]; then
            continue
        fi

        local ipRuleValue=${line}
        if [[ "${line}" == "cn" ]]; then
            ipRuleValue="geoip:cn"
        fi

        if echo "${routingRule}" | grep -q "${ipRuleValue}"; then
            echoContent yellow " ---> ${ipRuleValue}已存在，跳过"
        else
            routingRule=$(echo "${routingRule}" | jq -r '.ip += ["'"${ipRuleValue}"'"]')
        fi
    done < <(echo "${ipList}" | tr ',' '\n')

    unInstallRouting "${tag}" "${type}"
    local routing=
    routing=$(jq -r ".routing.rules += [${routingRule}]" ${configPath}09_routing.json)
    echo "${routing}" | jq . >${configPath}09_routing.json
}

# 添加 sing-box IP 屏蔽路由规则
# 支持增量合并历史 ip_cidr
addSingBoxIPRouteRule() {
    local outboundTag=$1
    local ipList=$2
    local routingName=$3

    local historyIPs=
    if [[ -f "${singBoxConfigPath}${routingName}.json" ]]; then
        historyIPs=$(jq -r '.route.rules[0].ip_cidr[]?' "${singBoxConfigPath}${routingName}.json" | paste -sd ',')
    fi

    if [[ -n "${historyIPs}" ]]; then
        ipList="${ipList},${historyIPs}"
    fi

    local ipCIDR=[]
    ipCIDR=$(echo "${ipList}" | tr ',' '\n' | sed 's/^[[:space:]]*//;s/[[:space:]]*$//' | grep -v '^$' | sort -n | uniq | jq -R . | jq -s .)

    local actionLine="\"outbound\": \"${outboundTag}\""
    if [[ "${outboundTag}" == "reject" || "${outboundTag}" == *block* ]]; then
        actionLine="\"action\": \"reject\""
    fi
    cat <<EOF >"${singBoxConfigPath}${routingName}.json"
{
  "route": {
    "rules": [
      {
        "ip_cidr": ${ipCIDR},
        ${actionLine}
      }
    ]
  }
}
EOF
}

# 添加 sing-box GeoIP 远程规则
# 用于大陆 IP 自动屏蔽场景
addSingBoxGeoIPRouteRule() {
    local outboundTag=$1
    local geoipCode=$2
    local routingName=$3

    local actionLine="\"outbound\": \"${outboundTag}\""
    if [[ "${outboundTag}" == "reject" || "${outboundTag}" == *block* ]]; then
        actionLine="\"action\": \"reject\""
    fi
    cat <<EOF >"${singBoxConfigPath}${routingName}.json"
{
  "route": {
    "rules": [
      {
        "rule_set": [
          "geoip_${geoipCode}_${routingName}"
        ],
        ${actionLine}
      }
    ],
    "rule_set": [
      {
        "tag": "geoip_${geoipCode}_${routingName}",
        "type": "remote",
        "format": "binary",
        "url": "https://raw.githubusercontent.com/SagerNet/sing-geoip/rule-set/geoip-${geoipCode}.srs",
        "download_detour": "01_direct_outbound"
      }
    ]
  }
}
EOF
}
# 根据tag卸载Routing
unInstallRouting() {
    local tag=$1
    local type=$2
    local protocol=$3

    if [[ -f "${configPath}09_routing.json" ]]; then
        local routing=
        if [[ -n "${protocol}" ]]; then
            routing=$(jq -r "del(.routing.rules[] | select(.${type} == \"${tag}\" and (.protocol | index(\"${protocol}\"))))" ${configPath}09_routing.json)
            echo "${routing}" | jq . >${configPath}09_routing.json
        else
            routing=$(jq -r "del(.routing.rules[] | select(.${type} == \"${tag}\" and (.protocol == null )))" ${configPath}09_routing.json)
            echo "${routing}" | jq . >${configPath}09_routing.json
        fi
    fi
}

# 卸载嗅探
unInstallSniffing() {

    find ${configPath} -name "*inbounds.json*" | awk -F "[c][o][n][f][/]" '{print $2}' | while read -r inbound; do
        if grep -q "destOverride" <"${configPath}${inbound}"; then
            sniffing=$(jq -r 'del(.inbounds[0].sniffing)' "${configPath}${inbound}")
            echo "${sniffing}" | jq . >"${configPath}${inbound}"
        fi
    done

}

# 安装嗅探（精简版 Xray 仅保留 Reality，嗅探已在入站配置中内置）
installSniffing() {
    return 0
}

# 读取第三方warp配置
readConfigWarpReg() {
    if [[ ! -f "${V2RAY_AGENT_BASE}/warp/config" ]]; then
        ${V2RAY_AGENT_BASE}/warp/warp-reg >${V2RAY_AGENT_BASE}/warp/config
    fi

    secretKeyWarpReg=$(grep <"${V2RAY_AGENT_BASE}/warp/config" private_key | awk '{print $2}')

    addressWarpReg=$(grep <"${V2RAY_AGENT_BASE}/warp/config" v6 | awk '{print $2}')

    publicKeyWarpReg=$(grep <"${V2RAY_AGENT_BASE}/warp/config" public_key | awk '{print $2}')

    reservedWarpReg=$(grep <"${V2RAY_AGENT_BASE}/warp/config" reserved | awk -F "[:]" '{print $2}')

}
# 安装warp-reg工具
installWarpReg() {
    if [[ ! -f "${V2RAY_AGENT_BASE}/warp/warp-reg" ]]; then
        echo
        echoContent yellow "# 注意事项"
        echoContent yellow "# 依赖第三方程序，请熟知其中风险"
        echoContent yellow "# 项目地址：https://github.com/badafans/warp-reg \n"

        read -r -e -p "warp-reg未安装，是否安装 ？[y/n]:" installWarpRegStatus

        if [[ "${installWarpRegStatus}" == "y" ]]; then

            curl -sLo ${V2RAY_AGENT_BASE}/warp/warp-reg "https://github.com/badafans/warp-reg/releases/download/v1.0/${warpRegCoreCPUVendor}"
            if [[ ! -f "${V2RAY_AGENT_BASE}/warp/warp-reg" ]] || [[ ! -s "${V2RAY_AGENT_BASE}/warp/warp-reg" ]]; then
                echoContent red " ---> warp-reg下载失败，请检查网络后重试"
                rm -f ${V2RAY_AGENT_BASE}/warp/warp-reg
                exit 0
            fi
            # 基本文件完整性检查
            if file ${V2RAY_AGENT_BASE}/warp/warp-reg | grep -q "ELF"; then
                chmod 755 ${V2RAY_AGENT_BASE}/warp/warp-reg
                echoContent green " ---> warp-reg安装成功"
            else
                echoContent red " ---> warp-reg文件校验失败（非有效可执行文件），可能下载被篡改"
                rm -f ${V2RAY_AGENT_BASE}/warp/warp-reg
                exit 0
            fi

        else
            echoContent yellow " ---> 放弃安装"
            exit 0
        fi
    fi
}

# 展示warp分流域名
showWireGuardDomain() {
    local type=$1
    # xray
    if [[ "${coreInstallType}" == "1" ]]; then
        if [[ -f "${configPath}09_routing.json" ]]; then
            echoContent yellow "Xray-core"
            jq -r -c '.routing.rules[]|select (.outboundTag=="wireguard_out_'"${type}"'")|.domain' ${configPath}09_routing.json | jq -r
        elif [[ ! -f "${configPath}09_routing.json" && -f "${configPath}wireguard_out_${type}.json" ]]; then
            echoContent yellow "Xray-core"
            echoContent green " ---> 已设置warp ${type}全局分流"
        else
            echoContent yellow " ---> 未安装warp ${type}分流"
        fi
    fi

    # sing-box
    if [[ -n "${singBoxConfigPath}" ]]; then
        if [[ -f "${singBoxConfigPath}wireguard_endpoints_${type}_route.json" ]]; then
            echoContent yellow "sing-box"
            jq -r -c '.route.rules[]' "${singBoxConfigPath}wireguard_endpoints_${type}_route.json" | jq -r
        elif [[ ! -f "${singBoxConfigPath}wireguard_endpoints_${type}_route.json" && -f "${singBoxConfigPath}wireguard_endpoints_${type}.json" ]]; then
            echoContent yellow "sing-box"
            echoContent green " ---> 已设置warp ${type}全局分流"
        else
            echoContent yellow " ---> 未安装warp ${type}分流"
        fi
    fi

}

# 添加WireGuard分流
addWireGuardRoute() {
    local type=$1
    local tag=$2
    local domainList=$3
    # xray
    if [[ "${coreInstallType}" == "1" ]]; then

        addXrayRouting "wireguard_out_${type}" "${tag}" "${domainList}"
        addXrayOutbound "wireguard_out_${type}"
    fi
    # sing-box
    if [[ -n "${singBoxConfigPath}" ]]; then

        # rule
        addSingBoxRouteRule "wireguard_endpoints_${type}" "${domainList}" "wireguard_endpoints_${type}_route"
        # addSingBoxOutbound "wireguard_out_${type}" "wireguard_out"
        if [[ -n "${domainList}" ]]; then
            addSingBoxOutbound "01_direct_outbound"
        fi

        # outbound
        addSingBoxWireGuardEndpoints "${type}"
    fi
}

# 卸载wireGuard
unInstallWireGuard() {
    local type=$1
    if [[ "${coreInstallType}" == "1" ]]; then

        if [[ "${type}" == "IPv4" ]]; then
            if [[ ! -f "${configPath}wireguard_out_IPv6.json" ]]; then
                rm -rf ${V2RAY_AGENT_BASE}/warp/config >/dev/null 2>&1
            fi
        elif [[ "${type}" == "IPv6" ]]; then
            if [[ ! -f "${configPath}wireguard_out_IPv4.json" ]]; then
                rm -rf ${V2RAY_AGENT_BASE}/warp/config >/dev/null 2>&1
            fi
        fi
    fi

    if [[ -n "${singBoxConfigPath}" ]]; then
        if [[ ! -f "${singBoxConfigPath}wireguard_endpoints_IPv6_route.json" && ! -f "${singBoxConfigPath}wireguard_endpoints_IPv4_route.json" ]]; then
            rm -f "${singBoxConfigPath}wireguard_outbound.json" >/dev/null 2>&1
            rm -rf ${V2RAY_AGENT_BASE}/warp/config >/dev/null 2>&1
        fi
    fi
}
# 移除WireGuard分流
removeWireGuardRoute() {
    local type=$1
    if [[ "${coreInstallType}" == "1" ]]; then

        unInstallRouting wireguard_out_"${type}" outboundTag

        removeXrayOutbound "wireguard_out_${type}"
        if [[ ! -f "${configPath}IPv4_out.json" ]]; then
            addXrayOutbound IPv4_out
        fi
    fi

    # sing-box
    if [[ -n "${singBoxConfigPath}" ]]; then
        removeSingBoxRouteRule "wireguard_endpoints_${type}"
    fi

    unInstallWireGuard "${type}"
}
# warp分流-第三方IPv4
warpRoutingReg() {
    local type=$2
    echoContent skyBlue "\n进度  $1/${totalProgress} : WARP分流[第三方]"
    echoContent red "=============================================================="

    echoContent yellow "1.查看已分流域名"
    echoContent yellow "2.添加域名"
    echoContent yellow "3.设置WARP全局"
    echoContent yellow "4.卸载WARP分流"
    echoContent red "=============================================================="
    read -r -e -p "请选择:" warpStatus
    installWarpReg
    readConfigWarpReg
    local address=
    if [[ ${type} == "IPv4" ]]; then
        address="172.16.0.2/32"
    elif [[ ${type} == "IPv6" ]]; then
        address="${addressWarpReg}/128"
    else
        echoContent red " ---> IP获取失败，退出安装"
    fi

    if [[ "${warpStatus}" == "1" ]]; then
        showWireGuardDomain "${type}"
        exit 0
    elif [[ "${warpStatus}" == "2" ]]; then
        echoContent yellow "# 注意事项"
        echoContent yellow "# 支持sing-box、Xray-core"
        echoContent yellow "# 使用教程：https://www.v2ray-agent.com/archives/1683226921000 \n"

        read -r -e -p "请按照上面示例录入域名:" domainList
        addWireGuardRoute "${type}" outboundTag "${domainList}"
        echoContent green " ---> 添加完毕"

    elif [[ "${warpStatus}" == "3" ]]; then

        echoContent red "=============================================================="
        echoContent yellow "# 注意事项\n"
        echoContent yellow "1.会删除所有设置的分流规则"
        echoContent yellow "2.会删除除WARP[第三方]之外的所有出站规则\n"
        read -r -e -p "是否确认设置？[y/n]:" warpOutStatus

        if [[ "${warpOutStatus}" == "y" ]]; then
            readConfigWarpReg
            if [[ "${coreInstallType}" == "1" ]]; then
                addXrayOutbound "wireguard_out_${type}"
                if [[ "${type}" == "IPv4" ]]; then
                    removeXrayOutbound "wireguard_out_IPv6"
                elif [[ "${type}" == "IPv6" ]]; then
                    removeXrayOutbound "wireguard_out_IPv4"
                fi

                removeXrayOutbound IPv4_out
                removeXrayOutbound IPv6_out
                removeXrayOutbound z_direct_outbound
                removeXrayOutbound blackhole_out
                removeXrayOutbound socks5_outbound

                rm -f ${configPath}09_routing.json >/dev/null 2>&1
            fi

            if [[ -n "${singBoxConfigPath}" ]]; then

                removeSingBoxConfig IPv4_out
                removeSingBoxConfig IPv6_out
                removeSingBoxConfig 01_direct_outbound

                # 删除所有分流规则
                removeSingBoxConfig wireguard_endpoints_IPv4_route
                removeSingBoxConfig wireguard_endpoints_IPv6_route

                removeSingBoxConfig IPv6_route
                removeSingBoxConfig socks5_02_inbound_route

                addSingBoxWireGuardEndpoints "${type}"
                addWireGuardRoute "${type}" outboundTag ""
                if [[ "${type}" == "IPv4" ]]; then
                    removeSingBoxConfig wireguard_endpoints_IPv6
                else
                    removeSingBoxConfig wireguard_endpoints_IPv4
                fi

                # outbound
                # addSingBoxOutbound "wireguard_out_${type}" "wireguard_out"

            fi

            echoContent green " ---> WARP全局出站设置完毕"
        else
            echoContent green " ---> 放弃设置"
            exit 0
        fi

    elif [[ "${warpStatus}" == "4" ]]; then
        if [[ "${coreInstallType}" == "1" ]]; then
            unInstallRouting "wireguard_out_${type}" outboundTag

            removeXrayOutbound "wireguard_out_${type}"
            addXrayOutbound "z_direct_outbound"
        fi

        if [[ -n "${singBoxConfigPath}" ]]; then
            removeSingBoxConfig "wireguard_endpoints_${type}_route"

            removeSingBoxConfig "wireguard_endpoints_${type}"
            addSingBoxOutbound "01_direct_outbound"
        fi

        echoContent green " ---> 卸载WARP ${type}分流完毕"
    else

        echoContent red " ---> 选择错误"
        exit 0
    fi
    reloadCore
}

# 刷新本地IP，调整IPV4/IPV6配置输出
refreshIP() {
    echoContent skyBlue "\n功能 1/1 : 刷新本地IP，调整IPV4/IPV6配置输出"
    echoContent red "\n=============================================================="

    # 检测本地IP
    local v4=$(curl -s4m5 https://icanhazip.com 2>/dev/null)
    local v6=$(curl -s6m5 https://icanhazip.com 2>/dev/null)

    if [[ -z "${v4}" && -z "${v6}" ]]; then
        echoContent red " ---> 无法获取本地IP地址"
        return 1
    fi

    echoContent yellow "当前本地IP信息："
    if [[ -n "${v4}" ]]; then
        echoContent green " ---> IPv4: ${v4}"
    else
        echoContent yellow " ---> IPv4: 无"
    fi
    if [[ -n "${v6}" ]]; then
        echoContent green " ---> IPv6: ${v6}"
    else
        echoContent yellow " ---> IPv6: 无"
    fi

    echoContent red "\n=============================================================="
    if [[ -n "${v4}" && -n "${v6}" ]]; then
        echoContent yellow "1. IPV4优先出站"
        echoContent yellow "2. IPV6优先出站"
        echoContent yellow "3. 仅IPV4出站"
        echoContent yellow "4. 仅IPV6出站"
        echoContent red "=============================================================="
        read -r -e -p "请选择:" chooseIPType

        local domainStrategy=""
        case ${chooseIPType} in
        1)
            domainStrategy="prefer_ipv4"
            ;;
        2)
            domainStrategy="prefer_ipv6"
            ;;
        3)
            domainStrategy="ipv4_only"
            ;;
        4)
            domainStrategy="ipv6_only"
            ;;
        *)
            echoContent red " ---> 选择错误"
            return 1
            ;;
        esac
    elif [[ -n "${v4}" ]]; then
        echoContent yellow " ---> 当前仅检测到IPv4，自动设置为仅IPV4出站"
        domainStrategy="ipv4_only"
    else
        echoContent yellow " ---> 当前仅检测到IPv6，自动设置为仅IPV6出站"
        domainStrategy="ipv6_only"
    fi

    # 更新sing-box配置
    if [[ -n "${singBoxConfigPath}" ]]; then
        # 更新所有direct出站的domain_strategy
        for configFile in ${singBoxConfigPath}*.json; do
            if [[ -f "${configFile}" ]] && jq -e '.outbounds[0].type == "direct"' "${configFile}" >/dev/null 2>&1; then
                local currentStrategy=$(jq -r '.outbounds[0].domain_strategy // empty' "${configFile}" 2>/dev/null)
                jq --arg s "${domainStrategy}" '.outbounds[0].domain_strategy = $s' "${configFile}" > "${configFile}_tmp" && mv "${configFile}_tmp" "${configFile}"
                if [[ -n "${currentStrategy}" ]]; then
                    echoContent green " ---> 已更新 $(basename "${configFile}"): ${currentStrategy} -> ${domainStrategy}"
                else
                    echoContent green " ---> 已设置 $(basename "${configFile}"): ${domainStrategy}"
                fi
            fi
        done
    fi

    # 更新xray配置
    if [[ -n "${configPath}" ]]; then
        for configFile in ${configPath}*.json; do
            if [[ -f "${configFile}" ]] && jq -e '.outbounds[0].protocol == "freedom"' "${configFile}" >/dev/null 2>&1; then
                local currentStrategy=$(jq -r '.outbounds[0].settings.domainStrategy // empty' "${configFile}" 2>/dev/null)
                local xrayStrategy=""
                case ${domainStrategy} in
                "prefer_ipv4")
                    xrayStrategy="UseIPv4"
                    ;;
                "prefer_ipv6")
                    xrayStrategy="UseIPv6"
                    ;;
                "ipv4_only")
                    xrayStrategy="ForceIPv4"
                    ;;
                "ipv6_only")
                    xrayStrategy="ForceIPv6"
                    ;;
                esac
                jq --arg s "${xrayStrategy}" '.outbounds[0].settings.domainStrategy = $s' "${configFile}" > "${configFile}_tmp" && mv "${configFile}_tmp" "${configFile}"
                if [[ -n "${currentStrategy}" ]]; then
                    echoContent green " ---> 已更新 $(basename "${configFile}"): ${currentStrategy} -> ${xrayStrategy}"
                else
                    echoContent green " ---> 已设置 $(basename "${configFile}"): ${xrayStrategy}"
                fi
            fi
        done
    fi

    echoContent green "\n ---> IP配置更新完成"
    echoContent yellow " ---> 当前策略: ${domainStrategy}"
    echoContent yellow " ---> 需要重启服务才能生效"

    read -r -e -p "是否现在重启服务？[y/n]:" restartStatus
    if [[ "${restartStatus}" == "y" ]]; then
        reloadCore
        echoContent green " ---> 服务重启完成"
    fi
}

# 分流工具
routingToolsMenu() {
    echoContent skyBlue "\n功能 1/${totalProgress} : 分流工具"
    echoContent red "\n=============================================================="
    echoContent yellow "# 注意事项"
    echoContent yellow "# 用于服务端的流量分流，可用于解锁ChatGPT、流媒体等相关内容\n"

    echoContent yellow "1.WARP分流【第三方 IPv4】"
    echoContent yellow "2.WARP分流【第三方 IPv6】"
    echoContent yellow "3.IPv6分流"
    echoContent yellow "4.Socks5分流【替换任意门分流】"
    echoContent yellow "5.DNS分流"
    #    echoContent yellow "6.VMess+WS+TLS分流"
    echoContent yellow "7.SNI反向代理分流"

    read -r -e -p "请选择:" selectType

    case ${selectType} in
    1)
        warpRoutingReg 1 IPv4
        ;;
    2)
        warpRoutingReg 1 IPv6
        ;;
    3)
        ipv6Routing 1
        ;;
    4)
        socks5Routing
        ;;
    5)
        dnsRouting 1
        ;;
        #    6)
        #        if [[ -n "${singBoxConfigPath}" ]]; then
        #            echoContent red "\n ---> 此功能不支持Hysteria2、Tuic"
        #        fi
        #        vmessWSRouting 1
        #        ;;
    7)
        if [[ -n "${singBoxConfigPath}" ]]; then
            echoContent red "\n ---> 此功能不支持Hysteria2、Tuic"
        fi
        sniRouting 1
        ;;
    esac

}

# VMess+WS+TLS 分流
vmessWSRouting() {
    echoContent skyBlue "\n功能 1/${totalProgress} : VMess+WS+TLS 分流"
    echoContent red "\n=============================================================="
    echoContent yellow "# 注意事项"
    echoContent yellow "# 使用教程：https://www.v2ray-agent.com/archives/1683226921000 \n"

    echoContent yellow "1.添加出站"
    echoContent yellow "2.卸载"
    read -r -e -p "请选择:" selectType

    case ${selectType} in
    1)
        setVMessWSRoutingOutbounds
        ;;
    2)
        removeVMessWSRouting
        ;;
    esac
}
# Socks5分流
socks5Routing() {
    if [[ -z "${coreInstallType}" ]]; then
        echoContent red " ---> 未安装任意协议，请使用 1.安装 或者 2.任意组合安装 进行安装后使用"
        exit 0
    fi
    echoContent skyBlue "\n功能 1/${totalProgress} : Socks5分流"
    echoContent red "\n=============================================================="
    echoContent red "# 注意事项"
    echoContent yellow "# 流量明文访问"

    echoContent yellow "# 仅限正常网络环境下设备间流量转发，禁止用于代理访问。"
    echoContent yellow "# 使用教程：https://www.v2ray-agent.com/archives/1683226921000#heading-5 \n"

    echoContent yellow "1.Socks5出站"
    echoContent yellow "2.Socks5入站"
    echoContent yellow "3.卸载"
    read -r -e -p "请选择:" selectType

    case ${selectType} in
    1)
        socks5OutboundRoutingMenu
        ;;
    2)
        socks5InboundRoutingMenu
        ;;
    3)
        removeSocks5Routing
        ;;
    esac
}
# Socks5入站菜单
socks5InboundRoutingMenu() {
    readInstallType
    echoContent skyBlue "\n功能 1/1 : Socks5入站"
    echoContent red "\n=============================================================="

    echoContent yellow "1.安装Socks5入站"
    echoContent yellow "2.查看分流规则"
    echoContent yellow "3.添加分流规则"
    echoContent yellow "4.查看入站配置"
    read -r -e -p "请选择:" selectType
    case ${selectType} in
    1)
        totalProgress=1
        installSingBox 1
        installSingBoxService 1
        setSocks5Inbound
        setSocks5InboundRouting
        reloadCore
        socks5InboundRoutingMenu
        ;;
    2)
        showSingBoxRoutingRules socks5_02_inbound_route
        socks5InboundRoutingMenu
        ;;
    3)
        setSocks5InboundRouting addRules
        reloadCore
        socks5InboundRoutingMenu
        ;;
    4)
        if [[ -f "${singBoxConfigPath}20_socks5_inbounds.json" ]]; then
            echoContent yellow "\n ---> 下列内容需要配置到其他机器的出站，请不要进行代理行为\n"
            echoContent green " 端口：$(jq .inbounds[0].listen_port ${singBoxConfigPath}20_socks5_inbounds.json)"
            echoContent green " 用户名称：$(jq -r .inbounds[0].users[0].username ${singBoxConfigPath}20_socks5_inbounds.json)"
            echoContent green " 用户密码：$(jq -r .inbounds[0].users[0].password ${singBoxConfigPath}20_socks5_inbounds.json)"
        else
            echoContent red " ---> 未安装相应功能"
            socks5InboundRoutingMenu
        fi
        ;;
    esac

}

# Socks5出站菜单
socks5OutboundRoutingMenu() {
    echoContent skyBlue "\n功能 1/1 : Socks5出站"
    echoContent red "\n=============================================================="

    echoContent yellow "1.安装Socks5出站"
    echoContent yellow "2.设置Socks5全局转发"
    echoContent yellow "3.查看分流规则"
    echoContent yellow "4.添加分流规则"
    read -r -e -p "请选择:" selectType
    case ${selectType} in
    1)
        setSocks5Outbound
        setSocks5OutboundRouting
        reloadCore
        socks5OutboundRoutingMenu
        ;;
    2)
        setSocks5Outbound
        setSocks5OutboundRoutingAll
        reloadCore
        socks5OutboundRoutingMenu
        ;;
    3)
        showSingBoxRoutingRules socks5_01_outbound_route
        showXrayRoutingRules socks5_outbound
        socks5OutboundRoutingMenu
        ;;
    4)
        setSocks5OutboundRouting addRules
        reloadCore
        socks5OutboundRoutingMenu
        ;;
    esac

}

# socks5全局
setSocks5OutboundRoutingAll() {

    echoContent red "=============================================================="
    echoContent yellow "# 注意事项\n"
    echoContent yellow "1.会删除所有已经设置的分流规则，包括其他分流（warp、IPv6等）"
    echoContent yellow "2.会删除Socks5之外的所有出站规则\n"
    read -r -e -p "是否确认设置？[y/n]:" socksOutStatus

    if [[ "${socksOutStatus}" == "y" ]]; then
        if [[ "${coreInstallType}" == "1" ]]; then
            removeXrayOutbound IPv4_out
            removeXrayOutbound IPv6_out
            removeXrayOutbound z_direct_outbound
            removeXrayOutbound blackhole_out
            removeXrayOutbound wireguard_out_IPv4
            removeXrayOutbound wireguard_out_IPv6

            rm -f ${configPath}09_routing.json >/dev/null 2>&1
        fi
        if [[ -n "${singBoxConfigPath}" ]]; then

            removeSingBoxConfig IPv4_out
            removeSingBoxConfig IPv6_out

            removeSingBoxConfig wireguard_endpoints_IPv4_route
            removeSingBoxConfig wireguard_endpoints_IPv6_route
            removeSingBoxConfig wireguard_endpoints_IPv4
            removeSingBoxConfig wireguard_endpoints_IPv6

            removeSingBoxConfig socks5_01_outbound_route
            removeSingBoxConfig 01_direct_outbound
        fi

        echoContent green " ---> Socks5全局出站设置完毕"
    fi
}
# socks5 分流规则
showSingBoxRoutingRules() {
    if [[ -n "${singBoxConfigPath}" ]]; then
        if [[ -f "${singBoxConfigPath}$1.json" ]]; then
            jq .route.rules "${singBoxConfigPath}$1.json"
        elif [[ "$1" == "socks5_01_outbound_route" && -f "${singBoxConfigPath}socks5_outbound.json" ]]; then
            echoContent yellow "已安装 sing-box socks5全局出站分流"
            echoContent yellow "\n出站分流配置："
            echoContent skyBlue "$(jq .outbounds[0] ${singBoxConfigPath}socks5_outbound.json)"
        elif [[ "$1" == "socks5_02_inbound_route" && -f "${singBoxConfigPath}20_socks5_inbounds.json" ]]; then
            echoContent yellow "已安装 sing-box socks5全局入站分流"
            echoContent yellow "\n出站分流配置："
            echoContent skyBlue "$(jq .outbounds[0] ${singBoxConfigPath}socks5_outbound.json)"
        fi
    fi
}

# xray内核分流规则
showXrayRoutingRules() {
    if [[ "${coreInstallType}" == "1" ]]; then
        if [[ -f "${configPath}09_routing.json" ]]; then
            jq ".routing.rules[]|select(.outboundTag==\"$1\")" "${configPath}09_routing.json"

            echoContent yellow "\n已安装 xray-core socks5全局出站分流"
            echoContent yellow "\n出站分流配置："
            echoContent skyBlue "$(jq .outbounds[0].settings.servers[0] ${configPath}socks5_outbound.json)"

        elif [[ "$1" == "socks5_outbound" && -f "${configPath}socks5_outbound.json" ]]; then
            echoContent yellow "\n已安装 xray-core socks5全局出站分流"
            echoContent yellow "\n出站分流配置："
            echoContent skyBlue "$(jq .outbounds[0].settings.servers[0] ${configPath}socks5_outbound.json)"
        fi
    fi
}

# 卸载Socks5分流
removeSocks5Routing() {
    echoContent skyBlue "\n功能 1/1 : 卸载Socks5分流"
    echoContent red "\n=============================================================="

    echoContent yellow "1.卸载Socks5出站"
    echoContent yellow "2.卸载Socks5入站"
    echoContent yellow "3.卸载全部"
    read -r -e -p "请选择:" unInstallSocks5RoutingStatus
    if [[ "${unInstallSocks5RoutingStatus}" == "1" ]]; then
        if [[ "${coreInstallType}" == "1" ]]; then
            removeXrayOutbound socks5_outbound
            unInstallRouting socks5_outbound outboundTag

            addXrayOutbound z_direct_outbound
        fi

        if [[ -n "${singBoxConfigPath}" ]]; then
            removeSingBoxConfig socks5_outbound
            removeSingBoxConfig socks5_01_outbound_route
            addSingBoxOutbound 01_direct_outbound
        fi

    elif [[ "${unInstallSocks5RoutingStatus}" == "2" ]]; then

        removeSingBoxConfig 20_socks5_inbounds
        removeSingBoxConfig socks5_02_inbound_route
        removeSingBoxConfig sniff_socks5_inbound
        removeSingBoxConfig "strategy_ipv4_only_socks5_inbound"
        removeSingBoxConfig "strategy_ipv6_only_socks5_inbound"

        handleSingBox stop
    elif [[ "${unInstallSocks5RoutingStatus}" == "3" ]]; then
        if [[ "${coreInstallType}" == "1" ]]; then
            removeXrayOutbound socks5_outbound
            unInstallRouting socks5_outbound outboundTag
            addXrayOutbound z_direct_outbound
        fi

        if [[ -n "${singBoxConfigPath}" ]]; then
            removeSingBoxConfig socks5_outbound
            removeSingBoxConfig socks5_01_outbound_route
            removeSingBoxConfig 20_socks5_inbounds
            removeSingBoxConfig socks5_02_inbound_route
            removeSingBoxConfig sniff_socks5_inbound
            removeSingBoxConfig "strategy_ipv4_only_socks5_inbound"
            removeSingBoxConfig "strategy_ipv6_only_socks5_inbound"

            addSingBoxOutbound 01_direct_outbound
        fi

        handleSingBox stop
    else
        echoContent red " ---> 选择错误"
        exit 0
    fi
    echoContent green " ---> 卸载完毕"
    reloadCore
}
# Socks5入站
setSocks5Inbound() {

    echoContent yellow "\n==================== 配置 Socks5 入站(解锁机、落地机) =====================\n"
    echoContent skyBlue "\n开始配置Socks5协议入站端口"
    echo
    mapfile -t result < <(initSingBoxPort "${singBoxSocks5Port}")
    echoContent green "\n ---> 入站Socks5端口：${result[-1]}"
    echoContent green "\n ---> 此端口需要配置到其他机器出站，请不要进行代理行为"

    echoContent yellow "\n请输入自定义UUID[需合法]，[回车]随机UUID"
    read -r -e -p 'UUID:' socks5RoutingUUID
    if [[ -z "${socks5RoutingUUID}" ]]; then
        if [[ "${coreInstallType}" == "1" ]]; then
            socks5RoutingUUID=$(${V2RAY_AGENT_BASE}/xray/xray uuid)
        elif [[ -n "${singBoxConfigPath}" ]]; then
            socks5RoutingUUID=$(${V2RAY_AGENT_BASE}/sing-box/sing-box generate uuid)
        fi
    fi
    echo
    echoContent green "用户名称：${socks5RoutingUUID}"
    socks5RoutingPassword=$(generateRandomPassword)
    echoContent green "用户密码：${socks5RoutingPassword}"

    echoContent yellow "\n请选择分流域名DNS解析类型"
    echoContent yellow "# 注意事项：需要保证vps支持相应的DNS解析"
    echoContent yellow "1.IPv4[回车默认]"
    echoContent yellow "2.IPv6"

    read -r -e -p 'IP类型:' socks5InboundDomainStrategyStatus
    local domainStrategy=
    if [[ -z "${socks5InboundDomainStrategyStatus}" || "${socks5InboundDomainStrategyStatus}" == "1" ]]; then
        domainStrategy="ipv4_only"
    elif [[ "${socks5InboundDomainStrategyStatus}" == "2" ]]; then
        domainStrategy="ipv6_only"
    else
        echoContent red " ---> 选择类型错误"
        exit 0
    fi
    cat <<EOF >${V2RAY_AGENT_BASE}/sing-box/conf/config/20_socks5_inbounds.json
{
    "inbounds":[
        {
          "type": "socks",
          "listen":"::",
          "listen_port":${result[-1]},
          "tag":"socks5_inbound",
          "users":[
            {
                  "username": "${socks5RoutingUUID}",
                  "password": "${socks5RoutingPassword}"
            }
          ]
        }
    ]
}
EOF
    setStrategyRouting socks5_inbound "${domainStrategy}"
}

# 初始化sing-box rule配置
initSingBoxRules() {
    local domainRules=[]
    local ruleSet=[]
    while read -r line; do
        local normalizedLine=
        normalizedLine=$(echo "${line}" | tr '[:upper:]' '[:lower:]' | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')
        if isDomainFormat "${normalizedLine}"; then
            local escapedDomain=
            escapedDomain=${normalizedLine//./\\.}
            domainRules=$(echo "${domainRules}" | jq -r --arg reg ".*${escapedDomain}.*" '. += [$reg]')
        else
            local matchedRuleName
            matchedRuleName=$(getDLCGeositeName "${normalizedLine}" "${V2RAY_AGENT_BASE}/sing-box")

            if [[ -n "${matchedRuleName}" ]]; then
                ruleSet=$(echo "${ruleSet}" | jq -r ". += [{\"tag\":\"${matchedRuleName}_$2\",\"type\":\"remote\",\"format\":\"binary\",\"url\":\"https://raw.githubusercontent.com/SagerNet/sing-geosite/rule-set/geosite-${matchedRuleName}.srs\",\"download_detour\":\"01_direct_outbound\"}]")
            else
                domainRules=$(echo "${domainRules}" | jq -r --arg reg "^([a-zA-Z0-9_-]+\\.)*${normalizedLine//./\\.}" '. += [$reg]')
            fi
        fi
    done < <(echo "$1" | tr ',' '\n' | grep -v '^$' | sort -n | uniq | paste -sd ',' | tr ',' '\n')
    echo "{ \"domainRules\":${domainRules},\"ruleSet\":${ruleSet}}"
}

# socks5 inbound routing规则
setSocks5InboundRouting() {

    singBoxConfigPath=${V2RAY_AGENT_BASE}/sing-box/conf/config/

    if [[ "$1" == "addRules" && ! -f "${singBoxConfigPath}socks5_02_inbound_route.json" && ! -f "${configPath}09_routing.json" ]]; then
        echoContent red " ---> 请安装入站分流后再添加分流规则"
        echoContent red " ---> 如已选择允许所有网站，请重新安装分流后设置规则"
        exit 0
    fi
    local socks5InboundRoutingIPs=
    if [[ "$1" == "addRules" ]]; then
        socks5InboundRoutingIPs=$(jq .route.rules[0].source_ip_cidr "${singBoxConfigPath}socks5_02_inbound_route.json")
    else
        echoContent red "=============================================================="
        echoContent skyBlue "请输入允许访问的IP地址，多个IP英文逗号隔开。例如:1.1.1.1,2.2.2.2\n"
        read -r -e -p "IP:" socks5InboundRoutingIPs

        if [[ -z "${socks5InboundRoutingIPs}" ]]; then
            echoContent red " ---> IP不可为空"
            exit 0
        fi
        socks5InboundRoutingIPs=$(echo "\"${socks5InboundRoutingIPs}"\" | jq -c '.|split(",")')
    fi

    echoContent red "=============================================================="
    echoContent skyBlue "请输入要分流的域名\n"
    echoContent yellow "支持Xray-core geosite匹配，支持sing-box1.8+ rule_set匹配\n"
    echoContent yellow "非增量添加，会替换原有规则\n"
    echoContent yellow "当输入的规则匹配到geosite或者rule_set后会使用相应的规则\n"
    echoContent yellow "如无法匹配则，则使用domain精确匹配\n"

    read -r -e -p "是否允许所有网站？请选择[y/n]:" socks5InboundRoutingDomainStatus
    if [[ "${socks5InboundRoutingDomainStatus}" == "y" ]]; then
        addSingBoxRouteRule "01_direct_outbound" "" "socks5_02_inbound_route"
        local route=
        route=$(jq ".route.rules[0].inbound = [\"socks5_inbound\"]" "${singBoxConfigPath}socks5_02_inbound_route.json")
        route=$(echo "${route}" | jq ".route.rules[0].source_ip_cidr=${socks5InboundRoutingIPs}")
        echo "${route}" | jq . >"${singBoxConfigPath}socks5_02_inbound_route.json"

        addSingBoxOutbound block
        addSingBoxOutbound "01_direct_outbound"
    else
        echoContent yellow "录入示例:netflix,openai,v2ray-agent.com\n"
        read -r -e -p "域名:" socks5InboundRoutingDomain
        if [[ -z "${socks5InboundRoutingDomain}" ]]; then
            echoContent red " ---> 域名不可为空"
            exit 0
        fi
        addSingBoxRouteRule "01_direct_outbound" "${socks5InboundRoutingDomain}" "socks5_02_inbound_route"
        local route=
        route=$(jq ".route.rules[0].inbound = [\"socks5_inbound\"]" "${singBoxConfigPath}socks5_02_inbound_route.json")
        route=$(echo "${route}" | jq ".route.rules[0].source_ip_cidr=${socks5InboundRoutingIPs}")
        echo "${route}" | jq . >"${singBoxConfigPath}socks5_02_inbound_route.json"

        addSingBoxOutbound block
        addSingBoxOutbound "01_direct_outbound"
    fi

}

# 设置sniff routing规则
setSniffRouting() {
    cat <<EOF >"${V2RAY_AGENT_BASE}/sing-box/conf/config/sniff.json"
{
    "route":{
        "rules":[
          {
            "action": "sniff",
            "timeout": "1s"
          }
        ]
    }
}
EOF
}

# 设置sniff routing规则
setStrategyRouting() {
    local tag=$1
    local strategy=$2
    cat <<EOF >"${V2RAY_AGENT_BASE}/sing-box/conf/config/strategy_${strategy}_${tag}.json"
{
    "route":{
        "rules":[
          {
            "inbound": "${tag}",
            "action": "resolve",
            "strategy": "${strategy}"
          }
        ]
    }
}
EOF
}
# socks5 出站
setSocks5Outbound() {

    echoContent yellow "\n==================== 配置 Socks5 出站（转发机、代理机） =====================\n"
    echo
    read -r -e -p "请输入落地机IP地址:" socks5RoutingOutboundIP
    if [[ -z "${socks5RoutingOutboundIP}" ]]; then
        echoContent red " ---> IP不可为空"
        exit 0
    fi
    echo
    read -r -e -p "请输入落地机端口:" socks5RoutingOutboundPort
    if [[ -z "${socks5RoutingOutboundPort}" ]] || ! echo "${socks5RoutingOutboundPort}" | grep -qE '^[0-9]+$' || [[ "${socks5RoutingOutboundPort}" -lt 1 || "${socks5RoutingOutboundPort}" -gt 65535 ]]; then
        echoContent red " ---> 端口格式错误，请输入1-65535之间的数字"
        exit 0
    fi
    echo
    read -r -e -p "请输入用户名:" socks5RoutingOutboundUserName
    if [[ -z "${socks5RoutingOutboundUserName}" ]]; then
        echoContent red " ---> 用户名不可为空"
        exit 0
    fi
    echo
    read -r -e -p "请输入用户密码:" socks5RoutingOutboundPassword
    if [[ -z "${socks5RoutingOutboundPassword}" ]]; then
        echoContent red " ---> 用户密码不可为空"
        exit 0
    fi
    echo
    if [[ -n "${singBoxConfigPath}" ]]; then
        cat <<EOF >"${singBoxConfigPath}socks5_outbound.json"
{
    "outbounds":[
        {
          "type": "socks",
          "tag":"socks5_outbound",
          "server": "${socks5RoutingOutboundIP}",
          "server_port": ${socks5RoutingOutboundPort},
          "version": "5",
          "username":"${socks5RoutingOutboundUserName}",
          "password":"${socks5RoutingOutboundPassword}"
        }
    ]
}
EOF
    fi
    if [[ "${coreInstallType}" == "1" ]]; then
        addXrayOutbound socks5_outbound
    fi
}

# socks5 outbound routing规则
setSocks5OutboundRouting() {

    if [[ "$1" == "addRules" && ! -f "${singBoxConfigPath}socks5_01_outbound_route.json" && ! -f "${configPath}09_routing.json" ]]; then
        echoContent red " ---> 请安装出站分流后再添加分流规则"
        exit 0
    fi

    echoContent red "=============================================================="
    echoContent skyBlue "请输入要分流的域名\n"
    echoContent yellow "支持Xray-core geosite匹配，支持sing-box1.8+ rule_set匹配\n"
    echoContent yellow "非增量添加，会替换原有规则\n"
    echoContent yellow "当输入的规则匹配到geosite或者rule_set后会使用相应的规则\n"
    echoContent yellow "如无法匹配则，则使用domain精确匹配\n"
    echoContent yellow "录入示例:netflix,openai,v2ray-agent.com\n"
    read -r -e -p "域名:" socks5RoutingOutboundDomain
    if [[ -z "${socks5RoutingOutboundDomain}" ]]; then
        echoContent red " ---> IP不可为空"
        exit 0
    fi
    addSingBoxRouteRule "socks5_outbound" "${socks5RoutingOutboundDomain}" "socks5_01_outbound_route"
    addSingBoxOutbound "01_direct_outbound"

    if [[ "${coreInstallType}" == "1" ]]; then

        unInstallRouting "socks5_outbound" "outboundTag"
        local domainRules=[]
        while read -r line; do
            if echo "${domainRules}" | grep -q "${line}"; then
                echoContent yellow " ---> ${line}已存在，跳过"
            else
                local matchedRuleValue
                matchedRuleValue=$(getDLCMatchedRuleValue "${line}" "${V2RAY_AGENT_BASE}/xray")
                domainRules=$(echo "${domainRules}" | jq -r --arg rule "${matchedRuleValue}" '. += [$rule]')
            fi
        done < <(echo "${socks5RoutingOutboundDomain}" | tr ',' '\n')
        if [[ ! -f "${configPath}09_routing.json" ]]; then
            cat <<EOF >${configPath}09_routing.json
{
    "routing":{
        "rules": []
  }
}
EOF
        fi
        routing=$(jq -r ".routing.rules += [{\"type\": \"field\",\"domain\": ${domainRules},\"outboundTag\": \"socks5_outbound\"}]" ${configPath}09_routing.json)
        echo "${routing}" | jq . >${configPath}09_routing.json
    fi
}

# 设置VMess+WS+TLS【仅出站】
setVMessWSRoutingOutbounds() {
    read -r -e -p "请输入VMess+WS+TLS的地址:" setVMessWSTLSAddress
    echoContent red "=============================================================="
    echoContent yellow "录入示例:netflix,openai\n"
    read -r -e -p "请按照上面示例录入域名:" domainList

    if [[ -z ${domainList} ]]; then
        echoContent red " ---> 域名不可为空"
        setVMessWSRoutingOutbounds
    fi

    if [[ -n "${setVMessWSTLSAddress}" ]]; then
        removeXrayOutbound VMess-out

        echo
        read -r -e -p "请输入VMess+WS+TLS的端口:" setVMessWSTLSPort
        echo
        if [[ -z "${setVMessWSTLSPort}" ]]; then
            echoContent red " ---> 端口不可为空"
        elif ! echo "${setVMessWSTLSPort}" | grep -qE '^[0-9]+$' || [[ "${setVMessWSTLSPort}" -lt 1 || "${setVMessWSTLSPort}" -gt 65535 ]]; then
            echoContent red " ---> 端口格式错误，请输入1-65535之间的数字"
        fi

        read -r -e -p "请输入VMess+WS+TLS的UUID:" setVMessWSTLSUUID
        echo
        if [[ -z "${setVMessWSTLSUUID}" ]]; then
            echoContent red " ---> UUID不可为空"
        fi

        read -r -e -p "请输入VMess+WS+TLS的Path路径:" setVMessWSTLSPath
        echo
        if [[ -z "${setVMessWSTLSPath}" ]]; then
            echoContent red " ---> 路径不可为空"
        elif ! echo "${setVMessWSTLSPath}" | grep -q "/"; then
            setVMessWSTLSPath="/${setVMessWSTLSPath}"
        fi
        addXrayOutbound "VMess-out"
        addXrayRouting VMess-out outboundTag "${domainList}"
        reloadCore
        echoContent green " ---> 添加分流成功"
        exit 0
    fi
    echoContent red " ---> 地址不可为空"
    setVMessWSRoutingOutbounds
}

# 移除VMess+WS+TLS分流
removeVMessWSRouting() {

    removeXrayOutbound VMess-out
    unInstallRouting VMess-out outboundTag

    reloadCore
    echoContent green " ---> 卸载成功"
}

# 重启核心
reloadCore() {
    readInstallType

    if [[ "${coreInstallType}" == "1" ]]; then
        handleXray stop
        handleXray start
    fi
    if [[ "${currentInstallProtocolType}" == *,20,* ]] || [[ "${coreInstallType}" == "2" || -n "${singBoxConfigPath}" ]]; then
        handleSingBox stop
        handleSingBox start
    fi
}

# dns分流
dnsRouting() {

    if [[ -z "${configPath}" ]]; then
        echoContent red " ---> 未安装，请使用脚本安装"
        menu
        exit 0
    fi
    echoContent skyBlue "\n功能 1/${totalProgress} : DNS分流"
    echoContent red "\n=============================================================="
    echoContent yellow "# 注意事项"
    echoContent yellow "# 使用教程：https://www.v2ray-agent.com/archives/1683226921000 \n"

    echoContent yellow "1.添加"
    echoContent yellow "2.卸载"
    read -r -e -p "请选择:" selectType

    case ${selectType} in
    1)
        setUnlockDNS
        ;;
    2)
        removeUnlockDNS
        ;;
    esac
}

# SNI反向代理分流
sniRouting() {

    if [[ -z "${configPath}" ]]; then
        echoContent red " ---> 未安装，请使用脚本安装"
        menu
        exit 0
    fi
    echoContent skyBlue "\n功能 1/${totalProgress} : SNI反向代理分流"
    echoContent red "\n=============================================================="
    echoContent yellow "# 注意事项"
    echoContent yellow "# 使用教程：https://www.v2ray-agent.com/archives/1683226921000 \n"
    echoContent yellow "# sing-box不支持规则集，仅支持指定域名。\n"

    echoContent yellow "1.添加"
    echoContent yellow "2.卸载"
    read -r -e -p "请选择:" selectType

    case ${selectType} in
    1)
        setUnlockSNI
        ;;
    2)
        removeUnlockSNI
        ;;
    esac
}
# 设置SNI分流
setUnlockSNI() {
    read -r -e -p "请输入分流的SNI IP:" setSNIP
    if [[ -n ${setSNIP} ]]; then
        # 验证IP格式（支持IPv4和IPv6）
        if ! echo "${setSNIP}" | grep -qE '^([0-9]{1,3}\.){3}[0-9]{1,3}$' && ! echo "${setSNIP}" | grep -qE '^[0-9a-fA-F:]+$'; then
            echoContent red " ---> IP格式错误，请输入有效的IPv4或IPv6地址"
            exit 0
        fi
        echoContent red "=============================================================="

        if [[ "${coreInstallType}" == 1 ]]; then
            echoContent yellow "录入示例:netflix,disney,hulu"
            read -r -e -p "请按照上面示例录入域名:" xrayDomainList
            local hosts={}
            while read -r domain; do
                local matchedRuleValue
                matchedRuleValue=$(getDLCMatchedRuleValue "${domain}" "${V2RAY_AGENT_BASE}/xray")
                hosts=$(echo "${hosts}" | jq -r --arg key "${matchedRuleValue}" --arg value "${setSNIP}" '. + {($key):$value}')
            done < <(echo "${xrayDomainList}" | tr ',' '\n')
            cat <<EOF >${configPath}11_dns.json
{
    "dns": {
        "hosts":${hosts},
        "servers": [
            "8.8.8.8",
            "1.1.1.1"
        ]
    }
}
EOF
        fi
        if [[ -n "${singBoxConfigPath}" ]]; then
            echoContent yellow "录入示例:www.netflix.com,www.google.com"
            read -r -e -p "请按照上面示例录入域名:" singboxDomainList
            addSingBoxDNSConfig "${setSNIP}" "${singboxDomainList}" "predefined"
        fi
        echoContent yellow " ---> SNI反向代理分流成功"
        reloadCore
    else
        echoContent red " ---> SNI IP不可为空"
    fi
    exit 0
}

# 添加xray dns 配置
addXrayDNSConfig() {
    local ip=$1
    local domainList=$2
    local domains=[]
    while read -r line; do
        local matchedRuleValue
        matchedRuleValue=$(getDLCMatchedRuleValue "${line}" "${V2RAY_AGENT_BASE}/xray")
        domains=$(echo "${domains}" | jq -r --arg rule "${matchedRuleValue}" '. += [$rule]')
    done < <(echo "${domainList}" | tr ',' '\n')

    if [[ "${coreInstallType}" == "1" ]]; then

        cat <<EOF >${configPath}11_dns.json
{
    "dns": {
        "servers": [
            {
                "address": "${ip}",
                "port": 53,
                "domains": ${domains}
            },
        "localhost"
        ]
    }
}
EOF
    fi
}

# 添加sing-box dns配置
addSingBoxDNSConfig() {
    local ip=$1
    local domainList=$2
    local actionType=$3

    local rules=
    rules=$(initSingBoxRules "${domainList}" "dns")
    # domain精确匹配规则
    local domainRules=
    domainRules=$(echo "${rules}" | jq .domainRules)

    # ruleSet规则集
    local ruleSet=
    ruleSet=$(echo "${rules}" | jq .ruleSet)

    # ruleSet规则tag
    local ruleSetTag=[]
    if [[ "$(echo "${ruleSet}" | jq '.|length')" != "0" ]]; then
        ruleSetTag=$(echo "${ruleSet}" | jq '.|map(.tag)')
    fi
    if [[ -n "${singBoxConfigPath}" ]]; then
        if [[ "${actionType}" == "predefined" ]]; then
            local predefined={}
            while read -r line; do
                predefined=$(echo "${predefined}" | jq ".\"${line}\"=\"${ip}\"")
            done < <(echo "${domainList}" | tr ',' '\n' | grep -v '^$' | sort -n | uniq | paste -sd ',' | tr ',' '\n')

            cat <<EOF >"${singBoxConfigPath}dns.json"
{
  "dns": {
    "servers": [
        {
            "tag": "local",
            "type": "local"
        },
        {
            "tag": "hosts",
            "type": "hosts",
            "predefined": ${predefined}
        }
    ],
    "rules": [
        {
            "domain_regex":${domainRules},
            "server":"hosts"
        }
    ]
  }
}
EOF
        else
            cat <<EOF >"${singBoxConfigPath}dns.json"
{
  "dns": {
    "servers": [
      {
        "tag": "local",
        "type": "local"
      },
      {
        "tag": "dnsRouting",
        "type": "udp",
        "server": "${ip}"
      }
    ],
    "rules": [
      {
        "rule_set": ${ruleSetTag},
        "domain_regex": ${domainRules},
        "server":"dnsRouting"
      }
    ]
  },
  "route":{
    "rule_set":${ruleSet}
  }
}
EOF
        fi
    fi
}
# 设置dns
setUnlockDNS() {
    read -r -e -p "请输入分流的DNS:" setDNS
    if [[ -n ${setDNS} ]]; then
        echoContent red "=============================================================="
        echoContent yellow "录入示例:netflix,disney,hulu"
        read -r -e -p "请按照上面示例录入域名:" domainList

        if [[ "${coreInstallType}" == "1" ]]; then
            addXrayDNSConfig "${setDNS}" "${domainList}"
        fi

        if [[ -n "${singBoxConfigPath}" ]]; then
            addSingBoxOutbound 01_direct_outbound
            addSingBoxDNSConfig "${setDNS}" "${domainList}"
        fi

        reloadCore

        echoContent yellow "\n ---> 如还无法观看可以尝试以下两种方案"
        echoContent yellow " 1.重启vps"
        echoContent yellow " 2.卸载dns解锁后，修改本地的[/etc/resolv.conf]DNS设置并重启vps\n"
    else
        echoContent red " ---> dns不可为空"
    fi
    exit 0
}

# 移除 DNS分流
removeUnlockDNS() {
    if [[ "${coreInstallType}" == "1" && -f "${configPath}11_dns.json" ]]; then
        cat <<EOF >${configPath}11_dns.json
{
	"dns": {
		"servers": [
			"localhost"
		]
	}
}
EOF
    fi

    if [[ "${coreInstallType}" == "2" && -f "${singBoxConfigPath}dns.json" ]]; then
        cat <<EOF >${singBoxConfigPath}dns.json
{
    "dns": {
        "servers":[
            {
                "tag": "local",
                "type": "local"
            }
        ]
    }
}
EOF
    fi

    reloadCore

    echoContent green " ---> 卸载成功"

    exit 0
}

# 移除SNI分流
removeUnlockSNI() {
    if [[ "${coreInstallType}" == 1 ]]; then
        cat <<EOF >${configPath}11_dns.json
{
    "dns": {
        "servers": [
            "localhost"
        ]
    }
}
EOF
    fi

    if [[ "${coreInstallType}" == "2" && -f "${singBoxConfigPath}dns.json" ]]; then
        cat <<EOF >${singBoxConfigPath}dns.json
{
    "dns": {
        "servers":[
            {
                "tag": "local",
                "type": "local"
            }
        ]
    }
}
EOF
    fi

    reloadCore
    echoContent green " ---> 卸载成功"

    exit 0
}

# 规范化并校验多选协议列表（仅保留白名单协议号）
_normalizeProtocolSelection() {
    local raw="$1"
    local allowed_re="$2"
    raw="${raw// /}"
    if [[ -z "${raw}" ]]; then
        return 1
    fi
    if echo "${raw}" | grep -q "，"; then
        echoContent red " ---> 请使用英文逗号分隔" >&2
        return 1
    fi
    local normalized=","
    local item
    IFS=',' read -r -a _parts <<<"${raw}"
    for item in "${_parts[@]}"; do
        if [[ -z "${item}" ]]; then
            continue
        fi
        if ! [[ "${item}" =~ ^(${allowed_re})$ ]]; then
            echoContent red " ---> 不支持的协议编号: ${item}" >&2
            return 1
        fi
        if [[ "${normalized}" != *",${item},"* ]]; then
            normalized="${normalized}${item},"
        fi
    done
    if [[ "${normalized}" == "," ]]; then
        return 1
    fi
    echo "${normalized}"
    return 0
}

# sing-box 个性化安装（精简五协议：VMess+TLS+WS[CF] / Hysteria2 / VLESS+Reality+Vision / TUIC / AnyTLS，无 Nginx 依赖）
customSingBoxInstall() {
    echoContent skyBlue "\n========================个性化安装============================"
    echoContent yellow "3.VMess+WS（默认 CF Argo 临时隧道，无需域名/证书/固定隧道；可选直连/CF小黄云TLS）"
    echoContent yellow "6.Hysteria2（UDP/QUIC，需域名与TLS证书）"
    echoContent yellow "7.VLESS+Reality+Vision（TCP，无需域名与证书）"
    echoContent yellow "9.TUIC（UDP/QUIC，需域名与TLS证书）"
    echoContent yellow "13.AnyTLS（TCP，需域名与TLS证书）"

    local rawSelection=""
    read -r -e -p "请选择[多选，英文逗号分隔，例如:3,6,7,9,13]:" rawSelection
    echoContent skyBlue "--------------------------------------------------------------"
    local normalized=""
    if ! normalized=$(_normalizeProtocolSelection "${rawSelection}" "3|6|7|9|13"); then
        echoContent red " ---> 输入不合法，请重新选择"
        customSingBoxInstall
        return
    fi
    selectCustomInstallType="${normalized}"

    _selectedVMessWSMode=""
    _selectedCertMode="selfsigned"
    if [[ "${selectCustomInstallType}" == *,3,* ]]; then
        _selectVMessWSMode
    fi

    readLastInstallationConfig
    unInstallSubscribe
    local needTLS=false
    if [[ "${selectCustomInstallType}" == *,6,* ]] || [[ "${selectCustomInstallType}" == *,9,* ]] || [[ "${selectCustomInstallType}" == *,13,* ]]; then
        needTLS=true
    elif [[ "${selectCustomInstallType}" == *,3,* && "${_selectedVMessWSMode}" == "direct" ]]; then
        needTLS=true
    fi
    local _skipAcmeInstall=true
    if [[ "${needTLS}" == "true" ]]; then
        if [[ "${selectCustomInstallType}" == *,3,* && "${_selectedVMessWSMode}" == "direct" ]]; then
            _selectedCertMode="acme"
            echoContent yellow " ---> 直连/CF小黄云模式需要使用 ACME 正式域名证书"
        else
            _selectCertMode
        fi
        if [[ "${_selectedCertMode}" == "acme" ]]; then
            _skipAcmeInstall=false
        fi
    fi

    local _step=1
    if [[ "${needTLS}" == "true" && "${_selectedCertMode}" == "acme" ]]; then
        totalProgress=8
    elif [[ "${needTLS}" == "true" ]]; then
        totalProgress=7
    else
        totalProgress=6
    fi
    installTools "${_step}"
    if [[ "${needTLS}" == "true" ]]; then
        if [[ "${_selectedCertMode}" == "selfsigned" ]]; then
            _step=$((_step + 1))
            echoContent skyBlue "\n进度  ${_step}/${totalProgress} : 生成自签证书（免域名 / 免 Token）"
            _generateSelfSignedCert "www.bing.com" || return 1
        elif [[ -n "${btDomain}" ]]; then
            echoContent skyBlue "\n进度  2/${totalProgress} : 检测到宝塔面板/1Panel，跳过申请TLS步骤"
            _step=3
        else
            initTLSNginxConfig 2
            if installTLS 3; then
                printf '%s\n' "acme" >"${_certModeFile}"
                certMode="acme"
            else
                local _fb="y"
                read -r -e -p "ACME 证书申请未成功，是否自动回退到自签证书继续完成安装？[Y/n]:" _fb
                if [[ "${_fb}" == "n" || "${_fb}" == "N" ]]; then
                    return 1
                fi
                _selectedCertMode="selfsigned"
                _generateSelfSignedCert "www.bing.com" || return 1
            fi
            _step=3
        fi
    fi
    _step=$((_step + 1))
    installSingBox "${_step}"
    _step=$((_step + 1))
    installSingBoxService "${_step}"
    _step=$((_step + 1))
    initSingBoxConfig custom "${_step}"
    cleanUp xrayDel
    if [[ "${needTLS}" == "true" && "${_selectedCertMode}" == "acme" ]]; then
        _step=$((_step + 1))
        installCronTLS "${_step}"
    fi
    if systemctl is-active --quiet sing-box 2>/dev/null || pgrep -f "sing-box/sing-box" >/dev/null 2>&1; then
        handleSingBox stop
    fi
    handleSingBox start
    if [[ "${selectCustomInstallType}" == *,3,* && "${_selectedVMessWSMode}" == "quick" ]]; then
        setupArgoQuickTunnel || echoContent yellow " ---> 临时 Argo 隧道未完全通过验证，稍后可通过菜单 10 重试或排查"
    elif [[ "${selectCustomInstallType}" == *,3,* && "${_selectedVMessWSMode}" == "fixed" ]]; then
        setupArgoFixedTunnel || echoContent yellow " ---> 固定 Argo 隧道未完成验证，稍后可通过菜单 10 -> 2 重试，或 10 -> 1 改用临时隧道"
    fi
    _step=$((_step + 1))
    checkGFWStatue "${_step}"
    _step=$((_step + 1))
    showAccounts "${_step}"
}

# 一键无域名Xray-core Reality
installXrayReality() {
    selectCustomInstallType=",7,"
    readLastInstallationConfig
    unInstallSubscribe
    totalProgress=6
    installTools 1

    # 安装Xray
    installXray 2 false
    installXrayService 3
    initXrayConfig custom 4
    cleanUp singBoxDel

    handleXray stop
    handleXray start
    # 生成账号
    checkGFWStatue 5
    showAccounts 6
}

# 一键无域名sing-box Reality
installSingBoxReality() {
    selectCustomInstallType=",7,"
    readLastInstallationConfig
    unInstallSubscribe
    totalProgress=6
    installTools 1

    installSingBox 2
    installSingBoxService 3
    initSingBoxConfig custom 4
    cleanUp xrayDel
    handleSingBox stop
    handleSingBox start
    # 生成账号
    checkGFWStatue 5
    showAccounts 6
}

# Xray-core个性化安装（精简版仅保留 VLESS+Reality+Vision）
customXrayInstall() {
    echoContent skyBlue "\n======================== Xray-core 安装 ========================"
    echoContent yellow "精简版 Xray-core 仅保留 7.VLESS+Reality+Vision（无需域名/证书/Nginx）"
    echoContent yellow "提示：Xray 原生不支持 Hysteria2 / TUIC / AnyTLS 服务端，如需多协议请选择 sing-box"
    read -r -e -p "按回车确认安装，或输入 n 返回:" _confirmXray
    if [[ "${_confirmXray}" == "n" ]]; then
        menu
        return
    fi
    installXrayReality
}

# 选择核心安装sing-box、xray-core
selectCoreInstall() {
    echoContent skyBlue "\n功能 1/${totalProgress} : 选择核心安装"
    echoContent red "\n=============================================================="
    echoContent yellow "1.Xray-core（仅 VLESS+Reality+Vision）"
    echoContent yellow "2.sing-box（推荐：VMess+WS[默认Argo临时隧道] / VLESS+Reality+Vision / Hysteria2 / TUIC / AnyTLS）"
    echoContent red "=============================================================="
    read -r -e -p "请选择:" selectCoreType
    case ${selectCoreType} in
    1)
        if [[ "${selectInstallType}" == "1" ]] || [[ "${selectInstallType}" == "3" ]]; then
            xrayCoreInstall
        elif [[ "${selectInstallType}" == "2" ]]; then
            customXrayInstall
        fi
        ;;
    2)
        if [[ "${selectInstallType}" == "1" ]]; then
            singBoxInstall
        elif [[ "${selectInstallType}" == "2" ]]; then
            customSingBoxInstall
        elif [[ "${selectInstallType}" == "3" ]]; then
            installSingBoxReality
        fi
        ;;
    *)
        echoContent red ' ---> 选择错误，重新选择'
        selectCoreInstall
        ;;
    esac
}

# xray-core 全量安装（精简版仅保留 VLESS+Reality+Vision，无 Nginx/TLS 依赖）
xrayCoreInstall() {
    installXrayReality
}

# sing-box 五协议全量安装（默认自签证书 + Argo临时隧道：零域名/零Token/一路回车直装！）
singBoxInstall() {
    _selectedCertMode="selfsigned"
    _selectedVMessWSMode=""
    _selectCertMode
    _selectVMessWSMode
    if [[ "${_selectedVMessWSMode}" == "direct" && "${_selectedCertMode}" == "selfsigned" ]]; then
        echoContent yellow " ---> 直连 / CF 小黄云模式需要正式域名证书，已自动切换为 ACME 证书模式"
        _selectedCertMode="acme"
    fi
    readLastInstallationConfig
    unInstallSubscribe
    selectCustomInstallType=",3,6,7,9,13,"
    local _skipAcmeInstall=true
    if [[ "${_selectedCertMode}" == "acme" ]]; then
        _skipAcmeInstall=false
        totalProgress=8
    else
        totalProgress=6
    fi
    local _step=1
    installTools "${_step}"

    if [[ "${_selectedCertMode}" == "selfsigned" ]]; then
        _step=$((_step + 1))
        echoContent skyBlue "\n进度  ${_step}/${totalProgress} : 生成自签证书（免域名 / 免 Token / 免 80 端口）"
        _generateSelfSignedCert "www.bing.com" || return 1
    elif [[ -n "${btDomain}" ]]; then
        echoContent skyBlue "\n进度  2/${totalProgress} : 检测到宝塔面板/1Panel，跳过申请TLS步骤"
        _step=3
    else
        initTLSNginxConfig 2
        if installTLS 3; then
            printf '%s\n' "acme" >"${_certModeFile}"
            certMode="acme"
        else
            local _fb="y"
            read -r -e -p "ACME 证书申请未成功，是否自动回退到自签证书继续完成安装？[Y/n]:" _fb
            if [[ "${_fb}" == "n" || "${_fb}" == "N" ]]; then
                return 1
            fi
            _selectedCertMode="selfsigned"
            _generateSelfSignedCert "www.bing.com" || return 1
        fi
        _step=3
    fi

    _step=$((_step + 1))
    installSingBox "${_step}"
    _step=$((_step + 1))
    installSingBoxService "${_step}"
    _step=$((_step + 1))
    initSingBoxConfig custom "${_step}"

    cleanUp xrayDel
    if [[ "${_selectedCertMode}" == "acme" ]]; then
        _step=$((_step + 1))
        installCronTLS "${_step}"
    fi

    if systemctl is-active --quiet sing-box 2>/dev/null || pgrep -f "sing-box/sing-box" >/dev/null 2>&1; then
        handleSingBox stop
    fi
    handleSingBox start
    if [[ "${_selectedVMessWSMode}" == "quick" ]]; then
        setupArgoQuickTunnel || echoContent yellow " ---> 临时 Argo 隧道未完全通过验证，稍后可通过菜单 10 重试或排查"
    elif [[ "${_selectedVMessWSMode}" == "fixed" ]]; then
        setupArgoFixedTunnel || echoContent yellow " ---> 固定 Argo 隧道未完成验证，稍后可通过菜单 10 -> 2 重试，或 10 -> 1 改用临时隧道"
    fi
    _step=$((_step + 1))
    showAccounts "${_step}"
}

# 核心管理
coreVersionManageMenu() {

    if [[ -z "${coreInstallType}" ]]; then
        echoContent red "\n ---> 没有检测到安装目录，请执行脚本安装内容"
        menu
        exit 0
    fi
    echoContent skyBlue "\n功能 1/1 : 请选择核心"
    echoContent red "\n=============================================================="
    echoContent yellow "1.Xray-core"
    echoContent yellow "2.sing-box"
    echoContent red "=============================================================="
    read -r -e -p "请输入:" selectCore

    if [[ "${selectCore}" == "1" ]]; then
        xrayVersionManageMenu 1
    elif [[ "${selectCore}" == "2" ]]; then
        singBoxVersionManageMenu 1
    fi
}
# 定时任务检查
cronFunction() {
    if [[ "${cronName}" == "RenewTLS" ]]; then
        renewalTLS
        exit 0
    elif [[ "${cronName}" == "UpdateGeo" ]]; then
        updateGeoSite >>${V2RAY_AGENT_BASE}/crontab_updateGeoSite.log
        echoContent green " ---> geo更新日期:$(date "+%F %H:%M:%S")" >>${V2RAY_AGENT_BASE}/crontab_updateGeoSite.log
        exit 0
    fi
}
# 账号管理

showAccounts() {
    readInstallType
    readInstallProtocolType
    readConfigHostPathUUID
    readSingBoxConfig
    readHysteriaPortHopping

    echo
    echoContent skyBlue "\n进度 $1/${totalProgress} : 账号"

    initSubscribeLocalConfig
    _readArgoState

    # VMess WS (Argo 临时隧道 或 直连/CF小黄云 TLS)
    if [[ "${currentInstallProtocolType}" == *,3,* ]]; then
        local path="${singBoxVMessWSPath}"
        if [[ -z "${path}" ]]; then
            path="/${currentPath#/}"
        fi
        local _wsHost="${currentHost}"
        local _wsAddrList="${currentCDNAddress}"
        local _wsPort="${singBoxVMessWSPort}"

        local _customCDN=""
        if [[ -f "${V2RAY_AGENT_BASE}/cdn" ]] && [[ -n "$(head -1 "${V2RAY_AGENT_BASE}/cdn" 2>/dev/null)" ]]; then
            _customCDN=$(head -1 "${V2RAY_AGENT_BASE}/cdn")
        fi
        local _wsTlsEnabled="false"
        _wsTlsEnabled=$(jq -r '.inbounds[0].tls.enabled // false' "${configPath}05_VMess_WS_inbounds.json" 2>/dev/null || echo "false")

        if [[ "${_wsTlsEnabled}" == "true" ]]; then
            echoContent skyBlue "\n================================ VMess WS TLS [CF小黄云]  ================================\n"
            jq -c '.inbounds[0].users[]?' "${configPath}05_VMess_WS_inbounds.json" | while read -r user; do
                local email count=
                email=$(echo "${user}" | jq -r '.name // .email')
                while read -r line; do
                    [[ -z "${line}" ]] && continue
                    echoContent skyBlue "\n ---> 账号:${email}${count}"
                    echo
                    defaultBase64Code vmessws "${_wsPort}" "${email}${count}" "$(echo "${user}" | jq -r '.uuid // .id')" "${line}" "${path}" "${currentHost}"
                    count=$((count + 1))
                done < <(echo "${_customCDN:-${currentHost}}" | tr ',' '\n')
            done
        else
            # 本地明文 WS 源站：同时支持临时 Argo 隧道与固定 Argo 隧道共存输出
            if [[ "${argoMode}" == "quick" ]]; then
                echoContent skyBlue "\n==================== VMess WS [CF Argo 临时隧道] ====================\n"
                if systemctl is-active --quiet "${_argoServiceName}" 2>/dev/null; then
                    local _liveDomain=""
                    _liveDomain=$(_extractArgoQuickDomain "${_argoLog}" || true)
                    if [[ -n "${_liveDomain}" ]]; then
                        argoDomain="${_liveDomain}"
                        printf '%s\n' "${_liveDomain}" >"${_argoDir}/domain"
                    fi
                    echoContent green " ---> 临时隧道状态: [运行中] ${argoDomain:-尚未分配}"
                else
                    echoContent yellow " ---> 临时隧道状态: [未运行]，可通过菜单 10 -> 1 启动并验证"
                fi
                echoContent yellow " ---> 提示：重启 VPS 或临时隧道服务会更新 *.trycloudflare.com 域名"
                if [[ -n "${argoDomain}" ]]; then
                    jq -c '.inbounds[0].users[]?' "${configPath}05_VMess_WS_inbounds.json" | while read -r user; do
                        local email count=
                        email=$(echo "${user}" | jq -r '.name // .email')
                        while read -r line; do
                            [[ -z "${line}" ]] && continue
                            echoContent skyBlue "\n ---> 账号:${email}-Argo临时${count}"
                            echo
                            defaultBase64Code vmessws "443" "${email}-Argo临时${count}" "$(echo "${user}" | jq -r '.uuid // .id')" "${line}" "${path}" "${argoDomain}"
                            count=$((count + 1))
                        done < <(echo "${_customCDN:-${argoDomain}}" | tr ',' '\n')
                    done
                fi
            fi
            if [[ -n "${argoFixedDomain}" ]]; then
                echoContent skyBlue "\n==================== VMess WS [CF Argo 固定隧道] ====================\n"
                if systemctl is-active --quiet "${_argoFixedServiceName}" 2>/dev/null; then
                    echoContent green " ---> 固定隧道状态: [运行中] ${argoFixedDomain}"
                else
                    echoContent yellow " ---> 固定隧道状态: [未运行]，可通过菜单 10 -> 2 启动并验证"
                fi
                jq -c '.inbounds[0].users[]?' "${configPath}05_VMess_WS_inbounds.json" | while read -r user; do
                    local email count=
                    email=$(echo "${user}" | jq -r '.name // .email')
                    while read -r line; do
                        [[ -z "${line}" ]] && continue
                        echoContent skyBlue "\n ---> 账号:${email}-Argo固定${count}"
                        echo
                        defaultBase64Code vmessws "443" "${email}-Argo固定${count}" "$(echo "${user}" | jq -r '.uuid // .id')" "${line}" "${path}" "${argoFixedDomain}"
                        count=$((count + 1))
                    done < <(echo "${_customCDN:-${argoFixedDomain}}" | tr ',' '\n')
                done
            fi
            if [[ "${argoMode}" != "quick" && -z "${argoFixedDomain}" ]]; then
                echoContent yellow " ---> VMess+WS 本地源站已就绪，请通过菜单 10 -> 1 开启临时隧道，或 10 -> 2 开启固定隧道"
            fi
        fi
    fi
    # hysteria2
    if [[ "${currentInstallProtocolType}" == *,6,* ]] || [[ -n "${hysteriaPort}" ]]; then
        echoContent skyBlue "\n================================  Hysteria2 TLS [推荐] ================================\n"
        local path="${configPath}"
        if [[ "${coreInstallType}" == "1" ]]; then
            path="${singBoxConfigPath}"
        fi
        local hysteria2DefaultPort=
        if [[ -n "${portHoppingStart}" && -n "${portHoppingEnd}" ]]; then
            hysteria2DefaultPort="${portHoppingStart}-${portHoppingEnd}"
        else
            hysteria2DefaultPort=${singBoxHysteria2Port}
        fi

        jq -r -c '.inbounds[]|.users[]' "${path}06_hysteria2_inbounds.json" | while read -r user; do
            echoContent skyBlue "\n ---> 账号:$(echo "${user}" | jq -r .name)"
            echo
            defaultBase64Code hysteria "${hysteria2DefaultPort}" "$(echo "${user}" | jq -r .name)" "$(echo "${user}" | jq -r .password)"
        done

    fi

    # VLESS reality vision
    if [[ "${currentInstallProtocolType}" == *,7,* ]]; then
        echoContent skyBlue "============================= VLESS reality_vision [推荐]  ==============================\n"
        jq .inbounds[0].settings.clients//.inbounds[0].users ${configPath}07_VLESS_vision_reality_inbounds.json | jq -c '.[]' | while read -r user; do
            local email=
            email=$(echo "${user}" | jq -r .email//.name)

            echoContent skyBlue "\n ---> 账号:${email}"
            echo
            defaultBase64Code vlessReality "${xrayVLESSRealityVisionPort}${singBoxVLESSRealityVisionPort}" "${email}" "$(echo "${user}" | jq -r .id//.uuid)"
        done
    fi
    # tuic
    if [[ "${currentInstallProtocolType}" == *,9,* ]] || [[ -n "${tuicPort}" ]]; then
        echoContent skyBlue "\n================================  Tuic TLS [推荐]  ================================\n"
        local path="${configPath}"
        if [[ "${coreInstallType}" == "1" ]]; then
            path="${singBoxConfigPath}"
        fi
        jq -r -c '.inbounds[].users[]' "${path}09_tuic_inbounds.json" | while read -r user; do
            echoContent skyBlue "\n ---> 账号:$(echo "${user}" | jq -r .name)"
            echo
            defaultBase64Code tuic "${singBoxTuicPort}" "$(echo "${user}" | jq -r .name)" "$(echo "${user}" | jq -r .uuid)_$(echo "${user}" | jq -r .password)"
        done

    fi


    # AnyTLS
    if [[ "${currentInstallProtocolType}" == *,13,* ]] || [[ -n "${singBoxAnyTLSPort}" ]]; then
        echoContent skyBlue "\n================================  AnyTLS TLS [推荐]  ================================\n"
        local path="${configPath}"
        if [[ "${coreInstallType}" == "1" ]]; then
            path="${singBoxConfigPath}"
        fi
        jq -r -c '.inbounds[]|.users[]' "${path}13_anytls_inbounds.json" | while read -r user; do
            echoContent skyBlue "\n ---> 账号:$(echo "${user}" | jq -r .name)"
            echo
            defaultBase64Code anytls "${singBoxAnyTLSPort}" "$(echo "${user}" | jq -r .name)" "$(echo "${user}" | jq -r .password)"
        done
    fi
}

manageAccount() {
    echoContent skyBlue "\n功能 1/${totalProgress} : 账号管理"
    if [[ -z "${configPath}" ]]; then
        echoContent red " ---> 未安装"
        exit 0
    fi

    echoContent red "\n=============================================================="
    echoContent yellow "# 添加单个用户时可自定义email和uuid"
    echoContent yellow "# 如安装了Hysteria或者Tuic，账号会同时添加到相应的类型下面\n"
    echoContent yellow "1.查看账号"
    echoContent yellow "2.查看订阅"
    echoContent yellow "3.管理其他订阅"
    echoContent yellow "4.添加用户"
    echoContent yellow "5.删除用户"
    echoContent yellow "0.返回主菜单"
    echoContent red "=============================================================="
    read -r -e -p "请输入:" manageAccountStatus
    if [[ "${manageAccountStatus}" == "1" ]]; then
        showAccounts 1
    elif [[ "${manageAccountStatus}" == "2" ]]; then
        subscribe
    elif [[ "${manageAccountStatus}" == "3" ]]; then
        addSubscribeMenu 1
    elif [[ "${manageAccountStatus}" == "4" ]]; then
        addUser
    elif [[ "${manageAccountStatus}" == "5" ]]; then
        removeUser
    elif [[ "${manageAccountStatus}" == "0" ]]; then
        menu
    else
        echoContent red " ---> 选择错误"
    fi
}

# 查找当前机器上已存在的有效域名证书（优先当前 domain / currentHost，否则取最新 .crt+.key）
_findValidTLSDomain() {
    local preferred="${1:-}"
    local cand
    for cand in "${preferred}" "${domain}" "${currentHost}"; do
        if [[ -n "${cand}" && -s "${V2RAY_AGENT_BASE}/tls/${cand}.crt" && -s "${V2RAY_AGENT_BASE}/tls/${cand}.key" ]]; then
            echo "${cand}"
            return 0
        fi
    done
    local crt base
    for crt in $(ls -t "${V2RAY_AGENT_BASE}/tls/"*.crt 2>/dev/null); do
        base="$(basename "${crt}" .crt)"
        if [[ -n "${base}" && -s "${crt}" && -s "${V2RAY_AGENT_BASE}/tls/${base}.key" ]]; then
            echo "${base}"
            return 0
        fi
    done
    return 1
}

# 生成并校验订阅站 Nginx 配置（支持 HTTPS 证书与 HTTP 回退）
_writeSubscribeNginxConf() {
    local port="$1"
    local sslDomainName="${2:-}"
    local nginxVer
    nginxVer=$(nginx -v 2>&1 || true)
    local sslType=""
    local serverName=""
    local sslBlock=""
    local listenIPv6=""
    if [[ -n "${sslDomainName}" ]]; then
        sslType="ssl"
        serverName="server_name ${sslDomainName};"
        sslBlock="ssl_certificate ${V2RAY_AGENT_BASE}/tls/${sslDomainName}.crt;
    ssl_certificate_key ${V2RAY_AGENT_BASE}/tls/${sslDomainName}.key;
    ssl_protocols TLSv1.2 TLSv1.3;
    ssl_ciphers TLS13_AES_128_GCM_SHA256:TLS13_AES_256_GCM_SHA384:TLS13_CHACHA20_POLY1305_SHA256:ECDHE-ECDSA-AES128-GCM-SHA256:ECDHE-ECDSA-AES256-GCM-SHA384:ECDHE-ECDSA-CHACHA20-POLY1305;
    ssl_prefer_server_ciphers on;"
    fi
    if [[ -n "$(curl --connect-timeout 2 -s -6 https://www.cloudflare.com/cdn-cgi/trace 2>/dev/null | grep '^ip=' | cut -d= -f2)" ]]; then
        listenIPv6="listen [::]:${port} ${sslType};"
    fi
    local nginxSubscribeListen="listen ${port} ${sslType} so_keepalive=on;${listenIPv6}"
    if [[ -n "${sslDomainName}" ]] && { { echo "${nginxVer}" | grep -q "1\.25" && [[ $(echo "${nginxVer}" | awk -F '[.]' '{print $3}') -gt 0 ]]; } || [[ $(echo "${nginxVer}" | awk -F '[.]' '{print $2}') -gt 25 ]]; }; then
        nginxSubscribeListen="listen ${port} ${sslType} so_keepalive=on;http2 on;${listenIPv6}"
    fi

    local tmpConf="${nginxConfigPath}subscribe.conf.tmp"
    cat <<EOF >"${tmpConf}"
# v2ray-agent subscribe
server {
    ${nginxSubscribeListen}
    ${serverName}
    ${sslBlock}

    resolver ${DNS_RESOLVER} valid=60s;
    resolver_timeout 2s;
    client_max_body_size 100m;
    root ${nginxStaticPath};
    location ~ ^/s/(clashMeta|default|clashMetaProfiles|sing-box|sing-box_profiles)/(.*) {
        default_type 'text/plain; charset=utf-8';
        alias ${V2RAY_AGENT_BASE}/subscribe/\$1/\$2;
    }
    location / {
    }
}
EOF
    local bakConf="${nginxConfigPath}subscribe.conf.bak"
    if [[ -f "${nginxConfigPath}subscribe.conf" ]]; then
        cp -f "${nginxConfigPath}subscribe.conf" "${bakConf}"
    fi
    mv -f "${tmpConf}" "${nginxConfigPath}subscribe.conf"
    if ! nginx -t >/dev/null 2>&1; then
        echoContent red " ---> Nginx 订阅配置校验失败，已自动回滚旧配置（请执行 nginx -t 查看详情）"
        if [[ -f "${bakConf}" ]]; then
            mv -f "${bakConf}" "${nginxConfigPath}subscribe.conf"
        else
            rm -f "${nginxConfigPath}subscribe.conf"
        fi
        return 1
    fi
    rm -f "${bakConf}"
    return 0
}

# 若已有订阅配置且检测到有效域名证书，自动将订阅升级/更新为 HTTPS
autoUpgradeSubscribeTLS() {
    local preferredDomain="${1:-}"
    if [[ ! -f "${nginxConfigPath}subscribe.conf" ]] || ! command -v nginx >/dev/null 2>&1; then
        return 0
    fi
    readNginxSubscribe
    if [[ -z "${subscribePort}" ]]; then
        return 0
    fi
    local validDomain=""
    validDomain="$(_findValidTLSDomain "${preferredDomain}")" || return 0
    if [[ "${subscribeType}" != "https" ]] || [[ "${subscribeDomain}" != "${validDomain}" ]]; then
        echoContent green " ---> 检测到有效域名证书 (${validDomain})，自动将订阅升级/更新为 HTTPS"
        if _writeSubscribeNginxConf "${subscribePort}" "${validDomain}"; then
            handleNginx stop
            handleNginx start
            readNginxSubscribe
        fi
    fi
}

# 安装或自动升级订阅服务（优先自动复用已有域名证书提供 HTTPS 订阅）
installSubscribe() {
    readNginxSubscribe
    local validTLSDomain=""
    validTLSDomain="$(_findValidTLSDomain)" || true

    # 已有 subscribe.conf 且检测到有效证书时，自动从 HTTP 或旧域名升级到新域名 HTTPS
    if [[ -n "${subscribePort}" ]]; then
        if [[ -n "${validTLSDomain}" ]] && { [[ "${subscribeType}" != "https" ]] || [[ "${subscribeDomain}" != "${validTLSDomain}" ]]; }; then
            autoUpgradeSubscribeTLS "${validTLSDomain}"
        fi
        if ! command -v nginx >/dev/null 2>&1; then
            return 0
        fi
        if [[ -z $(pgrep -x nginx 2>/dev/null) ]]; then
            handleNginx start
        fi
        return 0
    fi

    if ! command -v nginx >/dev/null 2>&1; then
        echoContent yellow "未检测到nginx，订阅服务需要 nginx 托管本地链接\n"
        read -r -e -p "是否安装 nginx 开启订阅服务[y/n]？" installNginxStatus
        if [[ "${installNginxStatus}" == "y" ]]; then
            installNginxTools
        else
            echoContent red " ---> 已取消开启订阅服务\n"
            return 1
        fi
    fi

    echoContent yellow "开始配置订阅端口（回车自动分配空闲端口）\n"
    local subPort=""
    read -r -e -p "订阅端口:" subPort
    if [[ -z "${subPort}" ]]; then
        subPort="$(_gen_unique_port)" || return 1
    elif ! [[ "${subPort}" =~ ^[0-9]+$ ]] || ((subPort < 1 || subPort > 65535)); then
        echoContent red " ---> 端口不合法，改为自动分配空闲端口"
        subPort="$(_gen_unique_port)" || return 1
    fi
    allowPort "${subPort}"
    echoContent green " ---> 订阅端口: ${subPort}"

    echoContent yellow " ---> 开始配置订阅的伪装站点\n"
    nginxBlog

    if [[ -n "${validTLSDomain}" ]]; then
        echoContent green " ---> 检测到有效域名证书 (${validTLSDomain})，自动启用 HTTPS 订阅"
        _writeSubscribeNginxConf "${subPort}" "${validTLSDomain}" || return 1
    else
        echoContent yellow "未发现有效 TLS 证书，将使用无加密 HTTP 订阅（可能被运营商拦截）；后续在菜单 9 申请证书后会自动升级为 HTTPS。"
        read -r -e -p "是否继续使用 HTTP 订阅[y/n]？" addNginxSubscribeStatus
        if [[ "${addNginxSubscribeStatus}" != "y" ]]; then
            echoContent yellow " ---> 已取消"
            return 1
        fi
        _writeSubscribeNginxConf "${subPort}" "" || return 1
    fi

    bootStartup nginx
    handleNginx stop
    handleNginx start
    readNginxSubscribe
}

# 卸载订阅
unInstallSubscribe() {
    rm -rf ${nginxConfigPath}subscribe.conf >/dev/null 2>&1
}

# 添加订阅
addSubscribeMenu() {
    echoContent skyBlue "\n===================== 添加其他机器订阅 ======================="
    echoContent yellow "1.添加"
    echoContent yellow "2.移除"
    echoContent red "=============================================================="
    read -r -e -p "请选择:" addSubscribeStatus
    if [[ "${addSubscribeStatus}" == "1" ]]; then
        addOtherSubscribe
    elif [[ "${addSubscribeStatus}" == "2" ]]; then
        if [[ ! -f "${V2RAY_AGENT_BASE}/subscribe_remote/remoteSubscribeUrl" ]]; then
            echoContent green " ---> 未安装其他订阅"
            exit 0
        fi
        grep -v '^$' "${V2RAY_AGENT_BASE}/subscribe_remote/remoteSubscribeUrl" | awk '{print NR""":"$0}'
        read -r -e -p "请选择要删除的订阅编号[仅支持单个删除]:" delSubscribeIndex
        if [[ -z "${delSubscribeIndex}" ]]; then
            echoContent green " ---> 不可以为空"
            exit 0
        fi

        sed -i "$((delSubscribeIndex))d" "${V2RAY_AGENT_BASE}/subscribe_remote/remoteSubscribeUrl" >/dev/null 2>&1

        echoContent green " ---> 其他机器订阅删除成功"
        subscribe
    fi
}
# 添加其他机器clashMeta订阅
addOtherSubscribe() {
    echoContent yellow "#注意事项:"
    echoContent yellow "请仔细阅读以下文章： https://www.v2ray-agent.com/archives/1681804748677"
    echoContent skyBlue "录入示例：www.v2ray-agent.com:443:vps1\n"
    read -r -e -p "请输入域名 端口 机器别名:" remoteSubscribeUrl
    if [[ -z "${remoteSubscribeUrl}" ]]; then
        echoContent red " ---> 不可为空"
        addOtherSubscribe
    elif ! echo "${remoteSubscribeUrl}" | grep -q ":"; then
        echoContent red " ---> 规则不合法"
    else

        if [[ -f "${V2RAY_AGENT_BASE}/subscribe_remote/remoteSubscribeUrl" ]] && grep -q "${remoteSubscribeUrl}" ${V2RAY_AGENT_BASE}/subscribe_remote/remoteSubscribeUrl; then
            echoContent red " ---> 此订阅已添加"
            exit 0
        fi
        echo
        read -r -e -p "是否是HTTP订阅？[y/n]" httpSubscribeStatus
        if [[ "${httpSubscribeStatus}" == "y" ]]; then
            remoteSubscribeUrl="${remoteSubscribeUrl}:http"
        fi
        echo "${remoteSubscribeUrl}" >>${V2RAY_AGENT_BASE}/subscribe_remote/remoteSubscribeUrl
        subscribe
    fi
}
# clashMeta配置文件
clashMetaConfig() {
    local url=$1
    local id=$2
    cat <<EOF >"${V2RAY_AGENT_BASE}/subscribe/clashMetaProfiles/${id}"
log-level: debug
mode: rule
ipv6: true
mixed-port: 7890
allow-lan: true
bind-address: "*"
lan-allowed-ips:
  - 0.0.0.0/0
  - ::/0
find-process-mode: strict
external-controller: 0.0.0.0:9090

geox-url:
  geoip: "https://fastly.jsdelivr.net/gh/MetaCubeX/meta-rules-dat@release/geoip.dat"
  geosite: "https://fastly.jsdelivr.net/gh/MetaCubeX/meta-rules-dat@release/geosite.dat"
  mmdb: "https://fastly.jsdelivr.net/gh/MetaCubeX/meta-rules-dat@release/geoip.metadb"
geo-auto-update: true
geo-update-interval: 24

external-controller-cors:
  allow-private-network: true

global-client-fingerprint: chrome

profile:
  store-selected: true
  store-fake-ip: true

sniffer:
  enable: true
  override-destination: false
  sniff:
    QUIC:
      ports: [ 443 ]
    TLS:
      ports: [ 443 ]
    HTTP:
      ports: [80]


dns:
  enable: true
  prefer-h3: false
  listen: 0.0.0.0:1053
  ipv6: true
  enhanced-mode: fake-ip
  fake-ip-range: 198.18.0.1/16
  fake-ip-filter:
    - '*.lan'
    - '*.local'
    - 'dns.google'
    - "localhost.ptlogin2.qq.com"
  use-hosts: true
  nameserver:
    - https://1.1.1.1/dns-query
    - https://8.8.8.8/dns-query
    - 1.1.1.1
    - 8.8.8.8
  proxy-server-nameserver:
    - https://223.5.5.5/dns-query
    - https://223.6.6.6/dns-query
  nameserver-policy:
    "geosite:cn,private":
      - https://doh.pub/dns-query
      - https://dns.alidns.com/dns-query

proxy-providers:
  ${subscribeSalt}_provider:
    type: http
    path: ./${subscribeSalt}_provider.yaml
    url: ${url}
    interval: 3600
    proxy: DIRECT
    health-check:
      enable: true
      url: https://cp.cloudflare.com/generate_204
      interval: 300

proxy-groups:
  - name: 手动切换
    type: select
    use:
      - ${subscribeSalt}_provider
    proxies: null
  - name: 自动选择
    type: url-test
    url: http://www.gstatic.com/generate_204
    interval: 36000
    tolerance: 50
    use:
      - ${subscribeSalt}_provider
    proxies: null

  - name: 全球代理
    type: select
    use:
      - ${subscribeSalt}_provider
    proxies:
      - 手动切换
      - 自动选择

  - name: 流媒体
    type: select
    use:
      - ${subscribeSalt}_provider
    proxies:
      - 手动切换
      - 自动选择
      - DIRECT
  - name: DNS_Proxy
    type: select
    use:
      - ${subscribeSalt}_provider
    proxies:
      - 自动选择
      - 手动切换
      - DIRECT

  - name: Telegram
    type: select
    use:
      - ${subscribeSalt}_provider
    proxies:
      - 手动切换
      - 自动选择
  - name: Google
    type: select
    use:
      - ${subscribeSalt}_provider
    proxies:
      - 手动切换
      - 自动选择
      - DIRECT
  - name: YouTube
    type: select
    use:
      - ${subscribeSalt}_provider
    proxies:
      - 手动切换
      - 自动选择
  - name: Netflix
    type: select
    use:
      - ${subscribeSalt}_provider
    proxies:
      - 流媒体
      - 手动切换
      - 自动选择
  - name: Spotify
    type: select
    use:
      - ${subscribeSalt}_provider
    proxies:
      - 流媒体
      - 手动切换
      - 自动选择
      - DIRECT
  - name: HBO
    type: select
    use:
      - ${subscribeSalt}_provider
    proxies:
      - 流媒体
      - 手动切换
      - 自动选择
  - name: Bing
    type: select
    use:
      - ${subscribeSalt}_provider
    proxies:
      - 手动切换
      - 自动选择


  - name: OpenAI
    type: select
    use:
      - ${subscribeSalt}_provider
    proxies:
      - 手动切换
      - 自动选择

  - name: ClaudeAI
    type: select
    use:
      - ${subscribeSalt}_provider
    proxies:
      - 手动切换
      - 自动选择

  - name: Disney
    type: select
    use:
      - ${subscribeSalt}_provider
    proxies:
      - 流媒体
      - 手动切换
      - 自动选择
  - name: GitHub
    type: select
    use:
      - ${subscribeSalt}_provider
    proxies:
      - 手动切换
      - 自动选择
      - DIRECT

  - name: 国内媒体
    type: select
    use:
      - ${subscribeSalt}_provider
    proxies:
      - DIRECT
  - name: 本地直连
    type: select
    use:
      - ${subscribeSalt}_provider
    proxies:
      - DIRECT
      - 自动选择
  - name: 漏网之鱼
    type: select
    use:
      - ${subscribeSalt}_provider
    proxies:
      - DIRECT
      - 手动切换
      - 自动选择
rule-providers:
  lan:
    type: http
    behavior: classical
    interval: 86400
    url: https://gh-proxy.com/https://raw.githubusercontent.com/blackmatrix7/ios_rule_script/master/rule/Clash/Lan/Lan.yaml
    path: ./Rules/lan.yaml
  reject:
    type: http
    behavior: domain
    url: https://gh-proxy.com/https://raw.githubusercontent.com/Loyalsoldier/clash-rules/release/reject.txt
    path: ./ruleset/reject.yaml
    interval: 86400
  proxy:
    type: http
    behavior: domain
    url: https://gh-proxy.com/https://raw.githubusercontent.com/Loyalsoldier/clash-rules/release/proxy.txt
    path: ./ruleset/proxy.yaml
    interval: 86400
  direct:
    type: http
    behavior: domain
    url: https://gh-proxy.com/https://raw.githubusercontent.com/Loyalsoldier/clash-rules/release/direct.txt
    path: ./ruleset/direct.yaml
    interval: 86400
  private:
    type: http
    behavior: domain
    url: https://gh-proxy.com/https://raw.githubusercontent.com/Loyalsoldier/clash-rules/release/private.txt
    path: ./ruleset/private.yaml
    interval: 86400
  gfw:
    type: http
    behavior: domain
    url: https://gh-proxy.com/https://raw.githubusercontent.com/Loyalsoldier/clash-rules/release/gfw.txt
    path: ./ruleset/gfw.yaml
    interval: 86400
  greatfire:
    type: http
    behavior: domain
    url: https://gh-proxy.com/https://raw.githubusercontent.com/Loyalsoldier/clash-rules/release/greatfire.txt
    path: ./ruleset/greatfire.yaml
    interval: 86400
  tld-not-cn:
    type: http
    behavior: domain
    url: https://gh-proxy.com/https://raw.githubusercontent.com/Loyalsoldier/clash-rules/release/tld-not-cn.txt
    path: ./ruleset/tld-not-cn.yaml
    interval: 86400
  telegramcidr:
    type: http
    behavior: ipcidr
    url: https://gh-proxy.com/https://raw.githubusercontent.com/Loyalsoldier/clash-rules/release/telegramcidr.txt
    path: ./ruleset/telegramcidr.yaml
    interval: 86400
  applications:
    type: http
    behavior: classical
    url: https://gh-proxy.com/https://raw.githubusercontent.com/Loyalsoldier/clash-rules/release/applications.txt
    path: ./ruleset/applications.yaml
    interval: 86400
  Disney:
    type: http
    behavior: classical
    url: https://gh-proxy.com/https://raw.githubusercontent.com/blackmatrix7/ios_rule_script/master/rule/Clash/Disney/Disney.yaml
    path: ./ruleset/disney.yaml
    interval: 86400
  Netflix:
    type: http
    behavior: classical
    url: https://gh-proxy.com/https://raw.githubusercontent.com/blackmatrix7/ios_rule_script/master/rule/Clash/Netflix/Netflix.yaml
    path: ./ruleset/netflix.yaml
    interval: 86400
  YouTube:
    type: http
    behavior: classical
    url: https://gh-proxy.com/https://raw.githubusercontent.com/blackmatrix7/ios_rule_script/master/rule/Clash/YouTube/YouTube.yaml
    path: ./ruleset/youtube.yaml
    interval: 86400
  HBO:
    type: http
    behavior: classical
    url: https://gh-proxy.com/https://raw.githubusercontent.com/blackmatrix7/ios_rule_script/master/rule/Clash/HBO/HBO.yaml
    path: ./ruleset/hbo.yaml
    interval: 86400
  OpenAI:
    type: http
    behavior: classical
    url: https://gh-proxy.com/https://raw.githubusercontent.com/blackmatrix7/ios_rule_script/master/rule/Clash/OpenAI/OpenAI.yaml
    path: ./ruleset/openai.yaml
    interval: 86400
  ClaudeAI:
    type: http
    behavior: classical
    url: https://gh-proxy.com/https://raw.githubusercontent.com/blackmatrix7/ios_rule_script/master/rule/Clash/Claude/Claude.yaml
    path: ./ruleset/claudeai.yaml
    interval: 86400
  Bing:
    type: http
    behavior: classical
    url: https://gh-proxy.com/https://raw.githubusercontent.com/blackmatrix7/ios_rule_script/master/rule/Clash/Bing/Bing.yaml
    path: ./ruleset/bing.yaml
    interval: 86400
  Google:
    type: http
    behavior: classical
    url: https://gh-proxy.com/https://raw.githubusercontent.com/blackmatrix7/ios_rule_script/master/rule/Clash/Google/Google.yaml
    path: ./ruleset/google.yaml
    interval: 86400
  GitHub:
    type: http
    behavior: classical
    url: https://gh-proxy.com/https://raw.githubusercontent.com/blackmatrix7/ios_rule_script/master/rule/Clash/GitHub/GitHub.yaml
    path: ./ruleset/github.yaml
    interval: 86400
  Spotify:
    type: http
    behavior: classical
    url: https://gh-proxy.com/https://raw.githubusercontent.com/blackmatrix7/ios_rule_script/master/rule/Clash/Spotify/Spotify.yaml
    path: ./ruleset/spotify.yaml
    interval: 86400
  ChinaMaxDomain:
    type: http
    behavior: domain
    interval: 86400
    url: https://gh-proxy.com/https://raw.githubusercontent.com/blackmatrix7/ios_rule_script/master/rule/Clash/ChinaMax/ChinaMax_Domain.yaml
    path: ./Rules/ChinaMaxDomain.yaml
  ChinaMaxIPNoIPv6:
    type: http
    behavior: ipcidr
    interval: 86400
    url: https://gh-proxy.com/https://raw.githubusercontent.com/blackmatrix7/ios_rule_script/master/rule/Clash/ChinaMax/ChinaMax_IP_No_IPv6.yaml
    path: ./Rules/ChinaMaxIPNoIPv6.yaml
rules:
  - RULE-SET,YouTube,YouTube,no-resolve
  - RULE-SET,Google,Google,no-resolve
  - RULE-SET,GitHub,GitHub
  - RULE-SET,telegramcidr,Telegram,no-resolve
  - RULE-SET,Spotify,Spotify,no-resolve
  - RULE-SET,Netflix,Netflix
  - RULE-SET,HBO,HBO
  - RULE-SET,Bing,Bing
  - RULE-SET,OpenAI,OpenAI
  - RULE-SET,ClaudeAI,ClaudeAI
  - RULE-SET,Disney,Disney
  - RULE-SET,proxy,全球代理
  - RULE-SET,gfw,全球代理
  - RULE-SET,applications,本地直连
  - RULE-SET,ChinaMaxDomain,本地直连
  - RULE-SET,ChinaMaxIPNoIPv6,本地直连,no-resolve
  - RULE-SET,lan,本地直连,no-resolve
  - GEOIP,CN,本地直连
  - MATCH,漏网之鱼
EOF

}
# 随机salt
initRandomSalt() {
    local chars="abcdefghijklmnopqrstuvwxyz"
    local initCustomPath=
    for i in {1..10}; do
        echo "${i}" >/dev/null
        initCustomPath+="${chars:RANDOM%${#chars}:1}"
    done
    echo "${initCustomPath}"
}
# 订阅
subscribe() {
    readInstallProtocolType
    installSubscribe || return 1

    readNginxSubscribe
    local renewSalt=$1
    local showStatus=$2
    if [[ "${coreInstallType}" == "1" || "${coreInstallType}" == "2" ]]; then

        echoContent skyBlue "-------------------------备注---------------------------------"
        echoContent yellow "# 查看订阅会重新生成本地账号的订阅"
        echoContent red "# 需要手动输入md5加密的salt值，如果不了解使用随机即可"
        echoContent yellow "# 不影响已添加的远程订阅的内容\n"

        if [[ -f "${V2RAY_AGENT_BASE}/subscribe_local/subscribeSalt" && -n $(cat "${V2RAY_AGENT_BASE}/subscribe_local/subscribeSalt") ]]; then
            if [[ -z "${renewSalt}" ]]; then
                read -r -e -p "读取到上次安装设置的Salt，是否使用上次生成的Salt ？[y/n]:" historySaltStatus
                if [[ "${historySaltStatus}" == "y" ]]; then
                    subscribeSalt=$(cat ${V2RAY_AGENT_BASE}/subscribe_local/subscribeSalt)
                else
                    read -r -e -p "请输入salt值, [回车]使用随机:" subscribeSalt
                fi
            else
                subscribeSalt=$(cat ${V2RAY_AGENT_BASE}/subscribe_local/subscribeSalt)
            fi
        else
            read -r -e -p "请输入salt值, [回车]使用随机:" subscribeSalt
            showStatus=
        fi

        if [[ -z "${subscribeSalt}" ]]; then
            subscribeSalt=$(initRandomSalt)
        fi
        echoContent yellow "\n ---> Salt: ${subscribeSalt}"

        echo "${subscribeSalt}" >${V2RAY_AGENT_BASE}/subscribe_local/subscribeSalt

        rm -rf ${V2RAY_AGENT_BASE}/subscribe/default/*
        rm -rf ${V2RAY_AGENT_BASE}/subscribe/clashMeta/*
        rm -rf ${V2RAY_AGENT_BASE}/subscribe_local/default/*
        rm -rf ${V2RAY_AGENT_BASE}/subscribe_local/clashMeta/*
        rm -rf ${V2RAY_AGENT_BASE}/subscribe_local/sing-box/*
        showAccounts >/dev/null
        if [[ -n $(ls ${V2RAY_AGENT_BASE}/subscribe_local/default/) ]]; then
            if [[ -f "${V2RAY_AGENT_BASE}/subscribe_remote/remoteSubscribeUrl" && -n $(cat "${V2RAY_AGENT_BASE}/subscribe_remote/remoteSubscribeUrl") ]]; then
                if [[ -z "${renewSalt}" ]]; then
                    read -r -e -p "读取到其他订阅，是否更新？[y/n]" updateOtherSubscribeStatus
                else
                    updateOtherSubscribeStatus=y
                fi
            fi
            local subscribePortLocal="${subscribePort}"
            find ${V2RAY_AGENT_BASE}/subscribe_local/default/* | while read -r email; do
                email=$(echo "${email}" | awk -F "[d][e][f][a][u][l][t][/]" '{print $2}')

                local emailMd5=
                emailMd5=$(echo -n "${email}${subscribeSalt}"$'\n' | md5sum | awk '{print $1}')

                cat "${V2RAY_AGENT_BASE}/subscribe_local/default/${email}" >>"${V2RAY_AGENT_BASE}/subscribe/default/${emailMd5}"
                if [[ "${updateOtherSubscribeStatus}" == "y" ]]; then
                    updateRemoteSubscribe "${emailMd5}" "${email}"
                fi
                local base64Result
                base64Result=$(base64 -w 0 "${V2RAY_AGENT_BASE}/subscribe/default/${emailMd5}")
                echo "${base64Result}" >"${V2RAY_AGENT_BASE}/subscribe/default/${emailMd5}"
                echoContent yellow "--------------------------------------------------------------"
                local currentDomain=${currentHost}

                if [[ -n "${currentDefaultPort}" && "${currentDefaultPort}" != "443" ]]; then
                    currentDomain="${currentHost}:${currentDefaultPort}"
                fi
                if [[ -n "${subscribePortLocal}" ]]; then
                    if [[ "${subscribeType}" == "http" ]]; then
                        currentDomain="$(getPublicIP):${subscribePort}"
                    else
                        local _subHost="${subscribeDomain:-${currentHost}}"
                        currentDomain="${_subHost}:${subscribePort}"
                    fi
                fi
                if [[ -z "${showStatus}" ]]; then
                    echoContent skyBlue "\n----------默认订阅----------\n"
                    echoContent green "email:${email}\n"
                    echoContent yellow "url:${subscribeType}://${currentDomain}/s/default/${emailMd5}\n"
                    echoContent yellow "在线二维码:https://api.qrserver.com/v1/create-qr-code/?size=400x400&data=${subscribeType}://${currentDomain}/s/default/${emailMd5}\n"
                    if [[ "${release}" != "alpine" ]]; then
                        echo "${subscribeType}://${currentDomain}/s/default/${emailMd5}" | qrencode -s 10 -m 1 -t UTF8
                    fi

                    # clashMeta
                    if [[ -f "${V2RAY_AGENT_BASE}/subscribe_local/clashMeta/${email}" ]]; then

                        cat "${V2RAY_AGENT_BASE}/subscribe_local/clashMeta/${email}" >>"${V2RAY_AGENT_BASE}/subscribe/clashMeta/${emailMd5}"

                        sed -i '1i\proxies:' "${V2RAY_AGENT_BASE}/subscribe/clashMeta/${emailMd5}"

                        local clashProxyUrl="${subscribeType}://${currentDomain}/s/clashMeta/${emailMd5}"
                        clashMetaConfig "${clashProxyUrl}" "${emailMd5}"
                        echoContent skyBlue "\n----------clashMeta订阅----------\n"
                        echoContent yellow "url:${subscribeType}://${currentDomain}/s/clashMetaProfiles/${emailMd5}\n"
                        echoContent yellow "在线二维码:https://api.qrserver.com/v1/create-qr-code/?size=400x400&data=${subscribeType}://${currentDomain}/s/clashMetaProfiles/${emailMd5}\n"
                        if [[ "${release}" != "alpine" ]]; then
                            echo "${subscribeType}://${currentDomain}/s/clashMetaProfiles/${emailMd5}" | qrencode -s 10 -m 1 -t UTF8
                        fi

                    fi
                    # sing-box
                    if [[ -f "${V2RAY_AGENT_BASE}/subscribe_local/sing-box/${email}" ]]; then
                        cp "${V2RAY_AGENT_BASE}/subscribe_local/sing-box/${email}" "${V2RAY_AGENT_BASE}/subscribe/sing-box_profiles/${emailMd5}"

                        echoContent skyBlue " ---> 下载 sing-box 通用配置文件"
                        if [[ "${release}" == "alpine" ]]; then
                            wget -O "${V2RAY_AGENT_BASE}/subscribe/sing-box/${emailMd5}" -q "https://raw.githubusercontent.com/kzb12580/v2ray-agent/master/documents/sing-box.json"
                        else
                            wget -O "${V2RAY_AGENT_BASE}/subscribe/sing-box/${emailMd5}" -q "${wgetShowProgressStatus}" "https://raw.githubusercontent.com/kzb12580/v2ray-agent/master/documents/sing-box.json"
                        fi

                        jq ".outbounds=$(jq ".outbounds|map(if has(\"outbounds\") then .outbounds += $(jq ".|map(.tag)" "${V2RAY_AGENT_BASE}/subscribe_local/sing-box/${email}") else . end)" "${V2RAY_AGENT_BASE}/subscribe/sing-box/${emailMd5}")" "${V2RAY_AGENT_BASE}/subscribe/sing-box/${emailMd5}" >"${V2RAY_AGENT_BASE}/subscribe/sing-box/${emailMd5}_tmp" && mv "${V2RAY_AGENT_BASE}/subscribe/sing-box/${emailMd5}_tmp" "${V2RAY_AGENT_BASE}/subscribe/sing-box/${emailMd5}"
                        jq ".outbounds += $(jq '.' "${V2RAY_AGENT_BASE}/subscribe_local/sing-box/${email}")" "${V2RAY_AGENT_BASE}/subscribe/sing-box/${emailMd5}" >"${V2RAY_AGENT_BASE}/subscribe/sing-box/${emailMd5}_tmp" && mv "${V2RAY_AGENT_BASE}/subscribe/sing-box/${emailMd5}_tmp" "${V2RAY_AGENT_BASE}/subscribe/sing-box/${emailMd5}"

                        echoContent skyBlue "\n----------sing-box订阅----------\n"
                        echoContent yellow "url:${subscribeType}://${currentDomain}/s/sing-box/${emailMd5}\n"
                        echoContent yellow "在线二维码:https://api.qrserver.com/v1/create-qr-code/?size=400x400&data=${subscribeType}://${currentDomain}/s/sing-box/${emailMd5}\n"
                        if [[ "${release}" != "alpine" ]]; then
                            echo "${subscribeType}://${currentDomain}/s/sing-box/${emailMd5}" | qrencode -s 10 -m 1 -t UTF8
                        fi

                    fi

                    echoContent skyBlue "--------------------------------------------------------------"
                else
                    echoContent green " ---> email:${email}，订阅已更新，请使用客户端重新拉取"
                fi

            done
        fi
    else
        echoContent red " ---> 未安装伪装站点，无法使用订阅服务"
    fi
}

# 更新远程订阅
updateRemoteSubscribe() {

    local emailMD5=$1
    local email=$2
    while read -r line; do
        local subscribeType=
        subscribeType="https"

        local serverAlias=
        serverAlias=$(echo "${line}" | awk -F "[:]" '{print $3}')

        local remoteUrl=
        remoteUrl=$(echo "${line}" | awk -F "[:]" '{print $1":"$2}')

        local subscribeTypeRemote=
        subscribeTypeRemote=$(echo "${line}" | awk -F "[:]" '{print $4}')

        if [[ -n "${subscribeTypeRemote}" ]]; then
            subscribeType="${subscribeTypeRemote}"
        fi
        local clashMetaProxies=

        clashMetaProxies=$(curl -s "${subscribeType}://${remoteUrl}/s/clashMeta/${emailMD5}" | sed '/proxies:/d' | sed "s/\"${email}/\"${email}_${serverAlias}/g")

        if ! echo "${clashMetaProxies}" | grep -q "nginx" && [[ -n "${clashMetaProxies}" ]]; then
            echo "${clashMetaProxies}" >>"${V2RAY_AGENT_BASE}/subscribe/clashMeta/${emailMD5}"
            echoContent green " ---> clashMeta订阅 ${remoteUrl}:${email} 更新成功"
        else
            echoContent red " ---> clashMeta订阅 ${remoteUrl}:${email}不存在"
        fi

        local default=
        default=$(curl -s "${subscribeType}://${remoteUrl}/s/default/${emailMD5}")

        if ! echo "${default}" | grep -q "nginx" && [[ -n "${default}" ]]; then
            default=$(echo "${default}" | base64 -d | sed "s/#${email}/#${email}_${serverAlias}/g")
            echo "${default}" >>"${V2RAY_AGENT_BASE}/subscribe/default/${emailMD5}"

            echoContent green " ---> 通用订阅 ${remoteUrl}:${email} 更新成功"
        else
            echoContent red " ---> 通用订阅 ${remoteUrl}:${email} 不存在"
        fi

        local singBoxSubscribe=
        singBoxSubscribe=$(curl -s "${subscribeType}://${remoteUrl}/s/sing-box_profiles/${emailMD5}")

        if ! echo "${singBoxSubscribe}" | grep -q "nginx" && [[ -n "${singBoxSubscribe}" ]]; then
            singBoxSubscribe=${singBoxSubscribe//tag\": \"${email}/tag\": \"${email}_${serverAlias}}
            singBoxSubscribe=$(jq ". +=${singBoxSubscribe}" "${V2RAY_AGENT_BASE}/subscribe_local/sing-box/${email}")
            echo "${singBoxSubscribe}" | jq . >"${V2RAY_AGENT_BASE}/subscribe_local/sing-box/${email}"

            echoContent green " ---> 通用订阅 ${remoteUrl}:${email} 更新成功"
        else
            echoContent red " ---> 通用订阅 ${remoteUrl}:${email} 不存在"
        fi

    done < <(grep -v '^$' <"${V2RAY_AGENT_BASE}/subscribe_remote/remoteSubscribeUrl")
}

# 切换alpn
switchAlpn() {
    echoContent skyBlue "\n功能 1/${totalProgress} : 切换alpn"
    if [[ -z ${currentAlpn} ]]; then
        echoContent red " ---> 无法读取alpn，请检查是否安装"
        exit 0
    fi

    echoContent red "\n=============================================================="
    echoContent green "当前alpn首位为:${currentAlpn}"
    echoContent yellow "  1.当http/1.1首位时，trojan可用，gRPC部分客户端可用【客户端支持手动选择alpn的可用】"
    echoContent yellow "  2.当h2首位时，gRPC可用，trojan部分客户端可用【客户端支持手动选择alpn的可用】"
    echoContent yellow "  3.如客户端不支持手动更换alpn，建议使用此功能更改服务端alpn顺序，来使用相应的协议"
    echoContent red "=============================================================="

    if [[ "${currentAlpn}" == "http/1.1" ]]; then
        echoContent yellow "1.切换alpn h2 首位"
    elif [[ "${currentAlpn}" == "h2" ]]; then
        echoContent yellow "1.切换alpn http/1.1 首位"
    else
        echoContent red '不符合'
    fi

    echoContent red "=============================================================="

    read -r -e -p "请选择:" selectSwitchAlpnType
    if [[ "${selectSwitchAlpnType}" == "1" && "${currentAlpn}" == "http/1.1" ]]; then

        local frontingTypeJSON
        frontingTypeJSON=$(jq -r ".inbounds[0].streamSettings.tlsSettings.alpn = [\"h2\",\"http/1.1\"]" ${configPath}${frontingType}.json)
        echo "${frontingTypeJSON}" | jq . >${configPath}${frontingType}.json

    elif [[ "${selectSwitchAlpnType}" == "1" && "${currentAlpn}" == "h2" ]]; then
        local frontingTypeJSON
        frontingTypeJSON=$(jq -r ".inbounds[0].streamSettings.tlsSettings.alpn =[\"http/1.1\",\"h2\"]" ${configPath}${frontingType}.json)
        echo "${frontingTypeJSON}" | jq . >${configPath}${frontingType}.json
    else
        echoContent red " ---> 选择错误"
        exit 0
    fi
    reloadCore
}

# 初始化realityKey
initRealityKey() {
    echoContent skyBlue "\n生成Reality key\n"

    # 生成随机short_id（每次安装不同）
    realityShortId=$(generateRandomShortId)
    echoContent green "随机short_id: ${realityShortId}"

    if [[ -n "${currentRealityPublicKey}" && -z "${lastInstallationConfig}" ]]; then
        read -r -e -p "读取到上次安装记录，是否使用上次安装时的PublicKey/PrivateKey ？[y/n]:" historyKeyStatus
        if [[ "${historyKeyStatus}" == "y" ]]; then
            realityPrivateKey=${currentRealityPrivateKey}
            realityPublicKey=${currentRealityPublicKey}
        fi
    elif [[ -n "${currentRealityPublicKey}" && -n "${lastInstallationConfig}" ]]; then
        realityPrivateKey=${currentRealityPrivateKey}
        realityPublicKey=${currentRealityPublicKey}
    fi
    if [[ -z "${realityPrivateKey}" ]]; then
        if [[ "${selectCoreType}" == "2" || "${coreInstallType}" == "2" ]]; then
            realityX25519Key=$(${V2RAY_AGENT_BASE}/sing-box/sing-box generate reality-keypair)
            realityPrivateKey=$(printf '%s\n' "${realityX25519Key}" | awk -F': ' '/^(PrivateKey|Private key):/{print $2; exit}' | tr -d '[:space:]')
            realityPublicKey=$(printf '%s\n' "${realityX25519Key}" | awk -F': ' '/^(PublicKey|Public key):/{print $2; exit}' | tr -d '[:space:]')
            mkdir -p "${V2RAY_AGENT_BASE}/sing-box/conf/config"
            echo "publicKey:${realityPublicKey}" >"${V2RAY_AGENT_BASE}/sing-box/conf/config/reality_key"
        else
            local _rkAttempt=0
            while [[ -z "${realityPrivateKey}" ]] && ((_rkAttempt < 3)); do
                _rkAttempt=$((_rkAttempt + 1))
                read -r -e -p "请输入Private Key[回车自动生成]:" historyPrivateKey
                if [[ -n "${historyPrivateKey}" ]]; then
                    realityX25519Key=$(${V2RAY_AGENT_BASE}/xray/xray x25519 -i "${historyPrivateKey}")
                else
                    realityX25519Key=$(${V2RAY_AGENT_BASE}/xray/xray x25519)
                fi
                # 兼容 Xray v26 (PrivateKey:/Password (PublicKey):)、v25 (Password:) 与旧版 (Private key:/Public key:)
                realityPrivateKey=$(printf '%s\n' "${realityX25519Key}" | awk -F': ' '/^(PrivateKey|Private key):/{print $2; exit}' | tr -d '[:space:]')
                realityPublicKey=$(printf '%s\n' "${realityX25519Key}" | awk -F': ' '/^(Password \(PublicKey\)|Password|PublicKey|Public key):/{print $2; exit}' | tr -d '[:space:]')
                if [[ -z "${realityPrivateKey}" || -z "${realityPublicKey}" ]]; then
                    echoContent red "输入的Private Key不合法或解析失败（第 ${_rkAttempt}/3 次）"
                    realityPrivateKey=""
                    realityPublicKey=""
                fi
            done
            if [[ -z "${realityPrivateKey}" ]]; then
                echoContent red " ---> 生成/解析 Reality 密钥失败，已退出"
                return 1
            fi
            mkdir -p "${V2RAY_AGENT_BASE}/reality"
            echo "${realityPrivateKey}" > "${V2RAY_AGENT_BASE}/reality/private_key"
            chmod 600 "${V2RAY_AGENT_BASE}/reality/private_key"
            echoContent green "\n privateKey: 已保存到 ${V2RAY_AGENT_BASE}/reality/private_key (权限600)"
            echoContent green "\n publicKey:${realityPublicKey}"
        fi
    fi
}
# 初始化 mldsa65Seed
initRealityMldsa65() {
    echoContent skyBlue "\n生成Reality mldsa65\n"
    if ${V2RAY_AGENT_BASE}/xray/xray tls ping "${realityServerName}:${realityDomainPort}" 2>/dev/null | grep -q "X25519MLKEM768"; then
        length=$(${V2RAY_AGENT_BASE}/xray/xray tls ping "${realityServerName}:${realityDomainPort}" | grep "Certificate chain's total length:" | awk '{print $5}' | head -1)

        if [[ "${length}" =~ ^[0-9]+$ ]] && ((length > 3500)); then
            if [[ -n "${currentRealityMldsa65}" && -z "${lastInstallationConfig}" ]]; then
                read -r -e -p "读取到上次安装记录，是否使用上次安装时的Seed/Verify ？[y/n]:" historyMldsa65Status
                if [[ "${historyMldsa65Status}" == "y" ]]; then
                    realityMldsa65Seed=${currentRealityMldsa65Seed}
                    realityMldsa65Verify=${currentRealityMldsa65Verify}
                fi
            elif [[ -n "${currentRealityMldsa65Seed}" && -n "${lastInstallationConfig}" ]]; then
                realityMldsa65Seed=${currentRealityMldsa65Seed}
                realityMldsa65Verify=${currentRealityMldsa65Verify}
            fi
            if [[ -z "${realityMldsa65Seed}" ]]; then
                #        if [[ "${selectCoreType}" == "2" || "${coreInstallType}" == "2" ]]; then
                #            realityX25519Key=$(${V2RAY_AGENT_BASE}/sing-box/sing-box generate reality-keypair)
                #            realityPrivateKey=$(echo "${realityX25519Key}" | head -1 | awk '{print $2}')
                #            realityPublicKey=$(echo "${realityX25519Key}" | tail -n 1 | awk '{print $2}')
                #            echo "publicKey:${realityPublicKey}" >${V2RAY_AGENT_BASE}/sing-box/conf/config/reality_key
                #        else
                realityMldsa65=$(${V2RAY_AGENT_BASE}/xray/xray mldsa65)
                realityMldsa65Seed=$(echo "${realityMldsa65}" | head -1 | awk '{print $2}')
                realityMldsa65Verify=$(echo "${realityMldsa65}" | tail -n 1 | awk '{print $2}')
                #        fi
            fi
            #    echoContent green "\n Seed:${realityMldsa65Seed}"
            #    echoContent green "\n Verify:${realityMldsa65Verify}"
        else
            echoContent green " 目标域名支持X25519MLKEM768，但是证书的长度不足，忽略ML-DSA-65。"
        fi
    else
        echoContent green " 目标域名不支持X25519MLKEM768，忽略ML-DSA-65。"
    fi
}
# 检查reality域名是否符合
# 初始化客户端可用的ServersName
initRealityClientServersName() {
    local realityDestDomainList=
    if [[ "${coreInstallType}" == "1" || "${selectCoreType}" == "1" ]]; then
        realityDestDomainList="download-installer.cdn.mozilla.net,addons.mozilla.org,s0.awsstatic.com,d1.awsstatic.com,images-na.ssl-images-amazon.com,m.media-amazon.com,player.live-video.net,one-piece.com,lol.secure.dyn.riotcdn.net,www.lovelive-anime.jp,academy.nvidia.com,dl.google.com,www.google-analytics.com,www.caltech.edu,www.calstatela.edu,www.suny.edu,www.suffolk.edu,www.python.org,vuejs-jp.org,vuejs.org,zh-hk.vuejs.org,react.dev,www.java.com,www.oracle.com,www.mysql.com,www.mongodb.com,redis.io,cname.vercel-dns.com,vercel-dns.com,www.swift.com,academy.nvidia.com,www.swift.com,www.cisco.com,www.asus.com,www.samsung.com,www.amd.com,www.umcg.nl,www.fom-international.com,www.u-can.co.jp,github.io"
    elif [[ "${coreInstallType}" == "2" || "${selectCoreType}" == "2" ]]; then
        realityDestDomainList="download-installer.cdn.mozilla.net,addons.mozilla.org,s0.awsstatic.com,d1.awsstatic.com,images-na.ssl-images-amazon.com,m.media-amazon.com,player.live-video.net,one-piece.com,lol.secure.dyn.riotcdn.net,www.lovelive-anime.jp,academy.nvidia.com,dl.google.com,www.google-analytics.com,www.python.org,vuejs-jp.org,vuejs.org,zh-hk.vuejs.org,react.dev,www.java.com,www.oracle.com,www.mysql.com,www.mongodb.com,cname.vercel-dns.com,vercel-dns.com,www.swift.com,academy.nvidia.com,www.swift.com,www.cisco.com,www.asus.com,www.samsung.com,www.amd.com,www.fom-international.com,github.io"
    fi
    if [[ -n "${realityServerName}" && -z "${lastInstallationConfig}" ]]; then
        if echo ${realityDestDomainList} | grep -q "${realityServerName}"; then
            read -r -e -p "读取到上次安装设置的Reality域名，是否使用？[y/n]:" realityServerNameStatus
            if [[ "${realityServerNameStatus}" != "y" ]]; then
                realityServerName=
                realityDomainPort=
            fi
        else
            realityServerName=
            realityDomainPort=
        fi
    elif [[ -n "${realityServerName}" && -n "${lastInstallationConfig}" ]]; then
        realityServerName=
        realityDomainPort=
    fi

    if [[ -z "${realityServerName}" ]]; then
        _readCertMode
        if [[ -n "${domain}" && "${certMode}" != "selfsigned" ]]; then
            echo
            read -r -e -p "是否使用 ${domain} 此域名作为Reality目标域名 ？[y/n]:" realityServerNameCurrentDomainStatus
            if [[ "${realityServerNameCurrentDomainStatus}" == "y" ]]; then
                realityServerName="${domain}"
                if [[ "${selectCoreType}" == "1" ]]; then
                    if [[ -z "${subscribePort}" ]]; then
                        echo
                        installSubscribe
                        readNginxSubscribe
                        realityDomainPort="${subscribePort}"
                    else
                        realityDomainPort="${subscribePort}"
                    fi
                fi
                if [[ "${selectCoreType}" == "2" ]]; then
                    if [[ -z "${subscribePort}" ]]; then
                        echo
                        installSubscribe
                        readNginxSubscribe
                        realityDomainPort="${subscribePort}"
                    else
                        realityDomainPort="${subscribePort}"
                    fi
                fi
            fi
        fi
        if [[ -z "${realityServerName}" ]]; then
            realityDomainPort=443
            echoContent skyBlue "\n================ 配置客户端可用的serverNames ===============\n"
            echoContent yellow "#注意事项"
            echoContent green "Reality目标可用域名列表：https://www.v2ray-agent.com/archives/1689439383686#heading-3\n"
            echoContent yellow "录入示例:addons.mozilla.org:443\n"
            read -r -e -p "请输入目标域名，[回车]随机域名，默认端口443:" realityServerName
            if [[ -z "${realityServerName}" ]]; then
                count=$(echo ${realityDestDomainList} | awk -F',' '{print NF}')
                randomNum=$(randomNum 1 "${count}")

                realityServerName=$(echo "${realityDestDomainList}" | awk -F ',' -v randomNum="$randomNum" '{print $randomNum}')
            fi
            if echo "${realityServerName}" | grep -q ":"; then
                realityDomainPort=$(echo "${realityServerName}" | awk -F "[:]" '{print $2}')
                realityServerName=$(echo "${realityServerName}" | awk -F "[:]" '{print $1}')
            fi
        fi
    fi

    echoContent yellow "\n ---> 客户端可用域名: ${realityServerName}:${realityDomainPort}\n"
}
# 初始化reality端口
initXrayRealityPort() {
    if [[ -n "${xrayVLESSRealityPort}" && -z "${lastInstallationConfig}" ]]; then
        read -r -e -p "读取到上次安装记录(${xrayVLESSRealityPort})，是否使用？[y/n]:" historyRealityPortStatus
        if [[ "${historyRealityPortStatus}" == "y" ]]; then
            realityPort="${xrayVLESSRealityPort}"
            allowPort "${realityPort}"
            echoContent yellow "\n ---> 端口: ${realityPort}"
            return 0
        fi
    elif [[ -n "${xrayVLESSRealityPort}" && -n "${lastInstallationConfig}" ]]; then
        realityPort="${xrayVLESSRealityPort}"
        allowPort "${realityPort}"
        echoContent yellow "\n ---> 端口: ${realityPort}"
        return 0
    fi

    realityPort=
    while true; do
        echoContent yellow "请输入Reality端口[回车自动分配空闲端口]"
        read -r -e -p "端口:" realityPort
        if [[ -z "${realityPort}" ]]; then
            realityPort="$(_gen_unique_port)" || return 1
            break
        fi
        if ! [[ "${realityPort}" =~ ^[0-9]+$ ]] || ((realityPort < 1 || realityPort > 65535)); then
            echoContent red " ---> 端口格式错误，请输入 1-65535 之间的数字"
            realityPort=
            continue
        fi
        if [[ "${xrayVLESSRealityPort}" != "${realityPort}" ]] && _isPortInUse "${realityPort}"; then
            echoContent red " ---> 端口 ${realityPort} 已被占用，请更换"
            realityPort=
            continue
        fi
        break
    done
    _allocated_ports+=("${realityPort}")
    allowPort "${realityPort}"
    echoContent yellow "\n ---> 端口: ${realityPort}"
}
# 初始化XHTTP端口
initXrayXHTTPort() {
    if [[ -n "${xrayVLESSRealityXHTTPort}" && -z "${lastInstallationConfig}" ]]; then
        read -r -e -p "读取到上次安装记录，是否使用上次安装时的端口 ？[y/n]:" historyXHTTPortStatus
        if [[ "${historyXHTTPortStatus}" == "y" ]]; then
            xHTTPort=${xrayVLESSRealityXHTTPort}
        fi
    elif [[ -n "${xrayVLESSRealityXHTTPort}" && -n "${lastInstallationConfig}" ]]; then
        xHTTPort=${xrayVLESSRealityXHTTPort}
    fi

    if [[ -z "${xHTTPort}" ]]; then

        echoContent yellow "请输入端口[回车随机10000-30000]"
        read -r -e -p "端口:" xHTTPort
        if [[ -z "${xHTTPort}" ]]; then
            xHTTPort=$((RANDOM % 20001 + 10000))
        fi
        # 端口范围验证
        if ! echo "${xHTTPort}" | grep -qE '^[0-9]+$' || [[ "${xHTTPort}" -lt 1 || "${xHTTPort}" -gt 65535 ]]; then
            echoContent red " ---> 端口格式错误，请输入1-65535之间的数字"
            initXrayXHTTPort
            return
        fi
        if [[ -n "${xHTTPort}" && "${xrayVLESSRealityXHTTPort}" == "${xHTTPort}" ]]; then
            handleXray stop
        else
            checkPort "${xHTTPort}"
        fi
    fi
    if [[ -z "${xHTTPort}" ]]; then
        initXrayXHTTPort
    else
        allowPort "${xHTTPort}"
        allowPort "${xHTTPort}" "udp"
        echoContent yellow "\n ---> 端口: ${xHTTPort}"
    fi
}

# reality管理
manageReality() {
    readInstallProtocolType
    readConfigHostPathUUID
    readCustomPort
    readSingBoxConfig

    if [[ "${currentInstallProtocolType}" != *,7,* ]] || [[ -z "${coreInstallType}" ]]; then
        echoContent red "\n ---> 请先安装Reality协议，参考教程 https://www.v2ray-agent.com/archives/1680104902581#heading-11"
        exit 0
    fi

    if [[ "${coreInstallType}" == "1" ]]; then
        selectCustomInstallType=",7,"
        initXrayConfig custom 1 true
    elif [[ "${coreInstallType}" == "2" ]]; then
        selectCustomInstallType=",7,"
        initSingBoxConfig custom 1 true
    fi

    reloadCore
    subscribe false
}

# 安装reality scanner
_getRealityScannerBin() {
    local arch
    arch="$(uname -m)"
    case "${arch}" in
        x86_64|amd64) echo "RealiTLScanner-linux-amd64" ;;
        aarch64|arm64) echo "RealiTLScanner-linux-arm64" ;;
        *) echo "" ;;
    esac
}

installRealityScanner() {
    local binName
    binName="$(_getRealityScannerBin)"
    if [[ -z "${binName}" ]]; then
        echoContent red " ---> RealiTLScanner 暂不支持当前架构: $(uname -m)"
        return 1
    fi
    mkdir -p "${V2RAY_AGENT_BASE}/xray/reality_scan"
    if [[ ! -f "${V2RAY_AGENT_BASE}/xray/reality_scan/${binName}" ]]; then
        version=$(curl -s https://api.github.com/repos/XTLS/RealiTLScanner/releases/latest | jq -r '.tag_name')
        wget -q -O "${V2RAY_AGENT_BASE}/xray/reality_scan/${binName}" "https://github.com/XTLS/RealiTLScanner/releases/download/${version}/${binName}"
        chmod 755 "${V2RAY_AGENT_BASE}/xray/reality_scan/${binName}"
    fi
}
# reality scanner
realityScanner() {
    echoContent skyBlue "\n进度 1/1 : 扫描Reality域名"
    echoContent red "\n=============================================================="
    echoContent yellow "# 注意事项"
    echoContent yellow "扫描完成后，请自行检查扫描网站结果内容是否合规，需个人承担风险"
    echoContent red "某些IDC不允许扫描操作，比如搬瓦工，其中风险请自行承担\n"
    echoContent yellow "1.扫描IPv4"
    echoContent yellow "2.扫描IPv6"
    echoContent red "=============================================================="
    read -r -e -p "请选择:" realityScannerStatus
    local type=
    if [[ "${realityScannerStatus}" == "1" ]]; then
        type=4
    elif [[ "${realityScannerStatus}" == "2" ]]; then
        type=6
    fi

    read -r -e -p "某些IDC不允许扫描操作，比如搬瓦工，其中风险请自行承担，是否继续？[y/n]:" scanStatus

    if [[ "${scanStatus}" != "y" ]]; then
        exit 0
    fi

    publicIP=$(getPublicIP "${type}")
    echoContent yellow "IP:${publicIP}"
    if [[ -z "${publicIP}" ]]; then
        echoContent red " ---> 无法获取IP"
        exit 0
    fi

    read -r -e -p "IP是否正确？[y/n]:" ipStatus
    if [[ "${ipStatus}" == "y" ]]; then
        echoContent yellow "结果存储在 ${V2RAY_AGENT_BASE}/xray/reality_scan/result.log 文件中\n"
        local _scanBin; _scanBin="$(_getRealityScannerBin)"
        if [[ -z "${_scanBin}" ]] || [[ ! -x "${V2RAY_AGENT_BASE}/xray/reality_scan/${_scanBin}" ]]; then
            installRealityScanner || return 1
            _scanBin="$(_getRealityScannerBin)"
        fi
        "${V2RAY_AGENT_BASE}/xray/reality_scan/${_scanBin}" -addr "${publicIP}" | tee "${V2RAY_AGENT_BASE}/xray/reality_scan/result.log"
    else
        echoContent red " ---> 无法读取正确IP"
    fi
}
# hysteria管理
manageHysteria() {
    readInstallType
    readInstallProtocolType
    readSingBoxConfig
    echoContent skyBlue "\n进度  1/1 : Hysteria2 管理"
    echoContent red "\n=============================================================="
    local hysteria2Status=
    if [[ -n "${singBoxConfigPath}" ]] && [[ -f "${V2RAY_AGENT_BASE}/sing-box/conf/config/06_hysteria2_inbounds.json" ]]; then
        echoContent yellow "依赖第三方sing-box\n"
        echoContent yellow "1.重新安装"
        echoContent yellow "2.卸载"
        echoContent yellow "3.端口跳跃管理"
        hysteria2Status=true
    else
        echoContent yellow "依赖sing-box内核\n"
        echoContent yellow "1.安装"
    fi

    echoContent red "=============================================================="
    read -r -e -p "请选择:" installHysteria2Status
    if [[ "${installHysteria2Status}" == "1" ]]; then
        singBoxHysteria2Install
    elif [[ "${installHysteria2Status}" == "2" && "${hysteria2Status}" == "true" ]]; then
        unInstallSingBox hysteria2
    elif [[ "${installHysteria2Status}" == "3" && "${hysteria2Status}" == "true" ]]; then
        portHoppingMenu hysteria2
    fi
}

# tuic管理
manageTuic() {
    readInstallType
    readInstallProtocolType
    readSingBoxConfig
    echoContent skyBlue "\n进度  1/1 : Tuic管理"
    echoContent red "\n=============================================================="
    local tuicStatus=
    if [[ -n "${singBoxConfigPath}" ]] && [[ -f "${V2RAY_AGENT_BASE}/sing-box/conf/config/09_tuic_inbounds.json" ]]; then
        echoContent yellow "依赖sing-box内核\n"
        echoContent yellow "1.重新安装"
        echoContent yellow "2.卸载"
        echoContent yellow "3.端口跳跃管理"
        tuicStatus=true
    else
        echoContent yellow "依赖sing-box内核\n"
        echoContent yellow "1.安装"
    fi

    echoContent red "=============================================================="
    read -r -e -p "请选择:" installTuicStatus
    if [[ "${installTuicStatus}" == "1" ]]; then
        singBoxTuicInstall
    elif [[ "${installTuicStatus}" == "2" && "${tuicStatus}" == "true" ]]; then
        unInstallSingBox tuic
    elif [[ "${installTuicStatus}" == "3" && "${tuicStatus}" == "true" ]]; then
        portHoppingMenu tuic
    fi
}
# sing-box log日志
singBoxLog() {
    cat <<EOF >${V2RAY_AGENT_BASE}/sing-box/conf/config/log.json
{
  "log": {
    "disabled": $1,
    "level": "debug",
    "output": "${V2RAY_AGENT_BASE}/sing-box/conf/box.log",
    "timestamp": true
  }
}
EOF

    handleSingBox stop
    handleSingBox start
}

# sing-box 版本管理
singBoxVersionManageMenu() {
    echoContent skyBlue "\n进度  $1/${totalProgress} : sing-box 版本管理"
    if [[ -z "${singBoxConfigPath}" ]]; then
        echoContent red " ---> 没有检测到安装程序，请执行脚本安装内容"
        menu
        exit 0
    fi
    echoContent red "\n=============================================================="
    echoContent yellow "1.升级 sing-box"
    echoContent yellow "2.关闭 sing-box"
    echoContent yellow "3.打开 sing-box"
    echoContent yellow "4.重启 sing-box"
    echoContent yellow "=============================================================="
    local logStatus=
    if [[ -n "${singBoxConfigPath}" && -f "${singBoxConfigPath}log.json" && "$(jq -r .log.disabled "${singBoxConfigPath}log.json")" == "false" ]]; then
        echoContent yellow "5.关闭日志"
        logStatus=true
    else
        echoContent yellow "5.启用日志"
        logStatus=false
    fi

    echoContent yellow "6.查看日志"
    echoContent red "=============================================================="

    read -r -e -p "请选择:" selectSingBoxType
    if [[ ! -f "${singBoxConfigPath}../box.log" ]]; then
        touch "${singBoxConfigPath}../box.log" >/dev/null 2>&1
    fi
    if [[ "${selectSingBoxType}" == "1" ]]; then
        installSingBox 1
        handleSingBox stop
        handleSingBox start
    elif [[ "${selectSingBoxType}" == "2" ]]; then
        handleSingBox stop
    elif [[ "${selectSingBoxType}" == "3" ]]; then
        handleSingBox start
    elif [[ "${selectSingBoxType}" == "4" ]]; then
        handleSingBox stop
        handleSingBox start
    elif [[ "${selectSingBoxType}" == "5" ]]; then
        singBoxLog ${logStatus}
        if [[ "${logStatus}" == "false" ]]; then
            tail -f "${singBoxConfigPath}../box.log"
        fi
    elif [[ "${selectSingBoxType}" == "6" ]]; then
        tail -f "${singBoxConfigPath}../box.log"
    fi
}

# 主菜单
menu() {
    cd "$HOME" || exit
    echoContent red "\n=============================================================="
    echoContent green "作者：mack-a"
    echoContent green "当前版本：v3.8.0-lite"
    echoContent green "Github：https://github.com/kzb12580/v2ray-agent (based on mack-a/v2ray-agent)"
    echoContent green "描述：精简五协议版（自签/ACME双证书 + Argo临时/固定双隧道，免域名免Token一路回车即装）\c"
    showInstallStatus
    checkWgetShowProgress
    echoContent red "\n=============================================================="
    if [[ -n "${coreInstallType}" ]]; then
        echoContent yellow "1.重新安装"
    else
        echoContent yellow "1.安装"
    fi

    echoContent yellow "2.任意组合安装"
    echoContent yellow "3.一键无域名Reality"
    echoContent yellow "4.Hysteria2管理"
    echoContent yellow "5.REALITY管理"
    echoContent yellow "6.Tuic管理"

    echoContent skyBlue "-------------------------工具管理-----------------------------"
    echoContent yellow "7.用户管理"
    echoContent yellow "9.证书管理（自签/ACME切换）"
    echoContent yellow "10.CF Argo隧道管理（临时/固定）"
    echoContent yellow "11.分流工具"
    echoContent yellow "13.BT下载管理"
    echoContent yellow "14.IP配置管理"
    echoContent yellow "15.域名黑名单"
    echoContent skyBlue "-------------------------版本管理-----------------------------"
    echoContent yellow "16.core管理"
    echoContent yellow "17.更新脚本"
    echoContent yellow "18.安装BBR、DD脚本"
    echoContent skyBlue "-------------------------脚本管理-----------------------------"
    echoContent yellow "20.卸载脚本"
    echoContent red "=============================================================="
    mkdirTools
    aliasInstall
    read -r -e -p "请选择:" selectInstallType
    case ${selectInstallType} in
    1)
        selectCoreInstall
        ;;
    2)
        selectCoreInstall
        ;;
    3)
        selectCoreInstall
        ;;
    4)
        manageHysteria
        ;;
    5)
        manageReality 1
        ;;
    6)
        manageTuic
        ;;
    7)
        manageAccount 1
        ;;
    9)
        switchCertModeMenu
        ;;
    10)
        manageArgoMenu
        ;;
    11)
        routingToolsMenu 1
        ;;
    13)
        btTools 1
        ;;
    14)
        refreshIP
        ;;
    15)
        blacklist 1
        ;;
    16)
        coreVersionManageMenu 1
        ;;
    17)
        updateV2RayAgent 1
        ;;
    18)
        bbrInstall
        ;;
    20)
        unInstall 1
        ;;
    *)
        echoContent red " ---> 无效选项，请输入菜单中的编号"
        ;;
    esac
}
# uninstall别名（兼容上游调用）
unInstall() {
    echoContent red "\n=============================================================="
    echoContent yellow "确认卸载所有组件？[y/n]"
    read -r -e -p "请选择:" confirmUninstall
    if [[ "${confirmUninstall}" != "y" ]]; then
        echoContent yellow " ---> 已取消"
        return
    fi
    echoContent green " ---> 开始卸载..."
    systemctl stop sing-box xray nginx v2ray-agent-argo v2ray-agent-argo-fixed 2>/dev/null
    systemctl disable sing-box xray v2ray-agent-argo v2ray-agent-argo-fixed 2>/dev/null
    if [[ -n "${V2RAY_AGENT_BASE}" && "${V2RAY_AGENT_BASE}" != "/" ]]; then
        rm -rf "${V2RAY_AGENT_BASE}" 2>/dev/null
    fi
    rm -f /etc/systemd/system/sing-box.service /etc/systemd/system/xray.service /etc/systemd/system/v2ray-agent-argo.service /etc/systemd/system/v2ray-agent-argo-fixed.service 2>/dev/null
    rm -f /etc/nginx/conf.d/subscribe.conf /etc/nginx/conf.d/alone.conf 2>/dev/null
    echoContent yellow " ---> 已仅清理本脚本生成的 Nginx 配置（未卸载系统 Nginx，以免影响其他站点）"
    systemctl daemon-reload 2>/dev/null
    rm -f /root/install.sh /usr/bin/vasma /usr/sbin/vasma /usr/local/bin/vasma 2>/dev/null
    # 清理crontab中的相关任务
    crontab -l 2>/dev/null | grep -v "v2ray-agent\|acme.sh" | crontab - 2>/dev/null
    echoContent green " ---> 卸载完成"
}

# 已移除占位函数（伪装站管理 / CDN节点管理 / 添加新端口）；菜单 10 已升级为 manageArgoMenu


cronFunction
menu
