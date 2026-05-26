#!/usr/bin/env bash
# 清空访问日志
# wget -P /tmp -N "https://raw.githubusercontent.com/mack-a/v2ray-agent/master/shell/empty_login_history.sh" && chmod 700 /tmp/empty_login_history.sh && /tmp/empty_login_history.sh

echo "=========================================="
echo "  警告: 此脚本将清空以下系统日志和历史记录:"
echo "  - /var/log/wtmp (登录成功记录)"
echo "  - /var/log/btmp (登录失败记录)"
echo "  - /var/log/lastlog (最后登录记录)"
echo "  - ~/.bash_history (命令历史)"
echo "  此操作不可逆，请确认后继续!"
echo "=========================================="
read -r -p "是否确认清空？[y/n]: " confirm
if [[ "${confirm}" != "y" ]]; then
    echo "已取消"
    exit 0
fi

echo "清空中"
echo > /var/log/wtmp
echo > /var/log/btmp
echo > /var/log/lastlog
echo > ~/.bash_history
echo "清空完毕"
echo "删除脚本"
rm -rf /tmp/empty_login_history.sh
history -c
echo "done"
