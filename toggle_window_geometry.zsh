#!/usr/bin/env zsh

emulate -R zsh
setopt extendedglob
# Alter this to change the default window geometries to toggle between
local -a defaultgeoms=("100%x100%" "100%x50%")
# Alter these values to change the default screen size & position (used if xdpyinfo doesnt work as expected)
local screenwidth=1366 screenheight=768 screenx=0 screeny=0

usage() {
  less -FEXR <<'HELP'
Usage: toggle_window_geometry.zsh [--dry-run] [--no-toggle] [xdotool search options] PATTERN -- X1,Y1:W1xH1:PROPS X2,Y2:W2xH2:PROPS ...

Toggle the geometry of a window between the list of geometries provided on the command line, and optionally set window properties.

Options coming before -- are passed to "xdotool search" to identify the window to resize.
If xdotool returns more than one window ID, and one is active then that is used, otherwise the first one that is also managed
by the window manager is chosen.
You must quote anchor chars (e.g. ^ & $) in the window PATTERN, e.g. \^xterm\$

Each geometry takes the form X,Y:WxH or X,Y or WxH, where X & Y define the location of the top left
corner of the window, and WxH defines the width & height. Missing values (e.g. for X,Y or WxH forms)
will be replaced with values matching the current state of the selected window. 
Each of X,Y,W & H may be either a pixel count or a screen percentage. 
Examples:  0,140:100%x80%,  0,140,  100%x80%, 1280x576
Each window geometry may optionally be followed by a colon separated list of properties & actions which will be
applied using the wmctrl command with the -b option (see the manpage). For example: 100%x50%:add,above:remove,skip_taskbar
See the EWMH wikipedia page for info about window properties: https://en.wikipedia.org/wiki/Extended_Window_Manager_Hints

The current window geometry is compared with those provided on the command line, and the nearest 
match found. Then the window is resized to match the next geometry in the list, or if the nearest 
match was the last one in the list, then the first one is used. The window properties for that geometry are applied.
If the --no-toggle flag is used then instead of switching to the next geometry in the list, the geometry and window 
properties of the nearest match are found, and only the window properties are applied.

For debugging purposes you can use the --dry-run flag to any print window changing commands instead of running them.

If no geometries are provided on the command line then 100%x100% & 100%x50% are used, 
i.e. toggle between full size & half height windows.

Example: toggle_window_geometry.zsh --onlyvisible --class \^xterm -- 50%x50% 100%x50% 100%x100%
HELP
}

if [[ "${@[(I)-h|--help]}" -gt 0 ]]; then usage; exit; fi

local breakidx="${@[(I)--]}"
local -i notoggle=0 
local -a geometries searchopts
if ((breakidx==0)); then # if there is no -- then use the default geometries
    set -A geometries ${defaultgeoms[@]}
    searchopts=("${@}")
