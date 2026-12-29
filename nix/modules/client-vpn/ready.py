with subtest("networking: client-vpn brings up WireGuard without SYS_MODULE"):
    node.wait_until_succeeds(f"{kubectl} -n client-vpn rollout status deploy/admins-vpn --timeout=10s", timeout=600)
    node.succeed(f"{kubectl} -n client-vpn exec deploy/admins-vpn -- wg show clients listen-port | grep -qx 51820")
    node.succeed("test -d /sys/module/wireguard")
