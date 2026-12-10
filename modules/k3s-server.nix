# Control plane. Node IP and interface are set in the host file.
{ ... }:
{
  networking.firewall.allowedTCPPorts = [ 6443 ];   # Kubernetes API

  services.k3s = {
    enable = true;
    role = "server";

    # Pods opt in to containix with runtimeClassName = "containix";
    # they only run on nodes labeled containix.dev/runtime=true (the laptops)
    manifests.containix-runtimeclass.content = {
      apiVersion = "node.k8s.io/v1";
      kind = "RuntimeClass";
      metadata.name = "containix";
      handler = "containix";
      scheduling.nodeSelector."containix.dev/runtime" = "true";
    };
  };
}
