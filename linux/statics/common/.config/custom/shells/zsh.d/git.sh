#!/bin/zsh

syncrepo() {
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

    for org_dir in "$repos_root"/*(N); do
        [[ -d "$org_dir" ]] || continue

        for repo_dir in "$org_dir"/*(N); do
            [[ -d "$repo_dir/.git" ]] || continue

            (
                cd "$repo_dir" || exit 1
                echo "Updating $(basename "$org_dir")/$(basename "$repo_dir")"
                git pull || echo "Failed to update $repo_dir"
            )
        done
    done
}

##
# @Description
# Clone one or more GitHub repos of the same owner into ~/devops/repos/<owner>
# and config their local username and email to sign commits
# @Params
# $1 Username to sign commits
# $2 Email to sign commits
# $3 Organization or user who owns the repos
# $4... Repository names
##
bulk-clone() {
    if [ "$#" -lt 4 ]; then
        echo "Usage: bulk-clone <username> <email> <organization> <repo> [repo...]" >&2
        return 1
    fi

    local username="$1"
    local email="$2"
    local organization="$3"
    shift 3

    local organization_repos_dir="$HOME/devops/repos/$organization"
    local repo_name repo_dir
    mkdir -p "$organization_repos_dir"

    for repo_name in "$@"; do
        repo_dir="$organization_repos_dir/$repo_name"
        echo "Cloning $organization/$repo_name"
        git clone "https://github.com/$organization/$repo_name" "$repo_dir" || continue
        git -C "$repo_dir" config user.name "$username"
        git -C "$repo_dir" config user.email "$email"
    done
}
