# Reusable app shapes. An app file uses one like:
#   templates.webApp.<name> = { image = "..."; port = 80; };
#   templates.webApp.<name> = { flake = "..."; port = 80; };   (containix, laptops only)
{ lib, ... }:
{
  templates.webApp = {
    options = with lib; {
      image = mkOption {
        type = types.nullOr types.str;
        default = null;
        description = "Container image, e.g. nginx:1.27. Set this OR flake.";
      };
      flake = mkOption {
        type = types.nullOr types.str;
        default = null;
        description = "Nix flake to run instead of an image (containix), e.g. nixpkgs#miniserve. Set this OR image.";
      };
      port = mkOption {
        type = types.port;
        default = 80;
        description = "Port the app listens on inside the container";
      };
      replicas = mkOption {
        type = types.int;
        default = 1;
        description = "How many copies of the pod to run";
      };
      env = mkOption {
        type = types.attrsOf types.str;
        default = { };
        description = "Environment variables, e.g. { TZ = \"Europe/Amsterdam\"; }";
      };
      nodePort = mkOption {
        type = types.nullOr types.port;
        default = null;
        description = "Open the app on the LAN at http://192.168.1.10:<nodePort> (30000-32767; must be open in server's firewall)";
      };
      storage = mkOption {
        type = types.nullOr types.str;
        default = null;
        description = "Path inside the container to keep on server's ZFS pool, e.g. \"/data\". Survives restarts and moves between nodes.";
      };
      storageClass = mkOption {
        type = types.str;
        default = "nfs";
        description = "\"nfs\" (server's ZFS pool, any node) or \"local-path\" (the node's own disk; for SQLite apps; set node too)";
      };
      args = mkOption {
        type = types.listOf types.str;
        default = [ ];
        description = "Extra arguments for the container, e.g. [ \"gateway\" \"run\" ]";
      };
      node = mkOption {
        type = types.nullOr types.str;
        default = null;
        description = "Always run on this machine, e.g. \"worker1\" (default: Kubernetes picks)";
      };
    };

    output = { name, config, ... }:
      let
        useFlake =
          if (config.image == null) == (config.flake == null)
          then throw "app ${name}: set exactly one of image or flake"
          else config.flake != null;
        localDisk = config.storage != null && config.storageClass != "nfs";
      in
      {
      deployments.${name}.spec = {
        replicas = config.replicas;
        # local disk can only be attached to one pod: stop the old pod before starting the new one
        strategy = lib.mkIf localDisk { type = "Recreate"; };
        selector.matchLabels.app = name;
        template = {
          metadata = {
            labels.app = name;
            annotations = lib.optionalAttrs useFlake {
              "containix.dev/flake" = config.flake;
              "containix.dev/timeout" = "10m";   # first start downloads/builds the flake
            };
          };
          spec = {
            runtimeClassName = lib.mkIf useFlake "containix";
            nodeSelector = lib.mkIf (config.node != null) { "kubernetes.io/hostname" = config.node; };
            containers.${name} = {
              # with a flake, the image is an empty placeholder: containix builds the rootfs from Nix
              image = if useFlake then "ghcr.io/atmask/containix-empty:0.1.0" else config.image;
              # containerd requires a command; containix replaces it with the flake's program
              command = lib.mkIf useFlake [ "/containix-placeholder" ];
              args = lib.mkIf (config.args != [ ]) config.args;
              ports.http.containerPort = config.port;
              env = lib.mapAttrs (_: value: { inherit value; }) config.env;
              volumeMounts = lib.optionals (config.storage != null) [
                { name = "data"; mountPath = config.storage; }
              ];
            };
            volumes = lib.optionals (config.storage != null) [
              { name = "data"; persistentVolumeClaim.claimName = name; }
            ];
          };
        };
      };

      # Storage: a folder on server's ZFS pool (nfs) or on the node's own disk (local-path)
      persistentVolumeClaims = lib.mkIf (config.storage != null) {
        ${name}.spec = {
          storageClassName = config.storageClass;
          accessModes = [ (if localDisk then "ReadWriteOnce" else "ReadWriteMany") ];
          resources.requests.storage = "1Gi";   # not enforced; the disk's free space is the limit
        };
      };

      services.${name}.spec = {
        selector.app = name;
        type = if config.nodePort == null then "ClusterIP" else "NodePort";
        ports.http = {
          port = config.port;
          targetPort = config.port;
        } // lib.optionalAttrs (config.nodePort != null) { nodePort = config.nodePort; };
      };
    };
  };
}
