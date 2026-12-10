# Hermes Agent (Nous Research): AI agent with memory, skills and tools.
# Dashboard: http://192.168.1.10:30120  (or http://server:30120 over Tailscale)
# One-time setup after deploy-apps: see k8s/HOW-TO-DEPLOY.txt (HERMES)
{
  applications.hermes = {
    namespace = "hermes";
    createNamespace = true;
    templates.webApp.hermes = {
      image = "nousresearch/hermes-agent:stable";
      args = [ "gateway" "run" ];   # the agent; it also serves the dashboard
      port = 9120;                  # Hermes dashboard (Webapp)
      nodePort = 30120;
      storage = "/opt/data";        # config, logins, memory, sessions, skills
      storageClass = "local-path";  # worker1's own disk (Hermes uses SQLite, not for NFS)
      node = "worker1";
    };
  };
}
