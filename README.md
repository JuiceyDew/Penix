# Penix

A 3-node home Kubernetes cluster, declared entirely in Nix. The machines are configured with
NixOS, and the apps running on the cluster are written as Nix too. Everything is in this one
flake. LAN only.

## Machines

| Host     | Hardware               | Role                         | IP          | Notes                                  |
|----------|------------------------|------------------------------|-------------|----------------------------------------|
| `server`   | mini PC, 7.5 GB RAM  | k3s server + storage         | 192.168.1.10 | 29 GB eMMC OS, 2x 1 TB HDD (ZFS mirror) |
| `worker1` | Laptop, 15 GB RAM      | k3s worker                   | 192.168.1.11 | NVIDIA GPU, 512 GB NVMe            |
| `worker2` | Laptop, 23 GB RAM      | k3s worker                   | 192.168.1.12 | NVIDIA GPU, 1 TB NVMe       |

When `server` boots, it wakes the two laptops with Wake-on-LAN.

## Stack

| Layer              | What                                                                  |
|--------------------|-----------------------------------------------------------------------|
| OS                 | NixOS 26.11 (flakes), LTS kernel                                      |
| Kubernetes         | k3s: `server` runs the server, the laptops are agents; flannel VXLAN networking |
| GPU                | NVIDIA open driver + nvidia-container-toolkit (CDI) on the laptops    |
| Storage            | ZFS mirror `tank` on `server`, shared over NFSv4                        |
| Persistent volumes | nfs-subdir-external-provisioner (StorageClass `nfs`)                  |
| Apps               | [nixidy](https://github.com/arnarg/nixidy): Nix → Kubernetes manifests, applied with `kubectl apply --prune` |

## Structure

```
.
├── flake.nix                 inputs + the 3 machines + the "home" app environment
├── flake.lock
├── common.nix                every machine: flakes, kernel, hosts list, network, ssh, packages
│
├── hosts/                    one folder per machine (user, static IP, WOL, k3s flags, hardware)
│   ├── server/
│   ├── worker1/
│   └── worker2/
│
├── modules/                  roles, picked per machine in flake.nix
│   ├── node.nix              all:     no sleep, k3s firewall, NFS client
│   ├── k3s-server.nix        server:    k3s server
│   ├── wake-nodes.nix        server:    wakes the laptops at boot
│   ├── storage.nix           server:    ZFS pool, NFS share, scrubs, disk health
│   ├── apps-deploy.nix       server:    `deploy-apps` + `nixidy` commands
│   ├── dashboard-host.nix    server:    loads the dashboard image into k3s, port 80, ZFS status file
│   ├── wake-macs.nix         data:    the laptops' Wake-on-LAN addresses
│   ├── k3s-agent.nix         laptops: k3s agent joining server
│   ├── nvidia.nix            laptops: NVIDIA driver + container toolkit
│   └── wol-arm.nix           laptops: re-arms WOL on the Realtek NIC
│
├── dashboard/                cluster dashboard (http://server): Go server, page, Nix image build
│
└── k8s/                      apps running inside the cluster (nixidy)
    ├── HOW-TO-DEPLOY.txt     step-by-step guide for adding/removing apps
    ├── app-template.nix      copy this to start a new app (never deployed)
    ├── templates.nix         the "webApp" shape: image, port, env, nodePort, storage
    ├── home.nix              loads templates.nix + every file in apps/
    └── apps/                 every file here is deployed
        ├── dashboard.nix     cluster dashboard, http://server
        ├── nfs-provisioner.nix
        └── hermes.nix        Hermes Agent + dashboard, http://192.168.1.10:30120
```

There are two layers, each with its own command:

- **Machines** (`hosts/`, `modules/`, `common.nix`): `nixos-rebuild`
- **Apps** (`k8s/`): `deploy-apps`

## Source of truth

The real repo is on **`server`** at `~/nix-cluster`. Changes are made and committed there, and the
laptops `git pull` from server over SSH. The cluster never depends on GitHub.

This GitHub repo is only a **backup and documentation mirror**. It's pushed by hand from a
workstation that has both remotes:

```sh
git pull server main && git push origin main
```

## Usage

**Change a machine**

```sh
sudo nixos-rebuild switch --flake .#server      # on server
# laptops pull from server, then rebuild:
cd ~/nix-cluster && git pull && sudo nixos-rebuild switch --flake .#worker1
```

**Add an app**

```sh
cp k8s/app-template.nix k8s/apps/myapp.nix    # edit: name, image, port, ...
git add k8s/apps/myapp.nix
deploy-apps
```

A minimal app file:

```nix
{
  applications.myapp = {
    namespace = "myapp";
    createNamespace = true;
    templates.webApp.myapp = {
      image = "nginx:1.27";
      port = 80;
      nodePort = 30081;     # optional: http://192.168.1.10:30081
      storage = "/data";    # optional: kept on server's ZFS pool
    };
  };
}
```

Delete the file and run `deploy-apps` to remove the app. Its data folder is archived, not
deleted. See [`k8s/HOW-TO-DEPLOY.txt`](k8s/HOW-TO-DEPLOY.txt) for the full guide.

## Roadmap

- [ ] containix: run Nix flakes directly as pods (laptops only)
- [ ] Move `tank` to 4 TB drive(s) (`zpool replace`, one disk at a time)
- [ ] Headlamp dashboard, NVIDIA device plugin (via nixidy)
