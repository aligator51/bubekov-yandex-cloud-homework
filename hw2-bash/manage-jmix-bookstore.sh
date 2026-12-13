#!/usr/bin/env bash
set -Eeuo pipefail

usage() { printf 'Usage: %s {create|delete}\n' "$0" >&2; }
fail() { printf 'Error: %s\n' "$*" >&2; exit 1; }
trap 'printf "Error: command failed at line %s (exit %s)\n" "$LINENO" "$?" >&2' ERR

if [[ $# -ne 1 || ( $1 != create && $1 != delete ) ]]; then
    usage
    exit 2
fi
mode=$1
command -v yc >/dev/null || fail 'Yandex Cloud CLI (yc) is required.'
command -v jq >/dev/null || fail 'jq is required.'

# Determine the folder from the active profile; never change the profile.
folder_id=$(yc config get folder-id)
[[ -n $folder_id ]] || fail 'Set a default folder using yc init.'
prefix=$(yc resource-manager folder get --id "$folder_id" --format json | jq -er '.name | select(type == "string" and length > 0)')
network="$prefix-network"
subnet="$prefix-subnet"
vm="$prefix-docker-engine"
disk="$vm-boot-disk"
zone=ru-central1-d
key="$HOME/.ssh/$vm"
compose="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)/docker-compose.yaml"

# Use the list response, not a failed get: authentication/API errors are fatal,
# whereas a successful list without a matching name means absence.
resource_id() {
    local service=$1 type=$2 name=$3 json
    json=$(yc "$service" "$type" list --format json) || return 1
    jq -r --arg name "$name" '
        (. // []) | map(select(.name == $name)) |
        if length == 0 then "" elif length == 1 then .[0].id
        else error("duplicate resource name: " + $name) end
    ' <<< "$json"
}

ensure_created() {
    local service=$1 type=$2 name=$3 id
    shift 3
    id=$(resource_id "$service" "$type" "$name")
    if [[ -n $id ]]; then
        printf 'Already exists: %s\n' "$name"
    else
        yc "$service" "$type" create --name "$name" "$@" || fail "Cannot create $name"
        printf 'Created: %s\n' "$name"
    fi
}

ensure_deleted() {
    local service=$1 type=$2 name=$3 id
    id=$(resource_id "$service" "$type" "$name")
    if [[ -z $id ]]; then
        printf 'Already absent: %s\n' "$name"
    else
        yc "$service" "$type" delete --name "$name" || fail "Cannot delete $name"
        printf 'Deleted: %s\n' "$name"
    fi
}

if [[ $mode == create ]]; then
    missing=0
    for path in "$key" "$key.pub"; do
        if [[ ! -f $path ]]; then
            printf 'Error: missing SSH key: %s\n' "$path" >&2
            missing=1
        fi
    done
    (( missing == 0 )) || exit 1
    [[ -r $compose ]] || fail "Cannot read $compose"

    ensure_created vpc network "$network"
    ensure_created vpc subnet "$subnet" --network-name "$network" --zone "$zone" --range 192.168.10.0/24

    vm_id=$(resource_id compute instance "$vm")
    disk_id=$(resource_id compute disk "$disk")
    if [[ -n $vm_id ]]; then
        printf 'Already exists: %s\n' "$vm"
        [[ -n $disk_id ]] || fail "Existing VM does not have the expected named disk: $disk"
        printf 'Already exists: %s\n' "$disk"
    else
        if [[ -n $disk_id ]]; then
            printf 'Already exists: %s\n' "$disk"
            boot=(--use-boot-disk "disk-name=$disk,auto-delete=true")
        else
            # create-with-container selects the Container Optimized Image itself.
            boot=(--create-boot-disk "name=$disk,type=network-ssd,size=25,auto-delete=true")
        fi
        yc compute instance create-with-container \
            --name "$vm" --hostname "$vm" --zone "$zone" \
            --platform standard-v3 --cores 2 --core-fraction 20 --memory 8 \
            --preemptible --network-interface "subnet-name=$subnet,nat-ip-version=ipv4" \
            "${boot[@]}" --ssh-key "$key.pub" --docker-compose-file "$compose" \
            || fail "Cannot create $vm"
        printf 'Created: %s\n' "$vm"
        if [[ -z $disk_id ]]; then printf 'Created: %s\n' "$disk"; fi
    fi

    ip=$(yc compute instance get --name "$vm" --format json | jq -er '.network_interfaces[0].primary_v4_address.one_to_one_nat.address | select(type == "string" and length > 0)')
    printf 'SSH: ssh -i ~/.ssh/%s yc-user@%s\n' "$vm" "$ip"
    printf 'URL: http://%s:8080\n' "$ip"
    printf 'Creation completed. The application may take a few minutes to start.\n'
else
    ensure_deleted compute instance "$vm"
    ensure_deleted compute disk "$disk"
    ensure_deleted vpc subnet "$subnet"
    ensure_deleted vpc network "$network"
    printf 'Deletion completed.\n'
fi
