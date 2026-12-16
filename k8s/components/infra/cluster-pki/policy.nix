# Shared by issuers.nix and bootstrap.nix: a leaf's labels, its Issuer and
# the CertificateRequestPolicy that allows exactly that leaf.
{ lib }:
let
  inherit (import ./settings.nix)
    issuers
    keySize
    labelNode
    labelCA
    ;

  # approver-policy denies any field the policy leaves out.
  exactly =
    values:
    lib.optionalAttrs (values != [ ]) {
      inherit values;
      required = true;
    };
in
rec {
  labels = l: {
    ${labelNode} = l.node;
    ${labelCA} = l.ca;
  };

  issuerRef = l: {
    group = "cert-manager.io";
    kind = "Issuer";
    name = issuers.${l.ca};
  };

  # One per leaf: a policy allows CN and O independently, so a per-Issuer
  # policy could not tie system:masters to cluster-admin.
  policy = namespace: duration: l: {
    metadata.labels = labels l;
    spec = {
      selector = {
        issuerRef = issuerRef l;
        namespace.matchNames = [ namespace ];
      };
      allowed = {
        commonName = {
          value = l.commonName;
          required = true;
        };
        isCA = false;
        inherit (l) usages;
      }
      // lib.optionalAttrs (l.organizations != [ ]) { subject.organizations = exactly l.organizations; }
      // lib.optionalAttrs (l.dnsNames != [ ]) { dnsNames = exactly l.dnsNames; }
      // lib.optionalAttrs (l.ipAddresses != [ ]) { ipAddresses = exactly l.ipAddresses; };
      constraints = {
        maxDuration = duration;
        privateKey = {
          algorithm = "RSA";
          minSize = keySize;
          maxSize = keySize;
        };
      };
    };
  };
}
