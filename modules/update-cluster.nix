# server: "update-cluster" updates nixpkgs for all 3 machines in one go.
# Builds before switching, so a failed update changes nothing. See k8s/HOW-TO-DEPLOY.txt.
{ pkgs, ... }:
{
  environment.systemPackages = [
    (pkgs.writeShellScriptBin "update-cluster" ''
      set -euo pipefail
      cd /home/admin/nix-cluster

      if [ -n "$(git status --porcelain)" ]; then
        echo "~/nix-cluster has uncommitted changes. Commit them first:"
        git status --short
        exit 1
      fi

      echo "== Updating nixpkgs ..."
      nix flake update nixpkgs
      if git diff --quiet flake.lock; then
        echo "Already up to date. Nothing to do."
        exit 0
      fi

      undo() { git checkout -q flake.lock; echo "!! $1 failed: update undone, nothing changed."; exit 1; }

      echo "== Checking the laptop configs ..."
      for h in worker1 worker2; do
        nix eval --raw ".#nixosConfigurations.$h.config.system.build.toplevel.drvPath" >/dev/null || undo "$h check"
      done

      echo "== Building server (nothing changes until this succeeds) ..."
      new=$(nix build --no-link --print-out-paths .#nixosConfigurations.server.config.system.build.toplevel) || undo "server build"

      echo "== What changes on server:"
      nix store diff-closures /run/current-system "$new" | grep -v "^$" || true

      git commit -q -m "update nixpkgs ($(date +%F))" flake.lock
      echo "== Committed. Switching server (asks for sudo) ..."
      sudo nixos-rebuild switch --flake .#server

      echo
      echo "Done on server. Now update the laptops, from your workstation:"
      echo "  ssh -t worker1 'cd ~/nix-cluster && git pull && sudo nixos-rebuild switch --flake .#worker1'"
      echo "  ssh -t worker2 'cd ~/nix-cluster && git pull && sudo nixos-rebuild switch --flake .#worker2'"
      echo "If the kernel changed (see above), reboot each machine afterwards."
    '')
  ];
}
