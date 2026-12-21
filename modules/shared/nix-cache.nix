# The flake's Nix binary cache as a substituter (a place Nix downloads
# built packages from). Cluster nodes with inCluster read it from Garage
# inside the cluster, with no password; every other host reads
# https://<binaryCache.host> behind HTTP basic auth.
#
# Credential (not inCluster): a netrc line (`machine <cache host> login
# <user> password <pw>`), sops key `nix-cache-netrc` in
# secrets/<hostname>.yaml -> /run/secrets/nix-cache-netrc; never in git,
# the store or a command line.
#
# Substituters are tried by priority, lower first: cache.nixos.org, the
# CUDA cache (custom.nixCache.cuda), then this cache. connect-timeout and
# fallback keep a down cache or missing netrc from breaking a build.
# custom.nixCache.push: every path this host builds goes to niks3.
# Setup: docs/build-cache.md#binary-cache.
{
  config,
  lib,
  inputs,
  ...
}:
let
  inherit (lib)
    mkOption
    mkEnableOption
    mkIf
    mkDefault
    types
    ;
  cfg = config.custom.nixCache;

  # Through inputs.self, not a relative path: mkHost imports modules/ from
  # its own store copy, which has no ../cluster.
  cluster = import "${inputs.self}/cluster/definition.nix";
  cache = cluster.nixCache;
  garage = import "${inputs.self}/k8s/components/apps/garage/settings.nix";
  # inCluster: Garage's website endpoint at the Service garage-web's fixed
  # ClusterIP; the host name picks the bucket. No password there.
  webHost = garage.webHost cache.bucket;
  cacheUrl = if cfg.inCluster then "http://${webHost}" else "https://${cluster.binaryCache.host}";
  # niks3's API: its ClusterIP inside the cluster, else the public edge.
  pushUrl =
    if cfg.inCluster then "http://${cache.serviceIP}" else "https://${cluster.binaryCache.host}";

  # nixpkgs' CUDA team cache. Its priority must stay below this cache's
  # (asserted below).
  cudaCache = {
    url = "https://cache.nixos-cuda.org";
    publicKey = "cache.nixos-cuda.org:74DUi4Ye579gUqzH4ziL9IyiJBlDpMRn9MBN8oNan9M=";
  };
in
{
  imports = [ inputs.niks3.nixosModules.niks3-auto-upload ];

  options.custom.nixCache = {
    enable = mkEnableOption "the flake's binary cache (https://${cluster.binaryCache.host}) as a substituter";

    priority = mkOption {
      type = types.int;
      default = 50;
      description = ''
        Substituter priority (lower first). Must stay above
        cache.nixos.org's, so this cache serves only what that one lacks.
      '';
    };

    inCluster = mkOption {
      type = types.bool;
      default = false;
      description = ''
        Read the cache from the nearest Garage inside the cluster
        (http://${webHost}, the Service garage-web), with no password and
        no netrc. Only for cluster nodes that run kube-proxy: nothing else
        reaches a Service's ClusterIP.
      '';
    };

    netrcFile = mkOption {
      type = types.str;
      default = config.sops.secrets.nix-cache-netrc.path;
      defaultText = lib.literalExpression "config.sops.secrets.nix-cache-netrc.path";
      description = ''
        Runtime path of the netrc file with the basic-auth credential, when
        not inCluster (read by the nix-daemon as root; mode 0400/0600). A
        string, so the file is never copied into the store. If it is missing, every query gets 401
        and Nix uses cache.nixos.org alone.
      '';
    };

    push.enable = mkOption {
      type = types.bool;
      default = true;
      description = ''
        Push every path this host builds to the cache (niks3's
        post-build-hook and upload queue). Needs the host among the
        recipients of secrets/common.yaml.
      '';
    };

    cuda = {
      enable = mkEnableOption "the nixpkgs CUDA cache (${cudaCache.url}) as a substituter";
      priority = mkOption {
        type = types.int;
        default = 45;
        description = "Substituter priority: after cache.nixos.org, before the flake's cache.";
      };
    };
  };

  config = lib.mkMerge [
    (mkIf cfg.cuda.enable {
      assertions = [
        {
          assertion = !cfg.enable || cfg.cuda.priority < cfg.priority;
          message = "custom.nixCache.cuda.priority must be lower than custom.nixCache.priority: the flake's cache comes last.";
        }
      ];
      nix.settings = {
        substituters = [ "${cudaCache.url}?priority=${toString cfg.cuda.priority}" ];
        trusted-public-keys = [ cudaCache.publicKey ];
        connect-timeout = mkDefault 5;
        fallback = mkDefault true;
      };
    })
    (mkIf cfg.enable {
      assertions = [
        {
          assertion = !cfg.inCluster || config.services.kubernetes.proxy.enable;
          message = "custom.nixCache.inCluster needs kube-proxy on this host: only cluster nodes reach the cache's ClusterIP.";
        }
      ];
      nix.settings = {
        substituters = [ "${cacheUrl}?priority=${toString cfg.priority}" ];
        trusted-public-keys = [ cache.publicKey ];
        connect-timeout = mkDefault 5;
        fallback = mkDefault true;
      };
    })
    (mkIf cfg.push.enable {
      # The token r440's flake-checks also reads, under its own name here.
      sops.secrets.niks3-push-token = {
        key = "niks3-api-token";
        sopsFile = builtins.path {
          path = "${inputs.self}/secrets/common.yaml";
          name = "common.yaml";
        };
        owner = "root";
        group = "root";
        mode = "0400";
      };
      services.niks3-auto-upload = {
        enable = true;
        serverUrl = pushUrl;
        authTokenFile = config.sops.secrets.niks3-push-token.path;
      };
    })
    (mkIf (cfg.enable && cfg.inCluster) {
      networking.hosts.${cache.webServiceIP} = [ webHost ];
    })
    (mkIf (cfg.enable && !cfg.inCluster) {
      assertions = [
        {
          assertion = !lib.hasPrefix builtins.storeDir cfg.netrcFile;
          message = "custom.nixCache.netrcFile must not be a Nix store path (it holds a password).";
        }
      ];
      # Key `nix-cache-netrc` of the host's sops file (sops.defaultSopsFile).
      # No restartUnits: Nix reads netrc-file on every download, so a new
      # value applies without restarting nix-daemon.
      sops.secrets.nix-cache-netrc = {
        owner = "root";
        group = "root";
        mode = "0600";
      };
      nix.settings.netrc-file = cfg.netrcFile;
    })
  ];
}
