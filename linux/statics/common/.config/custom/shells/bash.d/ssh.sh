#!/bin/bash

# Generate (if needed) a local SSH key and copy it to a remote host so the password is asked only once.
# Usage: ssh-host-setup user@host [port]
ssh-host-setup() {
    local target="$1"
    local port="${2:-22}"
    local key_file="$HOME/.ssh/id_ed25519"

    if [[ -z "$target" ]]; then
        echo "Usage: ssh-host-setup user@host [port]"
        return 1
    fi

    if ! command -v ssh-copy-id >/dev/null 2>&1; then
        echo "ssh-copy-id is not installed. Install openssh first and retry."
        return 1
    fi

    mkdir -p "$HOME/.ssh" && chmod 700 "$HOME/.ssh"

    if [[ ! -f "$key_file" ]]; then
        echo "No SSH key found. Generating $key_file"
        ssh-keygen -t ed25519 -f "$key_file" -N "" -C "$USER@$(hostname)" || return 1
    fi

    ssh-copy-id -i "$key_file.pub" -p "$port" "$target" || return 1

    if ssh -o BatchMode=yes -o ConnectTimeout=5 -p "$port" -i "$key_file" "$target" true 2>/dev/null; then
        echo "Passwordless SSH access to $target configured."
    else
        echo "Key copied, but passwordless login to $target could not be verified."
        return 1
    fi
}

# Reset local SSH keys and the known_hosts list of other machines.
# Keeps authorized_keys (who can log into this machine) and ~/.ssh/config.
# Usage: ssh-reset [-y]
ssh-reset() {
    local ssh_dir="$HOME/.ssh"
    local answer
    local f

    if [[ ! -d "$ssh_dir" ]]; then
        echo "Nothing to reset: $ssh_dir does not exist."
        return 0
    fi

    if [[ "$1" != "-y" ]]; then
        echo "This will delete your local SSH key pairs and known_hosts in $ssh_dir."
        read -r -p "Continue? [y/N] " answer
        [[ "$answer" =~ ^[yY]$ ]] || { echo "Aborted."; return 1; }
    fi

    command -v ssh-add >/dev/null 2>&1 && ssh-add -D >/dev/null 2>&1

    for f in "$ssh_dir"/id_*; do
        [[ -f "$f" ]] && rm -f "$f" && echo "Removed $f"
    done

    for f in "$ssh_dir/known_hosts" "$ssh_dir/known_hosts.old"; do
        [[ -f "$f" ]] && rm -f "$f" && echo "Removed $f"
    done

    echo "SSH keys and known hosts reset. Run ssh-host-setup to configure access again."
}
