#!/bin/sh
# Shows which servers are up, in plain shell. Works on a Mac and on Linux.
# A web address is asked for a page, host:port is asked to connect, and a bare host is pinged.

set -f                      # a * in a name is only a *
here=$(mktemp -d) || exit 1
watcher=
view=0                      # 0 is all of them, otherwise the number of one

safe() { printf '%s' "$1" | tr -d '\000-\037' | sed 's/\\/\\\\/g; s/"/\\"/g'; }
field() { printf '%s' "$2" | sed -nE 's/.*"'"$1"'":"(([^"\\]|\\.)*)".*/\1/p' | awk '{gsub(/\\n/, "\n"); gsub(/\\\//, "/"); gsub(/\\"/, "\""); print}'; }
page() { printf '{"type":"page","page":"all","content":{%s}}\n' "$1"; }
trim() { printf '%s' "$1" | sed 's/^[[:space:]]*//; s/[[:space:]]*$//'; }
finish() { [ -n "$watcher" ] && kill "$watcher" 2>/dev/null; rm -rf "$here"; exit 0; }
trap finish TERM INT HUP

# Prints nothing if it answers, or a few words on what is wrong. How long it took goes in the file, if known.
problem() {
    : > "$2"
    case $1 in
        -*|*[!A-Za-z0-9.:/_~%?\&=+@,\#\[\]-]*|'') echo "Address not understood" ;;
        http://*|https://*)
            # -k because home servers often sign their own certificates, and nothing private is sent
            said=$(curl -ks -o /dev/null -m 8 -w '%{http_code} %{time_total}' "$1")
            case $? in
                0) code=${said%% *}
                   LC_ALL=C awk "BEGIN {printf \"%.0f\", ${said#* } * 1000}" > "$2"
                   [ "$code" -ge 500 ] && echo "Answers with error $code" ;;
                6) echo "Name not found" ;;
                7) echo "Refused the connection" ;;
                28) echo "No answer" ;;
                *) echo "Could not connect" ;;
            esac ;;
        *:*)
            if [ "$(uname)" = Darwin ]; then nc -z -G 4 -w 4 "${1%:*}" "${1##*:}" >/dev/null 2>&1
            else nc -z -w 4 "${1%:*}" "${1##*:}" >/dev/null 2>&1; fi || echo "Port ${1##*:} not answering" ;;
        *)
            if [ "$(uname)" = Darwin ]; then said=$(ping -c 1 -t 4 "$1" 2>&1)
            else said=$(LC_ALL=C ping -c 1 -W 4 "$1" 2>&1); fi && {
                printf '%s' "$said" | sed -nE 's/.*time=([0-9]+\.?[0-9]*).*/\1/p' | head -1 | tr -d '\n' > "$2"; return; }
            case $said in
                *ermitted*|*enied*|*"ping: sock"*) echo "Ping is not allowed here" ;;
                *resolve*|*"not known"*|*"name resolution"*) echo "Name not found" ;;
                *) echo "No answer to ping" ;;
            esac ;;
    esac
}

# Each server has four files: its name, its address, how long it took to answer, and how it is doing (state|since|why)
check() {
    address=$(cat "$here/$1.address")
    why=$(problem "$address" "$here/$1.ms")
    # One missed answer is not news. Ask again before saying so.
    if [ -n "$why" ]; then sleep 2; why=$(problem "$address" "$here/$1.ms"); fi
    state=ok; [ -n "$why" ] && state=bad
    was=; since=
    [ -f "$here/$1.state" ] && IFS='|' read -r was since old < "$here/$1.state"
    [ "$was" = "$state" ] || since=$(date '+%a %H:%M')
    printf '%s|%s|%s\n' "$state" "$since" "$why" > "$here/$1.new" && mv "$here/$1.new" "$here/$1.state"
}

down() { for n in 1 2 3 4 5 6 7 8 9; do [ -f "$here/$n.state" ] && grep -q '^bad' "$here/$n.state" && echo "$n"; done; }

