# record-window-gif

![Screencast](screencast.gif)

Capturing a clean animated GIF of an X11 window or screen region usually means chaining `xwininfo`, `slop`, FFmpeg palette filters, and `gifsicle` by hand. `record-window-gif.sh` wraps that pipeline into a single Bash script with automatic Nix fallbacks for missing tools.

## Quick Start

Clone the repository and record a clicked X11 window:

```bash
git clone https://github.com/conao3/bash-record-window-gif.git
cd bash-record-window-gif
./record-window-gif.sh --output demo.gif
```

Press `q` in the terminal to stop recording early and finish encoding the GIF.

Record a dragged screen rectangle (via `slop`) for 5 seconds at 15 FPS:

```bash
./record-window-gif.sh --rectangle --duration 5 --fps 15 --output clip.gif
```

## Options

- `--rectangle`: drag a custom region with `slop` to record.
- `--duration SECONDS`: stop automatically after the given duration.
- `--fps N`: capture frame rate.
- `--delay SECONDS`: countdown delay before capture begins.
- `--output PATH`: destination `.gif` file path.
- `--scale WIDTH`: resize output width while preserving aspect ratio.
- `--optimize`: run `gifsicle` optimization on the encoded GIF.
- `--no-frame`: exclude window manager decorations when capturing a window.
- `--hide-cursor`: omit the mouse pointer from the recording.

Records via FFmpeg `x11grab` and can target a single window, a selected rectangle, or the root window.

## Testing

```bash
bash -n record-window-gif.sh
shellcheck record-window-gif.sh
python3 -B -m unittest discover -s tests -v
```

## License

Licensed under the [Apache-2.0 License](LICENSE). Copyright (c) conao3.
