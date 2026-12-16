import os
import stat

from kubelet_cert import store


def mode(path) -> int:
    return stat.S_IMODE(os.stat(path).st_mode)


def test_install_modes(tmp_path):
    d = tmp_path / "certs"
    store.ensure_dir(str(d))
    assert mode(d) == 0o755
    store.install(str(d), "kubelet", b"KEY", b"CERT")
    cert, key = store.paths(str(d), "kubelet")
    assert open(key, "rb").read() == b"KEY" and mode(key) == 0o600
    assert open(cert, "rb").read() == b"CERT" and mode(cert) == 0o644
    assert sorted(os.listdir(d)) == ["kubelet-key.pem", "kubelet.pem"]


def test_install_renames_key_then_cert(tmp_path):
    calls = []

    def rename(src, dst):
        calls.append(os.path.basename(dst))
        # Both files are fully written before the first rename.
        assert (tmp_path / "kubelet.pem.tmp").read_bytes() == b"CERT"
        os.replace(src, dst)

    store.install(str(tmp_path), "kubelet", b"KEY", b"CERT", rename=rename)
    assert calls == ["kubelet-key.pem", "kubelet.pem"]


def test_crash_between_renames_keeps_old_cert(tmp_path):
    store.install(str(tmp_path), "kubelet", b"OLDKEY", b"OLDCERT")

    def crash_after_key(src, dst):
        if dst.endswith("kubelet.pem"):
            raise KeyboardInterrupt
        os.replace(src, dst)

    try:
        store.install(str(tmp_path), "kubelet", b"NEWKEY", b"NEWCERT", rename=crash_after_key)
    except KeyboardInterrupt:
        pass
    cert, key = store.paths(str(tmp_path), "kubelet")
    assert open(key, "rb").read() == b"NEWKEY"
    assert open(cert, "rb").read() == b"OLDCERT"
