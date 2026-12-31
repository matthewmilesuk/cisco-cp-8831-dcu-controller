#!/bin/sh
# Shows the track that is playing, with keys to control it.
# On a Mac: Music and Spotify, through AppleScript. On Linux: anything playerctl knows.

app=            # the player we last heard from
state=          # playing or paused, empty if there is nothing
name= artist= at= long=
trouble=

safe() { printf '%s' "$1" | tr -d '\000-\037' | sed 's/\\/\\\\/g; s/"/\\"/g'; }
field() { printf '%s' "$2" | sed -nE 's/.*"'"$1"'":"(([^"\\]|\\.)*)".*/\1/p'; }
page() { printf '{"type":"page","page":"track","content":{%s}}\n' "$1"; }
span() { printf '%d:%02d' $(($1 / 60)) $(($1 % 60)); }
whole() { case ${1%%[.,]*} in ''|*[!0-9]*) echo 0 ;; *) echo "${1%%[.,]*}" ;; esac; }
mac() { [ "$(uname)" = Darwin ]; }

# Five lines: state, name, artist, seconds in, seconds long.
# Spotify gives the length in thousandths. A radio stream may have no length at all.
ask() {
    if mac; then
        thousandths=1; [ "$1" = Spotify ] && thousandths=1000
        osascript 2>&1 <<SCRIPT
tell application "$1"
    set theState to player state as text
    if theState is "stopped" then return "stopped"
    set theName to name of current track
    set theArtist to ""
    set soFar to 0
    set theLength to 0
    try
        set theArtist to artist of current track
    end try
    try
        set soFar to round (player position)
        set theLength to round ((duration of current track) / $thousandths)
    end try
    return theState & linefeed & theName & linefeed & theArtist & linefeed & soFar & linefeed & theLength
end tell
SCRIPT
    else
        playerctl metadata --format '{{lc(status)}}
{{title}}
{{artist}}
{{position / 1000000}}
{{mpris:length / 1000000}}' 2>/dev/null
    fi
}

# Only players that are already open. Asking a closed one would open it.
open_players() {
    if mac; then for one in Music Spotify; do pgrep -x "$one" >/dev/null && echo "$one"; done
    else command -v playerctl >/dev/null && echo "Player"; fi
}

look() {
    best= found= trouble=
    for one in $(open_players); do
        answer=$(ask "$one")
        case $answer in
            *-1743*) trouble=$one; continue ;;          # you said no when macOS asked
            playing*) best=$one; found=$answer; break ;;
            paused*) if [ -z "$best" ] || [ "$one" = "$app" ]; then best=$one; found=$answer; fi ;;
        esac
    done
    [ -n "$best" ] && app=$best
    { IFS= read -r state; IFS= read -r name; IFS= read -r artist; IFS= read -r at; IFS= read -r long; } <<ANSWER
$found
ANSWER
    at=$(whole "$at"); long=$(whole "$long")
}

show() {
    look
    if [ -n "$state" ]; then
        toggle=Play; detail=Paused
        [ "$state" = playing ] && { toggle=Pause; detail=$app; }
        lines='"'"$(safe "$artist")"'"'
        [ "$long" -gt 0 ] && lines="$lines,\"$(span "$at") of $(span "$long")\""
        page '"title":"Now Playing","detail":"'"$detail"'","big":"'"$(safe "$name")"'","lines":['"$lines"'],"keys":["Previous","'"$toggle"'","Next"]'
    elif [ -n "$trouble" ]; then
        page '"title":"Now Playing","big":"Not allowed yet","lines":["Privacy & Security, Automation,","then turn on '"$trouble"' for Softkey"]'
    elif ! mac && ! command -v playerctl >/dev/null; then
        page '"title":"Now Playing","big":"Needs playerctl"'
    else
        page '"title":"Now Playing","big":"Nothing playing"'
    fi
}

# previous, playpause or next
control() {
    [ -n "$state" ] || return
    if mac; then
        case $1 in previous|next) order="$1 track" ;; *) order=$1 ;; esac
        osascript -e "tell application \"$app\" to $order" >/dev/null 2>&1
    else
        case $1 in playpause) playerctl play-pause ;; *) playerctl "$1" ;; esac >/dev/null 2>&1
    fi
    sleep 0.3       # it takes a moment before it says something new
}

while IFS= read -r message; do
    case $message in
        *'"type":"stop"'*) exit 0 ;;
        *'"type":"refresh"'*) show ;;
        *'"type":"key"'*)
            case $(field key "$message") in
                soft2) control previous ;;
                soft3) control playpause ;;
                soft4) control next ;;
                *) continue ;;
            esac
            show ;;
    esac
done
