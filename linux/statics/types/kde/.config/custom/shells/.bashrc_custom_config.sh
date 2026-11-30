# User setup aliases
alias grep='grep --color=auto'
alias l='ls -CF'
alias la='ls -A'
alias ll='ls -alF'
alias ls='ls --color=auto'

# Discover other operating systems in GRUB once, then restore the original GRUB defaults.
discover_grub() {
	local grub_default="/etc/default/grub"
	local backup_file

	if [[ ! -f "$grub_default" ]]; then
		echo "GRUB defaults file not found: $grub_default"
		return 1
	fi

	if ! command -v os-prober >/dev/null 2>&1; then
		echo "os-prober is not installed. Install it first and retry."
		return 1
	fi

	backup_file="$(mktemp)" || return 1
	sudo cp "$grub_default" "$backup_file" || {
		rm -f "$backup_file"
		return 1
	}

	if grep -q '^GRUB_DISABLE_OS_PROBER=' "$grub_default"; then
		sudo sed -i 's/^GRUB_DISABLE_OS_PROBER=.*/GRUB_DISABLE_OS_PROBER=false/' "$grub_default"
	else
		echo 'GRUB_DISABLE_OS_PROBER=false' | sudo tee -a "$grub_default" >/dev/null
	fi

	if command -v update-grub >/dev/null 2>&1; then
		sudo update-grub
	elif command -v grub-mkconfig >/dev/null 2>&1; then
		sudo grub-mkconfig -o /boot/grub/grub.cfg
	else
		echo "No GRUB regeneration command found (update-grub or grub-mkconfig)."
		sudo cp "$backup_file" "$grub_default"
		rm -f "$backup_file"
		return 1
	fi

	sudo cp "$backup_file" "$grub_default"
	rm -f "$backup_file"
	echo "OS discovery completed and /etc/default/grub restored."
}

sync_repo() {
    local repo="$1"
    local message="$2"

    cd "$repo" || return

    git fetch &&
    git pull &&
    git add . &&
    git commit -m "$message" &&
    git push

    cd "$HOME"
}

pullallrepos() {
    local repos_root="$HOME/devops/repos"
    local org_dir
    local repo_dir

    if [[ ! -d "$repos_root" ]]; then
        echo "Directory not found: $repos_root"
        return 1
    fi

    for org_dir in "$repos_root"/*; do
        [[ -d "$org_dir" ]] || continue

        for repo_dir in "$org_dir"/*; do
            [[ -d "$repo_dir/.git" ]] || continue

            (
                cd "$repo_dir" || exit 1
                echo "Updating $(basename "$org_dir")/$(basename "$repo_dir")"
                git pull || echo "Failed to update $repo_dir"
            )
        done
    done
}

# Generate (if needed) a local SSH key and copy it to a remote host so the password is asked only once.
# Usage: ssh_setup_host user@host [port]
ssh_setup_host() {
    local target="$1"
    local port="${2:-22}"
    local key_file="$HOME/.ssh/id_ed25519"

    if [[ -z "$target" ]]; then
        echo "Usage: ssh_setup_host user@host [port]"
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
# Usage: ssh_reset [-y]
ssh_reset() {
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

    echo "SSH keys and known hosts reset. Run ssh_setup_host to configure access again."
}
