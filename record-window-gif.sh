#!/usr/bin/env bash

set -euo pipefail

SCRIPT_PATH="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)/$(basename -- "${BASH_SOURCE[0]}")"
NIX_SHELL_FLAG="${RECORD_WINDOW_GIF_IN_NIX_SHELL:-0}"
ORIGINAL_ARGS=("$@")
NIX_PACKAGES=(
  "nixpkgs#ffmpeg-full"
  "nixpkgs#xwininfo"
  "nixpkgs#slop"
  "nixpkgs#gifsicle"
)

usage() {
  cat <<'EOF'
Usage:
  scripts/record-window-gif.sh [options]

Options:
  -o, --output PATH       Output GIF path (default: screencast.gif)
      --fps N             Capture FPS (default: 24)
      --duration SEC      Capture duration in seconds
      --speed N           GIF playback speed multiplier (default: 1.2)
      --scale WIDTH       Resize GIF to WIDTH pixels while preserving aspect ratio
      --window            Select and record a window (default)
      --rectangle         Select and record a rectangle
      --root              Record the whole root window
      --no-frame          Exclude the window manager frame when selecting a window
      --hide-cursor       Do not record the mouse cursor
      --optimize          Optimize GIF with gifsicle after encoding
  -h, --help              Show this help

Notes:
  - If required tools are missing, this script re-runs itself in an ad-hoc
    `nix shell` with the needed packages. It does not rely on the project's
    `flake.nix`.
  - Without `--duration`, recording continues until ffmpeg exits. In that mode,
    press `q` in the terminal to stop cleanly.
  - This script requires X11.
EOF
}

log() {
  printf '[record-window-gif] %s\n' "$*" >&2
}

countdown() {
  local seconds="$1"
  local remaining

  for ((remaining = seconds; remaining >= 1; remaining--)); do
    log "recording starts in ${remaining}s"
    sleep 1
  done
}

recording_progress_logger() {
  local ffmpeg_pid="$1"
  local started_at="$2"
  local planned_duration="${3:-}"

  while kill -0 "$ffmpeg_pid" >/dev/null 2>&1; do
    sleep 5

    if ! kill -0 "$ffmpeg_pid" >/dev/null 2>&1; then
      break
    fi

    local now elapsed
    now="$(date +%s)"
    elapsed=$((now - started_at))

    if [[ -n "$planned_duration" ]]; then
      local remaining
      remaining="$(awk -v duration="$planned_duration" -v elapsed="$elapsed" 'BEGIN {
        value = duration - elapsed;
        if (value < 0) value = 0;
        printf "%.0f", value;
      }')"
      log "recording... elapsed ${elapsed}s / planned ${planned_duration}s / remaining about ${remaining}s"
    else
      log "recording... elapsed ${elapsed}s"
    fi
  done
}

keyboard_stop_watcher() {
  local ffmpeg_pid="$1"
  local stop_request_path="$2"

  if [[ ! -r /dev/tty ]]; then
    return
  fi

  while kill -0 "$ffmpeg_pid" >/dev/null 2>&1; do
    local key=""
    if read -r -s -n 1 -t 1 key < /dev/tty; then
      case "$key" in
        q|Q)
          log "stop requested by user"
          : > "$stop_request_path"
          kill -INT "$ffmpeg_pid" >/dev/null 2>&1 || true
          return
          ;;
      esac
    fi
  done
}

require_command() {
  if ! command -v "$1" >/dev/null 2>&1; then
    printf 'error: required command not found: %s\n' "$1" >&2
    exit 1
  fi
}

has_x11grab() {
  ffmpeg -hide_banner -devices 2>/dev/null | grep -qE '^[[:space:]]*D.*x11grab'
}

ensure_runtime() {
  local need_nix_shell=0

  if [[ "$NIX_SHELL_FLAG" == "1" ]]; then
    return
  fi

  for cmd in ffmpeg xwininfo awk sed grep; do
    if ! command -v "$cmd" >/dev/null 2>&1; then
      need_nix_shell=1
      break
    fi
  done

  if [[ "$need_nix_shell" == "0" ]] && ! has_x11grab; then
    need_nix_shell=1
  fi

  if [[ "$need_nix_shell" == "0" ]]; then
    log "using current shell runtime"
    return
  fi

  require_command nix
  log "launching ad-hoc nix shell with ffmpeg-full, xwininfo, slop, gifsicle"
  exec nix shell "${NIX_PACKAGES[@]}" --command env RECORD_WINDOW_GIF_IN_NIX_SHELL=1 bash "$SCRIPT_PATH" "${ORIGINAL_ARGS[@]}"
}

output_path="screencast.gif"
fps="24"
duration=""
speed="1.2"
scale_width=""
selection_mode="window"
include_frame="1"
draw_mouse="1"
optimize_gif="0"

