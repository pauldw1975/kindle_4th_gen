"""Read source by the names used in the firmware and app builders."""

from pathlib import Path


PROJECT = Path(__file__).resolve().parents[2]
SOURCE_DIRS = (
    PROJECT / "firmware/src",
    PROJECT / "shared/src",
    *sorted((PROJECT / "apps").glob("*/src")),
)


def source(name):
    matches = [directory / name for directory in SOURCE_DIRS if (directory / name).is_file()]
    if len(matches) != 1:
        raise ValueError(f"Expected one source file named {name}, found {len(matches)}")
    return matches[0].read_text(encoding="utf-8").encode("utf-8")
