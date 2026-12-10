// cluster-dashboard: one page showing what runs on the home k3s cluster.
//
// GET  /              the page (files from --web)
// GET  /api/state     everything the page shows, as JSON (cached ~5 s)
// POST /api/wake/NODE send a Wake-on-LAN packet to a node listed in WAKE_MACS
//
// Inside the cluster it reads the Kubernetes API with its own read-only
// ServiceAccount. With --fixture FILE it serves that file as the state
// instead, to preview the page without a cluster.
package main

import (
	"crypto/tls"
	"crypto/x509"
	"encoding/json"
	"errors"
	"flag"
	"fmt"
	"log"
	"net"
	"net/http"
	"os"
	"sort"
	"strconv"
	"strings"
	"sync"
	"time"
)

var (
	listen   = flag.String("listen", ":8088", "address to listen on")
	webDir   = flag.String("web", "./web", "folder with index.html, style.css, app.js, fonts/")
	fixture  = flag.String("fixture", "", "serve this JSON file as the state (preview without a cluster)")
	zfsFile  = flag.String("zfs", "/run/cluster-dashboard/zfs.json", "ZFS status file written by server")
	saDir    = "/var/run/secrets/kubernetes.io/serviceaccount"
	lanHost  = envOr("LAN_HOST", "192.168.1.10")
	tsHost   = envOr("TAILSCALE_HOST", "server")
	wakeMACs = parseMACs(os.Getenv("WAKE_MACS")) // "worker1=aa:bb:..,worker2=.."
	wakeAddr = envOr("WAKE_BROADCAST", "192.168.1.255") + ":9"
)

func envOr(k, def string) string {
	if v := os.Getenv(k); v != "" {
		return v
	}
	return def
}

func parseMACs(s string) map[string]net.HardwareAddr {
	m := map[string]net.HardwareAddr{}
	for _, part := range strings.Split(s, ",") {
		name, mac, ok := strings.Cut(strings.TrimSpace(part), "=")
		if !ok {
			continue
		}
		if hw, err := net.ParseMAC(mac); err == nil {
			m[name] = hw
		}
	}
	return m
}

// ---------- what the page gets ----------

type State struct {
	Updated  time.Time `json:"updated"`
	LanHost  string    `json:"lanHost"`
	TsHost   string    `json:"tsHost"`
	Nodes    []Node    `json:"nodes"`
	Apps     []App     `json:"apps"`
	Storage  *Storage  `json:"storage"`
	Problems []Problem `json:"problems"`
	Errors   []string  `json:"errors,omitempty"` // parts that could not be read
}

type Node struct {
	Name     string    `json:"name"`
	IP       string    `json:"ip"`
	Role     string    `json:"role"`   // server | agent
	Status   string    `json:"status"` // online | offline
	LastSeen time.Time `json:"lastSeen"`
	Kernel   string    `json:"kernel"`
	K3s      string    `json:"k3s"`
	CPUUsed  int64     `json:"cpuUsed"` // millicores
	CPUCap   int64     `json:"cpuCap"`
	MemUsed  int64     `json:"memUsed"` // bytes
	MemCap   int64     `json:"memCap"`
	Pods     int       `json:"pods"`
	Wakeable bool      `json:"wakeable"`
}

type Link struct {
	Port int    `json:"port,omitempty"` // NodePort: http://host:port
	Path string `json:"path,omitempty"` // Ingress on port 80: http://host/path
}

type Volume struct {
	Name  string `json:"name"`
	Class string `json:"class"` // nfs | local-path | ...
	Size  string `json:"size"`
	Where string `json:"where"`
}

type App struct {
	Name      string    `json:"name"`
	Namespace string    `json:"namespace"`
	Status    string    `json:"status"` // running | starting | failing | stopped
	Reason    string    `json:"reason,omitempty"`
	Ready     string    `json:"ready"`
	Node      string    `json:"node"`
	Restarts  int       `json:"restarts"`
	Image     string    `json:"image"`
	Version   string    `json:"version"`
	Started   time.Time `json:"started"`
	CPU       int64     `json:"cpu"` // millicores
	Mem       int64     `json:"mem"` // bytes
	Links     []Link    `json:"links"`
	Volumes   []Volume  `json:"volumes"`
}

