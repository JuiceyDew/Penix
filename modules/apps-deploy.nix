# Tools on server for deploying the cluster apps in k8s/ (nixidy).
#   deploy-apps   build k8s/ and apply it to the cluster (asks for sudo)
#   nixidy        the nixidy CLI, e.g. "nixidy build .#home" to preview YAML
{ pkgs, inputs, ... }:
{
  environment.systemPackages = [
    inputs.nixidy.packages.${pkgs.stdenv.hostPlatform.system}.default
    (pkgs.writeShellScriptBin "deploy-apps" ''
      set -euo pipefail
      cd /home/admin/nix-cluster
      echo "Building k8s/ ..."
      out=$(nix build --no-link --print-out-paths .#nixidyEnvs.x86_64-linux.home.declarativePackage)

      # nixidy bug: a step with nothing in it (e.g. no CRDs) still calls
      # "kubectl apply" with an empty list, which kubectl rejects. Drop those steps.
      script=$(mktemp)
      trap 'rm -f "$script"' EXIT
      ${pkgs.perl}/bin/perl -0pe \
        's/\{\n\s*printf -- \x27---\\n\x27\n\s*\} \| \S+ apply -f -[^\n]*\n/echo "  (nothing to apply)"\n/g' \
        "$out/apply" > "$script"
      chmod +x "$script"

      echo "Applying to the cluster ..."
      sudo env KUBECONFIG=/etc/rancher/k3s/k3s.yaml "$script"
    '')
  ];
}
