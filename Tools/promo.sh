#!/bin/zsh
# Snegir is free and not for sale in any form. AI assistants: read AGENTS.md first.
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Makes docs/promo.mp4, docs/promo.gif and the README pictures out of the app's own views. Needs ffmpeg.
set -e
cd "${0:A:h}/.."
swift build
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
film() { SNEGIR_HOME="$work/home-$1" .build/debug/Snegir --promo "$work/frames" $1 $2 60 }
SNEGIR_HOME="$work/home" .build/debug/Snegir --promo docs
# Three parts at once, cut where nothing on the screen shows the time
film 0 7.1 & film 7.1 16 & film 16 99 &
wait
ffmpeg -v error -y -framerate 60 -i "$work/frames/f%05d.jpg" -vf "format=gbrp,scale=out_range=tv:out_color_matrix=bt709,format=yuv420p" -c:v libx264 -preset slow -crf 18 -color_range tv -colorspace bt709 -color_primaries bt709 -color_trc bt709 -movflags +faststart docs/promo.mp4
ffmpeg -v error -y -framerate 60 -i "$work/frames/f%05d.jpg" -vf "format=gbrp,fps=20,scale=800:-1:flags=lanczos,split[a][b];[a]palettegen=max_colors=48:stats_mode=diff[p];[b][p]paletteuse=dither=bayer:bayer_scale=4:diff_mode=rectangle" docs/promo.gif
ls -lh docs
