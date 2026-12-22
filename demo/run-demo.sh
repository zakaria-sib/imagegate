#!/usr/bin/env bash
# ImageGate - runs the 4 attack scenarios, then the legitimate deployment
cd "$(dirname "$0")"
kubectl delete pod -n demo --all --ignore-not-found >/dev/null

for f in 1-attack-*.yaml 2-attack-*.yaml 3-attack-*.yaml 4-attack-*.yaml 0-app-good.yaml; do
  echo "=================================================="
  echo ">>> kubectl apply -f $f"
  kubectl apply -f "$f" 2>&1 | grep -v -i "deprecat"
  echo
done

echo "=================================================="
echo ">>> Pods running in demo:"
sleep 15
kubectl get pods -n demo -o wide
echo
echo ">>> Image actually deployed (rewritten to a digest by Kyverno):"
kubectl get pod app-good -n demo -o jsonpath='{.spec.containers[0].image}'; echo
