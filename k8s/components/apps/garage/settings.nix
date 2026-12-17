# How other components reach Garage (plain data). Nodes and copies:
# `garage` in cluster/definition.nix. Endpoint: `endpoint clusterDomain`,
# path-style URLs, region `region`. Each consumer has its own buckets and
# key: docs/k8s/apps.md#garage
rec {
  namespace = "garage";
  name = "garage";
  image = "docker.io/dxflrs/garage:v2.5.0";
  s3Port = 3900;
  rpcPort = 3901;
  adminPort = 3903;
  region = "garage";
  host = clusterDomain: "${name}.${namespace}.svc.${clusterDomain}";
  endpoint = clusterDomain: "http://${host clusterDomain}:${toString s3Port}";
}
