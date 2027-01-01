"""Store the clean signed bundle with UTF-8 filenames and original Unix permissions."""
from pathlib import Path
import sys
import zipfile

bundle, output = map(Path, sys.argv[1:])
assert bundle.is_dir() and bundle.suffix == ".app"
with zipfile.ZipFile(output, "w", zipfile.ZIP_DEFLATED, compresslevel=8) as archive:
    for path in [bundle, *sorted(bundle.rglob("*"))]:
        if path.is_symlink():
            raise ValueError(f"Unexpected symlink in a standalone bundle: {path.name}")
        archive.write(path, path.relative_to(bundle.parent))
with zipfile.ZipFile(output) as archive:
    assert archive.testzip() is None
    assert archive.getinfo(bundle.name + "/Contents/MacOS/bloodCSV").external_attr >> 16 & 0o111
