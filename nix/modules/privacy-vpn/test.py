with subtest("networking: without secrets the VPNs have no keys, which only takes down their own interfaces"):
    node.wait_for_unit("systemd-networkd.service")
    node.wait_until_succeeds("ip -4 route show default | grep -q .")
    node.fail("ip link show privacy-vpn")
