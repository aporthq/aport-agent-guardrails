#!/usr/bin/env bash
# Isolate cross-repository operations and test children from Git hook state.

aport_with_isolated_git_env() {
    (
        local variable
        # Inherited hook settings override -C, including repository, object and
        # index locations. Unset them only for this operation, not in the caller.
        for variable in ${!GIT_@}; do
            unset "$variable" || exit 1
        done
        command "$@"
    )
}

aport_isolated_git() {
    aport_with_isolated_git_env git "$@"
}
