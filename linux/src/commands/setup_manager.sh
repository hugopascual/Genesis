#!/bin/bash

##
# @Description
# 
##
setup_command() {
    local setup_script_path="$SETUP_SCRIPTS_PATH/types/$OPTION_SELECTED.sh"
    local setup_exit_code=0

    check_option_supported "$OPTION_SELECTED" \
        "$SETUP_NOT_VALID_MESSAGE" \
        "${SETUP_TYPES[@]}"

    if [[ ! -f "$setup_script_path" ]]; then
        log_info "Error: Setup type script not found for setup '$OPTION_SELECTED': $setup_script_path"
        return 1
    fi

    log_info "Starting setup for distro -> $DISTRO_SELECTED with option -> $OPTION_SELECTED"
    # shellcheck disable=SC1090
    source "$setup_script_path" || setup_exit_code=$?

    return $setup_exit_code
}

##############################
#--Auxiliar Setup Functions--#
##############################

base_folder_structure_creation() {
    mkdir -p "$BASE_DEVELOPMENT_PATH"
    mkdir -p "$REPOSITORIES_PATH"
    rsync -azP --delete --mkpath "$REPOSITORIES_CLONE_SCRIPT_PATH" "$REPOSITORIES_PATH/clone.sh"
    chmod +x "$REPOSITORIES_PATH/clone.sh"
    mkdir -p "$DEPLOYMENTS_BASE_PATH"
    mkdir -p "$DEPLOYMENTS_VOLUMES_PATH"
    mkdir -p "$NFS_SHARE_PATH"
}

desktop_folder_structure_creation() {
    base_folder_structure_creation
    mkdir -p "$VPN_PATH"
    mkdir -p "$WINDOWS_APPS_PATH"
}

server_folder_structure_creation() {
    base_folder_structure_creation
}

##
# @Description
# Common first steps of every desktop setup type: folders and dotfiles
# from the common, desktop and type-specific layers.
##
setup_desktop_base() {
    desktop_folder_structure_creation
    copy_config_statics \
        "$COMMON_STATICS_PATH" \
        "$DESKTOP_STATICS_PATH" \
        "$TYPES_STATICS_PATH/$OPTION_SELECTED"
}

##
# @Description
# Common first steps of every server setup type: folders and dotfiles
# from the common and type-specific layers.
##
setup_server_base() {
    server_folder_structure_creation
    copy_config_statics \
        "$COMMON_STATICS_PATH" \
        "$TYPES_STATICS_PATH/$OPTION_SELECTED"
}

##
# @Description
# Make ~/.bashrc and ~/.zshrc load every shell function snippet copied from
# the statics (~/.config/custom/shells/{bash,zsh}.d/*.sh). Idempotent.
##
custom_shell_setup(){
    local bash_load_line="for genesis_snippet in \"$BASH_SNIPPETS_DESTINATION_PATH\"/*.sh; do [[ -f \"\$genesis_snippet\" ]] && source \"\$genesis_snippet\"; done; unset genesis_snippet"
    # (N) makes the glob expand to nothing instead of failing when the folder is empty
    local zsh_load_line="for genesis_snippet in \"$ZSH_SNIPPETS_DESTINATION_PATH\"/*.sh(N); do source \"\$genesis_snippet\"; done; unset genesis_snippet"

    if [[ -f "$HOME/.bashrc" ]]; then
        grep -qxF "$bash_load_line" "$HOME/.bashrc" || {
            echo "# Genesis custom shell functions"
            echo "$bash_load_line"
        } >> "$HOME/.bashrc"
    else
        echo "Skipping private functions for .bashrc: file not found"
    fi

    if [[ -f "$HOME/.zshrc" ]]; then
        grep -qxF "$zsh_load_line" "$HOME/.zshrc" || {
            echo "# Genesis custom shell functions"
            echo "$zsh_load_line"
        } >> "$HOME/.zshrc"
    else
        echo "Skipping private functions for .zshrc: file not found"
    fi
}

