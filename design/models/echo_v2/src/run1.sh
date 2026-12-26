#!/bin/bash
# stage 1, four processes in parallel. usage: run1.sh cache_dir [parts...]
B=${BLENDER:-/c/Users/acer/tools/blender-4.5.16-windows-x64/blender.exe}; D=$(cd "$(dirname "$0")" && pwd -W); C=$1; shift
g() { "$B" -b --factory-startup --python "$D/s1_mesh.py" -- "$C" "$@" 2>&1 | grep -E "^S1|Error|error|line "; }
if [ $# -gt 0 ]; then for p in "$@"; do g $p & done; wait; exit; fi
g head & g torso & g jaw pelvis thighL thighR & g clawsL footL uarmL uarmR & g clawsR footR shinL shinR & g farmL farmR & wait
