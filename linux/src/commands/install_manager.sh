#!/bin/bash

# install_software return codes
export INSTALL_STATUS_OK=0
export INSTALL_STATUS_FAILED=1
export INSTALL_STATUS_NOT_AVAILABLE=2
export INSTALL_STATUS_MANUAL=3
export INSTALL_STATUS_SKIPPED=4

##
# @Description
# Main installation command handler
#
# Environment Variables:
#   DISTRO_SELECTED: Distribution name (ubuntu/debian/arch)
#   OPTION_SELECTED: Profile name (profiles/linux/<name>.txt) or custom package list path
##
install_command() {
    local config_file=""

    if [[ -f "$OPTION_SELECTED" ]]; then
        config_file="$OPTION_SELECTED"
    else
        check_option_supported "$OPTION_SELECTED" \
            "$INSTALLATION_TYPE_NOT_VALID_MESSAGE" \
            "${INSTALL_COMMAND_TYPES[@]}"
        config_file="$PROFILES_PATH/$OPTION_SELECTED.txt"
    fi

    # Execute installation with determined config file
    run_installation "$config_file"
}


#####################################
#--Auxiliar Installation Functions--#
#####################################

##
# @Description
# Run installation from a configuration file
# @Params
# $1 Path to config file
##
run_installation() {
    local config_file="$1"

    log_info "Using configuration file: $config_file"

    ensure_jq_installed || return 1
    if ! install_from_config_file "$config_file" "$DISTRO_SELECTED"; then
        log_severe "Installation finished with errors"
        return 1
    fi

    log_info "Installation completed"
}

##
# @Description
# Install jq with the distro package manager if it is missing
##
ensure_jq_installed() {
    if command -v jq &> /dev/null; then
        return 0
    fi

    log_info "Installing jq (required for JSON-based installation)"
    if command -v pacman &> /dev/null; then
        sudo pacman -Syu --noconfirm jq
    elif command -v apt &> /dev/null; then
        sudo apt install -y jq
    else
        log_severe "jq is not installed and no supported package manager was found"
        return 1
    fi
}

##
# @Description
# Print the package names of a profile, expanding "@include <profile>" lines recursively.
# Included profiles are resolved from PROFILES_PATH. Output may contain duplicates.
# @Params
# $1 Profile file path
# $2 Profiles already being expanded (space separated), used to detect include cycles
##
expand_profile() {
    local profile_file="$1"
    local include_stack="${2:-$(basename "$profile_file" .txt)}"
    local line
    local included_profile

    if [[ ! -f "$profile_file" ]]; then
        log_severe "Profile not found: $profile_file" >&2
        return 1
    fi

    while IFS= read -r line || [[ -n "$line" ]]; do
        line="$(echo "$line" | xargs)"
        [[ -z "$line" || "$line" == \#* ]] && continue

        if [[ "$line" == "@include "* ]]; then
            included_profile="$(echo "${line#@include }" | xargs)"
            if [[ " $include_stack " == *" $included_profile "* ]]; then
                log_severe "Include cycle detected: $include_stack $included_profile" >&2
                return 1
            fi
            expand_profile "$PROFILES_PATH/$included_profile.txt" "$include_stack $included_profile" || return 1
        else
            echo "$line"
        fi
    done < "$profile_file"
}

##
# @Description
# Install every package of a profile or package list (e.g., profiles/linux/work.txt)
# Each line is a package name or an "@include <profile>" directive.
# Packages repeated through includes are installed only once.
# @Params
# $1 Config file path (e.g., "profiles/linux/server.txt" or absolute path)
# $2 Distribution name (e.g., "ubuntu", "arch", "debian")
##
install_from_config_file() {
    local config_file="$1"
    local distro="$2"
    local expanded
    local packages=()
    local software

    expanded="$(expand_profile "$config_file")" || return 1
    mapfile -t packages < <(printf '%s\n' "$expanded" | awk 'NF && !seen[$0]++')

    log_info "Installing packages from: $config_file"
    log_info "Distribution: $distro"

    local installed_count=0
    local skipped_count=0
    local failed_packages=()
    local not_available_packages=()
    local manual_packages=()

    for software in "${packages[@]}"; do
        install_software "$software" "$distro"
        case $? in
            "$INSTALL_STATUS_OK") ((installed_count++)) ;;
            "$INSTALL_STATUS_SKIPPED") ((skipped_count++)) ;;
            "$INSTALL_STATUS_NOT_AVAILABLE") not_available_packages+=("$software") ;;
            "$INSTALL_STATUS_MANUAL") manual_packages+=("$software: $(get_manual_url "$software" "$distro")") ;;
            *) failed_packages+=("$software") ;;
        esac
    done

    log_info "Installation summary:"
    log_info "  Total packages: ${#packages[@]}"
    log_info "  Successfully installed: $installed_count"
    log_info "  Already installed: $skipped_count"
    log_info "  Not available on $distro: ${#not_available_packages[@]}"
    for software in "${not_available_packages[@]}"; do
        log_info "    - $software"
    done
    log_info "  Manual install required: ${#manual_packages[@]}"
    for software in "${manual_packages[@]}"; do
        log_info "    - $software"
    done
    log_info "  Failed: ${#failed_packages[@]}"
    for software in "${failed_packages[@]}"; do
        log_info "    - $software"
    done

    [[ ${#failed_packages[@]} -eq 0 ]]
}

##
# @Description
# Print the manual installation URL of a package for a distro
# @Params
# $1 Software name
# $2 Distribution name
##
get_manual_url() {
    jq -r --arg distro "$2" '.install[$distro].manual' "$PACKAGES_PATH/$1.json"
}

##
# @Description
# Print the command for a typed installer entry (pacman, yay, apt, flatpak)
# @Params
# $1 Installer name
# $2 Packages, space separated
##
build_typed_install_command() {
    local installer="$1"
    local packages="$2"

    case $installer in
        pacman) echo "sudo pacman -Syu --noconfirm $packages" ;;
        yay) echo "yay -Syu --noconfirm $packages" ;;
        apt) echo "sudo apt install -y $packages" ;;
        flatpak) echo "sudo flatpak install -y flathub $packages" ;;
        *) return 1 ;;
    esac
}