##
# @Description
# Merge the .config folders of several statics layers and sync the result to
# ~/.config. Later layers override files of earlier ones. Each resulting
# folder is synced with --delete, so ~/.config/<folder> mirrors the merge.
# @Parameters
# $@ Statics layer paths, in order of precedence (last wins).
#    Defaults to the type-specific layer of the selected setup.
##
copy_config_statics(){
    local layers=("$@")
    local staging_path
    local layer
    local folder_path

    if [[ ${#layers[@]} -eq 0 ]]; then
        layers=("$TYPES_STATICS_PATH/$OPTION_SELECTED")
    fi

    staging_path="$(mktemp -d)" || return 1

    for layer in "${layers[@]}"; do
        [[ -n "$layer" && -d "$layer/.config" ]] || continue
        rsync -a "$layer/.config/" "$staging_path/" || {
            rm -rf "$staging_path"
            return 1
        }
    done

    for folder_path in "$staging_path"/*/; do
        [[ -d "$folder_path" ]] || continue
        rsync -azP --delete --mkpath "$folder_path" "$HOME/.config/$(basename "$folder_path")"
    done

    rm -rf "$staging_path"
}

setup_install_bundle() {
    local bundle_name="$1"
    local bundle_path="$SETUP_BUNDLES_PATH/$bundle_name.txt"

    if [[ ! -f "$bundle_path" ]]; then
        log_info "Error: Setup bundle not found: $bundle_path"
        return 1
    fi

    install_from_config_file "$bundle_path" "$DISTRO_SELECTED"
}

setup_finalize_type() {
    custom_shell_setup
    sed -iE 's/\\w/\\W/' "$HOME/.bashrc"
}

setup_copy_autostart_entry_if_exists() {
    local desktop_entry_path="$1"
    local autostart_folder="$HOME/.config/autostart"

    mkdir -p "$autostart_folder"

    if [[ -f "$desktop_entry_path" ]]; then
        cp "$desktop_entry_path" "$autostart_folder"
    else
        log_info "Warning: Startup desktop entry not found: $desktop_entry_path"
    fi
}

setup_default_autostart_apps() {
    setup_copy_autostart_entry_if_exists "/usr/share/applications/obsidian.desktop"
    setup_copy_autostart_entry_if_exists "/usr/share/applications/org.mozilla.Thunderbird.desktop"
    setup_copy_autostart_entry_if_exists "/usr/share/applications/firefox.desktop"
}

##
# @Description
# Apply a dark GTK theme through gsettings.
# @Parameters
# $1 GTK theme name (default: Adwaita-dark)
##
setup_gtk_dark_theme() {
    local gtk_theme="${1:-Adwaita-dark}"

    gsettings set org.gnome.desktop.interface gtk-theme "$gtk_theme"
    gsettings set org.gnome.desktop.interface color-scheme 'prefer-dark'
}

setup_shell_to_bash() {
    sudo chsh --shell /bin/bash "$USER"
    sudo chsh --shell /bin/bash root
}

setup_configure_locales() {
    sudo sed -i -E 's/^# (en_US\.UTF-8 UTF-8)/\1/' /etc/locale.gen
    sudo sed -i -E 's/^# (en_GB\.UTF-8 UTF-8)/\1/' /etc/locale.gen
    sudo sed -i -E 's/^# (es_ES\.UTF-8 UTF-8)/\1/' /etc/locale.gen

    sudo locale-gen
    localectl set-locale LANG=en_GB.UTF-8
    localectl set-locale LANGUAGE=en_GB.UTF-8
    localectl set-locale LC_CTYPE=es_ES.UTF-8
    localectl set-locale LC_NUMERIC=es_ES.UTF-8
    localectl set-locale LC_TIME=es_ES.UTF-8
    localectl set-locale LC_COLLATE=es_ES.UTF-8
    localectl set-locale LC_MONETARY=es_ES.UTF-8
    localectl set-locale LC_MESSAGES=es_ES.UTF-8
    localectl set-locale LC_PAPER=es_ES.UTF-8
    localectl set-locale LC_NAME=es_ES.UTF-8
    localectl set-locale LC_ADDRESS=es_ES.UTF-8
    localectl set-locale LC_TELEPHONE=es_ES.UTF-8
    localectl set-locale LC_MEASUREMENT=es_ES.UTF-8
    localectl set-locale LC_IDENTIFICATION=es_ES.UTF-8
}
