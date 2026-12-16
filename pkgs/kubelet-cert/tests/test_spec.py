import json

import pytest

from conftest import spec_dict
from kubelet_cert.spec import SpecError, load_spec, parse_duration, parse_spec


def test_load_spec(tmp_path):
    p = tmp_path / "spec.json"
    p.write_text(json.dumps(spec_dict(tmp_path)))
    s = load_spec(str(p))
    assert s.node == "nether" and s.key_size == 2048 and s.renew_fraction == 0.34
    assert [c.name for c in s.certs] == ["kubelet", "kube-proxy"]
    assert s.certs[0].ip_addresses == ("100.1.2.3", "127.0.0.1")
    assert s.certs[1].dns_names == ()


def test_load_spec_bad_json(tmp_path):
    p = tmp_path / "spec.json"
    p.write_text("{")
    with pytest.raises(SpecError, match="not valid JSON"):
        load_spec(str(p))


@pytest.mark.parametrize(
    "change, match",
    [
        (lambda d: d.pop("server"), "missing 'server'"),
        (lambda d: d.update(keySize="2048"), "wrong type"),
        (lambda d: d.update(keySize=1024), "keySize"),
        (lambda d: d.update(renewFraction=1.5), "renewFraction"),
        (lambda d: d.update(server="http://x"), "https"),
        (lambda d: d.update(node="Nether_1"), "DNS-1123"),
        (lambda d: d.update(duration="30d"), "bad duration"),
        (lambda d: d.update(timeoutSeconds=0), "timeoutSeconds"),
        (lambda d: d.update(certs=[]), "non-empty"),
        (lambda d: d["certs"].append(dict(d["certs"][0])), "unique"),
        (lambda d: d["certs"][0].update(auth="password"), "auth"),
        (lambda d: d["certs"][0].update(ipAddresses=["nope"]), "not an IP"),
        (lambda d: d["certs"][0].update(dnsNames=[""]), "non-empty strings"),
        (lambda d: d["certs"][1].update(usages=[]), "usages"),
    ],
)
def test_parse_spec_rejects(tmp_path, change, match):
    d = spec_dict(tmp_path)
    change(d)
    with pytest.raises(SpecError, match=match):
        parse_spec(d)


@pytest.mark.parametrize("text, seconds", [("30m", 1800), ("1h", 3600), ("2h30m", 9000), ("45s", 45), ("720h", 2592000)])
def test_parse_duration(text, seconds):
    assert parse_duration(text) == seconds


@pytest.mark.parametrize("text", ["", "1d", "h", "0m", "1.5h", "30m1h", "-1h"])
def test_parse_duration_rejects(text):
    with pytest.raises(SpecError):
        parse_duration(text)
