# COPY ME: cp k8s/app-template.nix k8s/apps/<appname>.nix
# Then replace every "myapp" with your app name and fill in the image.
# Lines starting with # are off. Remove the # to turn a line on.
{
  applications.myapp = {
    namespace = "myapp";         # each app gets its own namespace
    createNamespace = true;

    templates.webApp.myapp = {
      image = "nginx:1.27";      # container image: name:version
      port = 80;                 # port the app listens on

      # flake = "nixpkgs#miniserve";
      #                          # run a Nix flake INSTEAD of an image (remove the
      #                          # image line). Runs on the laptops only.

      # replicas = 1;            # how many copies to run

      # env = {                  # environment variables
      #   TZ = "Europe/Amsterdam";
      # };

      # nodePort = 30090;        # open on the LAN at http://192.168.1.10:30090
      #                          # (30000-32767, unique per app, must be open in
      #                          #  server's firewall: hosts/server/default.nix)

      # storage = "/data";       # keep this folder on server's ZFS pool: survives
      #                          # restarts and follows the app to any node

      # storageClass = "local-path";
      #                          # keep storage on the node's own disk instead
      #                          # (for SQLite apps). Use together with node.

      # node = "worker1";         # always run on this machine

      # args = [ "serve" ];      # extra arguments for the container
    };
  };
}
