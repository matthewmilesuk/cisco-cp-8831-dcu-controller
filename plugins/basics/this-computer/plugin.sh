#!/bin/sh
# An example plugin, in plain shell. It works on a Mac and on Linux.
# Each line in is a message from the app. Each line out is one back.

disk=/

# Make text safe to put inside JSON quotes
safe() { printf '%s' "$1" | tr -d '\000-\037' | sed 's/\\/\\\\/g; s/"/\\"/g'; }

# The value of "name":"..." in a message
field() { printf '%s' "$2" | sed -n 's/.*"'"$1"'":"\([^"]*\)".*/\1/p' | sed 's/\\\//\//g'; }

address() {
    if [ "$(uname)" = Darwin ]; then
        card=$(route -n get default 2>/dev/null | awk '/interface:/ {print $2}')
        ip=$(ipconfig getifaddr "$card" 2>/dev/null)
    else
        card=$(ip route show default 2>/dev/null | awk '{print $5; exit}')
        ip=$(ip -4 addr show "$card" 2>/dev/null | awk '/inet / {sub("/.*", "", $2); print $2; exit}')
    fi
    printf '{"type":"page","page":"address","content":{"title":"%s","detail":"%s","big":"%s","lines":["%s"],"keys":["Refresh"]}}\n' \
        "$(safe "$(uname -n)")" "$(safe "$card")" "$(safe "${ip:-No network}")" "$(safe "$(uname -sr)")"
}

load() {
    if [ "$(uname)" = Darwin ]; then
        cores=$(sysctl -n hw.ncpu)
        busy=$(sysctl -n vm.loadavg | awk '{print $2}')
        memory=$(memory_pressure -Q 2>/dev/null | awk '/free percentage/ {print (100 - $NF) / 100}')
        where=$disk; [ "$disk" = / ] && where=/System/Volumes/Data
    else
        cores=$(getconf _NPROCESSORS_ONLN)
        busy=$(cut -d' ' -f1 /proc/loadavg)
        memory=$(awk '/MemTotal/ {t=$2} /MemAvailable/ {print (t - $2) / t}' /proc/meminfo)
        where=$disk
    fi
    cpu=$(awk "BEGIN {v = $busy / $cores; print (v > 1 ? 1 : v)}")
    full=$(df -P "$where" 2>/dev/null | awk 'NR == 2 {print $5 / 100}')
    up=$(uptime | sed 's/.*up *//; s/, *[0-9]* user.*//; s/  */ /g')
    printf '{"type":"page","page":"load","content":{"title":"%s","detail":"up %s","bars":[{"label":"CPU","value":%s},{"label":"Memory","value":%s},{"label":"Disk","value":%s}],"keys":["Refresh"]}}\n' \
        "$(safe "$(uname -n)")" "$(safe "$up")" "${cpu:-0}" "${memory:-0}" "${full:-0}"
}

while IFS= read -r message; do
    case $message in
        *'"type":"start"'*) chosen=$(field disk "$message"); disk=${chosen:-/} ;;
        *'"type":"stop"'*) exit 0 ;;
        *'"page":"address"'*) address ;;
        *'"page":"load"'*) load ;;
    esac
done
