"""Atomic install of a key and cert pair into the cert directory."""

import os


def paths(directory: str, name: str) -> tuple[str, str]:
    """(cert path, key path) for cert `name`."""
    return os.path.join(directory, f"{name}.pem"), os.path.join(directory, f"{name}-key.pem")


def ensure_dir(directory: str) -> None:
    os.makedirs(directory, mode=0o755, exist_ok=True)
    os.chmod(directory, 0o755)


def _write_temp(path: str, data: bytes, mode: int) -> str:
    tmp = f"{path}.tmp"
    fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, mode)
    try:
        os.fchmod(fd, mode)
        os.write(fd, data)
        os.fsync(fd)
    finally:
        os.close(fd)
    return tmp


def install(directory: str, name: str, key_pem: bytes, cert_pem: bytes, rename=os.replace) -> None:
    """Write both files to temp names, then rename the key and then the cert.

    A crash between the renames leaves a new key next to the old cert; the
    next run sees the mismatch and issues a new cert.
    """
    cert_path, key_path = paths(directory, name)
    key_tmp = _write_temp(key_path, key_pem, 0o600)
    cert_tmp = _write_temp(cert_path, cert_pem, 0o644)
    rename(key_tmp, key_path)
    rename(cert_tmp, cert_path)
    fd = os.open(directory, os.O_RDONLY)
    try:
        os.fsync(fd)
    finally:
        os.close(fd)
