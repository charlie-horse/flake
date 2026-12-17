# How other components reach Garage (plain data). Clusters and their nodes:
# `garage` in cluster/definition.nix. Endpoint of cluster `c`:
# `endpoint c clusterDomain`, path-style URLs, region `region`. Each
# consumer has its own buckets and key: docs/k8s/apps.md#garage
rec {
  namespace = "garage";
  image = "docker.io/dxflrs/garage:v2.5.0";
  s3Port = 3900;
  rpcPort = 3901;
  adminPort = 3903;
  region = "garage";
  host = cluster: clusterDomain: "${cluster}.${namespace}.svc.${clusterDomain}";
  endpoint = cluster: clusterDomain: "http://${host cluster clusterDomain}:${toString s3Port}";
}
