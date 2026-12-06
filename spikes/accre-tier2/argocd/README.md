
## Known noise (kind validation clusters)
- **kindnetd CrashLoopBackOff once a virtual-kubelet node registers.** The
  interLink VK node reports `InternalIP = <its pod IP>`; kindnet's route
  reconciler panics ("Maximum retries reconciling node routes: network is
  unreachable") trying to route to it. Verified NON-blocking: CNI ADD works,
  new pods get IPs, cross-node pod↔pod traffic flows (static routes exist),
  inference E2E passes. Do not "fix" via DS affinity (the crasher runs on real
  nodes). Real clusters (flannel/Cilium) are unaffected — VK pod-IP is routable there.