while (($# > 0)); do
  case "$1" in
    -o|--output)
      output_path="${2:?missing value for $1}"
      shift 2
      ;;
    --fps)
      fps="${2:?missing value for $1}"
      shift 2
      ;;
    --duration)
      duration="${2:?missing value for $1}"
      shift 2
      ;;
    --speed)
      speed="${2:?missing value for $1}"
      shift 2
      ;;
    --scale)
      scale_width="${2:?missing value for $1}"
      shift 2
      ;;
    --window)
      selection_mode="window"
      shift
      ;;
    --rectangle)
      selection_mode="rectangle"
      shift
      ;;
    --root)
      selection_mode="root"
      shift
      ;;
    --no-frame)
      include_frame="0"
      shift
      ;;
    --hide-cursor)
      draw_mouse="0"
      shift
      ;;
    --optimize)
      optimize_gif="1"
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      printf 'error: unknown option: %s\n\n' "$1" >&2
      usage >&2
      exit 1
      ;;
  esac
done

ensure_runtime "${ORIGINAL_ARGS[@]}"

if [[ "$NIX_SHELL_FLAG" == "1" ]]; then
  log "running inside ad-hoc nix shell"
fi

require_command ffmpeg
require_command xwininfo
require_command awk
require_command sed
require_command grep

if [[ "${XDG_SESSION_TYPE:-x11}" != "x11" ]]; then
  printf 'error: this script currently supports X11 only. current session: %s\n' "${XDG_SESSION_TYPE:-unknown}" >&2
  exit 1
fi

if ! has_x11grab; then
  printf 'error: ffmpeg does not provide x11grab in the current environment.\n' >&2
  exit 1
fi

if ! awk -v fps="$fps" 'BEGIN { exit !(fps ~ /^[0-9]+([.][0-9]+)?$/ && fps > 0) }'; then
  printf 'error: --fps must be a positive number: %s\n' "$fps" >&2
  exit 1
fi

if [[ -n "$duration" ]] && ! awk -v duration="$duration" 'BEGIN { exit !(duration ~ /^[0-9]+([.][0-9]+)?$/ && duration > 0) }'; then
  printf 'error: --duration must be a positive number: %s\n' "$duration" >&2
  exit 1
fi

if ! awk -v speed="$speed" 'BEGIN { exit !(speed ~ /^[0-9]+([.][0-9]+)?$/ && speed > 0) }'; then
  printf 'error: --speed must be a positive number: %s\n' "$speed" >&2
  exit 1
fi

if [[ -n "$scale_width" ]] && ! awk -v width="$scale_width" 'BEGIN { exit !(width ~ /^[0-9]+$/ && width > 0) }'; then
  printf 'error: --scale must be a positive integer: %s\n' "$scale_width" >&2
  exit 1
fi

case "$output_path" in
  *.gif) ;;
  *)
    printf 'error: output path must end with .gif: %s\n' "$output_path" >&2
    exit 1
    ;;
esac

log "selection mode: $selection_mode"
log "output path: $output_path"
log "fps: $fps"
if [[ -n "$duration" ]]; then
  log "duration: ${duration}s"
else
  log "duration: until stopped manually"
fi
log "playback speed: ${speed}x"
if [[ -n "$scale_width" ]]; then
  log "scaled GIF width: $scale_width"
fi
if [[ "$draw_mouse" == "1" ]]; then
  log "mouse cursor: visible"
else
  log "mouse cursor: hidden"
fi
if [[ "$optimize_gif" == "1" ]]; then
  log "GIF optimization: enabled"
fi

select_geometry() {
  case "$selection_mode" in
    root)
      log "reading root window geometry"
      local info
      info="$(xwininfo -root)"
      local left top width height
      left=0
      top=0
      width="$(printf '%s\n' "$info" | awk -F': *' '/Width:/ {print $2; exit}')"
      height="$(printf '%s\n' "$info" | awk -F': *' '/Height:/ {print $2; exit}')"
      printf '%s %s %s %s\n' "$left" "$top" "$width" "$height"
      ;;
    rectangle)
      require_command slop
      log "select a rectangle to record"
      slop -f "%x %y %w %h"
      ;;
    window)
      local info frame_arg=()
      log "click the window to record"
      if [[ "$include_frame" == "1" ]]; then
        frame_arg=(-frame)
      fi
      info="$(xwininfo "${frame_arg[@]}")"
      local left top width height
      left="$(printf '%s\n' "$info" | awk -F': *' '/Absolute upper-left X:/ {print $2; exit}')"
      top="$(printf '%s\n' "$info" | awk -F': *' '/Absolute upper-left Y:/ {print $2; exit}')"
      width="$(printf '%s\n' "$info" | awk -F': *' '/Width:/ {print $2; exit}')"
      height="$(printf '%s\n' "$info" | awk -F': *' '/Height:/ {print $2; exit}')"
      printf '%s %s %s %s\n' "$left" "$top" "$width" "$height"
      ;;
    *)
      printf 'error: unsupported selection mode: %s\n' "$selection_mode" >&2
      exit 1
      ;;
  esac
}

