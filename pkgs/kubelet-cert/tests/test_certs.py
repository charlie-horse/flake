from dataclasses import replace
from datetime import timedelta

import pytest
from cryptography import x509
from cryptography.hazmat.primitives import serialization
from cryptography.x509.oid import NameOID

from conftest import NOW, pem, rsa_key, write_pair
from kubelet_cert import certs


@pytest.fixture
def entry(spec):
    return spec.certs[0]


@pytest.fixture
def paths(tmp_path):
    return str(tmp_path / "kubelet.pem"), str(tmp_path / "kubelet-key.pem")


def reason(paths, entry, now=NOW):
    return certs.renewal_reason(*paths, entry, now, 0.34)


def test_good_cert_needs_nothing(tmp_path, ca, key, entry, paths):
    write_pair(tmp_path, "kubelet", ca.sign_entry(key, entry), key)
    assert reason(paths, entry) is None
    assert not certs.needs_new(*paths, entry, NOW, 0.34)


def test_sans_compare_as_sets(tmp_path, ca, key, entry, paths):
    dns = tuple(reversed(entry.dns_names)) + entry.dns_names[:1]
    write_pair(tmp_path, "kubelet", ca.sign_entry(key, entry, dns=dns), key)
    assert reason(paths, entry) is None


def test_missing_files(entry, paths):
    assert reason(paths, entry) == "cert or key missing or unreadable"


def test_unparsable_cert(tmp_path, entry, paths):
    (tmp_path / "kubelet.pem").write_text("junk")
    (tmp_path / "kubelet-key.pem").write_text("junk")
    assert reason(paths, entry) == "cert or key missing or unreadable"


def test_key_mismatch(tmp_path, ca, key, entry, paths):
    write_pair(tmp_path, "kubelet", ca.sign_entry(key, entry), rsa_key())
    assert reason(paths, entry) == "key does not match cert"


def test_expired(tmp_path, ca, key, entry, paths):
    write_pair(tmp_path, "kubelet", ca.sign_entry(key, entry, start=NOW - timedelta(days=31)), key)
    assert reason(paths, entry) == "cert expired"


def test_due_for_renewal(tmp_path, ca, key, entry, paths):
    # 30-day cert with 9 days left: 9 < 0.34 * 30.
    write_pair(tmp_path, "kubelet", ca.sign_entry(key, entry, start=NOW - timedelta(days=21)), key)
    assert reason(paths, entry) == "cert is due for renewal"
    write_pair(tmp_path, "kubelet", ca.sign_entry(key, entry, start=NOW - timedelta(days=19)), key)
    assert reason(paths, entry) is None


@pytest.mark.parametrize(
    "override",
    [{"cn": "system:node:other"}, {"orgs": ()}, {"dns": ("localhost",)}, {"ips": ("127.0.0.1",)}],
)
def test_identity_differs(tmp_path, ca, key, entry, paths, override):
    write_pair(tmp_path, "kubelet", ca.sign_entry(key, entry, **override), key)
    assert reason(paths, entry) == "cert subject or SANs differ from the spec"


def test_new_key_is_pkcs1():
    k = certs.new_key(3072)
    assert k.key_size == 3072
    assert certs.key_pem(k).startswith(b"-----BEGIN RSA PRIVATE KEY-----")


def test_csr_contents(key, entry):
    csr = x509.load_pem_x509_csr(certs.make_csr(key, entry))
    assert csr.is_signature_valid
    assert csr.public_key().key_size == 2048
    assert [a.value for a in csr.subject.get_attributes_for_oid(NameOID.COMMON_NAME)] == ["system:node:nether"]
    assert [a.value for a in csr.subject.get_attributes_for_oid(NameOID.ORGANIZATION_NAME)] == ["system:nodes"]
    san = csr.extensions.get_extension_for_class(x509.SubjectAlternativeName).value
    assert san.get_values_for_type(x509.DNSName) == ["localhost", "nether", "nether.x.ts.net"]
    assert [str(i) for i in san.get_values_for_type(x509.IPAddress)] == ["100.1.2.3", "127.0.0.1"]


def test_csr_without_sans(key, spec):
    csr = x509.load_pem_x509_csr(certs.make_csr(key, spec.certs[1]))
    with pytest.raises(x509.ExtensionNotFound):
        csr.extensions.get_extension_for_class(x509.SubjectAlternativeName)


def test_usable_pair(tmp_path, ca, key, entry, paths):
    assert not certs.usable_pair(*paths, NOW)
    write_pair(tmp_path, "kubelet", ca.sign_entry(key, entry), key)
    assert certs.usable_pair(*paths, NOW)
    assert not certs.usable_pair(*paths, NOW + timedelta(days=60))
    write_pair(tmp_path, "kubelet", ca.sign_entry(key, entry), rsa_key())
    assert not certs.usable_pair(*paths, NOW)


def test_check_issued(ca, key, entry):
    chain = ca.sign_csr(certs.make_csr(key, entry))
    assert certs.check_issued(chain, key, entry).subject.rfc4514_string() == "CN=system:node:nether,O=system:nodes"
    with pytest.raises(ValueError, match="new key"):
        certs.check_issued(chain, rsa_key(), entry)
    with pytest.raises(ValueError, match="differs"):
        certs.check_issued(chain, key, replace(entry, dns_names=("other",)))


def test_check_issued_keeps_leaf_first(ca, key, entry):
    leaf_pem = ca.sign_csr(certs.make_csr(key, entry))
    other = pem(ca.sign(rsa_key(), "intermediate"))
    leaf = certs.check_issued(leaf_pem + other, key, entry)
    assert leaf.public_key().public_bytes(
        serialization.Encoding.DER, serialization.PublicFormat.SubjectPublicKeyInfo
    ) == key.public_key().public_bytes(serialization.Encoding.DER, serialization.PublicFormat.SubjectPublicKeyInfo)
