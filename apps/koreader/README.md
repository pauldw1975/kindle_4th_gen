# KOReader

KOReader opens the existing `documents/` library or resumes the current book and position. The separate package and bundled reader use the same p3 settings, recent books, reading history, and per-book sidecars. While the Kindle and computer share a network, KOReader's Calibre tool can receive books into `/mnt/us/documents`.

`make koreader` uses Python, the [firmware build VM and pinned RAM archive](../../firmware/README.md#build-inputs), and [the package builder](src/build_koreader_app.py) to produce `build/kindle-koreader.zip`. The release packages upstream KOReader **v2026.07.1** for Kindle. Its complete runtime is a checked input. Local reader configuration, packaging, and loader code live in [src](src/). The shared [reader patch](../../shared/src/reader_weather_patch.lua) connects it to Home and the custom apps.

To package a different upstream Kindle ZIP, use:

```powershell
python -B tools/build.py koreader --koreader-zip C:\path\to\koreader.zip --koreader-sha256 <verified-sha256>
```

The external package carries a 64 MiB read-only ext3 image and a checksum manifest. It updates `KindleCustom/KOReader/` via the [common app update procedure](../../README.md#ready-to-use-packages). Check that an existing book opens after restart. The firmware selects its bundled reader if the external package is absent, fails verification, or fails startup.
