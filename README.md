# Record Window GIF

Record an X11 window, a selected rectangle, or the root window as an animated GIF. The command shows the capture mode, coordinates, and countdown in the terminal before it starts.

```sh
./record-window-gif.sh --help
./record-window-gif.sh --duration 3 --fps 12 --delay 2 --output "demo clip.gif"
./record-window-gif.sh --rectangle --duration 2 --scale 480 --optimize
```

The default mode prompts you to click a window, includes its frame and mouse pointer, and writes `screencast.gif`. Use `--no-frame` or `--hide-cursor` if you don't want either. `--delay` accepts 0–3600 whole seconds and defaults to 5. Press `q` in the controlling terminal to stop and encode; without a controlling terminal, specify `--duration`.

The output must have a `.gif` suffix and an existing writable parent directory. A successful capture replaces a regular file at that path. A failed capture, encode, or optimization leaves any existing file untouched.

## Dependencies

- Linux with Bash, GNU coreutils, grep, and X11 (with `DISPLAY` set).
- FFmpeg with `x11grab`. Window/root mode also uses `xwininfo` and `awk`; rectangle mode uses `slop` instead.
- `gifsicle` only with `--optimize`.

If selected capture tools are missing or FFmpeg lacks `x11grab`, the script tries an ad-hoc Nix shell when `nix` is available. Cold Nix setups may need to download packages.

## Checks

```sh
bash -n record-window-gif.sh
shellcheck record-window-gif.sh
python3 -B -m unittest discover -s tests -v
```

Tests substitute local fake capture and optimization tools. They do not need a display, credentials, or a running recording session.
