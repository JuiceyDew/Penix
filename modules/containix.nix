# Laptops: lets pods run Nix flakes directly (containix, experimental v0.1).
# Uses only the containix package: its NixOS module targets a separate system
# containerd, but k3s has its own, configured through a template.
{ pkgs, inputs, ... }:
let
  shim = inputs.containix.packages.${pkgs.stdenv.hostPlatform.system}.default;

  # k3s rebuilds containerd's config from this on every start
  template = pkgs.writeText "config-v3.toml.tmpl" ''
    {{ template "base" . }}

    [plugins.'io.containerd.cri.v1.runtime'.containerd.runtimes.containix]
      runtime_type = "io.containerd.containix.v1"
      pod_annotations = ["containix.dev/*"]
      container_annotations = ["containix.dev/*"]
  '';
in
{
  environment.systemPackages = [ shim ];               # for debugging: containerd-shim-containix-v1 -info
  systemd.services.k3s.path = [ shim pkgs.nix pkgs.runc ];
  systemd.services.k3s.restartTriggers = [ template ];

  systemd.tmpfiles.settings."10-containix" = {
    "/var/lib/rancher/k3s/agent/etc/containerd".d.mode = "0700";
    "/var/lib/rancher/k3s/agent/etc/containerd/config-v3.toml.tmpl"."L+".argument = "${template}";
  };

  services.k3s.extraFlags = [
    # label only applies if the node registers again; existing nodes were labeled by hand
    "--node-label=containix.dev/runtime=true"
    # kubelet gives up on a container start after 2 min by default; a flake's
    # first start (download/build) can take longer
    "--kubelet-arg=runtime-request-timeout=15m"
  ];
}
