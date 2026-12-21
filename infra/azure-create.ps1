# ImageGate - creates the lab VM on Azure
# Region and size found by testing: Azure for Students only allows a few regions,
# and B4ms is unavailable or missing in them; B4as_v2 in Spain Central works.
$RG     = "imagegate-rg"
$RG_LOC = "germanywestcentral"   # where the resource group was first created
$LOC    = "spaincentral"         # where the VM and its resources live
$VM     = "imagegate-vm"
$SIZE   = "Standard_B4as_v2"     # 4 vCPU (AMD) / 16 GB

# 1. Resource group (a container; its region does not limit its contents)
az group create -n $RG -l $RG_LOC -o none

# 2. The VM: Ubuntu 24.04, key-only SSH
az vm create -g $RG -n $VM -l $LOC `
  --image Ubuntu2404 --size $SIZE `
  --admin-username zakaria `
  --ssh-key-values "$HOME\.ssh\imagegate.pub" `
  --os-disk-size-gb 64 --public-ip-sku Standard `
  --only-show-errors
if ($LASTEXITCODE -ne 0) { Write-Error "VM creation failed"; exit 1 }

# 3. Restrict SSH to my current public IP only
$MYIP = (Invoke-RestMethod https://api.ipify.org)
az network nsg rule update -g $RG --nsg-name "${VM}NSG" -n default-allow-ssh `
  --source-address-prefixes "$MYIP/32" -o none

# Note: auto-shutdown (DevTestLab) is not available in Spain Central.
# Use infra/stop.ps1 at the end of each session instead.
Write-Host "Done."