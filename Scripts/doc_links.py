"""Check inline links used by the repository and the release notes."""

from pathlib import Path
import re
from urllib.parse import unquote, urlsplit

root = Path(__file__).resolve().parent.parent


def check_link(doc, url):
    """Return a local target and fragment, or None for an external link."""
    parts = urlsplit(url)
    if not url or any(c.isspace() for c in url) or ("#" in url and not parts.fragment):
        raise ValueError(f"Malformed link {url!r}")
    if parts.scheme == "https" and parts.hostname and parts.username is None:
        return None
    path = unquote(parts.path)
    if parts.scheme or parts.netloc or "?" in url or path.startswith("/") or "\\" in path:
        raise ValueError(f"Unsupported link {url!r}")

    # Compare each spelling before the filesystem can fold its case.
    dest = doc.parent if path else doc
    if path and path.split("/")[-1] in ("", ".", ".."):
        raise ValueError(f"Use a named target {url!r}")
    for name in path.split("/") if path else ():
        if not dest.is_dir():
            raise ValueError(f"Expected a directory in {url!r}")
        if name == ".":
            continue
        if name == ".." and dest != root:
            dest = dest.parent
        elif name in {p.name for p in dest.iterdir()}:
            dest = dest / name
            if dest.is_symlink():
                raise ValueError(f"Link crosses a symlink {url!r}")
        else:
            raise ValueError(f"Missing local path {url!r}")
    if parts.fragment:
        if not dest.is_file() or dest.suffix != ".md":
            raise ValueError(f"Expected a Markdown heading in {url!r}")
        headings = re.findall(r"^#{1,6} (.+)$", dest.read_text(), re.M)
        anchors = {re.sub(r"[^\w \-]", "", h.strip().lower()).replace(" ", "-") for h in headings}
        if unquote(parts.fragment) not in anchors:
            raise ValueError(f"Missing heading in {url!r}")
    return dest, parts.fragment