read -r left top width height < <(select_geometry)

if ! awk -v left="$left" -v top="$top" -v width="$width" -v height="$height" '
  BEGIN {
    ok = (left ~ /^-?[0-9]+$/) && (top ~ /^-?[0-9]+$/) &&
         (width ~ /^[0-9]+$/) && (height ~ /^[0-9]+$/) &&
         width > 0 && height > 0
    exit !ok
  }
'; then
  printf 'error: failed to determine capture geometry: left=%s top=%s width=%s height=%s\n' \
    "$left" "$top" "$width" "$height" >&2
  exit 1
fi

log "capture geometry: ${width}x${height} at ${left},${top}"

tmpdir="$(mktemp -d "${TMPDIR:-/tmp}/record-window-gif.XXXXXX")"
video_path="$tmpdir/capture.mkv"
palette_path="$tmpdir/palette.png"
stop_request_path="$tmpdir/stop-requested"
log "temporary workspace: $tmpdir"

cleanup() {
  if [[ -n "${progress_pid:-}" ]]; then
    kill "$progress_pid" >/dev/null 2>&1 || true
  fi
  if [[ -n "${keyboard_pid:-}" ]]; then
    kill "$keyboard_pid" >/dev/null 2>&1 || true
  fi
  rm -rf "$tmpdir"
}

trap cleanup EXIT

record_args=(
  -y
  -hide_banner
  -loglevel error
  -f x11grab
  -draw_mouse "$draw_mouse"
  -framerate "$fps"
  -video_size "${width}x${height}"
  -i "${DISPLAY}+${left},${top}"
  -c:v ffv1
)

if [[ -n "$duration" ]]; then
  record_args+=(-t "$duration")
fi

countdown 5

printf 'Recording %sx%s at %s,%s (%s fps)...\n' "$width" "$height" "$left" "$top" "$fps"
if [[ -z "$duration" ]]; then
  log "press q in this terminal to stop recording cleanly"
else
  log "press q in this terminal to stop recording early"
fi

recording_started_at="$(date +%s)"
ffmpeg "${record_args[@]}" "$video_path" &
ffmpeg_pid="$!"
recording_progress_logger "$ffmpeg_pid" "$recording_started_at" "$duration" &
progress_pid="$!"
keyboard_stop_watcher "$ffmpeg_pid" "$stop_request_path" &
keyboard_pid="$!"

ffmpeg_status=0
if ! wait "$ffmpeg_pid"; then
  ffmpeg_status=$?
fi
kill "$progress_pid" >/dev/null 2>&1 || true
wait "$progress_pid" 2>/dev/null || true
unset progress_pid
kill "$keyboard_pid" >/dev/null 2>&1 || true
wait "$keyboard_pid" 2>/dev/null || true
unset keyboard_pid

if [[ "$ffmpeg_status" -ne 0 && ! -f "$stop_request_path" ]]; then
  exit "$ffmpeg_status"
fi

log "raw capture written to $video_path"

palettegen_filter="setpts=PTS/${speed},fps=${fps},palettegen=stats_mode=diff"
paletteuse_filter="[0:v]setpts=PTS/${speed},fps=${fps}[x];[x][1:v]paletteuse=dither=bayer:bayer_scale=3:diff_mode=rectangle"

if [[ -n "$scale_width" ]]; then
  palettegen_filter="setpts=PTS/${speed},fps=${fps},scale=${scale_width}:-1:flags=lanczos,palettegen=stats_mode=diff"
  paletteuse_filter="[0:v]setpts=PTS/${speed},fps=${fps},scale=${scale_width}:-1:flags=lanczos[x];[x][1:v]paletteuse=dither=bayer:bayer_scale=3:diff_mode=rectangle"
fi

ffmpeg -y -hide_banner -loglevel error \
  -i "$video_path" \
  -vf "$palettegen_filter" \
  "$palette_path"
log "palette generated at $palette_path"

ffmpeg -y -hide_banner -loglevel error \
  -i "$video_path" \
  -i "$palette_path" \
  -lavfi "$paletteuse_filter" \
  "$output_path"
log "GIF encoded to $output_path"

if [[ "$optimize_gif" == "1" ]]; then
  require_command gifsicle
  log "optimizing GIF with gifsicle"
  gifsicle -O3 -b "$output_path"
fi

if command -v stat >/dev/null 2>&1; then
  size_bytes="$(stat -c '%s' "$output_path" 2>/dev/null || true)"
  if [[ -n "${size_bytes:-}" ]]; then
    log "output size: ${size_bytes} bytes"
  fi
fi

log "done: $output_path"