type Disk struct {
	Name   string `json:"name"`
	State  string `json:"state"`
	Errors int64  `json:"errors"`
}

type Storage struct {
	Pool    string    `json:"pool"`
	State   string    `json:"state"`
	Used    int64     `json:"used"`
	Avail   int64     `json:"avail"`
	Disks   []Disk    `json:"disks"`
	Scrub   string    `json:"scrub,omitempty"`
	Checked time.Time `json:"checked"`
}

type Problem struct {
	Time    time.Time `json:"time"`
	Where   string    `json:"where"` // namespace/name
	Reason  string    `json:"reason"`
	Message string    `json:"message"`
	Count   int       `json:"count"`
}

// ---------- Kubernetes API client (in-cluster, read-only) ----------

type kube struct {
	base  string
	token string
	http  *http.Client
}

func newKube() (*kube, error) {
	host, port := os.Getenv("KUBERNETES_SERVICE_HOST"), os.Getenv("KUBERNETES_SERVICE_PORT")
	if host == "" {
		return nil, errors.New("not running in a cluster (no KUBERNETES_SERVICE_HOST); use --fixture to preview")
	}
	ca, err := os.ReadFile(saDir + "/ca.crt")
	if err != nil {
		return nil, err
	}
	pool := x509.NewCertPool()
	pool.AppendCertsFromPEM(ca)
	return &kube{
		base: "https://" + net.JoinHostPort(host, port),
		http: &http.Client{Timeout: 8 * time.Second, Transport: &http.Transport{TLSClientConfig: &tls.Config{RootCAs: pool}}},
	}, nil
}

func (k *kube) get(path string, out any) error {
	tok, err := os.ReadFile(saDir + "/token") // re-read: the token rotates
	if err != nil {
		return err
	}
	req, _ := http.NewRequest("GET", k.base+path, nil)
	req.Header.Set("Authorization", "Bearer "+strings.TrimSpace(string(tok)))
	resp, err := k.http.Do(req)
	if err != nil {
		return err
	}
	defer resp.Body.Close()
	if resp.StatusCode != 200 {
		return fmt.Errorf("%s: %s", path, resp.Status)
	}
	return json.NewDecoder(resp.Body).Decode(out)
}

// Only the fields we use.
type meta struct {
	Name              string            `json:"name"`
	Namespace         string            `json:"namespace"`
	Labels            map[string]string `json:"labels"`
	CreationTimestamp time.Time         `json:"creationTimestamp"`
}

type nodeList struct {
	Items []struct {
		Metadata meta `json:"metadata"`
		Status   struct {
			Capacity   map[string]string `json:"capacity"`
			Conditions []struct {
				Type              string    `json:"type"`
				Status            string    `json:"status"`
				LastHeartbeatTime time.Time `json:"lastHeartbeatTime"`
			} `json:"conditions"`
			Addresses []struct{ Type, Address string } `json:"addresses"`
			NodeInfo  struct {
				KernelVersion  string `json:"kernelVersion"`
				KubeletVersion string `json:"kubeletVersion"`
			} `json:"nodeInfo"`
		} `json:"status"`
	} `json:"items"`
}

type containerStatus struct {
	RestartCount int `json:"restartCount"`
	State        struct {
		Waiting *struct{ Reason, Message string } `json:"waiting"`
	} `json:"state"`
}

type podList struct {
	Items []struct {
		Metadata meta `json:"metadata"`
		Spec     struct {
			NodeName   string `json:"nodeName"`
			Containers []struct {
				Image string `json:"image"`
			} `json:"containers"`
		} `json:"spec"`
		Status struct {
			Phase             string            `json:"phase"`
			StartTime         time.Time         `json:"startTime"`
			ContainerStatuses []containerStatus `json:"containerStatuses"`
			Conditions        []struct {
				Type, Status, Reason, Message string
			} `json:"conditions"`
		} `json:"status"`
	} `json:"items"`
}

