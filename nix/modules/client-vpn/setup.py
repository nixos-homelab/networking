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
