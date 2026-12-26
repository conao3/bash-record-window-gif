#!/usr/bin/env bash

set -euo pipefail

usage() {
  cat <<'USAGE'
Usage:
  record-window-gif.sh [options]

Options:
  -o, --output PATH       Output GIF path (default: screencast.gif)
      --fps N             Capture FPS (default: 24)
      --duration SEC      Capture duration in seconds
      --delay SEC         Countdown in whole seconds, 0–3600 (default: 5)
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
  - This script requires X11. Missing capture tools are supplied by an ad-hoc
    nix shell when Nix is available.
  - Press q in the terminal to stop recording. Without --duration, a terminal
    is required so the recording can be stopped.
  - The output must be a .gif file in an existing directory. A successful
    recording replaces an existing file; a failed one leaves it untouched.
USAGE
}

log() {
  printf '[record-window-gif] %s\n' "$*" >&2
}

fail() {
  printf 'error: %s\n' "$*" >&2
  exit 1
}

require_value() {
  [[ $# -ge 2 && -n "$2" ]] || fail "missing value for $1"
}

positive_decimal() {
  [[ $1 =~ ^[0-9]+([.][0-9]+)?$ && $1 == *[1-9]* ]]
}

countdown() {
  local remaining
  for ((remaining = $1; remaining >= 1; remaining--)); do
    log "recording starts in ${remaining}s"
    sleep 1
  done
}

recording_progress_logger() {
  local capture_pid="$1" started_at="$2" planned_duration="$3" sleeper
  trap 'if [[ -n ${sleeper:-} ]]; then kill "$sleeper" 2>/dev/null || true; wait "$sleeper" 2>/dev/null || true; fi; exit 0' TERM
  while kill -0 "$capture_pid" 2>/dev/null; do
    sleep 5 &
    sleeper=$!
    wait "$sleeper"
    unset sleeper
    kill -0 "$capture_pid" 2>/dev/null || break

    local now elapsed
    now="$(date +%s)"
    elapsed=$((now - started_at))
    if [[ -n "$planned_duration" ]]; then
      log "recording... elapsed ${elapsed}s / planned ${planned_duration}s"
    else
      log "recording... elapsed ${elapsed}s"
    fi
  done
}

keyboard_stop_watcher() {
  local capture_pid="$1" stop_request_path="$2" key status
  while kill -0 "$capture_pid" 2>/dev/null; do
    if IFS= read -r -s -n 1 -t 0.05 key; then
      case "$key" in
        q|Q)
          log "stop requested by user"
          : > "$stop_request_path"
          kill -TERM "$capture_pid" 2>/dev/null || true
          return
          ;;
      esac
    else
      status=$?
      # Bash returns >128 on timeout. EOF or a terminal error should stop polling.
      ((status > 128)) || return 0
    fi
  done
}

require_command() {
  command -v "$1" >/dev/null 2>&1 || fail "required command not found: $1"
}

has_x11grab() {
  # Read the full FFmpeg output so grep cannot cause upstream SIGPIPE.
  LC_ALL=C ffmpeg -hide_banner -devices 2>/dev/null |
    grep -E '^[[:space:]]*D[^[:space:]]*[[:space:]]+x11grab([[:space:]]|$)' >/dev/null
}

ensure_runtime() {
  local cmd retry=0
  local capture_tools=(ffmpeg) nix_packages=(nixpkgs#ffmpeg-full)
  case "$selection_mode" in
    rectangle) capture_tools+=(slop); nix_packages+=(nixpkgs#slop) ;;
    *) capture_tools+=(xwininfo); nix_packages+=(nixpkgs#xwininfo) ;;
  esac
  if [[ $optimize_gif == 1 ]]; then
    capture_tools+=(gifsicle)
    nix_packages+=(nixpkgs#gifsicle)
  fi

  for cmd in "${capture_tools[@]}"; do
    if ! command -v "$cmd" >/dev/null 2>&1; then
      log "capture command unavailable: $cmd"
      retry=1
    fi
  done
  if ((retry == 0)) && ! has_x11grab; then
    retry=1
    log "ffmpeg does not provide x11grab"
  fi
  if ((retry == 0)); then
    return
  fi
  if [[ ${RECORD_WINDOW_GIF_IN_NIX_SHELL:-0} == 1 ]]; then
    fail "required capture tools are still unavailable inside nix shell"
  fi
  for cmd in nix dirname basename env; do
    require_command "$cmd"
  done
  log "launching ad-hoc nix shell for the selected capture tools"
  local script_path
  script_path="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)/$(basename -- "${BASH_SOURCE[0]}")"
  exec nix shell "${nix_packages[@]}" --command env RECORD_WINDOW_GIF_IN_NIX_SHELL=1 bash "$script_path" "${ORIGINAL_ARGS[@]}"
}

ORIGINAL_ARGS=("$@")
output_path=screencast.gif
fps=24
duration=
delay=5
speed=1.2
scale_width=
selection_mode=window
include_frame=1
draw_mouse=1
optimize_gif=0

while (($# > 0)); do
  case "$1" in
    -o|--output|--fps|--duration|--delay|--speed|--scale)
      require_value "$@"
      case "$1" in
        -o|--output) output_path=$2 ;;
        --fps) fps=$2 ;;
        --duration) duration=$2 ;;
        --delay) delay=$2 ;;
        --speed) speed=$2 ;;
        --scale) scale_width=$2 ;;
      esac
      shift 2
      ;;
    --window|--rectangle|--root) selection_mode=${1#--}; shift ;;
    --no-frame) include_frame=0; shift ;;
    --hide-cursor) draw_mouse=0; shift ;;
    --optimize) optimize_gif=1; shift ;;
    -h|--help) usage; exit 0 ;;
    *) fail "unknown option: $1 (see --help)" ;;
  esac
