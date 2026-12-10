{
  description = "Home cluster: server (k3s server + storage), worker1 and worker2 (k3s workers)";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.11";
    nixidy.url = "github:arnarg/nixidy/latest";   # apps inside the cluster (k8s/)
    nixidy.inputs.nixpkgs.follows = "nixpkgs";
    containix.url = "github:atmask/containix";     # Nix flakes as pods (laptops, experimental)
    containix.inputs.nixpkgs.follows = "nixpkgs";
  };

  outputs = { nixpkgs, nixidy, ... }@inputs:
    let
      pkgs = nixpkgs.legacyPackages.x86_64-linux;
      dashboard = import ./dashboard { inherit pkgs; };   # cluster dashboard (image used by server + k8s/apps/dashboard.nix)

      mkHost = name: modules: nixpkgs.lib.nixosSystem {
        system = "x86_64-linux";
        specialArgs = { inherit inputs dashboard; };
        modules = [ ./common.nix { networking.hostName = name; } ] ++ modules;
      };

      server = [ ./modules/node.nix ./modules/k3s-server.nix ./modules/wake-nodes.nix ./modules/apps-deploy.nix ./modules/storage.nix ./modules/update-cluster.nix ./modules/dashboard-host.nix ];
      worker = [ ./modules/node.nix ./modules/k3s-agent.nix ./modules/nvidia.nix ./modules/wol-arm.nix ./modules/containix.nix ];
    in
    {
      nixosConfigurations = {
        server   = mkHost "server"   ([ ./hosts/server ]   ++ server);
        worker1 = mkHost "worker1" ([ ./hosts/worker1 ] ++ worker);
        worker2 = mkHost "worker2" ([ ./hosts/worker2 ] ++ worker);
      };

      # Apps running inside the cluster. Deploy: deploy-apps
      nixidyEnvs.x86_64-linux = nixidy.lib.mkEnvs {
        inherit pkgs;
        envs.home.modules = [ ./k8s/home.nix ];
        extraSpecialArgs = { inherit dashboard; };
      };
    };
}
