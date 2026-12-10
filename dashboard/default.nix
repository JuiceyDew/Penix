# Builds the cluster dashboard: the Go server, the page + fonts, and a
# container image that k3s on server loads directly (no registry).
# Used from flake.nix:  dashboard = import ./dashboard { inherit pkgs; };
{ pkgs }:
let
  server = pkgs.buildGoModule {
    pname = "cluster-dashboard";
    version = "1";
    src = pkgs.lib.fileset.toSource {
      root = ./.;
      fileset = pkgs.lib.fileset.unions [ ./go.mod ./main.go ];
    };
    vendorHash = null;          # no dependencies, standard library only
    env.CGO_ENABLED = "0";      # static binary
    ldflags = [ "-s" "-w" ];
  };

  # Manrope is no longer in nixpkgs: pinned copy from Google Fonts (OFL)
  manrope = pkgs.fetchurl {
    name = "manrope.ttf";
    url = "https://github.com/google/fonts/raw/b31870aff700ab7a1d74fa0c6887d95beb9e0037/ofl/manrope/Manrope%5Bwght%5D.ttf";
    hash = "sha256-OuEcSdsEVaPMM+N9OA8g/bjH+LQdwHYlwXfj2HqdauY=";
  };

  web = pkgs.runCommand "cluster-dashboard-web" { } ''
    mkdir -p $out/fonts
    cp ${./web}/* $out/
    cp ${manrope} $out/fonts/manrope.ttf
    cp ${pkgs.geist-font}/share/fonts/truetype/GeistMono-{Regular,Medium}.ttf $out/fonts/
    # NixOS snowflake (nixos-artwork, CC-BY 4.0): white in the sidebar, colored as the tab icon
    cp ${pkgs.nixos-icons}/share/icons/hicolor/scalable/apps/nix-snowflake-white.svg $out/nixos.svg
    cp ${pkgs.nixos-icons}/share/icons/hicolor/scalable/apps/nix-snowflake.svg $out/nixos-color.svg
  '';
in
{
  inherit server web;

  image = pkgs.dockerTools.buildLayeredImage {
    name = "cluster-dashboard";
    # tag = hash of the contents, so any change rolls out a new pod
    contents = [ ];
    config = {
      Cmd = [ "${server}/bin/cluster-dashboard" "--web" "${web}" ];
      User = "65534:65534";     # nobody
    };
  };
}
