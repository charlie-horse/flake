rec {
  namespace = "cluster-pki";

  # CA name -> Issuer and its CA Secret (k8s/secrets/cluster-pki/<name>.sops.yaml).
  issuers = {
    k8s = "k8s-ca";
    etcd = "etcd-ca";
    front-proxy = "front-proxy-ca";
  };

  keySize = 2048;
  duration = "8760h";
  renewBefore = "720h";

  # Leaves a node requests itself (certs = "bootstrap", bootstrap.nix): their
  # life, and the group its bootstrap token adds (<prefix>:<node>).
  bootstrapDuration = "720h";
  bootstrapGroupPrefix = "system:bootstrappers:neurosis";

  labelNode = "pki.neurosis/node";
  labelCA = "pki.neurosis/ca";
}
