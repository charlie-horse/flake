import base64
import json
import os
from dataclasses import replace
from datetime import timedelta

import pytest

from conftest import NOW, write_pair
from kubelet_cert import cli, kube, store


class FakeCluster:
    """Stands in for kubectl: signs each created request with the test CA."""

    def __init__(self, ca):
        self.ca, self.requests, self.kubeconfigs = ca, {}, []

    def __call__(self, args, stdin):
        self.kubeconfigs.append(json.load(open(args[1])))
        if "create" in args:
            obj = json.loads(stdin)
            name = obj["metadata"]["generateName"] + str(len(self.requests))
            self.requests[name] = obj
            return json.dumps({"metadata": {"name": name}}).encode()
        name = args[args.index("certificaterequest") + 1]
        csr = base64.b64decode(self.requests[name]["spec"]["request"])
        status = {"conditions": [{"type": "Ready", "status": "True"}], "certificate": base64.b64encode(self.ca.sign_csr(csr)).decode()}
        return json.dumps({"status": status}).encode()


TOKEN = "abc123.0123456789abcdef"


@pytest.mark.parametrize("text", ["abc123.0123456789abcdef", "  abc123.0123456789abcdef\n"])
def test_read_token(tmp_path, text):
    (tmp_path / "t").write_text(text)
    assert cli.read_token(str(tmp_path / "t")) == TOKEN


@pytest.mark.parametrize("text", ["", "ABC123.0123456789abcdef", "abc12.0123456789abcdef", "abc123:0123456789abcdef", "abc123.0123456789abcdef0"])
def test_read_token_rejects(tmp_path, text):
    (tmp_path / "t").write_text(text)
    with pytest.raises(cli.CertError):
        cli.read_token(str(tmp_path / "t"))


def test_read_token_missing(tmp_path):
    assert cli.read_token(str(tmp_path / "t")) is None


def test_auth_without_token_points_to_docs(spec):
    with pytest.raises(cli.CertError, match="kubelet-bootstrap"):
        cli.choose_auth(spec, spec.certs[0], NOW)


def test_auth_kubelet_requires_cert(spec, tmp_path):
    (tmp_path / "bootstrap-token").write_text(TOKEN)
    with pytest.raises(cli.CertError, match="valid kubelet cert"):
        cli.choose_auth(spec, spec.certs[1], NOW)
    assert cli.choose_auth(spec, spec.certs[0], NOW) == cli.Auth(token=TOKEN)


def test_auth_prefers_valid_kubelet_cert(spec, tmp_path, ca, key):
    (tmp_path / "bootstrap-token").write_text(TOKEN)
    write_pair(tmp_path, "kubelet", ca.sign_entry(key, spec.certs[0]), key)
    want = cli.Auth(cert=store.paths(spec.dir, "kubelet"))
    assert cli.choose_auth(spec, spec.certs[0], NOW) == want
    assert cli.choose_auth(spec, spec.certs[1], NOW) == want
    assert cli.choose_auth(spec, spec.certs[0], NOW + timedelta(days=60)) == cli.Auth(token=TOKEN)


def test_first_run_bootstraps_then_uses_kubelet_cert(spec, tmp_path, ca, monkeypatch):
    monkeypatch.setattr(cli, "datetime", type("D", (), {"now": staticmethod(lambda tz: NOW)}))
    (tmp_path / "bootstrap-token").write_text(TOKEN + "\n")
    cluster = FakeCluster(ca)
    cli.run(replace(spec, key_size=2048), cluster)
    assert [k["users"][0]["user"] for k in cluster.kubeconfigs] == [{"token": TOKEN}] * 2 + [
        {"client-certificate": str(tmp_path / "kubelet.pem"), "client-key": str(tmp_path / "kubelet-key.pem")}
    ] * 2
    assert not (tmp_path / "bootstrap-token").exists()
    assert sorted(os.listdir(tmp_path)) == ["kube-proxy-key.pem", "kube-proxy.pem", "kubelet-key.pem", "kubelet.pem"]
    # A second run finds both certs valid and calls nothing.
    cluster.kubeconfigs.clear()
    cli.run(spec, cluster)
    assert cluster.kubeconfigs == []


def test_main_reports_errors(spec, tmp_path, capsys):
    p = tmp_path / "spec.json"
    p.write_text("{}")
    assert cli.main(["--spec", str(p)]) == 1
    assert "error" in capsys.readouterr().err


def test_main_kube_error_exits_nonzero(spec, monkeypatch, capsys):
    def boom(spec):
        raise kube.KubeError("request denied: nope")

    monkeypatch.setattr(cli, "load_spec", lambda p: spec)
    monkeypatch.setattr(cli, "run", boom)
    assert cli.main(["--spec", "x"]) == 1
    assert "request denied" in capsys.readouterr().err