type workloadList struct {
	Items []struct {
		Metadata meta `json:"metadata"`
		Spec     struct {
			Replicas *int `json:"replicas"`
			Selector struct {
				MatchLabels map[string]string `json:"matchLabels"`
			} `json:"selector"`
		} `json:"spec"`
		Status struct {
			ReadyReplicas int `json:"readyReplicas"`
		} `json:"status"`
	} `json:"items"`
}

type serviceList struct {
	Items []struct {
		Metadata meta `json:"metadata"`
		Spec     struct {
			Type     string            `json:"type"`
			Selector map[string]string `json:"selector"`
			Ports    []struct {
				NodePort int `json:"nodePort"`
			} `json:"ports"`
		} `json:"spec"`
	} `json:"items"`
}

type ingressList struct {
	Items []struct {
		Metadata meta `json:"metadata"`
		Spec     struct {
			Rules []struct {
				HTTP struct {
					Paths []struct {
						Path    string `json:"path"`
						Backend struct {
							Service struct {
								Name string `json:"name"`
							} `json:"service"`
						} `json:"backend"`
					} `json:"paths"`
				} `json:"http"`
			} `json:"rules"`
		} `json:"spec"`
	} `json:"items"`
}

type pvcList struct {
	Items []struct {
		Metadata meta `json:"metadata"`
		Spec     struct {
			StorageClassName string `json:"storageClassName"`
		} `json:"spec"`
		Status struct {
			Capacity map[string]string `json:"capacity"`
		} `json:"status"`
	} `json:"items"`
}

type eventList struct {
	Items []struct {
		InvolvedObject struct{ Kind, Name, Namespace string } `json:"involvedObject"`
		Reason         string                                 `json:"reason"`
		Message        string                                 `json:"message"`
		Count          int                                    `json:"count"`
		LastTimestamp  time.Time                              `json:"lastTimestamp"`
		EventTime      time.Time                              `json:"eventTime"`
		Series         *struct {
			Count            int       `json:"count"`
			LastObservedTime time.Time `json:"lastObservedTime"`
		} `json:"series"`
	} `json:"items"`
}

type metricsList struct {
	Items []struct {
		Metadata   meta              `json:"metadata"`
		Usage      map[string]string `json:"usage"`
		Containers []struct {
			Usage map[string]string `json:"usage"`
		} `json:"containers"`
	} `json:"items"`
}

// Namespaces that belong to k3s itself, not to apps.
var systemNS = map[string]bool{"kube-system": true, "kube-public": true, "kube-node-lease": true}

func matches(sel, labels map[string]string) bool {
	if len(sel) == 0 {
		return false
	}
	for k, v := range sel {
		if labels[k] != v {
			return false
		}
	}
	return true
}

