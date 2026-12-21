# Deallocate the lab VM: stops compute billing (only the disk is still billed)
az vm deallocate -g imagegate-rg -n imagegate-vm -o none
Write-Host "VM deallocated."