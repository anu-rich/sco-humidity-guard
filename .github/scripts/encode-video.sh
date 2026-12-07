#!/usr/bin/env bash
# Turns the recorded webm into the published format and checks it: H.264 mp4, 1280x720, no audio,
# 10 frames a second, at most 9 MB and under 5 minutes. Also writes one frame every 15 seconds, to
# check that the captions are readable without downloading the video.
#
#   encode-video.sh RAW.webm OUTPUT_FOLDER
set -euo pipefail
raw=${1:?recorded webm}
out=${2:?output folder}
mkdir -p "$out/frames"
mp4="$out/humidity-guard-demo.mp4"
limit=9000000
for crf in 30 33 36; do
  # the first second is the empty page before the first caption
  ffmpeg -y -loglevel error -ss 1 -i "$raw" -an \
    -vf "fps=10,scale=1280:720:flags=lanczos,format=yuv420p" \
    -c:v libx264 -preset slow -crf "$crf" -movflags +faststart "$mp4"
  size=$(stat -c %s "$mp4")
  echo "CRF $crf: $size bytes"
  [ "$size" -le "$limit" ] && break
done
duration=$(ffprobe -v error -show_entries format=duration -of csv=p=0 "$mp4")
stream=$(ffprobe -v error -select_streams v:0 -show_entries stream=codec_name,width,height,r_frame_rate -of csv=p=0 "$mp4")
audio=$(ffprobe -v error -select_streams a -show_entries stream=index -of csv=p=0 "$mp4" | wc -l)
ffmpeg -y -loglevel error -i "$mp4" -vf "fps=1/15,scale=960:-2" "$out/frames/frame-%02d.png"
summary="video: $stream, ${duration} s, $(stat -c %s "$mp4") bytes, audio streams: $audio, frames: $(ls "$out/frames" | wc -l)"
echo "$summary"
[ -n "${GITHUB_STEP_SUMMARY:-}" ] && echo "$summary" >> "$GITHUB_STEP_SUMMARY"
[ "$(stat -c %s "$mp4")" -le "$limit" ] || { echo "the video is larger than 9 MB" >&2; exit 1; }
awk -v d="$duration" 'BEGIN { exit !(d < 300) }' || { echo "the video is 5 minutes or longer" >&2; exit 1; }
[ "$audio" -eq 0 ] || { echo "the video has an audio stream" >&2; exit 1; }
case "$stream" in h264,1280,720,*) ;; *) echo "unexpected video stream: $stream" >&2; exit 1 ;; esac