func (k *kube) collect() *State {
	st := &State{Updated: time.Now().UTC(), LanHost: lanHost, TsHost: tsHost}
	fail := func(what string, err error) { st.Errors = append(st.Errors, what+": "+err.Error()) }

	var (
		nodes       nodeList
		pods        podList
		deps, stss  workloadList
		svcs        serviceList
		ings        ingressList
		pvcs        pvcList
		evs         eventList
		nodeM, podM metricsList
		wg          sync.WaitGroup
		mu          sync.Mutex
	)
	fetch := func(what, path string, out any) {
		defer wg.Done()
		if err := k.get(path, out); err != nil {
			mu.Lock()
			fail(what, err)
			mu.Unlock()
		}
	}
	wg.Add(10)
	go fetch("nodes", "/api/v1/nodes", &nodes)
	go fetch("pods", "/api/v1/pods", &pods)
	go fetch("deployments", "/apis/apps/v1/deployments", &deps)
	go fetch("statefulsets", "/apis/apps/v1/statefulsets", &stss)
	go fetch("services", "/api/v1/services", &svcs)
	go fetch("ingresses", "/apis/networking.k8s.io/v1/ingresses", &ings)
	go fetch("volumes", "/api/v1/persistentvolumeclaims", &pvcs)
	go fetch("events", "/api/v1/events?fieldSelector=type%3DWarning", &evs)
	go fetch("node metrics", "/apis/metrics.k8s.io/v1beta1/nodes", &nodeM)
	go fetch("pod metrics", "/apis/metrics.k8s.io/v1beta1/pods", &podM)
	wg.Wait()

	// Nodes
	podsOn := map[string]int{}
	for _, p := range pods.Items {
		if p.Status.Phase == "Running" {
			podsOn[p.Spec.NodeName]++
		}
	}
	nodeUse := map[string]map[string]string{}
	for _, m := range nodeM.Items {
		nodeUse[m.Metadata.Name] = m.Usage
	}
	for _, n := range nodes.Items {
		nd := Node{
			Name:     n.Metadata.Name,
			Role:     "agent",
			Status:   "offline",
			Kernel:   n.Status.NodeInfo.KernelVersion,
			K3s:      n.Status.NodeInfo.KubeletVersion,
			CPUCap:   cpuMilli(n.Status.Capacity["cpu"]),
			MemCap:   bytesOf(n.Status.Capacity["memory"]),
			Pods:     podsOn[n.Metadata.Name],
			Wakeable: wakeMACs[n.Metadata.Name] != nil,
		}
		if _, ok := n.Metadata.Labels["node-role.kubernetes.io/control-plane"]; ok {
			nd.Role = "server"
		}
		for _, a := range n.Status.Addresses {
			if a.Type == "InternalIP" {
				nd.IP = a.Address
			}
		}
		for _, c := range n.Status.Conditions {
			if c.Type == "Ready" {
				nd.LastSeen = c.LastHeartbeatTime
				if c.Status == "True" {
					nd.Status = "online"
				}
			}
		}
		if u := nodeUse[nd.Name]; u != nil && nd.Status == "online" {
			nd.CPUUsed, nd.MemUsed = cpuMilli(u["cpu"]), bytesOf(u["memory"])
		}
		st.Nodes = append(st.Nodes, nd)
	}
	sort.Slice(st.Nodes, func(i, j int) bool {
		if st.Nodes[i].Role != st.Nodes[j].Role {
			return st.Nodes[i].Role == "server"
		}
		return st.Nodes[i].Name < st.Nodes[j].Name
	})

	// Pod metrics by namespace/pod
	podUse := map[string][2]int64{}
	for _, m := range podM.Items {
		var c, mem int64
		for _, ct := range m.Containers {
			c += cpuMilli(ct.Usage["cpu"])
			mem += bytesOf(ct.Usage["memory"])
		}
		podUse[m.Metadata.Namespace+"/"+m.Metadata.Name] = [2]int64{c, mem}
	}

	// Apps: every Deployment / StatefulSet outside the k3s system namespaces
	addApps := func(list workloadList) {
		for _, w := range list.Items {
			ns := w.Metadata.Namespace
			if systemNS[ns] {
				continue
			}
			want := 1
			if w.Spec.Replicas != nil {
				want = *w.Spec.Replicas
			}
			a := App{
				Name:      w.Metadata.Name,
				Namespace: ns,
				Ready:     fmt.Sprintf("%d/%d", w.Status.ReadyReplicas, want),
				Links:     []Link{},
				Volumes:   []Volume{},
			}
			var nodesUsed []string
			for _, p := range pods.Items {
				if p.Metadata.Namespace != ns || !matches(w.Spec.Selector.MatchLabels, p.Metadata.Labels) {
					continue
				}
				if p.Spec.NodeName != "" && !contains(nodesUsed, p.Spec.NodeName) {
					nodesUsed = append(nodesUsed, p.Spec.NodeName)
				}
				if len(p.Spec.Containers) > 0 && a.Image == "" {
					a.Image = p.Spec.Containers[0].Image
				}
				if a.Started.IsZero() || p.Status.StartTime.Before(a.Started) {
					a.Started = p.Status.StartTime
				}
				for _, cs := range p.Status.ContainerStatuses {
					a.Restarts += cs.RestartCount
					if w := cs.State.Waiting; w != nil && a.Reason == "" {
						switch w.Reason {
						case "CrashLoopBackOff", "ImagePullBackOff", "ErrImagePull", "CreateContainerError",
							"CreateContainerConfigError", "InvalidImageName", "RunContainerError":
							a.Reason = w.Reason
						}
					}
				}
				for _, c := range p.Status.Conditions {
					if c.Type == "PodScheduled" && c.Status == "False" && a.Reason == "" {
						a.Reason = "waiting for a node"
					}
				}
				u := podUse[ns+"/"+p.Metadata.Name]
				a.CPU += u[0]
				a.Mem += u[1]
			}
			a.Node = strings.Join(nodesUsed, ", ")
			a.Version = imageTag(a.Image)
			switch {
			case want == 0:
				a.Status = "stopped"
			case a.Reason != "" && a.Reason != "waiting for a node":
				a.Status = "failing"
			case w.Status.ReadyReplicas >= want:
				a.Status = "running"
			default:
				a.Status = "starting"
			}
			for _, s := range svcs.Items {
				if s.Metadata.Namespace != ns || s.Spec.Type != "NodePort" || !matches(s.Spec.Selector, labelsOf(pods, ns, w.Spec.Selector.MatchLabels)) {
					continue
				}
				for _, p := range s.Spec.Ports {
					if p.NodePort != 0 {
						a.Links = append(a.Links, Link{Port: p.NodePort})
					}
				}
			}
			for _, in := range ings.Items {
				if in.Metadata.Namespace != ns {
					continue
				}
				for _, r := range in.Spec.Rules {
					for _, p := range r.HTTP.Paths {
						for _, s := range svcs.Items {
							if s.Metadata.Namespace == ns && s.Metadata.Name == p.Backend.Service.Name &&
								matches(s.Spec.Selector, labelsOf(pods, ns, w.Spec.Selector.MatchLabels)) {
								path := p.Path
								if path == "" {
									path = "/"
								}
								a.Links = append(a.Links, Link{Path: path})
							}
						}
					}
				}
			}
			for _, v := range pvcs.Items {
				if v.Metadata.Namespace != ns {
					continue
				}
				where := "unknown"
				switch v.Spec.StorageClassName {
				case "nfs":
					where = "ZFS pool on server"
				case "local-path":
					where = "local disk"
					if a.Node != "" {
						where = a.Node + "'s disk"
					}
				}
				a.Volumes = append(a.Volumes, Volume{Name: v.Metadata.Name, Class: v.Spec.StorageClassName, Size: v.Status.Capacity["storage"], Where: where})
			}
			st.Apps = append(st.Apps, a)
		}
	}
	addApps(deps)
	addApps(stss)
	sort.Slice(st.Apps, func(i, j int) bool { return st.Apps[i].Name < st.Apps[j].Name })

	// Problems: warnings from the last hour
	cutoff := time.Now().Add(-time.Hour)
	for _, e := range evs.Items {
		t, n := e.LastTimestamp, e.Count
		if e.Series != nil {
			t, n = e.Series.LastObservedTime, e.Series.Count
		}
		if t.IsZero() {
			t = e.EventTime
		}
		if t.Before(cutoff) {
			continue
		}
		if n == 0 {
			n = 1
		}
		where := e.InvolvedObject.Name
		if e.InvolvedObject.Namespace != "" {
			where = e.InvolvedObject.Namespace + "/" + where
		}
		st.Problems = append(st.Problems, Problem{Time: t, Where: where, Reason: e.Reason, Message: e.Message, Count: n})
	}
	sort.Slice(st.Problems, func(i, j int) bool { return st.Problems[i].Time.After(st.Problems[j].Time) })
	if len(st.Problems) > 20 {
		st.Problems = st.Problems[:20]
	}

	st.Storage = readZFS(*zfsFile, fail)
	if st.Nodes == nil {
		st.Nodes = []Node{}
	}
	if st.Apps == nil {
		st.Apps = []App{}
	}
	if st.Problems == nil {
		st.Problems = []Problem{}
	}
	return st
}

