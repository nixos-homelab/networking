with subtest("networking: Cilium brings the node up dual-stack and Ready"):
    node.wait_until_succeeds(f"{kubectl} wait node node --for=condition=Ready --timeout=10s", timeout=900)
    node.succeed(f"{kubectl} get node node -o jsonpath='{{.spec.podCIDRs}}' | grep -q :")
