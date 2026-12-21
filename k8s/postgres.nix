# PostgreSQL as a plain StatefulSet (official postgres image, `db.image`):
# one instance, a Service named `db.name` on port 5432, data in a node-local
# volume (localVolume) at `path` on `node`. `db` is the component's settings
# (name, database, user, image, labels, password as an env `valueFrom`).
# `pgdata`, when set, is passed as the PGDATA env var; `mountPath` is where
# the volume is mounted. Exposed as k8sLib.postgres (./lib.nix); returns a
# module fragment, put it in `imports`.
#
# The image's entrypoint starts as root, creates and chowns PGDATA (by
# default /var/lib/postgresql/<major>/docker, under the mount) and drops to
# the postgres user, so the pod is `baseline`, not `restricted`.
{ localVolume }:
{
  namespace,
  db,
  node,
  path,
  size,
  pgdata ? null,
  mountPath ? "/var/lib/postgresql",
}:
let
  pgIsReady = [
    "pg_isready"
    "-U"
    db.user
    "-d"
    db.database
  ];
in
{
  imports = [
    (localVolume {
      inherit
        namespace
        node
        path
        size
        ;
      name = db.name;
    })
  ];

  resources.apps.v1.StatefulSet.${db.name} = {
    metadata = {
      inherit namespace;
      labels = db.labels;
    };
    spec = {
      serviceName = db.name;
      replicas = 1;
      selector.matchLabels = db.labels;
      template = {
        metadata.labels = db.labels;
        spec = {
          securityContext.seccompProfile.type = "RuntimeDefault";
          terminationGracePeriodSeconds = 60;
          containers = [
            {
              name = "postgresql";
              inherit (db) image;
              env = [
                {
                  name = "POSTGRES_DB";
                  value = db.database;
                }
                {
                  name = "POSTGRES_USER";
                  value = db.user;
                }
                {
                  name = "POSTGRES_PASSWORD";
                  valueFrom = db.password;
                }
              ]
              ++ (
                if pgdata == null then
                  [ ]
                else
                  [
                    {
                      name = "PGDATA";
                      value = pgdata;
                    }
                  ]
              );
              ports = [
                {
                  name = "postgresql";
                  containerPort = 5432;
                }
              ];
              readinessProbe = {
                exec.command = pgIsReady;
                periodSeconds = 10;
              };
              livenessProbe = {
                exec.command = pgIsReady;
                initialDelaySeconds = 30;
                periodSeconds = 20;
                failureThreshold = 6;
              };
              securityContext.allowPrivilegeEscalation = false;
              resources = {
                requests = {
                  cpu = "50m";
                  memory = "256Mi";
                };
                limits.memory = "1Gi";
              };
              volumeMounts = [
                {
                  name = "data";
                  inherit mountPath;
                }
                {
                  name = "shm";
                  mountPath = "/dev/shm";
                }
              ];
            }
          ];
          volumes = [
            {
              name = "data";
              persistentVolumeClaim.claimName = db.name;
            }
            {
              name = "shm";
              emptyDir = {
                medium = "Memory";
                sizeLimit = "256Mi";
              };
            }
          ];
        };
      };
    };
  };

  resources.core.v1.Service.${db.name} = {
    metadata = {
      inherit namespace;
      labels = db.labels;
    };
    spec = {
      selector = db.labels;
      ports = [
        {
          name = "postgresql";
          port = 5432;
          targetPort = "postgresql";
        }
      ];
    };
  };
}
