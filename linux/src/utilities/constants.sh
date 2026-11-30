#!/bin/bash

################################################################################

# Configuration
## Logging
export GENESIS_LOG_ENABLED="${GENESIS_LOG_ENABLED:-true}"
export LOG_LEVEL_SEVERE="SEVERE"
export LOG_LEVEL_WARNING="WARNING"
export LOG_LEVEL_INFO="INFO"
export LOG_LEVEL_CONFIG="CONFIG"
export LOG_LEVEL_FINE="FINE"
export LOG_LEVEL_FINER="FINER"
export LOG_LEVEL_FINEST="FINEST"

################################################################################

# Available command types
export INSTALL_COMMAND='install'
export UPDATE_COMMAND='update'
export SETUP_COMMAND='setup'
export ADD_DISTRO_COMMAND='add-distro'
export HELP_COMMAND='help'

# Distribution keys
export UBUNTU='ubuntu'
export DEBIAN='debian'
export ARCH='arch'
export RASPBERRYPI='raspberrypi'
export CACHYOS='cachyos'

export COMMAND_TYPES=(
    "$INSTALL_COMMAND" 
    "$UPDATE_COMMAND" 
    "$SETUP_COMMAND"
    "$ADD_DISTRO_COMMAND"
    "$HELP_COMMAND"
)

# Available installation types are loaded dynamically from profiles.
export INSTALL_COMMAND_TYPES=()

# Available setup types are loaded dynamically from setup scripts.
export SETUP_TYPES=()

################################################################################

# Messages
export COMMAND_NOT_VALID_MESSAGE="Command selected not valid"
export INSTALLATION_TYPE_NOT_VALID_MESSAGE="Installation type selected not valid"
export DISTRIBUTION_NOT_VALID_MESSAGE="Distribution selected not valid"
export SETUP_NOT_VALID_MESSAGE="Setup selected not valid"

# Backward compatibility typo alias
export SETUT_NOT_VALID_MESSAGE="$SETUP_NOT_VALID_MESSAGE"
export NEW_DISTRO_NOT_VALID_MESSAGE="New distribution name not valid"
export BASE_COMMAND_NOT_VALID_MESSAGE="Base command for new distribution not valid"
export DISTRO_ALREADY_INCLUDED_MESSAGE="New distribution is already included in package definitions"

################################################################################

# Paths constants
## Basic paths
export REPOSITORY_PATH="$(dirname "$BASE_PATH")"
export PROFILES_PATH="$REPOSITORY_PATH/profiles/linux"
export PACKAGES_PATH="$REPOSITORY_PATH/packages"
export SETUP_BUNDLES_PATH="$SRC_PATH/setups/bundles"
export LOGS_PATH="$BASE_PATH/logs"
export STATICS_PATH="$BASE_PATH/statics"

### Logs paths
export LOG_FILE="$LOGS_PATH/genesis_$(date +%Y%m%d_%H%M%S).log"

## src paths
export COMMANDS_PATH="$SRC_PATH/commands"
export CONFIG_PATH="$SRC_PATH/config"
export SETUP_SCRIPTS_PATH="$SRC_PATH/setups"
export UTILITIES_PATH="$SRC_PATH/utilities"

### config paths
export AVAILABLE_DISTROS_FILEPATH="$CONFIG_PATH/available_distros.txt"
#### config path destinations
export CUSTOM_CONFIG_DESTINATION_PATH="$HOME/.config/custom"
export THEMES_CONFIG_DESTINATION_PATH="$CUSTOM_CONFIG_DESTINATION_PATH/themes"
export BACKGROUND_DESTINATION_PATH="$THEMES_CONFIG_DESTINATION_PATH/background.jpg"
export SCREENSAVER_DESTINATION_PATH="$THEMES_CONFIG_DESTINATION_PATH/screensaver.jpg"
export SHELLS_CONFIG_DESTINATION_PATH="$CUSTOM_CONFIG_DESTINATION_PATH/shells"
export BASH_SNIPPETS_DESTINATION_PATH="$SHELLS_CONFIG_DESTINATION_PATH/bash.d"
export ZSH_SNIPPETS_DESTINATION_PATH="$SHELLS_CONFIG_DESTINATION_PATH/zsh.d"

### Statics files paths
#### General scripts
export SCRIPTS_STATICS_PATH="$STATICS_PATH/scripts"
export REPOSITORIES_CLONE_SCRIPT_PATH="$SCRIPTS_STATICS_PATH/clone.sh"
#### Setup statics paths (layers applied in order: common -> desktop -> type)
export COMMON_STATICS_PATH="$STATICS_PATH/common"
export DESKTOP_STATICS_PATH="$STATICS_PATH/desktop"
export TYPES_STATICS_PATH="$STATICS_PATH/types"

################################################################################

# Setups folders creation paths
export BASE_DEVELOPMENT_PATH="$HOME/devops"
export REPOSITORIES_PATH="$BASE_DEVELOPMENT_PATH/repos"
export DEPLOYMENTS_BASE_PATH="$BASE_DEVELOPMENT_PATH/deployments"
export DEPLOYMENTS_VOLUMES_PATH="$DEPLOYMENTS_BASE_PATH/volumes"
export NFS_SHARE_PATH="$HOME/nfs"
export VPN_PATH="$HOME/vpns"
export WINDOWS_APPS_PATH="$HOME/windows"

################################################################################

# Load available distros
load_available_distros() {
    local distros=()

    if [[ ! -f "$AVAILABLE_DISTROS_FILEPATH" ]]; then
        echo "Error: Distros config file not found: $AVAILABLE_DISTROS_FILEPATH"
        exit 1
    fi

    while IFS= read -r line || [[ -n "$line" ]]; do
        line="${line%%#*}"
        line="$(echo "$line" | xargs)"
        [[ -z "$line" ]] && continue
        distros+=("$line")
    done < "$AVAILABLE_DISTROS_FILEPATH"

    if [[ ${#distros[@]} -eq 0 ]]; then
        echo "Error: Distros config file is empty: $AVAILABLE_DISTROS_FILEPATH"
        exit 1
    fi

    # shellcheck disable=SC2034
    AVAILABLE_DISTROS=("${distros[@]}")
}

load_setup_types() {
    local setup_types=()
    local type_script

    for type_script in "$SETUP_SCRIPTS_PATH"/types/*.sh; do
        [[ -f "$type_script" ]] || continue
        setup_types+=("$(basename "$type_script" .sh)")
    done

    if [[ ${#setup_types[@]} -eq 0 ]]; then
        echo "Error: No setup type scripts found in: $SETUP_SCRIPTS_PATH/types"
        exit 1
    fi

    IFS=$'\n' setup_types=($(printf "%s\n" "${setup_types[@]}" | sort))
    unset IFS

    SETUP_TYPES=("${setup_types[@]}")
}

load_install_types() {
    local install_types=()
    local profile_file

    for profile_file in "$PROFILES_PATH"/*.txt; do
        [[ -f "$profile_file" ]] || continue
        install_types+=("$(basename "$profile_file" .txt)")
    done

    if [[ ${#install_types[@]} -eq 0 ]]; then
        echo "Error: No profiles found in: $PROFILES_PATH"
        exit 1
    fi

    INSTALL_COMMAND_TYPES=("${install_types[@]}")
}

load_available_distros
load_install_types
load_setup_types

################################################################################
