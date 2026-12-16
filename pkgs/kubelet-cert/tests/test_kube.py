import base64
import json
import os
import stat

import pytest

from conftest import b64
from kubelet_cert import kube


def test_kubeconfig_token(tmp_path):
    path = tmp_path / "kc"
    kube.write_kubeconfig(str(path), kube.kubeconfig("https://api:6443", "/ca.pem", token="abcdef.0123456789abcdef"))
    assert stat.S_IMODE(os.stat(path).st_mode) == 0o600
    cfg = json.loads(path.read_text())
    assert cfg["clusters"][0]["cluster"] == {"server": "https://api:6443", "certificate-authority": "/ca.pem"}
    assert cfg["users"][0]["user"] == {"token": "abcdef.0123456789abcdef"}
    assert cfg["current-context"] == "node"


def test_kubeconfig_cert():
    cfg = kube.kubeconfig("https://api:6443", "/ca.pem", cert=("/d/kubelet.pem", "/d/kubelet-key.pem"))
    assert cfg["users"][0]["user"] == {"client-certificate": "/d/kubelet.pem", "client-key": "/d/kubelet-key.pem"}


def test_kubeconfig_needs_one_auth():
    with pytest.raises(ValueError):
        kube.kubeconfig("https://api", "/ca.pem")
    with pytest.raises(ValueError):
        kube.kubeconfig("https://api", "/ca.pem", token="t", cert=("a", "b"))


def test_certificate_request(spec):
    m = kube.certificate_request(spec, spec.certs[1], b"CSR PEM")
    assert m == {
        "apiVersion": "cert-manager.io/v1",
        "kind": "CertificateRequest",
        "metadata": {
            "generateName": "kube-proxy-nether-",
            "namespace": "cluster-pki",
            "labels": {"pki.neurosis/node": "nether", "pki.neurosis/bootstrap": "kube-proxy"},
        },
        "spec": {
            "request": base64.b64encode(b"CSR PEM").decode(),
            "issuerRef": {"group": "cert-manager.io", "kind": "Issuer", "name": "k8s-ca"},
            "duration": "720h",
            "usages": ["digital signature", "key encipherment", "client auth"],
            "isCA": False,
        },
    }


def test_create_request():
    seen = {}

    def run(args, stdin):
        seen["args"], seen["stdin"] = args, json.loads(stdin)
        return json.dumps({"metadata": {"name": "kubelet-nether-abc12"}}).encode()

    assert kube.create_request(run, "/k", {"kind": "CertificateRequest"}) == "kubelet-nether-abc12"
    assert seen == {"args": ["--kubeconfig", "/k", "create", "-f", "-", "-o", "json"], "stdin": {"kind": "CertificateRequest"}}


def cr(*conds, cert=None) -> bytes:
    status = {"conditions": [dict(zip(("type", "status", "reason", "message"), c)) for c in conds]}
    if cert:
        status["certificate"] = b64(cert)
    return json.dumps({"status": status}).encode()


class Clock:
    def __init__(self):
        self.t = 0.0
        self.sleeps = []

    def __call__(self):
        return self.t

    def sleep(self, s):
        self.sleeps.append(s)
        self.t += s


def poll(responses, timeout=10):
    calls, clock = [], Clock()

    def run(args, stdin):
        calls.append(args)
        return responses[min(len(calls), len(responses)) - 1]

    pem = kube.wait_for_cert(run, "/k", "cluster-pki", "req-1", timeout, clock=clock, sleep=clock.sleep)
    return pem, calls, clock


def test_wait_ready_after_pending():
    pending = cr(("Approved", "True", "", ""), ("Ready", "False", "Pending", "waiting"))
    pem, calls, clock = poll([cr(), pending, cr(("Ready", "True", "Issued", ""), cert=b"PEM")])
    assert pem == b"PEM"
    assert len(calls) == 3 and clock.sleeps == [2, 2]
    assert calls[0] == ["--kubeconfig", "/k", "-n", "cluster-pki", "get", "certificaterequest", "req-1", "-o", "json"]


def test_ready_without_certificate_keeps_waiting():
    pem, calls, _ = poll([cr(("Ready", "True", "Issued", "")), cr(("Ready", "True", "Issued", ""), cert=b"PEM")])
    assert pem == b"PEM" and len(calls) == 2


@pytest.mark.parametrize(
    "cond, match",
    [
        (("Denied", "True", "Denied", "no policy"), "request denied: no policy"),
        (("InvalidRequest", "True", "", "bad csr"), "request invalidrequest: bad csr"),
        (("Ready", "False", "Failed", "signing failed"), "request failed: signing failed"),
    ],
)
def test_wait_fails_fast(cond, match):
    with pytest.raises(kube.KubeError, match=match):
        poll([cr(cond)])


def test_wait_timeout():
    with pytest.raises(kube.KubeError, match="probably not approved"):
        poll([cr(("Ready", "False", "Pending", ""))], timeout=10)


def test_wait_timeout_polls_until_deadline():
    clock, calls = Clock(), []

    def run(args, stdin):
        calls.append(clock.t)
        return cr()

    with pytest.raises(kube.KubeError):
        kube.wait_for_cert(run, "/k", "ns", "r", 6, clock=clock, sleep=clock.sleep)
    assert calls == [0, 2, 4, 6]
