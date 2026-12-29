lan.succeed("(nc -lk 8000 >/dev/null 2>&1 &)")
lan_ip = lan.succeed("ip -4 -o addr show eth1 | awk '{print $4}' | cut -d/ -f1 | grep -Fv 203.0.113.").strip()
node_ip = node.succeed("ip -4 -o addr show eth1 | awk '{print $4}' | cut -d/ -f1").strip()
internet_ip = "203.0.113.10"
node.succeed("ip route add 203.0.113.0/24 dev eth1")
lan.succeed(f"ip route add 10.44.0.0/16 via {node_ip}")
node.wait_until_succeeds(f"{kubectl} -n target rollout status deploy/target --timeout=10s", timeout=300)
