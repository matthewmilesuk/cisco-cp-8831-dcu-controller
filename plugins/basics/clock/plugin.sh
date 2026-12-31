#!/bin/sh
# Clock, timer, stopwatch and world clock, in plain shell. Works on a Mac and on Linux.

hours=24
cities=
digits=         # what has been typed into the timer, like a microwave: 130 is 1:30
left=0          # seconds left while the timer is paused
ends=           # when the running timer finishes
bell=           # the process waiting for it
rang=
started=        # when the stopwatch started
total=0         # seconds counted before that

safe() { printf '%s' "$1" | tr -d '\000-\037' | sed 's/\\/\\\\/g; s/"/\\"/g'; }
# The value of "name":"..." in a message, with its line breaks
field() { printf '%s' "$2" | sed -nE 's/.*"'"$1"'":"(([^"\\]|\\.)*)".*/\1/p' | awk '{gsub(/\\n/, "\n"); gsub(/\\\//, "/"); gsub(/\\"/, "\""); print}'; }
now() { date +%s; }
page() { printf '{"type":"page","page":"%s","content":{%s}}\n' "$1" "$2"; }
quiet() { [ -n "$bell" ] && kill "$bell" 2>/dev/null; bell=; }
finish() { quiet; exit 0; }
trap finish TERM INT HUP

# 3725 becomes 1:02:05
span() {
    if [ "$1" -ge 3600 ]; then printf '%d:%02d:%02d' $(($1 / 3600)) $(($1 / 60 % 60)) $(($1 % 60))
    else printf '%d:%02d' $(($1 / 60)) $(($1 % 60)); fi
}

# The time, as this app is set to show it. $1 adds seconds.
clock() {
    if [ "$hours" = 12 ]; then date "+%I:%M$1 %p" | sed 's/^0//'; else date "+%H:%M$1"; fi
}

typed() {
    padded=$(printf '%06d' "$(printf '%s' "${digits:-0}" | sed 's/^0*//; s/^$/0/')")
    h=${padded%????}; rest=${padded#??}; m=${rest%??}; s=${rest#??}
    echo $((${h#0} * 3600 + ${m#0} * 60 + ${s#0}))
}

show_timer() {
    if [ -n "$rang" ]; then
        page timer '"title":"Timer","big":"Time’s up","lines":["Finished at '"$rang"'"],"keys":["Clear"]'
    elif [ -n "$ends" ]; then
        rest=$((ends - $(now))); [ $rest -lt 0 ] && rest=0
        page timer '"title":"Timer","detail":"Running","big":"'"$(span $rest)"'","keys":["Pause","Clear"]'
    elif [ "$left" -gt 0 ]; then
        page timer '"title":"Timer","detail":"Paused","big":"'"$(span "$left")"'","keys":["Carry on","Clear"]'
    else
        page timer '"title":"Timer","detail":"Type a time","big":"'"$(span "$(typed)")"'","keys":["Start","Clear"]'
    fi
}

clear_timer() { quiet; ends=; left=0; digits=; if [ -n "$rang" ]; then rang=; echo '{"type":"alert","text":""}'; fi; }

run_timer() {
    [ "$left" -gt 0 ] || left=$(typed)
    [ "$left" -gt 0 ] || return
    ends=$(($(now) + left)); left=0; digits=
    # Watches the clock instead of one long sleep, so it is still right after the computer has slept
    ( while [ "$(date +%s)" -lt "$ends" ]; do sleep 1; done
      echo '{"type":"alert","text":"Time’s up","sound":true}' ) &
    bell=$!
}

timer_key() {
    if [ -n "$rang" ]; then clear_timer; return; fi
    case $1 in
        soft2) if [ -n "$ends" ]; then left=$((ends - $(now))); quiet; ends=; else run_timer; fi ;;
        soft3) clear_timer ;;
        [0-9]) if [ -z "$ends" ] && [ "$left" = 0 ] && [ ${#digits} -lt 6 ]; then digits=$digits$1; fi ;;
    esac
}

show_stopwatch() {
    count=$total; [ -n "$started" ] && count=$((total + $(now) - started))
    if [ -n "$started" ]; then keys='"Stop","Clear"'; elif [ "$count" -gt 0 ]; then keys='"Carry on","Clear"'; else keys='"Start"'; fi
    page stopwatch '"title":"Stopwatch","big":"'"$(span $count)"'","keys":['"$keys"']'
}

stopwatch_key() {
    case $1 in
        soft2) if [ -n "$started" ]; then total=$((total + $(now) - started)); started=; else started=$(now); fi ;;
        soft3) started=; total=0 ;;
    esac
}

show_world() {
    lines=$(printf '%s\n' "$cities" | head -4 | while IFS='=' read -r name zone; do
        zone=$(printf '%s' "$zone" | tr -d ' ')
        [ -n "$name" ] || continue
        # An unknown zone would quietly show the wrong time
        if [ -n "$zone" ] && [ -f "/usr/share/zoneinfo/$zone" ]; then text="$(TZ=$zone clock)  $(TZ=$zone date +%a)"; else text="unknown time zone"; fi
        printf '"%s",' "$(safe "$text   ${name% }")"
    done)
    page world '"title":"World Clock","lines":['"${lines%,}"']'
}

show() {
    # The app only asks for a page that is on screen, so this is where a finished timer is noticed
    if [ -n "$ends" ] && [ "$(now)" -ge "$ends" ]; then ends=; bell=; rang=$(clock); fi
    case $1 in
        clock) page clock '"title":"Clock","detail":"'"$(date '+%a %d %b' | sed 's/ 0/ /')"'","big":"'"$(clock :%S)"'"' ;;
        timer) show_timer ;;
        stopwatch) show_stopwatch ;;
        world) show_world ;;
    esac
}

while IFS= read -r message; do
    page=$(field page "$message")
    case $message in
        *'"type":"start"'*) cities=$(field cities "$message") ;;
        *'"type":"stop"'*) finish ;;
        *'"type":"refresh"'*) hours=$(field hours "$message"); show "$page" ;;
        *'"type":"key"'*)
            show "$page" >/dev/null
            case $page in timer) timer_key "$(field key "$message")" ;; stopwatch) stopwatch_key "$(field key "$message")" ;; esac
            show "$page" ;;
    esac
done
finish