// labelsOf returns the labels of one pod of a workload, so a Service selector
// can be checked against it.
func labelsOf(pods podList, ns string, sel map[string]string) map[string]string {
	for _, p := range pods.Items {
		if p.Metadata.Namespace == ns && matches(sel, p.Metadata.Labels) {
			return p.Metadata.Labels
		}
	}
	return sel // no pod right now: the selector itself is the best guess
}

func contains(xs []string, s string) bool {
	for _, x := range xs {
		if x == s {
			return true
		}
	}
	return false
}

func imageTag(img string) string {
	if i := strings.LastIndex(img, "@"); i >= 0 {
		img = img[:i]
	}
	if i := strings.LastIndex(img, ":"); i > strings.LastIndex(img, "/") {
		return img[i+1:]
	}
	return "latest"
}

// cpuMilli parses a Kubernetes CPU quantity ("2", "250m", "123456789n") into millicores.
func cpuMilli(q string) int64 {
	switch {
	case q == "":
		return 0
	case strings.HasSuffix(q, "n"):
		v, _ := strconv.ParseInt(strings.TrimSuffix(q, "n"), 10, 64)
		return v / 1_000_000
	case strings.HasSuffix(q, "u"):
		v, _ := strconv.ParseInt(strings.TrimSuffix(q, "u"), 10, 64)
		return v / 1_000
	case strings.HasSuffix(q, "m"):
		v, _ := strconv.ParseInt(strings.TrimSuffix(q, "m"), 10, 64)
		return v
	}
	v, _ := strconv.ParseFloat(q, 64)
	return int64(v * 1000)
}

