# Start the lab VM and allow SSH from my current IP
$RG = "imagegate-rg"; $VM = "imagegate-vm"
az vm start -g $RG -n $VM -o none
$MYIP = (Invoke-RestMethod https://api.ipify.org)
az network nsg rule update -g $RG --nsg-name "${VM}NSG" -n default-allow-ssh `
  --source-address-prefixes "$MYIP/32" -o none
Write-Host "VM started. SSH allowed from $MYIP. Run: ssh imagegate"