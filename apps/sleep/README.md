# Sleep

Choose **Sleep** to animate the TARDIS into a London street and suspend. A short **Power** press wakes it, animates the TARDIS out, and returns to the previous app or Home. The current animation schedules frames one second apart. The firmware suspends and wakes the device, restores Wi-Fi, and triggers a Weather refresh after reconnecting.

`make sleep` writes `build/kindle-sleep.zip`. The animation code and icon come from [src](src/), and the build reuses the verified 600 × 800 grayscale frames in the December 6 Sleep ZIP. To regenerate those frames with the included foreground, use FFmpeg on PATH and run:

```powershell
python -B tools/build.py sleep --artwork apps/sleep/src/tardis.webp
```

The builder uses [sleep-london.webp](src/sleep-london.webp) as the background and accepts a replacement foreground via the same argument. Update `KindleCustom/Sleep/` using the [common app update procedure](../../README.md#ready-to-use-packages). Check both suspend and Power-button wake after updating.
