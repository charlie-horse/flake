# Names shared by the nix-cache files (plain data).
rec {
  namespace = "nix-cache";
  # Home node of niks3 and its database (node-local volume).
  node = "r440";

  # sops: k8s/secrets/nix-cache/niks3.sops.yaml.
  secretName = "niks3";

  niks3 = {
    name = "niks3";
    image = "ghcr.io/mic92/niks3:v1.19.0@sha256:732f9006ee9fb9a68fbffc9570e0d4b9766e451ff25451d7ff7ce465b95ef320";
    port = 5751;
    labels."app.kubernetes.io/name" = "niks3";
  };

  db = {
    name = "niks3-postgres";
    database = "niks3";
    user = "niks3";
    image = "docker.io/library/postgres:18.7-trixie";
    labels = {
      "app.kubernetes.io/name" = "postgresql";
      "app.kubernetes.io/instance" = "niks3";
    };
    password.secretKeyRef = {
      name = secretName;
      key = "db-password";
    };
  };
}