##
# @Description
# Check whether a single package of a typed installer is already installed
# @Params
# $1 Installer name (pacman, yay, apt, flatpak)
# $2 Package name, or flatpak application id
##
is_package_installed() {
    local installer="$1"
    local package="$2"

    case $installer in
        pacman|yay)
            # -T also resolves provides (e.g. a virtual package); -Qg covers package groups
            pacman -T "$package" &> /dev/null || pacman -Qg "$package" &> /dev/null
            ;;
        apt)
            dpkg-query -W -f='${Status}' "$package" 2>/dev/null | grep -q "install ok installed"
            ;;
        flatpak)
            flatpak info "$package" &> /dev/null
            ;;
        *)
            return 1
            ;;
    esac
}

##
# @Description
# Install a single software package using its definition in packages/<software>.json
# @Params
# $1 Software name (e.g., "htop", "docker")
# $2 Distribution name (e.g., "ubuntu", "arch", "debian")
# @Returns
# INSTALL_STATUS_OK, INSTALL_STATUS_SKIPPED (already installed), INSTALL_STATUS_FAILED,
# INSTALL_STATUS_NOT_AVAILABLE or INSTALL_STATUS_MANUAL
##
install_software() {
    local software="$1"
    local distro="$2"
    local package_file="$PACKAGES_PATH/$software.json"
    local installer
    local commands=()

    log_info "$software"

    if [[ ! -f "$package_file" ]]; then
        log_warning "Package definition not found for '$software' in $package_file"
        return "$INSTALL_STATUS_FAILED"
    fi

    # "check" is not an installer: it goes with "commands"
    installer="$(jq -r --arg distro "$distro" '.install[$distro] // {} | keys - ["check"] | .[0] // ""' "$package_file")" \
        || return "$INSTALL_STATUS_FAILED"

    case $installer in
        "")
            log_info "  Not available on '$distro', skipping"
            return "$INSTALL_STATUS_NOT_AVAILABLE"
            ;;
        manual)
            log_info "  Manual install required: $(get_manual_url "$software" "$distro")"
            return "$INSTALL_STATUS_MANUAL"
            ;;
        appimage)
            install_appimage "$package_file" "$distro"
            return $?
            ;;
        commands)
            local check
            check="$(jq -r --arg distro "$distro" '.install[$distro].check // ""' "$package_file")"
            if [[ -n "$check" ]] && (eval "$check") &> /dev/null; then
                log_info "  Already installed, skipping"
                return "$INSTALL_STATUS_SKIPPED"
            fi

            # Read one command at a time: a command may contain newlines
            local cmd_count index
            cmd_count="$(jq -r --arg distro "$distro" '.install[$distro].commands | length' "$package_file")"
            for ((index = 0; index < cmd_count; index++)); do
                commands+=("$(jq -r --arg distro "$distro" --argjson i "$index" \
                    '.install[$distro].commands[$i]' "$package_file")")
            done
            ;;
        *)
            local package_names typed_command package
            local all_packages=()
            local missing_packages=()
            local present_packages=()
            mapfile -t all_packages < <(jq -r --arg distro "$distro" --arg installer "$installer" \
                '.install[$distro][$installer] | if type == "array" then .[] else . end' "$package_file")
            for package in "${all_packages[@]}"; do
                if is_package_installed "$installer" "$package"; then
                    present_packages+=("$package")
                else
                    missing_packages+=("$package")
                fi
            done
            if [[ ${#missing_packages[@]} -eq 0 ]]; then
                log_info "  Already installed, skipping"
                return "$INSTALL_STATUS_SKIPPED"
            fi
            if [[ ${#present_packages[@]} -gt 0 ]]; then
                log_info "  Already installed: ${present_packages[*]}"
            fi
            package_names="${missing_packages[*]}"
            if ! typed_command="$(build_typed_install_command "$installer" "$package_names")"; then
                log_severe "Installer '$installer' is not supported on Linux ('$software' on '$distro')"
                return "$INSTALL_STATUS_FAILED"
            fi
            commands+=("$typed_command")
            ;;
    esac

    local cmd
    for cmd in "${commands[@]}"; do
        log_info "  Executing: $cmd"
        if ! eval "$cmd"; then
            log_severe "Failed to execute command for '$software': $cmd"
            return "$INSTALL_STATUS_FAILED"
        fi
    done

    return "$INSTALL_STATUS_OK"
}

#############################
#--AppImage (Gear Lever)--#
#############################

export GEARLEVER_COMMAND="flatpak run it.mijorus.gearlever"
# Inside $HOME: the Gear Lever flatpak sandbox has its own /tmp
export APPIMAGE_DOWNLOAD_PATH="$HOME/.cache/genesis/appimages"

##
# @Description
# Check that Gear Lever (flatpak it.mijorus.gearlever) is installed
##
is_gearlever_installed() {
    command -v flatpak &> /dev/null && flatpak info it.mijorus.gearlever &> /dev/null
}

##
# @Description
# Print the direct download URL of an AppImage from its Gear Lever update URL.
# Static URLs are printed as they are. GitHub release patterns with * wildcards
# are resolved against the latest release of the repository.
# @Params
# $1 Gear Lever update URL
##
resolve_appimage_url() {
    local url="$1"
    local github_regex='^https://github\.com/([^/]+)/([^/]+)/releases/download/[^/]+/([^/]+)$'
    local owner repo asset_pattern asset_name asset_url

    if [[ "$url" != *"*"* ]]; then
        echo "$url"
        return 0
    fi

    if [[ ! "$url" =~ $github_regex ]]; then
        log_severe "  Only GitHub release patterns support wildcards: $url" >&2
        return 1
    fi

    owner="${BASH_REMATCH[1]}"
    repo="${BASH_REMATCH[2]}"
    asset_pattern="${BASH_REMATCH[3]}"

    local matching_names=()
    local matching_urls=()

    while IFS=$'\t' read -r asset_name asset_url; do
        # shellcheck disable=SC2053
        if [[ "$asset_name" == $asset_pattern ]]; then
            matching_names+=("$asset_name")
            matching_urls+=("$asset_url")
        fi
    done < <(curl -fsSL "https://api.github.com/repos/$owner/$repo/releases/latest" \
        | jq -r '.assets[] | [.name, .browser_download_url] | @tsv')

    case ${#matching_urls[@]} in
        1)
            echo "${matching_urls[0]}"
            ;;
        0)
            log_severe "  No asset matching '$asset_pattern' in the latest release of $owner/$repo" >&2
            return 1
            ;;
        *)
            # Gear Lever uses the same pattern for updates: it must match a single file
            log_severe "  Pattern '$asset_pattern' matches several assets, make it more specific: ${matching_names[*]}" >&2
            return 1
            ;;
    esac
}

##
# @Description
# Verify a file against a detached GPG signature with a temporary keyring,
# so the user keyring is not modified.
# @Params
# $1 File to verify
# $2 Detached signature URL
# $3 Public key URL
# $4 Expected primary key fingerprint
##
verify_gpg_signature() {
    local file="$1"
    local signature_url="$2"
    local key_url="$3"
    local fingerprint="$4"
    local gnupg_home
    local status=1

    if ! command -v gpg &> /dev/null; then
        log_severe "  gpg is not installed, cannot verify the signature"
        return 1
    fi

    gnupg_home="$(mktemp -d)" || return 1

    if curl -fsSL -o "$gnupg_home/key.asc" "$key_url" \
        && curl -fsSL -o "$gnupg_home/file.sig" "$signature_url" \
        && GNUPGHOME="$gnupg_home" gpg --batch --quiet --import "$gnupg_home/key.asc" 2>/dev/null; then
        # VALIDSIG: the last field is the fingerprint of the primary key
        if GNUPGHOME="$gnupg_home" gpg --batch --status-fd 1 --verify "$gnupg_home/file.sig" "$file" 2>/dev/null \
            | awk -v fpr="$fingerprint" '$2 == "VALIDSIG" && $NF == fpr { found = 1 } END { exit !found }'; then
            status=0
        fi
    fi

    gpgconf --homedir "$gnupg_home" --kill all &> /dev/null
    rm -rf "$gnupg_home"
    return "$status"
}

##
# @Description
# Download an AppImage and integrate it with Gear Lever, registering its
# update URL so `update` keeps it up to date. Skipped if already integrated.
# @Params
# $1 Package definition file
# $2 Distribution name
# @Returns
# INSTALL_STATUS_OK, INSTALL_STATUS_SKIPPED or INSTALL_STATUS_FAILED
##
install_appimage() {
    local package_file="$1"
    local distro="$2"
    local name url download_url appimage_file

    name="$(jq -r --arg distro "$distro" '.install[$distro].appimage.name' "$package_file")"
    url="$(jq -r --arg distro "$distro" '.install[$distro].appimage.url' "$package_file")"

    if ! is_gearlever_installed; then
        log_severe "  Gear Lever is not installed: install the 'gearlever' package first"
        return "$INSTALL_STATUS_FAILED"
    fi

    if $GEARLEVER_COMMAND --list-installed 2>/dev/null \
        | grep -qiE "^${name}[[:space:]]|/${name}\.appimage([[:space:]]|$)"; then
        log_info "  Already integrated in Gear Lever, skipping"
        return "$INSTALL_STATUS_SKIPPED"
    fi

    download_url="$(resolve_appimage_url "$url")" || return "$INSTALL_STATUS_FAILED"

    mkdir -p "$APPIMAGE_DOWNLOAD_PATH" || return "$INSTALL_STATUS_FAILED"
    appimage_file="$APPIMAGE_DOWNLOAD_PATH/$name.AppImage"

    log_info "  Downloading: $download_url"
    if ! curl -fL --retry 3 -o "$appimage_file" "$download_url"; then
        log_severe "  Download failed: $download_url"
        rm -f "$appimage_file"
        return "$INSTALL_STATUS_FAILED"
    fi
    if [[ "$(jq -r --arg distro "$distro" '.install[$distro].appimage | has("signature")' "$package_file")" == "true" ]]; then
        log_info "  Verifying GPG signature"
        if ! verify_gpg_signature "$appimage_file" \
            "$(jq -r --arg distro "$distro" '.install[$distro].appimage.signature.url' "$package_file")" \
            "$(jq -r --arg distro "$distro" '.install[$distro].appimage.signature.key_url' "$package_file")" \
            "$(jq -r --arg distro "$distro" '.install[$distro].appimage.signature.fingerprint' "$package_file")"; then
            log_severe "  Invalid GPG signature, the AppImage will not be integrated"
            rm -f "$appimage_file"
            return "$INSTALL_STATUS_FAILED"
        fi
    fi
    chmod +x "$appimage_file"

    log_info "  Integrating with Gear Lever"
    if ! $GEARLEVER_COMMAND --integrate "$appimage_file" --yes --replace --update-url "$url"; then
        log_severe "  Gear Lever integration failed: $appimage_file"
        rm -f "$appimage_file"
        return "$INSTALL_STATUS_FAILED"
    fi

    rm -f "$appimage_file"
    return "$INSTALL_STATUS_OK"
}
