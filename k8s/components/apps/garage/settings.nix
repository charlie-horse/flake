# How other components reach Garage (plain data). Nodes and copies:
# `garage` in cluster/definition.nix. Endpoint: `endpoint clusterDomain`,
# path-style URLs, region `region`. Each consumer has its own buckets and
# key: docs/k8s/apps.md#garage. Website endpoint: Service `webName`, port
# 80; the Host header names the bucket: `webHost <bucket>` (the bucket's
# name plus `webRootDomain`), or any other global alias of the bucket.
rec {
  namespace = "garage";
  name = "garage";
  image = "docker.io/dxflrs/garage:v2.5.0";
  s3Port = 3900;
  rpcPort = 3901;
  adminPort = 3903;
  webPort = 3902;
  webName = "${name}-web";
  webRootDomain = ".web.garage";
  webHost = bucket: "${bucket}${webRootDomain}";
  region = "garage";
  host = clusterDomain: "${name}.${namespace}.svc.${clusterDomain}";
  hostPort = clusterDomain: "${host clusterDomain}:${toString s3Port}";
  endpoint = clusterDomain: "http://${hostPort clusterDomain}";
}