announce() {
    now=$(down | tr '\n' ' ')
    [ "$now" = "$last" ] && return
    last=$now
    set -- $now
    case $# in
        0) echo '{"type":"alert","text":""}' ;;
        1) printf '{"type":"alert","text":"%s is down"}\n' "$(safe "$(cat "$here/$1.name")")" ;;
        *) printf '{"type":"alert","text":"%s servers down"}\n' "$#" ;;
    esac
}

watch() {
    last=
    while :; do
        for n in 1 2 3 4 5 6 7 8 9; do [ -f "$here/$n.address" ] && check "$n" & done
        wait
        date '+%H:%M' > "$here/checked"
        [ "$tell" = true ] && announce
        # Short naps, so that Check Now and stopping are quick
        for nap in $(awk "BEGIN {for (i = 0; i < $1; i++) print i}"); do
            [ -d "$here" ] || exit 0
            if [ -f "$here/now" ]; then rm -f "$here/now"; break; fi
            sleep 1
        done
    done
}

load() {
    n=0
    field servers "$1" > "$here/list"
    while IFS= read -r line || [ -n "$line" ]; do
        [ -n "$(trim "$line")" ] || continue
        [ $n -lt 9 ] || { echo '{"type":"log","text":"Only the first nine servers are shown"}'; break; }
        n=$((n + 1))
        # The first = splits it, as web addresses can have their own
        case $line in *=*) name=${line%%=*}; address=${line#*=} ;; *) name=$line; address=$line ;; esac
        trim "$name" > "$here/$n.name"
        trim "$address" > "$here/$n.address"
    done < "$here/list"
}

show_all() {
    if [ ! -f "$here/1.name" ]; then
        page '"title":"Servers","big":"None yet","lines":["Add them in Softkey, under Plugins"]'
        return
    fi
    tiles= count=0
    for n in 1 2 3 4 5 6 7 8 9; do
        [ -f "$here/$n.name" ] || break
        state=plain; [ -f "$here/$n.state" ] && IFS='|' read -r state since why < "$here/$n.state"
        ms=; [ "$state" = ok ] && ms=$(cat "$here/$n.ms" 2>/dev/null)
        tiles="$tiles{\"text\":\"$(safe "$(cat "$here/$n.name")")\",\"state\":\"$state\"${ms:+,\"ms\":$ms}},"
        count=$((count + 1))
    done
    bad=$(down | wc -l | tr -d ' ')
    if [ ! -f "$here/checked" ]; then detail=Checking; elif [ "$bad" = 0 ]; then detail="All up"; else detail="$bad of $count down"; fi
    page '"title":"Servers","detail":"'"$detail"'","tiles":['"${tiles%,}"'],"keys":["Check"]'
}

show_one() {
    state=; since=; why=
    [ -f "$here/$view.state" ] && IFS='|' read -r state since why < "$here/$view.state"
    case $state in ok) big=Up; why="Since $since" ;; bad) big=Down; why="$why, since $since" ;; *) big=Checking ;; esac
    page '"title":"'"$(safe "$(cat "$here/$view.name")")"'","detail":"'"$(cat "$here/checked" 2>/dev/null)"'","big":"'"$big"'","lines":["'"$(safe "$why")"'","'"$(safe "$(cat "$here/$view.address")")"'"],"keys":["Check","All"]'
}

show() { if [ "$view" = 0 ]; then show_all; else show_one; fi; }

while IFS= read -r message; do
    case $message in
        *'"type":"start"'*)
            load "$message"
            tell=$(field tell "$message")
            case $(field every "$message") in 30*) every=30 ;; 5*) every=300 ;; *) every=60 ;; esac
            if [ -f "$here/1.address" ]; then watch $every & watcher=$!; fi ;;
        *'"type":"stop"'*) finish ;;
        *'"type":"refresh"'*) show ;;
        *'"type":"key"'*)
            key=$(field key "$message")
            case $key in
                soft2) : > "$here/now"; rm -f "$here/checked" ;;
                soft3) view=0 ;;
                [1-9]) [ -f "$here/$key.name" ] && view=$key ;;
            esac
            show ;;
    esac
done
finish
