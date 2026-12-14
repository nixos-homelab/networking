kubectl = "k3s kubectl"

start_all()

with subtest("networking: without secrets the VPNs have no keys, which only takes down their own interfaces"):
    node.wait_for_unit("systemd-networkd.service")
    node.wait_until_succeeds("ip -4 route show default | grep -q .")
    node.fail("ip link show privacy-vpn")

# NixOS loads the module at boot. Without it the pod's `ip link add` has to load it, which needs no capability
node.succeed("rmmod wireguard")
node.wait_for_unit("k3s.service")
# admins-vpn's key, before its pod starts once the node is Ready: the kubelet retries a pod held up by a missing Secret
# only on a later sync. Any 32 bytes make a WireGuard private key
node.wait_until_succeeds(f"{kubectl} get namespace client-vpn", timeout=600)
node.succeed(
    f"{kubectl} -n client-vpn create secret generic client-vpn-private-keys"
    " --from-literal=admins=$(head -c 32 /dev/urandom | base64) --dry-run=client -o yaml"
    f" | {kubectl} apply -f -"
)

with subtest("networking: Cilium brings the node up dual-stack and Ready"):
    node.wait_until_succeeds(f"{kubectl} wait node node --for=condition=Ready --timeout=10s", timeout=900)
    node.succeed(f"{kubectl} get node node -o jsonpath='{{.spec.podCIDRs}}' | grep -q :")

with subtest("networking: client-vpn brings up WireGuard without SYS_MODULE"):
    node.wait_until_succeeds(f"{kubectl} -n client-vpn rollout status deploy/admins-vpn --timeout=10s", timeout=600)
    node.succeed(f"{kubectl} -n client-vpn exec deploy/admins-vpn -- wg show clients listen-port | grep -qx 51820")
    node.succeed("test -d /sys/module/wireguard")

# Probe pods in client-vpn's image, for its bash, which as PID 1 ends on SIGTERM only with a trap
image = node.succeed(
    f"{kubectl} -n client-vpn get deploy admins-vpn -o jsonpath='{{.spec.template.spec.containers[0].image}}'"
).strip()
probe = "trap exit TERM; sleep 600 & wait"


def run_probe(name, label):
    node.succeed(
        f"{kubectl} -n default run {name} --image={image} --image-pull-policy=Never"
        f" --labels={label}=allow --command -- bash -c '{probe}'"
    )
    node.wait_until_succeeds(f"{kubectl} -n default wait pod/{name} --for=condition=Ready --timeout=10s", timeout=120)


with subtest("networking: cluster-wide policies: one object per name, pod-to-local-lan allows egress to the LAN"):
    # The deploy controller applies the policies' manifest only once Cilium has made its CRDs, a pass or more after the
    # first; before that no policy denies anything, and the probe below would pass without one
    node.wait_until_succeeds(
        f"{kubectl} get ccnp pod-to-apiserver -o jsonpath='{{.spec.egress}}' | grep -q kube-apiserver", timeout=300
    )
    lan.succeed("(nc -lk 8000 >/dev/null 2>&1 &)")
    lan_ip = lan.succeed("ip -4 -o addr show eth1 | awk '{print $4}' | cut -d/ -f1 | grep -Fv 203.0.113.").strip()
    run_probe("lan-probe", "cluster.local/local-lan-egress")
    node.wait_until_succeeds(
        f"{kubectl} -n default exec lan-probe -- timeout 3 bash -c 'exec 3<>/dev/tcp/{lan_ip}/8000'", timeout=60
    )

with subtest("networking: pods with metrics-server's egress label reach k3s' bundled metrics-server"):
    # The apiserver comes from the host, which Cilium lets in regardless; pods get through only when the netpols select
    # the bundled pods
    node.wait_until_succeeds(f"{kubectl} -n kube-system rollout status deploy/metrics-server --timeout=10s", timeout=300)
    ms = node.succeed(
        f"{kubectl} -n kube-system get pod -l k8s-app=metrics-server -o jsonpath='{{.items[0].status.podIP}}'"
    ).strip()
    run_probe("metrics-probe", "cluster.local/metrics-server-egress")
    node.wait_until_succeeds(
        f"{kubectl} -n default exec metrics-probe -- timeout 3 bash -c 'exec 3<>/dev/tcp/{ms}/10250'", timeout=60
    )


def reaches(pod, host, port):
    return f"{kubectl} -n default exec {pod} -- timeout 3 bash -c 'exec 3<>/dev/tcp/{host}/{port}'"


node_ip = node.succeed("ip -4 -o addr show eth1 | awk '{print $4}' | cut -d/ -f1").strip()
internet_ip = "203.0.113.10"
node.succeed("ip route add 203.0.113.0/24 dev eth1")
lan.succeed(f"ip route add 10.44.0.0/16 via {node_ip}")

