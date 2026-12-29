#!/usr/bin/env bash
# Makes the lab's virtual machines in Azure. Run it in Azure Cloud Shell (Bash) at https://shell.azure.com
#
#   bash azure-lab.sh create 203.0.113.7    your own public IP address, so nobody else can connect
#   bash azure-lab.sh second                adds DC02, only for the several-domains tests
#   bash azure-lab.sh ip                    shows the addresses to connect to
#   bash azure-lab.sh myip 203.0.113.7      your own IP changed
#   bash azure-lab.sh stop                  stops paying for the machines (disks still cost a little)
#   bash azure-lab.sh start
#   bash azure-lab.sh delete                removes everything
#
# Settings you can change first: export VM_SIZE=Standard_B2ms REGION=eastus2
set -euo pipefail
GROUP=fyzaudit-lab
REGION=${REGION:-eastus}
VM_SIZE=${VM_SIZE:-Standard_B2s}
IMAGE=${IMAGE:-MicrosoftWindowsServer:WindowsServer:2025-datacenter-g2:latest}
ADMIN=labadmin
SHUTDOWN_UTC=${SHUTDOWN_UTC:-0500}

check_ip() {
  [[ ${1:-} =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}$ ]] || { echo "Give your own public IP address, like: bash azure-lab.sh $COMMAND 203.0.113.7"; echo "To find it, search the web for: what is my ip"; exit 1; }
}
ask_password() {
  echo "Choose a password for $ADMIN. Azure wants 12 or more characters with upper case, lower case, a number and a symbol."
  read -rsp 'Password: ' PASSWORD; echo
  read -rsp 'Again: ' AGAIN; echo
  [[ -n $PASSWORD && $PASSWORD == "$AGAIN" ]] || { echo 'They do not match.'; exit 1; }
}
make_vm() {
  if az vm show -g $GROUP -n "$1" -o none 2>/dev/null; then echo "$1 is already there."; return; fi
  echo "Making $1. This takes a few minutes."
  az vm create -g $GROUP -n "$1" --computer-name "$1" --image "$IMAGE" --size "$VM_SIZE" --admin-username $ADMIN --admin-password "$PASSWORD" \
    --vnet-name lab-net --subnet lab --private-ip-address "$2" --nsg "" --public-ip-address "$1-ip" --public-ip-sku Standard --storage-sku StandardSSD_LRS -o none
  # A safety net, so a forgotten lab does not run all month.
  az vm auto-shutdown -g $GROUP -n "$1" --time "$SHUTDOWN_UTC" -o none || echo "The nightly shutdown could not be set for $1. Stop the machines yourself when you are done."
}
show_ip() { az vm list -g $GROUP -d --query '[].{Machine:name, Address:publicIps, State:powerState}' -o table; }

COMMAND=${1:-help}
case $COMMAND in
  create)
    check_ip "${2:-}"; ask_password
    az group create -n $GROUP -l "$REGION" -o none
    az network nsg create -g $GROUP -n lab-nsg -o none
    # Remote desktop from your address only. Everything else from the internet stays blocked.
    az network nsg rule create -g $GROUP --nsg-name lab-nsg -n my-rdp --priority 100 --access Allow --direction Inbound --protocol Tcp --destination-port-ranges 3389 --source-address-prefixes "$2/32" -o none
    az network vnet create -g $GROUP -n lab-net --address-prefixes 10.10.0.0/24 --subnet-name lab --subnet-prefixes 10.10.0.0/24 --network-security-group lab-nsg -o none
    make_vm DC01 10.10.0.4
    make_vm WS01 10.10.0.5
    show_ip
    echo "Next: connect to DC01 with Remote Desktop as $ADMIN, and go on with step 2 of the test plan."
    ;;
  second) ask_password; make_vm DC02 10.10.0.6; show_ip ;;
  myip) check_ip "${2:-}"; az network nsg rule update -g $GROUP --nsg-name lab-nsg -n my-rdp --source-address-prefixes "$2/32" -o none; echo 'Updated.' ;;
  ip) show_ip ;;
  stop) az vm deallocate --ids $(az vm list -g $GROUP --query '[].id' -o tsv) -o none; show_ip ;;
  start) az vm start --ids $(az vm list -g $GROUP --query '[].id' -o tsv) -o none; show_ip ;;
  delete) az group delete -n $GROUP ;;
  *) sed -n '2,14p' "$0" ;;
esac
