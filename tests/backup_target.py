"""Build the PBS client repository from the NAS desktop URL."""
from urllib.parse import urlsplit


def repository(desktop, user, store):
    url = urlsplit(desktop)
    host = url.hostname
    if not host or url.scheme not in ("http", "https"):
        raise ValueError("Expected an HTTP or HTTPS NAS desktop URL")
    # urlsplit removes IPv6 brackets. The PBS client needs them to separate
    # the address from the datastore. Never pass the desktop port to PBS.
    if ":" in host:
        host = f"[{host}]"
    return f"{user}@{host}:{store}"
