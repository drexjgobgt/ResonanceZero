#!/usr/bin/env bash
# usage: sheet.sh <capture_dir> <out.jpg>   -> 3x2 contact sheet at 480px per frame
set -e
d="$1"; out="$2"
mapfile -t f < <(ls "$d"/*.png | sort | head -6)
ffmpeg -loglevel error -y -i "${f[0]}" -i "${f[1]}" -i "${f[2]}" -i "${f[3]}" -i "${f[4]}" -i "${f[5]}" -filter_complex "[0]scale=480:-2[a];[1]scale=480:-2[b];[2]scale=480:-2[c];[3]scale=480:-2[d];[4]scale=480:-2[e];[5]scale=480:-2[f];[a][b][c]hstack=3[t];[d][e][f]hstack=3[u];[t][u]vstack" "$out"
echo "$out"