else
    searchopts=("${@[1,breakidx-1]}")
    geometries=("${@[breakidx+1,-1]}")
    if (( ! $#geometries )); then
	geometries=("${defaultgeoms[@]}")
    fi
fi
# check geometry arguments
local xypat='(-|)[0-9]##(%|),(-|)[0-9]##(%|)'
local whpat='[0-9]##(%|)x[0-9]##(%|)'
local prpat='(add|remove|toggle),[a-z_]##(,[a-z_]##|)'
local geom
for geom in ${geometries[@]}; do
    if [[ $geom != (${~xypat}|${~whpat}|${~xypat}:${~whpat})(:${~prpat})# ]]; then
	print -ru2 "Invalid geometry: ${geom}"
	exit 1
    fi
done
# check the required commands are available
local cmd
local -i nocmd=0
for cmd in xdotool xwininfo xdpyinfo wmctrl xprop timeout; do
    if ! command -v $cmd >/dev/null; then
	print -u2 "$cmd not found!"
	nocmd=1
    fi
done
((nocmd)) && exit 1

if (( ${searchopts[(I)--no-toggle]} )); then
    notoggle=1
    searchopts=("${(@)searchopts:#--no-toggle}")
fi
if (( ${searchopts[(I)--dry-run]} )); then
    dryrun=1
    searchopts=("${(@)searchopts:#--dry-run}")
fi

local -a winids
local activeid winid errmsg
# get the ID of the active window, this will be the default
activeid=$(xdotool getactivewindow 2>/dev/null)
if (( $#searchopts )); then
    winids=(${(f)"$(xdotool search "${searchopts[@]}")"})
    # keep only windows managed by the WM (wmctrl -l prints hex IDs like 0x03a00007)
    local -a managed
    local hexid
    for hexid in ${${(f)"$(wmctrl -l 2>/dev/null)"}%% *}; do
	[[ $hexid == 0x[[:xdigit:]]## ]] || continue # make sure $hexid really is hex
	managed+=( $(( hexid )) )   # zsh arithmetic accepts 0x... hex and converts to decimal
    done
    (( $#managed )) && winids=( ${winids:*managed} )
    # if the active window is amongst $winids then use that, otherwise use the first one
    if (( ${winids[(Ie)$activeid]} )); then
        winid=$activeid
    else
        winid=$winids[1]
    fi
    errmsg="Unable to find window with: xdotool search ${searchopts[@]}"
else
    winid=$activeid
    errmsg="Unable to find window with: xdotool getactivewindow"
fi
if [[ $winid != <-> ]]; then
    print -u2 -- $errmsg
    exit 1
fi

# sets globals fl fr ft fb from _NET_FRAME_EXTENTS (0 if unavailable)
get_frame_extents() {
    local fe
    fl=0 fr=0 ft=0 fb=0
    if fe=$(xprop -id $winid _NET_FRAME_EXTENTS 2>/dev/null) &&
            [[ $fe == (#b)*=\ #([0-9]##),\ #([0-9]##),\ #([0-9]##),\ #([0-9]##) ]]; then
        fl=$match[1] fr=$match[2] ft=$match[3] fb=$match[4]
    fi
}
local -i fl fr ft fb
get_frame_extents

local xwi l absx absy clientw clienth
if ! xwi=$(LC_ALL=C xwininfo -id $winid 2>/dev/null); then
    print -u2 "Unable to get geometry of window $winid"
    exit 1
fi
for l in ${(f)xwi}; do
    case $l in
        ((#b)[[:space:]]#Absolute\ upper-left\ X:[[:space:]]#(-#[0-9]##)) absx=$match[1] ;;
        ((#b)[[:space:]]#Absolute\ upper-left\ Y:[[:space:]]#(-#[0-9]##)) absy=$match[1] ;;
        ((#b)[[:space:]]#Width:[[:space:]]#([0-9]##))  clientw=$match[1] ;;
        ((#b)[[:space:]]#Height:[[:space:]]#([0-9]##)) clienth=$match[1] ;;
    esac
done
if [[ $absx != -#<-> || $absy != -#<-> || $clientw != <-> || $clienth != <-> ]]; then
    print -ru2 "Unexpected xwininfo output for window $winid:"$'\n'"$xwi"
    exit 1
fi
local currx=$(( absx - fl )) curry=$(( absy - ft ))
local currwidth=$(( clientw + fl + fr )) currheight=$(( clienth + ft + fb ))

# pick the monitor with the largest overlap with the window;
# fall back to the root window size, then to the hard-coded defaults
local line
local -i mx my mw mh ox oy area bestarea=0
for line in ${(f)"$(xdpyinfo -ext XINERAMA 2>/dev/null)"}; do
    if [[ $line == (#b)[[:space:]]#dimensions:[[:space:]]##([0-9]##)x([0-9]##)\ pixels* ]]; then
        (( bestarea == 0 )) && screenwidth=$match[1] screenheight=$match[2]
    elif [[ $line == (#b)[[:space:]]#head\ \#[0-9]##:\ ([0-9]##)x([0-9]##)\ @\ ([0-9]##),([0-9]##)* ]]; then
        mw=$match[1] mh=$match[2] mx=$match[3] my=$match[4]
        (( ox = (currx+currwidth < mx+mw ? currx+currwidth : mx+mw) - (currx > mx ? currx : mx) ))
        (( oy = (curry+currheight < my+mh ? curry+currheight : my+mh) - (curry > my ? curry : my) ))
        (( area = (ox > 0 && oy > 0) ? ox*oy : 0 ))
        if (( area > bestarea )); then
            bestarea=$area
            screenwidth=$mw screenheight=$mh screenx=$mx screeny=$my
        fi
    fi
done

# shrink the chosen monitor rectangle to the WM's work area (excludes panels/docks)
local cdesk wa
local -a waf
local -i d wax way waw wah x1 y1 x2 y2
if cdesk=$(xprop -root _NET_CURRENT_DESKTOP 2>/dev/null) &&
        [[ $cdesk == (#b)*=\ #([0-9]##) ]] && d=$match[1] &&
        wa=$(xprop -root _NET_WORKAREA 2>/dev/null) && [[ $wa == *=* ]]; then
    waf=( ${(s:,:)${${wa#*=}// }} )   # "0, 0, 1366, 740, ..." -> (0 0 1366 740 ...)
    if [[ "$waf[4*d+1,4*d+4]" == [0-9]##\ [0-9]##\ [0-9]##\ [0-9]## ]]; then
        wax=$waf[4*d+1] way=$waf[4*d+2] waw=$waf[4*d+3] wah=$waf[4*d+4]
        (( x1 = screenx > wax ? screenx : wax ))
        (( y1 = screeny > way ? screeny : way ))
        (( x2 = screenx+screenwidth  < wax+waw ? screenx+screenwidth  : wax+waw ))
        (( y2 = screeny+screenheight < way+wah ? screeny+screenheight : way+wah ))
        if (( x2 > x1 && y2 > y1 )); then
            screenx=$x1 screeny=$y1
            screenwidth=$(( x2 - x1 )) screenheight=$(( y2 - y1 ))
        fi
    fi
fi

# to_px VALUE TOTAL -> REPLY; VALUE is N or N% (N may be negative)
to_px() {
    if [[ $1 == *% ]]; then (( REPLY = ${1%\%} * $2 / 100 ))
    else (( REPLY = $1 )); fi
}

# parse_geom GEOM -> reply=(x y w h), outer frame coordinates.
# Missing parts default to the current window's values.
parse_geom() {
    local g=${1%%:(add|remove|toggle),*} xy= wh=
    case $g in
	(*:*) xy=${g%%:*} wh=${g#*:} ;;
	(*,*) xy=$g ;;
	(*)   wh=$g ;;
    esac
    local -i x=$currx y=$curry w=$currwidth h=$currheight
    if [[ -n $xy ]]; then
	to_px ${xy%%,*} $screenwidth;  x=$(( screenx + REPLY ))
	to_px ${xy#*,}  $screenheight; y=$(( screeny + REPLY ))
    fi
    if [[ -n $wh ]]; then
	to_px ${wh%%x*} $screenwidth;  w=$REPLY
	to_px ${wh#*x}  $screenheight; h=$REPLY
    fi
    reply=($x $y $w $h)
}

# get index of geometry closest to current window 
local i dist best mindist
for i in {1..${#geometries}}; do
    geom=${geometries[i]}
    parse_geom $geom
    ((dist=(currx-reply[1])**2 + (curry-reply[2])**2 + (currwidth-reply[3])**2 + (currheight-reply[4])**2))
    if ((i==1||dist<mindist)); then
	mindist=${dist}
	best=${i}
    fi
done

# get geometry of next window (or current one if --no-toggle was used)
local newgeom 
if (( notoggle )); then
    newgeom=${geometries[${best}]}
else
    newgeom=${geometries[best % $#geometries + 1]}
fi

# wrapper for window changing commands
run() { if (( dryrun )); then print -r -- "${(q-)@}"; else "$@"; fi }

# remove maximized & fullscreen states so that resizes work
local -i rc=0 unmaxed=0
local wmstate
if (( ! notoggle )) && wmstate=$(xprop -id $winid _NET_WM_STATE 2>/dev/null) &&
       [[ $wmstate == *_NET_WM_STATE_(MAXIMIZED_(VERT|HORZ)|FULLSCREEN)* ]]; then
    if run wmctrl -i -r $winid -b remove,maximized_vert,maximized_horz &&
       run wmctrl -i -r $winid -b remove,fullscreen; then # can only remove 2 states as a time
	unmaxed=1
        zmodload zsh/zselect
        local -i try
        for try in {1..20}; do          # up to ~1s, in 0.05s steps
            wmstate=$(xprop -id $winid _NET_WM_STATE 2>/dev/null)
            [[ $wmstate != *_NET_WM_STATE_MAXIMIZED_(VERT|HORZ)* ]] && break
            zselect -t 5                # timeout is in hundredths of a second
        done
        get_frame_extents               # extents differ when unmaximized
    else
        print -u2 "wmctrl un-maximize failed"; rc=1
    fi
fi

# set window properties: removals first, so the WM can't restore a saved geometry over the top of our resize
local -a props=( ${(M)${(s/:/)newgeom}:#(add|remove|toggle),*} )
local prop
for prop in ${(M)props:#remove,*}; do
    run wmctrl -i -r $winid -b $prop || { print -ru2 "wmctrl -b $prop failed"; rc=1 }
done
# apply geom, i.e. perform movement & resize operations
if (( ! notoggle )); then
    local newx newy newwidth newheight
    parse_geom $newgeom
    newx=$reply[1]
    newy=$reply[2]
    newwidth=$((reply[3]-fl-fr))
    newheight=$((reply[4]-ft-fb))
    # move and resize window (bounded wait: the WM may refuse or round the request)
    local -i st=0
    local -a sync=(--sync)
    ((unmaxed)) && sync=() # if window has been unmaximized always set window size & position
    if (( unmaxed || newx != currx || newy != curry )); then
	run timeout 1 xdotool windowmove $sync $winid $newx $newy
	st=$?
	if (( st )); then
	    print -u2 "warning: move of window $winid failed or timed out (status $st)"
	    rc=1
	fi
    fi
    if (( unmaxed || newwidth != clientw || newheight != clienth )); then
	run timeout 1 xdotool windowsize $sync $winid $newwidth $newheight
	st=$?
	if (( st )); then
            print -u2 "warning: resize of window $winid failed or timed out (status $st)"
            rc=1
	fi
    fi
fi

# set non-removal window properties
for prop in ${props:#remove,*}; do
    run wmctrl -i -r $winid -b $prop || { print -ru2 "wmctrl -b $prop failed"; rc=1 }    
done

exit $rc