with subtest("networking: internet egress reaches a public address and not the LAN"):
    run_probe("internet-probe", "cluster.local/internet-egress")
    node.wait_until_succeeds(reaches("internet-probe", internet_ip, 8000), timeout=60)
    node.fail(reaches("internet-probe", lan_ip, 8000))

with subtest("networking: a port opened to a CIDR group lets that group in, on that port alone"):
    node.wait_until_succeeds(f"{kubectl} -n target rollout status deploy/target --timeout=10s", timeout=300)
    node.wait_until_succeeds(f"{kubectl} -n target get cnp target-from-local-lan", timeout=300)
    target = node.succeed(
        f"{kubectl} -n target get pod -l app.kubernetes.io/name=target -o jsonpath='{{.items[0].status.podIP}}'"
    ).strip()
    # The node gets in whatever the policies say, which shows the pod serves
    node.wait_until_succeeds(f"curl -sf --max-time 3 http://{target}:8001/ | grep -qx ok", timeout=60)
    service = node.wait_until_succeeds(
        f"{kubectl} -n target get service target -o jsonpath='{{.status.loadBalancer.ingress[0].ip}}' | grep -F .",
        timeout=120,
    ).strip()
    lan.wait_until_succeeds(f"curl -sf --max-time 3 http://{service}:8001/ | grep -qx ok", timeout=60)
    lan.fail(f"curl -sf --max-time 3 http://{service}:8002/")
    # Not the LAN: the same host from its other address
    lan.fail(f"curl -sf --max-time 3 --interface {internet_ip} http://{service}:8001/")

with subtest("networking: pods reach by the egress label the ports open to pods and those open to all"):
    run_probe("target-probe", "cluster.local/target-egress")
    node.wait_until_succeeds(reaches("target-probe", target, 8002), timeout=60)
    node.succeed(reaches("target-probe", target, 8003))
    node.fail(reaches("target-probe", target, 8001))

with subtest("networking: the Gateway reaches the ingressPort, for the sources gatewayFrom admits"):
    node.succeed(
        "openssl req -x509 -newkey rsa:2048 -nodes -days 1 -subj /CN=target.example.org"
        " -keyout /tmp/target.key -out /tmp/target.crt",
        f"{kubectl} -n target create secret tls target-tls --cert=/tmp/target.crt --key=/tmp/target.key",
    )
    gateway = node.wait_until_succeeds(
        f"{kubectl} -n target get gateway target -o jsonpath='{{.status.addresses[0].value}}' | grep .", timeout=300
    ).strip()
    through = f"curl -sk --max-time 5 --resolve target.example.org:443:{gateway} -o /dev/null -w '%{{http_code}}'"
    lan.wait_until_succeeds(f"test $({through} https://target.example.org/) = 200", timeout=120)
    code = lan.succeed(f"{through} --interface {internet_ip} https://target.example.org/ || true").strip()
    assert code == "403", f"a source gatewayFrom does not name got {code} from the Gateway"

with subtest("networking: a client of a VPN group reaches through the tunnel what the group may reach, nothing else"):
    # A client on the LAN host in a network namespace of its own, which routes everything into the tunnel
    pod_key = node.succeed(f"{kubectl} -n client-vpn exec deploy/admins-vpn -- wg show clients public-key").strip()
    client_key = lan.succeed("(umask 077; wg genkey > /tmp/client.key); wg pubkey < /tmp/client.key").strip()
    node.succeed(
        f"{kubectl} -n client-vpn exec deploy/admins-vpn -- wg set clients peer {client_key} allowed-ips 10.16.189.3/32"
    )
    target_pod = node.succeed(f"{kubectl} -n target get pod -o jsonpath='{{.items[0].status.podIP}}'").strip()
    lan.succeed(
        f"ip route add 10.45.0.0/16 via {node_ip}",
        "ip netns add client",
        "ip link add wg0 type wireguard",
        f"wg set wg0 private-key /tmp/client.key peer {pod_key} endpoint 10.45.0.2:51820 allowed-ips 0.0.0.0/0",
        "ip link set wg0 netns client",
        "ip -n client addr add 10.16.189.3/32 dev wg0",
        "ip -n client link set lo up",
        "ip -n client link set wg0 up",
        "ip -n client route add default dev wg0",
    )

    def through_tunnel(ip, port):
        return f"ip netns exec client timeout 1 bash -c 'exec 3<>/dev/tcp/{ip}/{port}'"

    # admins has cluster egress, which every pod admits
    lan.wait_until_succeeds(through_tunnel(target_pod, 8002), timeout=60)
    lan.fail(through_tunnel(lan_ip, 8000))
    lan.fail(through_tunnel(internet_ip, 8000))
