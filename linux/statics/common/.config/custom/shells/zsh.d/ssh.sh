#!/bin/zsh

# Print the Host aliases of an ssh config file and of the files it includes.
# Wildcard patterns (Host *, Host 10.0.*) are skipped: they are not machines.
# Usage: _ssh_config_hosts [file]   (default: ~/.ssh/config)
_ssh_config_hosts() {
    local file="${1:-$HOME/.ssh/config}"
    local line key rest name pattern f
    local -a names patterns

    [[ -r "$file" ]] || return 0

    while IFS= read -r line || [[ -n "$line" ]]; do
        line="${line%%#*}"
        read -r key rest <<< "$line"
        case "${key:l}" in
            host)
                read -rA names <<< "$rest"
                for name in "${names[@]}"; do
                    [[ "$name" == *[*?!]* ]] || echo "$name"
                done
                ;;
            include)
                read -rA patterns <<< "$rest"
                for pattern in "${patterns[@]}"; do
                    pattern="${pattern/#\~/$HOME}"
                    [[ "$pattern" == /* ]] || pattern="$HOME/.ssh/$pattern"
                    # (N): no error when the glob matches nothing
                    for f in ${~pattern}(N); do
                        _ssh_config_hosts "$f"
                    done
                done
                ;;
        esac
    done < "$file"
}

# Print one menu line for a host alias, as ssh resolves it:
# "alias  (user@hostname[:port])", or just "user@hostname[:port]" when the alias is the hostname itself.
_ssh_host_entry() {
    ssh -G "$1" 2>/dev/null | awk -v alias="$1" '
        $1 == "user" { user = $2 }
        $1 == "hostname" { host = $2 }
        $1 == "port" { port = $2 }
        END {
            target = user "@" host (port == 22 ? "" : ":" port)
            if (alias == host) print target
            else printf "%-20s (%s)\n", alias, target
        }'
}

# Append a Host block to ~/.ssh/config so the machine shows up in goto.
# Does nothing if the alias already exists.
# Usage: _ssh_config_add_host alias user@host port key_file
_ssh_config_add_host() {
    local alias_name="$1"
    local target="$2"
    local port="$3"
    local key_file="$4"
    local config="$HOME/.ssh/config"
    local invalid='[[:space:]*?!@]'
    local user=""
    local hostname="$target"

    if [[ "$alias_name" =~ $invalid ]]; then
        echo "Invalid alias '$alias_name': spaces, wildcards and "@" are not allowed."
        return 1
    fi

    if _ssh_config_hosts | grep -qxF -- "$alias_name"; then
        echo "Alias '$alias_name' already exists in $config: left unchanged."
        return 0
    fi

    if [[ "$target" == *@* ]]; then
        user="${target%@*}"
        hostname="${target##*@}"
    fi

    [[ -f "$config" ]] || { touch "$config" && chmod 600 "$config"; } || return 1

    {
        [[ -s "$config" ]] && echo
        echo "Host $alias_name"
        echo "    HostName $hostname"
        [[ -n "$user" ]] && echo "    User $user"
        echo "    Port $port"
        echo "    IdentityFile ~${key_file#"$HOME"}"
    } >> "$config"

    echo "Saved in $config. Connect with: goto $alias_name"
}

# Choose one of the machines of ~/.ssh/config from a numbered menu and connect to it.
# Usage: goto          pick from every host
#        goto <text>   an exact alias connects directly; anything else filters the list
#                      (if only one host matches, it connects without asking)
#        goto -l       list the hosts and exit
goto() {
    local -a hosts matches entries
    local host entry choice
    local filter=""

    [[ "$1" == "-l" ]] || filter="$1"

    hosts=(${(f)"$(_ssh_config_hosts | awk '!seen[$0]++')"})

    if (( ${#hosts[@]} == 0 )); then
        echo "No hosts in ~/.ssh/config. Add one with: ssh-host-setup user@host [port] [alias]"
        return 1
    fi

    for host in "${hosts[@]}"; do
        [[ -n "$filter" && "$host" == "$filter" ]] && { ssh "$host"; return; }
    done

    for host in "${hosts[@]}"; do
        entry="$(_ssh_host_entry "$host")"
        if [[ -z "$filter" || "${entry:l}" == *"${filter:l}"* ]]; then
            matches+=("$host")
            entries+=("$entry")
        fi
    done

    if [[ "$1" == "-l" ]]; then
        printf '%s\n' "${entries[@]}"
        return 0
    fi

    host=""
    case ${#matches[@]} in
        0) echo "No host matches '$filter'."; return 1 ;;
        1) host="${matches[*]}" ;;
        *)
            local PS3="Host number (Ctrl-D to cancel): "
            select choice in "${entries[@]}"; do
                [[ -n "$choice" ]] && { host="${matches[REPLY]}"; break; }
            done
            ;;
    esac

    [[ -n "$host" ]] || return 1
    echo "Connecting to $host..."
    ssh "$host"
}

# Generate (if needed) a local SSH key and copy it to a remote host so the password is asked only once.
# The host is also saved in ~/.ssh/config so goto lists it: under the given alias or,
# without one, under the host itself (shown by goto as user@host).
# An alias with "@" is not possible: ssh splits user@host and only matches the host part.
# Usage: ssh-host-setup user@host [port] [alias]
ssh-host-setup() {
    local target="$1"
    local port="${2:-22}"
    local alias_name="$3"
    local key_file="$HOME/.ssh/id_ed25519"

    if [[ -z "$target" ]]; then
        echo "Usage: ssh-host-setup user@host [port] [alias]"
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

    _ssh_config_add_host "${alias_name:-${target##*@}}" "$target" "$port" "$key_file"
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
        read -r "answer?Continue? [y/N] "
        [[ "$answer" =~ ^[yY]$ ]] || { echo "Aborted."; return 1; }
    fi

    command -v ssh-add >/dev/null 2>&1 && ssh-add -D >/dev/null 2>&1

    for f in "$ssh_dir"/id_*(N); do
        [[ -f "$f" ]] && rm -f "$f" && echo "Removed $f"
    done

    for f in "$ssh_dir/known_hosts" "$ssh_dir/known_hosts.old"; do
        [[ -f "$f" ]] && rm -f "$f" && echo "Removed $f"
    done

    echo "SSH keys and known hosts reset. Run ssh-host-setup to configure access again."
}
