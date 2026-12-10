# Shared by every machine.
{ pkgs, ... }:
{
  nix.settings.experimental-features = [ "nix-command" "flakes" ];
  nixpkgs.config.allowUnfree = true;

  boot.loader.systemd-boot.enable = true;
  boot.loader.efi.canTouchEfiVariables = true;
  boot.kernelPackages = pkgs.linuxPackages;   # LTS: ZFS and NVIDIA keep up with it
  boot.loader.systemd-boot.configurationLimit = 10;   # max 10 entries in the boot menu

  # Automatic cleanup of old system versions and unused packages
  nix.gc = {
    automatic = true;
    dates = "weekly";
    options = "--delete-older-than 14d";   # keep 2 weeks of rollback
  };
  nix.optimise.automatic = true;           # dedupe identical files in the store (weekly)
  nix.settings.min-free = 2 * 1024 * 1024 * 1024;   # if free space drops below 2 GB during a build,
  nix.settings.max-free = 6 * 1024 * 1024 * 1024;   #   clean up until 6 GB is free (protects server's eMMC)

  # Every machine knows every other by name, no DNS server needed.
  networking.hosts = {
    "192.168.1.10" = [ "server" ];
    "192.168.1.11" = [ "worker1" ];
    "192.168.1.12" = [ "worker2" ];
  };
  networking.networkmanager.enable = true;
  networking.defaultGateway = "192.168.1.1";
  networking.nameservers = [ "192.168.1.1" ];

  # Tailscale: reach the nodes from your own devices, from anywhere.
  # The cluster itself keeps using the LAN (node-ip / flannel-iface are pinned per host).
  # One-time login per machine: sudo tailscale up
  services.tailscale = {
    enable = true;
    openFirewall = true;                          # UDP 41641 for direct connections (faster than relays)
    extraSetFlags = [ "--accept-dns=false" ];     # keep the router as DNS, don't touch k3s's DNS
  };
  networking.firewall.trustedInterfaces = [ "tailscale0" ];   # your tailnet devices can reach ssh, NodePorts, kubectl

  time.timeZone = "America/Chicago";
  i18n.defaultLocale = "en_US.UTF-8";
  i18n.extraLocaleSettings = {
    LC_ADDRESS = "en_US.UTF-8";
    LC_IDENTIFICATION = "en_US.UTF-8";
    LC_MEASUREMENT = "en_US.UTF-8";
    LC_MONETARY = "en_US.UTF-8";
    LC_NAME = "en_US.UTF-8";
    LC_NUMERIC = "en_US.UTF-8";
    LC_PAPER = "en_US.UTF-8";
    LC_TELEPHONE = "en_US.UTF-8";
    LC_TIME = "en_US.UTF-8";
  };
  services.xserver.xkb = {
    layout = "us";
    variant = "";
  };

  services.openssh.enable = true;

  # Same tools on every machine. Add here, rebuild, done.
  environment.systemPackages = with pkgs; [
    vim
    btop
    tealdeer
    fastfetch
    git
    curl
    kubectl
    k9s
    kubernetes-helm
  ];
}
