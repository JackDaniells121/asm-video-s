#!/bin/sh
# Build the demo and (optionally) render + encode the video.
set -e
cd "$(dirname "$0")/.."

python3 tmp/gen_assets.py
clang -arch arm64 -O2 -o robotics robotics.s

if [ "$1" = "render" ]; then
    ./robotics - 0 360 | ffmpeg -y -loglevel error \
        -f rawvideo -pix_fmt rgba -s 960x540 -r 30 -i - \
        -vf "fade=t=in:st=0:d=0.7,fade=t=out:st=11:d=1,\
noise=alls=5:allf=t+u,vignette=angle=PI/5,eq=saturation=1.06" \
        -c:v libx264 -preset slow -crf 17 -pix_fmt yuv420p \
        -movflags +faststart robotics.mp4
fi
