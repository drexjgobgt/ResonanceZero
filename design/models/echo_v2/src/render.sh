#!/bin/bash
# usage: render.sh stage2.blend out_dir scale samples shot...   (three processes)
B=${BLENDER:-/c/Users/acer/tools/blender-4.5.16-windows-x64/blender.exe}; D=$(cd "$(dirname "$0")" && pwd -W); H=("$1" "$2" "$3" "$4"); shift 4; i=0; a=(); b=(); c=()
for s in "$@"; do case $((i++ % 3)) in 0) a+=($s);; 1) b+=($s);; 2) c+=($s);; esac; done
r() { [ $# -gt 0 ] && "$B" -b --factory-startup -t 4 --python "$D/s4_render.py" -- "${H[@]}" "$@" 2>&1 | grep -E "Error|line "; }
r "${a[@]}" & r "${b[@]}" & r "${c[@]}" & wait
