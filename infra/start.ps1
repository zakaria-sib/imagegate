# Start the lab VM and allow SSH from my current IP
$RG = "imagegate-rg"; $VM = "imagegate-vm"

# 1. Get my public IP first; stop if there is no internet
try {
  $MYIP = (Invoke-RestMethod https://api.ipify.org -TimeoutSec 10).Trim()
} catch {
  Write-Error "Cannot get public IP - check your internet connection."
  exit 1
}
if ($MYIP -notmatch '^\d{1,3}(\.\d{1,3}){3}$') { Write-Error "Unexpected IP: '$MYIP'"; exit 1 }

# 2. Start the VM and update the SSH rule
az vm start -g $RG -n $VM -o none
if ($LASTEXITCODE -ne 0) { Write-Error "VM start failed"; exit 1 }
az network nsg rule update -g $RG --nsg-name "${VM}NSG" -n default-allow-ssh `
  --source-address-prefixes "$MYIP/32" -o none
if ($LASTEXITCODE -ne 0) { Write-Error "NSG update failed"; exit 1 }
Write-Host "VM started. SSH allowed from $MYIP. Run: ssh imagegate"