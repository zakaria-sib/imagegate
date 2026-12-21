#!/usr/bin/env bash
# ImageGate - prepares the VM: updates, firewall, k3s, Helm
set -euo pipefail

# Updates
sudo apt update && sudo apt -y upgrade

# Firewall: default deny, allow SSH and the k3s pod/service networks
sudo ufw allow OpenSSH
sudo ufw allow from 10.42.0.0/16
sudo ufw allow from 10.43.0.0/16
sudo ufw --force enable

# k3s (single-node Kubernetes)
curl -sfL https://get.k3s.io | sh -

# kubeconfig for the current user, readable by the owner only
mkdir -p ~/.kube
sudo cp /etc/rancher/k3s/k3s.yaml ~/.kube/config
sudo chown "$USER:$USER" ~/.kube/config
chmod 600 ~/.kube/config
grep -q KUBECONFIG ~/.bashrc || echo 'export KUBECONFIG=~/.kube/config' >> ~/.bashrc

# Helm
curl -fsSL https://raw.githubusercontent.com/helm/helm/main/scripts/get-helm-3 | bash