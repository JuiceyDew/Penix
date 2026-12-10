# nixidy environment "home": everything that runs INSIDE the k3s cluster.
# Machines themselves are still configured by NixOS (nixos-rebuild).
# Deploy with:  sudo nixidy apply .#home   (see k8s/HOW-TO-DEPLOY.txt)
{ ... }:
{
  # Required by nixidy, only used by Argo CD (not used here). Placeholders.
  nixidy.target.repository = "local";
  nixidy.target.branch = "main";

  # Load the templates plus every .nix file in apps/
  imports = [ ./templates.nix ]
    ++ map (f: ./apps/${f}) (builtins.filter (f: builtins.match ".*\\.nix" f != null)
         (builtins.attrNames (builtins.readDir ./apps)));
}