// bytesOf parses a Kubernetes memory quantity ("16Gi", "123456Ki", "1G", "1024") into bytes.
func bytesOf(q string) int64 {
	units := []struct {
		s string
		m float64
	}{{"Ki", 1 << 10}, {"Mi", 1 << 20}, {"Gi", 1 << 30}, {"Ti", 1 << 40}, {"k", 1e3}, {"M", 1e6}, {"G", 1e9}, {"T", 1e12}}
	for _, u := range units {
		if strings.HasSuffix(q, u.s) {
			v, _ := strconv.ParseFloat(strings.TrimSuffix(q, u.s), 64)
			return int64(v * u.m)
		}
	}
	v, _ := strconv.ParseFloat(q, 64)
	return int64(v)
}

// ---------- ZFS (file written every minute by a timer on server) ----------

type zfsFileT struct {
	Time   int64 `json:"time"`
	Status struct {
		Pools map[string]struct {
			Name      string                     `json:"name"`
			State     string                     `json:"state"`
			Vdevs     map[string]json.RawMessage `json:"vdevs"`
			ScanStats *struct {
				Function string `json:"function"`
				State    string `json:"state"`
				EndTime  string `json:"end_time"`
				Errors   string `json:"errors"`
			} `json:"scan_stats"`
		} `json:"pools"`
	} `json:"status"`
	List struct {
		Datasets map[string]struct {
			Properties map[string]struct {
				Value string `json:"value"`
			} `json:"properties"`
		} `json:"datasets"`
	} `json:"list"`
}

type vdev struct {
	Name     string                     `json:"name"`
	Type     string                     `json:"vdev_type"`
	State    string                     `json:"state"`
	Read     string                     `json:"read_errors"`
	Write    string                     `json:"write_errors"`
	Checksum string                     `json:"checksum_errors"`
	Vdevs    map[string]json.RawMessage `json:"vdevs"`
}

func disksIn(raw map[string]json.RawMessage, out *[]Disk) {
	for _, r := range raw {
		var v vdev
		if json.Unmarshal(r, &v) != nil {
			continue
		}
		if v.Type == "disk" || v.Type == "file" {
			n := func(s string) int64 { x, _ := strconv.ParseInt(s, 10, 64); return x }
			*out = append(*out, Disk{Name: v.Name, State: v.State, Errors: n(v.Read) + n(v.Write) + n(v.Checksum)})
		}
		disksIn(v.Vdevs, out)
	}
}

