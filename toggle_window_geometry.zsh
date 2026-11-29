#!/usr/bin/env zsh

emulate -LR zsh
setopt extendedglob
# Alter this to change the default window geometries to toggle between
local -a defaultgeoms=("100%x100%" "100%x50%")

usage() {
  less -FEXR <<'HELP'
Usage: toggle_window_geometry.zsh [--no-toggle] [xdotool search options] PATTERN -- X1,Y1:W1xH1:PROPS X2,Y2:W2xH2:PROPS ...

Toggle the geometry of a window between the list of geometries provided on the command line, and optionally set window properties.

Options coming before -- are passed to "xdotool search" to identify the window to resize.
If xdotool returns more than one window ID, then the first one is used.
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

If no geometries are provided on the command line then 100%x100% & 100%x50% are used, 
i.e. toggle between full size & half height windows.

Example: toggle_window_geometry.zsh --onlyvisible --class \^xterm -- 50%x50% 100%x50% 100%x100%
HELP
}

if [[ "${@[(I)-h|--help]}" -gt 0 ]]; then usage; exit; fi

local breakidx="${@[(I)--]}"
local -i notoggle=0
local -a geometries searchopts
if ((breakidx==0)); then # if there is no -- then we only have search options
    set -A geometries ${defaultgeoms[@]}
    searchopts=("${@}")
elif ((breakidx>1)); then # if there is a -- it cannot occur as the first arg since we need search options
    searchopts=("${@[1,breakidx-1]}")
    geometries=("${@[((${@[(I)--]}+1)),${#@}]}")
    if [[ ${#geometries} == 0 ]]; then
	set -A geometries ${defaultgeoms[@]}
    fi
else
    usage
    exit 1
fi
if ! command -v xdotool >/dev/null; then
    print -u2 "xdotool not found!"
    exit 1
fi
if ! command -v wmctrl >/dev/null; then
    print -u2 "wmctrl not found!"
    exit 1
fi
if (( ${searchopts[(I)--no-toggle]} )); then
    notoggle=1
    searchopts=("${(@)searchopts:#--no-toggle}")
fi

local winid currdims screendims
# get first window ID returned by xdotool
winid=${$(xdotool search "${searchopts[@]}")//[[:space:]]##*}
if [[ $? -gt 0 || -z $winid ]]; then
    print -u2 "Unable to find window with: xdotool search ${searchopts}"
    exit 1
fi
currdims=("${(f)$(xdotool getwindowgeometry $winid)}")
screendims="$(xdotool getdisplaygeometry)"
local currx curry currwidth currheight screenwidth screenheight
currx="${${currdims[2]}//* (#b)([-0-9]##),[-0-9]##*/${match}}"
curry="${${currdims[2]}//* (#b)[-0-9]##,([-0-9]##)*/${match}}"
currwidth="${${currdims[3]}//* (#b)([0-9]##)x[0-9]##*/${match}}"
currheight="${${currdims[3]}//* (#b)[0-9]##x([0-9]##)*/${match}}"
screenwidth="${screendims// [0-9]##}"
screenheight="${screendims//[0-9]## }"

geomx() {
    if [[ ${1} == (#s)([-0-9%]##),([-0-9%]##)* ]]; then
	local dim="${1//(#s)(#b)([-0-9%]##),([-0-9%]##)*/${match[1]}}"
	if [[ $dim == *%* ]]; then
	    print -r -- "$((${dim//\%}*screenwidth/100))"
	else
	    print -r -- "${dim}"
	fi
    else
	print -r -- "${currx}"
    fi
}

geomy() {
    if [[ ${1} == (#s)([-0-9%]##),([-0-9%]##)* ]]; then
	local dim="${1//(#s)(#b)([-0-9%]##),([-0-9%]##)*/${match[2]}}"
	if [[ $dim == *%* ]]; then
	    print -r -- "$((${dim//\%}*screenheight/100))"
	else
	    print -r -- "${dim}"
	fi
    else
	print -r -- "${curry}"
    fi
}

geomwidth() {
    if [[ ${1} == *([0-9%]##)x([0-9%]##)* ]]; then
    local dim="${1//(#s)([-0-9%]##,[-0-9%]##:)(#c0,1)(#b)([0-9%]##)x([0-9%]##)*/${match[1]}}" 
	if [[ $dim == *%* ]]; then
	    print -r -- "$((${dim//\%}*screenwidth/100))"
	else
	    print -r -- "${dim}"
	fi
    else
	print -r -- "${currwidth}"
    fi
}

geomheight() {
    if [[ ${1} == *([0-9%]##)x([0-9%]##)* ]]; then 
	local dim="${1//(#s)([-0-9%]##,[-0-9%]##:)(#c0,1)(#b)([0-9%]##)x([0-9%]##)*/${match[2]}}" 
	if [[ $dim == *%* ]]; then
	    print -r -- "$((${dim//\%}*screenheight/100))"
	else
	    print -r -- "${dim}"
	fi
    else
	print -r -- "${currheight}"
    fi
}

winprops() {
    if [[ ${1} == *:[a-z_,:]## ]]; then
	local props=${(M)1%%(add|remove|toggle),*}
	if [[ $props == ((add|remove|toggle)(,[a-z_]##)(#c1,2):#)## ]]; then
	    print -r -- "${props}"
	else
	    print -r -- ""
	fi
    fi
}

# get index of geometry closest to current window 
local i geom dist best mindist=$((2*(screenwidth**2+screenheight**2)))
local xy='(-|)[0-9]##(%|),(-|)[0-9]##(%|)'
local wh='[0-9]##(%|)x[0-9]##(%|)'
local pr='(add|remove|toggle),[a-z_]##(,[a-z_]##|)'
foreach i ({1..${#geometries}}) {
    geom=${geometries[$i]}
    if [[ $geom == (${~xy}|${~wh}|${~xy}:${~wh})(:${~pr})# ]]; then    
	dist=$((((currx-($(geomx ${geom})))**2+(curry-($(geomy ${geom})))**2+(currwidth-$(geomwidth ${geom}))**2+(currheight-$(geomheight ${geom}))**2)))
	if ((i==1||dist<mindist)); then
	    mindist=${dist}
	    best=${i}
	fi
    else
	print -u2 "Invalid geometry: ${geom}"
	exit 1
    fi
}

# get geometry of next window (or current one if --no-toggle was used)
local newgeom 
if ((notoggle==1)); then
    newgeom=${geometries[${best}]}
else
    if ((best==${#geometries})); then
	best=0
    fi
    newgeom=${geometries[((best+1))]}
fi

# set window properties: removals first, so the WM can't restore
# a saved geometry over the top of our resize
local -a props=(${(s/:/)$(winprops ${newgeom})})
local prop
for prop in ${(M)props:#remove,*}; do
    wmctrl -i -r ${winid} -b ${prop}
done

if ((notoggle!=1)); then
    local newx newy newwidth newheight     
    newx=$(geomx ${newgeom})
    newy=$(geomy ${newgeom})
    newwidth=$(geomwidth ${newgeom})
    newheight=$(geomheight ${newgeom})
    # move and resize window
    xdotool windowmove --sync ${winid} ${newx} ${newy}
    xdotool windowsize --sync ${winid} ${newwidth} ${newheight}
fi

# set non-removal window properties
for prop in ${props:#remove,*}; do
    wmctrl -i -r ${winid} -b ${prop}
done

# For debugging:
#print "geom=${geom}\nbest=${best}\ngeometries=${geometries}\nnewgeom=${newgeom}\nnewx=${newx}\nnewy=${newy}\nnewwidth=${newwidth}\nnewheight=${newheight}\nprops=${props}"
