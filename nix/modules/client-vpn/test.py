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