func readZFS(path string, fail func(string, error)) *Storage {
	b, err := os.ReadFile(path)
	if err != nil {
		fail("storage", err)
		return nil
	}
	var z zfsFileT
	if err := json.Unmarshal(b, &z); err != nil {
		fail("storage", err)
		return nil
	}
	for name, p := range z.Status.Pools {
		s := &Storage{Pool: name, State: p.State, Checked: time.Unix(z.Time, 0).UTC(), Disks: []Disk{}}
		disksIn(p.Vdevs, &s.Disks)
		sort.Slice(s.Disks, func(i, j int) bool { return s.Disks[i].Name < s.Disks[j].Name })
		if ds, ok := z.List.Datasets[name]; ok {
			s.Used, _ = strconv.ParseInt(ds.Properties["used"].Value, 10, 64)
			s.Avail, _ = strconv.ParseInt(ds.Properties["available"].Value, 10, 64)
		}
		if sc := p.ScanStats; sc != nil && sc.Function == "SCRUB" {
			s.Scrub = strings.ToLower(sc.State)
			if sc.EndTime != "" {
				if t, err := strconv.ParseInt(sc.EndTime, 10, 64); err == nil {
					s.Scrub = "last scrub " + time.Unix(t, 0).UTC().Format("2006-01-02") + ", " + sc.Errors + " errors"
				}
			}
		}
		return s // one pool
	}
	return nil
}

// ---------- Wake-on-LAN ----------

var (
	wakeMu   sync.Mutex
	lastWake = map[string]time.Time{}
)

func wake(name string) error {
	mac := wakeMACs[name]
	if mac == nil {
		return fmt.Errorf("%s can't be woken from here", name)
	}
	wakeMu.Lock()
	if time.Since(lastWake[name]) < 30*time.Second {
		wakeMu.Unlock()
		return nil // already sent recently; not an error
	}
	lastWake[name] = time.Now()
	wakeMu.Unlock()

	pkt := make([]byte, 0, 102) // 6 x 0xFF, then the MAC 16 times
	for i := 0; i < 6; i++ {
		pkt = append(pkt, 0xFF)
	}
	for i := 0; i < 16; i++ {
		pkt = append(pkt, mac...)
	}
	conn, err := net.Dial("udp4", wakeAddr) // Go enables SO_BROADCAST on UDP sockets
	if err != nil {
		return err
	}
	defer conn.Close()
	for i := 0; i < 3; i++ {
		if _, err := conn.Write(pkt); err != nil {
			return err
		}
	}
	return nil
}

// ---------- HTTP ----------

func main() {
	flag.Parse()

	var (
		mu      sync.Mutex
		cached  []byte
		cacheAt time.Time
		k       *kube
	)
	if *fixture == "" {
		var err error
		if k, err = newKube(); err != nil {
			log.Fatal(err)
		}
	}
	state := func() ([]byte, error) {
		if *fixture != "" {
			b, err := os.ReadFile(*fixture)
			if err != nil {
				return nil, err
			}
			// keep the preview "live": stamp it with the current time
			var m map[string]any
			if err := json.Unmarshal(b, &m); err != nil {
				return nil, err
			}
			m["updated"] = time.Now().UTC()
			return json.Marshal(m)
		}
		mu.Lock()
		defer mu.Unlock()
		if time.Since(cacheAt) < 5*time.Second && cached != nil {
			return cached, nil
		}
		b, err := json.Marshal(k.collect())
		if err != nil {
			return nil, err
		}
		cached, cacheAt = b, time.Now()
		return b, nil
	}

	mux := http.NewServeMux()
	mux.Handle("GET /", http.FileServer(http.Dir(*webDir)))
	mux.HandleFunc("GET /api/state", func(w http.ResponseWriter, r *http.Request) {
		b, err := state()
		if err != nil {
			http.Error(w, err.Error(), 500)
			return
		}
		w.Header().Set("Content-Type", "application/json")
		w.Header().Set("Cache-Control", "no-store")
		w.Write(b)
	})
	mux.HandleFunc("POST /api/wake/{node}", func(w http.ResponseWriter, r *http.Request) {
		if *fixture != "" {
			w.WriteHeader(204) // preview: pretend
			return
		}
		if err := wake(r.PathValue("node")); err != nil {
			http.Error(w, err.Error(), 400)
			return
		}
		w.WriteHeader(204)
	})
	mux.HandleFunc("GET /healthz", func(w http.ResponseWriter, r *http.Request) { w.Write([]byte("ok")) })

	log.Printf("cluster-dashboard on %s (web %s)", *listen, *webDir)
	srv := &http.Server{Addr: *listen, Handler: mux, ReadHeaderTimeout: 5 * time.Second}
	log.Fatal(srv.ListenAndServe())
}
