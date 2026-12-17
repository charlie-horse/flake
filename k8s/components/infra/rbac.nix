# Cluster RBAC that NixOS would normally create through the addon manager
# (services.kubernetes.addonManager.bootstrapAddons, disabled here: see
# modules/cluster/default.nix).
#
#   system:kube-apiserver:kubelet-api-admin
#       lets the apiserver's kubelet client cert (CN=system:kube-apiserver)
#       past the kubelets' Webhook authorizer (else logs/exec/port-forward 403)
#   oidc:cluster-admins
#       authentik group `cluster-admins` -> cluster-admin for OIDC logins
#       (groups are prefixed `oidc:`); inert without `oidc` in cluster/definition.nix
#   oidc:k8s-automation
#       authentik group `k8s-automation` (service accounts) -> built-in `view`
#       plus `automation-ops`: read and restart workloads, reconcile Flux.
#       No Secrets, exec, port-forward or RBAC changes.
#
# Bootstrap applies it by hand with the network and DNS; Flux keeps it
# afterwards.
{ lib, ... }:
{
  validation.strict = true;

  resources."rbac.authorization.k8s.io".v1.ClusterRole.automation-ops.rules =
    let
      read = [
        "get"
        "list"
        "watch"
      ];
    in
    [
      {
        apiGroups = [ "" ];
        resources = [
          "nodes"
          "persistentvolumes"
        ];
        verbs = read;
      }
      {
        apiGroups = [ "storage.k8s.io" ];
        resources = [ "storageclasses" ];
        verbs = read;
      }
      {
        apiGroups = [ "" ];
        resources = [ "pods" ];
        verbs = [ "delete" ];
      }
      {
        apiGroups = [ "apps" ];
        resources = [
          "deployments"
          "statefulsets"
          "daemonsets"
        ];
        verbs = [ "patch" ];
      }
      {
        apiGroups = [ "batch" ];
        resources = [ "jobs" ];
        verbs = [
          "create"
          "delete"
        ];
      }
      {
        apiGroups = [
          "source.toolkit.fluxcd.io"
          "kustomize.toolkit.fluxcd.io"
          "helm.toolkit.fluxcd.io"
          "notification.toolkit.fluxcd.io"
        ];
        resources = [ "*" ];
        verbs = read ++ [ "patch" ];
      }
      {
        apiGroups = [
          "cert-manager.io"
          "acme.cert-manager.io"
        ];
        resources = [ "*" ];
        verbs = read;
      }
    ];

  resources."rbac.authorization.k8s.io".v1.ClusterRoleBinding = {
    "system:kube-apiserver:kubelet-api-admin" = {
      roleRef = {
        apiGroup = "rbac.authorization.k8s.io";
        kind = "ClusterRole";
        name = "system:kubelet-api-admin";
      };
      subjects = [
        {
          apiGroup = "rbac.authorization.k8s.io";
          kind = "User";
          name = "system:kube-apiserver";
        }
      ];
    };

    "oidc:cluster-admins" = {
      roleRef = {
        apiGroup = "rbac.authorization.k8s.io";
        kind = "ClusterRole";
        name = "cluster-admin";
      };
      subjects = [
        {
          apiGroup = "rbac.authorization.k8s.io";
          kind = "Group";
          name = "oidc:cluster-admins";
        }
      ];
    };
  }
  // lib.listToAttrs (
    map
      (role: {
        name = "oidc:k8s-automation:${role}";
        value = {
          roleRef = {
            apiGroup = "rbac.authorization.k8s.io";
            kind = "ClusterRole";
            name = role;
          };
          subjects = [
            {
              apiGroup = "rbac.authorization.k8s.io";
              kind = "Group";
              name = "oidc:k8s-automation";
            }
          ];
        };
      })
      [
        "view"
        "automation-ops"
      ]
  );
}
