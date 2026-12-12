# ASSEMBLY — a robotics demo written in ARM64 assembly

A 12-second, 960x540 / 30 fps robotics animation. Every pixel of every frame is
computed by hand-written AArch64 instructions — no graphics library, no shader
compiler, no framework. The program only calls `open`, `write` and `close` with
raw syscalls and streams RGBA frames into ffmpeg, which does the encoding (and
adds fade, grain, vignette and saturation as post only).

https://github.com/user-attachments/assets/88b4acd2-27cd-4bd6-9ed7-e185fb45f8de

Not seeing the video? `robotics.gif` is the same render as a GIF (440×248, 12 fps).

```
robotics.mp4   the render (360 frames, 12 s)
robotics.gif   the same render as a GIF, for players that cannot stream MP4
poster.png     a still
robotics.s     the renderer (~1.7k lines of assembly)
assets_*.inc   generated sine table + 5x7 bitmap font
tmp/           asset generator and build/render script
```

## Build and run

```sh
tmp/build.sh          # generate tables + assemble
tmp/build.sh render   # ... and pipe 360 frames into ffmpeg

# manual:
./robotics - 0 360 | ffmpeg -f rawvideo -pix_fmt rgba -s 960x540 -r 30 -i - out.mp4
./robotics frame.rgba 0 1      # single raw frame, for debugging
```

Arguments: `robotics <out|-> <first-frame> <count>`.

## What is in the frame

Drawn back to front, all in integer / scalar-FP arithmetic:

- **sky** – per-row gradient with a 1,024-entry sine-table-driven star field
  (150 deterministic stars, twinkling);
- **sun** – 172 px half-disc, 3-channel gradient, synthwave gap rows in the
  lower half;
- **skyline** – 24 procedurally placed towers with lit windows and antennas;
- **floor** – perspective grid derived from `Z = f / (y - horizon)`, with the
  horizontal lines phase-scrolled by the frame index, view-dependent line width
  and distance fade;
- **crates** – six boxes on a conveyor, projected with doubles, fogged by depth,
  with glowing lids, rails and vents;
- **robot arm** – 2-link forward kinematics (sine table), capsule signed-
  distance renderer with cylinder shading and additive rim halo, spherical
  joints, pedestal and a welding tool;
- **sparks** – 26 particles with per-spawn hashes, gravity and short lifetimes;
- **typography** – 5x7 bitmap font scaled 8x for the title with a four-way
  additive glow, plus the HUD and a live frame counter.

## Notes

- The renderer is ABI-clean: `x20` = frame, `x25` = horizon, `x26/x27` = sun.
  Helpers only touch `x0-x17` unless they save/restore `x19-x28`.
- Timing: 360 frames render and encode in a couple of seconds on an M-series
  Mac (the pipe is the bottleneck).
