# Cluster dashboard: http://server  (http://192.168.1.10, or http://server over Tailscale)
# Source: dashboard/ (Go server + page). Runs on server, reads the Kubernetes API
# read-only. The only thing it can DO is send Wake-on-LAN to the laptops.
# Its image is built by Nix and loaded into k3s on server (modules/dashboard-host.nix),
# so after changing dashboard/: rebuild server first, then deploy-apps.
{ dashboard, ... }:
let
  macs = import ../../modules/wake-macs.nix;
  labels.app = "dashboard";
in
{
  applications.dashboard = {
    namespace = "dashboard";
    createNamespace = true;

    resources = {
      serviceAccounts.dashboard = { };

      # Read-only: get/list, nothing else
      clusterRoles.cluster-dashboard.rules = [
        { apiGroups = [ "" ]; resources = [ "nodes" "pods" "services" "events" "persistentvolumeclaims" ]; verbs = [ "get" "list" ]; }
        { apiGroups = [ "apps" ]; resources = [ "deployments" "statefulsets" ]; verbs = [ "get" "list" ]; }
        { apiGroups = [ "networking.k8s.io" ]; resources = [ "ingresses" ]; verbs = [ "get" "list" ]; }
        { apiGroups = [ "metrics.k8s.io" ]; resources = [ "nodes" "pods" ]; verbs = [ "get" "list" ]; }
      ];
      clusterRoleBindings.cluster-dashboard = {
        roleRef = { apiGroup = "rbac.authorization.k8s.io"; kind = "ClusterRole"; name = "cluster-dashboard"; };
        subjects = [ { kind = "ServiceAccount"; name = "dashboard"; namespace = "dashboard"; } ];
      };

      deployments.dashboard.spec = {
        replicas = 1;
        strategy.type = "Recreate";   # it uses a port on server itself: stop the old pod first
        selector.matchLabels = labels;
        template = {
          metadata.labels = labels;
          spec = {
            serviceAccountName = "dashboard";
            nodeSelector."kubernetes.io/hostname" = "server";
            hostNetwork = true;        # so Wake-on-LAN broadcasts reach the LAN
            dnsPolicy = "ClusterFirstWithHostNet";
            containers.dashboard = {
              image = "${dashboard.image.imageName}:${dashboard.image.imageTag}";
              imagePullPolicy = "Never";   # loaded by NixOS, never downloaded
              ports.http.containerPort = 8088;
              env = {
                LAN_HOST.value = "192.168.1.10";
                TAILSCALE_HOST.value = "server";
                WAKE_BROADCAST.value = "192.168.1.255";
                WAKE_MACS.value = builtins.concatStringsSep "," (map (n: "${n}=${macs.${n}}") (builtins.attrNames macs));
              };
              volumeMounts = [ { name = "zfs"; mountPath = "/run/cluster-dashboard"; readOnly = true; } ];
              readinessProbe.httpGet = { path = "/healthz"; port = 8088; };
              resources = {
                requests = { cpu = "10m"; memory = "32Mi"; };
                limits.memory = "128Mi";
              };
              securityContext = {
                runAsNonRoot = true;
                runAsUser = 65534;
                allowPrivilegeEscalation = false;
                readOnlyRootFilesystem = true;
                capabilities.drop = [ "ALL" ];
              };
            };
            volumes = [ { name = "zfs"; hostPath = { path = "/run/cluster-dashboard"; type = "DirectoryOrCreate"; }; } ];
          };
        };
      };

      services.dashboard.spec = {
        selector = labels;
        ports.http = { port = 8088; targetPort = 8088; };
      };

      # Traefik (built into k3s) on port 80, every hostname
      ingresses.dashboard.spec = {
        ingressClassName = "traefik";
        rules = [ {
          http.paths = [ {
            path = "/";
            pathType = "Prefix";
            backend.service = { name = "dashboard"; port.number = 8088; };
          } ];
        } ];
      };
    };
  };
}