done

positive_decimal "$fps" || fail "--fps must be a positive decimal number"
[[ -z $duration ]] || positive_decimal "$duration" || fail "--duration must be a positive decimal number"
positive_decimal "$speed" || fail "--speed must be a positive decimal number"
[[ -z $scale_width || ($scale_width =~ ^[0-9]+$ && $scale_width == *[1-9]*) ]] ||
  fail "--scale must be a positive integer"
[[ $delay =~ ^0*([0-9]{1,4})$ ]] || fail "--delay must be a whole number from 0 to 3600"
delay=$((10#${BASH_REMATCH[1]}))
((delay <= 3600)) || fail "--delay must be a whole number from 0 to 3600"

[[ $output_path == *.gif ]] || fail "output path must end with .gif"
[[ $output_path == /* ]] || output_path="$PWD/$output_path"
output_dir="${output_path%/*}"
output_dir="${output_dir:-/}"
[[ -d $output_dir && -w $output_dir ]] || fail "output directory does not exist or is not writable: $output_dir"
check_output_path() {
  [[ ! -L $output_path && (! -e $output_path || -f $output_path) ]] ||
    fail "output path is not a regular file: $output_path"
}
check_output_path

[[ ${XDG_SESSION_TYPE:-x11} == x11 ]] || fail "this script supports X11 only"
[[ -n ${DISPLAY:-} ]] || fail "DISPLAY must be set to an X11 display"

# Open the terminal once. Background children do not reliably have usable stdin.
terminal_fd=""
if { exec {terminal_fd}</dev/tty; } 2>/dev/null; then
  :
elif [[ -z $duration ]]; then
  fail "use --duration when running without a controlling terminal"
fi

for cmd in grep mktemp rm mv date sleep; do
  require_command "$cmd"
done
if [[ $selection_mode != rectangle ]]; then
  require_command awk
fi
ensure_runtime

select_geometry() {
  local info left top width height
  case "$selection_mode" in
    root)
      log "reading root window geometry"
      info="$(LC_ALL=C xwininfo -root)" || return
      left=0
      top=0
      ;;
    rectangle)
      log "select a rectangle to record"
      slop -f "%x %y %w %h"
      return
      ;;
    window)
      local frame_arg=()
      log "click the window to record"
      if [[ $include_frame == 1 ]]; then
        frame_arg=(-frame)
      fi
      info="$(LC_ALL=C xwininfo "${frame_arg[@]}")" || return
      left="$(awk -F': *' '/^[[:space:]]*Absolute upper-left X:/ {print $2; exit}' <<<"$info")"
      top="$(awk -F': *' '/^[[:space:]]*Absolute upper-left Y:/ {print $2; exit}' <<<"$info")"
      ;;
  esac
  width="$(awk -F': *' '/^[[:space:]]*Width:/ {print $2; exit}' <<<"$info")"
  height="$(awk -F': *' '/^[[:space:]]*Height:/ {print $2; exit}' <<<"$info")"
  printf '%s %s %s %s\n' "$left" "$top" "$width" "$height"
}

geometry="$(select_geometry)" || fail "capture selection failed or was canceled"
IFS=$' \t' read -r left top width height extra <<<"$geometry"
if [[ $geometry == *$'\n'* || -n $extra || ! $left =~ ^-?[0-9]+$ || ! $top =~ ^-?[0-9]+$ ||
      ! $width =~ ^[0-9]+$ || ! $height =~ ^[0-9]+$ || $width != *[1-9]* || $height != *[1-9]* ]]; then
  fail "failed to determine capture geometry"
fi

stop_child() {
  local pid="$1"
  if [[ -n $pid ]]; then
    kill -TERM "$pid" 2>/dev/null || true
    wait "$pid" 2>/dev/null || true
  fi
}

cleanup() {
  stop_child "${progress_pid:-}"
  stop_child "${ffmpeg_pid:-}"
  if [[ -n ${tmpdir:-} ]]; then rm -rf -- "$tmpdir"; fi
  if [[ -n ${output_tmpdir:-} ]]; then rm -rf -- "$output_tmpdir"; fi
}

# Cleanup must only act on resources acquired by this invocation.
tmpdir=
output_tmpdir=
ffmpeg_pid=
progress_pid=
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

umask 077
tmpdir="$(mktemp -d -- "${TMPDIR:-/tmp}/record-window-gif.XXXXXX")"
output_tmpdir="$(mktemp -d -- "$output_dir/.record-window-gif.XXXXXX")"
video_path="$tmpdir/capture.mkv"
palette_path="$tmpdir/palette.png"
stop_request_path="$tmpdir/stop-requested"
staged_output="$output_tmpdir/output.gif"

record_args=(
  -y -hide_banner -loglevel error -nostdin -f x11grab
  -draw_mouse "$draw_mouse" -framerate "$fps" -video_size "${width}x${height}"
  -i "${DISPLAY}+${left},${top}" -c:v ffv1
)
if [[ -n $duration ]]; then
  record_args+=(-t "$duration")
fi

countdown "$delay"
printf 'Recording %sx%s at %s,%s (%s fps)...\n' "$width" "$height" "$left" "$top" "$fps"
if [[ -n ${terminal_fd:-} ]]; then
  log "press q in this terminal to stop recording"
fi

recording_started_at="$(date +%s)"
ffmpeg "${record_args[@]}" "$video_path" &
ffmpeg_pid=$!
recording_progress_logger "$ffmpeg_pid" "$recording_started_at" "$duration" &
progress_pid=$!
if [[ -n ${terminal_fd:-} ]]; then
  keyboard_stop_watcher "$ffmpeg_pid" "$stop_request_path" <&"$terminal_fd"
fi

ffmpeg_status=0
wait "$ffmpeg_pid" || ffmpeg_status=$?
unset ffmpeg_pid
stop_child "$progress_pid"
unset progress_pid

if ((ffmpeg_status != 0)) && [[ ! -f $stop_request_path ]]; then
  log "ffmpeg capture failed (exit $ffmpeg_status)"
  exit "$ffmpeg_status"
fi
[[ -s $video_path ]] || fail "ffmpeg did not produce a usable capture"

video_filter="setpts=PTS/${speed},fps=${fps}"
if [[ -n $scale_width ]]; then
  video_filter+=",scale=${scale_width}:-1:flags=lanczos"
fi
ffmpeg -y -hide_banner -loglevel error -nostdin -i "$video_path" \
  -vf "$video_filter,palettegen=stats_mode=diff" "$palette_path"
ffmpeg -y -hide_banner -loglevel error -nostdin -i "$video_path" -i "$palette_path" \
  -lavfi "[0:v]${video_filter}[x];[x][1:v]paletteuse=dither=bayer:bayer_scale=3:diff_mode=rectangle" \
  "$staged_output"

if [[ $optimize_gif == 1 ]]; then
  log "optimizing GIF with gifsicle"
  gifsicle -O3 -b "$staged_output"
fi

[[ -s $staged_output ]] || fail "encoding produced an empty GIF"
check_output_path
mv -fT -- "$staged_output" "$output_path"
log "done: $output_path"
